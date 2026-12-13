/* blkbench: sequential speed of a block device or a file (the SD card through mmc_spi).
 *   blkbench read   PATH KB [BS]   read KB kilobytes in BS-byte read()s (default 16384)
 *   blkbench write  PATH KB [BS]   write KB kilobytes of a pattern (from offset 0), then fsync
 *   blkbench verify PATH KB [BS]   read them back and check the pattern
 * Prints KB/s (KB = 1000 bytes; the fsync counts in write). write overwrites PATH: give it a file
 * on a mounted filesystem, never the raw card. To read from the card and not the page cache,
 * umount and mount again between write and verify.
 * Build (buildroot NOMMU toolchain, BFLT): riscv32-buildroot-linux-uclibc-gcc -O2 -fPIC -static -Wl,-elf2flt=-r -o blkbench blkbench.c */
#include <fcntl.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <time.h>
#include <unistd.h>

static double now(void)
{
	struct timespec ts;

	clock_gettime(CLOCK_MONOTONIC, &ts);
	return ts.tv_sec + ts.tv_nsec * 1e-9;
}

/* the word at byte offset o */
static uint32_t pat(uint32_t o)
{
	return o * 2654435761u ^ 0xA5C3965Au;
}

int main(int argc, char **argv)
{
	unsigned long kb, bs = 16384, total, done = 0, bad = 0;
	const char *mode, *path;
	uint32_t *buf;
	double t0, t;
	int fd, wr;

	if (argc < 4) {
		fprintf(stderr, "usage: %s read|write|verify PATH KB [BS]\n", argv[0]);
		return 2;
	}
	mode = argv[1];
	path = argv[2];
	kb = strtoul(argv[3], NULL, 0);
	if (argc > 4)
		bs = strtoul(argv[4], NULL, 0);
	wr = !strcmp(mode, "write");
	if ((!wr && strcmp(mode, "read") && strcmp(mode, "verify")) || !bs || bs % 4) {
		fprintf(stderr, "bad mode or BS\n");
		return 2;
	}
	total = kb * 1024;
	buf = malloc(bs);
	fd = open(path, wr ? O_WRONLY | O_CREAT | O_TRUNC : O_RDONLY, 0644);
	if (!buf || fd < 0) {
		perror(path);
		return 1;
	}
	t0 = now();
	while (done < total) {
		unsigned long n = total - done < bs ? total - done : bs, i;
		ssize_t r;

		if (wr) {
			for (i = 0; i < n / 4; i++)
				buf[i] = pat(done + 4 * i);
			r = write(fd, buf, n);
		} else {
			r = read(fd, buf, n);
		}
		if (r <= 0) {
			perror(wr ? "write" : "read");
			return 1;
		}
		if (mode[0] == 'v')
			for (i = 0; i < (unsigned long)r / 4; i++)
				if (buf[i] != pat(done + 4 * i))
					bad++;
		done += r;
	}
	if (wr && fsync(fd) < 0) {
		perror("fsync");
		return 1;
	}
	t = now() - t0;
	close(fd);
	printf("%s %s: %lu bytes in %.3f s, %.1f KB/s", mode, path, done, t, done / t / 1000.0);
	if (mode[0] == 'v')
		printf(", %lu bad words %s", bad, bad ? "BAD" : "ok");
	printf("\n");
	return bad ? 1 : 0;
}
