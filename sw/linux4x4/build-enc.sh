#!/bin/bash
# The Arty kernel (ENC28J60 + SD card + ST7735S TFT on the SPI bus): a copy of the built v13 6.8-rc1 tree (README.txt) with the GPIO interrupt
# controller (irqchip/), the SPI host driver (spi/: spi-alphaone.c and its raw API header), the ENC28J60 fast-SPI patch (on that raw API),
# the mmc_spi patch (its data stage on that raw API, a table-free CRC16), the TFT framebuffer driver (fb/st7735fb.c) and kernel-enc.config (kernel.config + networking, IP autoconfig by DHCP, ENC28J60, MMC block + FAT, fbdev),
# then arty-enc28j60.dtb (and -spibench.dtb). The initramfs is the rootfs cpio with a second cpio after it holding
# /usr/bin/spibench, fbbench and blkbench (built with buildroot's NOMMU toolchain) and this image's /etc/init.d/rcS
# (rcS: the base one plus a CRNG seed at boot). Pack with pack-enc.sh.
# Run on the sandbox (heavy: through its slot gate).
#   ENC_KSRC       the built v13 kernel tree          (default $HOME/v13/lx/linux-6.8-rc1)
#   ENC_WORK       work dir: lx/ (the copy), the DTB, tools/  (default $HOME/enc-work)
#   ENC_INITRAMFS  the rootfs cpio                    (default: sw/linux/recipe/build.sh's, $LINUX_WORK/deliver/rootfs.cpio)
#   BR_CC          the tools' compiler                (default $LINUX_WORK/br/output/host/bin/riscv32-buildroot-linux-uclibc-gcc)
#   CROSS_COMPILE  (default riscv64-unknown-elf-), JOBS (default 3)
set -euo pipefail
R=$(cd "$(dirname "$0")" && pwd); TOP=$(cd "$R/../.." && pwd)
KSRC=${ENC_KSRC:-$HOME/v13/lx/linux-6.8-rc1}; W=${ENC_WORK:-$HOME/enc-work}; L=$W/lx
K="make -C $L ARCH=riscv CROSS_COMPILE=${CROSS_COMPILE:-riscv64-unknown-elf-}"
mkdir -p "$W/dts"
[ -d "$L" ] || cp -a "$KSRC" "$L"
cp "$R/irqchip/irq-alphaone-gpio.c" "$L/drivers/irqchip/"
grep -q ALPHAONE_GPIO_INTC "$L/drivers/irqchip/Kconfig" || patch -d "$L" -p1 < "$R/irqchip/kbuild.patch"
cp "$R/spi/spi-alphaone.c" "$L/drivers/spi/"; cp "$R/spi/alphaone-spi.h" "$L/include/linux/spi/"
grep -q SPI_ALPHAONE "$L/drivers/spi/Kconfig" || patch -d "$L" -p1 < "$R/spi/kbuild.patch"
cp "$KSRC/drivers/net/ethernet/microchip/enc28j60.c" "$L/drivers/net/ethernet/microchip/"	# pristine, then the patch
patch -d "$L" -p1 < "$R/enc28j60-fastspi.patch"
cp "$KSRC/drivers/mmc/host/mmc_spi.c" "$L/drivers/mmc/host/"			# pristine, then the patch
patch -d "$L" -p1 < "$R/mmc_spi-fastspi.patch"
cp "$R/fb/st7735fb.c" "$L/drivers/video/fbdev/"
grep -q FB_ST7735_ALPHAONE "$L/drivers/video/fbdev/Kconfig" || patch -d "$L" -p1 < "$R/fb/kbuild.patch"
# the tools and rcS, as a second cpio after the rootfs (the kernel unpacks concatenated archives, a later file over an earlier)
LW=${LINUX_WORK:-$HOME/linux-work}; BRCC=${BR_CC:-$LW/br/output/host/bin/riscv32-buildroot-linux-uclibc-gcc}
mkdir -p "$W/tools"; : > "$W/tools/list"
for t in spibench fbbench blkbench; do
	"$BRCC" -O2 -Wall -fPIC -static -Wl,-elf2flt=-r -o "$W/tools/$t" "$R/$t/$t.c"
	echo "file /usr/bin/$t $W/tools/$t 0755 0 0" >> "$W/tools/list"
done
echo "file /etc/init.d/rcS $R/rcS 0755 0 0" >> "$W/tools/list"
${HOSTCC:-cc} -O2 -o "$W/tools/gen_init_cpio" "$L/usr/gen_init_cpio.c"	# host tool, built directly (no kbuild before .config)
"$W/tools/gen_init_cpio" "$W/tools/list" > "$W/tools/tools.cpio"
cat "${ENC_INITRAMFS:-$LW/deliver/rootfs.cpio}" "$W/tools/tools.cpio" > "$W/rootfs-tools.cpio"
cp "$R/kernel-enc.config" "$L/.config"
"$L/scripts/config" --file "$L/.config" --set-str INITRAMFS_SOURCE "$W/rootfs-tools.cpio"
$K olddefconfig
nice -n 10 $K -j"${JOBS:-3}" Image
cp "$TOP/docs/alphaone-4x4.dts" "$TOP/docs/devicetree-4x4.dtsi" "$R"/arty-enc28j60*.dts "$W/dts/"
for d in arty-enc28j60 arty-enc28j60-spibench; do dtc -I dts -O dtb -o "$W/$d.dtb" "$W/dts/$d.dts"; done
ls -l "$L/arch/riscv/boot/Image" "$W"/arty-enc28j60*.dtb
