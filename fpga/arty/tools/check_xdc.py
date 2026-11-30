#!/usr/bin/env python3
"""Check arty.xdc against Digilent's physical Pmod pin lists (Arty-A7-100 master XDC,
https://raw.githubusercontent.com/Digilent/digilent-xdc/master/Arty-A7-100-Master.xdc), in Pmod pin order
(pins 1-4, 7-10). Asserts ja (ui_in) -> physical JA, jb (uio, the QSPI Pmod) -> physical JB, jc (uo_out) -> physical JC.
usage: check_xdc.py [arty.xdc]"""
import re, sys
PHYS = {
    "JA": "G13 B11 A11 D12 D13 B18 A18 K16".split(),
    "JB": "E15 E16 D15 C15 J17 J18 K15 J15".split(),
    "JC": "U12 V12 V10 V11 U14 V14 T13 U13".split(),
}
WANT = {"ja": "JA", "jb": "JB", "jc": "JC"}
path = sys.argv[1] if len(sys.argv) > 1 else __file__.rsplit("/tools/", 1)[0] + "/arty.xdc"
pins = {}
for l in open(path):
    m = re.match(r"\s*set_property\s+-dict\s*\{\s*PACKAGE_PIN\s+(\w+).*get_ports\s*\{\s*(\w+)\[(\d+)\]", l)
    if m: pins[(m.group(2), int(m.group(3)))] = m.group(1)
bad = 0
for port, hdr in WANT.items():
    got = [pins.get((port, i)) for i in range(8)]
    if got != PHYS[hdr]:
        bad += 1
        print("FAIL port %s should be on physical %s %s but is on %s" % (port, hdr, " ".join(PHYS[hdr]), " ".join(map(str, got))))
    else:
        print("ok   %s -> %s" % (port, hdr))
sys.exit(1 if bad else 0)
