---
name: finding-adv-verif-R3-priv-2026-11-26
description: Adversarial verification slice R3 (CSR/trap/irq/PMP/CLINT/PLIC) at ddcd979; RTL clean; mcycle_wr_q claim proven false by run; TOR-after-NAPOT bound proven unobservable; mcounteren hand-over unimplemented
metadata:
  type: project
---

Report: localFiles/wo-4x4/reviews/adv-verif-2026-11-26/R3-privileged.md (2026-11-26, sky26d resubmission window).

**RTL:** no defect in csr.v / pmp.v / clint.v / plic.v / fyracore trap-irq at ddcd979 (src == f75a734 except a qspi_ctrl comment).
Key proofs worth reusing:
- Zicsr visibility rests on EX >= 3 cycles: new insn enters with ex_rf_ok=ex_ph=0; ex_ph sets on the 2nd stall edge; the WB CSR write
  commits at the end of the reader's EX cycle 0; capture / MRET commit / irq_inject only in cycle >= 2.
- TOR lower bound from a NAPOT entry i-1: RTL and Spike mask [9:0]; the literal read value ({p,1FF}) differs only inside page
  pmpaddr(i-1)[29:10], which entry i-1's own NAPOT always covers (napot_match(p,{p[20:1],x}) is always true) and it has priority.
  Probe tb_torlit: 9.8M checks, 0 diffs.
- One PLIC claim per load: soc_bus phase1 lasts 1 clock because uart/gpio ready drop only under their own select.

**Findings:** R3-1 MINOR boot-contract rule 9 mcounteren=0x7 has no implementing code (loader/stub.S); Linux 6.8 head.S never writes it.
R3-2 NIT csr.v:168-174 + CPU ref 2.3 "rdcycle after csrw mcycle reads the written value as Spike": measured 0x201 (zero wait),
0x202 (IMEM_WAIT=3), Spike 0x200. R3-3 NIT CPU ref 7.5 "keeps a carry into the other half" contradicts RTL/CS13/CS26.
R3-4 NIT CPU ref §4 says PLIC "not implemented (faults)".
Carry-overs: C1 Zephyr grain FIXED (cdcbfae) but RESULTS.txt:5 not re-run; C6 partly closed (CoreMark random reset only); D5 fixed.

**Local flow that works:** build core sim with iverilog from the snapshot (13 core files + tb/memory_model.v + tb/tb_rivercore.v),
gcc /tools/rv64-gcc-elf, spike /tools/rv32-isa-sim with run.sh's SPIKE_MEM line. The shared lslot gate queues for minutes.

**How to apply:** don't re-raise the TOR-bound interpretation; any "matches Spike" counter comment needs a run with counting enabled
(cnt_alias freezes CY, so it cannot catch it). See [[patterns-recurring]], [[finding-adv-tip-C-csr-2026-11-25]].
