/* SPDX-License-Identifier: GPL-2.0-only */
/*
 * AlphaOneSoC SPI host (drivers/spi/spi-alphaone.c): its registers and a raw API for drivers that
 * make many tiny accesses (ENC28J60 register reads and writes).
 *
 * alphaone_spi_raw_op() is one access of one device: ncmd bytes of cmd out, then len bytes moved
 * (tx and/or rx; tx NULL sends zeros), CS# held throughout, then hold_ns of CS# hold after the last
 * SCK edge. Process context only, and only where alphaone_spi_raw_ok(). Speed: the device's
 * max_speed_hz, receives capped by the controller's rx-max-frequency.
 *
 * Its short path is inline here so that it runs inside the caller's own code: on the 4x4 SoC (a
 * 256 B I-cache, data in PSRAM at ~40 clocks an access) the code and loads around an access cost
 * more than its bytes on the wire. The rest is alphaone_spi_raw_op_locked(), under the
 * controller's locks.
 *
 * alphaone_spi_raw_held() is for a device that holds the bus lock (spi_bus_lock()) and left its
 * CS# asserted with its last message (cs_change on the last transfer): bytes moved with CS#
 * untouched (tx NULL sends fill), then CS# deasserted if release. mmc_spi's data stage uses it.
 */
#ifndef __LINUX_SPI_ALPHAONE_SPI_H
#define __LINUX_SPI_ALPHAONE_SPI_H

#include <linux/atomic.h>
#include <linux/io.h>
#include <linux/irqflags.h>
#include <linux/kconfig.h>
#include <linux/mutex.h>
#include <linux/spi/spi.h>
#include <linux/types.h>

#define ALPHAONE_SPI_RXDATA	0x00	/* the byte received with the last byte sent, valid once TXE */
#define ALPHAONE_SPI_TXDATA	0x04	/* write: queue a byte (waits while full); read: after a load,
					 * the byte received with the byte before it */
#define ALPHAONE_SPI_STATUS	0x08
#define ALPHAONE_SPI_CONTROL	0x0c	/* bit 1 CPOL, bit 0 CPHA, as SPI_CPOL / SPI_CPHA */
#define ALPHAONE_SPI_BAUD	0x10	/* SCK = clk / (2 x (BAUD + 1)) */
#define ALPHAONE_SPI_TXE	BIT(0)	/* engine idle and holding register empty */
#define ALPHAONE_SPI_TXR	BIT(1)	/* holding register empty */
#define ALPHAONE_SPI_QUICK_MAX	8	/* bytes: the inline path is for register accesses */

/* The head of the driver's per-device state (spi->controller_state): what the short path reads */
struct alphaone_spi_quick {
	struct spi_controller *ctlr;
	void __iomem *base;		/* the engine's registers */
	void __iomem *cs_reg;		/* the GPIO OUT word holding CS#; NULL: no short path */
	u32 cs_mask, cs_on;		/* CS#'s bit, and that bit's value when selected */
	u32 mode, baud, rxbaud;		/* CONTROL; BAUD, and BAUD for a receive */
	u32 cpns_q16;			/* core clocks per ns, Q16 */
};

static __always_inline void alphaone_spi_wait_idle(void __iomem *b)
{
	while (!(__raw_readl(b + ALPHAONE_SPI_STATUS) & ALPHAONE_SPI_TXE))
		;
}

/* Send a byte; return the byte received with the one before it. The engine keeps one byte queued
 * behind the one shifting, so bytes run back to back while the caller keeps up. */
static __always_inline u32 alphaone_spi_step(void __iomem *b, u32 out)
{
	__raw_writel(out, b + ALPHAONE_SPI_TXDATA);
	while (!(__raw_readl(b + ALPHAONE_SPI_STATUS) & ALPHAONE_SPI_TXR))
		;
	return __raw_readl(b + ALPHAONE_SPI_TXDATA);
}

