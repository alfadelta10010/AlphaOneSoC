#!/usr/bin/env bash
# WO-A2 C2: the class C programs of tests/soc exactly as the pins bench builds them (scripts/gl/build_isa.sh part D:
# -DMB_UART -DUART_DIV_RESET=34, MB_DIV 1 / 4 / reset divisor), NOT with the Arty's MB_DIV 29: the bench actor decodes the
# mailbox frames at any baud, so the programs keep the simulation's timing.
#   build_fw.sh <treeroot> <outdir> [label ...]      default: every row below
set -eu
R=${1:?tree root}; OUT=${2:?outdir}; shift 2
CC=${CC:-$HOME/tools/rv64-gcc-elf/bin/riscv64-unknown-elf-gcc}; OC=${OC:-${CC%gcc}objcopy}
FLAGS="-march=rv32imac_zicsr_zifencei -mabi=ilp32 -nostdlib -nostartfiles"
mkdir -p "$OUT/elf" "$OUT/hex"
ROWS='uart_hello|uart_hello|-||
periph_access|periph_access|-||
syscon_strap|syscon_strap|1||
syscon_poweroff|syscon_poweroff|1||
syscon_pinreset|syscon_pinreset|1||
pinmux|pinmux|1||
reboot_dirty|reboot_dirty|1||
pwm_linux|pwm_linux|1||
audio|audio|1||
irq_stall|irq_stall|4||
gamepad|gamepad|1||
gpio_irq|gpio_irq|1|-DIP_CLEAR_FIRST|
sd_cs|sd_cs|1||
plic_uart|plic_uart|4||
oled_spi|oled_spi|1||'
want=" $* "
while IFS='|' read -r label t div cf pa; do
  [ -n "$label" ] || continue
  [ $# -eq 0 ] || case "$want" in *" $label "*) ;; *) continue;; esac
  df="-DMB_UART -DUART_DIV_RESET=34"; [ "$div" != - ] && df="$df -DMB_DIV=$div"
  $CC $FLAGS $df $cf -T $R/tests/soc/link.ld -I$R/tests/soc $R/tests/soc/$t.S -o "$OUT/elf/$label.elf"
  $OC -O verilog -j .text.init -j .text -j .rodata --change-addresses=-0x20000000 "$OUT/elf/$label.elf" "$OUT/hex/$label.hex"
  $OC -O binary -j .text.init -j .text -j .rodata "$OUT/elf/$label.elf" "$OUT/hex/$label.bin"
  echo "built $label div=$div"
done <<< "$ROWS"
