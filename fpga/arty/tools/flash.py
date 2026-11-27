#!/usr/bin/env python3
"""Program the Arty's QSPI Pmod flash over the USB-UART through rtl/flash_bridge.v.

  flash.py -p /dev/ttyUSB1 image.bin          erase, program, verify, release the SoC
  flash.py --id -p ...                         only read the JEDEC id (expects ef 70 18)
  flash.py --sim image.bin                     drive the bridge bench (sim/tb_bridge.v +STDIN) instead of a port

Entry: bytes A5 5A 41 52 54 59 at 921600 baud; the bridge answers 'B'. Then 'T' nh nl data = one SPI
transaction (CS0 low .. high), every byte is echoed with the MISO byte. 'X' releases the SoC.
"""
import argparse, subprocess, sys, time

MAGIC = bytes([0xA5, 0x5A, 0x41, 0x52, 0x54, 0x59])

class Port:
    def __init__(self, dev, baud):
        import serial
        self.s = serial.Serial(dev, baud, timeout=2)
    def write(self, b): self.s.write(b)
    def read(self, n):
        d = self.s.read(n)
        if len(d) != n: raise IOError("timeout: got %d of %d bytes" % (len(d), n))
        return d
    def close(self): self.s.close()

class SimPort:
    """The bench's stdin protocol (see sim/tb_bridge.v)."""
    def __init__(self, cmd):
        self.p = subprocess.Popen(cmd, stdin=subprocess.PIPE, stdout=subprocess.PIPE, text=True, bufsize=1)
        self.pending = 0
    def write(self, b):
        for i in range(0, len(b), 64):
            c = b[i:i+64]
            self.p.stdin.write("TX %d %s\n" % (len(c), " ".join("%02x" % x for x in c)))
        self.p.stdin.flush()
    def read(self, n):
        self.p.stdin.write("RX %d\n" % n); self.p.stdin.flush()
        while True:
            l = self.p.stdout.readline()
            if not l: raise IOError("bench ended")
            if l.startswith("R"): return bytes(int(x, 16) for x in l.split()[1:])
    def close(self):
        self.p.stdin.write("QUIT\n"); self.p.stdin.flush(); print(self.p.stdout.read().strip().splitlines()[-1:])

def txn(port, data):
    n = len(data)
    port.write(b"T" + bytes([n >> 8, n & 255]) + data)
    return port.read(n)

def wait_idle(port):
    for _ in range(100000):
        if not txn(port, b"\x05\x00")[1] & 1: return
    raise IOError("flash stays busy")

def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("image", nargs="?")
    ap.add_argument("-p", "--port", default="/dev/ttyUSB1")
    ap.add_argument("--baud", type=int, default=921600)
    ap.add_argument("--id", action="store_true")
    ap.add_argument("--no-verify", action="store_true")
    ap.add_argument("--no-release", action="store_true")
    ap.add_argument("--sim", metavar="VVP", help="vvp binary of tb_bridge")
    a = ap.parse_args()
    port = SimPort([a.sim, "+STDIN"]) if a.sim else Port(a.port, a.baud)
    port.write(MAGIC)
    if port.read(1) != b"B": sys.exit("bridge did not answer B")
    jid = txn(port, b"\x9f\x00\x00\x00")[1:]
    print("JEDEC id: " + " ".join("%02x" % x for x in jid))
    if jid != bytes([0xEF, 0x70, 0x18]): sys.exit("unexpected JEDEC id (want ef 70 18)")
    if a.id:
        port.write(b"X"); port.read(1); port.close(); return
    img = open(a.image, "rb").read()
    t0 = time.time()
    for sec in range(0, len(img), 4096):
        txn(port, b"\x06"); txn(port, bytes([0x20, sec >> 16, (sec >> 8) & 255, sec & 255])); wait_idle(port)
    for off in range(0, len(img), 256):
        pg = img[off:off + 256]
        txn(port, b"\x06"); txn(port, bytes([0x02, off >> 16, (off >> 8) & 255, off & 255]) + pg); wait_idle(port)
    print("programmed %d bytes in %.1f s" % (len(img), time.time() - t0))
    if not a.no_verify:
        for off in range(0, len(img), 256):
            pg = img[off:off + 256]
            got = txn(port, bytes([0x03, off >> 16, (off >> 8) & 255, off & 255]) + bytes(len(pg)))[4:]
            if got != pg: sys.exit("VERIFY FAIL at 0x%06x" % off)
        print("verify OK")
    if not a.no_release:
        port.write(b"X"); port.read(1)
        print("SoC released")
    port.close()

if __name__ == "__main__": main()
