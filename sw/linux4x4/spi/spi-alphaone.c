// SPDX-License-Identifier: GPL-2.0-only
/*
 * AlphaOneSoC SPI host: the tiny_spi-compatible engine in the GPIO block (src/spi.v, src/gpio.v),
 * polled, with GPIO chip selects. It replaces spi-oc-tiny's bitbang path on the 4x4 SoC, where the
 * core runs ~1.2 M instructions/s from PSRAM and every data access is a QSPI PSRAM access, so the
 * per-message path and the byte loop set the speed, not the wire:
 *  - one transfer_one_message per message: mode and BAUD are written before CS# asserts, CS# goes
 *    through its GPIO chip's ->set (the gpio-mmio shadow stays right) instead of the gpiolib
 *    descriptor path, and there is no per-transfer core bookkeeping;
 *  - TX-only bytes are not polled: a TXDATA write waits in hardware while the holding register is
 *    full, and any other write (CS# in OUT, CONTROL, BAUD) waits until the engine is idle;
 *  - buffers move as words (one PSRAM access per 4 bytes), MMIO in the loops is unfenced;
 *  - bits_per_word 16 as well as 8: 16-bit words go out high byte first, swapped inside the TX
 *    loop, so a panel driver sends its native-endian RGB565 frame as it is;
 *  - "alfadelta10010,rx-max-frequency" caps SCK for transfers that receive: the silicon reads
 *    reliably only up to BAUD 2, writes can go faster;
 *  - a raw API (linux/spi/alphaone-spi.h) for drivers that do many tiny messages (ENC28J60
 *    register accesses): one call per access, which skips the core's ~0.6 ms per message yet
 *    shares the bus safely with SPI-core users (messages in progress, bus locks); its short path
 *    is inline in the header, the rest here; alphaone_spi_raw_held() moves bytes for a device
 *    inside its own bus lock with CS# left asserted (mmc_spi's data stage);
 *  - CS# on a gpio-mmio chip is written here, keeping that chip's shadow (bgpio_data) right, not
 *    through its ->set: the call out to cold code cost more than the access.
 * SPICTL.EN (GPIO +0x0C, outside this block) must be set by the loader, as for spi-oc-tiny.
 */
#include <linux/delay.h>
#include <linux/gpio/consumer.h>
#include <linux/gpio/driver.h>
#include <linux/io.h>
#include <linux/math64.h>
#include <linux/module.h>
#include <linux/of.h>
#include <linux/of_address.h>
#include <linux/platform_device.h>
#include <linux/slab.h>
#include <linux/spi/spi.h>
#include <linux/spi/alphaone-spi.h>

#define ASPI_RXDATA	ALPHAONE_SPI_RXDATA
#define ASPI_TXDATA	ALPHAONE_SPI_TXDATA
#define ASPI_STATUS	ALPHAONE_SPI_STATUS
#define ASPI_CONTROL	ALPHAONE_SPI_CONTROL
#define ASPI_BAUD	ALPHAONE_SPI_BAUD
#define aspi_wait_idle	alphaone_spi_wait_idle
#define aspi_step	alphaone_spi_step

struct aspi {
	void __iomem *base;
	u32 clk;
	u32 rx_min_baud;	/* the smallest BAUD for a transfer with rx_buf */
	u32 cpns_q16;		/* clocks per ns, Q16 */
};

struct aspi_cs {		/* per device */
	struct alphaone_spi_quick q;	/* first: the header's inline short path reads it */
	struct gpio_chip *gc;	/* its CS# GPIO; NULL for SPI_NO_CS */
	unsigned int off;
	int on;			/* pad level that selects */
	void __iomem *reg;	/* gpio-mmio with one data register: that register, else NULL */
	unsigned long mask;
	bool le32;		/* ... and it is a little-endian 32-bit register: writel() it here */
	u32 hz;			/* the max_speed_hz that q.baud is for */
};

static u32 aspi_div(u32 clk, u32 hz)
{
	u32 b = DIV_ROUND_UP(clk, 2 * hz) - 1;

	return min(b, 255U);
}

