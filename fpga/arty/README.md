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

## Host settings
The scripts take every host path from the environment, through `scripts/env.sh` (which first sources `$ARTY_ENV`, default
`~/.config/alphaone-arty.env`, if it exists). Defaults are neutral:

| variable | default | meaning |
|---|---|---|
| `ARTY_WORK` | `~/arty-work` | run dirs: `bits/`, `board/`, `fw/`, `golden/`, `pin/`, `set2/`, `c1/`, `c2/`, `tft/`, `tree-<sha>/` |
| `ARTY_PIN` | `$ARTY_WORK/pin` | the pin tree (`git archive $PIN src tb`) |
| `ARTY_LOCK` | `$ARTY_WORK/locks/board.lock` | flock held for a whole board session |
| `ARTY_BOARD` | `arty_a7_100t` | openFPGALoader `-b` (`arty_a7_35t` for a 35T, with a `BOARD=35t` bitstream) |
| `ARTY_SERIAL` | empty (the only board attached) | FTDI serial, for openFPGALoader `--ftdi-serial` |
| `ARTY_TTY` | `/dev/ttyUSB1` | the SoC's UART (the Arty's second FTDI channel); also the tools' `-p` default |
| `ARTY_PY` | `python3 -I` | a Python with pyserial |
| `ARTY_OFL` | `openFPGALoader` | |
| `ARTY_TOOLS` | this tree's `tools/` | flash.py, mbterm.py, bench.py |
| `VIVADO_SETTINGS` | empty (vivado on PATH) | Vivado's `settings64.sh` |
| `ARTY_SLOT` | empty (run directly) | a batch gate for heavy jobs, called as `$ARTY_SLOT [--big] cmd` |
| `OSS_CAD` | empty (tools on PATH) | an oss-cad-suite install, for `run_sim.sh`, `run_vl_rand.sh`, `yosys_check.sh` |
| `CC` | `riscv64-unknown-elf-gcc` | for `fw/set2.sh`, `scripts/bench/build_fw.sh` |

Below, `$ARTY_WORK` names the build host's run dirs where the results were recorded.

## Build (Vivado)
    make manifest PINDIR=$ARTY_PIN                         # sha256 of every pin file == git's blob at PIN
    make bit BOARD=100t F_MHZ=52.63 PINDIR=$ARTY_PIN       # build/arty.bit, timing.rpt, util.rpt, drc.rpt (heavy: through your batch gate)
Copy `build/arty.bit` back with scp if needed. `BOARD=35t` builds for xc7a35ticsg324-1L (same pins). `F_MHZ` in 52.63 | 50 | 40 | 31.25 | 55.56 | 58.82 | 62.5.
Every build reads `arty_io.xdc` (the JB pad bounds); `IO_CONSTR=0` in the environment leaves it out, for the unconstrained experiments below only (such builds stall after word 3 on several placements).

## Program, flash, capture
    make prog BOARD=100t SERIAL=$ARTY_SERIAL               # openFPGALoader, volatile
    tools/flash.py -p $ARTY_TTY build/fw1.bin              # erase, program, verify, release the SoC
    tools/flash.py --id -p $ARTY_TTY                       # JEDEC id only: ef 70 18
The UART of the SoC is the Arty's second FTDI channel (`$ARTY_TTY`): **113,430 baud, 8N1** (firmware DIVISOR 29 at 52,631,579 Hz; -1.5 % off 115200,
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
  The JB pad paths are bounded with set_max_delay -datapath_only (`arty_io.xdc`), not set_input_delay / set_output_delay: placement guards set from builds that pass on the board, not a proof (the slow-corner sum is over 19 ns, see the file). No false or multicycle paths inside the SoC.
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

## Board results (Arty A7-100T, QSPI Pmod on JB, 52.63 MHz unless stated; run dirs $ARTY_WORK/)
Scripts: `scripts/board/` (s1.sh = Set 1 vs golden, set2run.sh, loop.sh = repeat, vjob2.sh + chain_builds.sh = Vivado variants, vguard.sh = RAM guard).
Bitstreams are built with arty_io.xdc (`IO_CONSTR=1` then; the default since 11-30) unless noted. DDR_CAP mask: sim 0x3 / cap 1; board 0x6 / cap 2 (real pad and cable delay shifts the window by one step).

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

### Bitstream md5 (first 12 hex; $ARTY_WORK/bits/<name>.bit; WNS/WHS at the build's clock)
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
Tree SHAs above are the retired clone's (pre-rebase); its trees survive as copies `$ARTY_WORK/tree-<sha>`. Their fpga/arty
matches these branch commits byte for byte (git blob hashes, 2026-11-30; Vivado scratch files left in the copies ignored); src/ is the pin
(e48041b) in every build:

| clone SHA | branch commit | used for |
|---|---|---|
| c6fe075 | c674aea | fA, fB, fC, fRL, fNS, fBOTH, f50/f40/f31: Set 1, Set 2, WO-A2 C1 (Linux, benchmarks, memsoak) and every TFT/SD row |
| e2291a7 | 0d7988e | e1_*, e2_* (IN_DELAY) |
| 45b6471 | 2c0bf71 | good_base2, fail_rl1b, pIO3* |
| 961b09c | 3d1e569 | baseline_961b09c |
| a3b4300, 27533f5, 859e581 | a03a970, 9a45d98, 71eaa12 | `scripts/board/try.sh` and debug runs |
| (C2 tree2) | 096e7f3 | b0, the BENCH=0 build of WO-A2 C2 |

fpga/arty's rtl/, xdc files, build.tcl and srclist.txt at 096e7f3 equal 4768764's, so b0 is the tip's bitstream (board evidence: Set 1 cfg0-3 x4).
c674aea (fA) differs from it in arty_top.v, flash_bridge.v (bridge holds the SoC in reset after 'X'), bench_actor.v (BENCH=1 only),
arty_io.xdc and build.tcl (T scaling, the same numbers at 52.63 MHz) and the Makefile.

