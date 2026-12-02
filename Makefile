# FyraCore RV32IMCA+Zicsr+Zifencei — Build & Test Makefile
# Usage:
#   make test-all        — Run all component + CPU tests
#   make test-alu        — Run ALU testbench
#   make test-cpu        — Compile and run CPU with default program
#   make asm FILE=x.S    — Assemble and run any .S file
#   make benchmarks      — Run all benchmark programs
#   make clean           — Remove build artifacts

IVERILOG   := iverilog
VVP        := vvp
TOOLCHAIN  := riscv64-unknown-elf-
MARCH      := rv32imac
MABI       := ilp32

SRC_DIR    := src
TB_DIR     := tb
BUILD_DIR  := build
TESTS_DIR  := tests
SCRIPTS_DIR:= scripts

# The chip clock (docs/boot-contract-4x4.md section 4). The benches that model the chip's own
# timing take it from here: the SD card and SPI bus through the SoC (test-soc-spi), the SPI,
# gamepad and PWM unit benches, the DDR capture sweeps, the PSRAM burst run at the chip clock.
# CHIP_TCLK_NS is the period in ns, CHIP_HALF_PS half of it in ps (the +CLK_HALF_PS plusarg).
CHIP_HZ      := 52631579
CHIP_TCLK_NS := 19.0
CHIP_HALF_PS := 9500
CHIP_DEFS    := -DCHIP_HZ=$(CHIP_HZ) -DCHIP_TCLK_NS=$(CHIP_TCLK_NS)
# tb_soc_periph's clock for test-soc-periph (20 ns: the SSD1331 checks in real time); set it to
# $(CHIP_TCLK_NS) to run the peripheral programs at the chip clock.
SOC_PERIPH_TCLK_NS ?= 20.0

# All source files for full CPU build
SRC_FILES  := $(SRC_DIR)/alu.v \
              $(SRC_DIR)/branchCtrl.v \
              $(SRC_DIR)/clint.v \
              $(SRC_DIR)/compressed_decoder.v \
              $(SRC_DIR)/controller.v \
              $(SRC_DIR)/csr.v \
              $(SRC_DIR)/decoder.v \
              $(SRC_DIR)/fyracore.v \
              $(SRC_DIR)/muldiv.v \
              $(SRC_DIR)/pmp.v \
              $(SRC_DIR)/regFile.v \
              $(SRC_DIR)/rf_top.v \
              $(SRC_DIR)/regs.v \
              $(SRC_DIR)/signExt.v

# Phony targets
.PHONY: all test-all test-components test-cpu benchmarks clean help \
        test-alu test-branchctrl test-decoder test-signext test-controller \
        test-regfile test-csr test-compressed test-muldiv test-pmp test-clint test-syscon test-cache test-seeds \
        test-qspi test-qspi-burst test-qspi-ddr-sweep test-pmod-dtr test-uart test-uart-smoke test-gpio test-spi test-plic test-gamepad test-gamepad-model test-pwm test-pinmux test-soc-periph test-syscon-soc test-soc-spi \
        test-wrapper test-wrapper-soc test-gl asm bounds-qspi \
        rivercore-build rivercore-test lint verilator-build verilator-test

all: test-all

help:
	@echo "FyraCore Build System"
	@echo "====================="
	@echo ""
	@echo "Component tests:"
	@echo "  make test-alu          Run ALU testbench"
	@echo "  make test-branchctrl   Run branch controller testbench"
	@echo "  make test-decoder      Run decoder testbench"
	@echo "  make test-signext      Run sign-extension testbench"
	@echo "  make test-controller   Run controller testbench"
	@echo "  make test-regfile      Run register file testbench"
	@echo "  make test-csr          Run CSR testbench"
	@echo "  make test-syscon       Run syscon + watchdog testbench"
	@echo "  make test-compressed   Run compressed decoder testbench"
	@echo "  make test-qspi         Run memory controller + QSPI engine testbench"
	@echo "  make test-uart         Run UART testbench"
	@echo "  make test-gpio         Run the GPIO + SPI register and pin testbench"
	@echo "  make test-spi          Run the SPI controller bench (timing model, MISO probe, round-trip sweep)"
	@echo "  make test-soc-periph   Run the peripheral programs through the whole SoC"
	@echo "  make test-plic         Run the PLIC spec-model bench"
	@echo "  make test-gamepad|test-pwm|test-pinmux  Run the new peripheral spec-model benches"
	@echo "  make test-soc-spi      Run the SD card and shared-bus programs through the SoC at the chip clock (CHIP_HZ)"
	@echo "  make test-syscon-soc   Run syscon (reboot, strap, fail, watchdog) through the whole SoC"
	@echo "  make test-wrapper      Run the TinyTapeout top level, pins only"
	@echo "  make test-gl NETLIST=.. PDK_ROOT=..  One tt_pins run on a gate-level netlist (smoke)"
	@echo "  make test-components   Run all component tests"
	@echo ""
	@echo "CPU tests:"
	@echo "  make test-cpu          Compile full CPU (syntax check)"
	@echo "  make asm FILE=test.S   Assemble and run any .S file"
	@echo "  make benchmarks        Run all test programs"
	@echo ""
	@echo ""
	@echo "River Core integration:"
	@echo "  make rivercore-build          Build river_core testbench"
	@echo "  make rivercore-test HEX=f.hex Run test with river_core dump"
	@echo ""
	@echo "  make test-all          Run everything"
	@echo "  make clean             Remove build artifacts"

$(BUILD_DIR):
	@mkdir -p $(BUILD_DIR)

# Run a unit testbench: $(1) the simulator, $(2) its plusargs, $(3) a suffix
# for the log. The target fails unless the run exits 0 (a $fatal exits 1,
# which a pipe through tee used to hide), prints a PASS line, and prints no
# FAIL, TIMEOUT, ERROR or FATAL line. The testbenches print FAIL/TIMEOUT
# lines and then $finish, which exits 0, and one that ends early or checks
# nothing prints no PASS, so the exit status alone is not enough either.
run_tb = cd $(BUILD_DIR) && { $(VVP) -n $(1) $(2) > $(1)$(3).log 2>&1; rc=$$?; cat $(1)$(3).log; \
         [ $$rc -eq 0 ] && grep -q '^PASS' $(1)$(3).log && ! grep -qE '^(FAIL|TIMEOUT|ERROR|FATAL)' $(1)$(3).log; }

# ============================================================
#  Component Testbenches
# ============================================================

test-alu: $(BUILD_DIR)
	@echo "=== Testing ALU ==="
	@$(IVERILOG) -o $(BUILD_DIR)/tb_alu $(SRC_DIR)/alu.v $(SRC_DIR)/branchCtrl.v $(TB_DIR)/tb_alu.v
	@$(call run_tb,tb_alu)

test-branchctrl: $(BUILD_DIR)
	@echo "=== Testing Branch Controller ==="
	@$(IVERILOG) -o $(BUILD_DIR)/tb_branchCtrl $(SRC_DIR)/branchCtrl.v $(TB_DIR)/tb_branchCtrl.v
	@$(call run_tb,tb_branchCtrl)

test-decoder: $(BUILD_DIR)
	@echo "=== Testing Decoder ==="
	@$(IVERILOG) -o $(BUILD_DIR)/tb_decoder $(SRC_DIR)/decoder.v $(TB_DIR)/tb_decoder.v
	@$(call run_tb,tb_decoder)
	@$(IVERILOG) -o $(BUILD_DIR)/tb_rf_fields $(SRC_DIR)/decoder.v $(SRC_DIR)/compressed_decoder.v \
		$(TB_DIR)/tb_rf_fields.v
	@$(call run_tb,tb_rf_fields)

