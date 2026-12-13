#!/usr/bin/env python3
"""Interactive Linux console on the Arty for remote use: boot (flash or --no-flash) as lxrun.py, then type every
line appended to --cmdfile (one command per line; a line "^C" sends Ctrl-C, "&QUIT" ends), logging everything.
Each typed command waits for the '/ # ' prompt up to --cmd-timeout s; a timeout does not end the session.
Run under the board lock ($ARTY_LOCK, scripts/env.sh) after openFPGALoader <bit>. Usage:
  lxcon.py [--image flash.bin | --no-flash] --log out.txt --cmdfile cmds.txt [--secs N]
"""
import argparse, os, sys, time
HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, HERE)
sys.path.insert(0, os.path.join(HERE, "..", "..", "tools"))
import flash
from lxrun import Con


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--image"); ap.add_argument("--no-flash", action="store_true")
    ap.add_argument("-p", "--port", default=os.environ.get("ARTY_TTY", "/dev/ttyUSB1"))
    ap.add_argument("--log", required=True); ap.add_argument("--cmdfile", required=True)
    ap.add_argument("--soc-baud", type=int, default=113430)
    ap.add_argument("--boot-timeout", type=float, default=400)
    ap.add_argument("--cmd-timeout", type=float, default=60)
    ap.add_argument("--secs", type=float, default=1800)
    a = ap.parse_args()
    port = flash.Port(a.port, 921600); port.flush(); port.write(flash.MAGIC)
    if not port.wait_for(b"B"): sys.exit("bridge did not answer B")
    for c in (b"\xff", b"\x66", b"\x99"): flash.txn(port, c)
    if flash.txn(port, b"\x9f\x00\x00\x00")[1:] != bytes([0xEF, 0x70, 0x18]): sys.exit("bad JEDEC id")
    if not a.no_flash:
        flash.program(port, open(a.image, "rb").read(), False)
    port.write(b"X"); port.read(1); print("SoC released", flush=True)
    port.s.baudrate = a.soc_baud; port.flush()
    con = Con(port, a.log); t0 = time.time()
    if not con.expect("/ # ", a.boot_timeout): print("BOOT TIMEOUT"); sys.exit(2)
    print("PROMPT after %.1f s" % (time.time() - t0), flush=True)
    done = 0; end = time.time() + a.secs
    open(a.cmdfile, "a").close()
    while time.time() < end:
        lines = open(a.cmdfile).read().splitlines()
        if len(lines) > done:
            for l in lines[done:]:
                done += 1
                if l == "&QUIT":
                    print("QUIT"); port.close(); return
                if l == "^C":
                    con.p.s.write(b"\x03"); con.expect("/ # ", 10); continue
                ok = con.run(l, a.cmd_timeout)
                print("cmd %r %s" % (l, "ok" if ok else "TIMEOUT"), flush=True)
        else:
            con.pump(0.5)
    print("SECS END"); port.close()


if __name__ == "__main__":
    main()
