#!/usr/bin/env python3
"""Run several flash images on the Arty in ONE port open and capture each one's UART output.

  benchrun.py --out DIR [--idle 3] [--timeout 120] name=flash.bin [name=flash.bin ...]
Per image: enter the bridge (the magic works while the SoC runs), program + CRC-verify, release, capture at 113,430 baud until the
output has been silent for --idle seconds (programs end in a FINISH store) or --timeout, write DIR/<name>.txt.
Board rules (WO-A2): hold the board lock ($ARTY_LOCK, scripts/env.sh), program the bitstream first, <= 30 min per hold.
"""
import argparse, os, sys, time
sys.path.insert(0, os.path.join(os.path.dirname(os.path.abspath(__file__)), "..", "..", "tools"))
import flash

def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--out", required=True); ap.add_argument("-p", "--port", default=os.environ.get("ARTY_TTY", "/dev/ttyUSB1"))
    ap.add_argument("--idle", type=float, default=3); ap.add_argument("--timeout", type=float, default=120)
    ap.add_argument("--soc-baud", type=int, default=113430)
    ap.add_argument("jobs", nargs="+")
    a = ap.parse_args(); os.makedirs(a.out, exist_ok=True)
    port = flash.Port(a.port, 921600)
    for j in a.jobs:
        name, path = j.split("=", 1)
        port.s.baudrate = 921600; port.flush(); port.write(flash.MAGIC)
        if not port.wait_for(b"B", 5): print("%s: bridge did not answer B" % name); continue
        for c in (b"\xff", b"\x66", b"\x99"): flash.txn(port, c)
        if flash.txn(port, b"\x9f\x00\x00\x00")[1:] != bytes([0xEF, 0x70, 0x18]): print("%s: bad JEDEC" % name); continue
        img = open(path, "rb").read(); flash.program(port, img, True)
        port.write(b"X"); port.read(1)
        port.s.baudrate = a.soc_baud; port.flush()
        buf = bytearray(); t0 = last = time.time(); port.s.timeout = 0.5
        while time.time() - t0 < a.timeout:
            d = port.s.read(4096)
            if d: buf += d; last = time.time()
            elif buf and time.time() - last > a.idle: break
        open(os.path.join(a.out, name + ".txt"), "wb").write(buf)
        print("%s: %d bytes in %.1f s, %s" % (name, len(buf), last - t0, "idle end" if time.time() - t0 < a.timeout else "TIMEOUT"), flush=True)
    port.close()
if __name__ == "__main__": main()