/* TX only (p NULL: zeros). Writes take the low byte lane; each waits for room in hardware. */
static noinline void aspi_tx(void __iomem *b, const u8 *p, unsigned int n)
{
	void __iomem *d = b + ASPI_TXDATA;
	const u32 *w;

	if (!p) {
		while (n--)
			__raw_writel(0, d);
		return;
	}
	for (; n && ((unsigned long)p & 3); n--)
		__raw_writel(*p++, d);
	w = (const u32 *)p;
	if (n >= 4) {
		do {
			u32 v = *w++;

			__raw_writel(v, d);
			__raw_writel(v >> 8, d);
			__raw_writel(v >> 16, d);
			__raw_writel(v >> 24, d);
			n -= 4;
		} while (n >= 4);
	}
	for (p = (const u8 *)w; n; n--)
		__raw_writel(*p++, d);
}

/* 16-bit words, TX only (bits_per_word 16): each native-endian u16 goes out high byte first, as
 * MIPI DBI panels take RGB565, so a frame buffer needs no byte-swapped copy. n bytes, even; p
 * 2-byte aligned (NULL: zeros). */
static noinline void aspi_tx16(void __iomem *b, const u16 *p, unsigned int n)
{
	void __iomem *d = b + ASPI_TXDATA;
	const u32 *w;

	if (!p) {
		while (n--)
			__raw_writel(0, d);
		return;
	}
	if (n >= 2 && ((unsigned long)p & 2)) {
		u32 v = *p++;

		__raw_writel(v >> 8, d);
		__raw_writel(v, d);
		n -= 2;
	}
	w = (const u32 *)p;
	if (n >= 4) {
		do {
			u32 v = *w++;

			__raw_writel(v >> 8, d);
			__raw_writel(v, d);
			__raw_writel(v >> 24, d);
			__raw_writel(v >> 16, d);
			n -= 4;
		} while (n >= 4);
	}
	if (n >= 2) {
		u32 v = *(const u16 *)w;

		__raw_writel(v >> 8, d);
		__raw_writel(v, d);
	}
}

/* 16-bit words that receive (rare): a word at a time, high byte first, unpipelined */
static noinline void aspi_xfer16(void __iomem *b, const u16 *tx, u16 *rx, unsigned int n)
{
	for (; n >= 2; n -= 2) {
		u32 o = tx ? *tx++ : 0, v;

		__raw_writel(o >> 8, b + ASPI_TXDATA);
		aspi_wait_idle(b);
		v = (__raw_readl(b + ASPI_RXDATA) & 0xff) << 8;
		__raw_writel(o, b + ASPI_TXDATA);
		aspi_wait_idle(b);
		v |= __raw_readl(b + ASPI_RXDATA) & 0xff;
		*rx++ = v;
	}
}

/* RX only, sending fill (zeros for the SPI core, 0xff for an SD card). n >= 1. */
static noinline void aspi_rx(void __iomem *b, u8 *p, unsigned int n, u32 fill)
{
	u8 *last = p + n - 1;		/* its byte comes from RXDATA after the loop */

	__raw_writel(fill, b + ASPI_TXDATA);
	while (p < last && ((unsigned long)p & 3))
		*p++ = aspi_step(b, fill);
	if (last - p >= 4) {
		do {
			u32 v = aspi_step(b, fill);

			v |= aspi_step(b, fill) << 8;
			v |= aspi_step(b, fill) << 16;
			v |= aspi_step(b, fill) << 24;
			*(u32 *)p = v;
			p += 4;
		} while (last - p >= 4);
	}
	if (p < last) {
		do
			*p++ = aspi_step(b, fill);
		while (p < last);
	}
	aspi_wait_idle(b);
	*p = __raw_readl(b + ASPI_RXDATA);
}

/* Full duplex. n >= 1. Step i sends tx[i] and stores rx[i - 1]; with both buffers at the same
 * alignment the body loads one tx word and stores one rx word per 4 bytes (tx one byte ahead).
 * Loops are bottom-tested (do/while) so each one is one contiguous run of code: the I-cache is
 * 256 B direct-mapped, and a loop whose test sits apart from its body can evict itself. */
