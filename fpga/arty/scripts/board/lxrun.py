#!/usr/bin/env python3
"""Linux on the Arty: flash the image over the bridge, release, capture the boot, type a script, optional soak.

  lxrun.py [--image flash.bin | --no-flash] --log out.txt [--cmds FILE] [--soak-cmd 'sh line' --soak-secs N]
Everything happens in ONE open of the port (reopening pulses DTR = ck_rst with the reset jumper fitted).
FILE: one command per line, typed char by char (each char waits for its echo), then waits for the '/ # ' prompt.
Run the board under the board lock ($ARTY_LOCK, scripts/env.sh), after openFPGALoader <bit>.
"""
import argparse, os, sys, time
sys.path.insert(0, os.path.join(os.path.dirname(os.path.abspath(__file__)), "..", "..", "tools"))
import flash

class Con:
    def __init__(self, port, log):
        self.p = port; self.buf = bytearray(); self.t0 = time.time(); self.f = open(log, "wb")
    def pump(self, timeout=0.2):
        self.p.s.timeout = timeout
        d = self.p.s.read(4096)
        if d: self.buf += d; self.f.write(d); self.f.flush()
        return d
    def expect(self, text, timeout):
        t = text.encode(); end = time.time() + timeout
        while time.time() < end:
            i = self.buf.find(t)
            if i >= 0: del self.buf[:i + len(t)]; return True
            self.pump()
        return False
    def type(self, line, per_char=10):
        for ch in line:
            b = ch.encode(); self.buf.clear(); self.p.s.write(b)
            if not self.expect(ch, 10): return False
        self.p.s.write(b"\r"); return True
    def run(self, line, timeout=120, prompt="/ # "):
        if not self.type(line): return False
        return self.expect(prompt, timeout)

def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--image"); ap.add_argument("--no-flash", action="store_true")
    ap.add_argument("--no-verify", action="store_true")
    ap.add_argument("-p", "--port", default=os.environ.get("ARTY_TTY", "/dev/ttyUSB1")); ap.add_argument("--log", required=True)
    ap.add_argument("--soc-baud", type=int, default=113430)
    ap.add_argument("--cmds"); ap.add_argument("--boot-timeout", type=float, default=120)
    ap.add_argument("--tail-secs", type=float, default=0, help="keep capturing this long after the last command")
    ap.add_argument("--soak-cmd"); ap.add_argument("--soak-secs", type=float, default=0)
    ap.add_argument("--hang-secs", type=float, default=300, help="soak: no output for this long = hang")
    a = ap.parse_args()
    port = flash.Port(a.port, 921600); port.flush(); port.write(flash.MAGIC)
    if not port.wait_for(b"B"): sys.exit("bridge did not answer B")
    for c in (b"\xff", b"\x66", b"\x99"): flash.txn(port, c)
    jid = flash.txn(port, b"\x9f\x00\x00\x00")[1:]
    if jid != bytes([0xEF, 0x70, 0x18]): sys.exit("bad JEDEC id")
    if not a.no_flash:
        img = open(a.image, "rb").read(); flash.program(port, img, not a.no_verify)
    port.write(b"X"); port.read(1); print("SoC released", flush=True)
    port.s.baudrate = a.soc_baud; port.flush()
    con = Con(port, a.log); t0 = time.time()
    if not con.expect("/ # ", a.boot_timeout): print("BOOT TIMEOUT (no prompt) after %.1f s" % (time.time() - t0)); sys.exit(2)
    print("shell prompt after %.1f s" % (time.time() - t0), flush=True)
    for l in (open(a.cmds).read().splitlines() if a.cmds else []):
        if not l.strip() or l.startswith('#'): continue
        ok = con.run(l)
        print("cmd %r %s" % (l, "ok" if ok else "TIMEOUT"), flush=True)
        if not ok: sys.exit(3)
    if a.soak_cmd:
        ts = time.time(); last = ts; con.type(a.soak_cmd); n = 0
        while time.time() - ts < a.soak_secs:
            d = con.pump(1.0)
            if d: last = time.time()
            elif time.time() - last > a.hang_secs: print("SOAK HANG: no output for %.0f s at %.0f s" % (a.hang_secs, time.time() - ts)); sys.exit(4)
        print("soak %.0f s done, console alive (last output %.0f s ago)" % (time.time() - ts, time.time() - last), flush=True)
        con.p.s.write(b"\x03")                 # ^C ends the loop
        con.pump(2)
        con.run("echo soak-end-ok", 30)
    te = time.time() + a.tail_secs
    while time.time() < te: con.pump(1.0)
    print("LXRUN DONE")
    port.close()
if __name__ == "__main__": main()
