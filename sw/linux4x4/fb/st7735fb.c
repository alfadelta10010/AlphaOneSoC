// SPDX-License-Identifier: GPL-2.0-only
/*
 * Sitronix ST7735/ST7735S TFT (up to 132x162, RGB565) on SPI as a framebuffer device, for a slow
 * NOMMU system (the AlphaOneSoC 4x4: no D-cache, data in PSRAM). The frame buffer is system RAM;
 * on NOMMU an mmap() of /dev/fbN is that buffer itself (FB_PROVIDE_GET_FB_UNMAPPED_AREA). The
 * panel gets the buffer:
 *  - on write() to /dev/fbN: the rows written, before write() returns;
 *  - on FBIOPAN_DISPLAY (how an mmap() user says "show it"): the whole frame, before it returns;
 *  - after fbcon draws (fillrect, copyarea, imageblit): the rows touched, from a work item;
 *  - every 1/refresh_hz s while the device's sysfs refresh_hz is not 0 (default 0): the whole
 *    frame, for mmap() users that never pan.
 * Pixels go out as SPI words of 16 bits (bits_per_word 16: high byte first, as the panel takes
 * RGB565) when the host supports that, so the native-endian buffer is sent as it is; else through
 * a byte-swapped bounce buffer. Commands and their parameters are separate messages with D/C low
 * and high.
 *
 * DT: compatible "alfadelta10010,st7735-fb"; reg; spi-max-frequency; dc-gpios; reset-gpios
 * (optional, active low); width and height (default 128 x 160); x-offset and y-offset (where the
 * glass starts in the controller's RAM, default 0); alfadelta10010,madctl (MADCTL, default 0x00:
 * rows top down, RGB); alfadelta10010,invert (INVON).
 */
#include <linux/delay.h>
#include <linux/fb.h>
#include <linux/gpio/consumer.h>
#include <linux/io.h>
#include <linux/minmax.h>
#include <linux/mm.h>
#include <linux/mod_devicetable.h>
#include <linux/module.h>
#include <linux/mutex.h>
#include <linux/property.h>
#include <linux/slab.h>
#include <linux/spi/spi.h>
#include <linux/spinlock.h>
#include <linux/workqueue.h>

#define ST_SWRESET	0x01
#define ST_SLPOUT	0x11
#define ST_NORON	0x13
#define ST_INVOFF	0x20
#define ST_INVON	0x21
#define ST_DISPON	0x29
#define ST_CASET	0x2a
#define ST_RASET	0x2b
#define ST_RAMWR	0x2c
#define ST_MADCTL	0x36
#define ST_COLMOD	0x3a

#define ST_TXBUF	4096			/* the bounce buffer, without 16-bit SPI words */
#define ST_DEFER	(HZ / 50 ? HZ / 50 : 1)	/* jiffies from fbcon drawing to the flush */

struct st7735 {
	struct fb_info *info;
	struct spi_device *spi;
	struct gpio_desc *dc;
	u16 *vmem;			/* the frame, native-endian RGB565 */
	size_t size;
	u32 width, height, xoff, yoff;
	bool bpw16;
	void *txbuf;
	struct mutex lock;		/* the panel: one command sequence at a time */
	int win_y0, win_y1;		/* the RASET in force; -1: unknown */
	u8 cmdbuf[8];
	spinlock_t dlock;		/* the rows fbcon touched */
	int dy0, dy1;
	unsigned int refresh_hz;
	struct delayed_work work;
	u32 palette[16];
};

/* a command, then its parameters (D/C high); under par->lock or before registration */
static int st_cmd(struct st7735 *par, u8 cmd, const u8 *data, size_t n)
{
	int ret;

	gpiod_set_value_cansleep(par->dc, 0);
	par->cmdbuf[0] = cmd;
	ret = spi_write(par->spi, par->cmdbuf, 1);
	if (ret || !n)
		return ret;
	gpiod_set_value_cansleep(par->dc, 1);
	memcpy(par->cmdbuf, data, n);
	return spi_write(par->spi, par->cmdbuf, n);
}

static int st_window(struct st7735 *par, u8 cmd, u32 a, u32 b)
{
	const u8 p[4] = { a >> 8, a, b >> 8, b };

	return st_cmd(par, cmd, p, sizeof(p));
}

