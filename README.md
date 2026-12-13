# AlphaOneSoC

A small RISC-V system-on-chip for [TinyTapeout](https://tinytapeout.com) (SkyWater sky130),
built around **FyraCore**, a 3-stage RV32IMAC core. The long-term goal is to boot
**no-MMU, M-mode Linux** from external QSPI memory on a few TinyTapeout tiles. Area is the
first priority, speed the second.

By Abhiram Dasika ([alfadelta10010](https://github.com/alfadelta10010)) and Devesh Bhaskaran
([devesh-b](https://github.com/devesh-b)).

## What is in the SoC

| Block | File | Notes |
| :--- | :--- | :--- |
| **FyraCore** | `src/fyracore.v` (+ `alu`, `branchCtrl`, `controller`, `decoder`, `signExt`, `compressed_decoder`, `muldiv`, `csr`, `pmp`) | RV32IMAC + Zicsr + Zicntr + Zifencei. Pipeline IF / EX / WB. M and U modes, 4-entry PMP plus a fixed PMA map. Shared serial multiplier/divider/shifter. |
| Register file | `src/regFile.v`, `src/rf_top.v`, `macro/rf_top/` | Sylvain Munaut's 32x32 2R1W hard macro (synchronous read, write-first), with a bypass in the wrapper. Views, provenance and licences in `macro/rf_top/README.md`. |
| Bus | `src/soc_bus.v` | Address decode on the core's own request/ready handshake (not APB); every IO access takes two phases and its read data comes from a register. |
| Memory controller | `src/mem_ctrl.v`, `src/qspi_ctrl.v` | One QSPI port shared by fetch and data. Flash on CS0 (read and execute), two PSRAMs on CS1/CS2 (QPI mode). |
| CLINT | `src/clint.v` | `mtime`, `mtimecmp`, `msip`. |
| PLIC | `src/plic.v` | `sifive,plic-1.0.0` subset: 9 sources, one context (hart 0, M-mode). |
| syscon | `src/syscon.v` | `FINISH` (reboot, power-off, fail), `RESET_CAUSE` (pin / soft / watchdog), `BOOT_MODE`, `CHIP_ID`, a DesignWare-style watchdog clocked from `mtime`, and the boot mailbox. Its reset request drives the whole SoC's reset. |
| UART | `src/uart.v` | 16550A: byte registers, 8-entry RX FIFO, one TX holding register, an interrupt, RTS# flow control. |
| GPIO + SPI | `src/gpio.v`, `src/spi.v` | GPIO in/out with an input-change interrupt on each of the 8 inputs; a general SPI controller (OpenCores `tiny_spi` registers) for the SD card and the OLED. |
| Gamepad | `src/gamepad.v` | One-pad receiver (LATCH, CLOCK, DATA on `ui_in[4..6]`). |
| PWM | `src/pwm.v` | `sifive,pwm0` layout, 2 comparators; PWM1 plays tones on `uo_out[7]`. |
| Pin mux | `src/pinmux.v` | Output feature overlay (the PINMUX word in syscon). |
| Instruction cache | `src/cache.v` | 256 B: 8 lines of 32 B with 16 B sectors; `CACHE_CTL` in syscon, off at reset. |
| Top level | `src/alphaone_soc.v`, `src/tt_um_alfadelta10010_alphaone_soc.v` | `alphaone_soc` is the SoC; the `tt_um_*` wrapper is the TinyTapeout 24-pin top (reset asserted asynchronously, released on the second clock edge). |

Memory map:

| Region | Base | Size |
| :--- | :--- | :--- |
| CLINT | `0x0200_0000` | 64 KB |
| PLIC | `0x0C00_0000` | 4 MB |
| UART | `0x1000_0000` | 64 KB |
| GPIO / SPI (the gamepad at `+0x10`) | `0x1001_0000` | 64 KB |
| syscon (reboot, power-off, watchdog, PINMUX, CACHE_CTL) | `0x1002_0000` | 64 KB |
| PWM | `0x1003_0000` | 64 KB |
| Flash (read, execute) | `0x2000_0000` | 16 MB |
| PSRAM (rwx, LR/SC, AMO) | `0x8000_0000` | 16 MB |

The SoC always boots from the first byte of flash (`0x2000_0000`); there is no boot ROM.
The QSPI pins are released while reset is high, so an external master can program the flash.

## Status (2026-12-13, main `3da912b`)

- **RTL:** the 4x4 SoC (16 tiles) has been on `main` since PR #20 (2026-11-28). It adds the PLIC, the
  16550A UART, interrupts, the gamepad, PWM, the pin mux and the instruction cache to the 3x4 design.
  It was **submitted to TinyTapeout sky26d on 2026-11-30** from the separate submission repository,
  which is frozen. The clock is 19.00 ns (`clock_hz` 52.63 MHz; `docs/boot-contract-4x4.md` section 4).
- **Verification:** unit benches for every block, a directed suite (about 140 tests, each
  compared instruction by instruction with Spike, also run through the whole SoC against a
  behavioural QSPI Pmod model), and a pins-only bench for the TinyTapeout wrapper. River Core
  regressions (riscv-arch-test via RISCOF, riscv-tests, riscv-dv, RRAG, torture) have found no
  open design defect; their known false-fail classes are labelled in `plugins/`. There is also a
  verification plan (`tb/VPLAN.md`), mutation testing, formal proofs (the CSR file's WARL rules,
  syscon's reset gating, the cache's coherence) and SoC-level benches for the peripherals.
- **Gate level:** the shipped 4x4 netlist is proven equivalent to the RTL with EQY (254 of 254
  partitions, `tb/VPLAN.md` 4.4). It runs the ISA suites and the software bench, FreeRTOS included,
  through its pins, and with SDF timing at 19 ns (`scripts/gl/`, `tb/gls_sdf/`).
- **Software:** a flash loader, a monitor, CoreMark, Dhrystone, Embench, FatFs and FreeRTOS run on
  the SoC bench. Zephyr and NuttX boot there. NOMMU M-mode Linux 6.8-rc1 boots to a shell
  (`sw/`, `sw/README-os.md`, `docs/ROADMAP.md` section 9).
- **FPGA:** the tapeout RTL runs 1-to-1 on a Digilent Arty A7-100T at 52.63 MHz (`fpga/arty/`).
  On it, Linux (`sw/linux4x4/`) has:
  - Ethernet through an ENC28J60 module: DHCP, about 72 KB/s in and 70 KB/s out over TCP,
    ping 11 ms;
  - an SD card with FAT;
  - an ST7735S TFT as `/dev/fb0`.

  All three share one SPI bus.
- **Not done:** silicon is not back yet. Linux with an MMU would need S-mode and Sv32, which the
  core does not have (`docs/ROADMAP.md` section 7 sizes them).

## Requirements

- [Icarus Verilog](https://github.com/steveicarus/iverilog) (`iverilog`, `vvp`)
- A RISC-V GNU toolchain (`riscv64-unknown-elf-gcc`)
- [Spike](https://github.com/riscv-software-src/riscv-isa-sim) for the directed suite and the
  River Core regressions
- Python 3.10 (see `.python-version`, `requirements.txt`) for River Core and the mutation
  runner; `yosys` for the formal run

## Running the tests

```bash
make test-all            # every unit bench + the CPU compile check
make test-alu            # also: -csr -muldiv -compressed -controller -decoder -signext
                         #       -branchctrl -regfile -pmp -clint -qspi -uart -gpio
make test-soc-periph     # tests/soc/*.S through the SoC vs UART / OLED / keypad models
make test-wrapper        # the TinyTapeout top level, through its 24 pins only
make test-syscon         # syscon + watchdog unit bench; test-syscon-soc runs it through the SoC
make test-gl NETLIST=<nl.v> PDK_ROOT=<pdk>   # one pins run on a gate-level netlist (smoke)
make test-seeds SEEDS="1 2 3"   # the seeded unit benches once per seed
make asm FILE=tests/rv32i_basic.S

cd tests/directed && ./run.sh build && ./run.sh   # directed suite vs Spike
./run.sh soc                                      # the same suite through the whole SoC
python3 tb/mutate/run.py --check                  # mutation testing (see tb/VPLAN.md)
tb/formal/run.sh                                  # CSR WARL invariants by k-induction
```

`make clean` deletes `build/` entirely, including mutation results; use
`make BUILD_DIR=build/tb clean` to clear only the bench outputs.

Regressions through [River Core](https://github.com/incoresemi/river_core) use `plugins/`
(generator plugins for RISCOF, riscv-tests, riscv-dv, RRAG and torture; a Spike reference
plugin; the FyraCore iverilog plugin; `river-config.ini`). `scripts/patch-river-core.py`
applies the local fixes River Core needs, and `scripts/audit-regression.py` checks a finished
run for false passes (empty dumps, truncated programs).

## Repository layout

| Path | Contents |
| :--- | :--- |
| `src/` | All RTL (Verilog-2001, iverilog-compatible). |
| `tb/` | Unit and SoC benches, behavioural models (QSPI Pmod, UART host, OLED, keypad), `mutate/` mutation runner, `formal/` CSR and syscon proofs, `eqy/` RTL-against-netlist equivalence, `VPLAN.md` verification plan. |
| `tests/` | `*.S` smoke programs (`make asm`), `directed/` the Spike-compared suite (`MANIFEST`, `.S`, `.ref`), `soc/` programs for the peripherals and the wrapper. |
| `plugins/` | River Core and RISCOF integration, the RISC-V DV target and boot code. |
| `scripts/` | Assemble/run helpers, benchmark loop, regression audit and River Core patch; `gl/` the gate-level program runs. |
| `sw/` | Software: the flash loader, monitor, benchmarks, FatFs, FreeRTOS, the Zephyr / NuttX / Linux recipes (`README-os.md`), and `linux4x4/`, the Arty kernel with its drivers (SPI host, GPIO irqchip, ENC28J60, SD, TFT). |
| `fpga/` | `arty/`, the Arty A7 port of the tapeout RTL (Vivado flow, board scripts, bring-up log); `up5k/`, the iCE40 UP5K twin. |
| `macro/rf_top/` | Register-file hard macro views (GDS, LEF, liberty, hold-guard liberty), model source and licences. |
| `libs/`, `gls_model/` | sky130 `tt` liberty and the cell models used for gate-level work. |
| `docs/` | Design documents (below) and the datasheets they cite. |
| `.claude/` | Agent definitions and their working notes. |

## Documentation

| Document | Topic |
| :--- | :--- |
| `docs/FyraCore_CPU_Reference.md` | The core: pipeline, memory interface, CSRs, traps, PMP, M unit. Start here. |
| `docs/ROADMAP.md` | Decisions, status and what comes next; the software ladder. |
| `docs/soc-architecture.md` | Address map, boot, bus, memory controller, QSPI engine. |
| `docs/boot-contract-4x4.md` | What the first code from flash must do on the 4x4 SoC, and the clock-dependent constants. |
| `docs/qspi-ddr.md` | DDR flash reads and the boot-time capture sweep. |
| `docs/pins-and-peripherals.md` | The 24 TinyTapeout pins, the demo board, UART, GPIO, OLED, interrupts. |
| `docs/qspi-memories.md` | W25Q128JV flash and APS6404L PSRAM protocol notes. |
| `docs/area-audit.md` | Area breakdown and the cuts applied, in TinyTapeout tiles. |
| `docs/CLAUDE.md` | Build and test commands, architecture invariants, commit policy (agent-oriented but accurate for humans). |
| `tb/VPLAN.md` | Requirements, which bench checks each, the mutants that measure it, open items. |
| `sw/README-os.md`, `sw/linux4x4/README.txt` | The OS recipes; the Arty kernel's files. |
| `fpga/arty/README.md` | The Arty port and the board bring-up, peripheral by peripheral, with measurements. |
| `macro/rf_top/README.md` | The register-file macro: provenance, licence, simulation model. |

## Licence

The register-file macro carries its own licences (GDS Apache-2.0 / CERN-OHL-W-2.0 dual;
LEF, liberty, model and sources CERN-OHL-W-2.0); see `macro/rf_top/`. The rest of the
repository has no licence file yet.
