"""Dashboard icon set for MDAD: single-colour (white) icons drawn from vector
coordinates on a 24-unit grid (Material Symbols Outlined proportions, 2-unit
stroke), supersampled 8x then box-downsampled. Tinted in-game.

  python scripts/dash/icons.py               write all 40px PNGs (and the 32px HUD
                                             glyphs in HUD_ICONS) into the MOD
  python scripts/dash/icons.py --sheet PNG   preview sheet (20/27/40 px, tinted)
  python scripts/dash/icons.py --check       verify the MOD folder
"""
import functools
import math
import sys
from pathlib import Path

from PIL import Image, ImageDraw, ImageFont, ImageOps

ROOT = Path(__file__).resolve().parents[2]
OUT_DIR = ROOT / "MOD/MinidoracatAutoDriveFor42/Contents/mods/MinidoracatAutoDriveFor42/42/media/ui/MinidoracatAutoDrive/dash"
SIZE = 40
SS = 8  # supersampling factor
W = 2.0  # stroke width in grid units (Material weight 400 on 24 grid)

ICONS = (
    "engine", "key", "keyhole", "cable", "bat_full", "bat_low", "bat_dead",
    "lock", "lock_open", "lamp", "radio", "heat", "trunk", "cruise", "fuel",
    "fuel_l", "fuel_r", "zombie", "corpse", "detour", "animal", "speedinfo",
    "route", "home", "reroute", "vol_on", "vol_off", "palette", "expand_more",
    "expand_less", "more", "badge_warn", "badge_err", "st_dot", "st_ring",
    "st_tri", "st_sq", "close",
)
# Full-bleed glyphs (shrunk to 8-12 px in game): no Material padding, no auto-centering.
FULL = {"badge_warn", "badge_err", "st_dot", "st_ring", "st_tri", "st_sq"}
# Old-HUD buttons (MDAD_HUD.lua icon()): solid heavy glyphs like docs/design/hud-icons-sheet.png,
# written as ../hud_<name>.png at 32 px with the same 0.82 fill as scripts/slice_hud_icons.py.
HUD_ICONS = ("corpse", "move")
HUD_DIR = OUT_DIR.parent
HUD_PX, HUD_FILL = 32, 0.82
SHEET = ROOT / "docs/design/hud-icons-sheet.png"


def arc(c, r, a0, a1, n=None):
    """Points along a circle; angles in degrees, 0 = +x, 90 = down (screen)."""
    n = n or max(8, int(abs(a1 - a0) / 6))
    return [(c[0] + r * math.cos(math.radians(a0 + (a1 - a0) * i / n)),
             c[1] + r * math.sin(math.radians(a0 + (a1 - a0) * i / n))) for i in range(n + 1)]


def bez(p0, p1, p2, p3, n=20):
    out = []
    for i in range(n + 1):
        t = i / n
        u = 1 - t
        out.append((u**3 * p0[0] + 3 * u * u * t * p1[0] + 3 * u * t * t * p2[0] + t**3 * p3[0],
                    u**3 * p0[1] + 3 * u * u * t * p1[1] + 3 * u * t * t * p2[1] + t**3 * p3[1]))
    return out


class Pen:
    def __init__(self, px):
        self.k = px / 24.0
        self.img = Image.new("L", (px, px), 0)
        self.d = ImageDraw.Draw(self.img)
        self.ink = 255

    def _p(self, pts):
        return [(x * self.k, y * self.k) for x, y in pts]

    def dot(self, c, r):
        x, y, r = c[0] * self.k, c[1] * self.k, r * self.k
        self.d.ellipse((x - r, y - r, x + r, y + r), fill=self.ink)

    def line(self, pts, w=W, closed=False):
        """Stroke with round caps and joins."""
        if closed:
            pts = list(pts) + [pts[0]]
        self.d.line(self._p(pts), fill=self.ink, width=max(1, round(w * self.k)))
        for p in pts:
            self.dot(p, w / 2)

    def fill(self, pts):
        self.d.polygon(self._p(pts), fill=self.ink)

    def ring(self, c, r, w=W):
        self.line(arc(c, r, 0, 360, 72), w)

    def rrect(self, x0, y0, x1, y1, r, w=W):
        """Stroked rounded rect; coordinates are the stroke centre line."""
        h, k = w / 2, self.k
        self.d.rounded_rectangle(((x0 - h) * k, (y0 - h) * k, (x1 + h) * k, (y1 + h) * k),
                                 radius=(r + h) * k, outline=self.ink, width=max(1, round(w * k)))

    def box(self, x0, y0, x1, y1, r=0):
        k = self.k
        self.d.rounded_rectangle((x0 * k, y0 * k, x1 * k, y1 * k), radius=r * k, fill=self.ink)

    def erase(self):
        self.ink = 0
        return self

    def paint(self):
        self.ink = 255
        return self