/* len bytes of pixels, D/C high */
static int st_pixels(struct st7735 *par, const u16 *px, size_t len)
{
	struct spi_transfer t = { .tx_buf = px, .len = len, .bits_per_word = 16 };
	int ret = 0;

	if (par->bpw16)
		return spi_sync_transfer(par->spi, &t, 1);
	t.bits_per_word = 8;
	t.tx_buf = par->txbuf;
	while (len && !ret) {
		size_t n = min_t(size_t, len, ST_TXBUF), i;
		__be16 *d = par->txbuf;

		for (i = 0; i < n / 2; i++)
			d[i] = cpu_to_be16(px[i]);
		t.len = n;
		ret = spi_sync_transfer(par->spi, &t, 1);
		px += n / 2;
		len -= n;
	}
	return ret;
}

/* rows y0..y1 of the buffer to the panel */
static int st_flush(struct st7735 *par, u32 y0, u32 y1)
{
	u32 ll = par->width * 2;
	int ret = 0;

	if (y1 >= par->height)
		y1 = par->height - 1;
	if (y0 > y1)
		return 0;
	mutex_lock(&par->lock);
	if (par->win_y0 != (int)y0 || par->win_y1 != (int)y1) {
		ret = st_window(par, ST_RASET, par->yoff + y0, par->yoff + y1);
		par->win_y0 = ret ? -1 : y0;
		par->win_y1 = y1;
	}
	if (!ret)
		ret = st_cmd(par, ST_RAMWR, NULL, 0);
	if (!ret) {
		gpiod_set_value_cansleep(par->dc, 1);
		ret = st_pixels(par, par->vmem + y0 * par->width, (y1 - y0 + 1) * ll);
	}
	mutex_unlock(&par->lock);
	return ret;
}

static void st_work(struct work_struct *w)
{
	struct st7735 *par = container_of(to_delayed_work(w), struct st7735, work);
	unsigned int hz = READ_ONCE(par->refresh_hz);
	unsigned long flags;
	int y0, y1;

	spin_lock_irqsave(&par->dlock, flags);
	y0 = par->dy0;
	y1 = par->dy1;
	par->dy0 = INT_MAX;
	par->dy1 = -1;
	spin_unlock_irqrestore(&par->dlock, flags);
	if (hz) {
		y0 = 0;
		y1 = par->height - 1;
	}
	if (y1 >= y0)
		st_flush(par, y0, y1);
	if (hz)
		schedule_delayed_work(&par->work, max_t(unsigned long, 1, HZ / hz));
}

/* rows y..y+h-1 changed under fbcon: flush them soon (any context) */
static void st_damage(struct st7735 *par, u32 y, u32 h)
{
	unsigned long flags;

	if (!h || y >= par->height)
		return;
	spin_lock_irqsave(&par->dlock, flags);
	par->dy0 = min_t(int, par->dy0, y);
	par->dy1 = max_t(int, par->dy1, min(y + h, par->height) - 1);
	spin_unlock_irqrestore(&par->dlock, flags);
	schedule_delayed_work(&par->work, ST_DEFER);
}

static ssize_t st_write(struct fb_info *info, const char __user *buf, size_t count, loff_t *ppos)
{
	struct st7735 *par = info->par;
	u32 pos = *ppos;	/* fb_sys_write keeps it within the buffer */
	ssize_t r = fb_sys_write(info, buf, count, ppos);
	int ret;

	if (r <= 0)
		return r;
	ret = st_flush(par, pos / info->fix.line_length, (pos + r - 1) / info->fix.line_length);
	return ret ? ret : r;
}

static int st_pan_display(struct fb_var_screeninfo *var, struct fb_info *info)
{
	struct st7735 *par = info->par;

	return st_flush(par, 0, par->height - 1);
}

static void st_fillrect(struct fb_info *info, const struct fb_fillrect *r)
{
	sys_fillrect(info, r);
	st_damage(info->par, r->dy, r->height);
}

static void st_copyarea(struct fb_info *info, const struct fb_copyarea *a)
{
	sys_copyarea(info, a);
	st_damage(info->par, a->dy, a->height);
}

static void st_imageblit(struct fb_info *info, const struct fb_image *im)
{
	sys_imageblit(info, im);
	st_damage(info->par, im->dy, im->height);
}

