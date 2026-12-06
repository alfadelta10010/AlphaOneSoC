/* fbbench: frame rate of a framebuffer through its update paths (sw/linux4x4/fb/st7735fb.c).
 *   fbbench [DEV [FRAMES]]     (default /dev/fb0, 20)
 * 1. mmap + draw + FBIOPAN_DISPLAY: moving colour bands drawn in the mapping, each frame shown by
 *    a pan (the driver sends the whole frame before the ioctl returns);
 * 2. FBIOPAN_DISPLAY alone: the flush itself;
 * 3. write() of whole frames from a buffer; 4. write() of 16-row bands;
 * then leaves 8 vertical colour bars (white yellow cyan green magenta red blue black, left to
 * right) on the panel. Prints frames per second and milliseconds per update.
 * Build (buildroot NOMMU toolchain, BFLT): riscv32-buildroot-linux-uclibc-gcc -O2 -fPIC -static -Wl,-elf2flt=-r -o fbbench fbbench.c */
#include <fcntl.h>
#include <linux/fb.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/ioctl.h>
#include <sys/mman.h>
#include <time.h>
#include <unistd.h>

static const uint16_t bars[8] = {0xFFFF, 0xFFE0, 0x07FF, 0x07E0, 0xF81F, 0xF800, 0x001F, 0x0000};

static double now(void)
{
	struct timespec ts;

	clock_gettime(CLOCK_MONOTONIC, &ts);
	return ts.tv_sec + ts.tv_nsec * 1e-9;
}

static void report(const char *what, int n, double t)
{
	printf("%s: %d in %.3f s, %.1f /s, %.1f ms each\n", what, n, t, n / t, t * 1e3 / n);
}

/* horizontal bands 20 rows high, moved down 8 rows per frame; two pixels per store */
static void bands(uint16_t *p, unsigned int w, unsigned int h, unsigned int ll, int f)
{
	for (unsigned int y = 0; y < h; y++) {
		uint32_t c = bars[((y + 8 * f) / 20) & 7], *q = (uint32_t *)((char *)p + y * ll);

		c |= c << 16;
		for (unsigned int x = 0; x < w / 2; x++)
			q[x] = c;
	}
}

static void vbars(uint16_t *p, unsigned int w, unsigned int h, unsigned int ll)
{
	for (unsigned int y = 0; y < h; y++)
		for (unsigned int x = 0; x < w; x++)
			((uint16_t *)((char *)p + y * ll))[x] = bars[x * 8 / w];
}

int main(int argc, char **argv)
{
	const char *dev = argc > 1 ? argv[1] : "/dev/fb0";
	int frames = argc > 2 ? atoi(argv[2]) : 20, f;
	struct fb_var_screeninfo var;
	struct fb_fix_screeninfo fix;
	uint16_t *fb, *buf;
	double t0;
	size_t size;
	int fd;

	fd = open(dev, O_RDWR);
	if (fd < 0 || ioctl(fd, FBIOGET_VSCREENINFO, &var) < 0 || ioctl(fd, FBIOGET_FSCREENINFO, &fix) < 0) {
		perror(dev);
		return 1;
	}
	if (var.bits_per_pixel != 16 || frames < 1) {
		fprintf(stderr, "%s: %u bpp, only 16 handled\n", dev, var.bits_per_pixel);
		return 1;
	}
	size = (size_t)fix.line_length * var.yres;
	printf("%s: %s %ux%u, %u bpp, line %u bytes, frame %zu bytes\n", dev, fix.id, var.xres, var.yres,
	       var.bits_per_pixel, fix.line_length, size);

	fb = mmap(NULL, size, PROT_READ | PROT_WRITE, MAP_SHARED, fd, 0);
	if (fb == MAP_FAILED) {
		perror("mmap");
	} else {
		t0 = now();
		for (f = 0; f < frames; f++) {
			bands(fb, var.xres, var.yres, fix.line_length, f);
			if (ioctl(fd, FBIOPAN_DISPLAY, &var) < 0) {
				perror("FBIOPAN_DISPLAY");
				return 1;
			}
		}
		report("mmap + draw + pan", frames, now() - t0);
		t0 = now();
		for (f = 0; f < frames; f++)
			ioctl(fd, FBIOPAN_DISPLAY, &var);
		report("pan only (flush)", frames, now() - t0);
	}

	buf = malloc(size);
	if (!buf)
		return 1;
	t0 = now();
	for (f = 0; f < frames; f++) {
		bands(buf, var.xres, var.yres, fix.line_length, -f);
		if (pwrite(fd, buf, size, 0) != (ssize_t)size) {
			perror("write");
			return 1;
		}
	}
	report("draw + write frame", frames, now() - t0);
	t0 = now();
	for (f = 0; f < frames; f++)
		pwrite(fd, buf, size, 0);
	report("write frame only", frames, now() - t0);
	t0 = now();
	for (f = 0; f < frames; f++) {
		unsigned int y = (f * 16) % (var.yres - 15);

		pwrite(fd, (char *)buf + y * fix.line_length, 16 * fix.line_length, y * fix.line_length);
	}
	report("write 16 rows", frames, now() - t0);

	vbars(buf, var.xres, var.yres, fix.line_length);
	pwrite(fd, buf, size, 0);
	printf("panel: 8 vertical bars, white yellow cyan green magenta red blue black, left to right\n");
	return 0;
}
