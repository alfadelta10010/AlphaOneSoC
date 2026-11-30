#!/usr/bin/env python3
"""cmpbench.py SIMLOG BOARDTXT: compare a program's UART output, board vs the Verilator log (cut at FINISH-PROBE).
Prints 'IDENTICAL' or every differing line (sim line, board line); exit 1 on any difference."""
import sys, re, difflib
def clean(t):
    t = t.replace("\r", "")
    return t.split("\n")
sim = open(sys.argv[1], errors="replace").read()
i = sim.find("AlphaOne loader"); sim = sim[i:]
j = sim.find("FINISH-PROBE"); sim = sim[:j] if j >= 0 else sim
brd = open(sys.argv[2], "rb").read().decode("latin1")
i = brd.find("AlphaOne loader"); brd = brd[i:] if i >= 0 else brd
s, b = clean(sim.rstrip("\n")), clean(brd.rstrip("\n"))
d = [l for l in difflib.unified_diff(s, b, "sim", "board", lineterm="", n=0) if not l.startswith(("---", "+++", "@@"))]
print("IDENTICAL" if not d else "\n".join(d)); sys.exit(1 if d else 0)
