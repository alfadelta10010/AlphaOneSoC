#!/usr/bin/env bash
# Set 2: tests/soc/*.S built with -DMB_UART (frames 0x10-0x13, tests/soc/periph.h) for the Arty. Sandbox.
#   fw/set2.sh <treeroot> <outdir> [prog ...]      default: the programs of the Makefile's MB_FLAGS table + ddr/syscon
# MB_DIV per program as in the root Makefile (MB_FLAGS): uart_echo/irq_stall 4; uart_hello, uart_linux,
# periph_access, syscon_reboot none (the reset divisor; the chip's is 34 -> -DUART_DIV_RESET=34); the rest 1.
# The UART divisor 1 is 52.63 MHz / 16 = 3.29 Mbaud, which an FTDI cannot receive: for the Arty set
# MB_DIV_ARTY (default 29 = the twin's 113,430 baud) replaces every MB_DIV=1/4 so tools/mbterm.py can read the frames.
set -eu
R=${1:?tree root}; OUT=${2:?outdir}; shift 2
CC=${CC:-$HOME/tools/rv64-gcc-elf/bin/riscv64-unknown-elf-gcc}; OC=${OC:-${CC%gcc}objcopy}
DIVA=${MB_DIV_ARTY:-29}
mkdir -p "$OUT/elf" "$OUT/hex"
progs=${*:-"uart_hello uart_echo uart_linux oled_spi keypad irq_stall periph_access clint_decode plic_uart gamepad pwm_linux pwm_timer audio pinmux sd_cs cache_ctl gpio_irq syscon_regs syscon_reboot syscon_fail syscon_wdt syscon_wdt_split syscon_poweroff syscon_pinreset syscon_strap reboot_dirty ddr_flash ddr_sweep"}
for t in $progs; do
  case $t in
    uart_hello|uart_linux|periph_access|syscon_reboot) d=;;     # the reset divisor
    *) d=$DIVA;;
  esac
  fl="-DMB_UART -DUART_DIV_RESET=34"; [ -n "$d" ] && fl="$fl -DMB_DIV=$d"
  case $t in ddr_flash) fl="$fl -DDDR_PT=0";; esac
  $CC -march=rv32imac_zicsr_zifencei -mabi=ilp32 -nostdlib -nostartfiles $fl -T $R/tests/soc/link.ld -I$R/tests/soc \
      $R/tests/soc/$t.S -o "$OUT/elf/$t.elf" 2> "$OUT/elf/$t.cc.log" || { echo "BUILD FAIL $t"; continue; }
  $OC -O verilog -j .text.init -j .text -j .rodata --change-addresses=-0x20000000 "$OUT/elf/$t.elf" "$OUT/hex/$t.hex"
  $OC -O binary -j .text.init -j .text -j .rodata "$OUT/elf/$t.elf" "$OUT/hex/$t.bin"
  echo "built $t div=${d:-reset}"
done
