#!/usr/bin/env python3
"""Program the Arty's QSPI Pmod flash over the USB-UART through rtl/flash_bridge.v.

  flash.py -p /dev/ttyUSB1 image.bin          erase, program, verify, release the SoC
  flash.py --status -p ...                     run monitor counters of the last SoC run ('S' command)
  flash.py --id -p ...                         only read the JEDEC id (expects ef 70 18)
  flash.py --sim image.bin                     drive the bridge bench (sim/tb_bridge.v +STDIN) instead of a port

One 'T' transaction is limited to <= 1024 bytes (the bridge's TX frame is 1 clock longer than the host's at 921600, so a
longer back-to-back burst could overflow its 4-byte echo FIFO); flash.py sends <= 260. The port is opened with DTR/RTS low.
Entry: bytes A5 5A 41 52 54 59 at 921600 baud; the bridge answers 'B'. Then 'T' nh nl data = one SPI
transaction (CS0 low .. high), every byte is echoed with the MISO byte. 'X' releases the SoC.
"""
import argparse, subprocess, sys, time

MAGIC = bytes([0xA5, 0x5A, 0x41, 0x52, 0x54, 0x59])

class Port:
    def __init__(self, dev, baud):
        import serial
        # DTR/RTS low BEFORE open: pyserial asserts DTR on open, and with the Arty's reset jumper fitted DTR drives ck_rst
        self.s = serial.Serial()
        self.s.port, self.s.baudrate, self.s.timeout = dev, baud, 2
        self.s.dtr = False; self.s.rts = False
        self.s.open()
    def write(self, b): self.s.write(b)
    def read(self, n):
        d = self.s.read(n)
        if len(d) != n: raise IOError("timeout: got %d of %d bytes" % (len(d), n))
        return d
    def flush(self): self.s.reset_input_buffer()
    def wait_for(self, ch, timeout=2.0):
        """Read until ch arrives (SoC traffic at 113 kbaud shows up as garbage at 921600) or time out."""
        t0 = time.time()
        while time.time() - t0 < timeout:
            d = self.s.read(1)
            if d == ch: return True
        return False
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
    def flush(self): pass
    def wait_for(self, ch, timeout=2.0): return self.read(1) == ch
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
    ap.add_argument("--capture", metavar="FILE", help="after release, switch to --soc-baud and write the SoC's UART to FILE")
    ap.add_argument("--soc-baud", type=int, default=113430)
    ap.add_argument("--cap-timeout", type=float, default=60)
    ap.add_argument("--cap-until", default="ALL PASS", help="stop capturing at the first line starting with this (or FAILED)")
    ap.add_argument("--status", action="store_true", help="enter the bridge, print the run monitor (counters since the SoC's last reset release), release")
    ap.add_argument("--post-status", action="store_true", help="with --capture: afterwards read the run monitor in the same open")
    ap.add_argument("--sim", metavar="VVP", help="vvp binary of tb_bridge")
    a = ap.parse_args()
    port = SimPort([a.sim, "+STDIN"]) if a.sim else Port(a.port, a.baud)
    port.flush()
    port.write(MAGIC)
    if not port.wait_for(b"B"): sys.exit("bridge did not answer B")
    for c in (b"\xff", b"\x66", b"\x99"):          # leave continuous-read mode, reset the flash
        txn(port, c)
    if a.status:
        port.write(b"S"); d = port.read(92)
        print("run monitor: sck_rises=%d cs0_falls=%d cs1_falls=%d cs2_falls=%d uart_tx_start_edges=%d releases=%d last pins: uio_out=%02x uio_oe=%02x uio_in=%02x uo_out=%02x" % (
            int.from_bytes(d[0:3], "little"), d[3], d[4], d[5], d[6], d[7], d[8], d[9], d[10], d[11]))
        tr = int.from_bytes(d[12:92], "little"); n = 128
        print("first-read trace (sck sd3..sd0 per clock): " + " ".join("%02x" % ((tr >> (5 * i)) & 31) for i in range(n)))
        port.write(b"X"); port.read(1); port.close(); return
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
        if a.capture and not a.sim:
            port.s.baudrate = a.soc_baud
            print("capturing at %d baud (port reports %d)" % (a.soc_baud, port.s.baudrate))
            buf = bytearray(); t0 = time.time(); done = False
            with open(a.capture, "wb") as fo:
                while time.time() - t0 < a.cap_timeout and not done:
                    d = port.s.read(256)
                    if d:
                        buf += d; fo.write(d); fo.flush()
                        for l in buf.decode("latin1").split("\n"):
                            if l.startswith(a.cap_until) or l.startswith("FAILED"): done = True
            if a.post_status:                      # same open (no DTR pulse): enter the bridge again and read the monitor
                port.s.baudrate = a.baud; port.flush(); port.write(MAGIC)
                if port.wait_for(b"B"):
                    port.write(b"S"); d = port.read(92)
                    print("run monitor: sck_rises=%d cs0_falls=%d cs1_falls=%d cs2_falls=%d uart_tx_start_edges=%d releases=%d last pins: uio_out=%02x uio_oe=%02x uio_in=%02x uo_out=%02x" % (
                        int.from_bytes(d[0:3], "little"), d[3], d[4], d[5], d[6], d[7], d[8], d[9], d[10], d[11]))
                    tr = int.from_bytes(d[12:92], "little"); n = 128
                    print("first-read trace (sck sd3..sd0 per clock): " + " ".join("%02x" % ((tr >> (5 * i)) & 31) for i in range(n)))
                    port.write(b"X"); port.read(1)
                else: print("no bridge answer after the capture")
            print("capture %s after %.1f s, %d bytes" % ("complete" if done else "TIMEOUT", time.time() - t0, len(buf)))
    port.close()

if __name__ == "__main__": main()
