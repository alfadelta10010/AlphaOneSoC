# Memory soak payload (sandbox): make -f fpga/arty/fw/memsoak.mk SW=<repo>/sw LOADER=<loader.bin> OUT=<dir> [FLASH_LEN=0x100000]
# -> $(OUT)/memsoak.bin and $(OUT)/flash.bin (loader + image, padded with xorshift data to FLASH_LEN; the program CRCs those bytes)
SW      ?= ../../../sw
OUT     ?= build/memsoak
FLASH_LEN ?= 0x100000
CROSS   ?= $(HOME)/tools/rv64-gcc-elf/bin/riscv64-unknown-elf-
LOADER ?= $(SW)/../build/sw/loader/loader.bin   # the shipped loader built by sw/Makefile (make -C sw loader)
HERE    := $(dir $(lastword $(MAKEFILE_LIST)))
ARCH    := -march=rv32imac_zicsr_zifencei -mabi=ilp32
all: $(OUT)/flash.bin
$(OUT)/memsoak.elf: $(HERE)memsoak.c
	@mkdir -p $(OUT)
	$(CROSS)gcc $(ARCH) -mcmodel=medany -O2 -Wall -Wextra -I$(SW)/common -DFLASH_LEN=$(FLASH_LEN) $(EXTRA) -ffreestanding -fno-builtin \
	  -nostartfiles -static -Wl,--no-warn-rwx-segments -T $(SW)/common/payload.ld \
	  $(addprefix $(SW)/common/,crt0.S trap_entry.S trap.c uart.c exit.c) $< -lgcc -o $@
$(OUT)/memsoak.bin: $(OUT)/memsoak.elf
	$(CROSS)objcopy -O binary $< $@
$(OUT)/flash.bin: $(OUT)/memsoak.bin
	python3 $(SW)/tools/mkflash.py --loader $(LOADER) --image $(OUT)/memsoak.bin --entry 0x80000000 --out $(OUT)/flash.hex --bin $(OUT)/flash0.bin
	python3 $(HERE)padflash.py $(OUT)/flash0.bin $@ $(FLASH_LEN)
