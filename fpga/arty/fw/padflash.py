#!/usr/bin/env python3
"""padflash.py in out LEN: pad a flash image to LEN bytes with xorshift32 data (memsoak CRCs the whole LEN bytes through the XIP window)."""
import sys
d = bytearray(open(sys.argv[1], "rb").read()); n = int(sys.argv[3], 0); x = 0x1234567
while len(d) < n:
    x ^= (x << 13) & 0xFFFFFFFF; x ^= x >> 17; x ^= (x << 5) & 0xFFFFFFFF; d += x.to_bytes(4, "little")
open(sys.argv[2], "wb").write(d[:n])
