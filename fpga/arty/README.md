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
