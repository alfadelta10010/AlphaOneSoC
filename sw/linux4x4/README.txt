V13: NOMMU M-mode Linux 6.8-rc1 on the 4x4 RTL (a732aaa) in the Verilator bench.
kernel.config  full kernel config (drivers: 8250_of, SIFIVE_PLIC, DW_WATCHDOG, GPIO_GENERIC_PLATFORM,
               PINCTRL_SINGLE, PWM_SIFIVE, SPI_OC_TINY, MMC_SPI; no earlycon in the built-in cmdline)
recipe-changes.diff  the config change against the earlier recipe's kernel.config
bench-noearlycon.dts BENCH-ONLY overlay: docs/alphaone-4x4.dts with "earlycon=uart8250,mmio,0x10000000 " removed from bootargs, nothing else
script.txt     the typed session; boot-a.sh how boot (a) was run; pack-v13.sh how the payload was packed
Kernel source: the 6.8-rc1 snapshot with cnlohr buildroot 851edd24's patches 0001/0002 and the recipe's 0003 HZ_30, built with gcc 14.2; rootfs.cpio from the earlier recipe.
Loader: LOADER_DEFS=-DCACHE_CTL_VAL=5 (cache + PSRAM burst) or 0.

Arty + ENC28J60 (12-03, fpga/arty/README.md "ENC28J60 Ethernet"):
irqchip/       alphaone-gpio-intc: the GPIO input-change interrupt (PLIC 4) as an irqchip (edge types; the
               both-edges latch filtered by the pin level), kbuild.patch adds it to drivers/irqchip of 6.8-rc1
arty-enc28j60.dts   board DT on top of docs/alphaone-4x4.dts (12-06: the shared bus, fpga/arty/README.md "Shared SPI
               bus"): gpio_intc; enc28j60 on CS# 0 (INT# ui_in[7] falling, writes 13.16 MHz); the SD card on CS# 1,
               mode 0; the ST7735S TFT on CS# 2 as fb0 (D/C OUT bit 2); receives capped at 8.77 MHz; bootargs ip=dhcp
kernel-enc.config   kernel.config + NET/INET/IP_PNP_DHCP + ENC28J60 + ALPHAONE_GPIO_INTC + SPI_ALPHAONE (instead of
               SPI_OC_TINY) + SPI_SPIDEV (no IPv6, no wireless); 12-06: + BLOCK, MMC_BLOCK, MSDOS partitions,
               FAT/VFAT, FB + FB_DEVICE + FB_ST7735_ALPHAONE (no fbcon)
build-enc.sh, pack-enc.sh   build the kernel and DTBs from the v13 tree, pack them behind the loader (stub.S sets SPICTL.EN)
spi/           spi-alphaone (12-04): polled SPI host for the GPIO block's tiny_spi engine, word-wide loops, a receive
               SCK cap (alfadelta10010,rx-max-frequency), and a raw API (alphaone-spi.h, short path inline) for
               drivers with many tiny accesses; kbuild.patch adds it to drivers/spi. DT: compatible
               "alfadelta10010,alphaone-spi" before "opencores,tiny-spi-rtlsvn2" (arty-enc28j60.dts)
enc28j60-fastspi.patch   the ENC28J60 driver's four SPI primitives on that raw API when the host is spi-alphaone
spibench/      spibench.c: spidev throughput and per-message cost (BFLT, buildroot toolchain); for
               arty-enc28j60-spibench.dts, which puts a spare device on CS# 2 (the TFT's) to bind to spidev
mmc_spi-fastspi.patch   mmc_spi's data stage on spi-alphaone's raw API (alphaone_spi_raw_held) and a table-free
               CRC16: SD raw reads 86 -> 204 KB/s
fb/            st7735fb: fbdev for the ST7735S on SPI (RGB565 frame in RAM, mmap'd directly on NOMMU; flushed by
               write(), FBIOPAN_DISPLAY, deferred after fb_* drawing, or the refresh_hz attribute's timer), sent
               as 16-bit SPI words; kbuild.patch adds it to drivers/video/fbdev
fbbench/, blkbench/   framebuffer update rates; sequential block/file read, write and verify speed (BFLT). build-enc.sh
               puts both, with spibench, in /usr/bin through a second initramfs cpio
rcS            this image's /etc/init.d/rcS (12-13): the base one (sw/linux/recipe/overlay) plus a background
               /dev/random read that seeds the CRNG in ~10 s, not 7-9 minutes; in the same second cpio, over the base one