test-signext: $(BUILD_DIR)
	@echo "=== Testing Sign Extension ==="
	@$(IVERILOG) -o $(BUILD_DIR)/tb_signExt $(SRC_DIR)/signExt.v $(TB_DIR)/tb_signExt.v
	@$(call run_tb,tb_signExt)

test-controller: $(BUILD_DIR)
	@echo "=== Testing Controller ==="
	@$(IVERILOG) -o $(BUILD_DIR)/tb_controller $(SRC_DIR)/controller.v $(TB_DIR)/tb_controller.v
	@$(call run_tb,tb_controller)

test-regfile: $(BUILD_DIR)
	@echo "=== Testing Register File ==="
	@$(IVERILOG) -o $(BUILD_DIR)/tb_regFile $(SRC_DIR)/regFile.v $(SRC_DIR)/rf_top.v $(TB_DIR)/tb_regFile.v
	@$(call run_tb,tb_regFile)
	@$(call run_tb,tb_regFile,+RF_X,_x)
	@$(call run_tb,tb_regFile,+RF_X +RF_COLLIDE_X,_cx)

test-csr: $(BUILD_DIR)
	@echo "=== Testing CSR ==="
	@$(IVERILOG) -o $(BUILD_DIR)/tb_csr $(SRC_DIR)/csr.v $(TB_DIR)/tb_csr.v
	@$(call run_tb,tb_csr)
	@$(IVERILOG) -o $(BUILD_DIR)/tb_inc64 -s tb_inc64 $(SRC_DIR)/csr.v $(TB_DIR)/tb_inc64.v
	@$(call run_tb,tb_inc64)

test-compressed: $(BUILD_DIR)
	@echo "=== Testing Compressed Decoder ==="
	@$(IVERILOG) -o $(BUILD_DIR)/tb_cdec $(SRC_DIR)/compressed_decoder.v $(TB_DIR)/tb_compressed_decoder.v
	@$(call run_tb,tb_cdec)

test-muldiv: $(BUILD_DIR)
	@echo "=== Testing MulDiv Unit ==="
	@$(IVERILOG) -o $(BUILD_DIR)/tb_muldiv $(SRC_DIR)/muldiv.v $(TB_DIR)/tb_muldiv.v
	@$(call run_tb,tb_muldiv)

test-pmp: $(BUILD_DIR)
	@echo "=== Testing PMP checker ==="
	@$(IVERILOG) -o $(BUILD_DIR)/tb_pmp $(SRC_DIR)/pmp.v $(TB_DIR)/tb_pmp.v
	@$(call run_tb,tb_pmp)

test-clint: $(BUILD_DIR)
	@echo "=== Testing CLINT ==="
	@$(IVERILOG) -o $(BUILD_DIR)/tb_clint $(SRC_DIR)/clint.v $(SRC_DIR)/csr.v $(TB_DIR)/tb_clint.v
	@$(call run_tb,tb_clint)

test-syscon: $(BUILD_DIR)
	@echo "=== Testing syscon + watchdog ==="
	@$(IVERILOG) -I $(TB_DIR) -o $(BUILD_DIR)/tb_syscon $(SRC_DIR)/syscon.v $(TB_DIR)/tb_syscon.v
	@$(call run_tb,tb_syscon)

# The seeded random unit benches, once per seed: make test-seeds SEEDS="1 2 3".
# Each bench prints its seed; rerun one failure with its +SEED=.
SEEDS ?= 1 2 3 4 5 6 7 8
SEEDED := tb_alu tb_branchCtrl tb_signExt tb_decoder tb_csr tb_muldiv tb_pmp tb_clint tb_syscon tb_uart tb_gpio tb_spi tb_plic tb_gamepad tb_pwm tb_pinmux
test-seeds: test-alu test-branchctrl test-signext test-decoder test-csr test-muldiv test-pmp test-clint test-syscon test-uart test-gpio test-spi test-plic test-gamepad test-pwm test-pinmux
	@for s in $(SEEDS); do for t in $(SEEDED); do \
		( $(call run_tb,$${t},+SEED=$$s,_seed$$s) ) > /dev/null || { echo "FAIL $$t +SEED=$$s"; exit 1; }; \
		grep -h '^PASS' $(BUILD_DIR)/$${t}_seed$$s.log; \
	done; done

# The memory path (mem_ctrl + qspi_ctrl) against the QSPI Pmod model:
#   default           2 ns device delay, 1 ns hold
#   QSPI_DELAY=19     just under one SCK period, which rd_late = 0 must take
#   RD_LATE, 25 ns    past one SCK period, which needs the rd_late strap and
#                     a round trip of more than one clock (hold 12 ns)
#   PSRAM_WRAP        a PSRAM that wraps at 1 KB pages (no row crossing)
#   PSRAM_QPI + FLASH_CRM, FLASH_QPI, FLASH_QPI + FLASH_CRM, FLASH_DCRM,
#   PSRAM_A_QPI + FLASH_DCRM, PSRAM_B_QPI + FLASH_QPI
#                     devices handed over in states the start-up sequence
#                     has to undo
# then tb_qspi_stress, with core-shaped request streams: plain, late and
# wrapping, and twice more with resets dropped into the traffic.
# Every run is made three times: streaming flash reads on (stream_en 1),
# +NOSTREAM (0) and +STREAM_TOGGLE (flipped at random clocks).
QSPI_LATE := +RD_LATE +QSPI_DELAY=25 +QSPI_HOLD=12
QSPI_RUNS := "" "+QSPI_DELAY=19" "$(QSPI_LATE)" "+PSRAM_WRAP" \
             "+PSRAM_QPI +FLASH_CRM" "+FLASH_QPI" "+FLASH_QPI +FLASH_CRM" "+FLASH_DCRM" \
             "+PSRAM_A_QPI +FLASH_DCRM" "+PSRAM_B_QPI +FLASH_QPI"
# DDR flash reads (EDh), the 10 ns clock: capture points 0 and 1 suit the default 2 ns delay,
# point 2 needs the slower device; +MODESW adds the mode switches with a stream open.
QSPI_DDR_RUNS := "+DDR +DDR_CAP=0" "+DDR +DDR_CAP=1" "+DDR +DDR_CAP=2 +QSPI_DELAY=12 +QSPI_HOLD=6" \
                 "+DDR +DDR_CAP=1 +PSRAM_WRAP" "+DDR +DDR_CAP=1 +PSRAM_QPI +FLASH_CRM" "+MODESW"
