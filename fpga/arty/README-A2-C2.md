# WO-A2 C2: bench actor and clock headroom (Arty A7-100T)

## What was built
`rtl/bench_actor.v` (parameter `BENCH=1` of `arty_top`, default 0 = the fA netlist logic; `make bit BENCH=1`). Outside the SoC, passive on `uo_out`/`uio_oe`:
* a **cue handler**: decodes the SoC's own UART TX (uo_out[4], any baud: `BITCLK` = 16 x the program's divisor), frames 0x10 code / 0x11 VALUE / 0x12 / 0x13 FINISH, text. On the n-th cue (n < 16) it runs a host-written table entry within a few clocks (MB_CUE_WAIT is 3000 clocks, a USB round trip is far longer): force/OR/AND of ui_in bits (`ui_in[3]` stays the UART), a UART transmitter into ui_in[3] (byte, last VALUE, 'a'+n, or the 0x20+(7k+3) mod 95 pattern with CTS = uo_out[5]), the gamepad, a pin reset into the next reboot hold (with ui_in bits), the power-off script (5,000 clocks of moving inputs + byte 0xA5 + pin reset with ui_in[7]=1), an immediate rst_n pulse;
* a **SNES gamepad emulator** on ui_in[4..6] with tb/gamepad_model.v timing (HALF 263 clocks, frame 52,632 clocks, 24 bit frames; a 12-bit one-shot frame for reboot_dirty);
* **meters** on uo_out[6] and [7] (as tb/pin_meter.v: exact-match counts against expectations loaded per cue, plus min/max, total high clocks), logged per cue with timestamp, uo_out, tx counters, last VALUE, OLED byte count;
* hold-window classification (reboot 2 samples / power-off 200 / cut by a reset), pin-values-at-reset violation counter, window timestamps, an SSD1331 SPI sniffer (CS uo[0], MOSI [1], D/C [2], SCK [3]).
`rtl/flash_bridge.v`: `W a d0..d3` / `R a` commands (BENCH only; the bridge has no RX buffer, so a read is one round trip). `tools/bench.py`: table per program, flash, configure, release, wait, re-enter the bridge (holds the SoC in reset, the actor keeps its log), read back, verify. `scripts/bench/build_fw.sh` builds the programs with the pins bench's divisors (MB_DIV 1/4/reset, `-DIP_CLEAR_FIRST` for gpio_irq as scripts/gl/build_isa.sh part D), not the Arty's 29: the actor decodes at any baud, so the sim's timing is kept.
`sim/tb_bench.v` (Verilator, `tb_bench_vl +FLASH_FILE +CFG`; `bench.py dump-cfg` / `check-sim`): all 12 programs PASS in simulation with the same checks as on the board.

## Board results (bitstream b52b, BENCH=1, 52.63 MHz, run 11-28)
All 12 PASS: gpio_irq, syscon_strap, syscon_pinreset, syscon_poweroff, reboot_dirty, pinmux, pwm_linux, audio, gamepad, irq_stall, periph_access, sd_cs (logs `~/regr/fpga-arty/a1/c2/board/b52b/<prog>.log`). Set 1 cfg0-3 on b52b: ALL PASS x4, 0 non-INFO diff lines, DDR_CAP mask 0x6 (cap 2).
Checks reproduced from tb_tt_um.v: FINISH 0x5555; the cue code sequence; VALUE frames (strap, periph_access list); UART text (periph_access "ABq", reboot_dirty 0xFF cut char, irq_stall ABA../PPZ..); hold windows reboot/cut/power-off counts and pins at reset values (uio_oe 0, uo_out 0x39) in every hold sample; wdt window 80,551 clocks after cue 0x57 (bound 65,536..102,306), power-off 3,537 clocks after cue 0x53 (<= 10,000) and the 5,000-clock script; reboot_dirty cue 2 uo_out 0x39; pinmux cue 8 (RTS# high, 7 characters sent, 57 held), cues 2, 3, 4, all 64 characters sent, PWM1 phase 3 pulses/3 exact high/2 exact periods; pwm_linux phases 1-3 and the idle check after the PWM is off; audio phases 1-11 every period exactly the table value, PWM0 pulses in the A4 phase, tone-off silence; periph_access OUT vs uo_out at every 0x20 cue and the four SSD1331 bytes 81 7e 5a c3 after cue 0x30; irq_stall 32 SSD1331 bytes (55 aa x16); sd_cs pin levels.
**Not reproduced** (no pin observes them): irq_stall's mepc log in PSRAM B (bridge reaches CS0 only); reboot_dirty's `cache_en` flop check; syscon_poweroff "window 1 found every chip select high"; "first flash read after a reboot at address 0"; pinmux "no character sent against CTS" (true by construction of the actor's transmitter, not measured); SSD1331 timing/RES# checks of oled_spi (not run).

## Builds (tree = fpga/arty at commit 473dbb2, unchanged since; IO_CONSTR=1, arty_io.xdc bounds rescaled with the clock: in = T-12.5, DDR out = T/2+0.5, SDR out = T-4)
| bitstream | F | BENCH | md5 | WNS / WHS ns |
|---|---|---|---|---|
| b52b | 52.63 | 1 | 85273e3569a1 | 0.965 / 0.037 |
| h5556 | 55.56 (MMCM /18) | 0 | 1d3229413769 | 0.673 / 0.046 |
| h5882 | 58.82 (/17) | 0 | ac843002918a | 0.428 / 0.056 |
| h625 | 62.5 (/16) | 0 | b13088fa2260 | 0.291 / 0.041 |
| b0 | 52.63 | 0 | 7f48c16c1846 | 1.074 / 0.045 |

## Clock headroom, Set 1 cfg0-3 (fw UART divisor 30 / 32 / 34)
| freq | Set 1 | DDR_CAP mask |
|---|---|---|
| 55.56 | ALL PASS x4, 0 non-INFO diff | 0x6, cap 2 |
| 58.82 | ALL PASS x4, 0 non-INFO diff | 0x6, cap 2 |
| 62.5 | ALL PASS x4, 0 non-INFO diff | 0x6, cap 2 |

b0 (BENCH=0, 52.63 MHz) Set 1 cfg0-3: ALL PASS x4, 0 non-INFO diff, 0x6 / cap 2. No failing frequency up to 62.5 MHz (the highest built) on the FPGA: this is the FPGA's timing with the SoC's RTL, not the chip's headroom. Run log: sandbox `~/regr/fpga-arty/a1/c2/queue.log` (11-28 19:19).
