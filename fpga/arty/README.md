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
`IN_DELAY` (0..3, default 0, test only) puts that many clk register stages between the JB data pins and the SoC's uio_in (the bridge and the run monitor keep seeing the pins): a longer round trip, used to exercise `FORCE_RDLATE`.
`F_MHZ` and these options change the netlist or the clock, so each variant is its own bitstream.

## Board results (Arty A7-100T, QSPI Pmod on JB, 52.63 MHz unless stated; run dirs on the sandbox ~/regr/fpga-arty/a1/)
Scripts: `scripts/board/` (s1.sh = Set 1 vs golden, set2run.sh, loop.sh = repeat, vjob2.sh + chain_builds.sh = Vivado variants, vguard.sh = RAM guard).
Bitstreams are built with `IO_CONSTR=1` (arty_io.xdc) unless noted. DDR_CAP mask: sim 0x3 / cap 1; board 0x6 / cap 2 (real pad and cable delay shifts the window by one step).

| bitstream | firmware | result | DDR_CAP mask |
|---|---|---|---|
| fA (WNS +0.94, WHS +0.07) | Set 1 cfg0, cfg1, cfg2, cfg3 | ALL PASS x4, 0 non-INFO diff lines vs golden | 0x6, cap 2 |
| fA | Set 1 cfg3 x25 re-flash/reset | 25/25 ALL PASS, mask 0x6 25/25 | 0x6 |
| fA | Set 2 cache_ctl, ddr_sweep, clint_decode, pwm_timer, syscon_regs, syscon_wdt, syscon_wdt_split, syscon_reboot, uart_hello | PASS (9/9) | ddr_sweep picks cap 2 |
| fA | Set 2 syscon_fail | expected FAIL frame (code 0x5A, value 0x1234) = pass | |
| fA | ddr_flash DDR_PT=1, 2 | PASS | |
| fA | ddr_flash DDR_PT=0, 3 | outside the board window (mask 0x6): N/A by design (the program runs its own code from flash at that cap) | |

### Boot failure of unconstrained builds (investigated 11-28)
Builds without arty_io.xdc stalled after the third instruction word on several placements (counters sck_rises=96, CS0 low, SCK low). The pin
record is correct (words 17 01 01 60 / 13 01 01 00 / 97 02 00 60), the SoC's capture path is not: worst pad to capture flop data path 7.5 ns
(failing placement) vs 5.9 ns (booting placement), against a 19 ns SDR round trip of SCK OBUFT 3.6 + tCLQV 6 + cable 2 + pad to flop. The
min pad to flop path is 2.1 ns, so the next nibble arrives at T + about 7 ns, before the late sample at 2T: `FORCE_RDLATE=1` cannot rescue it (the bounded
rd_late=1 build does not boot either). With the pad paths bounded (`arty_io.xdc`, set_max_delay -datapath_only 6.5 ns in, 15 ns out)
every placement tried boots. IOB packing is impossible (pad nets drive several flops and logic).

### Strap variants, frequency and round-trip tests (all IO_CONSTR=1 builds, 11-28)
| bitstream (tree) | options | Set 1 cfg0-3 | DDR_CAP mask (sim 0x3, cap 1) |
|---|---|---|---|
| fA (c6fe075) | none, 52.63 MHz | ALL PASS x4, 0 non-INFO diff; cfg3 x25: 25/25 | 0x6, cap 2 |
| fNS | FORCE_NOSTREAM=1 | ALL PASS x4, 0 non-INFO diff; banner straps 00000000 -> 00000002 | 0x6, cap 2 |
| fRL, fBOTH | FORCE_RDLATE=1 (alone, with NOSTREAM) | no boot (stall after word 3, sck_rises 96 / 136): rd_late's late sample (3 clocks) needs a round trip > 1 clock; here it is about 7-18 ns | n/a |
| f50 | 50 MHz (fw div 27, 115,740 baud) | ALL PASS x4, 0 non-INFO diff | 0x6, cap 2 |
| f40 | 40 MHz (fw div 22, 113,636 baud) | ALL PASS x4, 0 non-INFO diff | 0x2, cap 1 |
| f31 | 31.25 MHz (fw div 17, 114,890 baud) | ALL PASS x4, 0 non-INFO diff | 0x3, cap 1 (= sim) |
| e1_rl0 | IN_DELAY=1 | cfg1, cfg3 ALL PASS | 0xc, cap 3 |
| e1_rl1 | IN_DELAY=1, FORCE_RDLATE=1 | cfg1, cfg3 ALL PASS (straps 00000001) | 0xc, cap 3 |
| e2_rl0 | IN_DELAY=2 | **no boot** (sck_rises 88) | n/a |
| e2_rl1 | IN_DELAY=2, FORCE_RDLATE=1 | **ALL PASS x4**, 0 non-INFO diff | 0x30, cap 5 |
FORCE_RDLATE=1 at 31.25 MHz was not built: the late sample needs rt_min > 1 clock (32 ns there), and rt_min is about 7 ns.
The IN_DELAY pair proves the rd_late RTL path on hardware: at the same added round trip (two clk stages) rd_late=0 fails and rd_late=1 passes.

### Bitstream md5 (first 12 hex; sandbox ~/regr/fpga-arty/a1/bits/<name>.bit; WNS/WHS at the build's clock)
| name | tree | options | md5 | WNS / WHS ns |
|---|---|---|---|---|
| baseline_961b09c | 961b09c, no IO xdc | monitor build, boots | 684ac881fa3f | WNS 4.263 / WHS 0.063 |
| fail_rl1b | 45b6471, no IO xdc | RD_LATE=1, does not boot | 7083a458c828 | 4.441 / 0.063 |
| good_base2 | 45b6471, no IO xdc | none (boots) | dfb15636cbfd | 4.263 / 0.063 |
| pIO3 | 45b6471 + arty_io.xdc | none | 48d671e67432 | 0.994 / 0.054 |
| pIO3_exp | same, Explore | none | 987cbb9a62d3 | 1.026 / 0.080 |
| pIO3_rl1 | same | FORCE_RDLATE=1 (no boot) | 48903abac686 | 1.367 / 0.037 |
| fA, fB, fC | c6fe075 + arty_io.xdc | none (Default / Explore / SpreadLogic_high place directives: same result) | 5559d5429f01, c6218bbbb6af, 6cd962c6dbdb | 0.937 / 0.069 |
| fRL | c6fe075 | FORCE_RDLATE=1 | f6fdc1e15468 | 0.927 / 0.029 |
| fNS | c6fe075 | FORCE_NOSTREAM=1 | f92d97ea7169 | 1.169 / 0.060 |
| fBOTH | c6fe075 | both | b50a4267a662 | 0.744 / 0.055 |
| f50 / f40 / f31 | c6fe075 | F_MHZ 50 / 40 / 31.25 | 34f4e9d2698f / bbe94c10c3ee / 9818e6dce986 | 1.007 / 0.022; 1.036 / 0.043; 0.350 / 0.036 |
| e1_rl0 / e1_rl1 | e2291a7 | IN_DELAY=1, RDLATE 0 / 1 | ce36456e42e0 / d3b99520f679 | 1.502 / 0.032; 0.891 / 0.036 |
| e2_rl0 / e2_rl1 | e2291a7 | IN_DELAY=2, RDLATE 0 / 1 | ca1fb4d52b69 / 665d74d775b1 | 0.842 / 0.072; 1.187 / 0.024 |
Set 2 (fA): see above. Not done: the zero-delay funcsim of the failing netlist (xsim cannot link on the sandbox, no -lm; the Icarus gate-level run never left reset).
