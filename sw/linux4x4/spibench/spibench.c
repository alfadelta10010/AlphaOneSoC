/* spibench: SPI host throughput and per-message cost through spidev.
 *   spibench DEV MODE SIZE COUNT [HZ]
 *   MODE tx | rx | txrx: COUNT messages of one SIZE-byte transfer (SIZE <= spidev bufsiz, 4096)
 *        wr:             COUNT messages of a 1-byte TX transfer then a SIZE-byte RX transfer,
 *                        the shape of spi_write_then_read() (ENC28J60 register reads)
 *   HZ   SCK cap for the messages (default: the device's spi-max-frequency)
 * Prints bytes moved, time, KB/s and microseconds per message.
 * Build (buildroot NOMMU toolchain, BFLT): riscv32-buildroot-linux-uclibc-gcc -O2 -fPIC -static -Wl,-elf2flt=-r -o spibench spibench.c
 * Bind a free chip select first, e.g. for a DT child "alfadelta10010,spi-bench" at reg 1:
 *   echo spidev > /sys/bus/spi/devices/spi0.1/driver_override
 *   echo spi0.1 > /sys/bus/spi/drivers/spidev/bind */
#include <fcntl.h>
#include <linux/spi/spidev.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/ioctl.h>
#include <time.h>
#include <unistd.h>

static double now(void)
{
	struct timespec ts;

	clock_gettime(CLOCK_MONOTONIC, &ts);
	return ts.tv_sec + ts.tv_nsec * 1e-9;
}

int main(int argc, char **argv)
{
	struct spi_ioc_transfer tr[2];
	unsigned int size, count, hz = 0, i, n = 1;
	unsigned char *tx, *rx;
	const char *mode;
	double t0, t;
	int fd;

	if (argc < 5) {
		fprintf(stderr, "usage: %s DEV tx|rx|txrx|wr SIZE COUNT [HZ]\n", argv[0]);
		return 2;
	}
	mode = argv[2];
	size = strtoul(argv[3], NULL, 0);
	count = strtoul(argv[4], NULL, 0);
	if (argc > 5)
		hz = strtoul(argv[5], NULL, 0);
	fd = open(argv[1], O_RDWR);
	if (fd < 0) {
		perror(argv[1]);
		return 1;
	}
	tx = malloc(size + 1);
	rx = malloc(size + 1);
	if (!tx || !rx || !size)
		return 1;
	for (i = 0; i < size; i++)
		tx[i] = i * 37 + 11;
	memset(tr, 0, sizeof(tr));
	tr[0].len = size;
	tr[0].speed_hz = tr[1].speed_hz = hz;
	tr[0].bits_per_word = tr[1].bits_per_word = 8;
	if (!strcmp(mode, "tx")) {
		tr[0].tx_buf = (unsigned long)tx;
	} else if (!strcmp(mode, "rx")) {
		tr[0].rx_buf = (unsigned long)rx;
	} else if (!strcmp(mode, "txrx")) {
		tr[0].tx_buf = (unsigned long)tx;
		tr[0].rx_buf = (unsigned long)rx;
	} else if (!strcmp(mode, "wr")) {
		tr[0].tx_buf = (unsigned long)tx;
		tr[0].len = 1;
		tr[1].rx_buf = (unsigned long)rx;
		tr[1].len = size;
		n = 2;
	} else {
		fprintf(stderr, "bad mode %s\n", mode);
		return 2;
	}
	t0 = now();
	for (i = 0; i < count; i++)
		if (ioctl(fd, SPI_IOC_MESSAGE(n), tr) < 0) {
			perror("SPI_IOC_MESSAGE");
			return 1;
		}
	t = now() - t0;
	printf("%s size %u x %u: %.3f s, %.1f KB/s, %.1f us/message\n", mode, size, count, t,
	       (double)size * count / t / 1000.0, t * 1e6 / count);
	return 0;
}