**t1 (12b1c10: arty_io.xdc by default, sck_reg -> jb[3] bound 9.0 ns, PULLUP on jb[0]; the tip's bitstream inputs since):** md5 be8cb5e3d29f,
WNS 0.945 / WHS 0.041 ns, sck_reg -> jb[3] 7.165 ns. Board 11-30 09:34-09:41 (`$ARTY_WORK/tft/v5/`): Set 1 cfg0-3 ALL PASS x2, 0 non-INFO diff,
0x6 / cap 2; with the b2b6993 SD images: sw/sdtest, sw/sdmulti, spi_mixed, sd_init, sd_reboot then sw/sdtest, sd_reboot then sd_init,
sd_cs: all PASS. Run again from a `git archive 226ed18` tree through `scripts/env.sh` (tftrun.sh sd_init, s1.sh cfg1): PASS.

Set 2 (fA): see above. Not done: the zero-delay funcsim of the failing netlist (xsim cannot link on the sandbox, no -lm; the Icarus gate-level run never left reset).

## WO-A2 C1: software on the board (11-28; bitstream fA, 52.63 MHz, QSPI Pmod on JB; run dirs $ARTY_WORK/c1/)
Images were built from sw/ of 7b2c239 (before da771b5, which only touches sd.c/sdtest/tb; nothing here uses it). Sim reference = `<shipped 4x4 tree>/build/sw/bench-pins/sim` (the shipped RTL through the TT pins, cap 1), Linux reference = `<4x4 Linux pins run>/console.log`.

**1. flash.py large images** (`tools/flash.py`): 64 KB block erase (D8h) over the image range only, WREN+PP of 256 B in one USB write, status poll with several bytes per frame, readback in 1024-byte frames with CRC32 (chunkwise only to locate a failure), FTDI low-latency mode. The bridge has no CRC command, so the readback crosses the UART (85 KB/s). Linux image 2,358,800 B: erase 36 x 64 KB 8.7 s, program 46.1 s (23.3 s/MB), verify 27.8 s, total 82.5 s = 35.0 s/MB (about 28.6 KB/s overall). 84 KB image: 3.1 s. `lxrun.py`, `benchrun.py` import its `program()`.

**2. Linux** (image `<4x4 Linux pack>/flash.bin` = loader CACHE_CTL_VAL=5 + the shipped 4x4 DT/kernel/rootfs, md5 c2fa9adc61b6b4ddaeda0c60101e42e1; GL Linux PASS used the same pack). `scripts/board/lxrun.py` flashes, releases and types in the same port open (reopening the port pulses DTR = reset).
* Boot: shell prompt 26.1 s after release (includes the bridge's 65536-clock restart); "Run /init" at kernel time 13.452224 s, identical to the sim.
* Script of the sim (`echo typed-ok`, `cat /proc/interrupts`, `poweroff`): the whole console output equals the Verilator transcript line for line, including every kernel timestamp (deterministic), except (a) the clint-timer count in /proc/interrupts (736 vs 545: the host types slower than the bench), (b) the "Power down" timestamp (30.586638 vs 22.786639 s, typing time) and (c) one leading empty line. ttyS0 121 and watchdog 0 equal.
* Soak (`c1-soakprep.txt` builds /tmp/s.sh; loop of 16 KB urandom cp + xxd -p compare, 256 KB zero file size check, `ls -R /bin /etc /lib /usr /sys/bus | wc -l` constant, dmesg grep for oops/panic/BUG/Unable to alloc, MemFree): **soak4: 5801 s (97 min, not the full 2 h: the loop was started with a 100 min budget), 80 rounds, err 0 in every round, MemFree 11,116 -> 11,048 kB, console alive, LXRUN DONE.** Cache on (CACHE_CTL 5) only; the cache-off image (`lx0/flash.bin`, default loader, md5 9d5cc043b6b37d5c26de4a3ea6bca69a) was built but not run.
* Aborted/failed runs, none a hardware finding: **soak1** (first loop version: 2 MB /tmp/z and 52 KB xxd strings per round) stopped being useful in round 4: `binfmt_flat: Unable to allocate RAM for process text/data, errno -12` / `nommu: Allocation of length 282624 ... failed`, MemFree 9.3 MB but no free block >= 512 KB (buddy list shows 22 x 256 kB, 0 x 512 kB): NOMMU page fragmentation from ramfs files, a script defect (log `soak1-aborted-fragmentation.txt`). **soak2** printed nothing after release (BOOT TIMEOUT 120 s), **soak3** showed the Set 1 banner `F_CLK=55555556 div=30 cfg=3`: C2's headroom firmware had overwritten the flash between my sessions (I had used --no-flash); the 55.56 MHz fw at 52.63 MHz and 113,430 baud is unreadable. Not a lock overlap (the lock was held by each), a flash content race: lesson, every session reflashes its own image. soak4 reflashed.

**3. Benchmarks vs Verilator** (`scripts/board/benchrun.py`, `cmpbench.py`, `c1-bench1.sh`; images from `make -C sw coremark dhrystone freertos fr-overflow fr-malloc fr-assert fr-exc fr-irq embench`, CM_ITER=1, GSF=1, no DDR flag so SDR): **27/27 console outputs IDENTICAL to the sim** (UART text from the loader banner to the last line, which includes the programs' own cycle counts): coremark (Clocks 13,504,355, crcs e714/1fd7/8e3a), dhrystone, freertos + 5 fault variants, 19 Embench (e.g. aha-mont64 196,157,285 clocks, nettle-aes 185,402,476, nettle-sha256 198,766,502, xgboost 178,986,578, all correct=1). No DDR cap difference arises because none of these images is DDR-flagged. First pass with --idle 3 cut 4 Embench runs (>3.7 s) before their result line; rerun with --idle 15: identical. Sim total cycle counts (SW-RESULT) in `simref/summary.txt` (coremark 19,385,392; embench-crc32 157,566,147 ...), not measurable on the board.

**4. memsoak** (`fw/memsoak.c`, `memsoak.mk`, `padflash.py`; flash image padded to 1 MB, host CRC32 0xa023aad9): per pass march C- (word), xorshift^address (write, ascending read, descending neighbour check), byte lanes, halfword lanes over [0x80002000, 0x80FFE000), CRC32 of 1 MB of flash through XIP; mode = pass & 3 toggles instruction cache (CACHE_CTL) and flash streaming (QSPI_CFG bit 0). Excluded: the program (8 KB) and 8 KB of stack. Data accesses are never cached (the cache is an instruction cache). Logic checked in the sim (small window, crc matches). 30 min run (first build, where mode 0 = cache off): 4 passes, all err 0, crc a023aad9 each time: cache off/stream as booted 506 s, cache on 118 s, cache off/stream off 506 s, cache on/stream off 118 s (run `ms1`, 1561 s). Not covered: no error injection test of the checker (sim has no fault model), the program's own 8 KB, DDR mode. The final firmware (cache on first, full range every pass) is run as `ms2`; overnight: `c1-ms1.sh`-style slices of <= 30 min under the lock.

**Overnight 11-28/29** (`c1/night.sh`, bitstream fA; log `c1/night.log`): Linux with the cache off (`lx0/flash.bin`), soak 3600 s, 27 rounds, err 0, no oops/panic/alloc failure in dmesg, console alive (LXRUN DONE, EXIT 0). memsoak (final firmware, full range every pass): 22 runs of 1560 s (`ms2`, `ms10`..`ms30`, 20:22 to 07:11), **110 passes, err 0 in every pass**, flash crc a023aad9 every pass.

## TFT + SD card (11-29; bitstream fA; 1.8" ST7735S 128x160 module with an SD socket, jumper wires, VCC 3V3 with the module's regulator bypassed; run dirs $ARTY_WORK/tft/)

Pins as the OLED + SD setup: TFT CS# uo_out[0], MOSI uo_out[1] (TFT SDA + SD MOSI), A0 uo_out[2], SCK uo_out[3] (both), SD CS# uo_out[5], TFT RESET uo_out[6], SD MISO ui_in[1]. The OLED is unplugged (same pins).

| test | result |
|---|---|
| `fw/tft_bars.S` | bars correct, order correct, inverse toggle (user, visual). The panel runs the 128x160 frame-memory mode: a 132-wide window slanted the bars (fixed in 354341a) |
| sw/sdtest (16 GB SDHC, 31,116,288 blocks) | PASS x2 (+2 timed runs): writes at 5000, 8191, 4194309, 8388613 and the last block read back match=1; "rx baud 1" at init and at the end |
| sw/sdmulti | PASS (lines as expect-big32g / expect-sdhc) |
| sw/fatfs (card written with `sw/tools/mkdisk.sh ... mbr`, FAT16 in partition 1) | PASS: mounted FAT16, all files read, OUT.BIN 3000 B written + read back, edge cases ok |
| sd_cs (b52b, bench.py) | PASS |
| sd_reboot | FAIL code 4 on a real card: tests/soc/spi_drv.S SD_CARD_INIT sends CMD8 right after CMD0's R1 with no 0xFF gap; the card returns FF FF FF FF as R7 (the bench model accepts it). Test-code issue, reported to the driver owner |
| sd_init, spi_mixed | not run: they compare read data against the SD model's formula image (model-only) |

**First init after power-up / insertion fails, 3/3:** sdtest "init rc=1" (CMD0 R1 != 0x01) and fatfs "f_mount = 3"; the next run passes every time. `fw/sd_diag.S` after a failure: idle MISO high, CMD0 answered "bf 01 ff ..". sw/common/sd.c tries CMD0 once; reported (CMD0 retry suggested). Software only.

Old vs new driver (096e7f3 vs da771b5 sd.c) on this card: sdtest and sdmulti host-timed totals equal within 1 %; host timestamps are too coarse (FTDI/capture bursts) and the card's access and busy times dominate these short tests, so the driver's BAUD 1 data path is not visible here; a cycle-counted throughput test is needed.

### Rerun at accba20 (SD fixes: CMD0 up to 10 tries, spi_drv N_RC 0xFF before each command, sdbench; 11-29 evening; run dir $ARTY_WORK/tft/v2/)

Images built on the sandbox from `git archive accba20` (`make sdtest sdmulti fatfs sdbench`; tests/soc via `fw/set2.sh`). "old" = the same tree with sw/common/sd.c from 096e7f3 (pre speed-up driver; sdbench prints rx baud -1 there). Card image for these runs: `mkdisk.sh ... mbr` plus the SD model's formula image written to blocks 2, 3 and 5 (in the gap before partition 1), so sd_init's data checks apply to the real card.

| test | result |
|---|---|
| sw/sdtest, sw/sdmulti | PASS (all lines, rx baud 1 at init and at the end) |
| first init right after inserting the card (3 insertions: fatfs, sdtest, sdbench) | **init rc=0 3/3** (it was 0/3 before the CMD0 retry) |
| sw/fatfs | PASS (mounted FAT16, all files, OUT.BIN 3000 B, edge cases) |
| sd_reboot | PASS (code 4 before the N_RC fix) |
| sd_init (formula blocks on the card) | PASS 4/4 from a clean card: 2048 bytes and 4 CRC16s checked, data phase at BAUD 2 |
| sd_cs | PASS |
| spi_mixed | **FAIL 7 of 8** (code 2, CMD0 R1 0x7F / 0x2F / 0x00, or code 1 no response); see below |

sdbench, cycle-counted (52.63 MHz, 2 runs each driver, plus one new run as the first init after an insertion; spread < 0.1 % on reads, < 6 % on writes):

| | old sd.c (096e7f3) | new sd.c (accba20) | speed-up |
|---|---|---|---|
| read x1, 256 blocks | 149,017,877 clk (46 kB/s) | 88,005,760 clk (78 kB/s) | 1.69x |
| read x8, 32 x 8 blocks | 145,548,168 (47 kB/s) | 84,335,756 (81 kB/s) | 1.73x |
| write x1, 64 blocks | 34,959,952 (49 kB/s) | 19,027,668 (90 kB/s) | 1.84x |
| write x8, 8 x 8 blocks | 37,991,244 (45 kB/s) | 22,011,656 (78 kB/s) | 1.73x |
| FatFs, DATA.BIN 64 x 16 KB = 1 MB | 1,203,925,744 (45 kB/s) | 715,563,604 (77 kB/s) | 1.68x |

Verify of the 128 written blocks (15558144..15558271, half the card) same=1 and FatFs data same=1 in every run.

**spi_mixed / single-CMD0 inits on this card.** tests/soc's SD_CARD_INIT sends CMD0 once. With both CS# high before it, this card gets out of bit step: its R1 read back is a valid R1 shifted by k bits (0x7F, 0x2F, 0x3F; no response = k 7), and every later single-CMD0 init fails until enough extra SCK edges come. Three times even sd.c's 10 CMD0 tries (80 clocks each, so k unchanged) failed right after such a test; the run after it passed. Variants on sandbox copies of the test, each after a clean sdtest:

| variant | before SD_CARD_INIT | result |
|---|---|---|
| sd_init as is | EN, then OUTW (no SCK pulse) | PASS 3/3 |
| B: spi_mixed without the OLED bytes | OUTW 0x63 with EN=0 (one GPIO SCK pulse with CS# high), DELAY | FAIL (0x7F) |
| C: spi_mixed, EN before the first OUTW | no pulse; 76 OLED bytes at BAUD 5 with SD CS# high | FAIL (0x2F) |
| D: sd_init + "DELAY; OUTW 0x63 (EN=0); DELAY" | one GPIO SCK pulse | FAIL (0x7F) |
| F: spi_mixed with TFT RESET held low | pulse + OLED bytes | FAIL 1, PASS 1 |
| H / H0: sd_init + CONTROL 3, EN, OUTW 0x63 / 0x23, DELAY | no pulse; TFT RESET released early / held | PASS 2/2 each |
| G: sw/sdtest with TFT RESET high 200 ms before sd_init | sd.c as is | PASS 2/2 |

The sim (tb_soc_periph with a probe on the SD pins) shows no runt or stray SCK edge in any of these: SCK and MOSI come from flops, and a CONTROL or EN write sets SCK to CPOL. So the cause is the card's response to CS#-high clocks, possibly with ringing on the jumper wires, and not the SoC. Fix in progress (driver owner): after each failed CMD0, one GPIO SCK pulse with every CS# high, so 10 tries walk through all 8 bit phases. It goes in sd.c and in spi_drv's SD_CARD_INIT. Board rerun pending.

### Rerun at 21cdce5 (CMD0 phase walk: one GPIO SCK pulse with every CS# high between up to 10 CMD0 tries, in sd.c and SD_CARD_INIT; 11-30 00:13-00:32; run dir $ARTY_WORK/tft/v3/, `seq3.sh`)

The card was inserted fresh, then 25 runs back to back, with no clean sdtest between them:

| test | result |
|---|---|
| sw/sdtest as the first init after insertion, sw/sdmulti, sw/sdbench | PASS (sdbench numbers as at accba20: read 78/81 kB/s, write 90/82, FatFs 77) |
| spi_mixed | **PASS 3/3** (1 in 8 at accba20) |
| variants A, B, C, D, F x2 (rebuilt on 21cdce5's tests/soc) | PASS all |
| sd_reboot | PASS 2/2 |
| sd_cs | PASS |
| sw/sdtest after the accba20 spi_mixed (single CMD0; 2 of 3 left the card out of step, R1 0x7F) | PASS 3/3 |
| sd_init, right after varD passed | FAIL code 1 (no R1 in 10 tries); cause unknown |
| spi_mixed after sd_reboot | FAIL code 2, R1 0x08 |
| sw/sdtest after sd_reboot | FAIL init rc=1 |

After sd_reboot (a reboot in the middle of a CMD17 at BAUD 255) the card is still streaming the block. 0x08 is byte 1 of block 5's formula. The 10 CMD0 tries clock out fewer bytes than the 512 + CRC left, so the next init fails (2/2). This also applies to Linux after a watchdog or soft reset during a read. Asked of the driver owner: CMD12, then about 600 bytes of 0xFF with CS# low and a busy wait, before each phase-walk pulse. Board rerun pending.

### Rerun at b2b6993 (after a failed CMD0: CMD12, 600 x 0xFF and a busy wait with CS# low, then the phase-walk pulse; in sd.c and SD_CARD_INIT; 11-30 03:07-03:33; run dir $ARTY_WORK/tft/v4/, `seq4.sh`)

The card was inserted at about 03:00 and nothing touched it until the first run. Then 36 runs back to back (34 tests and 2 runs of a deliberate control), with no clean sdtest between them:

| test | result |
|---|---|
| sw/sdtest as the first init after insertion, sw/sdmulti, sw/sdbench (destructive: writes 128 blocks at half the card) | PASS (sdbench: read x1 88,004,278 clk 78 kB/s, read x8 81, write x1 90, write x8 82, FatFs 715,616,384 clk 77 kB/s, verify same=1) |
| spi_mixed x3, variants A, B, C, D, F x2 | PASS all |
| sd_init x2 | PASS (2048 bytes, 4 CRC16s, BAUD 2) |
| sd_reboot (mid-CMD17 reboot), then sw/sdtest, x3 | PASS 3/3 (it failed at 21cdce5) |
| sd_reboot, then spi_mixed, x3 | PASS 3/3 (failed at 21cdce5, R1 0x08) |
| sd_reboot, then sd_init, x2 | PASS 2/2 |
| sd_reboot as such | PASS 8/8 |
| accba20 spi_mixed (single CMD0, control), then sw/sdtest, x2 | the control failed once (code 1) as expected; sdtest after it PASS 2/2 |
| sd_cs, final sdtest | PASS |

35 of the 36 runs passed; the one FAIL is the deliberate single-CMD0 control (it failed in 1 of its 2 runs, so it is a weak negative control). Not covered: a card left waiting for a CMD25 token; and the one unexplained sd_init code 1 at 21cdce5 did not recur.

### Rerun at 3d9e11b (a CMD0 try counts only with a valid CMD8 answer; the drain ends a cut CMD25 with 0xFD; 17 tries, no pulse after the first failed one; sd_reboot_wa/_wb; 11-30 15:26-15:46; bitstream t1; run dirs $ARTY_WORK/tft/v6/ `seq6.sh`, $ARTY_WORK/tft/v6d/ `seq6d.sh`)

Images from `git archive 3d9e11b` (`$ARTY_WORK/tft/r5/`); ab76e26 changes comments only. The card had stayed inserted since the v5 runs. Each run reloads t1 first; one board session (lock held) per sequence.

| test | result |
|---|---|
| sw/sdtest, sw/sdmulti, sw/sdbench x2 | PASS, "cmd0 tries 1" each; sdbench read x1 78 kB/s, read x8 81, write x1 90-91, write x8 82, verify 15558144..15558271 same=1, FatFs 1 MB same=1 |
| sw/fatfs | FAIL `f_mkdir("NEW") = 8` (FR_EXIST): the 11-29 PASS left NEW on the card; fatfs_test needs a freshly written image. Not a driver result |
| spi_mixed, sd_init, sd_cs | PASS |
| sd_reboot_wa (reboot 100 bytes into a CMD25 block) x2, then sw/sdtest / sd_init | PASS 2/2; sdtest after it PASS (tries 2), sd_init PASS |
| **sd_reboot_wb** (reboot in the token wait after a whole CMD25 block) | **FAIL 3/3**, code 02 (a CMD0 R1 other than 0x01 on all 17 tries), R1 0x3F; boot 2's SD_CARD_INIT (a VALUE marker at boot 2's start shows it). sw/sdtest after each: PASS (tries 2); sd_init after it PASS |
| sd_reboot (mid-CMD17) x2, then sw/sdtest / sd_init | PASS; sdtest tries 1 |
| sdbench stopped by a bitstream reload after its "write x1" line (x3) or "read x8" line (x1), then sw/sdtest | sdtest PASS, tries 1 every time: the reload came after the write window, so these do not test a cut write |

Diagnosis (v6d; variants of sd_reboot_w.S in `$ARTY_WORK/tft/r5d/`, not in git): with boot 2 passing at once (card left in the CMD25 token wait, `wbx`, or 100 bytes into a block, `wax`) and a bitstream reload before the next program, sw/sdtest passed with tries 1 (3/3), so on this card the reload already ends the CMD25 before sd.c runs. sd_init (SD_CARD_INIT) after `wbx` PASS 1/1, after `wax` **FAIL** 02 / 0x3F 1/1.

**Known gap (driver owner's decision, documented in tests/soc/spi_drv.S and sd_reboot_w.S at ab76e26; closed at ab7828f, see the next section):** SD_CARD_INIT (the tests/soc driver, 400 kHz) does not recover this card from a CMD25 a soft reset left waiting for a token, and once not after a reload that followed a cut inside a block (0x3F = an R1 ending in 00 read 6 bits off, every try); cause not found. sw/common/sd.c (same bytes, 100 kHz) recovered from every state the board gave it (tries 1 or 2, 0 failures), but its 0xFD path is proven against tb/sd_spi_model.v only, since no run left a CMD25 open when it started. A CMD24 left waiting for its token is not recovered by either driver. In simulation (test-soc-spi) sd_reboot_wa and _wb pass. Possible follow-up: per-try trace build, a 100 kHz SD_CARD_INIT, 0xFD followed by 16 x 0xFF, a C test that cuts a CMD25 and calls sd_init without a reload.

### A CMD25 cut by a soft reset, no reload (sw/sdcut, review SF8), and the fix at ab7828f (11-30; bitstream t1; run dirs $ARTY_WORK/tft/v7/ `seq7.sh`, v8/ `seq8.sh`, v9/ `seq9.sh`)

sw/sdcut boots twice; a marker in PSRAM survives the soft reboot. Boot 1 runs sd_init and starts a CMD25 at block 15558400 (sd_blocks/2 + 256). CUT=1 stops 100 bytes into the block; CUT=2 stops after a whole block, its data response and busy, so the card waits for the next token. Boot 1 then reboots with no bitstream reload, and boot 2's sd_init must recover the card (CUT=2 also reads the block back). Each sdcut capture spans both boots; every other program starts after a t1 reload.

v7, images at a0af071 (`$ARTY_WORK/tft/r6/`):

| test | result |
|---|---|
| sdcut1 x3 | PASS, cmd0 tries 2 |
| **sdcut2** x3 | **FAIL 3/3**: boot 2's sd_init rc=1 after 17 tries. The next 2-3 programs' inits also failed, then the card recovered by itself (tries 1) |

v8, diagnosis builds at 980629f (sdcutd1..3, `$ARTY_WORK/tft/r7/`; boot 2 runs the CMD0/CMD8 tries itself, logging each, in rounds 5 s apart): DIAG=1 (as sd.c) x1 and DIAG=2 (an SCK pulse with CS# low after the drain) x2 failed all 17 tries of round 0, try 1 reading 00 (busy) and tries 2 to 17 reading `w=ffffc13f...` (R1 0x04 read 2 bits off), and recovered in round 1 on try 1. DIAG=3 (16 x 0xFF after the drain's 0xFD) recovered in round 0 on try 2, x2. Cause: a card waiting for a CMD25 token takes CMD0's "FF 40" as the stop-tran token 2 bits off and goes busy (try 1 reads 00). It has then left the CMD25, so each drain's 0xFD starts a 48-bit command frame; ready_wait returns while that frame is open and CS# goes high, and the next CMD0 is misframed. SCK pulses, with CS# high or low, do not end the frame; the bytes of 0xFF after the 0xFD do (review N14).

v9, the fix at ab7828f (`$ARTY_WORK/tft/r8/`; sd.c and SD_CARD_INIT drain with 0xFD then 17 x 0xFF before the ready wait; SD_CARD_INIT's try needs a CMD8 R1 of 01, review N13); 30 runs, 0 failures:

| test | result |
|---|---|
| sdcut1 x3, sw/sdtest after each | PASS, cmd0 tries 2; sdtest PASS, tries 1 |
| sdcut2 x3, sw/sdtest after each | PASS, cmd0 tries 2, readback 15558400 match=1; sdtest PASS, tries 1 |
| sd_reboot_wa x3, sd_init after each | PASS; sd_init PASS |
| sd_reboot_wb x3, sd_init after each | PASS (was FAIL 3/3 at 3d9e11b); sd_init PASS |
| sw/sdtest, sw/sdmulti, sw/sdbench | PASS, cmd0 tries 1 |
| spi_mixed, sd_init, sd_cs | PASS |

The SF8 gap and the sd_reboot_wb known gap above are closed on this card. A CMD24 cut while waiting for its token was not part of these runs.

## ENC28J60 Ethernet (12-03; bitstream t1; the TFT and SD card removed; run dirs $ARTY_WORK/enc/ and the sandbox's enc work dir)

Module: the 12-pin ENC28J60 board (5V, GND, INT, CLK, SO, WOL, SCK, SI, RST, CS, 3.3, GND), powered on its 3.3 pin, 5V open, cable to a switch with a DHCP router.

| ENC28J60 | Arty | SoC |
|---|---|---|
| 3.3 / GND | JC 6 / JC 5 | VCC 3V3 / GND |
| SCK | JC4 | `uo_out[3]` SCK |
| SI | JC2 | `uo_out[1]` MOSI |
| SO | JA2 | `ui_in[1]` MISO |
| CS | JC1 | `uo_out[0]` (resets high) |
| RST | JC9 | `uo_out[6]` (resets low: the chip stays in reset until OUT bit 6 is set) |
| INT | JA10 | `ui_in[7]` (GPIO input-change interrupt, PLIC 4) |
| CLK, WOL, 5V | open | |

**sw/enctest** (bare metal, SPI mode 0): EREVID 0x06 (rev B7) and PHY ID 0083/1400 read correctly at BAUD 7, 4, 3, 2 and 1 (3.3 to 13.2 MHz); a DMA checksum's DMAIF takes INT# low, GPIO IN_IP bit 7 catches the edge, and clearing DMAIF takes INT# high. Link 0 when read 2 ms after reset (Linux sees the link come up 0.9 s after opening the device).

**Linux** (sw/linux4x4: `build-enc.sh`, `pack-enc.sh`, `arty-enc28j60.dts`, the `alphaone-gpio-intc` irqchip; kernel 6.8-rc1 + networking, Image 3.0 MB, `ip=dhcp`; `scripts/board/lxrun.py`):
* First boot: `enc28j60 spi0.0: chip not found`. No loader set SPICTL.EN (boot contract rule 3; `spi-oc-tiny` never writes it), so MOSI and SCK stayed on the GPIO OUT bits. `sw/linux/recipe/stub.S` now sets it, with every CS# high, before it jumps to the kernel.
* Second boot: `/soc/interrupt-controller@10010018: 8 input-change interrupts on parent irq 4`; eth0 link up, half duplex (10BASE-T); `IP-Config: Got DHCP answer from 192.168.1.1, my address is 192.168.1.162`. `/proc/interrupts`: `alphaone-gpio 7 Edge enc28j60`, counting with the traffic (145, then 228 during the pings below).
* Ping from a laptop on the same switch: 15/15 replies, then 30/30 and 30/30, all at 56 bytes, and 10/10 at 1400 bytes, so 0 % loss. The first run also shows 5 send errors ("+5 errors"); I didn't look into them. RTT 78-135 ms at 56 bytes and 109-160 ms at 1400 bytes: the SPI is polled, at 8.77 MHz.
* eth0's RX `drop` counter climbs with background traffic (36 at the first read, 56 four reads later). I take these to be frames that no protocol handler takes, IPv6 and multicast with IPv6 off, but I have not checked that.
* Network tools (12-03): `sw/linux/recipe/build.sh` rebuilt from scratch on the sandbox in 24 min. Its busybox now has ifconfig, ip, route, ping, udhcpc, nc, wget, httpd, nslookup, arp, netstat, traceroute and tftp, and `/etc/resolv.conf` is a link to `/proc/net/pnp`, which `ip=dhcp` fills. The rootfs is 362 KB and the Image 3.09 MB (`build-enc.sh` takes that rootfs). On the board:
  * `ifconfig`, `ip route` and `arp` show eth0 (interrupt 7) and the default route via 192.168.1.1.
  * `ping 192.168.1.1` 4/4; `nslookup example.com` resolves through the router; `wget http://example.com/` fetches the page.
* Throughput, link 10 Mbit/s half duplex. Every TCP test ran between the board and the sandbox PC, wired on the same switch:

  | direction | test | result |
  |---|---|---|
  | board to PC | `nc -l -p 5001 < 512 KiB` | 524,288 B in 35.9 s = 14.6 KB/s (117 kbit/s), steady |
  | board to PC | busybox `httpd`, `curl` of 512 KiB | 524,288 B in 31.9 s = 16.4 KB/s (131 kbit/s); a missing file gives 404 |
  | PC to board | 512 KiB to `nc -l -p 5000 > /tmp/rx`, sender's SO_SNDBUF 4 KB | 524,288 B, all of it in /tmp/rx, in 37.0 s = 14.2 KB/s (113 kbit/s) |
  | internet to board | `wget` of a 138,611 B file from deb.debian.org, 3 times | 415,833 B in 28 s (1 s clock, DNS and connection setup included) = about 15 KB/s |

  About 1.2 % of the wire rate. The cost is probably the polled SPI path, with a byte-level `spi-oc-tiny` transfer per byte at 8.77 MHz from a 52.63 MHz core that fetches from QSPI PSRAM, but no profile was taken.
* **Faster (12-03, `sw/linux4x4/enc28j60-fastspi.patch`; its fast-cs form was superseded on 12-04 by the SPI host driver, below).** During a transfer the CPU was busy about 100 % of the time (`/proc/stat`), so the link was not the limit; the core runs Linux at about 1.2 M instructions/s.
  * A kernel profile (`CONFIG_PROFILING`, `profile=3`, `/proc/profile` read back over httpd) put about half the busy time in the SPI core: validation, statistics, delays and gpiod CS# toggles, once per message. The enc28j60 driver sends one message per register access. The SPI byte loop itself took 5 %, and TCP/IP under 5 %.
  * The patch adds a DT property, `alfadelta10010,fast-cs = <&gpo 0>`. With it, the driver's four SPI primitives drive tiny_spi and the CS# bit directly and polled, mirroring spi-oc-tiny's polled loop. The 210 ns CS# hold applies only to MAC/MII registers; ndelay's 64-bit divide costs more than the access.
  * Results with the sandbox PC on the same switch, 512 KiB of random data each way, MD5 checked on the PC: 3 rounds, then 2 more on the clean rebuild from the committed scripts.

    | | before | fast SPI |
    |---|---|---|
    | PC to board | 14.2 KB/s | 55.5-55.8 KB/s (3.9x) |
    | board to PC | 14.3 KB/s | 30.9-31.1 KB/s (2.2x) |
    | ping from the laptop | 78-135 ms | 25-84 ms, 36 ms average |

  * Every round trip was MD5-identical.
  * TX keeps one frame in flight, with a workqueue hop and an IRQ-thread hop per frame; changing that would mean reworking the driver.
  * BAUD 1 (13.2 MHz) gave TX +3 %. The run lost its link at 108 s, but the cable turned out to be failing, so that run shows nothing about BAUD 1; the DT stays at BAUD 2.
* **SPI host driver (12-04, `sw/linux4x4/spi/`).** `spi-alphaone` replaces `spi-oc-tiny` in `kernel-enc.config`, and the fast-cs patch above is gone: `enc28j60-fastspi.patch` now uses the driver's raw API, which shares the bus with the other SPI devices (TFT, SD card).
  * One `transfer_one_message` per message. Mode and BAUD are written before CS# asserts, and CS# is written directly with the gpio-mmio shadow kept in step, not through gpiolib.
  * TX bytes are not polled: a TXDATA write waits in hardware while the holding register is full, and any OUT, CONTROL or BAUD write waits until the engine is idle.
  * Buffers move as words, one PSRAM access per 4 bytes, and MMIO in the loops is unfenced. Loops are bottom-tested and kept in small functions: the I-cache is 256 B direct-mapped, and a loop whose test lands apart from its body evicts itself.
  * `alfadelta10010,rx-max-frequency` caps SCK for transfers that receive (BAUD 2, the silicon's read limit); writes may run up to clk / 2.
  * Raw API (`alphaone-spi.h`): one call per access. Its short path (up to 8 bytes) is inline in the caller. It skips the mutexes when nothing else can be on the bus: one CPU, no kernel preemption, no message in progress, no bus lock. It runs with interrupts off and read-modify-writes the OUT register for CS#. Otherwise it takes the I/O mutex, and the bus lock mutex while a bus lock is held.
  * Cost model, measured: on this core an access costs its code (cold out-of-line calls into gpio-mmio or the mutexes) and its PSRAM loads more than its bytes on the wire. A first raw API that called out per access was slower than the fast-cs patch (read_op 265 us). Also, gpio-mmio's `bgpio_bits` follows `ngpios` (8), not the 32-bit register.
  * spidev, `sw/linux4x4/spibench` on a spare CS# 1 (`arty-enc28j60-spibench.dts`, nothing fitted). Messages are 4 KB, and spidev's own copy is included:

    | | spi-oc-tiny | spi-alphaone |
    |---|---|---|
    | TX, 26.3 MHz | 132 KB/s | 636 KB/s (4.8x) |
    | TX, 13.2 MHz | 137 KB/s | 632 KB/s (4.6x) |
    | TX, 8.77 MHz | 106 KB/s | 525 KB/s (4.9x) |
    | RX (spi-oc-tiny at 26.3 MHz, spi-alphaone capped at 8.77) | 139 KB/s | 478 KB/s (3.4x) |
    | full duplex | 115 KB/s | 360 KB/s (3.1x) |
    | 2-byte message | 3195 us | 2058 us |

  * ENC28J60 per access: a scratch timing loop in the driver, 20000 register accesses and 200 buffer accesses of each kind, 25 s after boot:

    | | fast-cs patch | raw API |
    |---|---|---|
    | register read | 116 us | 78 us |
    | register write | 105 us | 59 us |
    | buffer read, 1500 B | 2920 us | 2146 us |
    | buffer write, 1500 B | 3493 us | 1708 us |

  * ENC28J60 network, same setup as above, 3 rounds each, MD5-identical:

    | | stock driver, SPI core | fast-cs patch | raw API |
    |---|---|---|---|
    | PC to board | 14.2 KB/s (spi-oc-tiny), 28-30 KB/s (spi-alphaone) | 56.3-57.1 KB/s | 57.8-60.8 KB/s |
    | board to PC | 14.3 KB/s (spi-oc-tiny), 21-23 KB/s (spi-alphaone) | 30.6 KB/s | 32.3-32.6 KB/s |

    The fast-cs and raw API columns were measured the same day.
  * Bus sharing: a spibench loop (full duplex 4 KB and 2-byte messages) ran on CS# 1 while the ENC28J60 moved 512 KiB each way. The transfer was MD5-identical at 40.7 / 23.2 KB/s with the CPU shared, and all 77 spibench runs completed without an error.
* **Cabling (12-03).** The link dropped twice during transfers, and its LEDs went dark on the module and the switch. A reboot did not bring it back, and neither did the old SPI-core kernel, a chip power cycle or `ifconfig down/up`. A bare-metal PHY watch (PHCON1 0000, so not powered down and not in loopback; PHSTAT2 LSTAT 0 for 30 s) showed nothing reaching the PHY. A different cable brought the link up within 1 s. The first cable is a wall run to switch port 1, and either the run or the port is marginal; the second cable was faulty. The board is now on a third cable, on port 2.
* Pitfalls met on the way:
  * The laptop on the same LAN had its WiFi address set `noprefixroute`: it had no subnet route, so it sent the board's traffic through the router while the board answered it directly. The router dropped the TCP handshake's last ACK (asymmetric path); the board sat in SYN_RECV, and httpd and nc looked dead from the laptop. ICMP ping worked both ways from the laptop. Test from a host with a direct route.
  * A background `nc` that reads the terminal (`nc -l -p 5000 > /dev/null &`) is stopped by hush's job control (SIGTTIN) as soon as it reads stdin, and the TCP window then fills. Give it stdin: `< /dev/null` or a file.
  * `fpga/arty/scripts/board/lxcon.py` keeps one console open and types each line appended to a command file. Reopening the port pulses DTR, which resets the SoC.

## Shared SPI bus: ENC28J60 + SD card + ST7735S TFT (12-06; bitstream t1; run dirs: the sandbox's enc work dir, c32-c43)

All three devices on one bus, all in SPI mode 0. The TFT module's own SD socket is the SD card. ENC RST# and TFT RESET are tied to 3.3 V, so only software resets are used. The ENC reset hog on OUT bit 6 is gone: that bit is now TFT CS#.

| Signal | Arty | SoC |
|---|---|---|
| ENC CS# | JC1 | `uo_out[0]` (CS# 0) |
| MOSI (ENC SI, SD DI, TFT SDA) | JC2 | `uo_out[1]` |
| TFT A0 (D/C) | JC3 | `uo_out[2]` |
| SCK | JC4 | `uo_out[3]` |
| SD CS# | JC8 | `uo_out[5]` (CS# 1) |
| TFT CS# | JC9 | `uo_out[6]` (CS# 2; OUT resets to 0xB9, so this one starts low) |
| MISO (ENC SO, SD DO) | JA2 | `ui_in[1]` |
| ENC INT# | JA10 | `ui_in[7]` |

**sw/bustest** (bare metal; it raises every CS# first):
* ENC: rev 06 and PHY ID 0083/1400 at 8.77 and 13.16 MHz, the same again after the TFT traffic.
* SD: init in 2 CMD0 tries, SDHC, 31116288 blocks; block 0 in mode 3 (`common/sd.c`) and in mode 0 at 8.77 and 13.16 MHz, CRC16 b664 each time, 55aa signature, the same after the TFT traffic.
* TFT: a 40960 B frame takes 62.0 ms at both 13.16 and 26.3 MHz, so the bare-metal loop is the limit, not the wire. PASS.

**Linux** (`sw/linux4x4`: `kernel-enc.config` now has the block layer, MMC block, FAT/VFAT and fbdev; `arty-enc28j60.dts`; `pack-enc.sh` with `STUB_CS_HIGH` 0x61):
* At boot: `st7735fb spi0.2: fb0: 128x160 RGB565, 13157895 Hz, 16-bit SPI words`; `mmc_spi spi0.1: data stage on the AlphaOneSoC SPI host's raw API`; `mmcblk0: mmc0:0000 SC16G 14.8 GiB`, `p1` (3 MB FAT); eth0 up by DHCP.
* The tools are in the initramfs: `blkbench`, `fbbench`, `spibench`.

* **SD card** (`blkbench`; raw reads are of `/dev/mmcblk0`, 4 MiB after a cache drop, 3 runs each; FAT write is 2 MiB to a file on p1 plus fsync; FAT read reads it back after a remount, with every word checked, 0 bad in every run):

  | | raw read | FAT write | FAT read |
  |---|---|---|---|
  | stock `mmc_spi` over the SPI core, reads at 8.77 MHz | 86-99 KB/s | 54 KB/s | 84 KB/s |
  | same, CRC off (`mmc_core.use_spi_crc=0`) | 122 KB/s | 62 KB/s | 107 KB/s |
  | `mmc_spi-fastspi.patch`, reads at 8.77 MHz (the DT as committed) | 203-204 KB/s | 65 KB/s | 141 KB/s |
  | same, reads at 13.16 MHz (`rx-max-frequency` 13157895) | 215 KB/s | 64 KB/s | 147 KB/s |
  | same, reads at 13.16 MHz, CRC off | 284-286 KB/s | 69 KB/s | 174-175 KB/s |

  * A kernel profile (`CONFIG_PROFILING`, `profile=4`) of the stock raw read showed where the time went: `crc_itu_t` 21 %, the SPI core's per-message path about 27 % (`__spi_validate`, `__spi_sync`, `spi_finalize_current_message`, the pump, statistics), and the duplex byte loop 13 %. `mmc_spi` sends one message per status byte while it hunts for the data token, then one per block.
  * The patch runs the data stage (status reads, token hunt, the block, its CRC and the early status byte) through `alphaone_spi_raw_held()`. That is a raw-API call for a device that holds the bus lock and whose last message left CS# asserted. It sends 0xff fill with an RX-only loop. The patch also replaces `crc_itu_t` with a table-free CRC16 that reads whole words. With no data cache, every table lookup is a PSRAM access.
  * After the patch: CRC about 24 % of the read time (about 70 clocks a byte, at roughly 5 clocks an instruction in the I-cache), the RX loop about 21 % (wire-bound at 8.77 MHz), and the page-cache copy to the user buffer 16 %.
  * Code layout matters. Before the CRC loop was bottom-tested, one build read at 171 KB/s and another at 206 KB/s, with the same source apart from a debug print. No CRC errors were logged (they were raised to warnings for that check). The 256 B direct-mapped I-cache is the likely reason.
  * Reads at 13.16 MHz were clean on this wiring: 8 MiB verified with CRC off. They are worth only 5 % with CRC on, so the DT keeps the silicon's 8.77 MHz.
  * CRC off is a boot argument, `mmc_core.use_spi_crc=0`. It gives +40 % on raw reads and +20 % on FAT reads, but transfer errors then go undetected. The DT keeps CRC on.
  * Writes were not profiled. FAT write stays at about 65 KB/s in every configuration.
* **TFT** (`fbbench /dev/fb0 20`; st7735fb, 16-bit SPI words, no byte-swap copy):

  | | 13.16 MHz (DT) | 26.3 MHz |
  |---|---|---|
  | flush only (FBIOPAN_DISPLAY), whole frame | 31.1-36.2 ms (28-32 fps; 36.2 in one boot of four) | 31.2 ms (32 fps) |
  | mmap + draw + pan | 41.1-43.9 ms (23-24 fps) | 41.2 ms |
  | write() of a whole frame | 46.8-47.8 ms (21 fps) | 46.8 ms |
  | write() of 16 rows | 7.2-7.3 ms (137-139 /s) | 7.9 ms |

  The send loop costs about 40 clocks a byte: a PSRAM word load and four TXDATA stores per 4 bytes. That is longer than a byte on the wire at 13.16 MHz (32 clocks), so 26.3 MHz, outside the panel's datasheet, buys 6 %. The DT stays at 13.16 MHz. A `write()` costs the copy into the frame as well. An app that draws in the mmap and pans saves that copy, and a partial `write()` sends only the rows it touched. The `refresh_hz` attribute (`/sys/bus/spi/devices/spi0.2/refresh_hz`, 0 by default) makes a timer flush the whole frame, for apps that only draw in the mmap.
* **Network** (ENC writes now at 13.16 MHz): PC to board 57.6-60.7 KB/s, board to PC 31.7-33.1 KB/s, MD5-exact, 2-3 rounds in each of 5 boots. That is the same as before. TX is CPU-bound, so the faster writes don't show.
* Pitfall: `/sys/class/graphics/fb0/` has no `refresh_hz`. It is the SPI device's attribute.

## ENC28J60 send and receive path (12-13; bitstream t1; run dirs: the sandbox's enc work dir, c44-c62)

* **Where the time goes.** A scratch build logged driver events (IRQ thread start and end, TXRTS, TX done, each RX frame, `start_xmit`) with the cycle counter and the idle loop's cycle total, read back through `/proc/enctrace`. During `nc` TX the core is idle 0 % of the time, during httpd's sendfile 4 %. One 1 KB `nc` segment costs about 29.5 ms of CPU:
  * 11.6 ms from the IRQ thread's end to the next `start_xmit`: `nc`'s poll, read and write, and the TCP/IP send path;
  * 5.4 ms to take in the peer's ACK and run it through the stack;
  * about 8 ms in the driver and its context switches (the work item, the IRQ thread, ksoftirqd), the rest waiting for the frame on the wire.

  So TX is CPU-bound, and per-packet code, not bytes, is the cost. A ping took about 14 ms of CPU from its RX interrupt to the reply's `start_xmit`, but that trace ran before the CRNG was seeded (below).
* **Three driver steps** (`enc28j60-fastspi.patch`, fast mode only; the stock path is unchanged):
  1. 25a748e: frames go out from the IRQ thread, not a work item. `start_xmit` wakes the thread, or leaves the frame for the thread's loop when it runs inside the thread's own softirqs. The TX-done path frees the frame and wakes the queue with BH off, so the TSQ tasklet and the qdisc hand the next frame back in the same thread.
  2. 6412be0: no register access that changes nothing. The driver keeps ERDPT, EWRPT and ETXND as last set and as moved by buffer reads and writes, and writes only the bytes that differ. It reads an odd frame's pad byte, so the next header read starts where ERDPT already is. It leaves TXRTS to the chip, and writes a waiting frame before it polls EIR.
  3. 90dcafc: received frames go up the stack with `netif_receive_skb()` under `local_bh_disable()`, not through `netif_rx()`'s backlog queue.

  512 KiB of random data each way with the sandbox PC on the same switch, MD5 checked every time. Ping is 60 x `-i 0.537` (not a multiple of the 33.3 ms tick) with the CRNG seeded (below), min/avg:

  | | d964f4b | 1: IRQ thread | 2: fewer accesses | 3: no backlog | final build (clean tree) |
  |---|---|---|---|---|---|
  | PC to board | 58.6 KB/s | 67.0 | 72.5 | 72.9-73.7 | 71.9-75.1 |
  | board to PC, httpd sendfile | 56.5 KB/s | 67.6 | 68.8-69.9 | 70.2-71.1 | 69.6-70.8 |
  | board to PC, `nc` | 32.1 KB/s | 32.4 | 33.0-33.2 | 34.0-34.3 | 33.3-33.9 |
  | ping 56 B | 14.1/16.5 ms | 12.1/13.4 | | 11.0/12.3 | 11.2/12.5-12.7 |
  | ping 1000 B | 18.8/21.1 ms | 16.0/17.5 | | 15.0/16.5 | 15.2/16.8 |

  Steps 1-3 were built on the sandbox's scratch tree (CONFIG_PROFILING and an idle-cycle counter, neither used at run time); the last column is the committed tree.
* **`nc` stays near 34 KB/s.** busybox `nc` reads and writes 1 KB at a time (`COMMON_BUFSIZE`). Every segment is one 1 KB write, the peer ACKs each, and the next write comes after that ACK has been through the stack, so the CPU cost per segment sets the rate. httpd's sendfile shows what the path carries with full-size segments.
* **Ping and the CRNG.** Pings ran at 19-22 ms for the first 7 minutes after boot and at 11-14 ms after. A continuous ping put the step at 436 s of uptime, and "random: crng init done" came at 565 s. Until the kernel's CRNG is seeded, each random draw goes the slow way (an extract from the input pool, then a ChaCha block), and every ICMP reply draws one for its IP ID. TCP draws none per packet, so throughput did not move. A blocking `/dev/random` read runs the kernel's jitter-entropy loop and seeds the CRNG in 9.5 s here (uptime 59.4 to 68.9 s). The image's own rcS (1424d9d, in build-enc.sh's second cpio, over the recipe's) now starts that read in the background at boot. With it, "crng init done" comes at 34 s.
  * Measuring: an interval that is a multiple of the tick (`-i 1` = 30 ticks) samples one phase of it. Use something like `-i 0.537`, and wait for "crng init done".
* **Soak** (final build, after the bench): 24 rounds of 512 KiB in, the same file back out by `nc` and by httpd, and 100 pings at 0.29 s, about 50 minutes: PC to board 71.9-75.1 KB/s, `nc` 33.3-33.9 KB/s, httpd 70.0-70.8 KB/s, 0 of 2400 pings lost. The board's busybox has no `md5sum`, so the MD5s were taken on the PC: the file `nc` sent back matched the original in all 24 rounds, which covers the receive as well. httpd's MD5 was checked twice in the bench and on the last soak round, but not logged per round (`soak.sh` marked every round MISMATCH because it looked for a board-side MD5).
* Once, on step 1's image (c59), the board answered no ping for the whole run after the seeding read, with no console message, no link change and the same DHCP address. It did not come back in 7 other boots of the new driver or the soak, and the cause is unknown.
* Not taken:
  * two TX slots in the ENC buffer: they would shrink the RX ring, and the CPU, not the wire, is the limit;
  * checksum offload and scatter-gather through the ENC's DMA checksum: per-packet code costs more than the bytes;
  * dropping the IRQ loop's last, usually empty, pass: that relies on the INT# edge after EIE.INTIE is set again, for about 3 accesses per wake;
  * a larger `nc` buffer: that is a busybox change, not the driver.
* **TFT pitfall:** after a power cycle the panel stayed white under both Linux and a bare-metal probe (`tfttest`: CS#/A0 levels, then init and colour fills at 411 kHz, 3.3 MHz and 13 MHz). Reseating the jumper wires, same order, fixed it: a loose contact. Under Linux `fbbench` then left its 8 bars.
