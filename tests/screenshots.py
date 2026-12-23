"""Draws the README pictures by running the real scripts in the mock radio.

pip install lupa pillow ; python tests/screenshots.py
"""
import datetime, pathlib, random, tempfile
import lupa.lua53
from PIL import Image, ImageFont
import test_logbook as t

OUT = pathlib.Path(__file__).resolve().parent.parent / "docs/images"
MODELS = [("Tiny Whoop", 1, "FLIGHT"), ("5in Freestyle", 1, "FLIGHT"), ("Survey Wing", 2, "FLIGHT"),
          ("Heavy Lift", 2, "FLIGHT"), ("Simulator", 1, "SIM")]


class Radio(t.Radio):
    def measure(self, s, f=0):              # real text width, so centered text looks right
        w, h = super().measure(s, f)
        return round(ImageFont.load_default(h * 0.8).getlength(s)), h


def sample_log():
    rnd = random.Random(4)
    at = datetime.datetime(2026, 11, 2, 9, 0)
    out = "Date,Start,Finish,Duration,Seconds,Type,Group,Model,Pilot\n"
    for _ in range(64):
        at += datetime.timedelta(hours=rnd.choice([1, 2, 20, 26]), minutes=rnd.randrange(50))
        at = at.replace(hour=9 + at.hour % 9)
        name, group, kind = rnd.choice(MODELS)
        secs = rnd.randrange(240, 1900)
        end = at + datetime.timedelta(seconds=secs)
        out += (f"{at:%Y-%m-%d},{at:%H:%M:%S},{end:%H:%M:%S},{secs // 3600}:{secs // 60 % 60:02d}:{secs % 60:02d},"
                f"{secs},{kind},{group},{name},{rnd.choice(['Alex', 'Alex', 'Sam'])}\n")
        at = end
    return out


def radio(size, color):
    r = Radio(lupa.lua53, size, color, "5in Freestyle")
    book = r.sd / "SCRIPTS/LOGBOOK"
    (book / "logbook.csv").write_text(sample_log())
    (book / "pilots.txt").write_text("*Alex\nSam\n")
    r.arm_by("sf:1024", group="1")
    return r


def tool(r, prefix):
    r.load(t.VIEWER); r.settle(); r.shot(prefix + "totals")
    r.key("NEXT_PAGE", None); r.shot(prefix + "flights")
    r.key("NEXT_PAGE", None); r.shot(prefix + "pilots")
    r.key("NEXT_PAGE", None); r.shot(prefix + "setup")


def widget(r):
    r.load(t.RECORDER)
    w = r.start(t.WIDGET)
    zone = w.create(r.L.table(x=0, y=0, w=240, h=110), r.L.table())

    def step(event=None, n=1):
        for _ in range(n):
            r.s.background(); r.clear(); w.refresh(zone, event); r.wait(0.5)

    step(0, 3); r.shot("widget_start")
    step(t.EV["ENTER"]); step(0, 1508); r.shot("widget_stop")
    step(); r.shot("widget_home")
    p = OUT / "widget_home_480x272.png"
    Image.open(p).crop((0, 0, 240, 110)).save(p)


if __name__ == "__main__":
    OUT.mkdir(parents=True, exist_ok=True)
    t.SHOTS = OUT
    with tempfile.TemporaryDirectory() as tempfile.tempdir:
        r = radio((480, 272), True); tool(r, ""); widget(r)
        tool(radio((128, 64), False), "bw_")
    tempfile.tempdir = None