QSPI_STRESS_RUNS := "+DDR +DDR_CAP=1" "+DDR +DDR_CAP=0 +RESETS" "" "$(QSPI_LATE) +PSRAM_WRAP" "+RESETS +QSPI_DELAY=19" "+RESETS $(QSPI_LATE) +PSRAM_WRAP +SEED=2"
test-qspi: $(BUILD_DIR)
	@echo "=== Testing QSPI memory path ==="
	@$(IVERILOG) -g2012 -o $(BUILD_DIR)/tb_qspi $(SRC_DIR)/mem_ctrl.v $(SRC_DIR)/qspi_ctrl.v \
		$(TB_DIR)/qspi_pmod_model.v $(TB_DIR)/req_hold_check.v $(TB_DIR)/tb_qspi.v
	@cd $(BUILD_DIR) && for sv in "" +NOSTREAM +STREAM_TOGGLE; do for args in $(QSPI_RUNS) $(QSPI_DDR_RUNS); do \
		$(VVP) tb_qspi $$args $$sv > tb_qspi.log 2>&1; grep -E 'PASS|FAIL|ERROR|TIMEOUT' tb_qspi.log | head -3; \
		grep -q '^PASS' tb_qspi.log || exit 1; \
	done; done
	@$(IVERILOG) -g2012 -o $(BUILD_DIR)/tb_qspi_stress $(SRC_DIR)/mem_ctrl.v $(SRC_DIR)/qspi_ctrl.v \
		$(TB_DIR)/qspi_pmod_model.v $(TB_DIR)/req_hold_check.v $(TB_DIR)/tb_qspi_stress.v
	@cd $(BUILD_DIR) && for sv in "" +NOSTREAM +STREAM_TOGGLE; do for args in $(QSPI_STRESS_RUNS); do \
		$(VVP) tb_qspi_stress $$args $$sv > tb_qspi_stress.log 2>&1; grep -E '^PASS|FAIL|ERROR|TIMEOUT' tb_qspi_stress.log | head -3; \
		grep -q '^PASS' tb_qspi_stress.log || exit 1; \
	done; done

# DDR capture-point sweep (docs/qspi-ddr.md 3.3): the 62.5 MHz clock, a device whose flash output is
# valid from R + 7 ns after the SCK edge to R + 16 + 1 ns (tCLQV 6, a 2 ns spread around it),
# for round trips R, every DDR_CAP. tb/qspi_ddr_sweep.sh compares the passing set per R
# (c = DDR_CAP + 1) with the expected one and exits 1 on a difference; with +DTR_LAUNCH=1 (a
# device that launches the first nibble half an SCK late) no capture point may pass.
QSPI_BURST_RUNS := "" "$(QSPI_LATE)" "+NOSTREAM" "+DDR" "+QSPI_DELAY=19" "+CLK_HALF_PS=$(CHIP_HALF_PS)" "$(QSPI_LATE) +PSRAM_WRAP"
test-qspi-burst: $(BUILD_DIR)
	@echo "=== Testing PSRAM line bursts ==="
	@$(IVERILOG) -g2012 -o $(BUILD_DIR)/tb_qspi_burst $(SRC_DIR)/mem_ctrl.v $(SRC_DIR)/qspi_ctrl.v \
		$(TB_DIR)/qspi_pmod_model.v $(TB_DIR)/req_hold_check.v $(TB_DIR)/tb_qspi_burst.v
	@cd $(BUILD_DIR) && for args in $(QSPI_BURST_RUNS); do \
		$(VVP) tb_qspi_burst $$args > tb_qspi_burst.log 2>&1; grep -E '^PASS|FAIL|ERROR|TIMEOUT' tb_qspi_burst.log | head -3; \
		grep -q '^PASS' tb_qspi_burst.log || exit 1; \
	done

test-qspi-ddr-sweep: $(BUILD_DIR)
	@$(IVERILOG) -g2012 -o $(BUILD_DIR)/tb_qspi_sweep $(SRC_DIR)/mem_ctrl.v $(SRC_DIR)/qspi_ctrl.v \
		$(TB_DIR)/qspi_pmod_model.v $(TB_DIR)/req_hold_check.v $(TB_DIR)/tb_qspi.v
	@CLK_HALF_PS=$(CHIP_HALF_PS) bash $(TB_DIR)/qspi_ddr_sweep.sh $(BUILD_DIR)/tb_qspi_sweep $(VVP)

# The Pmod model's DTR (EDh) unit bench: pass, expected-fail and limit-raise cases.
test-pmod-dtr:
	@echo "=== Testing the QSPI Pmod model's DTR read ==="
	@BUILD_DIR=$(BUILD_DIR)/pmod_dtr bash $(TB_DIR)/pmod_dtr_run.sh

# The UART against spec-derived models: register/lane scoreboard, a
# reference receiver on TX, an asynchronous reference transmitter on RX
# (baud error, glitches, framing errors, overruns), RTS# and back-pressure
# checks, and a constrained-random run (+SEED=, +NRAND= for more).
test-uart: $(BUILD_DIR)
	@echo "=== Testing UART (16550A spec-model bench) ==="
	@$(IVERILOG) -g2012 -o $(BUILD_DIR)/tb_uart $(SRC_DIR)/uart.v $(TB_DIR)/tb_uart.v
	@$(call run_tb,tb_uart)

test-uart-smoke: $(BUILD_DIR)
	@echo "=== Testing UART (smoke) ==="
	@$(IVERILOG) -g2012 -o $(BUILD_DIR)/tb_uart_smoke $(SRC_DIR)/uart.v $(TB_DIR)/tb_uart_smoke.v
	@$(call run_tb,tb_uart_smoke)

# GPIO OUT/IN and the SPI controller's registers: register and pin model, a
# mode-3 SPI checker at several BAUD values, back-pressure, and a random run.
# The SPI engine's timing, modes and receive path are in test-spi.
test-gpio: $(BUILD_DIR)
	@echo "=== Testing GPIO + SPI registers ==="
	@$(IVERILOG) -g2012 -o $(BUILD_DIR)/tb_gpio $(SRC_DIR)/gpio.v $(SRC_DIR)/spi.v $(TB_DIR)/tb_gpio.v
	@$(call run_tb,tb_gpio)

# The SPI controller (gpio + spi) against a timing model written from the
# spec (tb/tb_spi.v, WO-29): directed sections T01-T14, a random phase with
# coverage floors, the MISO probe and the round-trip sweep. +SEED=, +CYCLES=.
test-spi: $(BUILD_DIR)
	@echo "=== Testing the SPI controller ==="
	@$(IVERILOG) -g2012 $(CHIP_DEFS) -I $(TB_DIR) -o $(BUILD_DIR)/tb_spi $(SRC_DIR)/gpio.v $(SRC_DIR)/spi.v $(TB_DIR)/tb_spi.v
	@$(call run_tb,tb_spi)

# The PLIC (src/plic.v), spec-model bench, +SEED=.
test-plic: $(BUILD_DIR)
	@echo "=== Testing PLIC ==="
	@$(IVERILOG) -g2012 -o $(BUILD_DIR)/tb_plic $(SRC_DIR)/plic.v $(TB_DIR)/tb_plic.v
	@$(call run_tb,tb_plic)

# tb/gamepad_model.v (the SoC benches' Pmod) driving src/gamepad.v through a synchroniser.
test-gamepad-model: $(BUILD_DIR)
	@echo "=== Testing the gamepad Pmod model ==="
	@$(IVERILOG) -g2012 -I $(TB_DIR) -o $(BUILD_DIR)/tb_gamepad_model $(SRC_DIR)/gamepad.v $(TB_DIR)/gamepad_model.v $(TB_DIR)/tb_gamepad_model.v
	@$(call run_tb,tb_gamepad_model)

# The SNES gamepad receiver (src/gamepad.v), spec-model bench, +SEED=, +FRAMES=.
test-gamepad: $(BUILD_DIR)
	@echo "=== Testing gamepad ==="
	@$(IVERILOG) -g2012 $(CHIP_DEFS) -I $(TB_DIR) -o $(BUILD_DIR)/tb_gamepad $(SRC_DIR)/gamepad.v $(TB_DIR)/tb_gamepad.v
	@$(call run_tb,tb_gamepad)