static int st_setcolreg(unsigned int regno, unsigned int red, unsigned int green,
			unsigned int blue, unsigned int transp, struct fb_info *info)
{
	if (regno >= 16)
		return -EINVAL;
	((u32 *)info->pseudo_palette)[regno] = (red >> 11) << 11 | (green >> 10) << 5 | blue >> 11;
	return 0;
}

static int st_mmap(struct fb_info *info, struct vm_area_struct *vma)
{
#ifdef CONFIG_MMU
	unsigned long len = vma->vm_end - vma->vm_start, off = vma->vm_pgoff << PAGE_SHIFT;

	if (off >= info->fix.smem_len || len > PAGE_ALIGN(info->fix.smem_len) - off)
		return -EINVAL;
	return remap_pfn_range(vma, vma->vm_start, (info->fix.smem_start + off) >> PAGE_SHIFT, len,
			       vma->vm_page_prot);
#else
	return 0;	/* get_fb_unmapped_area() placed the mapping on the buffer itself */
#endif
}

static const struct fb_ops st_ops = {
	.owner		= THIS_MODULE,
	.fb_read	= fb_sys_read,
	.fb_write	= st_write,
	.fb_pan_display	= st_pan_display,
	.fb_fillrect	= st_fillrect,
	.fb_copyarea	= st_copyarea,
	.fb_imageblit	= st_imageblit,
	.fb_setcolreg	= st_setcolreg,
	.fb_mmap	= st_mmap,
};

static ssize_t refresh_hz_show(struct device *dev, struct device_attribute *attr, char *buf)
{
	struct st7735 *par = dev_get_drvdata(dev);

	return sysfs_emit(buf, "%u\n", READ_ONCE(par->refresh_hz));
}

static ssize_t refresh_hz_store(struct device *dev, struct device_attribute *attr,
				const char *buf, size_t n)
{
	struct st7735 *par = dev_get_drvdata(dev);
	unsigned int hz;
	int ret = kstrtouint(buf, 0, &hz);

	if (ret)
		return ret;
	WRITE_ONCE(par->refresh_hz, min(hz, 100U));
	if (hz)
		mod_delayed_work(system_wq, &par->work, 0);
	return n;
}
static DEVICE_ATTR_RW(refresh_hz);

static struct attribute *st_attrs[] = {
	&dev_attr_refresh_hz.attr,
	NULL
};
ATTRIBUTE_GROUPS(st);

static int st_init_panel(struct st7735 *par, struct device *dev, struct gpio_desc *reset)
{
	u8 v;
	u32 madctl = 0;
	int ret;

	if (reset) {
		gpiod_set_value_cansleep(reset, 1);
		usleep_range(20, 100);
		gpiod_set_value_cansleep(reset, 0);
		msleep(120);
	}
	ret = st_cmd(par, ST_SWRESET, NULL, 0);
	if (ret)
		return ret;
	msleep(150);
	ret = st_cmd(par, ST_SLPOUT, NULL, 0);
	if (ret)
		return ret;
	msleep(150);
	v = 0x05;					/* 16 bits per pixel */
	ret = st_cmd(par, ST_COLMOD, &v, 1);
	device_property_read_u32(dev, "alfadelta10010,madctl", &madctl);
	v = madctl;
	ret = ret ?: st_cmd(par, ST_MADCTL, &v, 1);
	ret = ret ?: st_cmd(par, device_property_read_bool(dev, "alfadelta10010,invert") ?
			    ST_INVON : ST_INVOFF, NULL, 0);
	ret = ret ?: st_window(par, ST_CASET, par->xoff, par->xoff + par->width - 1);
	ret = ret ?: st_cmd(par, ST_NORON, NULL, 0);
	ret = ret ?: st_flush(par, 0, par->height - 1);	/* a black frame before the display goes on */
	return ret ?: st_cmd(par, ST_DISPON, NULL, 0);
}