# ---------------------------------------------------------------- icons
def i_engine(p):
    teeth, ro, rv = 8, 10.0, 7.6
    pts = []
    for i in range(teeth):
        a = 360 / teeth * i - 90
        for da, r in ((-15, rv), (-9, ro), (9, ro), (15, rv)):
            pts.append((12 + r * math.cos(math.radians(a + da)), 12 + r * math.sin(math.radians(a + da))))
    p.line(pts, closed=True)
    p.ring((12, 12), 3.3)


def i_key(p):
    p.ring((7, 12), 4)
    p.line([(11, 12), (21, 12), (21, 15.5)])
    p.line([(17.2, 12), (17.2, 15)])


def i_keyhole(p):
    p.ring((12, 12), 9.5)
    p.dot((12, 10), 2.6)
    p.fill([(10.6, 11), (13.4, 11), (14.2, 16.8), (9.8, 16.8)])


def i_cable(p):
    # left plug (prongs up), wire down, U-turn, right plug (prongs up), lower
    p.box(4.5, 5.5, 9.5, 10.5, 0.8)
    p.line([(5.6, 3), (5.6, 5.5)], 1.6)
    p.line([(8.4, 3), (8.4, 5.5)], 1.6)
    p.line([(7, 10), (7, 17)] + arc((12, 17), 5, 180, 0)[1:] + [(17, 15.5)])
    p.box(14.5, 11, 19.5, 16, 0.8)
    p.line([(15.6, 8.5), (15.6, 11)], 1.6)
    p.line([(18.4, 8.5), (18.4, 11)], 1.6)


def _battery(p):
    p.rrect(7.5, 5, 16.5, 21, 1)
    p.box(9.5, 2, 14.5, 4.5, 0.6)


def i_bat_full(p):
    _battery(p)
    p.box(8, 5.5, 16, 20.5)


def i_bat_low(p):
    _battery(p)
    p.box(8, 15.5, 16, 20.5)


def i_bat_dead(p):
    _battery(p)
    p.box(10.6, 7.8, 13.4, 14.6, 1.0)
    p.dot((12, 17.6), 1.5)


def _lock_body(p):
    p.rrect(6, 11, 18, 20.5, 1.5)
    p.dot((12, 15.75), 1.7)


def i_lock(p):
    _lock_body(p)
    p.line([(8.5, 11)] + arc((12, 7.5), 3.5, 180, 360)[1:-1] + [(15.5, 7.5), (15.5, 11)])


def i_lock_open(p):
    _lock_body(p)
    p.line([(8.5, 11), (8.5, 6)] + arc((12, 6), 3.5, 180, 360)[1:] + [(15.5, 7.2)])


def i_lamp(p):
    pts = arc((12, 9), 6, 135, 405)
    l, r = pts[0], pts[-1]
    p.line([(9.2, 16)] + [(l[0] + 0.4, l[1] + 0.6)] + pts + [(r[0] - 0.4, r[1] + 0.6), (14.8, 16)], closed=True)
    p.line([(9.5, 19.6), (14.5, 19.6)])


def i_radio(p):
    p.rrect(4, 8.5, 20, 20, 1.2)
    p.line([(5.5, 8.5), (16.5, 3.5)])
    p.ring((15.2, 14.25), 2.5)
    p.line([(6.8, 12.2), (9.2, 12.2)])
    p.line([(6.8, 16.3), (9.2, 16.3)])


def i_heat(p):
    tip = (12.5, 2.5)
    outer = ([tip] + bez(tip, (14, 6.5), (18.5, 9), (18.5, 14.5))[1:]
             + arc((12, 14.5), 6.5, 0, 180)[1:]
             + bez((5.5, 14.5), (5.5, 11), (7, 9.2), (8.2, 8))[1:]
             + bez((8.2, 8), (8.6, 9.6), (9.6, 10.4), (10.4, 10))[1:]
             + bez((10.4, 10), (12.2, 8.6), (12.8, 5.5), tip)[1:])
    p.line(outer, closed=True)
    t2 = (12, 11.8)
    p.fill([t2] + bez(t2, (13.3, 13.2), (14.4, 14.2), (14.4, 16))[1:]
           + arc((12, 16), 2.4, 0, 180)[1:] + bez((9.6, 16), (9.6, 14.2), (10.7, 13.2), t2)[1:])