# The timer/PWM (src/pwm.v), spec-model bench, +SEED=, +CYCLES=.
test-pwm: $(BUILD_DIR)
	@echo "=== Testing pwm ==="
	@$(IVERILOG) -g2012 $(CHIP_DEFS) -I $(TB_DIR) -o $(BUILD_DIR)/tb_pwm $(SRC_DIR)/pwm.v $(TB_DIR)/tb_pwm.v
	@$(call run_tb,tb_pwm)

# The pinmux (src/pinmux.v), spec-model bench, +SEED=.
test-pinmux: $(BUILD_DIR)
	@echo "=== Testing pinmux ==="
	@$(IVERILOG) -g2012 -I $(TB_DIR) -o $(BUILD_DIR)/tb_pinmux $(SRC_DIR)/pinmux.v $(TB_DIR)/tb_pinmux.v
	@$(call run_tb,tb_pinmux)

# The peripherals through the whole SoC: each tests/soc/*.S program boots
# from the QSPI Pmod model's flash with the demo board's devices on the pins
# (RP2350 UART with CTS, SSD1331, keypad) -- tb/tb_soc_periph.v. A run fails
# on a FAIL, ERROR or TIMEOUT line or a missing PASS; all runs go first.
# `make test-soc-periph MB_UART=1` (and test-syscon-soc) build the programs with
# -DMB_UART, as the pins bench does (tests/soc/periph.h): they send their cues and
# values over the UART as well, the benches strip those frames from the stream
# and follow the program's divisor (+MB_DIV), and every floor and check stays.
# MB_DIV per program as in scripts/gl/build_isa.sh; the programs that run at the
# reset divisor need none (4 here).
# SIM_PLUSARGS=+CACHE_EN adds plusargs to every test-soc-periph / test-syscon-soc run (the instruction cache on).
define MB_FLAGS
case $$t in uart_echo|irq_stall) d=4;; uart_hello|uart_linux|periph_access|syscon_reboot) d=;; *) d=1;; esac; \
	fl="-DMB_UART"; pl="+MB_UART"; if [ -n "$$d" ]; then fl="$$fl -DMB_DIV=$$d"; pl="$$pl +MB_DIV=$$d"; fi
endef
SOC_PERIPH_TESTS := uart_hello uart_echo uart_linux oled_spi keypad irq_stall periph_access clint_decode plic_uart \
	gamepad pwm_linux pwm_timer audio pinmux sd_cs cache_ctl gpio_irq
SOC_PERIPH_DIR   := $(BUILD_DIR)/soc_periph
test-soc-periph: $(BUILD_DIR)
	@echo "=== Testing the peripherals through the SoC ==="
	@mkdir -p $(SOC_PERIPH_DIR)
	@$(IVERILOG) -g2012 -DTCLK_NS=$(SOC_PERIPH_TCLK_NS) -o $(SOC_PERIPH_DIR)/sim -s tb_soc_periph $(SRC_FILES) \
		$(SRC_DIR)/qspi_ctrl.v $(SRC_DIR)/mem_ctrl.v $(SRC_DIR)/cache.v $(SRC_DIR)/soc_bus.v $(SRC_DIR)/plic.v $(SRC_DIR)/uart.v \
		$(SRC_DIR)/gamepad.v $(SRC_DIR)/pwm.v $(SRC_DIR)/pinmux.v \
		$(SRC_DIR)/gpio.v $(SRC_DIR)/spi.v $(SRC_DIR)/syscon.v $(SRC_DIR)/alphaone_soc.v $(TB_DIR)/qspi_pmod_model.v \
		$(TB_DIR)/req_hold_check.v $(TB_DIR)/rp2350_uart_model.v $(TB_DIR)/ssd1331_model.v \
		$(TB_DIR)/keypad_model.v $(TB_DIR)/gamepad_model.v $(TB_DIR)/sd_spi_model.v $(TB_DIR)/pin_meter.v $(TB_DIR)/tb_soc_periph.v
	@cd $(SOC_PERIPH_DIR) && bad=0; for t in $(SOC_PERIPH_TESTS); do \
		fl=; pl=; if [ -n "$(MB_UART)" ]; then $(MB_FLAGS); fi; \
		$(TOOLCHAIN)gcc -march=rv32imac_zicsr_zifencei -mabi=ilp32 -nostdlib -nostartfiles $$fl \
			-T $(CURDIR)/$(TESTS_DIR)/soc/link.ld -I$(CURDIR)/$(TESTS_DIR)/soc \
			$(CURDIR)/$(TESTS_DIR)/soc/$$t.S -o $$t.elf || { bad=1; continue; }; \
		$(TOOLCHAIN)objcopy -O verilog -j .text.init -j .text -j .rodata \
			--change-addresses=-0x20000000 $$t.elf $$t.hex; \
		$(VVP) -n sim +TEST=$$t +FLASH_FILE=$(CURDIR)/$(SOC_PERIPH_DIR)/$$t.hex $$pl $(SIM_PLUSARGS) > $$t.log 2>&1; \
		grep -E '^(PASS|FAIL|ERROR|TIMEOUT)|^[a-z_]+: ' $$t.log | head -6; \
		if grep -qE '^(FAIL|ERROR|TIMEOUT)' $$t.log || ! grep -q '^PASS' $$t.log; then bad=1; fi; \
	done; exit $$bad

# The SD card and the shared SPI bus through the whole SoC at the chip clock (CHIP_TCLK_NS;
# tb_soc_periph.v built with -DTCLK_NS=$(CHIP_TCLK_NS), the programs with -DCLK_HZ=$(CHIP_HZ)): tests/soc/sd_init.S, spi_mixed.S and
# sd_reboot.S against tb/sd_spi_model.v and the SSD1331 model, with pad delays. Each
# run is "label;program;cflags;plusargs"; the PASS lines carry exact counts, and the
# negative controls (BAUD 1: the pin flop after the pinmux costs the MISO margin, INDEX D13, so the
# program fails there; rt 40 ns at BAUD 1, no card, DO stuck at 1) PASS only when
# the program FAILS. sd_init_skew6 and spi_mixed_skew run a card that counts SCK rises with CS# high
# (+SD_SKEW): 6 bits out of step, and in step until spi_mixed's own SCK pulse with CS# high (OUT written
# with EN = 0) puts it 1 bit off, as on the Arty; SD_CARD_INIT's pulses between CMD0 tries walk it back.
# sd_init_left1 and sd_init_left2 run a card a reset left in a read (+SD_LEFT: a CMD17 of block 5, a CMD18
# stream from block 5, as sd_reboot leaves the Arty's card); SD_CARD_INIT's drain after a failed CMD0 ends it.
# sd_init_left5 runs a card left busy for 2000 bytes after a CMD25 block (+SD_LEFT=5: the drain waits it out,
# then its stop tran token ends the CMD25), sd_init_left6 one left streaming a block of 0x01 bytes (+SD_LEFT=6:
# CMD0 reads a false R1 0x01, CMD8 then reads data and the try fails), sd_init_left4k0 one left 100 bytes into a
# CMD25 block that also counts SCK rises with CS# high (+SD_SKEW=0: no pulse after the first failed try).
# sd_reboot_wa and _wb (tests/soc/sd_reboot_w.S) reboot in the middle of a CMD25 to block 12288 (100 bytes
# into the block; waiting for the next token) and initialise the card again. sd_init_left3h and sd_reboot_wbh
# run a card left waiting for a CMD25 token that finds tokens and command starts bit by bit (+SD_HUNT, as the
# Arty's 16 GB card): the first CMD0 stops the CMD25 two bits off, and the drain's 0xFD then begins a command
# frame that only the 16 bytes of 0xFF after it complete before CS# rises.
# `make test-soc-spi MB_UART=1` also sends the reports over the UART;
# `ONLY="sd_init sd_b1"` runs just those labels.
RB_DLY_A ?= 900
RB_DLY_B ?= 700
SOC_SPI_RUNS := "sd_init;sd_init;;" "sd_init_busy0;sd_init;;+SD_BUSY=0" "sd_b1_pinflop;sd_init;-DSD_HZ=15625000;+EXPECT_FAIL" \
	"sd_b1_rt40;sd_init;-DSD_HZ=15625000;+RT_OUT=20 +RT_IN=20 +EXPECT_FAIL" \
	"sd_init_rt44;sd_init;;+RT_OUT=22 +RT_IN=22" "sd_absent;sd_init;;+EXPECT_FAIL" \
	"sd_stuck_do;sd_init;;+SD_STUCK_DO +EXPECT_FAIL" "spi_mixed;spi_mixed;;" \
	"sd_init_skew6;sd_init;;+SD_SKEW=6" "spi_mixed_skew;spi_mixed;;+SD_SKEW=0" \
	"sd_init_left1;sd_init;;+SD_LEFT=1" "sd_init_left2;sd_init;;+SD_LEFT=2" "sd_init_left5;sd_init;;+SD_LEFT=5" \
	"sd_init_left6;sd_init;;+SD_LEFT=6" "sd_init_left4k0;sd_init;;+SD_LEFT=4 +SD_SKEW=0" \
	"sd_reboot_wa;sd_reboot_wa;;" "sd_reboot_wb;sd_reboot_wb;;" \
	"sd_init_left3h;sd_init;;+SD_LEFT=3 +SD_HUNT" "sd_reboot_wbh;sd_reboot_wb;;+SD_HUNT" \
	"sd_reboot_a;sd_reboot;-DRB_DLY=$(RB_DLY_A);" "sd_reboot_b;sd_reboot;-DRB_DLY=$(RB_DLY_B);"
