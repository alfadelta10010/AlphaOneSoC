#!/bin/bash
# Flash image for the Arty + ENC28J60 kernel (after build-enc.sh), laid out as pack-v13.sh:
# Image at 0x8000_0000, sw/linux/recipe/stub.S on the next 4 KB after _end, the DTB 4 KB after the stub.
#   pack-enc.sh <loader.bin> [dtb]   loader: sw's loader built with LOADER_DEFS=-DCACHE_CTL_VAL=5 (cache + PSRAM burst) or 0
#   ENC_WORK as in build-enc.sh; output $ENC_WORK/out/flash.bin (and .hex) for fpga/arty/scripts/board/lxrun.py
#   STUB_CS_HIGH   the OUT bits the stub raises before SPICTL.EN (default 0x61: ENC28J60, SD and TFT CS#)
set -euo pipefail
R=$(cd "$(dirname "$0")" && pwd); TOP=$(cd "$R/../.." && pwd)
W=${ENC_WORK:-$HOME/enc-work}; L=$W/lx; O=$W/out; mkdir -p "$O"
LOADER=${1:?loader.bin}; DTB=${2:-$W/arty-enc28j60.dtb}
cc=${CROSS_COMPILE:-riscv64-unknown-elf-}
BASE=0x80000000
END=$(awk '$3=="_end"{print $1}' "$L/System.map")
STUB_OFF=$(( (0x$END - BASE + 0xfff) & ~0xfff )); DTB_OFF=$((STUB_OFF + 0x1000))
${cc}gcc -march=rv32imac_zicsr_zifencei_zihintpause -mabi=ilp32 -nostdlib -Wl,-Ttext=$((BASE + STUB_OFF)) -Wl,-N \
    -DDTB_ADDR=$((BASE + DTB_OFF)) -DKERNEL_ADDR=$BASE -DSTUB_CS_HIGH=${STUB_CS_HIGH:-0x61} \
    -o "$O/stub.elf" "$TOP/sw/linux/recipe/stub.S"
${cc}objcopy -O binary "$O/stub.elf" "$O/stub.bin"
python3 - "$O/stub.bin" "$DTB" "$L/arch/riscv/boot/Image" "$O/blob.bin" $STUB_OFF $DTB_OFF <<'PY'
import sys
stub, dtb, img = [open(a, "rb").read() for a in sys.argv[1:4]]
out = sys.argv[4]; so, do = int(sys.argv[5]), int(sys.argv[6])
assert len(img) <= so and len(stub) <= 0x1000 and len(dtb) <= 0x10000
b = bytearray(do + len(dtb)); b[:len(img)] = img; b[so:so + len(stub)] = stub; b[do:do + len(dtb)] = dtb
open(out, "wb").write(bytes(b))
PY
python3 "$TOP/sw/tools/mkflash.py" --loader "$LOADER" --image "$O/blob.bin" --load $BASE --entry $((BASE + STUB_OFF)) \
    --out "$O/flash.hex" --bin "$O/flash.bin"
