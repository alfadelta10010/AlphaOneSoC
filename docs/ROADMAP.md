# AlphaOneSoC roadmap

Where the design goes, and every approach considered on the way, including
the ones not chosen and why. Written after PR #11 (main `b8d8627`,
2026-10-23); brought up to date after PR #14 (main `a2f7285`, 2026-10-31), by
which time syscon (1.2), fetch word reuse (1.3) and the SPI controller (1.1)
were merged. That tree was hardened and ported to the submission repo on
2026-11-01 (1.6). **Brought up to date again on 2026-12-13 (main `3da912b`):** the 4x4
tree (PR #20) was submitted to sky26d on 2026-11-30, and the tapeout RTL runs Linux on an
Arty A7 with Ethernet, an SD card and a TFT (PRs #21-#24; sections 4, 5 and 9). The design's size is in whole TinyTapeout tiles with the
shape hardened (3x4 = 12 tiles), with area utilisation and routing density as
two separate percentages. A block's cost is in flops and µm² of standard
cells at synthesis; estimates first written as fractions of a tile are
converted at the old 11,300 µm² per tile. Figures marked *estimate* have not
been synthesised; nothing here is measured unless it cites a run.

## 0. Decisions and constraints

| Decision (user, 2026-10-23 unless dated) | Consequence |
|---|---|
| ~~**Stay at 3x4 (12 tiles).** A 4x4 slot was considered and not taken.~~ **Superseded 2026-11-20: see the next row.** | Everything up to PR #16 was judged against the 3x4 die; a 3x4 revision is already submitted, so the 4x4 work is an upgrade. |
| (2026-11-20, amended 2026-11-21) **4x4 (16 tiles) on sky26d; PLIC, 16550A UART (RX 8 / THR 1, trigger 1/2/4/7) with interrupt, one-pad gamepad receiver, timer/PWM with 2 comparators (PWM1 plays tones on uo_out[7]; the audio block was removed 2026-11-24), an output pinmux (a feature overlay) and an instruction cache (K4: 128 B direct-mapped, 16 B lines, 256 B from WO-77, 8 lines x 32 B with 16 B sectors from WO-cache832, `CACHE_CTL` at `0x1002_0024`, off at reset), with a new default pin map** (`uo_out[0]` OLED CS#, `[1]` MOSI, `[2]` D/C, `[3]` SCK, `[4]` UART TX, `[5]` SD CS#, `[6]` RES#/VCCEN, `[7]` PWM1; RTS# a pinmux feature; the gamepad on `ui_in[4..6]` replaces the keypad; reset `uo_out` = 0x39). User decisions 2026-11-21: cache K4 in ("caches are more important than peripherals"), paid for by the trims (UART RX 16 to 8 and one TX holding register, PWM 4 to 2 comparators, audio to one tone), watchdog interrupt mode yes, GPIO input-change interrupt no (reversed 2026-11-21: built, all 8 inputs, PLIC source 4, WO-69), SD capped at BAUD 2; if the harden misses the ceiling, trim further (gamepad), then drop audio (WO-67, not applied). PSRAM line bursts (`CACHE_CTL.PBURST`, WO-68) are built (662982d, f73a2d8), **experimental, off at reset**, for use only at 15 MHz or more with `QSPI_CFG.STREAM` = 1; the CE# bound is proved (k-induction, `mem_tcem_burst`, WO-72). The 4x4 baseline harden of main passed sign-off (`localFiles/harden-4x4-2026-11-20/RESULTS.md`): routing 53.27 % / overflow 0, hold +0.053 ns at min_ff (thinner than 3x4's +0.091). The bundle fits under the 3x4 routing ceiling (71.83 % / 117) only with every IO read registered (measured 66.04 % / 16, against 78.26 % / 4,290 combinational); the gate harden decides the final area. | **Decided: 4x4 with the 256 B cache, submitted to sky26d on 2026-11-30** (the submission repository is frozen at that commit; its netlist is proven equivalent to `main`'s RTL, EQY 254 of 254, `tb/VPLAN.md` 4.4). Status of each block: `docs/pins-and-peripherals.md`; loader duties and clock-dependent constants: `docs/boot-contract-4x4.md`; device tree: `docs/alphaone-4x4.dts`. |
| The SPI transmitter becomes a **general SPI controller**, with an **SD card and the OLED** on one bus. | Section 1.1. Merged (PR #14). |
| **syscon** gets reboot, power-off and the rest of what a syscon block usually does. | Section 1.2. Merged (PR #12). |
| Order: **lock the RTL**, then the **Verilator port and Linux bring-up**, then **FPGA ports** as a stretch goal. | Sections 1-2, then 3-4, then 5. |
| (2026-10-31) **The RTL freezes once basic functionality works**, not at the shuttle's close. Software climbs from easy goals up: **FreeRTOS first, then Linux** in the next few PRs. Most of this roadmap stays in scope. | Section 9, the software ladder. |
| Explore **power domains and power optimisation**. | Section 6. |
| This branch targets the **sky26d** shuttle unless the user decides otherwise (2026-10-24). SKY26d closes 2026-11-30 20:00 UTC. | Area figures are sky130 cell-library figures; the harden, timing sign-off and pinout are for sky26d. |
| (2026-11-08) **QSPI: streaming flash reads on by default** (proven in several TT designs), **DDR (DTR) flash reads switchable by software** so an unstable DDR falls back to SDR; flash only (PSRAM streaming later). Off switches: QSPI_CFG.STREAM and the `ui_in[2]` no-stream strap, dropped (streaming-only) if routing cannot take them. Also on that branch: FC02/FC49 removed, UART reset divisor 33 (34 since the 62.5 MHz retarget, 1.5). | Built on branch `qspi-stream_alfadelta10010`: streaming and `EDh` DDR are in `qspi_ctrl`, DDR is off at reset and selected by QSPI_CFG (syscon +0x1C, reset by every reset). A boot-time sweep over `DDR_CAP` picks the capture point and falls back to SDR (9.1 item 8). Wire protocol, timing budget and the measured sweep: `docs/qspi-ddr.md`. |
| (2026-11-01) **3x4 is fixed; the clock gives way** when the two conflict. On 2026-11-01 the tree with all three blocks missed 16 ns by 0.303 ns at the slowest corner, so the clock was documented as 60 MHz. **Met again at 16 ns (2026-11-09):** the af1c678 3x4 harden closes all 9 corners at `CLOCK_PERIOD` 16 ns, and the user set the target to **62.5 MHz** (2026-11-09). The margin is small, +0.56 ns at max_ss, and varies between hardens, so every RTL change re-runs the corners. | `CLOCK_PERIOD` stays 16 ns, so the submission CI rebuilds the layout that was checked. Figures below that depend on the clock are at 62.5 MHz unless a line says otherwise; the board may also run the chip at 60 MHz (the benches keep a 60 MHz run). **Recalibrated to 52.63 MHz (2026-11-24):** the A0-core ship candidate's chip clock is 52.63 MHz and every clock-dependent constant follows (`localFiles/wo-4x4/freq/FREQ-RECAL-52.63.md`); the figures below that say 62.5 MHz are history or the reset values. |

The limits every item is judged against:

* **Area.** The last harden (2026-11-09, `qspi-stream_alfadelta10010` at
  `d75cb5c`, hardened as `qsd-84c878f` under its hash before a history reorder
  that left the RTL unchanged: streaming, switchable DDR, QSPI_CFG, FC02/FC49 removed, reset
  divisor 34) is 12 tiles as 3x4, with **70.9% area utilisation** (164,798 µm²
  of standard cells) and **71.8% routing density** (global-route usage,
  overflow 117), DRC, LVS and antenna clean, precheck passed; at 16 ns
  (62.5 MHz) setup +0.647 ns at max_ss and hold +0.091 ns at min_ff, every
  corner met. The QSPI work added about 57 flops and ~4,000 µm²; the routing
  density fell because placement came out tighter and half the hold buffers
  went (525 -> 242): run-to-run variation, not headroom to bank. A trial that
  lets synthesis use the `_1` cells (2026-11-09, on main) cut placed area 15%
  but raised routing to 77.6% with overflow 316 and left hold at +0.025 ns:
  it does not buy routing room. The previous harden (2026-11-01, main
  `a2f7285` with syscon, fetch reuse and SPI; `localFiles/harden-2026-11-01`) was 12 tiles as 3x4, with
  **67.3% area utilisation** (160,752 µm² of standard cells) and **75.8%
  routing density**, DRC, LVS and antenna clean (1.6 item 2). Against the
  PR #12 tree's harden (2026-10-25, `localFiles/harden-2026-10-25`: 68.8% and
  77.9%), fetch reuse and SPI added 42 flops and about 4,000 µm² of flops and
  gates once placed, and timing-repair buffers came to about 8,300 µm² less
  with the hold margin cut from 0.2 to 0.1 ns. **Headroom:** about a third of
  the placement area is free, but routing is the limit. At the 0.2 ns margin
  the PR #12 tree routed with, this tree did not: global routing at 84.6%,
  11.7k detailed-routing violations left after 15 iterations. The 6x2 attempt
  at 80% failed detailed placement (`docs/area-audit.md`). Anything added
  needs a harden to prove it fits, and 1.4 is where room can come from.
* **Memory is the speed limit.** About 43 clocks per instruction on compiled
  C with fetch reuse (53 without; WO-27 A9, `bench.c` at -O2), against 3.3
  with zero-wait memory: over 90% of the time the core waits for QSPI. At
  62.5 MHz that is about 1.5 million instructions per second (1.4 at 60 MHz). The QSPI clock
  is the core clock / 2 = 30 MHz, and TT's pads toggle at about 33 MHz, so
  a faster core clock does not make memory faster. Speed comes only from
  fewer or cheaper bus transactions. Streaming (2026-11-08) makes a
  sequential flash fetch 18 clocks instead of 57 (start to done, rd_late 0);
  the pins-only wrapper programs run in 18,898 clocks instead of 30,896.
* **Pins.** 24 in total. `uio[7:0]` belong to the QSPI Pmod. `uo_out[7]` is
  now the SD card's CS# (PR #14), so no output is spare. `ui_in[1]` is MISO
  when the SD card is fitted; `ui_in[2]` is also the no-stream strap, read
  during reset (1 = streaming off); `ui_in[2,4..7]` are GPIO, DIP switches or
  keypad rows.

## 1. RTL work before the lock

### 1.1 General SPI controller (SD card + OLED)

**Status: merged** in PR #14 (`a2f7285`, 2026-10-31; design WO-28,
verification WO-29): `src/spi.v` at `0x1001_0020` with the tiny_spi
registers at +0x20..+0x30, SD CS# on OUT bit 7, MOSI and SCK from flops. The
as-built description, the SD-first boot rule and the board setup are in
`docs/pins-and-peripherals.md` sections 3 and 4. Hardened on 2026-11-01 as
part of the combined tree (1.6); not measured on silicon. The rest of this section is the design record from
before it was built.

**Before PR #14** (`src/gpio.v`): a transmit-only, mode-3, MSB-first byte shifter
inside the GPIO block. DATA (+0x08) starts a byte; CTRL (+0x0C) has EN (MOSI
and SCK take over OUT bits 1 and 3), a 2-bit DIV (SCK = clk / 2^(DIV+1), so
clk/2 to clk/16) and BUSY. Any register write waits while a byte shifts, which
is what keeps CS# and D/C (plain OUT bits) steady around a byte. At 62.5 MHz
the SSD1331's 150 ns minimum SCK period needs DIV = 3 (3.9 MHz).

**What it lacks for an SD card:**

| Need | Why | Change |
|---|---|---|
| Receive (MISO) | Every SD response and data block comes back on MISO | Synchronise MISO, shift it into the same shift register on the sampling edge, keep the received byte readable |
| 100-400 kHz during card initialisation | SD spec: identification mode runs at 400 kHz or less | 8-bit divisor: SCK = clk / (2 x (BAUD + 1)), 103 kHz to 26.3158 MHz at 52.63 MHz. Data transfer at 8.77 MHz under Linux (BAUD = 2, the device tree's cap; BAUD 1 is lost to the pin flop). The bare-metal driver sends block data at 13.16 MHz (BAUD 1: sending has no round trip) and reads it at BAUD 1 when `sd_init`'s CSD calibration passes, else BAUD 2 (`docs/pins-and-peripherals.md`, SPI timing) |
| Mode 0 | SD's SPI mode is mode 0 (most cards also work in mode 3); the OLED is mode 3 | CPOL and CPHA bits |
| A second chip select | SD and OLED share MOSI/SCK | SD CS# on `uo_out[7]` as an ordinary OUT bit |

**Register interface: copy OpenCores `tiny_spi`** so that Linux's upstream
driver `drivers/spi/spi-oc-tiny.c` (compatible `opencores,tiny-spi-rtlsvn2`,
checked in torvalds/master 2026-10-23) runs it unchanged:

| Offset | Register | Meaning (from the driver) |
|---|---|---|
| +0x00 | RXDATA | read: the byte received with the last byte sent |
| +0x04 | TXDATA | write: queue a byte. Read: the byte received with the byte before the one now shifting |
| +0x08 | STATUS | bit 0 TXE: shifter and holding register empty; bit 1 TXR: holding register empty |
| +0x0C | CONTROL | bits 1:0 = SPI mode (CPHA bit 0, CPOL bit 1) |
| +0x10 | BAUD | SCK = clk / (2 x (BAUD + 1)); width given by the `baud-width` DT property |

* The driver is polled when the node has no `interrupts` (IRQ optional), and
  takes chip selects from `cs-gpios`, i.e. the GPIO OUT bits through Linux's
  `gpio-mmio`. No SPI driver needs writing.
* **The driver needs real double buffering.** Its polled loop writes byte
  n+1, waits for TXR, then reads byte n's answer from TXDATA. A holding
  register (8 flops) gives exactly that. A cheaper variant (no holding
  register; back-pressure on TXDATA; TXR always 1; an RX latch captured when
  the next byte is accepted) also satisfies this loop, but it departs from
  tiny_spi's semantics. Prefer the exact semantics unless area forces it, and
  test either against a C model of the driver loop.
* **The driver keeps one mode for all devices.** `tiny_spi_setup()` stores the
  mode of the last device set up, and every transfer writes that mode. Run
  both devices in mode 3 (`spi-cpol; spi-cpha;` on the mmc-spi-slot node) or
  check at bring-up that the mode is rewritten per device.
* **Keep the back-pressure on OUT writes** while a byte shifts: it is how bare
  metal can write `DATA; OUT(D/C)` without polling, and it costs nothing.
* **Address.** Option A (chosen, WO-28 D3): inside the GPIO window, e.g. GPIO at
  +0x00/+0x04, SPI at +0x20..+0x30. `soc_bus` passes more address bits, and
  the core's PMA and its formal harness are untouched. Option B: its own
  64 KB window at 0x1003_0000 (bus index 3), which moves `PMA_IO1_TOP` and so
  touches the core and `core_req_props.sv`.
* **Pins.** `uo_out[7]` = SD CS# (today spare / 7-segment DP). MISO on
  `ui_in[1]` (DIP 2, must be off; RP2350 GPIO18 left as an input). The SD card
  tri-states MISO while deselected: put a 10-100 kΩ pull-up on the card side
  of the PCB. One board spanning the OUT and IN headers carries both devices.
* **More pins, if wanted later.** RES# can come from an RC power-on reset on
  the PCB (VCCEN still following it), which frees `uo_out[6]`; the OLED then
  cannot be reset by software. CS# can be tied low only when the OLED is alone
  on the bus. D/C stays unless a 3-wire (9-bit) SPI mode exists on the panel
  used (check the SSD1331 datasheet; the PmodOLEDrgb is wired 4-wire).
* **Linux stack:** `spi-oc-tiny` + `gpio-mmio` (CS#, D/C, RES#) +
  `mmc_spi` (SD) + staging `fbtft` `fb_ssd1331` (OLED; confirm it is still in
  the target kernel). **As built on the Arty (2026-12):** `spi-alphaone`, a polled host for this
  controller with a raw API for drivers that make many tiny accesses, replaces `spi-oc-tiny`.
  `mmc_spi`, `enc28j60` and a new `st7735fb` run on it, all three on one bus (`sw/linux4x4`).
* **Cost:** about +1,100 to +1,700 µm² over the old shifter (*estimate*: a
  holding register, an RX register, an 8-bit divisor and its counter, mode
  logic, a MISO synchroniser). WO-28's estimate for the design as built:
  +24 flops, about +1,150 µm².
* **Verification:** spec-model unit bench (all four modes, every divisor edge
  case, back-to-back bytes, the driver's polled loop), an SD-card SPI model on
  the SoC bench (CMD0/CMD8/ACMD41/CMD17/CMD24), the existing SSD1331 model,
  mutation faults for the new block.

### 1.2 syscon (0x1002_0000)

**Status: merged** in PR #12 (`4c9946a`, 2026-10-30) and hardened at 3x4
(section 0). Built as `src/syscon.v` (`8d54e14`) and wired into
`alphaone_soc` (`8b29cf8`); the as-built map and reset architecture are in
`docs/soc-architecture.md`, section "syscon". It departs from the proposal
below in these ways:

* CLK_GATE (+0x14) and POWER (+0x18) are reserved: they read 0 and ignore
  writes (no clock gating exists yet; section 6).
* RESET_CAUSE has PIN and SOFT, plus WDT since the watchdog (below); there is
  no power-on bit. TinyTapeout has no power-on-reset cell, so power-on cannot
  be told from a pin reset. The bits accumulate: software that wants the last
  reset's cause alone reads it at boot and writes `0x7` to clear it.
* FAIL (`0x3333`) halts the chip like power-off.
* There is no flash deep power-down (`B9h`) at power-off.
* The reset generator is in `alphaone_soc`, not in the wrapper, so the
  wrapper and the SoC's ports are unchanged.
* The test mailbox landed at +0x7F0, +0x7F4, +0x7F8 (+0x7FC spare), as below.
* CHIP_ID is `0x4131_5301`.
* The optional watchdog is built (`a133652`) in the Synopsys DesignWare layout
  at +0x100, so Linux's `dw_wdt` runs it unchanged. RESET_CAUSE gained bit 2
  (WDT). syscon is 1,708 µm² and 23 flops with it. See "Watchdog" in
  `docs/soc-architecture.md`.

Linux needs nothing more than a generic register block with the `syscon`
compatible; the functions come from small generic drivers that point into it.

| Function | Linux driver / binding | Hardware |
|---|---|---|
| Power-off | `syscon-poweroff` (regmap, offset, value, mask) | Write 0x5555 to FINISH. Halts the SoC (below) |
| Reboot | `syscon-reboot` | Write 0x7777 to FINISH. Whole-SoC reset, as from the pin |
| Simulation exit | QEMU `virt`'s `sifive,test0` convention: 0x5555 pass, `(code << 16) | 0x3333` fail, 0x7777 reset | The same register. Benches stop on it; software is identical to QEMU's |
| Reboot reason / boot mode | `syscon-reboot-mode` (`mode-normal`, `mode-bootloader`, ...) | BOOT_MODE: 8 bits that survive a soft reset |
| Reset cause | read by firmware or `devmem` | RESET_CAUSE: pin / software / watchdog, sticky (no power-on bit, above) |
| Chip identity | firmware, `/sys/bus/soc` | CHIP_ID / VERSION: constants, no flops |
| Straps | firmware | STRAPS: `rd_late` as latched at reset |
| Clock gates, sleep states | firmware first; a Linux clock/power driver later | Section 6 |
| Pin mux | `pinctrl-single` (`pinctrl-single,bits`) | Optional: move the SPI EN bit here |
| Watchdog | `snps,dw-wdt` (`dw_wdt`) | Built: the DesignWare register layout at +0x100, timed from `mtime` |

Proposed map (word registers):

| Offset | Name | Access | Reset by |
|---|---|---|---|
| 0x00 | FINISH | W: 0x5555 off, 0x7777 reboot, 0x3333 fail | - |
| 0x04 | RESET_CAUSE | R (W1C) | power-on / pin only |
| 0x08 | BOOT_MODE | R/W | power-on / pin only |
| 0x0C | CHIP_ID | R | constant |
| 0x10 | STRAPS | R | latched at reset |
| 0x14 | CLK_GATE | R/W | any reset |
| 0x18 | POWER | R/W: sleep mode select | any reset |

**Reset architecture.** Reboot cannot simply assert the wrapper's reset: the
syscon would reset itself mid-write and lose RESET_CAUSE and BOOT_MODE. The
write should raise a synchronous request into the reset generator in
`tt_um_*`, which holds the SoC reset for N clocks; RESET_CAUSE and BOOT_MODE
sit on the pin-only reset. While reset is high the QSPI pins are released, so
a reboot also hands the bus back briefly (harmless; the start-up sequence
already recovers any device state, REQ-QSPI-002). Open: whether the PSRAM
reset (`66h`/`99h`) in the start-up sequence keeps the array contents; if it
does, `ramoops`/pstore can carry a crash log across a reboot.

**Power-off on a chip that cannot cut its own supply** means: gate the core
and peripheral clocks (section 6), put the flash in deep power-down (`B9h`),
leave the PSRAM deselected (standby), keep only the reset logic alive. Only
`rst_n` brings it back.

**Test mailbox: done.** FINISH uses the QEMU sifive_test codes (WO-12,
d3cfd91, 28e95bf, 8e59169). EVENT, VALUE and VALUE2 are at +0x7F0, +0x7F4 and
+0x7F8 (+0x7FC spare), not +0xF00: a 12-bit store offset from SYSCON cannot
reach +0xF00. The syscon must leave those words RAZ/WI.

**Spike.** The window is outside Spike's memory, so a store there faults in
Spike. Lockstep tests must stop before it, or Spike gets a plugin device
(`--extlib`) for it.

**Cost:** about +1,100 to +2,300 µm² (*estimate*: about 20-40 flops, a reset
request path). Built: 1,708 µm² and 23 flops with the watchdog, 882 µm² and
14 flops without (`docs/soc-architecture.md`).

### 1.3 Fetch word reuse

Every instruction is fetched on its own: the core asks for the 4 bytes at the
pc (`fyracore.v`, `imem_addr = pc`), and one QSPI read costs about 42 clocks.
A compressed (16-bit) instruction uses only the first 2 of those 4 bytes; the
other 2 are the start of the next instruction, and today they are thrown away.

```
address:   0x100   0x102   0x104   0x106
code:      c.addi  c.mv    c.lw    addi (32-bit, 0x106-0x109)

today:     fetch @0x100 -> bytes 100..103: run c.addi, discard 102..103
           fetch @0x102 -> bytes 102..105: run c.mv,   discard 104..105
           fetch @0x104 -> ...                         (4 fetches for 4 instructions)

reuse:     fetch @0x100 -> run c.addi, keep 102..103
           0x102 is in hand and is 16-bit -> run c.mv with no fetch
           fetch @0x104 -> run c.lw, keep 106..107
           0x106 starts a 32-bit instruction -> only half in hand -> fetch @0x106
```

Rule: after a fetch that returned a compressed instruction, keep its upper
halfword and a valid bit. If the next pc is sequential and that halfword is a
complete compressed instruction (bits 1:0 != 11), issue it without a fetch.
Clear the valid bit on every redirect (branch, jump, trap, interrupt, MRET),
on FENCE.I and on reset. A store to the kept halfword need not clear it:
Zifencei only promises that instruction fetch sees stores after a FENCE.I.

**Status: merged** in PR #13 (`2937cd5`, 2026-10-30), always on (WO-27).
`if_kbuf` 16 flops + `if_kv`, a 16-bit mux in front of the window mask.
Spike-trace model on compiled C: 24.6% (-Os) to 26.1% (-O2) of fetches
removed. Measured through the SoC bench on compiled C (WO-27 A9, `bench.c` at
-O2, `localFiles/fr-a9-2026-10-30.md`): 26.12% of instruction loads served
from the buffer, 40 clocks saved per hit, **53.15 to 42.70 clocks per
instruction (-19.7%)**, the commit log byte-identical to the run without it.
In the directed benches (mostly `.option norvc`, so the hit rate is low):
`t_memstress` 65 hits in 3027 loads, `fr_pairs` 22 of 78. Checked by the
`fr_*` directed tests (4 of them, `fr_reset`, `fr_irq_sw`, `fr_irq_tmr` and
`fr_smc`, check the DUT against expected values, not against Spike), the
`tb_rivercore` shadow/hit checks, `tb/formal/run.sh core_fetch` and mutants
FR01-FR14. Hardened on 2026-11-01 with SPI and syscon on the same tree; the
EQY, gate-level and river_core runs of that tree are in 1.6 item 3.

* Saves one fetch for each compressed instruction that follows a fetched
  compressed instruction, so at most half the fetches in runs of compressed
  code. On compiled C, with roughly half the instructions compressed, it
  might save 10-25% of fetches (*estimate*: measure it by counting C-after-C
  pairs in a Spike trace of compiled code before building it). Measured:
  26.1% (above).
* Cost: about 17 flops and a 16-bit mux in IF, about 550-1,100 µm²
  (*estimate*). WO-27's estimate for the design as built: about 750 µm² at
  synthesis, about 1,200 µm² once placed, +0.5 points of utilisation. No change to the memory controller or QSPI protocol.
* Risks: the instruction that runs from the buffer was never "fetched", so
  the trace, the fetch PMP check (it checks `ifex_pc`, not the fetch, so it
  still applies) and `tb_rivercore`'s transaction checker (every fetch matches
  a request) need to agree with it.
* Alternative in the memory controller: a last-word buffer in `mem_ctrl`
  (about 1,100 µm²) also serves refetches after stalls, but still costs a
  request/ready round trip per instruction.

### 1.4 Area to win back

All small; together they could pay for most of 1.1-1.3.

| Candidate | Saving | Status |
|---|---|---|
| FC02: `csr_wb_hazard` is a dead stall term under the 3-cycle EX | -10 cells with FC49 (synthesis) | **removed** (2026-11-08) |
| FC49: the three `flush` gates on the M handshake are dead | (with FC02) | **removed** (2026-11-08); STA at the next harden |
| UART 8-bit divisor | -16 flops, about -680 µm² | no rates below 12.2 kbaud at 50 MHz |
| UART fixed divisor | -24 flops, about -1,000 µm² | software cannot change the baud rate |

### 1.5 Open decisions that touch the lock

SA-006 is settled as a doc fix (1a845f5; wfi_umode pins the NOP, WO-10). The
CLINT window is settled in the testbench (WO-11: 0x0200_0000-0x0200_BFFF, MEIP
hook at 0x0200_8000); the RTL keeps its 64 KB window. TT01 is settled
(2026-10-24): the wrapper keeps releasing the pins on the second edge after
`rst_n` rises, one edge after the SoC's flops first take their reset values.
No RTL bench can tell that from the first edge, but the demo board resets
with the clock stopped and TinyTapeout confirms that a glitch at that edge
would reach the pins (`tb/VPLAN.md` 4.2, `docs/pins-and-peripherals.md` 1).

Open (2026-10-31):

* **What "basic functionality" means for the freeze** (section 0). The
  user's call; section 9's lower rungs are candidate checkpoints.
* ~~**The UART's reset divisor.**~~ Decided 2026-11-08: `UART_DIV_RESET`
  was 33 (113,636 baud at 60 MHz); with the clock retargeted to 62.5 MHz
  (2026-11-09) it is **34**, 114,890 baud (-0.27%) from reset; the benches and
  gate-level lists follow.

### 1.6 The lock gate

1. area-optimizer measures each block above in flops and µm² at synthesis.
2. ~~pd-expert hardens 3x4 at 16 ns with all of them: routed, DRC/LVS clean,
   no hold violation, setup met at every corner, utilisation recorded.~~
   **Done 2026-11-01** on main `a2f7285` (LibreLane 3.0.14 on the sandbox,
   `localFiles/harden-2026-11-01`): 0 route DRC, Magic DRC, LVS and antenna
   errors; TT precheck passed; the TT cocotb tests pass 3/3 at gate level. No
   hold violation at any corner (worst +0.092 ns, fast corner), and the
   register file's inputs keep +0.128 ns against the ff hold guard band.
   (History, 2026-11-01.) Setup was met at every corner at 16.67 ns (60 MHz) but not at 16 ns: one
   path, from bus address bit 17 (syscon's select) to the CSR write value,
   misses by 0.303 ns at the slowest corner only (max ss; nominal ss is
   +0.315 ns). Utilisation and density are in section 0. Two changes made it
   route:
   * `PL_RESIZER_HOLD_SLACK_MARGIN` 0.2 to 0.1 ns; at 0.2 it did not route
     (section 0).
   * `rf_top` moved from [3, 189] to [3, 60], orientation E. [3, 3], the
     placement with the least global-routing overflow, ended detailed routing
     with 1,075 violations on the macro's nets: rotated to E, one pin row
     faces the die's bottom edge 3 µm away and has no room to escape. Global
     routing does not model pin access, so placements were then screened
     through detailed routing: [3, 189], [3, 30] and [3, 60] all routed
     clean, and [3, 60] had the least overflow (104) and converged fastest.

   Left as found: max-slew violations, 116 at the slowest corner (99 on
   2026-10-25), and max-cap, 5 (1); the flow does not block on them. Power is
   9.37 mW (typical corner, default activity). Worst IR drop is 5.5 mV (0.28%)
   at the fast corner with 20% switching and the stripes fed from their top
   ends only; the flow's own estimate is 0.1 mV. `rf_top`'s liberty reports no
   power, so the register file is missing from both figures.
3. Full verification. **Done** on the combined tree (formal at `7a66221`; EQY
   and gate level on the 2026-11-01 netlist):
   * EQY of main `a2f7285` against the fin-3x4 post-PnR netlist (`tb/eqy`,
     refitted): **165 of 165 partitions PASS**, all by sat at induction
     length 1; 186 constant bits and 4 one-hot FSMs proved; 7 of 7 netlist
     mutants caught.
   * Gate-level programs at the pins on that netlist: RTL = gate level in
     every part except `tt_pins.1`, which fails at unit delay only (a 1 ns
     margin at the 10 ns bench clock; STA is the setup check).
   * TT01 on the SDF-annotated netlist (24 runs, 9 corners): no observable
     difference at SDF gate level. The pins' glitch check is done.
   * Formal: 40 harnesses in the default list at the time (39 in the final run at
     `7a66221`, rc 0, plus core_inv_armed_cov since); 39 now, after core_inv and
     its covers were retired with FC02/FC49 and qspi_pins came in (VPLAN 4.3, 2.1 below).
   * Seeds 1-8 on the 12 seeded benches, `tb_uart` and `tb_spi` over 1-32:
     all pass; SA-008 is tested (K1-K4 in `tb_syscon`).
   * Mutation re-score of the formal benches: VPLAN 4.6. Residuals, listed
     in 2.1.
   * The river_core regression of the combined tree (2026-11-01, on
     Verilator): compliance 175/176 (the known `rv32ui-ma_data`), three
     random rounds 1076/1076 each, 0 DUT defects.
4. Port the locked RTL to the submission repo (`localFiles/alphaOneSoC-sky26d`)
   and pass its CI. **Done for main `a2f7285`** (2026-11-01, ahead of the
   lock): one commit per block and one for item 2's build settings, up to
   submission `7040d85`. Its CI passed: gds, precheck, gate-level tests and
   viewer in 56 min, plus the test and docs workflows. An RTL change before
   the lock needs another harden and port.

### 1.7 Back to 62.5 MHz

Done. The one path that held the clock at 60 MHz (1.6 item 2: from
`soc.bus.d_addr[17]`, the address bit that selects syscon, to
`soc.cpu.csr_unit.csr_new[22]`, -0.303 ns at 16 ns at the slowest corner)
closed in the af1c678 harden: all 9 corners meet 16 ns, +0.56 ns at max_ss.
The user set 62.5 MHz as the documented clock on 2026-11-09. The margin is
small and moves between hardens, so each RTL change re-checks it. The extra
4% does not make memory faster (section 0). Before the retarget the STA of the
routed layout (`localFiles/harden-2026-11-01/sta-sweep.sh`) had put the limit
at about 61 MHz.

## 2. Verification status and plan

### 2.1 Formal coverage

`tb/formal/run.sh` runs 39 harnesses by default (2026-11-09: the 40 of main less
core_inv, core_inv_cov and core_inv_armed_cov, retired with FC02/FC49, plus qspi_pins
and qspi_pins_cov; VPLAN 4.3), through yosys's SAT solver or
SymbiYosys (bitwuzla and yices smtbmc, `abc pdr`; the OSS CAD Suite, yosys
0.70, named by `FORMAL_BIN` on the sandbox). Verdict words as in
`tb/VPLAN.md` 4.3: PROVED (k-induction at length 1, or pdr from a free
power-up state), BOUNDED n (no counterexample within n steps of reset),
COVERED, NONVAC-OK (a broken copy fails with a counterexample). riscv-formal
results are BOUNDED only.

| Harness | Verdict | Checks |
|---|---|---|
| `csr` | PROVED (pdr) | WARL invariants: mstatus.MPP in {U, M}; no stray mstatus/mie/mcounteren/mcountinhibit bits; mtvec direct; pmpcfg reserved bits and no R=0/W=1; misa constant except C; mepc alignment |
| `core_hold` | PROVED (k-induction, length 1) | Both memory ports hold the request until ready; x0 is never written |
| `core_req` | BOUNDED 150 | Every request is legal: alignment, mapped window, byte lanes, replicated store data, no store to flash |
| `core_fetch` | PROVED (k-induction, length 1) | Fetch word reuse against a symbolic code memory |
| `core_df` | BOUNDED 32 | At most 4 data handshakes per held fetch (the assumption the memory-latency bound rests on) |
| `syscon_comb` | PROVED (pdr) | No combinational path from the bus to `rst_soc` |
| `syscon_gate` | PROVED (k-induction, length 1) | No watchdog fire while the SoC is held in reset |
| `soc_rst_sync` | PROVED (structural) | `rst_soc` reaches no asynchronous reset, set or load |
| `spi_core`, `spi_dc`, `spi_bus` | PROVED (k-induction, length 1) | The SPI engine's invariants, its don't-care state, and the bus rules gpio and spi rely on |
| `spi_bb`, `spi_bb1` | BOUNDED 96 | A black-box reference model of the controller at gpio's ports |
| `spi_cover` | COVERED 6/6 | Guards `spi_bb`'s assumptions against vacuity |
| `spi_f12` | PROVED (structural) | GPIO's pin outputs come straight from flops (finding F12) |
| `bus` | PROVED (pdr) | An IO target drops ready only while selected; decode; read mux |
| `qspi_strap` | PROVED (pdr) | The `rd_late` strap is held after reset |
| `qspi_pins` | PROVED (pdr) | The real engine, DDR free (clk2fflogic): CS0 never low with CS1/CS2, CS high >= 2 clocks between selects, an idle open stream has SCK low and the pins released, no EDh command without DDR |
| `mem_flash` | PROVED (pdr) | Flash never selected for a write; CS0 sees only EB/FF |
| `mem_tcem` | PROVED (pdr) | PSRAM tCEM and tCPH |
| `mem_arb` | PROVED (pdr) | Data first, split atomicity |
| `mem_ld` | BOUNDED 366 | A held data request is served within 182/183 clocks |
| `md07` | PROVED (k-induction, length 1) | MD07 equivalent |

Each has a non-vacuity sidecar and, where listed in `tb/VPLAN.md`, a cover
harness; every broken copy of every harness fails with a counterexample.
riscv-formal through the RVFI port (`tb/rvfi`): 82 of 82 checks BOUNDED (BMC
from reset, depth 20 to 62), 0 FAIL, 49-row fault matrix; the not-covered list
is in `tb/rvfi/RESULTS.md` (U-mode/PMP/MPRV/misa.C, CSRs and trap and mret
targets, A, M arithmetic, illegal encodings other than the all-zero parcel,
memory waits over 2 cycles, data-memory consistency).

Residuals, none a defect:

* `mem_li`: the worst fetch latency (449/482 clocks with streaming on,
  442/456 off; `rd_late` 0/1) is measured by simulation, not proved, and rests
  on the bounded `core_df`. Opt-in.
* MD07 is PROVED. FC02 and FC49 are no longer residuals: the logic was removed
  (2026-11-08) and `core_inv` retired with it; `tb_rivercore` still checks the
  two invariants on every cycle.
* `md07_miter`, the cross-check of `md07`, is opt-in and was not run to a
  verdict.
* The RVFI not-covered list above.
* TT01: a race closer than one gate delay is invisible to the SDF run, and
  metastability of `run` at an asynchronous release cannot be simulated.
* The mutation re-score of the formal benches is in `tb/VPLAN.md` 4.6.

The 4x4 blocks add sidecar harnesses and their covers: `plic`, `uart`,
`gamepad`, `pwm`, `pinmux`, the cache's (`cache`, `cache_pt`, `cache_en`, `cache_ind`, `cache_data`),
`qspi_burst_eq` and `mem_tcem_burst` (`tb/formal/*.conf`, `tb/VPLAN.md` 4.3); the count of 39
above predates them.

ISA results, traps, interrupts, PMP matching, LR/SC and counters have
bounded riscv-formal checks and simulation, not proofs.

### 2.2 Next formal steps, by value

1. ~~**Install a real solver stack**~~ (SymbiYosys + Bitwuzla/Yices/abc pdr):
   done on the sandbox (OSS CAD Suite, yosys 0.70); covers and pdr are in use.
2. ~~**riscv-formal through an RVFI port**~~: done, 82 of 82 checks BOUNDED
   (2.1). It does not check the A extension, and its CSR checks are limited;
   the directed suite keeps those. Residual: the not-covered list in
   `tb/rvfi/RESULTS.md`.
3. ~~**New blocks get formal from the start**~~: done for syscon, fetch reuse
   and SPI (2.1). Fetch reuse is checked against a symbolic code memory
   rather than by equivalence with and without the buffer.
4. ~~**SoC properties:**~~ done: `bus`, `mem_arb`, `mem_flash`, `mem_tcem`,
   `qspi_strap` PROVED; `mem_ld` BOUNDED. Residual: `mem_li` (2.1).
5. ~~Turn the MD07/FC02/FC49 equivalence proofs into `run.sh` harnesses~~:
   done (`md07`, `core_inv`); FC02 and FC49 have since been removed from the RTL
   (2026-11-08), and `core_inv` with them.

### 2.3 Other verification still owed

Done on the combined tree: everything in 1.6 item 3 (EQY 165/165, gate-level
programs at the pins, TT01 on SDF, formal, seeds 1-8, SA-008 tested). Every
mutation survivor has a verdict (`tb/VPLAN.md` 4.2). Owed: the mutation
re-score numbers (`tb/VPLAN.md` 4.6) and the residuals in 2.1. A re-harden
needs the EQY, gate-level and SDF runs again (one netlist each).

Latest RTL change: the 4x4 tree (PR #20, main `e48041b`), as submitted to sky26d; its
post-PnR netlist is proven equivalent to the RTL, EQY 254 of 254 (`tb/VPLAN.md` 4.4).
`docs/verification-runbook.md` describes how to re-run the checks above, and what to run after
a QSPI change.

## 3. Verilator port

Needed because Icarus runs about 30k cycles/s and a Linux boot through QSPI
is billions of cycles. At about 43 clocks per instruction that is about 700
instructions per second on the SoC bench: enough for the bare-metal rungs of
the software ladder (section 9), not for Zephyr's test suite, NuttX or Linux.

* **Status (2026-11-10): rebuilt on main `32cac47` (PR #16, streaming flash
  reads and switchable DDR), no change to the port needed** apart from the
  software bench tying the new `qspi_no_stream` strap low. The directed suite
  passes on Verilator: core bench 199/199, SoC 113/113, and the SoC suite with
  flash reads in DDR (`RUN_PLUSARGS=+SOC_DDR=1`) 111 passed, 2 skipped by
  name as that mode defines. `make verilator-build` and the plugin build from
  `src/` unchanged. **Full river_core regression on this RTL under Verilator,
  2026-11-11** (the branch's tree, `fyracore_verilator` target, 11:51 to
  16:49, peak 73 C): conf (riscv_tests + riscof) 175/176, the one failure the
  known `rv32ui-ma_data`; random rounds 1 and 3 **1076/1076**; round 2
  1073/1076, the three failures all known non-DUT classes: `riscv_amo_test_0`
  is `spike-interleave-sc` (an `sc.w` at trace line 5012 succeeds on the DUT and
  fails on Spike, its `lr.w` at line 5000 is in the previous 5000-step
  window), and `riscv_ebreak_test_1` and `riscv_rand_jump_test_0` are
  `nonterminating-agree` (traces identical to the 200,000-instruction cap, the
  DUT's abort marker the only difference). 0 tests unverified in the audit of
  each round. The Icarus runs of the QSPI branch are in
  `docs/verification-runbook.md`.
* **Status (2026-11-01): the port exists and matches Icarus.** The
  testbenches build unchanged with Verilator 5.031 `--binary --timing`: the
  `#` delays and the QSPI Pmod model stay as written, so the model is
  cycle- and timing-accurate with no rewrite to clocked logic. (SDF
  gate-level timing is not something Verilator does; that stays on Icarus,
  `scripts/gl`.)
  * `plugins/fyracore_verilator_plugin` is the river_core DUT plugin
    (`target = fyracore_verilator`, section `[fyracore_verilator]` in
    `plugins/river-config.ini`). It runs `verilator` against `src/` in
    `init`, so every river_core run is built from the current RTL: cold
    build about 17 s.
  * `make verilator-build` / `make verilator-test HEX=...` do the same for a
    single hex; `SIMULATOR=verilator tests/directed/run.sh [soc]` runs the
    directed suite on it.
  * Byte-identical dumps against Icarus on the core bench (rv32i_basic,
    csr_test, trap_test, rv32m_test). The SoC directed suite, through the
    QSPI Pmod model, passes 113/113 against the Spike references.
  * **Cycle-exact against Icarus on the SoC bench** (2026-11-02): the
    software bench (`tb/tb_sw.v`, 9.4) runs the loader and hello world in
    1,967,772 clocks in both simulators, instruction for instruction (on `32cac47`,
    with streaming flash reads, 1,894,652 in both: re-checked 2026-11-11; hello now
    also prints its mcycle line: 2,077,331 in both at the PR #18 tip 85c8459, re-run on 2026-11-22; 2,076,382 on the tree before it) Getting
    there found one testbench race, not an RTL difference: releasing reset
    with `rst <= 0` in a process that waits on the clock edge made Verilator
    release the QSPI pins a clock earlier than Icarus. A bench must release
    reset after the edge (`#1 rst = 0`); `tb_sw`, `tb_soc_periph` and
    `tb_syscon_soc` do. `tb_rivercore` compares traces, which this does not
    change, but a bench that prints cycle counts would differ by one.
  * Full river_core regression on the sandbox, code d00eb8a, 2026-11-01
    12:30 to 16:51, peak 73 C: conf (riscv_tests + riscof) 175/176, the one
    failure the known `rv32ui-ma_data`; three random rounds (rrag +
    riscv_dv) **1076/1076 each**. 0 false passes in the audit, 0 DUT
    defects. Compile and compare takes about 90 s a round against about 66
    min on Icarus; generation (about 85 min a round) is now the whole
    wall clock. The earlier Icarus rounds had 1 to 2 Spike-side failures
    each (interleave SC yield, one unlinkable rrag program); none occurred
    in these seeds, so that is not a Verilator difference. Logs stay on the
    sandbox in `~/regr/multi`.
  * Needs Verilator 5.x on the box; the sandbox copy is the local
    `/tools/verilator-euvm` build under `~/tools/verilator` (the apt
    package there is 5.032 if a rebuild is wanted).
* **Speed, measured.** `tb_sw` on the sandbox (i5-8600K): 691 million clocks
  and 15.8 million instructions in 668 s, i.e. **about 1.0 million clocks/s
  and 24k instructions/s** (CoreMark, 43.7 clocks per instruction). The
  river_core SoC bench measured about 245k clocks/s on the loaded laptop
  (`irq_stress`: 208k clocks in 0.85 s), which is the machine, not the bench.
  Icarus is about 30k clocks/s. That is enough for every bare-metal rung,
  including a valid CoreMark in about 15 minutes (11 at 60 MHz with 50 iterations) and the whole Embench suite in
  10 (five at a time). Linux (hundreds of millions of instructions) is a
  matter of hours on this bench. The build is deliberately left untuned
  (decision 2026-11-02): Verilator flags, a clock driven from C++ or a
  fast-memory bench would make the simulation quicker without making the core
  quicker, and the bench should show the core's real clocks per instruction.
  Measured for the record: `-O3` with `--x-assign fast` gave 1.28x on the
  laptop, and the profile puts about a third of the time in Verilator's
  `--timing` scheduler. Real speed comes from RTL (fetch reuse is merged),
  then FPGA and silicon (section 5).
* Two targets: the core with fast memory (lockstep with Spike until the first
  timer interrupt, UART text after), and the full SoC through the pins with
  the Pmod model (pass = the shell answers). The river_core plugin and the
  directed suite cover the testbench builds, and `tb/tb_sw.v` (9.4) is the
  SoC build for long runs: UART text and syscon FINISH, no trace. The core
  with fast memory as a Linux target is still to do.
* Keep Icarus as the reference simulator for the existing suites; the
  byte-identical comparison above is how Verilator earns trust, and any
  new suite should be run on both before relying on Verilator alone.
  Verilator is two-state, so it does not make the X checks: `+RF_X`,
  `+RF_COLLIDE_X`, the X-in-dump failure of `tests/directed/run.sh` and the
  memory model's `NOTREADY_DATA=0` (X while not ready; zeros here). `run.sh`
  refuses the first, second and last under `SIMULATOR=verilator`, and notes
  the rest; the Icarus suite stays the reference for them. The monitor's
  scripted session, which first passed on Verilator only because of how it
  scheduled two processes that shared a loop variable, is the case for
  running a new suite on both.
* Reference: georgc4/rv32-linux-soc's Verilator Linux-acceptance CI
  (`localFiles/rv32-linux-soc`).

## 4. Linux bring-up

**Status (2026-11-21): NOMMU M-mode Linux boots to a shell on the SoC bench** and powers off through syscon (9.5, `sw/linux`). On the 4x4 RTL (`sw/linux4x4`, V13, 2026-11-21) it boots on the bench with the UART interrupt-driven through the PLIC; with the cache on it reaches `Run /init` 1.19x sooner than with it off. **Since 2026-11-28 it also runs on the Arty A7 board** (section 5): first that shipped 4x4 image (a one-hour soak with no errors), and since 2026-12-03 a board build (`sw/linux4x4/build-enc.sh`). That build adds:
* a GPIO input-change irqchip;
* the `spi-alphaone` SPI host;
* Ethernet over an ENC28J60: DHCP, about 72 KB/s in and 70 KB/s out over TCP, ping 11 ms;
* an SD card with FAT through `mmc_spi`: raw reads 204 KB/s;
* an ST7735S TFT as `/dev/fb0`, at about 30 frames/s.

The root filesystem is still the initramfs; the SD card is mounted after boot. The plan below is what was done, except the SD root filesystem; the peripheral drivers exist in the Arty build only. The top rung of the software ladder (section 9), after FreeRTOS. Plan in
`localFiles/PROGRESS-2026-10-12.md` section 7. In short:

1. **Spike golden boot.** KianV's nommu buildroot recipe
   (`localFiles/kianRiscV`, Linux 6.8-rc1, HZ=30) rebuilt with C enabled,
   device tree for this map. Spike's default platform already has CLINT at
   0x0200_0000, an ns16550 at 0x1000_0000 and RAM at 0x8000_0000 (to confirm).
2. **Core level in Verilator**, then **SoC through the pins**.
3. Device tree: `riscv,clint0`; `ns16550a` with `reg-io-width = <1>`, no
   `interrupts` (expect the harmless `-ENXIO: IRQ index 0` line); 16 MB at
   0x8000_0000; `syscon` + `syscon-poweroff` + `syscon-reboot` +
   `syscon-reboot-mode`; `gpio-mmio`; `opencores,tiny-spi-rtlsvn2` with
   `cs-gpios`; `mmc-spi-slot`; `fbtft` SSD1331.
4. Kernel: NOMMU, `CONFIG_RISCV_M_MODE`, RVC, `SPI_OC_TINY`, `MMC_SPI`,
   `POWER_RESET_SYSCON(_POWEROFF)`, `SYSCON_REBOOT_MODE`,
   `GPIO_GENERIC_PLATFORM`, `FB_TFT_SSD1331`.
5. Root filesystem: initramfs first (fits the 16 MB flash), then SD.
6. A flash loader at 0x2000_0000 copies DTB and Image to PSRAM (KianV's
   layout: loader 1 MiB, DTB 1.5 MiB, Image 2 MiB). It is the same loader as
   the ladder's first rung and keeps the boot contract (9.1).

## 5. FPGA ports (stretch)

Two kinds, both worth having:

* **Board twin:** the same SoC with the real QSPI Pmod, OLED and SD Pmod, at
  25-50 MHz. Proves the board path before silicon.
* **Fast variant:** the same core with on-board RAM (BRAM, SDRAM) behind the
  same request/ready port, for Linux development in minutes instead of days.

| Board | Why | Toolchain | Fit |
|---|---|---|---|
| Digilent Arty A7-35T/100T | Four Pmod ports: QSPI Pmod, PmodOLEDrgb and PmodMicroSD plug in as on the demo board; 256 MB DDR3 for the fast variant | Vivado (free) | Easy |
| Radiona ULX3S (ECP5) | 32 MB SDRAM, microSD slot, OLED header | yosys + nextpnr-ecp5 (open) | Easy |
| Sipeed Tang Nano 20K (Gowin) | Cheap, 8 MB SDRAM in package | yosys + apicula (open) | Likely |
| iCEBreaker (iCE40UP5K) | Pmods, open tools, 128 KB SPRAM | yosys + nextpnr-ice40 | Unknown: 5,280 LUTs; check with `synth_ice40` first |

* `rf_top` becomes any synchronous-read RAM: `regFile`'s bypass already
  supplies the written word on a read/write collision, so the RAM's own
  collision behaviour does not matter.
* Reuse the `tt_um` wrapper as the top, so the pin map is the chip's.

**Status (2026-12-13):**
* **Board twin: done on a Digilent Arty A7-100T** (`fpga/arty/`, PRs #21-#24). Every `src/` file is
  byte-identical to the shipped tree; only `rf_top` is LUTRAM. It runs at the ship clock
  (52.63 MHz) with the real QSPI Pmod. The bare-metal software and Linux run on it, with the SD card,
  the TFT and an ENC28J60 Ethernet module on the SPI bus. `fpga/arty/README.md` is the bring-up log.
* **UP5K twin:** `fpga/up5k/`, the peripherals on the TinyTapeout FPGA kit.
* **Fast variant** (on-board DDR3 behind the request/ready port): not started.

## 6. Power

### 6.1 What the platform allows

* **TinyTapeout already power-gates each project as a whole** (added in round
  6 for every design): unselected projects are off. Inside the project there
  is one 1.8 V supply (VPWR/VGND); only the analog template adds a 3.3 V rail.
* **The sky130 `hd` library has no power-switch (header/footer) cell.** It
  does have isolation cells (`lpflow_inputiso*`, `lpflow_isobufsrc*`),
  keep-alive clock buffers (`lpflow_clkbufkapwr*`), level shifters and a
  bleeder (`libs/sky130_fd_sc_hd__tt_025C_1v80.lib`), and clock-gate cells
  (`dlclkp`, `sdlclkp`).
* **No retention flops** in `hd`: a powered-down block loses its state.
* **The flow has no power intent** (no UPF in LibreLane, Icarus or yosys).

### 6.2 Levels, cheapest first

| Level | What | Gain | Cost / risk |
|---|---|---|---|
| L0 Measure | Gate-level VCD of real workloads (boot, OLED frame, idle WFI) into OpenSTA `report_power`, per block; on the sandbox, one job at a time | Tells where the power is; nothing else here is sized without it | Flow work only |
| L1 System | Fewer QSPI transactions (fetch reuse, later a stream or cache): every transaction toggles 3.3 V pads and off-chip lines, likely the largest single consumer. Flash deep power-down (`B9h`) when idle. OLED display off. Lower clock from the RP2350 | Large, mostly free | `B9h` needs a QSPI-engine command; a lower clock changes Linux's timebase |
| L2 Activity | Load enables instead of free-running flops (`alu_r`, `br_r` load every cycle today); operand isolation on the M unit and the 32-bit buses when idle | Moderate | Small area; must not touch the critical paths that set the clock (1.7) |
| L3 Clock gating ("logical power domains") | `dlclkp` gates on: the core during WFI (wake on any enabled pending interrupt), each peripheral (UART, SPI/GPIO), and everything but the reset logic on power-off. CLINT `mtime` stays on the ungated clock so the timer can wake the core | Large while idle: the clock tree is a big share of dynamic power | CTS and STA with gated clocks; our ICG register-file attempt (area-opt, patch 14) failed TT lint (MULTIDRIVEN) and grew hold-fix buffers. Start with one coarse gate (core in WFI) and harden it |
| L4 Power gating | Real switched domains: a custom header-switch macro, a split PDN, isolation cells on the domain's outputs, state saved to always-on flops or PSRAM first | Leakage only, which is small at the typical corner for this design size | No switch cell in `hd`, no UPF, no power-aware simulation; research tile on a future shuttle, not this SoC |

### 6.3 Sleep states (with syscon POWER and CLK_GATE)

| State | Clocks running | Wake |
|---|---|---|
| RUN | all | - |
| IDLE (WFI) | everything except the core | any enabled pending interrupt |
| DEEP | CLINT and the reset logic; flash in deep power-down | timer, external interrupt pin |
| OFF (power-off) | reset logic only | `rst_n` |

Wake logic must come from ungated state: `mip & mie` (mie is static while the
core's clock is off) and the CLINT compare.

## 7. Beyond the lock

Considered on 2026-10-22, kept for later:

* **Keep the fetch stream open:** being done for the flash (2026-11-08,
  `qspi-stream_alfadelta10010`, see section 0). Not for the PSRAM: its refresh
  needs CE# high, a read must be ended by CE# high "immediately afterwards",
  CE# may stay low at most tCEM = 8 µs, and a burst crosses a 1 KB page once
  at most (RBX parts; others wrap in the page). A stream left open while the
  core runs breaks that; only short bounded bursts are allowed, which is what
  the PSRAM gets today.
* **Instruction cache:** 256 B direct-mapped from two more RF macros plus
  tags, about 27,000 µm² (*estimate*), far beyond what 3x4 has left. The 4x4
  slot now exists, but the peripheral set takes about 86 % of its placed-area
  headroom, so a cache needs cuts (decided 2026-11-21: K4 is in).
  Size it first with a cache simulator on a Spike Linux trace. **Built and
  shipped** on the 4x4 tree: 256 B, 8 lines of 32 B with 16 B sectors,
  `CACHE_CTL`, off at reset (section 0).
* **JTAG debug module** (halt, resume, abstract register access; the demo
  board's RP2350 as the probe): about 17,000-34,000 µm² (*estimate*, a
  larger slot than 3x4), 3 inputs and 1 output. A UART-based debug bridge
  costs no pins but is non-standard.
* **Code-size extensions** (Zcb; Zcmp push/pop): fewer bytes fetched. Zcmp
  needs a sequencer and kernel support checked.
* ~~**UART interrupt with an RX FIFO**, a small interrupt controller, a
  timer/PWM block.~~ Done on the 4x4 branch (PLIC, 16550A, PWM, all committed). The watchdog is built, in syscon, with an interrupt mode.
* **A standard peripheral bus** (Wishbone, OBI or APB) behind `soc_bus`, so
  existing open-source peripherals drop in.
* **Parameterise the core** (PMP entries, C, M unit kind, memory map) for
  smaller TT slots and FPGA builds.
* **S-mode + Sv32 MMU** for MMU Linux: about 28,000-40,000 µm² (*estimate*, a
  larger slot than 3x4), and very slow at about 1 MIPS with page walks over
  QSPI.

Not worth doing while memory-bound: Zba/Zbb, a faster multiplier, forwarding,
vectored mtvec, a faster core clock (QSPI is pad-limited). Rejected earlier:
SCK = core clock (pads), flash continuous read or QPI (decided 2026-09-26),
a PLIC (all devices polled; reversed 2026-11-20, the 4x4 branch builds one with a 16550A UART with an 8-entry RX FIFO).

## 8. Order

1. ~~Settle 1.5's open decisions; move the test mailbox (1.2).~~ Done.
2. ~~syscon (1.2), then the SPI controller (1.1), then fetch reuse (1.3), each
   through the tiered agent pipeline, with formal from the start (2.2 item
   3).~~ Done: PR #12 (syscon), PR #13 (fetch reuse), PR #14 (SPI).
3. Area pass (1.4), ~~harden~~ and the lock gate (1.6), on the tree with all
   three. The harden is done (2026-11-01, 1.6 item 2).
4. The software ladder's bare-metal rungs and FreeRTOS (9.2, rungs 1-5), on
   the current benches; they can start before the lock and become its
   checkpoints. The boot-time DDR sweep (9.1 item 8) is in the loader (9.4).
5. Solver stack and riscv-formal (2.2 items 1-2), in parallel with step 6.
6. Verilator port (3), then the upper rungs: Zephyr or NuttX, and Linux
   bring-up (4). Done: Linux boots on the bench (2026-11-21) and on the Arty (2026-11-28).
7. Power: L0 measurements anytime after the lock candidate exists; the WFI
   clock gate (L3) decided by those numbers before the lock; L4 as research.
8. FPGA ports (5). The Arty board twin is done (PR #21, 2026-11-30); the fast variant is not.

## 9. Software ladder

The user's order (2026-10-31): easier goals first, then FreeRTOS, then Linux.
Each rung proves something the rungs below it do not, and each stays on as a
regression test for later RTL changes. Collected on 2026-10-31; rungs 1 to 5
have been built and run (9.4).

What software gets: RV32IMAC with Zicsr, Zicntr and Zifencei; M and U modes;
4 PMP entries; no S-mode and no MMU. The CLINT's timer and software
interrupts are the only interrupts on the 3x4 submission: it has no PLIC and
every device is polled. The 4x4 branch adds a PLIC at `0x0C00_0000` and
interrupt-driven devices (UART, watchdog, PWM, gamepad, GPIO input change), so the interrupt ladder rungs can use them. 16 MB of flash at `0x2000_0000` (execute in place; the reset pc) and
16 MB of PSRAM at `0x8000_0000`. An ns16550 subset UART (a 16550A on the 4x4 branch), GPIO, the tiny_spi
controller with an SD card and the OLED, and syscon (reboot, power-off,
reset cause, boot mode, watchdog). About 1.5 million instructions per second
at 62.5 MHz.

### 9.1 Boot contract

The 4x4 additions (SPICTL.EN, CACHE_CTL, watchdog TORR, DTB hand-over, clock-dependent constants) are in `docs/boot-contract-4x4.md`.

Rules that whatever runs first from flash keeps. Each is documented with the
block it comes from; the loader (rung 1) is where they all meet, and Linux
(section 4) relies on them.

1. **Set `mtvec` before anything can trap.** It resets to 0, which is
   outside flash and PSRAM, so a trap before it is set faults again at 0.
2. **Set the UART divisor before the first character** (the clock is 52.63 MHz, not the
   62.5 MHz the reset value is sized for): set LCR.DLAB, write DLL = 29 and DLM = 0, clear DLAB. The reset divisor is
   34: 114,890 baud at 62.5 MHz (115,200 - 0.27%); at 52.63 MHz that is 96,749 baud, so write 29 (113,430
   baud, -1.54 %).
3. **Read RESET_CAUSE and BOOT_MODE, then write `0x7` to RESET_CAUSE** so that
   the next boot sees only its own cause (`docs/soc-architecture.md`,
   syscon).
4. **SPI EN on an SD/OLED board:** set it with every CS# high (setting it can
   make an SCK edge; OUT resets with both CS# high), and leave it set for the
   kernel. Linux never writes it. With the keypad fitted, EN stays 0.
5. **SD first, on every boot, before any other SPI traffic:** with both CS#
   high clock at least 74 cycles (10 bytes of `0xFF`; BAUD resets to `0xFF`,
   103 kHz at 52.63 MHz), then send CMD0 with SD CS# low. After a reboot in the middle of a
   block, first clock `0xFF` with SD CS# low until the card returns `0xFF`
   (`docs/pins-and-peripherals.md` section 3).
6. **The watchdog is off at reset, and once enabled only a reset turns it
   off** (the DesignWare behaviour). Enable it only in code that services it.
7. **Timebase:** `mtime` counts every core clock, 52.63 MHz as documented
   (section 0).
   FreeRTOS's RISC-V port computes its tick from `configCPU_CLOCK_HZ`, and
   Linux reads `timebase-frequency`: both take that value
   (`configCPU_CLOCK_HZ` 52631579, `timebase-frequency` = 52631579).
8. **QSPI_CFG (syscon +0x1C: STREAM bit 0, DDR bit 1, DDR_CAP bits 4:2) is
   reset by every reset** (pin, reboot, watchdog expiry): the boot always
   starts in SDR, `DDR_CAP` 2, STREAM on unless the `ui_in[2]` strap is high.
   Flash reads stream by default. DDR is switched on only after the boot-time
   capture sweep (`docs/qspi-ddr.md`, section 6): write `DDR_CAP` in the same
   store as `DDR` or before it, and **arm the watchdog before setting DDR from
   flash-resident code**, since a bad point or a framing error in a stream
   crashes and the watchdog reboot, with a BOOT_MODE note, is the way back to
   SDR. BOOT_MODE `0xD8 + k` means "DDR tried at point k" (a watchdog reset
   with it keeps SDR), `0xDF` means "DDR failed", and the range `0xD0` to
   `0xDF` is reserved for this. Once enabled the watchdog must be serviced
   (item 6). No fence or jump is needed after writing QSPI_CFG: a read in
   flight finishes in its old mode and the next one reopens in the new.

### 9.2 Rungs

| # | Software | What it proves that the rungs below do not | Fit and effort |
|---|---|---|---|
| 0 | Directed tests, riscv-tests, river_core (exist) | ISA and privileged behaviour, instruction by instruction | Done; everything below stands on it |
| 1 | **Flash loader + hello world** (bare metal) | Boot from flash, the boot contract (9.1), copying an image to PSRAM and jumping to it, UART output at the right rate | **Done** (`sw/`, 9.4). Every rung above starts from it |
| 2 | **CoreMark, Dhrystone, Embench-IoT** | A performance number for each RTL change (fetch reuse, compiler flags, -Os against -O2), timed with `mtime` | **Done** (`sw/`, 9.4; results in 9.4). A valid CoreMark run lasts 10 s, about 22 million instructions here (70 iterations at 62.5 MHz): Verilator runs it in about 15 minutes on the sandbox |
| 3 | **Monitor** (`sw/monitor`, a C monitor; mecrisp-quintus Forth is left for later) | A prompt over UART that reports any register or memory location: the 31 registers and pc of a stopped program, every CSR, any address, the peripheral registers. The first thing to run on returned silicon | **Done** (9.4). No RTL change: a timer tick looks for Ctrl-C, since the UART has no interrupt line |
| 4 | **FatFs on the SD card** (bare metal) | The SPI controller and the SD protocol (CMD0, CMD8, ACMD41, CMD17, CMD24) driven by real software, before Linux's `mmc_spi` depends on them | **Done** (`sw/fatfs`, 9.4). FatFs R0.16 on a 4 MB FAT image through the SoC bench's SD card |
| 5 | **FreeRTOS** (upstream RISC-V port, M-mode) | The CLINT tick, context switches, trap entry and exit, interrupt latency under load | **Done** (`sw/freertos`, 9.4). Upstream port, 100 Hz tick; U-mode tasks under PMP are not part of it |
| 6 | **Zephyr** | Atomics, U-mode with PMP (userspace), its ns16550 and CLINT drivers, and its kernel test suite (twister) | **Started** (`sw/zephyr`, 9.5): boots, hello and the synchronization sample pass, userspace limited by 4 PMP slots; kernel tests unfinished |
| 7 | **NuttX** | POSIX, the `nsh` shell, FAT on SD over SPI, ELF programs loaded without an MMU: the closest rung to Linux | **Started** (`sw/nuttx`, 9.5): `nsh` boots, a scripted session and poweroff pass; ELF and SD not done |
| 8 | **Linux, NOMMU, M-mode** | Section 4 | **Boots to a shell on the bench** (`sw/linux`, 9.5), commands and poweroff through syscon. **On the Arty** (`sw/linux4x4`): GPIO interrupts, the SPI host, Ethernet (ENC28J60), the SD card (FAT) and the TFT (fb0) |

Optional, anywhere after rung 1:

* **Rust:** `riscv32imac-unknown-none-elf` is this exact ISA, and embassy
  needs only an `mtime` time driver.
* **MicroPython or Lua:** a REPL on the board that drives the OLED and GPIO.
  Plenty of RAM; slow but usable at about 1.4 MIPS.
* **Tock:** U-mode applications isolated by PMP, which is what M + U + PMP
  is for. 4 PMP entries are tight for a kernel and its applications (to
  check).
* **OLED and keypad demos**, e.g. small games.

Not on the ladder:

* xv6, and anything else that needs an MMU (section 7 has the S-mode + Sv32
  estimate).
* OpenSBI: there is no S-mode, and M-mode Linux does not use it.
* U-Boot: possible later as the Linux loader, but heavy; the rung-1 loader
  comes first.
* Doom-class programs: far too slow at about 1.4 MIPS.

### 9.3 Where each rung runs

| Where | Speed | Good for |
|---|---|---|
| SoC bench (`tb_sw`), Icarus | about 30k clocks/s, about 700 instructions/s | The reference the Verilator build is checked against (cycle-exact on the loader and hello world); smoke runs of up to a few hundred thousand instructions, minutes each |
| Core bench with fast memory, Icarus or Verilator | 3.3 clocks per instruction, 13x fewer than the SoC bench | Short benchmark runs; no QSPI and no SoC peripherals |
| SoC bench (`tb_sw`), Verilator (section 3) | about 1.0 million clocks/s, 24k instructions/s on the sandbox, untuned (about 30x Icarus) | Where rungs 1-5 run: the monitor's scripted session and FreeRTOS in about 2 minutes each, FatFs in 2, a valid CoreMark in 15, Embench; also the river_core regressions. Zephyr's test suite and Linux: hours |
| FPGA (section 5) and silicon | real time | The interactive rungs (the monitor at a terminal, MicroPython, demos, Forth if wanted). The Arty runs Linux interactively, with the network: about 1.2 M instructions/s, a shell prompt 26 s after reset (`Run /init` at 13.5 s of kernel time) |

### 9.4 What exists and what it measured

`sw/` holds the bare-metal software; how to build and run it is in the header
of `sw/Makefile`. Output goes to `build/sw`.

* **Runtime** (`sw/common`): `soc.h` (addresses, register access, `mtime`),
  a polled UART, a small `printf` (no stdio from newlib), a default trap
  handler that prints `mcause`/`mepc`/`mtval`, and `exit()`, which stops the
  run through syscon FINISH.
* **Monitor** (`sw/monitor`, `make -C sw run-monitor`): a prompt on the UART.
  `r` shows x0-x31 and pc of the stopped program (`r a0 1234` sets one), `csr`
  every CSR by name or number (`csr scan` tries all 4096 numbers and lists the
  ones that answer), `m`/`mb`/`mh` dump any address and `w`/`wb`/`wh` write it
  (an address nothing answers prints `fault`), `p` the CLINT, UART, GPIO/SPI
  and syscon registers, `i` the ids and counters, `g`/`gb`/`x` run and carry on.
  A program stops on `ebreak`, on any trap, or at Ctrl-C under `gb`: a
  timer tick every 10 ms looks at the UART receiver, and the registers shown
  are the ones the program had. Its trap entry owns `mscratch`, and under `gb`
  a program must leave the UART receiver alone. The SoC bench plays a
  scripted session through the UART receiver (`tb_sw +UART_IN`,
  `sw/monitor/script.txt`): x1 and x3-x31 read back after `demo_regs` sets them and again after `x` (the
  program compares them itself; sp is the program's stack top), flash, PSRAM, a
  fault, byte writes, the CSR list, a CSR scan, `p`, and a break-in on a
  spinning loop. 2 minutes in Verilator.
* **Loader** (`sw/loader`): runs in place from flash and keeps the boot
  contract (9.1): mtvec first, UART divisor 34, RESET_CAUSE and BOOT_MODE read
  and RESET_CAUSE cleared. It copies the image at flash offset 0x10000
  (24-byte header: magic, load address, size, entry, word sum, flags) to PSRAM,
  checks the sum, runs `fence.i` and jumps with `a0 = 0` (hartid) and
  `a1 = 0` (no device tree yet). about 3.9 KB with the DDR sweep. The SPI controller is left
  disabled, so rules 4 and 5 are for whoever uses it (rung 4).
  `sw/tools/mkflash.py` builds the flash image, as the byte hex the Pmod
  model reads and as a raw `.bin` for programming.
* **Boot-time DDR sweep** (`sw/loader/ddr.S`, boot contract rule 8): an image built with
  `mkflash.py --ddr` (`make ... DDR=1`) promises to service the watchdog (`wdt_kick`, at least every 30 s:
  the monitor does it while it waits for a key, FreeRTOS in its tick hook), and the loader then runs the
  sweep of `tests/soc/ddr_sweep.S` from PSRAM: DDR_CAP 1 to 6 against an SDR copy of a flash block, the
  middle of the longest passing run, an execute test from flash under the watchdog (TOP 1) and a trap
  handler, then the watchdog at TOP 15 and the payload runs with the flash in DDR. A watchdog reset with
  BOOT_MODE 0xD8 + k, or BOOT_MODE 0xDF, keeps SDR with no sweep; the strap's STREAM bit is kept through the sweep's trial points and every fall back to SDR (`tb_sw` raises an ERROR if `QSPI_CFG.STREAM` is ever 1 under `+NO_STREAM`, and the `+NO_STREAM` runs require that the Pmod model sees no stream continuation, `resumes 0`, during the whole boot). It prints
  the chosen point and the mask of passing points, or why the flash stays SDR. Tests (`make run-ddr-all`):
  DDR on, the watchdog fallback, no passing point, a forced trap and a forced mismatch in the execute test,
  a soft reboot and a watchdog reset without a DDR note (the sweep runs again), BOOT_MODE 0xDF, no flag,
  `+NO_STREAM`, `+RD_LATE`; `tools/ddr_matrix.sh` boots 54 combinations of device delay, rd_late and SCK/IO
  skew and recomputes the rule from the printed mask, requires one contiguous window and compares every mask with `tools/ddr_matrix.golden` (a regression oracle, measured on this bench, not an independent model of the window) (51 pass, 18 of them with DDR on, none fail; 3 are
  timings where SDR itself cannot boot). On this bench the default timing has one passing point (cap 1).
* **Bench** (`tb/tb_sw.v`): the SoC at 62.5 MHz, the QSPI Pmod model, an SD
  card on the SPI pins (`+SD_IMAGE=<hex>` gives it a disk, `+SD_DUMP=<file>`
  writes the disk out at the end; a card error fails the run), a UART
  decoder that follows the divisor the program sets (framing is checked, and
  `+UART_DIV=34`, which `make -C sw` passes, requires it to end at 34), a
  watcher on syscon FINISH. It prints `SW-RESULT: PASS|FAIL|TIMEOUT` with
  clocks and instructions retired. Built with Verilator by `make -C sw bench`;
  the same file runs under Icarus (`make -C sw bench-icarus`, `SIMRUN=`): hello and the
  monitor's scripted session give the same clocks on both (hello 2,077,331 on both at the PR #18 tip 85c8459, 2026-11-22), and 56.9 million
  (1.59 million instructions); FatFs (92.5 million clocks, 2.39 million instructions, with block writes at BAUD 1 through the holding register, block reads pipelined at the calibrated BAUD 1 and the CRC16 check of every block read; 138.5 million with every byte polled and the data at BAUD 2, 2026-11-27 at 8ca0ac6; 123 blocks read, 69 written) and
  FreeRTOS (49,077,894 clocks, the same costs) are the Verilator figures. The monitor, FatFs and
  FreeRTOS runs were identical on Icarus when compared 2026-11-11, before the later fixes changed
  the counts; on the current tree Icarus was re-run 2026-11-21 for hello, the DDR cases and the
  51-run timing matrix (the SD variants are in progress).
* **FatFs** (`sw/fatfs`, `make -C sw run-fatfs`): ChaN's FatFs R0.16 (long
  file names, relative paths, `f_printf`) on `sw/common/sd.c`, an SD card
  driver on the SPI controller that keeps the boot contract's rules 4 and 5
  (EN with every CS# high, 80 clocks, CMD0, CMD8, ACMD41 at 103 kHz, then
  8.8 MHz; SDHC by block number). The bench gives the card a 4 MB FAT image
  made with mtools (`sw/tools/mkdisk.sh`). The test mounts it, lists the root,
  reads a short file, a long-named file in a directory and a 16 KB file
  against its pattern, seeks, then creates, grows, appends, renames, makes a
  directory and deletes; afterwards the host reads the dumped card with
  mtools (`sw/tools/fatfs_check.py`) and checks every file, that the deleted
  ones are gone and that the two FAT copies are equal. It ran in 66 million
  clocks (76 blocks read, 27 written, 114 commands, 0 card errors), 2 minutes
  of Verilator.
* **FreeRTOS** (`sw/freertos`, `make -C sw run-freertos`): FreeRTOS-Kernel
  V11.1.0 with its upstream RISC-V port (the `RV32I_CLINT_no_extensions` chip
  file, M-mode, heap_4), `mtime` as the tick source at 100 Hz (625,000 clocks
  a tick; at 1 kHz the tick work, about ten thousand clocks, would take about
  a sixth of the CPU). The port leaves `mtvec` to
  the application, so `main` sets it. One controller task checks, in order:
  a 10-tick delay lasts 9 to 11 ticks of `mtime`; a higher-priority wake-up
  runs before the giver goes on; two equal tasks yielding through `ecall`;
  two tasks passing a counter through queues; mutex priority inheritance
  (order low, high, medium); a 2-tick software timer fires 4 or 5 times in 10
  ticks (5 in the run); task notifications; and the delay from the compare match to the tick
  hook while a busy task runs shifts, multiplies and divides. 48 million
  clocks, under 2 minutes of Verilator; the measured costs are in the table
  below.
* **Programs:** `make -C sw run-hello | run-coremark | run-dhrystone`, and
  `make -C sw embench` then `sw/tools/run_embench.sh` for the Embench suite.
  Each has an `expect.txt` that the run must satisfy
  (`sw/tools/check_run.py`). CoreMark, Dhrystone (from riscv-tests) and
  Embench-IoT are fetched at pinned commits by `sw/fetch.sh`; none of their
  source is in this repository. `BENCH_OPT` (default `-O2`) and `CM_ITER` set
  the flags and CoreMark's iterations.

### 9.5 Zephyr, NuttX and Linux on the bench (2026-11-21)

Recipes in `sw/zephyr`, `sw/nuttx` and `sw/linux` (patches, configs, scripts: none of the OSes' own source), overview in `sw/README-os.md`. All built on the sandbox and run on the software bench through the flash loader; every UART is polled (no interrupt line, no PLIC). No RTL or loader defect turned up in any of them. None has been run on Icarus.

| OS | Result | What is missing |
|---|---|---|
| Zephyr 4.5.0, board `alphaone` | `hello_world` 3.38 M clocks; `samples/synchronization` 41.3 M clocks (threads and semaphores on the CLINT tick at 100 Hz); `hello_world_user` (userspace, 4 PMP slots, NAPOT entries as the board now defaults) 12.1 M clocks (8.84 M before the NAPOT default: its padding grew the image from 0xac80 to 0x100e0 bytes, so the loader copies more) | `tests/kernel/mem_protect/userspace` fails at once: "no free partition slots" (Zephyr's default memory domain needs more PMP entries than 4 slots give: 0 partitions with TOR entries, at most 1 with NAPOT, which the SoC's Kconfig now selects; `samples/userspace/shared_mem` needs 3); `samples/userspace/shared_mem` printed nothing in 10 minutes: with CONFIG_HW_STACK_PROTECTION on and 4 PMP slots, Zephyr's PMP init spends 2 slots on the ROM entry and 2 on the IRQ stack guard, leaving none for the MPRV catch-all (pmpcfg0 0x88008d00); it then sets MPRV=1, MPP=U, the first data access outside those regions faults (correct PMP behaviour: memcpy load at 0x80010738, mcause 5) and the fault handler dereferences a NULL `_current` and walks the stack below RAM, all before the console is up (software, not RTL); the kernel tests (`common`, `mutex`, ...) were not finished (7 and 5 PASS lines, no FAIL, then stopped: the loaded sandbox gave them about 0.1 M clocks/s) |
| NuttX 12.11.0, rv-virt 32-bit flat/NOMMU | `nsh` prompt; `help`, `ls /`, `echo`, `ps`, `free`, `uname -a`, `sleep 1`, `hello`, `poweroff`: 11 of 11 output checks, `SW-RESULT: PASS`, 124 M clocks, 2.7 M instructions (also from a clean `run-nuttx.sh`) | pthread test, ELF programs from ROMFS, FAT on SD (needs a `tiny_spi` mmcsd driver); the bench's UART input needs one character per echo (`mkscript_slow.py`): the SoC UART's receiver is one byte deep (uart.v has RTS# flow control, the bench sender ignores it) and the overlay polls it only from the idle loop |
| Linux 6.8-rc1, NOMMU, M-mode, buildroot with C on, HZ 30 | Spike: shell, `uname`, `/proc/cpuinfo` (rv32imac), poweroff. Bench: kernel at `Run /init` after 11.63 s (727 M clocks), `/proc/cpuinfo` shows `rv32imac_zicntr_zicsr_zifencei_zihpm`, typed `uname -a` and `echo shell-ok` answer, `poweroff` ends in `reboot: Power down` and `SW-RESULT: PASS`: **2,052,552,077 clocks, 35,175,734 instructions, 71 minutes of Verilator**, and the bench's `+UART_DIV=34` check passed (the 8250 driver programmed divisor 34) | SD card, GPIO and SPI drivers, a larger rootfs; input is one character per 8250 poll (about 30 a second at HZ 30), so the session is typed with `mkscript_slow.py`; the kernel is not relocatable (it loads at 0x8000_0000, stub at +0x201000, DTB at +0x202000) |

On the Linux run the loader's copy of the 2 MB image takes about 12 minutes of the 71. The boot's 35 M instructions in 2.05 G clocks is 58 clocks an instruction, against 38 to 43 on the benchmarks, because the loader's flash reads and the kernel's page-sized copies are not streamed. The Pmod model's "samples checked" counter is a 32-bit integer and printed a negative number on this run; it is only a counter.

**What is tested, and how** (`make -C sw check`, about 25 minutes of Verilator; `check-bench` adds the
benchmarks). Besides the runs above: the loader against 13 damaged images (`tools/loader_neg.sh`: bad magic,
blank flash, a size or load address that does not fit, an unaligned one, an entry outside the image, a wrong
sum, unknown flag bits); the monitor's edge cases (bad input, misaligned and faulting accesses, backspace, an
overlong line, the illegal-instruction, load-fault and return stops) and every one of the 4096 CSR numbers
(136 answer, the set `csr_scan_check.py` lists from `csr.v`'s read mux and `csr_read_zero`; the list is written by hand); FatFs on FAT12, FAT16, FAT32 (a 70000-sector volume, 124.7 million clocks on 2026-11-23; FAT12 140.0, FAT16 136.3, MBR 130.9, the full-card run 289.9) and an MBR with SDHC, standard-capacity
and v1 cards, its error codes, empty, 120-character-named, truncated and cluster-boundary files, and a card
filled until it is full; the SD driver against a card told to fail 14 ways (`make run-sdtest-all`: data error
token, wrong CRC16, write error and CRC responses, CMD13 status, no card, DO stuck, ACMD41 never ready, bad CMD8 echo,
refused CMD16 ...); FreeRTOS's five fault paths (`make run-fr-all`: stack overflow, allocation failure,
assertion, illegal instruction, unhandled interrupt). Icarus (`make bench-icarus`, `SIMRUN=`, `SIM=`) gave the same results on the commits before the 2026-11-20 review fixes for the hello, monitor, CSR-scan, FatFs, FreeRTOS, FreeRTOS fault-path, DDR and damaged-image runs; its SD-variant runs (in progress 2026-11-21) and everything after the review fixes, except hello, the DDR cases and the 51-run matrix (re-run on Icarus 2026-11-21, same results), ran on Verilator only. The review fixes were checked by mutation: without the CMD13 that clears the status after a refused write, `wrerr1` fails; with a trap that powers off instead of spinning under DDR, `ddrdt` fails; with the late-mismatch path forcing STREAM on, the no-stream run fails.

**Results, GCC 14.2 `-O2`, code and data in PSRAM.** Measured first on main
`a2f7285` (fetch reuse, SPI, syscon) at 60 MHz, and again on `32cac47` (PR #16,
streaming flash reads and DDR) at 62.5 MHz on 2026-11-10: **every figure came
out the same**, as it must, because the programs run from PSRAM and streaming
only changes flash reads (the loader and the boot: loader plus hello world went
from 1,967,772 to 1,894,652 clocks, before hello gained a line). These are the numbers a later RTL change
is judged against; every figure is in core clocks, so none depends on the
bench's clock. A valid CoreMark run lasts 10 s, so at 62.5 MHz it needs 625
million clocks: the run below is 70 iterations.

| Benchmark | Result | What it means |
|---|---|---|
| Dhrystone 2.2 (500 runs) | 16,697 clocks per run; 59.9 Dhrystones/s per MHz; **0.034 DMIPS/MHz**; all 14 final values correct | |
| CoreMark (2000-byte performance run) | 13.7 million clocks an iteration | A valid run (70 iterations, 957.5 million clocks = 15.3 s at 62.5 MHz; at 60 MHz 50 iterations, 684 million, 11.4 s): CoreMark validated the result, **4.57 iterations/s at 62.5 MHz (4.39 at 60), 0.073 CoreMark/MHz** both times; its own integer print says 4. 691 million clocks and 15.8 million instructions took 11 minutes on the sandbox |
| Embench-IoT speed, 19 benchmarks, scale 1 | 51.5 to 199.5 million clocks each; all results correct; **geometric mean 0.0306 per MHz** (the Cortex-M4 reference is 1.0) | Table in `docs/sw-embench-results.md`: best `tarfind` 0.078, worst `xgboost` 0.020 |
| FatFs, mount to delete | 92.5 million clocks in all (FAT12, SDHC: block data written at BAUD 1, 13.16 MHz, with the next byte in the holding register; read pipelined at the calibrated BAUD 1). It was 138.5 million with every byte polled (TXDATA, wait TXE, RXDATA) at BAUD 2, so the driver's byte loop, not the SPI clock, was the cost. FAT16 on an SDSC card (reads stay at BAUD 2, the model has no CMD9 for it): 86.9 million, was 134.8. 123 blocks read, 69 written | The 16 KB read is the bulk; the CRC16 check of read data is a table lookup a byte |
| FreeRTOS, 100 Hz tick | one `taskYIELD` through `ecall`, which switches to the other task: **9,191 clocks** (91 and 90 yields in 3 ticks, which alternate); a queue round trip between two tasks: **57,498 clocks**; compare match to the tick hook under a shift/multiply/divide load: **6,119 clocks on average, 9,131 at most** (with the tick hook's watchdog kick in the measured path) | The latency includes the port's entry (30-register save, stack switch, compare update) before the hook, so the hardware's own delay is a part of it. The whole tick path is an estimated ten thousand clocks (not measured), so 100 Hz takes under 2% of the CPU. |

**Still owed from the ladder's own rungs:**
* exFAT: FatFs is built with `FF_FS_EXFAT` off, so a card over 32 GB (formatted exFAT as shipped) needs
  a FAT32 re-format or the option switched on (not built or run). The driver and the card model cover
  SDHC/SDXC to 2 TB (CSD, block numbers past 2 GB and 4 GB), multiple-block transfers (CMD18 + CMD12,
  CMD25 + stop token, `make run-sdmulti-all`: 8 variants incl. a refused block inside CMD25, a data
  error token inside CMD18 and cards of 1 TB and 4 GB standard capacity), the CRC16 of read data (a
  2 TB card, block 0xFFFFFFFF, is argued, not run: the biggest run is 1 TB). The CRC16 of written
  data is not sent (SPI mode does not check it). Not run: a write or a CMD12 that the card never
  finishes (the 1,000,000-byte busy limit; `sdtest never` is ACMD41 never leaving idle).
* FreeRTOS runs in M-mode only; the upstream port has no U-mode tasks under PMP.
* Silicon: the DDR sweep's windows come from the Pmod model; the sweep exists to measure the real ones
  (docs/qspi-ddr.md 7).

All three say the same thing: the core retires an instruction every 38 to 43
clocks, because every instruction word comes over QSPI (about 3% of a
Cortex-M4 per MHz on Embench). Fetch reuse, a longer fetch stream or an
instruction cache (section 7) are what move these numbers; a faster
multiplier or branch logic would not.
