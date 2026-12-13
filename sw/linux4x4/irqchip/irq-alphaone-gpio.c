// SPDX-License-Identifier: GPL-2.0-only
/*
 * AlphaOneSoC GPIO input-change interrupt (src/gpio.v), chained to one PLIC source.
 *
 * The GPIO block latches an edge of either direction on each of the 8
 * synchronised inputs (ui_in[7:0]) in IN_IP, whatever IN_IE says, and drives
 * the PLIC with the level |(IN_IP & IN_IE). IN_IP is write-one-to-clear; an
 * edge in the same clock as the clear of its bit wins. gpio-mmio (the gpi
 * chip, which owns the IN word) has no irqchip, so this driver adds one:
 *
 *   reg = <IN_IE/IN_IP (8 bytes)>, <IN (4 bytes)>
 *
 * The hardware has no polarity select, so the trigger types are made from
 * the both-edges latch and the pin level, read after the latch is cleared:
 * EDGE_BOTH fires on every latched edge, EDGE_FALLING when the pin is now low,
 * EDGE_RISING when it is now high. A pulse shorter than the interrupt latency
 * (two edges before the handler runs) is seen by EDGE_BOTH as one edge and by
 * the single-edge types only if the pin ends at their level; a device that
 * holds its line until serviced, such as the ENC28J60's INT#, is not affected.
 * Level types are refused.
 *
 * The register ranges are mapped without being requested, because gpio-mmio
 * already requests the IN word.
 */

#include <linux/bitops.h>
#include <linux/io.h>
#include <linux/irq.h>
#include <linux/irqchip.h>
#include <linux/irqchip/chained_irq.h>
#include <linux/irqdomain.h>
#include <linux/module.h>
#include <linux/of.h>
#include <linux/of_address.h>
#include <linux/of_irq.h>
#include <linux/slab.h>
#include <linux/spinlock.h>

#define AGPIO_NIRQ	8
#define AGPIO_IE	0x0	/* IN_IE, read/write */
#define AGPIO_IP	0x4	/* IN_IP, read; write 1 to clear */

struct agpio_intc {
	void __iomem		*base;	/* IN_IE, IN_IP */
	void __iomem		*in;	/* IN */
	struct irq_domain	*domain;
	raw_spinlock_t		lock;	/* IN_IE read-modify-write */
	u8			rising;	/* per-bit trigger: rising, falling, or both set = both */
	u8			falling;
};

static void agpio_ie_update(struct agpio_intc *p, u32 set, u32 clr)
{
	unsigned long flags;
	u32 ie;

	raw_spin_lock_irqsave(&p->lock, flags);
	ie = readl(p->base + AGPIO_IE);
	writel((ie & ~clr) | set, p->base + AGPIO_IE);
	raw_spin_unlock_irqrestore(&p->lock, flags);
}

static void agpio_mask(struct irq_data *d)
{
	agpio_ie_update(irq_data_get_irq_chip_data(d), 0, BIT(irqd_to_hwirq(d)));
}

static void agpio_unmask(struct irq_data *d)
{
	agpio_ie_update(irq_data_get_irq_chip_data(d), BIT(irqd_to_hwirq(d)), 0);
}

/* The chained handler clears the latch before it reads the pin levels, so a
 * flow handler's ack has nothing left to do: clearing again here could drop
 * an edge that arrived after that read. */
static void agpio_ack(struct irq_data *d)
{
}

static int agpio_set_type(struct irq_data *d, unsigned int type)
{
	struct agpio_intc *p = irq_data_get_irq_chip_data(d);
	u8 bit = BIT(irqd_to_hwirq(d));

	switch (type & IRQ_TYPE_SENSE_MASK) {
	case IRQ_TYPE_EDGE_RISING:
		p->rising |= bit;
		p->falling &= ~bit;
		break;
	case IRQ_TYPE_EDGE_FALLING:
		p->rising &= ~bit;
		p->falling |= bit;
		break;
	case IRQ_TYPE_EDGE_BOTH:
		p->rising |= bit;
		p->falling |= bit;
		break;
	default:
		return -EINVAL;
	}
	irq_set_handler_locked(d, handle_edge_irq);
	return 0;
}

static struct irq_chip agpio_chip = {
	.name		= "alphaone-gpio",
	.irq_ack	= agpio_ack,
	.irq_mask	= agpio_mask,
	.irq_unmask	= agpio_unmask,
	.irq_set_type	= agpio_set_type,
	.flags		= IRQCHIP_SKIP_SET_WAKE,
};

static void agpio_handler(struct irq_desc *desc)
{
	struct agpio_intc *p = irq_desc_get_handler_data(desc);
	struct irq_chip *chip = irq_desc_get_chip(desc);
	unsigned long fire;
	u32 pend, level;
	int bit;

	chained_irq_enter(chip, desc);
	pend = readl(p->base + AGPIO_IP) & readl(p->base + AGPIO_IE) & 0xff;
	writel(pend, p->base + AGPIO_IP);
	level = readl(p->in);
	fire = pend & ((level & p->rising) | (~level & p->falling));
	for_each_set_bit(bit, &fire, AGPIO_NIRQ)
		generic_handle_domain_irq(p->domain, bit);
	chained_irq_exit(chip, desc);
}

static int agpio_map(struct irq_domain *d, unsigned int virq, irq_hw_number_t hw)
{
	struct agpio_intc *p = d->host_data;

	irq_set_chip_data(virq, p);
	irq_set_chip_and_handler(virq, &agpio_chip, handle_edge_irq);
	irq_set_noprobe(virq);
	return 0;
}

static const struct irq_domain_ops agpio_domain_ops = {
	.map	= agpio_map,
	.xlate	= irq_domain_xlate_twocell,
};

static int agpio_init(struct device_node *node, struct device_node *parent)
{
	struct agpio_intc *p;
	int irq, ret = -ENOMEM;

	p = kzalloc(sizeof(*p), GFP_KERNEL);
	if (!p)
		return -ENOMEM;
	raw_spin_lock_init(&p->lock);

	p->base = of_iomap(node, 0);
	p->in = of_iomap(node, 1);
	if (!p->base || !p->in) {
		pr_err("%pOF: cannot map registers\n", node);
		goto err;
	}

	/* nothing enabled, no stale edge, before the parent interrupt is opened */
	writel(0, p->base + AGPIO_IE);
	writel(0xff, p->base + AGPIO_IP);

	irq = irq_of_parse_and_map(node, 0);
	if (!irq) {
		pr_err("%pOF: no parent interrupt\n", node);
		ret = -EINVAL;
		goto err;
	}

	p->domain = irq_domain_add_linear(node, AGPIO_NIRQ, &agpio_domain_ops, p);
	if (!p->domain) {
		irq_dispose_mapping(irq);
		goto err;
	}

	irq_set_chained_handler_and_data(irq, agpio_handler, p);
	pr_info("%pOF: %d input-change interrupts on parent irq %d\n", node, AGPIO_NIRQ, irq);
	return 0;

err:
	if (p->in)
		iounmap(p->in);
	if (p->base)
		iounmap(p->base);
	kfree(p);
	return ret;
}

IRQCHIP_PLATFORM_DRIVER_BEGIN(alphaone_gpio_intc)
IRQCHIP_MATCH("alfadelta10010,alphaone-gpio-intc", agpio_init)
IRQCHIP_PLATFORM_DRIVER_END(alphaone_gpio_intc)
MODULE_DESCRIPTION("AlphaOneSoC GPIO input-change interrupt controller");
MODULE_LICENSE("GPL");
