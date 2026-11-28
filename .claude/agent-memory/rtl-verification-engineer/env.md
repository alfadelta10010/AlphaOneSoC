# Environment (verified 2026-10-18)

- Machine: 8 cores, 15 GB RAM, /tmp is RAM tmpfs (do not put sims/logs there).
  Max 2 simulations in parallel, everything under `timeout`. /home fills up:
  check `df -h /home` before campaigns, keep the footprint < 3 GB.
- Put scratch artifacts under `build/` (gitignored). `make clean` wipes
  build/ entirely, so run make with `BUILD_DIR=build/tb` when logs live in
  build/logs or build/mut.
- Tools: iverilog/vvp 13.0, Verilator 5.031 (/tools/verilator-euvm/bin),
  yosys 0.66 + yosys-smtbmc (no sby, no SMT solver binary found: z3/yices/
  boolector absent, so no sby/smtbmc flow; yosys's built-in `sat -prove` /
  `sat -tempinduct` needs no external solver and works on small blocks), Spike (/tools/rv32-isa-sim/bin,
  upstream 5a760667 since 2026-10-18; refs byte-identical to 7ab2efd6 for
  spike-compared tests), riscv64-unknown-elf-gcc 14.2 (/tools/rv64-gcc-elf).
- iverilog quirks:
  * `$fatal` exits 1, `$error` exits 0; `vvp x | tee` hides the exit status.
  * Verilog-2001 functions need >= 1 input port (unit benches are compiled
    without -g2012).
  * `?:` with unsigned arms makes `$signed(a)/$signed(b)` divide unsigned:
    compute signed results in signed variables first.
  * `bit` arrays need -g2012; scripts/run_asm_test.sh compiles without it.
  * A function call cannot be bit-selected (`f(x)[3:0]` is a syntax error).
- Baseline timings (484ec59, this machine): `make test-all` 469 s; directed
  core suite 138 runs 1208 s (each run ~10 s, 9.9 s of it memory_model's
  16M-byte zero-fill until the 2026-10-18 change; ~0.1 s after).
- Commands:
  * unit: `make BUILD_DIR=build/tb test-<x>`; seeds: `make test-seeds SEEDS="1 2 3"`
  * directed: `cd tests/directed && ./run.sh` (build+suite), `./run.sh soc`,
    `RUN_PLUSARGS="+RF_X +RF_COLLIDE_X" ./run.sh`; knobs FYRA_SRC, OUT_DIR, FAILFAST
  * mutation: `python3 tb/mutate/run.py --check`, `-j 2 [--tree build/before]
    [--results build/mut/before.tsv] [--benches unit,dir,soc]`, `--report`
- Do not edit tests/directed/run.sh while a run.sh is executing (bash reads
  scripts incrementally). Freeze a tree with `git archive HEAD src tb tests`.
- Whole-core formal with yosys sat (2026-10-21): rf_top.v cannot be read
  ($test$plusargs; its SYNTHESIS form is an empty blackbox sat rejects), use a
  stub with undriven read data; passes `prep; chformal -lower; flatten;
  memory_map; setundef -undriven -expose; opt -fast` then
  `sat -tempinduct -tempinduct-def -prove-asserts -set-init-zero
  -set-def-inputs -seq 1 -maxsteps N`. Induction runs take 7-80 s.