static noinline void aspi_txrx(void __iomem *b, const u8 *tx, u8 *rx, unsigned int n)
{
	u8 *last = rx + n - 1;

	__raw_writel(*tx++, b + ASPI_TXDATA);
	while (rx < last && ((unsigned long)rx & 3))
		*rx++ = aspi_step(b, *tx++);
	if (last - rx >= 4 && !(((unsigned long)tx - 1) & 3)) {
		const u32 *w = (const u32 *)(tx - 1);
		u32 cur = *w++;

		do {
			u32 nx = *w++, v;

			v = aspi_step(b, cur >> 8);
			v |= aspi_step(b, cur >> 16) << 8;
			v |= aspi_step(b, cur >> 24) << 16;
			v |= aspi_step(b, nx) << 24;
			*(u32 *)rx = v;
			rx += 4;
			cur = nx;
		} while (last - rx >= 4);
		tx = (const u8 *)w - 3;
	}
	if (rx < last) {
		do
			*rx++ = aspi_step(b, *tx++);
		while (rx < last);
	}
	aspi_wait_idle(b);
	*rx = __raw_readl(b + ASPI_RXDATA);
}

/* Drive CS# to pad level v. A gpio-mmio chip with a single data register is written here as its
 * bgpio_set() does (shadow under bgpio_lock, then the register), else through ->set. */
static __always_inline void aspi_cs_drive(struct aspi_cs *cs, int v)
{
	struct gpio_chip *gc = cs->gc;
	unsigned long flags;

	if (!cs->reg) {
		gc->set(gc, cs->off, v);
		return;
	}
	raw_spin_lock_irqsave(&gc->bgpio_lock, flags);
	if (v)
		gc->bgpio_data |= cs->mask;
	else
		gc->bgpio_data &= ~cs->mask;
	if (cs->le32)
		writel_relaxed(gc->bgpio_data, cs->reg);
	else
		gc->write_reg(cs->reg, gc->bgpio_data);
	raw_spin_unlock_irqrestore(&gc->bgpio_lock, flags);
}

static __always_inline void aspi_select(struct spi_device *spi, struct aspi_cs *cs)
{
	if (cs->gc)
		aspi_cs_drive(cs, cs->on);
	if (spi->cs_setup.value)
		spi_delay_exec(&spi->cs_setup, NULL);
}

static __always_inline void aspi_deselect(struct aspi *hw, struct spi_device *spi, struct aspi_cs *cs)
{
	if (spi->cs_hold.value) {	/* the hold counts from the last SCK edge */
		aspi_wait_idle(hw->base);
		spi_delay_exec(&spi->cs_hold, NULL);
	}
	if (cs->gc)			/* the OUT write itself waits for the engine to go idle */
		aspi_cs_drive(cs, !cs->on);
	if (spi->cs_inactive.value)
		spi_delay_exec(&spi->cs_inactive, NULL);
}