static int st_probe(struct spi_device *spi)
{
	struct device *dev = &spi->dev;
	struct gpio_desc *reset;
	struct fb_info *info;
	struct st7735 *par;
	int ret;

	info = framebuffer_alloc(sizeof(*par), dev);
	if (!info)
		return -ENOMEM;
	par = info->par;
	par->info = info;
	par->spi = spi;
	mutex_init(&par->lock);
	spin_lock_init(&par->dlock);
	INIT_DELAYED_WORK(&par->work, st_work);
	par->dy0 = INT_MAX;
	par->dy1 = -1;
	par->win_y0 = -1;
	par->width = 128;
	par->height = 160;
	device_property_read_u32(dev, "width", &par->width);
	device_property_read_u32(dev, "height", &par->height);
	device_property_read_u32(dev, "x-offset", &par->xoff);
	device_property_read_u32(dev, "y-offset", &par->yoff);
	ret = -EINVAL;
	if (!par->width || !par->height || par->xoff + par->width > 132 || par->yoff + par->height > 162) {
		dev_err(dev, "bad geometry %ux%u+%u+%u\n", par->width, par->height, par->xoff, par->yoff);
		goto err_release;
	}
	par->dc = devm_gpiod_get(dev, "dc", GPIOD_OUT_LOW);
	reset = devm_gpiod_get_optional(dev, "reset", GPIOD_OUT_LOW);
	if (IS_ERR(par->dc) || IS_ERR(reset)) {
		ret = dev_err_probe(dev, PTR_ERR(IS_ERR(par->dc) ? par->dc : reset), "GPIOs\n");
		goto err_release;
	}
	par->bpw16 = spi_is_bpw_supported(spi, 16);
	ret = -ENOMEM;
	if (!par->bpw16) {
		par->txbuf = devm_kmalloc(dev, ST_TXBUF, GFP_KERNEL);
		if (!par->txbuf)
			goto err_release;
	}
	par->size = par->width * par->height * 2;
	par->vmem = alloc_pages_exact(par->size, GFP_KERNEL | __GFP_ZERO);
	if (!par->vmem)
		goto err_release;

	ret = st_init_panel(par, dev, reset);
	if (ret) {
		dev_err(dev, "panel init: %d\n", ret);
		goto err_free;
	}

	info->fbops = &st_ops;
	info->flags = FBINFO_VIRTFB;
	info->screen_buffer = (char *)par->vmem;
	info->pseudo_palette = par->palette;
	strscpy(info->fix.id, "st7735fb", sizeof(info->fix.id));
	info->fix.smem_start = virt_to_phys(par->vmem);
	info->fix.smem_len = par->size;
	info->fix.type = FB_TYPE_PACKED_PIXELS;
	info->fix.visual = FB_VISUAL_TRUECOLOR;
	info->fix.line_length = par->width * 2;
	info->fix.accel = FB_ACCEL_NONE;
	info->var.xres = info->var.xres_virtual = par->width;
	info->var.yres = info->var.yres_virtual = par->height;
	info->var.bits_per_pixel = 16;
	info->var.red.offset = 11;
	info->var.red.length = 5;
	info->var.green.offset = 5;
	info->var.green.length = 6;
	info->var.blue.length = 5;
	info->var.activate = FB_ACTIVATE_NOW;
	info->var.vmode = FB_VMODE_NONINTERLACED;
	spi_set_drvdata(spi, par);
	ret = register_framebuffer(info);
	if (ret)
		goto err_free;
	dev_info(dev, "fb%d: %ux%u RGB565, %u Hz, %s\n", info->node, par->width, par->height,
		 spi->max_speed_hz, par->bpw16 ? "16-bit SPI words" : "byte-swapped copy");
	return 0;

err_free:
	free_pages_exact(par->vmem, par->size);
err_release:
	framebuffer_release(info);
	return ret;
}

static void st_remove(struct spi_device *spi)
{
	struct st7735 *par = spi_get_drvdata(spi);

	unregister_framebuffer(par->info);
	WRITE_ONCE(par->refresh_hz, 0);
	cancel_delayed_work_sync(&par->work);
	free_pages_exact(par->vmem, par->size);
	framebuffer_release(par->info);
}

static const struct of_device_id st_of_match[] = {
	{ .compatible = "alfadelta10010,st7735-fb" },
	{ }
};
MODULE_DEVICE_TABLE(of, st_of_match);

static const struct spi_device_id st_spi_ids[] = {
	{ "st7735-fb" },
	{ }
};
MODULE_DEVICE_TABLE(spi, st_spi_ids);

static struct spi_driver st_driver = {
	.driver = {
		.name = "st7735fb",
		.of_match_table = st_of_match,
		.dev_groups = st_groups,
	},
	.id_table = st_spi_ids,
	.probe = st_probe,
	.remove = st_remove,
};
module_spi_driver(st_driver);

MODULE_DESCRIPTION("Sitronix ST7735 SPI TFT framebuffer (RAM frame, NOMMU mmap)");
MODULE_LICENSE("GPL");
