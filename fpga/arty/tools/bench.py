#!/usr/bin/env python3
"""Host side of tb/tb_tt_um.v's cue handler for the Arty (WO-A2 C2). Needs a bitstream built with BENCH=1 (rtl/bench_actor.v).

  bench.py run <prog> -p /dev/ttyUSB1 --fw <dir with <prog>.bin>      flash, configure the actor, release, wait, read back, verify
  bench.py dump-cfg <prog>                                         the actor's register writes (for sim/tb_bench.v +CFG=)
  bench.py check-sim <prog> <tb_bench output>                      the same verification on a tb_bench.v run
  bench.py list

The cue handler is in the actor (a cue must be answered within MB_CUE_WAIT = 3000 clocks); this script programs its table, lets
the SoC run, then enters the bridge again (the SoC is held in reset by that; the actor keeps its log) and reads the log, the
mailbox frames the actor decoded, the hold-window counters and the SSD1331 byte list, and checks what tb_tt_um.v checks.
Programs: build with scripts/bench/build_fw.sh (the pins bench's MB_DIV, not the Arty's 29: the actor decodes frames at any baud).
"""
import argparse, os, struct, sys, time

MAGIC = bytes([0xA5, 0x5A, 0x41, 0x52, 0x54, 0x59])
# register map (rtl/bench_actor.v)
R_CTRL, R_FEFV, R_BITCLK, R_TXCFG, R_GPHALF, R_GPFRAME, R_PADW, R_GPEN, R_RSTN, R_GPHALF1, R_PRN = 0, 1, 2, 3, 4, 5, 6, 7, 8, 9, 10
R_CUEN, R_LASTVAL, R_TS, R_HOLDS, R_STAT, R_TX, R_PINS, R_OLEDN, R_LOGSEL, R_LOGDATA, R_OLEDSEL, R_OLEDDATA, R_ID = \
    0x10, 0x11, 0x12, 0x13, 0x14, 0x15, 0x16, 0x17, 0x18, 0x19, 0x1A, 0x1B, 0x1C
R_NVALS, R_V2, R_FIN, R_FLAGS, R_NTEXT, R_VSEL, R_VAL, R_TSEL, R_TEXT, R_HN = 0x20, 0x21, 0x22, 0x23, 0x24, 0x25, 0x26, 0x27, 0x28, 0x29
R_HTS, R_M6, R_M7, R_TABLE = 0x30, 0xC0, 0xD0, 0x40
ACTOR_ID = 0xBE7C0003
LOG_WORDS = 24
NAMES = "n_per per_ok n_pulse hi_ok n_hi pmin pmax hmin hmax".split()

# ---------------------------------------------------------------- the cue table
def E(fe_set=0, fe_clr=0, fv_set=0, fv_clr=0, tx=0, txn=0, pad=None, gp_on=False, gp_off=False, oneshot=False,
      arm_hold=None, arm_po=False, rst_now=False, eh6=0, ep6=0, eh7=0, ep7=0):
    """One table entry = 7 words: tA tB tC eh6 ep6 eh7 ep7 (see the header of bench_actor.v)."""
    a = (fe_set << 24) | (fe_clr << 16) | (fv_set << 8) | fv_clr
    b = tx | (txn << 8) | ((pad is not None) << 16) | (gp_on << 17) | (gp_off << 18) | (oneshot << 19) | \
        ((arm_hold is not None) << 20) | (arm_po << 21) | (rst_now << 22) | ((arm_hold or 0) << 24)
    return [a, b, pad or 0, eh6, ep6, eh7, ep7]

def padword(p0=None, p1=None):
    """{present1, present0, pad1[11:0], pad0[11:0]}; None = absent."""
    return ((p1 is not None) << 25) | ((p0 is not None) << 24) | ((p1 or 0) << 12) | (p0 or 0)

TX_BYTE, TX_VAL, TX_ACUE, TX_PAT = 1, 2, 3, 4
F7, ALL_BUT_UART = 0xF7, 0xF7

class Prog:
    def __init__(self, name, bitclk, entries, cues, wait=3.0, cts=False, gp_start=False, **kw):
        self.name, self.bitclk, self.entries, self.cues, self.wait, self.cts, self.gp_start = name, bitclk, entries, cues, wait, cts, gp_start
        self.kw = kw

PROGS = {}
def prog(*a, **k):
    p = Prog(*a, **k); PROGS[p.name] = p; return p