static int aspi_transfer_one_message(struct spi_controller *ctlr, struct spi_message *m)
{
	struct aspi *hw = spi_controller_get_devdata(ctlr);
	struct spi_device *spi = m->spi;
	struct aspi_cs *cs = spi_get_ctldata(spi);
	void __iomem *b = hw->base;
	struct spi_transfer *t;
	bool sel = false, keep = false;
	u32 baud = ~0U;

	/* the mode before CS#: a CPOL change moves SCK */
	__raw_writel(spi->mode & (SPI_CPOL | SPI_CPHA), b + ASPI_CONTROL);
	list_for_each_entry(t, &m->transfers, transfer_list) {
		u32 tb = t->speed_hz == cs->hz ? cs->q.baud : aspi_div(hw->clk, t->speed_hz);

		if (t->rx_buf && tb < hw->rx_min_baud)
			tb = hw->rx_min_baud;
		if (tb != baud) {
			__raw_writel(tb, b + ASPI_BAUD);
			baud = tb;
		}
		if (!sel) {
			aspi_select(spi, cs);
			sel = true;
		}
		if (t->len && t->bits_per_word == 16) {
			if (t->rx_buf)
				aspi_xfer16(b, t->tx_buf, t->rx_buf, t->len);
			else
				aspi_tx16(b, t->tx_buf, t->len);
		} else if (t->len) {
			if (t->rx_buf && t->tx_buf)
				aspi_txrx(b, t->tx_buf, t->rx_buf, t->len);
			else if (t->rx_buf)
				aspi_rx(b, t->rx_buf, t->len, 0);
			else
				aspi_tx(b, t->tx_buf, t->len);
		}
		m->actual_length += t->len;
		if (t->delay.value) {
			aspi_wait_idle(b);
			spi_delay_exec(&t->delay, t);
		}
		if (t->cs_change) {
			if (list_is_last(&t->transfer_list, &m->transfers)) {
				keep = true;	/* CS# stays asserted into the next message */
			} else {
				aspi_deselect(hw, spi, cs);
				sel = false;
				spi_delay_exec(&t->cs_change_delay, t);
			}
		}
	}
	if (sel && !keep)
		aspi_deselect(hw, spi, cs);
	else if (keep)
		aspi_wait_idle(b);	/* the message ends when its last byte has left */
	m->status = 0;
	spi_finalize_current_message(ctlr);
	return 0;
}

/* Is the gpio-mmio chip's data register one little-endian 32-bit word (so bgpio_write32)? Its
 * bgpio_bits follows ngpios, not the register, so ask the node: "dat" 4 bytes, not big-endian. */
static bool aspi_gpio_le32(struct gpio_chip *gc)
{
	struct device_node *np = gc->parent ? dev_of_node(gc->parent) : NULL;
	struct resource r;
	int i;

	if (!np || of_device_is_big_endian(np))
		return false;
	i = of_property_match_string(np, "reg-names", "dat");
	return !of_address_to_resource(np, i < 0 ? 0 : i, &r) && resource_size(&r) == 4;
}

static int aspi_setup(struct spi_device *spi)
{
	struct aspi *hw = spi_controller_get_devdata(spi->controller);
	struct aspi_cs *cs = spi_get_ctldata(spi);
	struct gpio_desc *d = spi_get_csgpiod(spi, 0);
	struct gpio_chip *gc = NULL;

	if (!(spi->mode & SPI_NO_CS)) {
		gc = d ? gpiod_to_chip(d) : NULL;
		if (!gc || gc->can_sleep || !gc->set) {
			dev_err(&spi->dev, "needs a cs-gpios line on a non-sleeping GPIO chip\n");
			return -EINVAL;
		}
	}
	if (!cs) {
		cs = kzalloc(sizeof(*cs), GFP_KERNEL);
		if (!cs)
			return -ENOMEM;
		spi_set_ctldata(spi, cs);
	}
	cs->gc = gc;
	cs->reg = NULL;
	if (gc) {
		cs->off = desc_to_gpio(d) - gc->base;
		cs->on = !gpiod_is_active_low(d);
		if (gc->reg_dat && !gc->reg_set && !gc->reg_clr && gc->write_reg && cs->off < gc->bgpio_bits) {
			cs->reg = gc->reg_dat;
			cs->mask = gc->be_bits ? BIT(gc->bgpio_bits - 1 - cs->off) : BIT(cs->off);
			cs->le32 = aspi_gpio_le32(gc);
		}
	}
	cs->hz = spi->max_speed_hz;
	cs->q.ctlr = spi->controller;
	cs->q.base = hw->base;
	cs->q.baud = aspi_div(hw->clk, cs->hz ? cs->hz : spi->controller->max_speed_hz);
	cs->q.rxbaud = max(cs->q.baud, hw->rx_min_baud);
	cs->q.mode = spi->mode & (SPI_CPOL | SPI_CPHA);
	cs->q.cpns_q16 = hw->cpns_q16;
	cs->q.cs_mask = cs->mask;
	cs->q.cs_on = cs->on ? cs->mask : 0;
	/* the short path: a little-endian 32-bit OUT word, no CS# delays to honour */
	cs->q.cs_reg = cs->reg && cs->le32 && !spi->cs_setup.value && !spi->cs_hold.value &&
		       !spi->cs_inactive.value ? cs->reg : NULL;
	dev_dbg(&spi->dev, "CS# %s%u, short path %s, BAUD %u (receive %u)\n", gc ? gc->label : "none ",
		cs->off, cs->q.cs_reg ? "on" : "off", cs->q.baud, cs->q.rxbaud);
	return 0;
}