SOC_SPI_DIR := $(BUILD_DIR)/soc_spi
test-soc-spi: $(BUILD_DIR)
	@echo "=== Testing the SD card and the shared SPI bus through the SoC ($(CHIP_HZ) Hz) ==="
	@mkdir -p $(SOC_SPI_DIR)
	@$(IVERILOG) -g2012 -DTCLK_NS=$(CHIP_TCLK_NS) -o $(SOC_SPI_DIR)/sim -s tb_soc_periph $(SRC_FILES) \
		$(SRC_DIR)/qspi_ctrl.v $(SRC_DIR)/mem_ctrl.v $(SRC_DIR)/cache.v $(SRC_DIR)/soc_bus.v $(SRC_DIR)/plic.v $(SRC_DIR)/uart.v \
		$(SRC_DIR)/gamepad.v $(SRC_DIR)/pwm.v $(SRC_DIR)/pinmux.v \
		$(SRC_DIR)/gpio.v $(SRC_DIR)/spi.v $(SRC_DIR)/syscon.v $(SRC_DIR)/alphaone_soc.v $(TB_DIR)/qspi_pmod_model.v \
		$(TB_DIR)/req_hold_check.v $(TB_DIR)/rp2350_uart_model.v $(TB_DIR)/ssd1331_model.v \
		$(TB_DIR)/keypad_model.v $(TB_DIR)/gamepad_model.v $(TB_DIR)/sd_spi_model.v $(TB_DIR)/pin_meter.v $(TB_DIR)/tb_soc_periph.v
	@cd $(SOC_SPI_DIR) && bad=0; for r in $(SOC_SPI_RUNS); do \
		IFS=';'; set -- $$r; unset IFS; [ -z "$(ONLY)" ] || case " $(ONLY) " in *" $$1 "*) ;; *) continue;; esac; label=$$1; prog=$$2; cf=$$3; pa=$$4; \
		fl="-DCLK_HZ=$(CHIP_HZ) $$cf"; pl=; if [ -n "$(MB_UART)" ]; then fl="$$fl -DMB_UART -DMB_DIV=1"; pl="+MB_UART +MB_DIV=1"; fi; \
		$(TOOLCHAIN)gcc -march=rv32imac_zicsr_zifencei -mabi=ilp32 -nostdlib -nostartfiles $$fl \
			-T $(CURDIR)/$(TESTS_DIR)/soc/link.ld -I$(CURDIR)/$(TESTS_DIR)/soc \
			$(CURDIR)/$(TESTS_DIR)/soc/$$prog.S -o $$label.elf || { bad=1; continue; }; \
		$(TOOLCHAIN)objcopy -O verilog -j .text.init -j .text -j .rodata \
			--change-addresses=-0x20000000 $$label.elf $$label.hex; \
		( ulimit -v 4000000; $(VVP) -n sim +TEST=$$label +FLASH_FILE=$(CURDIR)/$(SOC_SPI_DIR)/$$label.hex $$pl $$pa > $$label.log 2>&1 ); \
		grep -E '^(PASS|FAIL|ERROR|TIMEOUT)|^[a-z_0-9]+: ' $$label.log | head -6; \
		if grep -qE '^(FAIL|ERROR|TIMEOUT)' $$label.log || ! grep -q '^PASS' $$label.log; then bad=1; fi; \
	done; exit $$bad

# syscon through the whole SoC (tb/tb_syscon_soc.v): each tests/soc/syscon_*.S
# program boots from the QSPI Pmod model's flash; the bench checks every syscon
# load against its own model, every reboot's timing and pins, the strap path
# and the watchdog. Each run is "<program> [plusargs]"; +TEST= and +FLASH_FILE=
# are added here. A run fails on a FAIL, ERROR or TIMEOUT line or a missing
# PASS; all runs go first.
# ddr_flash@<n> is tests/soc/ddr_flash.S built for DDR_CAP point n (-DDDR_PT=n), run at device
# delays that point reads at the bench's 20 ns clock (window [delay, 20 + hold), point n captures
# at 10 * (n + 1) ns).
# ddr_sweep@<FLAG> is tests/soc/ddr_sweep.S (BASE = no flag). DDR_SWEEP_CHIP is the chip clock (+CLK_HALF_PS=$(CHIP_HALF_PS);
# 8000 = 62.5 MHz; 8333 is the 60 MHz the board may also run); a window is [QSPI_DELAY, T + QSPI_HOLD), point k captures at (k + 1) T / 2; a
# round trip R is +QSPI_DELAY=R+7 +QSPI_HOLD=R+1; +WANT_K is the DDR_CAP the program must report
# (docs/qspi-ddr.md 4 and 6, on the passing set of R at 52.63 MHz: 11 -> 2, 17 -> 2, 23 -> 3, 35 (RD_LATE) -> 4; no capture point on a window edge;
# at 62.5 MHz the set was 11 -> 2, 17 -> 3, 23 -> 3, 29 -> 4). -1 = "DDR off":
# +DTR_LAUNCH=1 (caught by the execute test's trap), a window no capture point lands in (+QSPI_DELAY=18
# +QSPI_HOLD=6: [22, 25.00) ns at 52.63 MHz, clear of the 19.00 and 28.50 ns points; a point on a
# window's edge depends on event order), a watchdog expiry after "DDR on" (WDT_AFTER: the next boot says "DDR off"), and the execute
# test left out (NO_EXEC: the stream failure is caught by the watchdog instead).
DDR_SWEEP_CHIP := +CLK_HALF_PS=$(CHIP_HALF_PS)
SYSCON_SOC_RUNS := "ddr_flash@0" "ddr_flash@1 +QSPI_DELAY=12 +QSPI_HOLD=6" "ddr_flash@2 +QSPI_DELAY=22 +QSPI_HOLD=12" "syscon_regs" "syscon_reboot" "syscon_strap" "syscon_strap $(QSPI_LATE)" "syscon_cfg" "syscon_cfg +NO_STREAM" "syscon_fail" "syscon_wdt" "syscon_wdt_split" "syscon_poweroff" "syscon_pinreset" \
	"ddr_sweep@BASE $(DDR_SWEEP_CHIP) +QSPI_DELAY=18 +QSPI_HOLD=12 +WANT_K=2" \
	"ddr_sweep@BASE $(DDR_SWEEP_CHIP) +QSPI_DELAY=24 +QSPI_HOLD=18 +WANT_K=2" \
	"ddr_sweep@BASE $(DDR_SWEEP_CHIP) +QSPI_DELAY=30 +QSPI_HOLD=24 +WANT_K=3" \
	"ddr_sweep@BASE $(DDR_SWEEP_CHIP) +RD_LATE +QSPI_DELAY=42 +QSPI_HOLD=36 +WANT_K=4" \
	"ddr_sweep@BASE $(DDR_SWEEP_CHIP) +DTR_LAUNCH=1 +QSPI_DELAY=18 +QSPI_HOLD=12 +WANT_K=-1" \
	"ddr_sweep@BASE $(DDR_SWEEP_CHIP) +DTR_LAUNCH=1 +QSPI_DELAY=24 +QSPI_HOLD=18 +WANT_K=-1" \
	"ddr_sweep@BASE $(DDR_SWEEP_CHIP) +QSPI_DELAY=22 +QSPI_HOLD=6 +WANT_K=-1" \
	"ddr_sweep@WDT_AFTER $(DDR_SWEEP_CHIP) +QSPI_DELAY=24 +QSPI_HOLD=18 +EXP_WDT=1 +WANT_K=-1" \
	"ddr_sweep@NO_EXEC $(DDR_SWEEP_CHIP) +DTR_LAUNCH=1 +QSPI_DELAY=18 +QSPI_HOLD=12 +EXP_WDT=1 +WANT_K=-1"