# bitclk = 16 * the program's UART divisor (MB_DIV; 34 for the reset-divisor programs)
prog("gpio_irq", 16, [E(fe_set=0x80, fv_set=0x80), E(fe_set=0x04, fv_set=0x04), E(fe_set=0x01, fv_set=0x01),
                       E(fe_set=0x10, fv_set=0x10), E(fv_clr=0x04)], [1, 2, 3, 4, 5], wait=3)
prog("syscon_strap", 16, [E(fe_set=0x01, fv_set=0x01)], [0x52], wait=3, vals=[0], re=1, cut=0, po=1)
prog("syscon_pinreset", 16, [E(arm_hold=0x80), E(), E(arm_hold=0x40)], [0x54, 0x55, 0x57], wait=3, re=1, cut=2, po=1)
prog("syscon_poweroff", 16, [E(arm_po=True)], [0x53], wait=3, re=0, cut=0, po=2)
prog("reboot_dirty", 16, [E(fe_set=0x80, fv_set=0x80, tx=TX_PAT, txn=3, pad=padword(0xA5A), oneshot=True), E()], [1, 2], wait=3, re=1, text=b"\xff")
prog("pinmux", 16, [E(tx=TX_PAT, txn=64), E(), E(), E(), E(), E(eh7=0x4001, ep7=0x10000), E()], [1, 8, 2, 3, 4, 6, 7], wait=4, cts=True)
prog("pwm_linux", 16, [E(eh6=0x4001, ep6=0x10000), E(eh6=0x8002, ep6=0x20000), E(eh6=0x20004, ep6=0x40000), E()], [1, 2, 3, 4], wait=4)
AUD = [758433, 568177, 189609, 142045, 126549, 119445, 106413, 94803, 89483, 79721, 71023]
prog("audio", 16, [E(ep7=AUD[i], eh6=(1 if i == 3 else 0), ep6=(142045 if i == 3 else 0)) for i in range(11)] + [E()],
     list(range(1, 13)), wait=8)
GP = [padword(0x123), padword(0x123, 0x456), padword(None, 0x456) | 0x123, padword(0x0AA)]
prog("gamepad", 16, [E(pad=GP[0]), E(pad=GP[1]), E(pad=GP[2]), E(pad=GP[3])], [1, 2, 3, 4], wait=6, gp_start=True)
prog("irq_stall", 64, [E(tx=TX_ACUE) for _ in range(9)], [4] * 9, wait=6)
prog("periph_access", 544, [E(tx=TX_VAL), E(tx=TX_VAL), E(), E(), E(), E(fe_set=0xF7, fv_set=0xA4, fv_clr=0x53),
                            E(), E(), E(), E(), E(), E()],
     [0x10, 0x10, 0x20, 0x20, 0x20, 0x21, 0x20, 0x20, 0x20, 0x20, 0x30, 0x20], wait=6, text=b"ABq")
prog("sd_cs", 16, [E(), E(), E(), E()], [1, 2, 3, 4], wait=3)

# ---------------------------------------------------------------- bridge access
class Link:
    def __init__(self, dev, baud=921600):
        import serial
        self.s = serial.Serial(); self.s.port, self.s.baudrate, self.s.timeout = dev, baud, 3
        self.s.dtr = False; self.s.rts = False; self.s.open()
        try: self.s.set_low_latency_mode(True)
        except Exception: pass
    def read(self, n):
        d = self.s.read(n)
        if len(d) != n: raise IOError("timeout: got %d of %d bytes" % (len(d), n))
        return d
    def enter(self):
        self.s.reset_input_buffer(); self.s.write(MAGIC)
        t0 = time.time()
        while time.time() - t0 < 3:
            if self.s.read(1) == b"B": return
        raise IOError("the bridge did not answer B")
    def release(self):
        self.s.write(b"X"); r = self.read(1)
        if r != b"x": raise IOError("X answered %r" % r)
    def txn(self, data):
        self.s.write(b"T" + bytes([len(data) >> 8, len(data) & 255]) + data); return self.read(len(data))
    def batch(self, ops):
        """ops: ('w', addr, val) | ('r', addr); returns the read values in order. The bridge has no RX buffer: a read must finish
        (4 reply bytes) before the next command byte arrives, so every 'r' ends a segment: its writes and the read go out together,
        the answers are read, then the next segment starts. (Writes alone pipeline: the bridge answers 'w' faster than bytes arrive.)"""
        res, buf, nw = [], bytearray(), 0
        def send(need):
            self.s.write(bytes(buf)); return self.read(need)
        for o in ops:
            if o[0] == "w":
                buf += b"W" + bytes([o[1]]) + struct.pack("<I", o[2] & 0xFFFFFFFF); nw += 1
                if nw == 32:
                    d = send(nw)
                    if d != b"w" * nw: raise IOError("W answers %r" % d)
                    buf, nw = bytearray(), 0
            else:
                buf += b"R" + bytes([o[1]]); d = send(nw + 4)
                if d[:nw] != b"w" * nw: raise IOError("W answers %r" % d[:nw])
                res.append(struct.unpack("<I", d[nw:nw + 4])[0]); buf, nw = bytearray(), 0
        if nw:
            d = send(nw)
            if d != b"w" * nw: raise IOError("W answers %r" % d)
        return res
    def rd(self, addr): return self.batch([("r", addr)])[0]

