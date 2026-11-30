---
name: finding_adv_verif_R4_mempath_2026-11-26
description: 11-26 adversarial verification slice R4 (cache/mem_ctrl/qspi_ctrl/soc_bus @ddcd979): RTL clean; partial-tag alias mutants invisible to repo unit benches; scratch benches that settle FENCE.I-only coherence, M-A5, B1 and integrated PBURST stress
metadata:
  type: project
---

Report: localFiles/wo-4x4/reviews/adv-verif-2026-11-26/R4-memory-path.md. RTL in scope = f75a734 functionally (73029ce comment only).

**Settled by run (reuse, don't redo):**
- FENCE.I alone restores coherence with the snoop tied off. tb_cache copy, store -> FENCE.I with no fetch outstanding.
  Base: 0 mismatches over 4 seeds. Mutants: no-dead-on-flush and flush-ignored are killed. Flush-before-word_in survives
  random stimulus but is killed by a biased run (stores into the filling sector, flush on the last fill word's edge).
- M-A5 (m_burst -> m_req, aligned, 0x80 window) holds combinationally in every state: yosys `sat -seq 1`.
- The B1 ghost per-sector tag lemma is 1-inductive with no env assumption (yosys tempinduct).
- soc_bus decode: 200k addresses against the documented map, 0 mismatches.
- tb_r4_mempath = cache + mem_ctrl + qspi + Pmod model at T = 19 ns with EN/PBURST/STREAM/DDR toggles and DF_N = 4:
  6 configurations, 3.0 M clocks, 0 errors. The measured PSRAM CE# max is EXACTLY 97 T (rd_late 0), 101 T (rd_late 1)
  and 40 T (cache off, or STREAM = 0 with PBURST set) = the documented and proved numbers. Its source is in the report
  appendix (the build dir was deleted).
- yosys gotcha: `sat` with no `-seq` errors on $dff ("No SAT model for async FF"). `-show-inputs` takes no argument
  (a following word becomes the selection, "empty selection"). `-q` hides SUCCESS.

**Verification gap found (MINOR):** a tag compare that drops addr[31] (flash/PSRAM alias) or addr[23] (PSRAM A/B alias)
survives tb_cache, because its pools are 6 consecutive random tags per chip. cache_props cannot see it either: f_addr and
d_addr are pinned to tb's chip and tags T/T+1. No C-mutant covers partial-tag drops.

**How to apply:** don't re-derive the items above. On a cache/tag change, rerun the alias mutants against a bench whose
pools overlap in addr[23:8] across chips. Related: [[finding_adv_tip_cache_2026-11-25]] (B1/B2 now discharged by run,
B3 river_core still open, B6/B7/B8 NITs still in text).
