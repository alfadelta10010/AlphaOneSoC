# Arty A7-100T: the tapeout SoC 1-to-1 (WO-A1)

`tt_um_alfadelta10010_alphaone_soc` with the real `fyracore`, every `src/` file byte-identical to PIN (`PIN`, 323c36a),
at 52.63 MHz (the shipped 19 ns clock). Only `rf_top` is replaced (`rtl/rf_top_fpga.v`, LUTRAM, write-first).

## Layout
| path | what |
|---|---|
| `rtl/arty_top.v` | pins: JA = ui_in, **JB = uio (the QSPI Pmod)**, JC = uo_out, USB-UART, LEDs, reset |
| `rtl/arty_clk.v` | MMCM 100 MHz x10 / CLK_DIVIDE (19 = 52.63 MHz); under `SIM` the clock passes straight through |
| `rtl/rf_top_fpga.v` | the RF macro as distributed RAM |
| `rtl/flash_bridge.v` | UART to SPI-flash bridge on JB while the SoC is held in reset |
| `arty.xdc`, `build.tcl`, `Makefile` | Vivado non-project flow |
| `sim/` | `tb_rf.v` (rf unit test), `tb_bridge.v` + `spi_flash_stub.v`, `tb_arty.v` (whole wrapper) |
| `fw/` | `Makefile` (Set 1: the UP5K twin's firmware, rv32imac_zicsr), `set2.sh` (Set 2: tests/soc with -DMB_UART) |
| `tools/flash.py`, `tools/mbterm.py` | flash over the bridge; decode MB_UART frames |
| `scripts/` | `manifest.sh`, `run_sim.sh`, `yosys_check.sh`, `gen_pin_sums.sh` |

## Build (sandbox, Vivado)
    make manifest PINDIR=~/regr/fpga-arty/a1/pin           # sha256 of every pin file == git's blob at PIN
    ~/regr/slot.sh --big make bit BOARD=100t F_MHZ=52.63 PINDIR=...   # build/arty.bit, timing.rpt, util.rpt, drc.rpt
Copy `build/arty.bit` back with scp if needed. `BOARD=35t` builds for xc7a35ticsg324-1L (same pins). `F_MHZ` in 52.63 | 50 | 40 | 31.25.

## Program, flash, capture
    make prog BOARD=100t SERIAL=210319B9B2B6               # sandbox, openFPGALoader, volatile
    tools/flash.py -p /dev/ttyUSB1 build/fw1.bin           # erase, program, verify, release the SoC
    tools/flash.py --id -p /dev/ttyUSB1                    # JEDEC id only: ef 70 18
The UART of the SoC is `/dev/ttyUSB1`: **113,430 baud, 8N1** (firmware DIVISOR 29 at 52,631,579 Hz; -1.5 % off 115200,
inside the 8N1 tolerance of the FTDI and of `tb/rp2350_uart_model.v`, which the sim runs at exactly this rate).

### Flash bridge
Entry: send the 6 bytes `A5 5A 41 52 54 59` at 921600 baud; the bridge answers `B`, and holds the SoC in reset
(`rst_n` = ck_rst & locked & ~own). `T nh nl d0..` = one SPI transaction on CS0 (mode 0, every byte echoed with MISO);
`X` = answer `x`, release JB, the SoC restarts after 65536 clocks. A running SoC that never sends or reads those bytes is
unaffected; any other byte or a framing error restarts the matcher; the RESET button always leaves bridge mode.
The SoC's own program traffic on the UART is at 113,430 baud, so its bytes do not decode at 921600 as the magic.
The bridge's TX is ANDed into `uart_rxd_out` with the SoC's TX (both idle high).

## Golden / diff
`scripts/run_sim.sh <cfg> icarus|vl` writes `build/<tool>/cfg<n>/golden.txt`; `golden/cfg<n>.txt` hold the committed
transcripts; board capture diff: `diff <(tr -d '\r' < capture) golden/cfg1.txt` (ignore INFO lines that print a measured
value such as the cache loop ticks).

## NOT 1-to-1 with the tapeout
* `rf_top` is LUTRAM, not the sky130 macro (timing and hold differ), also inside the cache.
* FPGA pads, IO timing and the Pmod cable at 52.63 MHz; `DDR_CAP`'s passing set will differ from the ASIC.
  The JB paths have no input/output delay constraints (no number can be justified); no false or multicycle paths inside the SoC.
* The FPGA starts flops at 0 (the random-init sim covers it).
* The clock comes from the MMCM, not the RP2350.
* `ena` is tied to 1.

## Set 2: tests/soc programs (`fw/set2.sh`, -DMB_UART, -DUART_DIV_RESET=34)
Classified from the cues the pins bench (`tb/tb_tt_um.v` soc_setup / cue handler) acts on. 28 programs built:

| class | n | programs |
|---|---|---|
| A self-contained: no cue, no model; PASS/FAIL from the frames | 11 | uart_hello, clint_decode, cache_ctl, pwm_timer, syscon_regs, syscon_fail (expected result: FINISH (0x5A<<16)|0x3333 with VALUE2 0x1234), syscon_reboot, syscon_wdt, syscon_wdt_split, ddr_flash (DDR_PT=0), ddr_sweep (informational on the FPGA: the passing caps differ) |
| B needs host UART bytes only (a script on the sandbox) | 3 | uart_echo, uart_linux, plic_uart |
| C needs a bench action or a pin model (SSD1331, keypad, gamepad, SD card, strap switch, reset pulse, pin meter/logic analyser) | 14 | oled_spi, keypad, irq_stall (host bytes + OLED), periph_access (OLED + gamepad), gamepad, gpio_irq (drives ui_in), pinmux (CTS/RTS pin), reboot_dirty, pwm_linux, audio (frequency on uo_out), syscon_strap (SW0 flip), syscon_poweroff, syscon_pinreset (rst_n pulse), sd_cs |
Not built here: sd_init, sd_reboot, spi_mixed, spi_drv (SD card bench), syscon_cfg (SoC-level strap forcing), adv_* (raw syscon-mailbox cues), tt_pins / tt_reboot (no MB frames).
Divisors: MB_DIV=1 is 3.29 Mbaud at 52.63 MHz, which the FTDI cannot receive, so every program the Makefile gives MB_DIV 1 or 4 is built with MB_DIV_ARTY (29, 113,430 baud); the reset-divisor programs (uart_hello, uart_linux, periph_access, syscon_reboot) keep the chip's 34 (96,747 baud, capture them at -b 96747). Programs with UART-rate-dependent timing are measured by the program itself, not by the bench's clock counts.
* A 'T' transaction is limited to <= 1024 bytes (flash.py sends <= 260); flash.py opens the port with DTR/RTS low, drains the SoC's traffic until 'B', and resets the flash (FF, 66, 99) before the JEDEC read. build.tcl writes no bitstream if WNS or WHS < 0.

## Test-only wrapper options
`arty_top` parameters `FORCE_RDLATE` (ORs 1 into ui_in[0], the qspi_rd_late strap) and `FORCE_NOSTREAM` (ORs 1 into ui_in[2], no flash
streaming) stand in for SW0 / SW1 when nobody can flip the switches: `make bit FORCE_RDLATE=1 FORCE_NOSTREAM=1`. Both default 0. The SoC is untouched.
`F_MHZ` and these two options change the netlist or the clock, so each variant is its own bitstream.