def i_trunk(p):
    p.rrect(4, 4, 20, 8.5, 0.8)
    p.rrect(5, 8.5, 19, 20, 0.8)
    p.line([(9.5, 12.5), (14.5, 12.5)])


def i_cruise(p):
    c = (12, 14)
    p.line(arc(c, 8.5, 150, 390))
    p.line([c, (16.6, 9.2)])
    p.dot(c, 2.1)


def i_fuel(p):
    p.rrect(5, 4, 13, 20, 0.8)
    p.line([(5, 10), (13, 10)])
    p.line([(13, 12.5), (15, 12.5), (15, 17.5)] + arc((17, 17.5), 2, 180, 0)[1:] + [(19, 7.5), (16.5, 5)])


def i_fuel_l(p):
    p.fill([(7.2, 12), (16.8, 6.3), (16.8, 17.7)])
    p.line([(7.2, 12), (16.8, 6.3), (16.8, 17.7)], 0.8, closed=True)


def i_fuel_r(p):
    p.fill([(16.8, 12), (7.2, 6.3), (7.2, 17.7)])
    p.line([(16.8, 12), (7.2, 6.3), (7.2, 17.7)], 0.8, closed=True)


@functools.lru_cache(maxsize=None)
def _sheet_zombie():
    """Side-face glyph from the old HUD sheet (cell 9 = col 0, row 2 of 4x3 x 512 px)."""
    cell = ImageOps.grayscale(Image.open(SHEET).convert("RGB").crop((0, 1024, 512, 1536)))
    cell = cell.point(lambda v: 0 if v < 24 else v)
    return cell.crop(cell.getbbox())


def i_zombie(p):
    # Same side face as the old HUD's hud_zombie.png, so both themes read zombie = face, corpse = lying figure.
    m = _sheet_zombie()
    h = round(19 * p.k)
    w = round(m.width * h / m.height)
    p.img.paste(m.resize((w, h), Image.LANCZOS), (round(12 * p.k - w / 2), round(12 * p.k - h / 2)))


def i_corpse(p):
    p.ring((6, 10.5), 2.6)
    p.rrect(11, 8.2, 20.5, 13, 1.2)
    p.line([(3, 17), (21, 17)])


def h_corpse(p):
    """i_corpse's layout, solid and heavier to sit next to the sheet glyphs."""
    p.dot((6, 10.5), 3.4)
    p.box(10.2, 7.4, 21.3, 13.8, 1.8)
    p.line([(3, 17.6), (21, 17.6)], 3)


def h_move(p):
    """Four-way arrows (FSD card position button)."""
    a, w = 3.2, 2.8
    p.line([(12, 3), (12, 21)], w)
    p.line([(3, 12), (21, 12)], w)
    for tip, d in (((12, 3), (0, 1)), ((12, 21), (0, -1)), ((3, 12), (1, 0)), ((21, 12), (-1, 0))):
        bx, by = tip[0] + d[0] * a, tip[1] + d[1] * a
        p.line([(bx - d[1] * a, by - d[0] * a), tip, (bx + d[1] * a, by + d[0] * a)], w)


def i_detour(p):
    p.line([(12, 21), (12, 14), (7, 9), (7, 4)])
    p.line([(12, 14), (17, 9), (17, 4)])
    p.line([(4.3, 6.7), (7, 4), (9.7, 6.7)])
    p.line([(14.3, 6.7), (17, 4), (19.7, 6.7)])


def i_animal(p):
    for cx, cy, rx, ry, rot in ((4.6, 10.6, 2.1, 2.6, -20), (8.8, 5.8, 2.2, 2.8, -8),
                                (15.2, 5.8, 2.2, 2.8, 8), (19.4, 10.6, 2.1, 2.6, 20)):
        pts = [(cx + rx * math.cos(t) * math.cos(math.radians(rot)) - ry * math.sin(t) * math.sin(math.radians(rot)),
                cy + rx * math.cos(t) * math.sin(math.radians(rot)) + ry * math.sin(t) * math.cos(math.radians(rot)))
               for t in (i * math.pi / 24 for i in range(48))]
        p.fill(pts)
    pad = ([(12, 11.2)] + bez((12, 11.2), (15, 11.2), (17.5, 15.5), (18, 17.5))[1:]
           + bez((18, 17.5), (18.6, 20), (16, 20.8), (14, 20.3))[1:]
           + bez((14, 20.3), (12.6, 20), (11.4, 20), (10, 20.3))[1:]
           + bez((10, 20.3), (8, 20.8), (5.4, 20), (6, 17.5))[1:]
           + bez((6, 17.5), (6.5, 15.5), (9, 11.2), (12, 11.2))[1:])
    p.fill(pad)


