---
name: finding-adv-verif-R2-decode-2026-11-26
description: 11-26 adversarial slice R2 (decode/execute/muldiv at ddcd979) -- no RTL defect; whole-core yosys SAT harness recipe; PXS3 root cause + killing probe
metadata:
  type: project
---

Report: localFiles/wo-4x4/reviews/adv-verif-2026-11-26/R2-decode-execute.md. The scope files are unchanged since f75a734.

**Verdict:** no RTL defect. MINOR 2 (verification gaps), NIT 3. Known A5/A6 are still true.

Proven by run:
- RVC: all 49,152 halfwords against an own spec-table reference that decodes the DUT expansion back. 28,823 legal, 0 fails; rf_fields 0 fails.
- Whole-fyracore yosys SAT with every flop free (all states): exact illegal set for every 32-bit word, modulo csr_addr_valid; SYSTEM recognisers; controller semantics; ALU, shifter, SLT and branch through the real wiring; M operands; store data; CSR new value; `muldiv_want -> !flush`; `ex_trap == ex_trap_iter` for M ops.
- 1-induction: `pc == ifex_pc + 2/4` (link), bubble = NOP, `ifex_c_illegal -> ifex_compressed`.
- muldiv: 488,344 ops on the real RTL, 0 fails. Latency: MUL 17, MULHU/MULHSU with b31 18, DIVU max 34, DIV max 36, min 9.

**R2-1, the PXS3 survivor root cause.** muldiv_start's `!ex_ifetch_hi_phase` only matters for a straddling M op whose UPPER half is PMP-denied. For an aligned op the lo phase is c0, where ex_rf_ok=0. A probe (MUL at page end -2, U-mode, next page R-only) kills PXS3 via FC49b and passes on the RTL 6/6.

**Why:** these whole-core SAT checks are cheap (~1 min) and exhaustive, so reuse them instead of re-deriving decode by hand.

**How to apply:** the harness recipe is `proc -norom; memory_map; flatten; async2sync; dffunmap; delete t:rf_top; sat -seq 1 -prove p 1`. Include the props via `` `include `` before fyracore's last endmodule. Always add a p_sanity control property that must FAIL. Expect unreachable-state CEXs and strengthen the antecedent with an inductive lemma. Related: [[finding-adv-tip-A-core-2026-11-25]], [[patterns-recurring]].