/* Raw API (linux/spi/alphaone-spi.h): may this device use it? */
bool alphaone_spi_raw_ok(struct spi_device *spi)
{
	return spi->controller->transfer_one_message == aspi_transfer_one_message &&
	       spi_get_ctldata(spi);
}
EXPORT_SYMBOL_GPL(alphaone_spi_raw_ok);

/* The general case, with the I/O mutex (and for a bus lock, the bus lock mutex) held */
static noinline void aspi_raw_full(struct spi_device *spi, struct aspi *hw, struct aspi_cs *cs,
				   const void *cmd, unsigned int ncmd, const void *tx, void *rx,
				   unsigned int len, unsigned int hold_ns)
{
	void __iomem *b = hw->base;

	__raw_writel(spi->mode & (SPI_CPOL | SPI_CPHA), b + ASPI_CONTROL);
	__raw_writel(cs->q.baud, b + ASPI_BAUD);
	aspi_select(spi, cs);
	if (ncmd)
		aspi_tx(b, cmd, ncmd);
	if (len) {
		if (rx && cs->q.rxbaud != cs->q.baud)
			__raw_writel(cs->q.rxbaud, b + ASPI_BAUD);
		if (rx && tx)
			aspi_txrx(b, tx, rx, len);
		else if (rx)
			aspi_rx(b, rx, len, 0);
		else
			aspi_tx(b, tx, len);
	}
	if (hold_ns)
		alphaone_spi_hold(b, hw->cpns_q16, hold_ns);
	aspi_deselect(hw, spi, cs);
}

/* The raw API beyond the header's short path: under the I/O mutex, and while some device holds
 * the bus lock (spi_bus_lock(), which may keep its CS# asserted between messages) under the bus
 * lock mutex first, in the SPI core's order. A bus lock taken after the check cannot assert its
 * CS# before the I/O mutex is free again. */
void alphaone_spi_raw_op_locked(struct spi_device *spi, const void *cmd, unsigned int ncmd,
				const void *tx, void *rx, unsigned int len, unsigned int hold_ns)
{
	struct spi_controller *ctlr = spi->controller;
	struct aspi *hw = spi_controller_get_devdata(ctlr);
	struct aspi_cs *cs = spi_get_ctldata(spi);

	mutex_lock(&ctlr->io_mutex);
	if (likely(!READ_ONCE(ctlr->bus_lock_flag))) {
		aspi_raw_full(spi, hw, cs, cmd, ncmd, tx, rx, len, hold_ns);
		mutex_unlock(&ctlr->io_mutex);
		return;
	}
	mutex_unlock(&ctlr->io_mutex);
	mutex_lock(&ctlr->bus_lock_mutex);
	mutex_lock(&ctlr->io_mutex);
	aspi_raw_full(spi, hw, cs, cmd, ncmd, tx, rx, len, hold_ns);
	mutex_unlock(&ctlr->io_mutex);
	mutex_unlock(&ctlr->bus_lock_mutex);
}
EXPORT_SYMBOL_GPL(alphaone_spi_raw_op_locked);

/* The raw API inside a device's own bus lock (spi_bus_lock()), with its CS# left asserted by its
 * last message (cs_change on that message's last transfer), as mmc_spi's data stage runs: len
 * bytes moved with CS# untouched, then deasserted if release. tx NULL sends fill (an SD card wants
 * 0xff). Under the I/O mutex; the bus lock keeps every other device off the bus meanwhile (the
 * short path checks it, the locked path waits for it). */