SYSCON_SOC_DIR  := $(BUILD_DIR)/syscon_soc
test-syscon-soc: $(BUILD_DIR)
	@echo "=== Testing syscon through the SoC ==="
	@mkdir -p $(SYSCON_SOC_DIR)
	@$(IVERILOG) -g2012 -I $(TB_DIR) -o $(SYSCON_SOC_DIR)/sim -s tb_syscon_soc $(SRC_FILES) \
		$(SRC_DIR)/qspi_ctrl.v $(SRC_DIR)/mem_ctrl.v $(SRC_DIR)/cache.v $(SRC_DIR)/soc_bus.v $(SRC_DIR)/plic.v $(SRC_DIR)/uart.v \
		$(SRC_DIR)/gamepad.v $(SRC_DIR)/pwm.v $(SRC_DIR)/pinmux.v \
		$(SRC_DIR)/gpio.v $(SRC_DIR)/spi.v $(SRC_DIR)/syscon.v $(SRC_DIR)/alphaone_soc.v $(TB_DIR)/qspi_pmod_model.v \
		$(TB_DIR)/req_hold_check.v $(TB_DIR)/rp2350_uart_model.v $(TB_DIR)/tb_syscon_soc.v
	@cd $(SYSCON_SOC_DIR) && bad=0; n=0; for run in $(SYSCON_SOC_RUNS); do \
		set -- $$run; t=$$1; shift; n=$$((n+1)); \
		fl=; pl=; if [ -n "$(MB_UART)" ]; then $(MB_FLAGS); fi; \
		case $$t in ddr_sweep@*) f=$${t#*@}; [ "$$f" = BASE ] || fl="$$fl -D$$f"; t=ddr_sweep;; *@*) fl="$$fl -DDDR_PT=$${t#*@}"; t=$${t%@*};; esac; \
		$(TOOLCHAIN)gcc -march=rv32imac_zicsr_zifencei -mabi=ilp32 -nostdlib -nostartfiles $$fl \
			-T $(CURDIR)/$(TESTS_DIR)/soc/link.ld -I$(CURDIR)/$(TESTS_DIR)/soc \
			$(CURDIR)/$(TESTS_DIR)/soc/$$t.S -o $$t.elf && \
		$(TOOLCHAIN)objcopy -O verilog -j .text.init -j .text -j .rodata \
			--change-addresses=-0x20000000 $$t.elf $$t.hex || { bad=1; continue; }; \
		$(VVP) -n sim +TEST=$$t +FLASH_FILE=$(CURDIR)/$(SYSCON_SOC_DIR)/$$t.hex $$pl $(SIM_PLUSARGS) "$$@" > $$t.$$n.log 2>&1; \
		grep -E '^(PASS|FAIL|ERROR|TIMEOUT|NOTE)' $$t.$$n.log | head -40; \
		if grep -qE '^(FAIL|ERROR|TIMEOUT)' $$t.$$n.log || ! grep -q '^PASS' $$t.$$n.log; then bad=1; fi; \
	done; exit $$bad

# The TinyTapeout top level through its pins alone (tb/tb_tt_um.v):
# tests/soc/tt_pins.S boots from the QSPI Pmod model's flash and reports over
# the UART. Four runs:
#   default            2 ns device delay, ui_in[0] = 0 through reset
#   QSPI_DELAY=19      just under one SCK period, which rd_late = 0 must take
#   RD_LATE, 25 ns     ui_in[0] = 1 through reset: only rd_late = 1 reads this
#   NO_STREAM          ui_in[2] = 1 through reset: QSPI_CFG.STREAM stays 0
# then tests/soc/tt_reboot.S with +TEST=reboot (a reboot at the pins), twice: the
# strap at 0 and at 1 (RD_LATE, 25 ns).
WRAPPER_SRC  := $(SRC_FILES) $(SRC_DIR)/qspi_ctrl.v $(SRC_DIR)/mem_ctrl.v $(SRC_DIR)/cache.v $(SRC_DIR)/soc_bus.v $(SRC_DIR)/plic.v \
                $(SRC_DIR)/uart.v $(SRC_DIR)/gamepad.v $(SRC_DIR)/pwm.v $(SRC_DIR)/pinmux.v $(SRC_DIR)/gpio.v $(SRC_DIR)/spi.v $(SRC_DIR)/syscon.v $(SRC_DIR)/alphaone_soc.v \
                $(SRC_DIR)/tt_um_alfadelta10010_alphaone_soc.v
WRAPPER_RUNS := "" "+QSPI_DELAY=19" "$(QSPI_LATE)" "+NO_STREAM"
WRAPPER_DIR  := $(BUILD_DIR)/wrapper
# Lint gate over the whole SoC top: verilator -Wall, iverilog -Wall, yosys check -assert + latch count
# (scripts/lint.sh; needs verilator, iverilog, yosys on PATH). Logs in $(BUILD_DIR)/lint.
lint:
	@bash scripts/lint.sh $(BUILD_DIR)/lint

test-wrapper: $(BUILD_DIR)
	@echo "=== Testing the TinyTapeout top level ==="
	@mkdir -p $(WRAPPER_DIR)
	@$(IVERILOG) -g2012 -o $(WRAPPER_DIR)/sim -s tb_tt_um $(WRAPPER_SRC) \
		$(TB_DIR)/qspi_pmod_model.v $(TB_DIR)/rp2350_uart_model.v $(TB_DIR)/ssd1331_model.v \
		$(TB_DIR)/keypad_model.v $(TB_DIR)/gamepad_model.v $(TB_DIR)/pin_meter.v $(TB_DIR)/tb_tt_um.v
	@cd $(WRAPPER_DIR) && \
		$(TOOLCHAIN)gcc -march=rv32imac_zicsr_zifencei -mabi=ilp32 -nostdlib -nostartfiles \
			-T $(CURDIR)/$(TESTS_DIR)/soc/link.ld -I$(CURDIR)/$(TESTS_DIR)/soc \
			$(CURDIR)/$(TESTS_DIR)/soc/tt_pins.S -o tt_pins.elf && \
		$(TOOLCHAIN)objcopy -O verilog -j .text.init -j .text -j .rodata \
			--change-addresses=-0x20000000 tt_pins.elf tt_pins.hex && \
		$(TOOLCHAIN)gcc -march=rv32imac_zicsr_zifencei -mabi=ilp32 -nostdlib -nostartfiles \
			-T $(CURDIR)/$(TESTS_DIR)/soc/link.ld -I$(CURDIR)/$(TESTS_DIR)/soc \
			$(CURDIR)/$(TESTS_DIR)/soc/tt_reboot.S -o tt_reboot.elf && \
		$(TOOLCHAIN)objcopy -O verilog -j .text.init -j .text -j .rodata \
			--change-addresses=-0x20000000 tt_reboot.elf tt_reboot.hex && \
		for args in $(WRAPPER_RUNS); do \
			$(VVP) -n sim +FLASH_FILE=$(CURDIR)/$(WRAPPER_DIR)/tt_pins.hex $$args > tt_pins.log 2>&1; \
			grep -E '^(PASS|FAIL|ERROR|TIMEOUT)' tt_pins.log | head -6; \
			if grep -qE '^(FAIL|ERROR|TIMEOUT)' tt_pins.log || ! grep -q '^PASS' tt_pins.log; then exit 1; fi; \
		done && \
		n=0; for args in "" "$(QSPI_LATE)"; do \
			n=$$((n + 1)); \
			$(VVP) -n sim +FLASH_FILE=$(CURDIR)/$(WRAPPER_DIR)/tt_reboot.hex +TEST=reboot $$args > tt_reboot.$$n.log 2>&1; \
			grep -E '^(PASS|FAIL|ERROR|TIMEOUT|NOTE)' tt_reboot.$$n.log | head -12; \
			if grep -qE '^(FAIL|ERROR|TIMEOUT)' tt_reboot.$$n.log || ! grep -q '^PASS' tt_reboot.$$n.log; then exit 1; fi; \
		done

# The mailbox programs of tests/soc through the pins (tb_tt_um.v
# +TEST=soc +PROG=<name>), on the RTL: scripts/gl/build_isa.sh PARTS=D builds
# them with -DMB_UART and each one's divisor, run_gl.sh runs the two lists. The
# same lists run on the hardened netlist on the sandbox; this is the baseline,
# one job at a time. Each run gets a new directory, rtl-<list>.<date-time>
# (run_gl.sh resumes from the verdicts and the compiled sim it finds), and a
# list passes only when every one of its programs PASSes. Not part of
# test-components; verify-all's unit stage runs it.
test-wrapper-soc:
	@echo "=== The mailbox programs through the TinyTapeout pins (RTL) ==="
	@bash scripts/gl/build_isa.sh PARTS=D OUT=$(BUILD_DIR)/wrapper_soc TOOLCHAIN=$(TOOLCHAIN)
	@t=$$(date +%Y%m%d-%H%M%S); for l in D:19.0; do \
		k=$${l%%:*}; d=$(BUILD_DIR)/wrapper_soc/rtl-$$k.$$t; L=$(BUILD_DIR)/wrapper_soc/list.$$k; \
		echo "$$k: $$d"; \
		bash scripts/gl/run_gl.sh RTL=1 IVERILOG=$(IVERILOG) VVP=$(VVP) LIST=$$L \
			TCLK=$${l##*:} OUT=$$d JOBS=1 > /dev/null || { rc=$$?; echo "FAIL $$k: run_gl.sh exited $$rc"; exit 1; }; \
		cat $$d/summary; n=$$(grep -c . $$L); \
		if [ "$$n" -gt 0 ] && grep -qx "PASS $$n" $$d/summary && ! grep -qE '^(FAIL|TIMEOUT) [1-9]|^FAIL:' $$d/summary; then :; \
		else echo "FAIL $$k: want PASS $$n of the list's $$n programs and no FAIL line (summary above)"; exit 1; fi; \
	done

# One tt_pins run on a gate-level netlist (the pnl from the harden, or its nl),
# the local smoke only: every set runs on a bigger machine through
# scripts/gl/run_gl.sh. The cell models come from PDK_ROOT (ciel 8afc8346), or
# from CELLS=<dir> holding primitives.v and sky130_fd_sc_hd.v.
GL_DIR := $(BUILD_DIR)/gl
test-gl:
	@test -n "$(NETLIST)" || { echo "test-gl: NETLIST=<netlist.v> is required (PDK_ROOT=<dir> or CELLS=<dir> too)"; exit 2; }
	@test -n "$(PDK_ROOT)$(CELLS)" || { echo "test-gl: PDK_ROOT=<dir> or CELLS=<dir> is required"; exit 2; }
	@echo "=== tt_pins on $(NETLIST) ==="
	@rm -rf $(GL_DIR)/smoke
	@bash scripts/gl/build_isa.sh PARTS=A OUT=$(GL_DIR) TOOLCHAIN=$(TOOLCHAIN) > /dev/null
	@bash scripts/gl/run_gl.sh NETLIST=$(abspath $(NETLIST)) PDK_ROOT=$(PDK_ROOT) CELLS=$(CELLS) \
		IVERILOG=$(IVERILOG) VVP=$(VVP) LIST=$(GL_DIR)/list.A ONLY='^tt_pins\.0$$' JOBS=1 OUT=$(GL_DIR)/smoke
	@cat $(GL_DIR)/smoke/tt_pins.0.verdict; grep -E '^(PASS|FAIL|TIMEOUT|ERROR)' $(GL_DIR)/smoke/tt_pins.0.log | head -5
	@grep -q '^PASS' $(GL_DIR)/smoke/tt_pins.0.verdict

# The instruction cache (src/cache.v): random fetch/store streams against a shadow memory, +SEED=, also with the
# register-file macro's X modes (the cache must never use a word the macro read while it was written).
test-cache: $(BUILD_DIR)
	@echo "=== Testing the instruction cache ==="
	@$(IVERILOG) -g2001 -o $(BUILD_DIR)/tb_cache $(SRC_DIR)/cache.v $(SRC_DIR)/rf_top.v $(TB_DIR)/tb_cache.v
	@$(call run_tb,tb_cache,+MAXLAT=12)
	@$(call run_tb,tb_cache,+MAXLAT=1 +RF_COLLIDE_X,_l1)
	@$(call run_tb,tb_cache,+MAXLAT=40 +CYCLES=1000000 +RF_X +RF_COLLIDE_X,_l40)
	@$(call run_tb,tb_cache,+NOEN +RF_COLLIDE_X,_noen)

test-components: test-alu test-branchctrl test-decoder test-signext test-controller test-regfile test-csr test-compressed test-muldiv test-pmp test-clint test-syscon test-cache test-qspi test-qspi-burst test-pmod-dtr test-uart test-gpio test-spi test-plic test-gamepad test-gamepad-model test-pwm test-pinmux test-soc-periph test-syscon-soc test-wrapper
	@echo ""
	@echo "=== All component tests completed ==="

# ============================================================
#  Full CPU
# ============================================================

test-cpu: $(BUILD_DIR)
	@echo "=== Compiling full CPU ==="
	@$(IVERILOG) -Wall -o $(BUILD_DIR)/cpu_check $(SRC_FILES) $(TB_DIR)/memory_model.v $(TB_DIR)/tb_cpu.v
	@echo "CPU compilation successful."

# ============================================================
#  ASM file runner
# ============================================================

asm: $(BUILD_DIR)
ifndef FILE
	@echo "Usage: make asm FILE=<path/to/test.S>"
	@echo "  Options: QUIET=1, MAX_CYCLES=N, VCD=1"
	@exit 1
endif
	@bash $(SCRIPTS_DIR)/run_asm_test.sh $(FILE) \
		$(if $(filter 1,$(QUIET)),--quiet) \
		$(if $(MAX_CYCLES),--max-cycles $(MAX_CYCLES)) \
		$(if $(filter 1,$(VCD)),--vcd)

# ============================================================
#  Benchmarks
# ============================================================

benchmarks: $(BUILD_DIR)
	@bash $(SCRIPTS_DIR)/run_benchmarks.sh

# ============================================================
#  River Core compatible testbench
# ============================================================
# Build the river_core testbench simulator binary (reusable across tests)
#   make rivercore-build
# Run a hex file through the river_core testbench:
#   make rivercore-test HEX=tests/rv32i_basic.hex
#   make rivercore-test HEX=tests/rv32i_basic.hex DUMP=output.dump CYCLES=500000

rivercore-build: $(BUILD_DIR)
	@echo "=== Building river_core testbench ==="
	@$(IVERILOG) -g2012 -o $(BUILD_DIR)/sim_rivercore \
		-s tb_rivercore \
		$(SRC_FILES) $(TB_DIR)/memory_model.v $(TB_DIR)/tb_rivercore.v
	@echo "River Core testbench built: $(BUILD_DIR)/sim_rivercore"

rivercore-test: $(BUILD_DIR) rivercore-build
ifndef HEX
	@echo "Usage: make rivercore-test HEX=<path/to/program.hex>"
	@echo "  Options: DUMP=<output.dump> CYCLES=<N> TOHOST=<hex_addr> START_PC=<hex>"
	@exit 1
endif
	@$(VVP) $(BUILD_DIR)/sim_rivercore \
		+INIT_FILE=$(abspath $(HEX)) \
		+DUMP_FILE=$(or $(DUMP),execution.dump) \
		$(if $(CYCLES),+MAX_CYCLES=$(CYCLES)) \
		$(if $(TOHOST),+TOHOST_ADDR=$(TOHOST)) \
		$(if $(START_PC),+START_PC=$(START_PC))

# Verilator build of the same testbench (--timing keeps the '#' delays, so
# traces match Icarus). Rebuilt against the current src/ on every call;
# verilator's own make only recompiles what changed.
#   make verilator-build
#   make verilator-test HEX=tests/rv32i_basic.hex DUMP=out.dump
VERILATOR   ?= verilator
VL_DIR      := $(BUILD_DIR)/verilator
VL_SRC      := $(SRC_FILES)

verilator-build: $(BUILD_DIR)
	@echo "=== Building river_core testbench (Verilator) ==="
	@$(VERILATOR) --binary --timing -j 0 -Wno-fatal -Wno-lint -Wno-style -Wno-WIDTH \
		-Wno-TIMESCALEMOD --top-module tb_rivercore -Mdir $(VL_DIR) -o sim_rivercore \
		$(VL_SRC) $(TB_DIR)/memory_model.v $(TB_DIR)/tb_rivercore.v > $(VL_DIR).log 2>&1 \
		|| { tail -30 $(VL_DIR).log; exit 1; }
	@echo "Built: $(VL_DIR)/sim_rivercore"

verilator-test: verilator-build
ifndef HEX
	@echo "Usage: make verilator-test HEX=<path/to/program.hex>"; exit 1
endif
	@$(VL_DIR)/sim_rivercore +INIT_FILE=$(abspath $(HEX)) \
		+DUMP_FILE=$(or $(DUMP),execution.dump) \
		$(if $(CYCLES),+MAX_CYCLES=$(CYCLES)) \
		$(if $(TOHOST),+TOHOST_ADDR=$(TOHOST)) \
		$(if $(START_PC),+START_PC=$(START_PC))

# Latency bounds of mem_ctrl + qspi_ctrl by random simulation (LP LF S LD LI, rd_late 0 and 1;
# the pdr/bmc proofs in tb/formal/mem_*.sv carry the proved ones). Not part of test-all.
# Streaming on: LP 40/41, LF 57/58, S 126, LD 182/183, LI 449/482; off: LF 56/57, LI 442/456 (DF_N=4). FAILs if
# the worst of the two differs from the defines in tb/formal/mem_props.sv.
bounds-qspi: $(BUILD_DIR)
	@$(IVERILOG) -g2012 -DDFN=$(or $(DF_N),4) -o $(BUILD_DIR)/bounds_tb $(SRC_DIR)/mem_ctrl.v $(SRC_DIR)/qspi_ctrl.v tb/formal/bounds_tb.v
	@cd $(BUILD_DIR) && $(VVP) bounds_tb +SE=1 | grep '^stream_en' > bounds_se1.txt; $(VVP) bounds_tb +SE=0 | grep '^stream_en' > bounds_se0.txt; cat bounds_se1.txt bounds_se0.txt
	@# F-17: the measured numbers (worst of streaming on and off) must equal the mem_props.sv defines (S = S_MAX + 1)
	@cat $(BUILD_DIR)/bounds_se1.txt $(BUILD_DIR)/bounds_se0.txt | awk -v pf=tb/formal/mem_props.sv \
	  'BEGIN { while ((getline l < pf) > 0) if (l ~ /^`define (LP|LF|LD|LI)[01] |^`define S_MAX /) { split(l, a, " "); d[a[2]] = a[3] } } \
	   { r = ""; for (i = 2; i <= NF; i++) { split($$i, kv, "="); if (kv[1] == "rd_late") r = kv[2]; else if (r != "") m[kv[1] r] = (kv[2] > m[kv[1] r] ? kv[2] : m[kv[1] r]) } } \
	   END { bad = 0; for (k in m) { n = k; sub(/[01]$$/, "", n); e = (n == "S") ? d["S_MAX"] + 1 : d[k]; \
	           if (e == "" || m[k] + 0 != e + 0) { printf "FAIL bounds %s: measured %s, mem_props.sv define %s\n", k, m[k], e; bad = 1 } } \
	         if (bad) exit 1; print "OK bounds: measured (streaming on/off, worst) equal the mem_props.sv defines" }'

# ============================================================
#  Full test suite
# ============================================================

test-all: test-components test-cpu
	@echo ""
	@echo "============================================="
	@echo " All tests completed successfully"
	@echo "============================================="

# ============================================================
#  Clean
# ============================================================

clean:
	rm -rf $(BUILD_DIR)
	rm -f $(TB_DIR)/*.vcd $(SRC_DIR)/*.vcd
	rm -f $(TESTS_DIR)/*.elf $(TESTS_DIR)/*.bin $(TESTS_DIR)/*.hex $(TESTS_DIR)/*.dis