def wait_idle(link):
    for _ in range(100000):
        if not link.txn(b"\x05\x00")[-1] & 1: return
    raise IOError("flash stays busy")

def flash_image(link, img):
    for c in (b"\xff", b"\x66", b"\x99"): link.txn(c)
    for blk in range((len(img) + 65535) // 65536):
        link.txn(b"\x06"); link.txn(bytes([0xD8, blk, 0, 0])); wait_idle(link)
    for off in range(0, len(img), 256):
        link.txn(b"\x06"); link.txn(bytes([0x02, (off >> 16) & 255, (off >> 8) & 255, off & 255]) + img[off:off + 256]); wait_idle(link)
    for off in range(0, len(img), 1020):
        n = min(1020, len(img) - off)
        got = link.txn(bytes([0x03, (off >> 16) & 255, (off >> 8) & 255, off & 255]) + bytes(n))[4:]
        if got != img[off:off + n]: raise IOError("flash verify failed at 0x%x" % off)

# ---------------------------------------------------------------- configuration
def cfg_ops(p):
    ops = [("w", R_CTRL, 1), ("w", R_BITCLK, p.bitclk), ("w", R_TXCFG, 0x100 if p.cts else 0), ("w", R_PRN, 2)]
    for k in range(16):
        e = p.entries[k] if k < len(p.entries) else E()
        for j, w in enumerate(e): ops.append(("w", R_TABLE + 8 * k + j, w))
    if p.gp_start: ops += [("w", R_PADW, 0), ("w", R_GPEN, 1)]     # the gamepad model runs from the start, no pad present
    return ops

# ---------------------------------------------------------------- read back
def readback(link, p):
    r = {}
    (r["id"], r["cue_n"], r["last_val"], r["ts"], r["holds"], r["stat"], r["tx"], r["pins"], r["oled_n"], r["nvals"], r["v2"], r["fin"],
     r["flags"], r["ntext"], r["hn"]) = link.batch([("r", a) for a in (R_ID, R_CUEN, R_LASTVAL, R_TS, R_HOLDS, R_STAT, R_TX, R_PINS, R_OLEDN,
                                                                      R_NVALS, R_V2, R_FIN, R_FLAGS, R_NTEXT, R_HN)])
    ops = []
    for k in range(min(r["cue_n"], 16)):
        for w in range(LOG_WORDS): ops += [("w", R_LOGSEL, (k << 5) | w), ("r", R_LOGDATA)]
    got = [x for x in link.batch(ops)] if ops else []
    r["log"] = [got[k * LOG_WORDS:(k + 1) * LOG_WORDS] for k in range(min(r["cue_n"], 16))]
    ops = []
    for i in range(min(r["nvals"], 32)): ops += [("w", R_VSEL, i), ("r", R_VAL)]
    r["vals"] = link.batch(ops) if ops else []
    ops = []
    for i in range((min(r["ntext"], 128) + 3) // 4): ops += [("w", R_TSEL, i), ("r", R_TEXT)]
    t = b"".join(struct.pack("<I", x) for x in (link.batch(ops) if ops else []))
    r["text"] = t[:min(r["ntext"], 128)]
    ops = []
    for i in range(min(r["oled_n"], 128)): ops += [("w", R_OLEDSEL, i), ("r", R_OLEDDATA)]
    r["oled"] = link.batch(ops) if ops else []
    r["hts"] = link.batch([("r", R_HTS + i) for i in range(min(r["hn"], 8))]) if r["hn"] else []
    r["m6"] = link.batch([("r", R_M6 + i) for i in range(9)]); r["m7"] = link.batch([("r", R_M7 + i) for i in range(9)])
    return r

def parse_entry(w):
    d = dict(ts=w[0], code=w[1] >> 24, uo=(w[1] >> 16) & 255, sent=(w[1] >> 8) & 255, idx=w[1] & 255, val=w[2],
             oe=w[3] >> 24, ui=(w[3] >> 16) & 255, oled_n=w[3] & 255, rem=(w[4] >> 8) & 255, sent2=w[4] & 255)
    d["m6"] = dict(zip(NAMES, w[5:14])); d["m7"] = dict(zip(NAMES, w[14:23]))
    return d

# ---------------------------------------------------------------- the checks (tb_tt_um.v soc_setup / soc_event / soc_final)
class Result:
    def __init__(self): self.fail, self.ok = [], []
    def chk(self, cond, what):
        (self.ok if cond else self.fail).append(what)

def verify(p, r):
    R = Result(); L = [parse_entry(w) for w in r["log"]]
    R.chk(r["id"] == ACTOR_ID, "actor id %08x" % r["id"])
    fin_seen = bool(r["flags"] & 2)
    R.chk(fin_seen, "FINISH frame seen")
    if fin_seen:
        fw = r["fin"]
        R.chk(fw == 0x5555, "FINISH word %08x (want 5555), VALUE2 %08x" % (fw, r["v2"]))
    codes = [e["code"] for e in L]
    R.chk(codes == p.cues and r["cue_n"] == len(p.cues), "cue codes %s (want %s, %d cues)" % ([hex(c) for c in codes], [hex(c) for c in p.cues], r["cue_n"]))
    kv = p.kw.get("vals")
    if kv is not None: R.chk(r["vals"] == kv, "VALUE frames %s (want %s)" % ([hex(v) for v in r["vals"]], kv))
    if "text" in p.kw: R.chk(r["text"] == p.kw["text"], "UART text %r (want %r)" % (r["text"], p.kw["text"]))
    h = r["holds"]; re_, cut, po, odd = (h >> 24) & 255, (h >> 16) & 255, (h >> 8) & 255, h & 255
    viol = r["stat"] >> 16
    if "re" in p.kw or "po" in p.kw:
        want = (p.kw.get("re", 0), p.kw.get("cut", 0), p.kw.get("po", 1))
        R.chk((re_, cut, po) == want and odd == 0, "hold windows reboot/cut/poweroff/odd = %d/%d/%d/%d (want %s/0)" % (re_, cut, po, odd, want))
        R.chk(viol == 0, "pins at reset values in every hold sample (violations %d)" % viol)
    else:
        R.ok.append("hold windows %d/%d/%d/%d viol %d (informational)" % (re_, cut, po, odd, viol))
    n = p.name
    byc = {}
    for i, e in enumerate(L): byc.setdefault(e["code"], []).append((i, e))
    bit = lambda v, b: (v >> b) & 1
    if n == "syscon_pinreset" and len(L) == 3 and len(r["hts"]) >= 3:
        d = r["hts"][2] - L[2]["ts"]
        R.chk(65536 < d <= 98305 + 1 + 4000, "wdt window %d clocks after the cue 0x57 (want 65536 < d <= %d)" % (d, 98305 + 1 + 4000))
    if n == "syscon_poweroff":
        R.chk(len(r["hts"]) >= 1 and 0 < r["hts"][0] - L[0]["ts"] <= 10000 if L and r["hts"] else False,
              "power-off %s clocks after the cue 0x53 (want <= 10000)" % ((r["hts"][0] - L[0]["ts"]) if L and r["hts"] else "never"))
        R.chk(((r["stat"] >> 3) & 7) == 3, "5,000-clock power-off script ran to its end (po_st %d)" % ((r["stat"] >> 3) & 7))
    if n == "reboot_dirty" and len(L) == 2:
        R.chk(L[1]["uo"] == 0x39, "cue 2: uo_out = %02x (default map 39)" % L[1]["uo"])
    if n == "pinmux" and len(L) == 7:
        c8, c2, c3, c4, c7 = L[1], L[2], L[3], L[4], L[6]
        R.chk(bit(c8["uo"], 5) == 1, "cue 8: RTS# (uo_out[5]) high with the RX FIFO nearly full")
        R.chk(7 <= c8["sent"] <= 10, "cue 8: %d characters sent before CTS went off (want 7..10)" % c8["sent"])
        R.chk(c8["rem"] > 0, "cue 8: %d characters held back (flow control)" % c8["rem"])
        R.chk(bit(c2["uo"], 5) == 0, "cue 2: uo_out[5] low after OUT bit 5 went low")
        R.chk((c3["uo"] >> 4) & 15 == 0b0011, "cue 3: uo_out[7:4] = %s (want 0011)" % bin((c3["uo"] >> 4) & 15))
        R.chk(bit(c4["uo"], 4) == 1 and bit(c4["uo"], 7) == 0, "cue 4: uo_out[4], [7] = %d %d (want 1 0)" % (bit(c4["uo"], 4), bit(c4["uo"], 7)))
        m = c7["m7"]; R.chk(m["hi_ok"] >= 1 and m["per_ok"] >= 1, "cue 7: PWM1 %d pulses, %d with the expected high time, %d with the expected period" % (m["n_pulse"], m["hi_ok"], m["per_ok"]))
        tx = r["tx"]; R.chk((tx >> 8) & 255 == 0 and tx & 255 == 64, "all 64 pasted characters sent (sent %d, held %d)" % (tx & 255, (tx >> 8) & 255))
    if n == "pwm_linux" and len(L) == 4:
        for ph in (1, 2, 3):
            m = L[ph]["m6"]; R.chk(m["hi_ok"] >= 1 and m["per_ok"] >= 1, "phase %d: PWM0 %d pulses, %d with the expected high time, %d with the expected period" % (ph, m["n_pulse"], m["hi_ok"], m["per_ok"]))
        R.chk(r["m6"][4] == 0, "phase 4: uo_out[6] high %d clocks after PWM off and the default map" % r["m6"][4])
    if n == "audio" and len(L) == 12:
        for ph in range(1, 12):
            m = L[ph]["m7"]; R.chk(m["n_per"] >= 1 and m["per_ok"] == m["n_per"],
                                  "phase %d: %d periods, %d exactly %d clocks (min %d max %d)" % (ph, m["n_per"], m["per_ok"], AUD[ph - 1], m["pmin"], m["pmax"]))
        m = L[4]["m6"]; R.chk(m["hi_ok"] >= 1 and m["per_ok"] >= 1, "phase 4: PWM0 %d pulses, %d with the expected high time, %d with the expected period" % (m["n_pulse"], m["hi_ok"], m["per_ok"]))
        R.chk(r["m7"][4] == 0, "phase 12: tone off but uo_out[7] high %d clocks" % r["m7"][4])
    if n == "periph_access" and len(L) == 12:
        want = [ord("q"), ord("m"), 0xB9, 0xFF, 0x81, 0xC1, 0x41, 0x4E, 0x49, 0x49]
        R.chk(r["vals"] == want, "VALUE frames %s (want %s)" % ([hex(v) for v in r["vals"]], [hex(v) for v in want]))
        for i, e in enumerate(L):
            if e["code"] == 0x20:
                pins = ((e["uo"] >> 5) & 3, e["uo"] & 15); wantp = ((e["val"] >> 5) & 3, e["val"] & 15)
                R.chk(pins == wantp, "cue %d: OUT %02x, uo_out[6:5],[3:0] = %s (want %s)" % (i, e["val"], pins, wantp))
        o = r["oled"][L[10]["oled_n"]:]
        R.chk(o == [0x81, 0x7E, 0x5A, 0xC3], "SSD1331 bytes after cue 0x30: %s (want 81 7e 5a c3, D/C 0)" % [hex(x) for x in o])
    if n == "irq_stall":
        R.chk(r["oled"] == [0x55, 0xAA] * 16, "SSD1331 got %d bytes (want 32: 55 aa x16, D/C 0)" % len(r["oled"]))
        R.chk(r["text"] == (b"ABA" * 12) + (b"PPZ" * 9), "UART text %r" % r["text"][:60])
    if n == "sd_cs" and len(L) == 4:
        R.chk(bit(L[0]["uo"], 5) == 0 and bit(L[1]["uo"], 5) == 1, "cues 1, 2: uo_out[5] = %d %d (want 0 1)" % (bit(L[0]["uo"], 5), bit(L[1]["uo"], 5)))
        for i in (2, 3): R.chk(bit(L[i]["uo"], 5) == 1 and bit(L[i]["uo"], 7) == 0 and bit(L[i]["uo"], 4) == 1, "cue %d: uo_out = %02x (want [5] 1, [7] 0, [4] 1)" % (i + 1, L[i]["uo"]))
    return R

def report(p, r, R):
    print("== %s: %s" % (p.name, "PASS" if not R.fail else "FAIL"))
    for x in R.ok: print("  ok   " + x)
    for x in R.fail: print("  FAIL " + x)
    return not R.fail

# ---------------------------------------------------------------- commands
def cmd_run(a):
    p = PROGS[a.prog]; img = open(os.path.join(a.fw, p.name + ".bin"), "rb").read()
    link = Link(a.port)
    link.enter(); flash_image(link, img)
    link.batch(cfg_ops(p)); link.release()
    time.sleep(a.wait or p.wait)
    link.enter()
    r = readback(link, p)
    link.release()
    ok = report(p, r, verify(p, r))
    if a.json:
        import json; json.dump({k: v for k, v in r.items() if k != "text"}, open(a.json, "w"), default=str)
    return 0 if ok else 1

def cmd_dump(a):
    for op in cfg_ops(PROGS[a.prog]):
        if op[1] >= R_TABLE and op[1] < 0xC0 and op[2] == 0: continue      # a sim starts with zero tables
        print("%02x %08x" % (op[1], op[2] & 0xFFFFFFFF))

def parse_sim(path):
    r = dict(id=ACTOR_ID, log=[], vals=[], text=b"", oled=[], hts=[], flags=0, ntext=0, nvals=0, v2=0, fin=0, holds=0, stat=0, tx=0, m6=[0] * 9, m7=[0] * 9)
    for l in open(path):
        t = l.split()
        if l.startswith("BENCH FINISH"): r["fin"] = int(t[2], 16); r["flags"] |= 2
        elif l.startswith("BENCH CUES"): r["cue_n"] = int(t[2])
        elif l.startswith("BENCH CUE "): r["log"].append([int(x, 16) for x in t[3:]] + [0] * (LOG_WORDS - len(t[3:])))
        elif l.startswith("BENCH VALS"): r["vals"] = [int(x, 16) for x in t[2:]]
        elif l.startswith("BENCH TEXT"): r["text"] = bytes(int(x, 16) for x in t[2:])
        elif l.startswith("BENCH HTS"): r["hn"] = int(t[2]); r["hts"] = [int(x) for x in t[3:]]
        elif l.startswith("BENCH OLED"): r["oled"] = [int(x, 16) for x in t[2:]]
        elif l.startswith("BENCH LIVE6"): r["m6"] = [int(x) for x in t[2:]]
        elif l.startswith("BENCH LIVE7"): r["m7"] = [int(x) for x in t[2:]]
        elif l.startswith("BENCH TX"):
            kv = dict(x.split("=") for x in t[2:]); r["tx"] = (int(kv["rem"]) << 8) | int(kv["sent"])
        elif l.startswith("BENCH HOLDS"):
            kv = dict(x.split("=") for x in t[2:]); r["holds"] = (int(kv["re"]) << 24) | (int(kv["cut"]) << 16) | (int(kv["po"]) << 8) | int(kv["odd"])
            r["stat"] = (int(kv["viol"]) << 16) | (int(kv["po_st"]) << 3); r["oled_n"] = int(kv["oled"])
    r.setdefault("cue_n", len(r["log"])); r.setdefault("hn", 0); r.setdefault("oled_n", 0)
    r["nvals"], r["ntext"] = len(r["vals"]), len(r["text"])
    return r

def cmd_check_sim(a):
    p = PROGS[a.prog]; r = parse_sim(a.file)
    R = verify(p, r)
    print("(sim parse: only the fields tb_bench.v prints are checked; the rest shows as FAIL)")
    return 0 if report(p, r, R) else 1

def main():
    ap = argparse.ArgumentParser(); sub = ap.add_subparsers(dest="cmd", required=True)
    s = sub.add_parser("run"); s.add_argument("prog", choices=sorted(PROGS)); s.add_argument("-p", "--port", default=os.environ.get("ARTY_TTY", "/dev/ttyUSB1"))
    s.add_argument("--fw", required=True); s.add_argument("--wait", type=float); s.add_argument("--json")
    s = sub.add_parser("dump-cfg"); s.add_argument("prog", choices=sorted(PROGS))
    s = sub.add_parser("check-sim"); s.add_argument("prog", choices=sorted(PROGS)); s.add_argument("file")
    sub.add_parser("list")
    a = ap.parse_args()
    if a.cmd == "run": sys.exit(cmd_run(a))
    if a.cmd == "dump-cfg": cmd_dump(a)
    elif a.cmd == "check-sim": sys.exit(cmd_check_sim(a))
    else:
        for n, p in PROGS.items(): print(n, "bitclk", p.bitclk, "cues", [hex(c) for c in p.cues])

if __name__ == "__main__": main()
