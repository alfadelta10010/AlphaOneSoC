#!/usr/bin/env python3
"""Decode the MB_UART mailbox frames (tests/soc/periph.h) from the Arty's USB-UART (or a captured file).

  mbterm.py -p /dev/ttyUSB1 -b 113430 --prog uart_hello [--timeout 20]
  mbterm.py --file capture.bin --prog <name>

Frames: 0x10 code (cue)  0x11 w32 VALUE  0x12 w32 VALUE2  0x13 w32 FINISH. FINISH 0x5555 = pass; (code << 16) | 0x3333
= fail with VALUE2 as the failing value (tests/soc/periph.h). Every other byte is the program's own text and is echoed.
Prints "PASS <prog>" or "FAIL <prog> code=<n> value=<v>".
"""
import os
import argparse, sys, time

PASS_WORD = 0x5555

def decode(buf, prog):
    i, text, vals, v2, fin, cues = 0, bytearray(), [], None, None, []
    while i < len(buf):
        b = buf[i]
        if b == 0x10 and i + 1 < len(buf): cues.append(buf[i + 1]); i += 2
        elif b in (0x11, 0x12, 0x13) and i + 4 < len(buf):
            w = int.from_bytes(buf[i + 1:i + 5], "little"); i += 5
            if b == 0x11: vals.append(w)
            elif b == 0x12: v2 = w
            else: fin = w
        else: text.append(b); i += 1
    return text, vals, v2, fin, cues

def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("-p", "--port", default=os.environ.get("ARTY_TTY", "/dev/ttyUSB1")); ap.add_argument("-b", "--baud", type=int, default=113430)
    ap.add_argument("--file"); ap.add_argument("--prog", default="?"); ap.add_argument("--timeout", type=float, default=30)
    a = ap.parse_args()
    if a.file: buf = open(a.file, "rb").read()
    else:
        import serial
        s = serial.Serial(a.port, a.baud, timeout=0.2); buf = bytearray(); t0 = time.time()
        while time.time() - t0 < a.timeout:
            buf += s.read(4096)
            if b"\x13" in buf and len(buf) > buf.rfind(b"\x13") + 4:
                time.sleep(0.5); buf += s.read(4096); break
    text, vals, v2, fin, cues = decode(bytes(buf), a.prog)
    sys.stdout.write(text.decode("latin1"))
    print("\ncues=%s values=%s" % (cues, ["%08x" % v for v in vals]))
    if fin is None: print("FAIL %s code=none value=no FINISH frame" % a.prog); sys.exit(1)
    if fin & 0xFFFF == PASS_WORD: print("PASS %s" % a.prog)
    else: print("FAIL %s code=%d value=%d" % (a.prog, fin >> 16, v2 if v2 is not None else 0)); sys.exit(1)

if __name__ == "__main__": main()
