"""Runs the logbook scripts against a mock of the EdgeTX Lua environment.

pip install lupa pillow ; python tests/test_logbook.py [folder for screenshots]
"""
import datetime, os, pathlib, shutil, sys, tempfile
from concurrent.futures import ProcessPoolExecutor
import lupa.lua52, lupa.lua53

ROOT = pathlib.Path(__file__).resolve().parent.parent / "SDCARD"
RECORDER = "/SCRIPTS/FUNCTIONS/lgbook.lua"
VIEWER = "/SCRIPTS/TOOLS/Logbook.lua"
WIDGET = "/WIDGETS/Logbook/main.lua"
COLORS = ["black"]                             # flag >> 16 is an index in this list
FONTS = {0: 1, 1: 0.75, 2: 1.4, 3: 2, 4: 4}     # flag & 15 is the font: size factor


def color(c):
    if c not in COLORS:
        COLORS.append(c)
    return COLORS.index(c) << 16
SHOTS = pathlib.Path(sys.argv[1]) if len(sys.argv) > 1 else None
EV = dict(EXIT=1, NEXT=2, PREV=3, ENTER=4, NEXT_PAGE=5, PREV_PAGE=6, NEXT_REPT=7, PREV_REPT=8)
TAP = 20


class Radio:
    def __init__(self, lua, size, color, name="Quad"):
        self.lua, self.size, self.color, self.name = lua, size, color, name
        self.sd = pathlib.Path(tempfile.mkdtemp())
        shutil.copytree(ROOT, self.sd, dirs_exist_ok=True)
        self.now = datetime.datetime(2026, 12, 22, 14, 3, 5)
        self.up = 0
        self.tones = []
        self.shm = {}
        self.mode = "sf:1024"                   # how this radio's pilot arms
        self.values = {"sa": -1024, "sc": -1024, "sf": -1024, "SW1": -1024}

    def arm_by(self, mode, models="", kind="FLIGHT", group=""):
        self.mode = mode
        (self.sd / "SCRIPTS/LOGBOOK/models.csv").write_text(
            models + f"{self.name},{group},{kind},{mode}\n")

    def signal(self, armed):
        if self.mode == "TELEM":
            self.values["FM"] = "ACRO" if armed else "ACRO*"
        else:
            self.values["sf"] = 1024 if armed else -1024

    def file(self, n):
        p = self.sd / "SCRIPTS/LOGBOOK" / n
        return p.read_text() if p.exists() else ""

    def rows(self):
        return [l.split(",") for l in self.file("logbook.csv").splitlines()[1:]]

    def wait(self, seconds):
        self.now += datetime.timedelta(seconds=seconds)
        self.up += int(seconds * 100)

    def load(self, script):
        """Fresh interpreter = what the radio does on boot or model change."""
        self.s = self.start(script)
        if self.s.init:
            self.s.init()
        return self

    def start(self, script):
        L = self.L = self.lua.LuaRuntime(unpack_returned_tuples=True)
        g = L.globals()
        g.SD = str(self.sd).replace("\\", "/")
        L.execute("""
          local open, find = io.open, string.find
          local sd = SD
          io = { open = function(p, m) return open(sd .. p, (m or 'r') .. 'b') end,
                 close = function(f) f:close() end,
                 read = function(f, n) return f:read(n) end,
                 write = function(f, s) return f:write(s) end,
                 seek = function(f, o) f:seek('set', o); return 0 end }
          local hook = debug.sethook
          function measured(fn, ...)   -- VM instructions used by one call
            local n = 0
            hook(function() n = n + 10 end, '', 10); fn(...); hook()
            return n
          end
          table, os, require, package, debug = nil
          chunkopen = open
        """)
        g.getTime = lambda: self.up
        g.getRtcTime = lambda: int((self.now - datetime.datetime(1970, 1, 1)).total_seconds())
        g.getDateTime = lambda: L.table(year=self.now.year, mon=self.now.month, day=self.now.day,
                                        hour=self.now.hour, min=self.now.minute, sec=self.now.second)
        g.playTone = lambda *a: self.tones.append(a[0])
        g.model = L.table(getInfo=lambda: L.table(name=self.name, filename="model01.yml"))
        g.LCD_W, g.LCD_H = self.size
        g.INVERS = 1
        for k, v in EV.items():
            g["EVT_VIRTUAL_" + k] = v
        lcd = dict(clear=self.clear, drawText=self.text, drawFilledRectangle=self.rect)
        if self.color:
            lcd["sizeText"] = lambda s, f=0: self.measure(s, f)
            lcd["RGB"] = lambda r, gr, b: color(f"#{r:02x}{gr:02x}{b:02x}")
            lcd["exitFullScreen"] = lambda: setattr(self, "exited", True)
            g.setShmVar = lambda i, v: self.shm.__setitem__(i, int(v))
            g.getShmVar = lambda i: self.shm.get(i, 0)
            g.SMLSIZE, g.MIDSIZE, g.DBLSIZE, g.XXLSIZE = 1, 2, 3, 4
            g.EVT_TOUCH_TAP, g.EVT_TOUCH_SLIDE = TAP, TAP + 1
            for k, c in dict(PRIMARY1="black", PRIMARY2="white", SECONDARY1="#1a5fa0",
                             SECONDARY3="#dde8f0", FOCUS="#2196f3").items():
                g["COLOR_THEME_" + k] = color(c)
        g.lcd = L.table(**lcd)
        g.getValue = lambda n: self.values.get(n, 0)
        g.getFieldInfo = lambda n: L.table(name=n) if n in self.values else None
        src = (self.sd / script.lstrip("/")).read_text()
        fn = L.eval("function(s, n) local f, e = load(s, n); if not f then error(e) end; return f end")(src, script)
        L.execute("""function loadScript(p)
          local f = chunkopen(SD .. p, 'rb'); if not f then return nil, 'missing' end
          local s = f:read('*a'); f:close(); return assert(load(s, p)) end""")
        # string methods do not exist on every radio
        L.execute("getmetatable('').__index = nil")
        return fn()

    # recorder
    def fly(self, seconds, step=0.5):
        self.signal(True)
        self.idle(seconds, step)

    def idle(self, seconds, step=0.5):
        t = 0
        while t < seconds:
            self.s.run()
            self.wait(step)
            t += step

    def land(self):
        self.signal(False)
        self.s.background()

    # viewer
    def measure(self, s, f=0):
        k = FONTS[f & 15]
        return round(len(s) * 9 * self.size[0] / 480 * k), round(19 * self.size[1] / 272 * k)

    def clear(self, c=0):
        self.back, self.ops, self.texts = (COLORS[c >> 16] if c else "white"), [], []

    def rect(self, x, y, w, h, c=0):
        c = COLORS[c >> 16]
        assert x + w <= self.size[0] and y + h <= self.size[1], ("rect off screen", x, y, w, h)
        self.ops.append((x, y, w, h, None, c))

    def text(self, x, y, s, flags=0):
        s = str(s)
        cw, ch = (9 * self.size[0] // 480, 19 * self.size[1] // 272) if self.color else (6, 8)
        if self.color and flags & 15:
            cw, ch = self.measure(s, flags)[0] / len(s), self.measure(s, flags)[1]
        assert x >= 0 and y >= 0 and y + ch <= self.size[1], ("text off screen", s, y)
        assert x + len(s) * cw <= self.size[0] + (0 if self.color else 1), ("text too wide", s, x)
        self.texts.append(s)
        self.ops.append((x, y, cw, ch, s, flags))

    def key(self, *names):
        r = 0
        for n in names:
            r = self.s.run(EV[n] if n else 0)
        return r

    def tap(self, x, y):
        self.s.run(TAP, self.L.table(x=x, y=y))

    def settle(self):
        for _ in range(500):
            self.s.run(0)
            if "Loading..." not in self.texts:
                return
        raise AssertionError("never finished loading")

    def shot(self, name):
        """Paints the current frame; checks above run on every frame regardless."""
        if not SHOTS:
            return
        from PIL import Image, ImageDraw, ImageFont
        img = Image.new("RGB", self.size, self.back)
        d = ImageDraw.Draw(img)
        font = ImageFont.load_default(9)
        for x, y, w, h, s, c in self.ops:
            if s is None:
                d.rectangle([x, y, x + w - 1, y + h - 1], fill=c)
            elif self.color:
                d.text((x, y), s, fill=COLORS[c >> 16], font=ImageFont.load_default(h * 0.8))
            else:
                if c:
                    d.rectangle([x, y, x + len(s) * w, y + h - 1], fill="black")
                for i, ch in enumerate(s):
                    d.text((x + i * w, y - 2), ch, fill="white" if c else "black", font=font)
        k = 1 if self.color else 4
        img.resize((self.size[0] * k, self.size[1] * k), 0).save(SHOTS / f"{name}_{self.size[0]}x{self.size[1]}.png")


def recorder(new, mode):
    r = new()
    r.arm_by(mode)
    r.load(RECORDER); r.land()                  # boot, disarmed
    assert r.file("logbook.csv") == ""
    r.fly(5); r.land()
    assert r.rows() == [], "short arm must be ignored"
    r.wait(10); r.fly(754); r.land()
    assert r.rows()[0] == ["2026-12-22", "14:03:20", "14:15:54", "0:12:34", "754",
                           "FLIGHT", "", "Quad", ""], r.rows()
    assert 400 in r.tones, "unset group must be audible"

    # commas in a model name cannot break the CSV; pilot is taken at takeoff
    r.name = "My  Sim"; r.arm_by(mode, "Other,1,FLIGHT\nOld,3,SIM\n", "SIM", "2"); r.name = "My, Sim"
    (r.sd / "SCRIPTS/LOGBOOK/pilots.txt").write_text("Sam\r\n*Alex\r\n")
    r.load(RECORDER); r.land(); r.fly(60); r.land()
    assert r.rows()[1][5:] == ["SIM", "2", "My  Sim", "Alex"], r.rows()
    assert r.file("active.txt") == ""
    assert r.file("logbook.csv").count("Date,") == 1

    # power cut, comes back disarmed: flight kept up to last checkpoint
    r.fly(100); r.wait(3000); r.load(RECORDER); r.land()
    assert len(r.rows()) == 3 and 85 <= int(r.rows()[2][4]) <= 100, r.rows()
    assert r.rows()[2][8] == "Alex"
    # restart while still armed: one continuous flight
    r.fly(100); r.wait(20); r.load(RECORDER); r.fly(50); r.land()
    assert len(r.rows()) == 4 and int(r.rows()[3][4]) == 170, r.rows()
    # another model selected after a cut: old flight closed, new one started
    r.fly(100); r.name = "Quad"; r.arm_by(mode); r.load(RECORDER); r.land(); r.fly(40); r.land()
    assert [x[7] for x in r.rows()[4:]] == ["My  Sim", "Quad"]
    # scripts paused (tool open) and landed meanwhile: pause is not counted
    r.fly(60); r.wait(600); r.land()
    assert int(r.rows()[6][4]) <= 60
    # paused but still flying: pause is counted
    r.fly(60); r.wait(40); r.fly(60); r.land()
    assert int(r.rows()[7][4]) == 160
    # past midnight, over an hour
    r.now = datetime.datetime(2026, 12, 31, 23, 30, 0); r.fly(3725, 1); r.land()
    assert r.rows()[8][:5] == ["2026-12-31", "23:30:00", "00:32:05", "1:02:05", "3725"], r.rows()[8]
    # settings changed in the tool are picked up without reloading the recorder
    r.arm_by("sa:0"); r.wait(5); r.land(); r.values["sa"] = 0; r.idle(20)
    r.values["sa"] = 1024; r.s.run()
    assert len(r.rows()) == 10
    # folder missing: warns, does not crash
    shutil.rmtree(r.sd / "SCRIPTS/LOGBOOK"); r.tones.clear()
    r.load(RECORDER); r.fly(20); r.land()
    assert 300 in r.tones
    # nameless model falls back to its file name
    r = new(); r.name = "model01.yml"; r.arm_by(mode); r.name = ""
    r.load(RECORDER); r.land(); r.fly(20); r.land()
    assert r.rows()[0][7] == "model01.yml"


def telemetry(new):
    def radio():
        r = new(); r.mode = "TELEM"             # the default, no settings file needed
        return r.load(RECORDER)

    def fm(r, text, seconds=1):
        r.values["FM"] = text
        r.idle(seconds)

    # Betaflight (* ready, ! arming blocked, ? no rescue) and INAV wording
    for marks in ("ACRO*", "ANGL!", "AIR?", "OK", "WAIT", "!ERR"):
        r = radio(); fm(r, 0, 90); fm(r, marks, 30); assert r.rows() == []
        fm(r, "ANGL", 30); fm(r, "RTH", 30); fm(r, marks)
        assert [x[4] for x in r.rows()] == ["60"], (marks, r.rows())
    # a flight controller that never marks disarmed must not log bench time
    r = radio(); fm(r, "Position", 600); fm(r, 0, 90); assert r.rows() == []
    # short link loss and failsafe stay inside one flight
    r = radio(); fm(r, "ACRO*"); fm(r, "ACRO", 30); fm(r, 0, 20); fm(r, "!FS!", 10); fm(r, "ACRO", 30); fm(r, "ACRO*")
    assert [x[4] for x in r.rows()] == ["90"], r.rows()
    # link gone for good (battery pulled): ends when it was lost
    r = radio(); fm(r, "ACRO*"); fm(r, "ACRO", 30); fm(r, 0, 300)
    assert len(r.rows()) == 1 and 28 <= int(r.rows()[0][4]) <= 30, r.rows()
    # radio restarts in flight and telemetry takes a while to return
    r = radio(); fm(r, "ACRO*"); fm(r, "ACRO", 60); r.wait(10); r.load(RECORDER)
    fm(r, 0, 10); fm(r, "ACRO", 30); fm(r, "ACRO*")
    assert len(r.rows()) == 1 and 100 <= int(r.rows()[0][4]) <= 111, r.rows()


def viewer(new):
    r = new()
    r.load(VIEWER); r.settle()                  # no log yet
    r.key("NEXT_PAGE", None); assert "No flights yet" in r.texts
    r.key("ENTER", "NEXT", None)
    log = ["Date,Start,Finish,Duration,Seconds,Type,Group,Model,Pilot"]
    n = 1000
    for i in range(n):
        kind, group = ("SIM", "1") if i % 5 == 0 else ("FLIGHT", "" if i % 5 == 1 else str(i % 5))
        log.append(f"2026-{i % 12 + 1:02d}-{i % 28 + 1:02d},10:00:00,11:00:01,1:00:01,3601,{kind},{group},M{i:014d}" + ("" if i < 100 else ",Alex" if i % 2 else ",Sam"))
    log.insert(500, "garbage row")              # first 100 rows: log from before pilots existed
    (r.sd / "SCRIPTS/LOGBOOK/logbook.csv").write_bytes(("\r\n".join(log) + "\r\n").encode())
    r.load(VIEWER); r.settle()
    t = r.texts
    assert t[t.index("Flight") + 1] == "x800" and t[t.index("Sim") + 1] == "x200", t
    assert t[t.index("Flight") + 2] == ("800:13:20" if r.size[0] > 128 else "800:13") and t[t.index("Group 1") + 1] == "x0", t
    assert t[t.index("No group") + 1] == "x200"
    seen = {}
    for _ in range(4):
        i = r.texts.index("Flight")
        who = r.texts[r.texts.index("Pilot") + 1] if r.color else r.texts[0]
        seen[who] = int(r.texts[i + 1][1:]) + int(r.texts[r.texts.index("Sim") + 1][1:])
        r.key("NEXT", None)
    assert seen == {"All pilots": 1000, "No pilot": 100, "Alex": 450, "Sam": 450}, seen
    r.shot("totals")
    r.key("NEXT_PAGE", None); r.shot("flights")
    r.key("ENTER", None); assert f"M{n-1:014d}" in r.texts; r.shot("detail")
    assert r.key("EXIT") == 0                   # leaves detail, not the tool
    for i in range(n + 5):                      # every flight reachable, in order
        r.key("ENTER", None)
        assert f"M{max(n - 1 - i, 0):014d}" in r.texts, (i, r.texts)
        r.key("ENTER", "NEXT", None)
    r.key(*["PREV"] * 990, "ENTER", None); assert f"M{n-1-9:014d}" in r.texts, r.texts

    assert r.key("EXIT") == 0

    # pilots page: type "Al b", fix it, save
    r.key("NEXT_PAGE", None); assert "+ Add pilot" in r.texts
    alphabet = "ABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789 -<!"
    def type_(keys):
        at = 0
        for c in keys:
            to = alphabet.index(c)
            r.key(*["NEXT" if to > at else "PREV"] * abs(to - at), "ENTER"); at = to
        r.key(None)
    r.key("ENTER"); type_("AL BX<"); assert "Al B_" in r.texts, r.texts
    r.shot("editor")
    r.key("PREV", "PREV", "PREV"); r.key("EXIT", None); assert r.file("pilots.txt") == ""
    r.key("ENTER"); type_("AL!"); assert r.file("pilots.txt") == "*Al\n"
    r.key("NEXT", "ENTER"); type_("SAM!"); assert r.file("pilots.txt") == "Al\n*Sam\n"
    r.key("ENTER", None); assert r.file("pilots.txt") == "*Al\nSam\n"      # pick another
    r.shot("pilots")
    r.key("ENTER"); type_("EX!"); assert r.file("pilots.txt") == "*Alex\nSam\n"  # rename
    r.key("NEXT", "NEXT", "ENTER"); type_("SAM!"); assert r.file("pilots.txt") == "Alex\n*Sam\n"  # no duplicate
    r.key("ENTER", "ENTER"); type_("<<<<!"); assert r.file("pilots.txt") == "Sam\n"  # clear removes
    r.key("ENTER"); assert r.file("pilots.txt") == "*Sam\n"
    r.key("NEXT", "ENTER"); type_("ABCDEFGHIJKLMNOPQRS"); r.key("EXIT", None)   # length limit fits

    r.key("NEXT_PAGE", None); assert "Not set" in r.texts and "No telemetry" in r.texts
    r.key("ENTER", "ENTER", "ENTER", "NEXT", "ENTER", None)
    assert r.file("models.csv") == "Quad,3,SIM,TELEM\n"
    r.values["FM"] = "ACRO"; r.key(None); assert "No arm signal" in r.texts
    r.values["FM"] = "ACRO*"; r.key(None); assert "Disarmed" in r.texts
    r.values["FM"] = "ACRO"; r.key(None); assert "ARMED" in r.texts
    # flip a 3-position switch through its middle: the end position counts
    r.key("NEXT", "ENTER", None); r.shot("capture")
    r.values["sa"] = 1024; r.key(None)          # moved before ENTER: not the arm switch
    r.key("ENTER", None); r.wait(3); r.key(None)
    r.values["sf"] = 0; r.key(None); r.wait(0.1); r.key(None)
    r.values["sf"] = 1024; r.key(None); r.wait(0.3); r.key(None)
    assert "TELEM" in r.file("models.csv")
    r.wait(0.3); r.key(None, None)
    assert r.file("models.csv") == "Quad,3,SIM,sf:1024\n"
    assert "SF down" in r.texts and "ARMED" in r.texts; r.shot("setup")
    r.values["sf"] = -1024; r.key(None); assert "Disarmed" in r.texts
    r.key("ENTER", "EXIT", None); assert "SF down" in r.texts                # cancel keeps it
    if r.color:
        r.key("ENTER", "NEXT", None); assert "Widget only" in r.texts and "Use the widget" in r.texts
    r.key("ENTER", "NEXT_PAGE", None); assert "Telemetry" in r.texts         # back to telemetry

    r.name = "Wing"; r.load(VIEWER); r.settle(); r.key("PREV_PAGE", "ENTER")
    assert r.file("models.csv") == "Quad,3,SIM,TELEM\nWing,1,FLIGHT,TELEM\n"
    r.name = "Quad"; r.arm_by("sf:1024", group="3", kind="SIM")
    r.load(RECORDER); r.fly(20); r.land()
    assert r.rows()[-1][5:] == ["SIM", "3", "Quad", "Sam"]

    r.load(VIEWER); r.settle()
    if r.color:
        w, h = r.size
        r.tap(w * 3 // 8, 5); assert "Quad" in r.texts
        r.tap(50, h // 6); r.s.run(0); assert "Sim G3" in r.texts and "Sam" in r.texts
        r.tap(w * 5 // 8, 5); r.tap(50, h // 6); r.s.run(0); assert "Sam_" in r.texts
        r.tap(w - 5, h - 5); r.s.run(0); assert "* Sam" in r.texts            # OK key
        r.tap(w - 5, 5); r.s.run(0); assert "Clock" in r.texts
    assert r.key("EXIT") == 1

    shutil.rmtree(r.sd / "SCRIPTS/LOGBOOK"); r.load(VIEWER)
    assert r.key(None) == 0 and "LOGBOOK folder" in r.texts and r.key("EXIT") == 1


def widget(new):
    r = new()
    (r.sd / "SCRIPTS/LOGBOOK/pilots.txt").write_text("*Alex\nSam\n")
    w = zone = None

    def place():
        nonlocal w, zone
        w = r.start(WIDGET); L = r.L
        assert len(w.name) <= 10
        zone = w.create(L.table(x=0, y=0, w=r.size[0] // 2, h=r.size[1] // 3), L.table())
        r.WL = L

    def step(event=None, touch=None, seconds=0.5):
        """One radio cycle: recorder, then widget (event None = home screen)."""
        r.s.background(); r.clear()
        w.refresh(zone, event, touch)
        r.wait(seconds)

    def tap(fx, fy):
        step(TAP, r.WL.table(x=int(r.size[0] * fx), y=int(r.size[1] * fy))); step(0)

    def run(seconds, event=None):
        for _ in range(int(seconds * 2)):
            step(event)

    # recorder missing: says so, buttons do nothing
    place(); r.wait(5); r.clear(); w.refresh(zone); assert r.texts == ["Log off"]
    r.clear(); w.refresh(zone, EV["ENTER"]); assert "Recorder is not running" in r.texts
    assert r.shm.get(16, 0) == 0

    r.load(RECORDER); step(); step()
    assert "Alex" in r.texts and "Stopped" in r.texts
    # no telemetry, no switch, no setup: START, fly, STOP
    tap(0.5, 0.55); assert "STOP" in r.texts
    run(60); assert "LOGGING" in r.texts and any(t.startswith("0:00:5") or t == "0:01:00" for t in r.texts), r.texts
    r.shot("widget_small")
    run(5, 0); r.shot("widget_flying")
    tap(0.2, 0.85); assert "*Alex" in r.file("pilots.txt")               # locked in flight
    tap(0.5, 0.55); assert "START" in r.texts
    assert len(r.rows()) == 1 and 65 <= int(r.rows()[0][4]) <= 68 and r.rows()[0][8] == "Alex", r.rows()
    # choose pilot, group and type by touch, then start with the keys
    tap(0.2, 0.85); tap(0.5, 0.85); tap(0.5, 0.85); tap(0.9, 0.85)
    assert "Sam" in r.texts and "2" in r.texts and "Sim" in r.texts; r.shot("widget_full")
    step(EV["PREV"]); step(EV["PREV"]); step(EV["PREV"]); step(EV["ENTER"]); run(20, 0); step(EV["ENTER"]); step(0)
    assert r.rows()[1][5:] == ["SIM", "2", "Quad", "Sam"], r.rows()
    r.exited = False; tap(0.98, 0.03); assert r.exited

    # disarm signals do not stop a flight started by hand
    r.values["FM"] = "ACRO*"; step(); tap(0.5, 0.55)
    r.values["FM"] = "ACRO"; run(20); r.values["FM"] = "ACRO*"; run(20)
    assert len(r.rows()) == 2; tap(0.5, 0.55); assert len(r.rows()) == 3
    # STOP ends an automatic flight and it does not restart until disarmed
    r.values["FM"] = "ACRO"; run(20); assert "LOGGING" in r.texts
    tap(0.5, 0.55); run(20); assert len(r.rows()) == 4 and "Stopped" in r.texts
    r.values["FM"] = "ACRO*"; run(1); r.values["FM"] = "ACRO"; run(2); assert "LOGGING" in r.texts
    r.values["FM"] = "ACRO*"; run(1)
    n = len(r.rows())
    # radio restart during a flight started by hand: carries on until STOP
    r.values.pop("FM"); tap(0.5, 0.55); run(60); r.wait(20)
    r.shm.clear(); r.load(RECORDER); place(); run(20); assert "LOGGING" in r.texts
    tap(0.5, 0.55); assert len(r.rows()) == n + 1 and 95 <= int(r.rows()[-1][4]) <= 103, r.rows()
    # STOP forgotten, radio off for an hour: closed at the last checkpoint, not restarted
    tap(0.5, 0.55); run(60); r.wait(3600); r.shm.clear(); r.load(RECORDER); place(); run(3)
    assert len(r.rows()) == n + 2 and int(r.rows()[-1][4]) <= 61 and "Stopped" in r.texts
    # "widget only" ignores telemetry
    r.arm_by("MANUAL"); r.wait(5); r.values["FM"] = "ACRO*"; run(2); r.values["FM"] = "ACRO"; run(30)
    assert "Stopped" in r.texts and len(r.rows()) == n + 2
    # every home screen zone size, including the top bar
    for zw, zh in ((70, 39), (120, 50), (r.size[0] // 4, 60), (r.size[0] // 2, r.size[1] // 2), r.size):
        zone.zone.w, zone.zone.h = min(zw, r.size[0]), min(zh, r.size[1]); step()
    # EdgeTX kills a widget at 20000 instructions per call; try 100 models and 40 pilots
    (r.sd / "SCRIPTS/LOGBOOK/models.csv").write_text("".join(f"Model{i},1,FLIGHT,TELEM\n" for i in range(100)))
    (r.sd / "SCRIPTS/LOGBOOK/pilots.txt").write_text("".join(f"Pilot {i}\n" for i in range(40)))
    place(); r.s.background(); r.clear()
    used = [r.WL.globals().measured(w.refresh, zone, 0)]
    for fx in (0.2, 0.5):
        used.append(r.WL.globals().measured(w.refresh, zone, TAP,
                    r.WL.table(x=int(r.size[0] * fx), y=int(r.size[1] * 0.85))))
    assert max(used) < 10000, used
    global WORST
    WORST = max(used)
    shutil.rmtree(r.sd / "SCRIPTS/LOGBOOK"); place(); r.clear(); w.refresh(zone); w.background(zone)
    assert r.texts == ["LOGBOOK folder missing"]


SCREENS = (((480, 272), True), ((480, 320), True), ((800, 480), True),
           ((320, 240), True), ((128, 64), False), ((212, 64), False))


def check(job):
    version, (size, color_screen) = job
    lua = {"5.2": lupa.lua52, "5.3": lupa.lua53}[version]
    new = lambda: Radio(lua, size, color_screen)
    with tempfile.TemporaryDirectory() as tempfile.tempdir:
        recorder(new, "sf:1024")
        recorder(new, "TELEM")
        telemetry(new)
        viewer(new)
        if color_screen:
            widget(new)
    tempfile.tempdir = None
    return f"ok Lua {version} {size[0]}x{size[1]}" + (f", widget uses up to {WORST} of 20000 instructions" if color_screen else "")


if __name__ == "__main__":
    jobs = [(v, s) for v in ("5.2", "5.3") for s in SCREENS]
    # independent radios, so run them side by side but leave the PC usable
    with ProcessPoolExecutor(max(1, min(6, (os.cpu_count() or 2) // 2))) as pool:
        for line in pool.map(check, jobs):
            print(line, flush=True)
