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
arty-enc28j60.dts   board DT on top of docs/alphaone-4x4.dts: gpio_intc, enc28j60 on CS 0 (INT# ui_in[7] falling,
               8.77 MHz), RST# hog on OUT bit 6, bootargs ip=dhcp
kernel-enc.config   kernel.config + NET/INET/IP_PNP_DHCP + ENC28J60 + ALPHAONE_GPIO_INTC (no IPv6, no wireless)
build-enc.sh, pack-enc.sh   build the kernel and DTB from the v13 tree, pack them behind the loader (stub.S sets SPICTL.EN)