/* CS# hold after the last SCK edge: wait for idle, then STATUS reads, each at least one clock */
static __always_inline void alphaone_spi_hold(void __iomem *b, u32 cpns_q16, unsigned int ns)
{
	u32 k = ((ns * cpns_q16) >> 16) + 1;

	alphaone_spi_wait_idle(b);
	while (k--)
		(void)__raw_readl(b + ALPHAONE_SPI_STATUS);
}

#if IS_ENABLED(CONFIG_SPI_ALPHAONE)
bool alphaone_spi_raw_ok(struct spi_device *spi);
void alphaone_spi_raw_op_locked(struct spi_device *spi, const void *cmd, unsigned int ncmd,
				const void *tx, void *rx, unsigned int len, unsigned int hold_ns);
void alphaone_spi_raw_held(struct spi_device *spi, const void *tx, void *rx, unsigned int len,
			   u8 fill, bool release);

static __always_inline void alphaone_spi_raw_op(struct spi_device *spi, const void *cmd,
						unsigned int ncmd, const void *tx, void *rx,
						unsigned int len, unsigned int hold_ns)
{
#if !defined(CONFIG_SMP) && !defined(CONFIG_PREEMPTION) && !defined(CONFIG_PREEMPT_RT)
	struct alphaone_spi_quick *q = spi->controller_state;

	/*
	 * One CPU, no kernel preemption: a short access with one buffer neither sleeps nor yields, so
	 * nothing else starts on the bus until it returns (a spi_async() from an interrupt only
	 * queues). The bus is free when no message is in progress (the I/O mutex has no owner: it is
	 * held across any sleep inside a message) and no device holds the bus lock. Interrupts stay
	 * off for the access, so CS# is a read-modify-write of the OUT register itself (an MMIO read
	 * is a few clocks, the gpio-mmio shadow a PSRAM access); CS# ends deasserted, as that shadow
	 * holds it.
	 */
	if (likely(q->cs_reg && ncmd + len <= ALPHAONE_SPI_QUICK_MAX && (!ncmd || !len) &&
		   !atomic_long_read(&q->ctlr->io_mutex.owner) && !READ_ONCE(q->ctlr->bus_lock_flag))) {
		void __iomem *b = q->base;
		const u8 *p = ncmd ? cmd : tx;
		u8 *r = ncmd ? NULL : rx;
		unsigned int n = ncmd + len, i;
		unsigned long flags;
		u32 o;

		local_irq_save(flags);
		__raw_writel(q->mode, b + ALPHAONE_SPI_CONTROL);
		__raw_writel(r ? q->rxbaud : q->baud, b + ALPHAONE_SPI_BAUD);
		o = __raw_readl(q->cs_reg) & ~q->cs_mask;
		__raw_writel(o | q->cs_on, q->cs_reg);
		if (!r) {
			for (i = 0; i < n; i++)
				__raw_writel(p ? p[i] : 0, b + ALPHAONE_SPI_TXDATA);
		} else if (n) {
			__raw_writel(p ? p[0] : 0, b + ALPHAONE_SPI_TXDATA);
			for (i = 1; i < n; i++)
				r[i - 1] = alphaone_spi_step(b, p ? p[i] : 0);
			alphaone_spi_wait_idle(b);
			r[n - 1] = __raw_readl(b + ALPHAONE_SPI_RXDATA);
		}
		if (hold_ns)
			alphaone_spi_hold(b, q->cpns_q16, hold_ns);
		/* the OUT write waits in hardware for the engine to go idle */
		__raw_writel(o | (q->cs_on ^ q->cs_mask), q->cs_reg);
		local_irq_restore(flags);
		return;
	}
#endif
	alphaone_spi_raw_op_locked(spi, cmd, ncmd, tx, rx, len, hold_ns);
}
#else
static inline bool alphaone_spi_raw_ok(struct spi_device *spi) { return false; }
static inline void alphaone_spi_raw_op(struct spi_device *spi, const void *cmd, unsigned int ncmd,
				       const void *tx, void *rx, unsigned int len,
				       unsigned int hold_ns) { }
static inline void alphaone_spi_raw_held(struct spi_device *spi, const void *tx, void *rx,
					 unsigned int len, u8 fill, bool release) { }
#endif

#endif