def i_speedinfo(p):
    pts = [(3.5, 18), (9, 11.5), (14, 15.5), (20.5, 7.5)]
    p.line(pts, 1.8)
    for q in pts:
        p.dot(q, 2.1)


def i_route(p):
    p.ring((6, 18.8), 2.3)
    p.ring((18, 5.2), 2.3)
    p.line([(6, 15.6), (6, 9.2)] + arc((9, 9.2), 3, 180, 360)[1:] + [(12, 14.8)]
           + arc((15, 14.8), 3, 180, 0)[1:] + [(18, 8.4)])


def i_home(p):
    p.line([(4, 10.5), (12, 4), (20, 10.5), (20, 20.5), (4, 20.5)], closed=True)
    p.line([(10, 20.5), (10, 14.5), (14, 14.5), (14, 20.5)])


def i_reroute(p):
    p.line([(16.5, 21), (16.5, 10)] + arc((12, 10), 4.5, 0, -180)[1:] + [(7.5, 16.5)])
    p.line([(4.3, 13.8), (7.5, 17), (10.7, 13.8)])


SPEAKER = [(3, 9), (7, 9), (12, 4.5), (12, 19.5), (7, 15), (3, 15)]


def i_vol_on(p):
    p.line(SPEAKER, closed=True)
    p.line(arc((12, 12), 4.2, -42, 42))
    p.line(arc((12, 12), 8.2, -50, 50))


def i_vol_off(p):
    p.line(SPEAKER, closed=True)
    p.line(arc((12, 12), 8.2, -50, 50))
    p.erase().line([(3, 3), (21, 21)], W + 2.6)
    p.paint().line([(3, 3), (21, 21)])


def i_palette(p):
    c, r = (12, 12), 9
    p.line(arc(c, r, 75, 375) + arc((17.6, 17.6), 4.6, -44.8, -224.8)[1:-1], closed=True)
    for q in ((7.2, 12.2), (8.8, 7.6), (13.4, 6.2), (17, 9)):
        p.dot(q, 1.6)


def i_expand_more(p):
    p.line([(6.5, 9.2), (12, 14.7), (17.5, 9.2)])


def i_expand_less(p):
    p.line([(6.5, 14.8), (12, 9.3), (17.5, 14.8)])


def i_more(p):
    for y, kx in ((5, 15), (12, 8), (19, 13.5)):
        p.line([(3, y), (21, y)])
        p.box(kx - 1.7, y - 3, kx + 1.7, y + 3, 0.6)


M = 0.9  # 1.5 px margin at 40 px for full-bleed glyphs
TRI = [(12, M + 1.2), (24 - M - 0.6, 21.2), (M + 0.6, 21.2)]


def i_badge_warn(p):
    p.fill(TRI)
    p.line(TRI, 1.2, closed=True)  # rounded corners
    p.erase()
    p.box(10.25, 8.6, 13.75, 15.3, 1.2)
    p.dot((12, 18.2), 1.85)


def i_badge_err(p):
    p.dot((12, 12), 12 - M)
    p.erase()
    p.box(10.25, 5.4, 13.75, 13.8, 1.2)
    p.dot((12, 17.6), 1.95)


def i_st_dot(p):
    p.dot((12, 12), 12 - M)


def i_st_ring(p):
    r = 12 - M
    p.dot((12, 12), r)
    p.erase().dot((12, 12), r - 0.44 * r)


def i_st_tri(p):
    p.fill(TRI)
    p.line(TRI, 1.2, closed=True)


def i_st_sq(p):
    p.box(M, M, 24 - M, 24 - M, 1.0)


def i_close(p):
    p.line([(6, 6), (18, 18)])
    p.line([(18, 6), (6, 18)])


