# Set 1: the UP5K twin's firmware (../../up5k/fw, read-only, unchanged) built for the real core:
# -march=rv32imac_zicsr, F_CLK = the Arty clock. Sandbox only.
#   make -C fw F_CLK=52631579 CFG=1 OUT=$PWD/../build/fw1
UP    := ../../up5k/fw
CROSS ?= $(HOME)/tools/rv64-gcc-elf/bin/riscv64-unknown-elf-
CC    := $(CROSS)gcc
F_CLK ?= 52631579
CFG   ?= 1
PIN_SHA ?= $(shell cat ../PIN)
OUT   ?= ../build/fw$(CFG)
CFLAGS := -march=rv32imac_zicsr -mabi=ilp32 -Os -ffreestanding -fno-builtin -fno-pic -mno-relax -Wall -Wextra \
          -Wno-unused-parameter -DF_CLK=$(F_CLK) -DCFG=$(CFG) -DPIN_SHA='"$(PIN_SHA)"' -I$(UP)
SRC := $(addprefix $(UP)/,crt0.S fn.S main.c t_uart.c t_flash.c t_psram.c t_cache.c)

all: $(OUT).hex $(OUT).bin
$(OUT).elf: $(SRC) $(UP)/hw.h $(UP)/link.ld $(OUT).pattern.S
	@mkdir -p $(dir $@)
	$(CC) $(CFLAGS) -nostdlib -nostartfiles -T $(UP)/link.ld -Wl,--no-warn-rwx-segments -o $@ $(SRC) $(OUT).pattern.S -Wl,-Map=$(OUT).map
$(OUT).pattern.S: $(UP)/gen_pattern.py
	@mkdir -p $(dir $@)
	python3 $(UP)/gen_pattern.py 512 > $@
$(OUT).bin: $(OUT).elf
	$(CROSS)objcopy -O binary $< $@
	$(CROSS)size $<
$(OUT).hex: $(OUT).bin $(UP)/bin2hex.py
	python3 $(UP)/bin2hex.py $< $@
.PHONY: all