- GL assets (2026-10-21): newest hardened netlist = sandbox
  /home/mempool/tt/projects/sub-port/runs/wokwi/final/pnl/*.pnl.v (2026-10-19,
  62.5 MHz); its src/ equals this branch's src modulo comments. tb_tt_um
  takes power pins as nets under USE_POWER_PINS (gl.sh's sed patch is
  obsolete). Defines: GL_TEST FUNCTIONAL USE_POWER_PINS SIM UNIT_DELAY=#1;
  files gls_model/{primitives,sky130_fd_sc_hd}.v + pnl + src/rf_top.v + the
  two models + tb_tt_um.v; earlier GL runs: PASS, GL = RTL + 1 cycle.
  netlists/ in the repo is 2024-era and unrelated.
- Spike 5a760667 CLINT (probe 2026-10-23, build/wo/probes/clint-offsets.S):
  offsets 0x0000-0xBFFF answer (hart-0 msip/mtimecmp/mtime; every other
  offset reads 0, sw/sh/sb dropped, mtime_hi writable); 0xC000 and up fault
  (load 5, store 7, mtval = address). Same with or without
  plugins/helpers/spike-fyracore.dtb: Spike ignores the clint reg size. The
  committed dtb is byte-identical to `dtc` of the .dts. Spike has
  `--wfi-as-nop` (all modes; not usable suite-wide: FyraCore's M-mode WFI waits).
- tb_soc_periph's req_hold_check instances are reset by the bench's rst only:
  any SoC-internal reset (syscon reboot/power-off) cuts an outstanding fetch
  and they $fatal. WO-12 resets them with `rst || done`; tb_syscon_soc
  (WO-15) with `rst || soc.rst_soc`.
- Review lesson (2026-10-24): aim directed boundary cases at fire-1 and
  fire+1, not only at the predicted cycle; a model rule never exercised at
  its edge ("frozen while held") hid a DUT/spec split. Re-read my own WO's
  exclusions (sweep data sets) as test targets.
- GL facts (2026-10-25): TT's GL test Makefile (sc-3x4/test) defines
  GL_TEST FUNCTIONAL USE_POWER_PINS SIM UNIT_DELAY=#1 and reads the pnl
  netlist as test/gate_level_netlist.v; rf_top.v's power ports are under
  GL_TEST. GL sim ~8 us simulated per wall second (~500 clocks/s). Sandbox
  read-only ssh works: `timeout 20 ssh -o BatchMode=yes sandbox '...'`.
- EQY 0.62 in librelane:3.0.14 (2026-10-26, tested in sandbox
  ~/regr/eqy/plan-exp): [recode] does NOT cut the gate-side recoded
  register (gate one-hot $dff stays inside every downstream partition) ->
  unusable for FSM recodes; use nomatch + reset `init` attrs on both sides
  + sby abc pdr (honours init; sat cannot find the onehot=E(bin)
  invariant). The container lacks make (coder mounts host make via a
  shim) AND awk (EQY's sby run.sh uses awk '{print $1}' -> every sby
  verdict reads ERROR); strategies.mk caches a sat FAIL as pdr FAIL. Run
  docker as ~/regr/eqy/plan-exp/dkp.sh (shims in plan-exp/bin).
- Yosys setundef with a wire selection does NOT scope the x's that `cutpoint -undef`
  leaves on module connects: `cutpoint -undef A B; setundef -zero @A; setundef -one @B`
  zeroes both. Tie per value instead (cutpoint one set, unscoped setundef, then the next set).
  Guard it: gold_pre.il must hold no other x constant (WO-24 q1 tied misa 1-bits to 0).
- EQY FSM cut point (2026-10-28, sandbox ~/regr/eqy/plan-exp3): yosys has no
  "add cell" command, so the cut is an RTLIL text patch (fsmcut.py) +
  instance of a Verilog module + flatten; `rename -hide w:fsmcutI_*` after
  flatten or the instance port names become public aliases of the cut. In the
  gate RTLIL most FSM bit names are ALIASES (`connect \soc.qspi.state[0]
  \net2205`): the flop's Q is on the netNNN name, so follow module-level
  connects. RTLIL needs wires declared before use (insert after `module`).
  EQY sat strategy runs `formalff -ff2anyinit` on the gate and
  `sat -set-init-undef`: init attrs do not reach sat, only sby/pdr.
  `partition.list` lines are "module partition : nets" (take field 2).
  gate sat invariant: `sat -tempinduct` honours init attrs ("Import
  set-constraint from init attribute"). EQY setup for this design: 30 s.
- yosys 0.66 formal white-box (probe 2026-10-30, toy in scratchpad): a
  hierarchical ref `dut.x` in a harness becomes an implicit UNDRIVEN wire
  (warning "is implicitly declared" only) -> proof about a free signal;
  `bind` parses but its asserts never reach sat (broken toy still "Induction
  step proven: SUCCESS"). Both forbidden. Working recipe: `read_verilog rtl.v;
  expose mod/wire ...; read_verilog -sv -formal harness.sv; prep -top h`
  (harness instantiates mod with the exposed wires as ports; mutant toy killed).
  Coordinator rule: a sat PROVED counts only at induction length 1.

## 2026-11-07 (planner C, VC-1/VC-8)
- tb/eqy runs on fin-3x4 **nl.v** (md5 4d861ceb16f49fcadb0e55cf65d6e26d), as WO-24 used sc-3x4 nl.v (fbf13f22...), not pnl. STAGE=read takes 6 s.
- `nice` on the docker CLI does not reach the container. To cap an EQY stage during someone else's night run: one `docker run --cpus=1.5 ... nice -n 10 env NATIVE=1 bash tb/eqy/run.sh ...` (fine for read/lemma/fsminv; prove needs run.sh's dk route for make).
- fin-3x4 synthesis recodes 4 FSMs: + soc.gpio_inst.spi_inst.st (log 2180: 00->bit0, 10->bit1, 01->bit2). The SDF corner files have identical min:typ:max triplets; CLOCK_PERIOD 16 ns.
- An SDF GLS full tt_pins run at 16 ns is about 2-3 min (~/regr/rfm/gls-sdf/results-repo.txt).
- 2026-11-07 sandbox formal (probes ~/regr/vc/plannerA/p1,p2): OSS CAD yosys 0.70+286 gives all 14
  run.sh verdict words (csr PROVED at k-ind LENGTH 8; others as recorded), ~3.5 min total. sby:
  abc pdr PASS syscon_gate / FAIL WD16 (1 s); smtbmc bitwuzla prove depth 1 PASS syscon_gate and
  spi_core (4 s) but UNKNOWN on WD16 (base depth too short); abc pdr TIMEOUT >280 s on spi_core.
  OSS CAD bin/* are self-contained wrappers (set PATH themselves); suprove/avy present.
- riscv-formal / RVFI probes (2026-11-07, sandbox, under GL load; planner B VC-5):
  clone pinned c992aa61 at ~/regr/vc/plannerB/riscv-formal. Bare fyracore BMC
  (free mem, full-RAM PMA, functional RF stub): yices depth 40 in 88 s (~linear),
  bitwuzla explodes (step 15 = 87 s, doubling), abc bmc3 depth 40 in 3 s; sby
  `abc bmc3` honours assume (PASS with, FAIL without). Generic `synth` (ABC) gate
  stat differs ~0.1% between two equivalent inputs -> never a zero-area criterion;
  coarse `prep -flatten; opt_clean -purge` stat is deterministic (2063 cells, 1 s).
  equiv_make on prep RTLIL exited 1 under -q (cause unseen; try memory_map first).
  riscv-formal facts: insn check asserts spec_trap==trap (no priv/PMP model) and
  supports RISCV_FORMAL_PMA_MAP(pc only) + MEM_FAULT; ill check = only insn 0;
  liveness/hang get RISCV_FORMAL_FAIRNESS; [depth] "a b c" = reset-cycles trig
  check; genchecks solver option: yices|boolector|bitwuzla|bmc3|btormc.

## sby initial state (review 2026-11-07, verified on the sandbox)
- sby prep runs `formalff -setundef -clk2ff -ff2anyinit -hierarchy`; aiger is written `-zinit`: a flop with no init value gets a free power-up value (`$anyinit`). Check: `grep -E '^ +[0-9]+ +\$anyinit' sby_<n>/model/design_aiger.log`.
- A harness PASSES `setundef -zero -init` runs BEFORE that and pins every such flop to 0 (0 `$anyinit`). WO-31's mem.conf/qspi_strap.conf did this; "pdr refused x bits" does NOT reproduce: `setundef -anyseq;` (no -init) and `setundef -zero;` both run and PROVE under abc pdr.
- Probes: ~/regr/vc/review-f/{tree,tA,tP} (tA = free-init copies, tP = core_inv M2 induction copy).

## WO-38 review (2026-11-07, VC-5, localFiles/verif-close-2026-11-07/vc5/REVIEW.md)
- riscv-formal facts (c992aa61): pc_bwd is vacuous on any in-order NRET=1 core (same-cycle loop is empty
  for ch0; expectation comes only from an earlier retire of N+1). pc_fwd + liveness + unique cover it.
  [depth] "a b": a = checker RESET_CYCLES (genchecks.py:716), b = the single check cycle.
  The reg check uses a free register and order and compares reported values only. ill = insn==0 only.
  bus_* checks exist but need an RVFI_BUS port.
- FyraCore port: rs*_rdata is sampled at EX exit (fyracore.v:1636-1640), so reg_ch0 cannot see a
  transient RF-read fault (RG05). ALTOPS hook takes op/operands from ex_funct3/alu_d1/alu_d2, so a
  muldiv op/operand wiring fault is masked.
- Probe ~/regr/vc/review38 (`reg 1 20`): FC56 FAIL in 55 s; RG05 TIMEOUT at 540 s under load ~5.5/6.
  bmc3 reg on RG05 is slow; do not expect a quick PASS.

## WO-43 review (2026-11-07, VC-10, localFiles/verif-close-2026-11-07/vc10/REVIEW.md)
- qspi_pmod_model setup/hold (c38546d): mask 482-489, chk_rise 518, io_chg 552, CS hold #0.001 at 595.
  Gap: oe drop not hold-checked (566 clears hold_pend); RTL drop = 10.000 ns after last sampled rise (safe).
- Cheap non-vacuity for model timing checks: raise one `parameter real` limit above the measured value
  (python re.subn on a model copy) -> must fail with that device/kind; all 7 killed in ~1 s each.
- ctl_oe is reset-only: qspi_ctrl.v:240/247, wrapper :113 (& run from rst_sync).
- QUIRK: Makefile QSPI_RUNS words carry literal quotes ("+A +B"); `for a in $QR` in bash mangles them.
  Use `eval "set -- $QR"` or run via make. $test$plusargs prefix-matches (+FLASH_CRM" still matches).
- Probe dir ~/regr/vc/review43 (m/<param>/ model copies, b/<param>/ builds).
- tb_uart: ~40 s per seed on the sandbox (iverilog, vvp -N), nice 10. Trace/patch/mutant scratch in
  ~/regr/qs/uart-seed1 (run.sh, mut.py with UA03/UA07/MBI1/MBI2).
- tb_uart: random op 12/13 (divisor-keeping stores) restart brg mid-frame; any model window tied to ticks must move with it (dr_lo, oe_lo, bi_lo, fr_hi_to). Restart = brg<=0 -> tick next cycle (only ever early).
- EQY 4x4 re-baseline (2026-11-21, sandbox ~/acc/eqy4x4: tree = git archive HEAD c0743e4, src == 1f2a473
  + hd's loop-renamed plic.v, hc/ = q4x4-hd src + resolved.json, nl/ = hd nl 757ba9e9; drv.sh/launch.sh
  run tb/eqy/run.sh under the thermal watchdog, HARDEN_DIR=$A/hc). run.sh needs the deferred patch
  (localFiles/wo-4x4/deferred/EQY.txt): memory -nomap; memory_map in gold_common AND the lemma's
  expose.ys (sat cannot import $mem), NCAND from accounting.py EXPECT cand, tie0 = NCAND-5, HARDEN_DIR.
  Gotchas: yosys sat cannot import $_DFF_PN1_ (async2sync first) nor rf_top black boxes (delete t:rf_top);
  sat -prove takes one signal per arg (no {a b c}); lemma_gen positions = index - offset for [N:1] regs
  (plic pend/insvc), read from exposed.il. Timings on a load-30 box: read 33 s, lemma 37 s (k=2),
  fsminv 75 s, prove setup ~4 min (242 partitions).
- 2026-11-21 sandbox batch rule: every heavy command via `~/regr/slot.sh [--big] cmd` (one slot = one core, -j1),
  waits for MemAvailable > 2.5 GB; status ~/regr/slot-status.sh. Never wait/poll INSIDE a slot (queue outside it).
  pgrep -f patterns match your own ssh `bash -c` line: use the [x]yz bracket trick before kill.
- WO-70 bench: tb/tb_adv.v + localFiles/wo-4x4/wo70/run_adv.sh (build / run <name> <prog> "<-D flags>" [plusargs]).
  adv_smc CMODE=0 NITER=1000 needs > 40M cycles (~25 min) -- pass +MAX_CYCLES=150000000 or NITER=200.
  WO-71 (2026-11-21): that note is doubtful -- the WO-70 run had reached its end loop (pc = j . after FINISH);
  NITER=20 CMODE=0 PASSES (1.15M cycles, 84 s, ~14k cycles/s) incl. C3 straddle fault. A1 = NITER=1000-only,
  mailbox stores after SIG1 vanish (s11 suspect), OPEN. Probe = second iverilog top (-s tb_adv -s probe),
  localFiles/wo-4x4/wo71/probe.v; queued chain ~/acc/wo71/chain1.sh (log chain1.log).
  ssh + slot.sh: a local `timeout` killing ssh leaves the remote waiter alive; launch long chains with
  setsid nohup slot.sh ... > log on the sandbox and poll the log.
- EQY 4x4 closed 2026-11-21 (flow f0ca0b2, hd nl 757ba9e9): EQY PASS 251/251, sat k=1 for every partition.
  The first run's 23 FAILs + 30 length-4 OPENs had one cause: EQY cuts every net wired to a black box's
  input pin for ALL its readers; the cache macro's rb_addr = nxt = f_addr[6:2]+1 is shared by synthesis
  with the core's pc+4 (and f_addr[2] = ~nxt[0]), so traces showed nxt[0] == pc[2]. Fix: fsmcut.py
  pin nets via kept $pos (soc.icache.pin_w_ena / pin_rb_addr) + nomatch nxt/word_in/pin_*. Any NEW
  black-box macro needs the same for its combinational pins. Triage recipe for pdr FAILs:
  yosys-witness aiw2yw engine_0/trace.aiw model/design_aiger.ywa t.yw; yosys "read_rtlil
  model/design_prep.il; sim -r t.yw -scope miter -vcd t.vcd" (scripts ~/acc/eqy4x4/tri/). eqy.rc=1 from
  the final summary make (/opt/hostmake/make missing) is harmless. Sandbox: heavy jobs via
  ~/regr/slot.sh --big (children inherit the lock). Mutants NOT yet run on this netlist.
- WO-75 (2026-11-22): tb_adv runs reboot/ctl/irq/smc all PASS on 9e385c0 (~/acc/wo75, drv75.sh ~13 min serial).
  QSPI_LATE (+RD_LATE +QSPI_DELAY=25 +QSPI_HOLD=12) needs +CLK_HALF_PS=5000 in tb_adv (as tb_syscon_soc).
  FyraCore retires an instruction only when IF delivers the next one (EX hands over on the next fetch), so an
  interrupt pending before that is taken on the not-yet-retired instruction (mepc = it). Phase-3 probe template:
  localFiles/wo-4x4/wo75/probe75.v + p3sum.py (per-service W1C/complete/mret/trap timing).
  ssh launch quirk: `cd X && cmd && setsid nohup ... &` backgrounds the whole && list and holds ssh open;
  put the setsid line on its own after `;`.
- 2026-11-22 WO-77 triage uart_linux 0x140 (IIR 0xCC): passive observer as a 2nd iverilog top
  (`-s tb_soc_periph -s uart_trace`, hierarchical refs into soc.uart_inst: rx_push/rd_rbr/iid/cti_cnt/rx_n),
  build+trace kit on sandbox ~/acc/wo77tri/{build.sh,uart_trace.v}. Verdict: test expectation (11 chars vs
  trigger 4: the tail below trigger needs CTI unless drains catch arrivals; 128 B passed by a ~45-clock margin).
- 2026-11-22 sby trace triage: tiny VCD dumper in scratchpad bin/vcd.py (args: vcd, =suffix names). sbmc "FAILED within
  N steps" is the BMC depth, not the CEX step: read `failed assertion ... step k` in sby logfile.txt.
  Sandbox formal steps: copy of ~/dev/memctrl/fjob.sh (steps h:/nv:/qspi) in ~/dev/memtri; launch with
  `timeout 30 ssh -n ... '(SLOT_PRIO=2 SLOT_MEM=2 setsid nohup ~/regr/slot.sh ... > log 2>&1 < /dev/null &)'`
  (without the subshell + -n the ssh call hangs until the job ends).
- 2026-11-24 formal triage kit (sandbox ~/dev/ftri): a scratch sidecar `zz_ftri.conf` (sorted after mem.conf) copies a
  harness under a new name with a longer PDR_TIMEOUT (cp_h SRC DST T) -- no edit of committed confs. Cover reachability
  fast: turn each cover into `assert(!cond)` in a renamed props copy and run pdr (FAIL = reachable + witness depth,
  PASS = provably unreachable); smtbmc covers at 300+ multiclock steps take minutes per step.
  Miter fact: yosys opt_merge merges the two copies' flops whose D/clk are identical (e.g. cap_n <= io_in), so those
  start equal even with free init. run.sh's sby kill = PDR_TIMEOUT (default 1200) + 600 for EVERY sby mode (sbmc too):
  "ERROR no sby status" with "Keyboard interrupt or external termination" in the log = time box.
- 2026-11-27 GL facts: tb_tt_um fail() prints only errors 1-40 (l.274); run_gl.sh's verdict cycle = last "(cycle N)" line, NOT run length.
  pnl `net` = conb_1 LO (declared, 0): mutate_netlist mutants are true stuck-at-0. Local queue (/var/tmp/aos-local/lslot.sh) can hold
  prio-5 jobs >10 min behind other agents; a 4x4 GL iverilog compile alone takes several minutes. Verilator `-I` = `-y` (src only):
  a tb model in tb/ must be listed explicitly.