void alphaone_spi_raw_held(struct spi_device *spi, const void *tx, void *rx, unsigned int len,
			   u8 fill, bool release)
{
	struct spi_controller *ctlr = spi->controller;
	struct aspi *hw = spi_controller_get_devdata(ctlr);
	struct aspi_cs *cs = spi_get_ctldata(spi);
	void __iomem *b = hw->base;

	mutex_lock(&ctlr->io_mutex);
	__raw_writel(cs->q.mode, b + ASPI_CONTROL);
	__raw_writel(rx ? cs->q.rxbaud : cs->q.baud, b + ASPI_BAUD);
	if (len) {
		if (rx && tx)
			aspi_txrx(b, tx, rx, len);
		else if (rx)
			aspi_rx(b, rx, len, fill);
		else if (tx)
			aspi_tx(b, tx, len);
		else
			while (len--)
				__raw_writel(fill, b + ASPI_TXDATA);
	}
	if (release)
		aspi_deselect(hw, spi, cs);
	else
		aspi_wait_idle(b);	/* as a message that keeps CS#: done when its last byte has left */
	mutex_unlock(&ctlr->io_mutex);
}
EXPORT_SYMBOL_GPL(alphaone_spi_raw_held);

static void aspi_cleanup(struct spi_device *spi)
{
	kfree(spi_get_ctldata(spi));
	spi_set_ctldata(spi, NULL);
}

static int aspi_probe(struct platform_device *pdev)
{
	struct device_node *np = pdev->dev.of_node;
	struct spi_controller *ctlr;
	struct aspi *hw;
	u32 rxhz = 0;

	ctlr = devm_spi_alloc_host(&pdev->dev, sizeof(*hw));
	if (!ctlr)
		return -ENOMEM;
	hw = spi_controller_get_devdata(ctlr);
	hw->base = devm_platform_ioremap_resource(pdev, 0);
	if (IS_ERR(hw->base))
		return PTR_ERR(hw->base);
	if (of_property_read_u32(np, "clock-frequency", &hw->clk) || hw->clk < 2)
		return dev_err_probe(&pdev->dev, -EINVAL, "no clock-frequency\n");
	hw->cpns_q16 = div_u64((u64)hw->clk << 16, NSEC_PER_SEC);
	if (!of_property_read_u32(np, "alfadelta10010,rx-max-frequency", &rxhz) && rxhz)
		hw->rx_min_baud = aspi_div(hw->clk, min(rxhz, hw->clk / 2));

	ctlr->dev.of_node = np;
	ctlr->bus_num = -1;
	ctlr->mode_bits = SPI_CPOL | SPI_CPHA | SPI_NO_CS;
	ctlr->bits_per_word_mask = SPI_BPW_MASK(8) | SPI_BPW_MASK(16);
	ctlr->max_speed_hz = hw->clk / 2;
	ctlr->min_speed_hz = DIV_ROUND_UP(hw->clk, 512);
	ctlr->use_gpio_descriptors = true;
	ctlr->setup = aspi_setup;
	ctlr->cleanup = aspi_cleanup;
	ctlr->transfer_one_message = aspi_transfer_one_message;

	__raw_writel(0, hw->base + ASPI_STATUS);	/* polled: IRQ enables off */
	dev_info(&pdev->dev, "AlphaOneSoC SPI, %u Hz clock, RX BAUD >= %u\n", hw->clk, hw->rx_min_baud);
	return devm_spi_register_controller(&pdev->dev, ctlr);
}

static const struct of_device_id aspi_of_match[] = {
	{ .compatible = "alfadelta10010,alphaone-spi" },
	{ }
};
MODULE_DEVICE_TABLE(of, aspi_of_match);

static struct platform_driver aspi_driver = {
	.probe = aspi_probe,
	.driver = {
		.name = "alphaone-spi",
		.of_match_table = aspi_of_match,
	},
};
module_platform_driver(aspi_driver);

MODULE_DESCRIPTION("AlphaOneSoC SPI host (tiny_spi registers), polled");
MODULE_LICENSE("GPL");