# ---------------------------------------------------------------- render
def render(name, size):
    pen = Pen(size * SS)
    globals()["i_" + name](pen)
    m = pen.img
    if name not in FULL:  # optical centring on the bounding box
        x0, y0, x1, y1 = m.getbbox()
        dx, dy = round((m.width - x1 - x0) / 2), round((m.height - y1 - y0) / 2)
        if dx or dy:
            m = Image.new("L", m.size, 0)
            m.paste(pen.img, (dx, dy))
    a = m.resize((size, size), Image.BOX)
    white = Image.new("L", (size, size), 255)
    return Image.merge("RGBA", (white, white, white, a))


def render_hud(name):
    """h_<name> fitted (bbox, square) into HUD_FILL of HUD_PX, centred, white RGBA."""
    pen = Pen(HUD_PX * SS)
    globals()["h_" + name](pen)
    m = pen.img.crop(pen.img.getbbox())
    side = max(m.size)
    sq = Image.new("L", (side, side), 0)
    sq.paste(m, ((side - m.width) // 2, (side - m.height) // 2))
    g = round(HUD_PX * HUD_FILL)
    a = Image.new("L", (HUD_PX, HUD_PX), 0)
    a.paste(sq.resize((g, g), Image.BOX), ((HUD_PX - g) // 2, (HUD_PX - g) // 2))
    white = Image.new("L", a.size, 255)
    return Image.merge("RGBA", (white, white, white, a))


def write_all():
    OUT_DIR.mkdir(parents=True, exist_ok=True)
    for n in ICONS:
        render(n, SIZE).save(OUT_DIR / f"i_{n}.png")
    for n in HUD_ICONS:
        render_hud(n).save(HUD_DIR / f"hud_{n}.png")
    print(f"wrote {len(ICONS)} icons to {OUT_DIR}, {len(HUD_ICONS)} to {HUD_DIR}")


def check():
    fails = []
    for f, size in ([(OUT_DIR / f"i_{n}.png", SIZE) for n in ICONS]
                    + [(HUD_DIR / f"hud_{n}.png", HUD_PX) for n in HUD_ICONS]):
        if not f.exists():
            fails.append(f"missing {f.name}")
            continue
        im = Image.open(f)
        if im.size != (size, size):
            fails.append(f"{f.name} size {im.size}")
        if im.mode != "RGBA":
            fails.append(f"{f.name} mode {im.mode}")
            continue
        r, g, b, _ = im.split()
        if any(c.getextrema() != (255, 255) for c in (r, g, b)):
            fails.append(f"{f.name} RGB not all white")
    known = {f"i_{n}.png" for n in ICONS}
    fails += [f"extra {f.name}" for f in sorted(OUT_DIR.glob("i_*.png")) if f.name not in known]
    for msg in fails:
        print("FAIL", msg)
    if fails:
        sys.exit(1)
    print("icons ok", len(ICONS) + len(HUD_ICONS))


def tint(im, rgb):
    solid = Image.new("RGBA", im.size, rgb + (255,))
    solid.putalpha(im.getchannel("A"))
    return solid


def sheet(path):
    cols, cw = 10, 78
    rows = [("40", 40), ("27", 27), ("20", 20), ("12", 12)]
    font = ImageFont.load_default(size=11)
    ch = 12 + sum(h + 8 for _, h in rows) + 2 * 28 + 16
    nrow = -(-len(ICONS) // cols)
    out = Image.new("RGBA", (cols * cw, nrow * ch), (0x14, 0x14, 0x14, 255))
    d = ImageDraw.Draw(out)
    for i, n in enumerate(ICONS):
        base = render(n, SIZE)
        x, y = (i % cols) * cw, (i // cols) * ch + 8
        for _, s in rows:
            im = base if s == SIZE else base.resize((s, s), Image.LANCZOS)
            out.alpha_composite(im, (x + (cw - s) // 2, y))
            y += s + 8
        small = base.resize((20, 20), Image.LANCZOS)
        for col in ((0xFF, 0xD9, 0x66), (0xE6, 0x59, 0x4D)):
            out.alpha_composite(tint(small, col), (x + (cw - 20) // 2, y))
            y += 28
        d.text((x + cw // 2, y + 2), n, fill=(200, 200, 200, 255), font=font, anchor="mt")
    Path(path).parent.mkdir(parents=True, exist_ok=True)
    out.convert("RGB").save(path)
    print("sheet", Path(path).resolve())


if __name__ == "__main__":
    args = sys.argv[1:]
    if not args:
        write_all()
    elif args == ["--check"]:
        check()
    elif len(args) == 2 and args[0] == "--sheet":
        sheet(args[1])
    else:
        sys.exit(__doc__)
