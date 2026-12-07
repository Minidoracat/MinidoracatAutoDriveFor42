"""復古款 R1／R2 預覽：只讀 spec/r?.json＋圖集，照 Lua 的畫法（JSON 的畫序）用 PIL 合成，驗證 JSON 與圖集對得上設計稿。

用法（repo 根目錄）：
  python scripts/dash/retro_preview.py --style r1 --state drive --tone amber   # 單張 → temp/dash-retro/r1-drive-amber.png
  python scripts/dash/retro_preview.py --compare                                # 全部狀態×兩款×amber／ivory，和設計稿上下並排
文字用系統 Noto Sans TC（遊戲裡是遊戲字型），只求位置對；設計稿沒有的組合只輸出預覽、不拼對照。
"""
import argparse
import json
import math
import sys
from pathlib import Path

from PIL import Image, ImageDraw, ImageFont

HERE = Path(__file__).resolve().parent
ROOT = HERE.parents[1]
DASH = ROOT / "MOD/MinidoracatAutoDriveFor42/Contents/mods/MinidoracatAutoDriveFor42/42/media/ui/MinidoracatAutoDrive/dash"
OUTD = ROOT / "temp/dash-retro"
DESIGN = ROOT / "temp/stitch-dash-1206"
TONES = json.loads((HERE / "spec/tones.json").read_text(encoding="utf-8"))["retro"]
FONT = "C:/Windows/Fonts/NotoSansTC-VF.ttf"
S = 2   # 預覽用 2x 圖集

# 四個狀態（設計稿 brief-v3「四個狀態的資料」；fold＝drive 收合）
DRIVE = dict(rpm=2.4, kmh=68, fuel=0.62, batt=0.85, cap=70, gear="3", cruise=False, lamps={}, ign="ON", engine=True,
             car=dict(door=1, lamp=1, radio=0, heat=0, trunk=1), mark="dot", status="自動駕駛中",
             a3=("70", "03:42", "約 5 分"), active=True, speed="g3", chain="自動", detour=False, voice=True)
STATES = {
    "drive": DRIVE,
    "park": dict(DRIVE, rpm=0, kmh=0, cap=None, gear="P", lamps={"door": "warn"}, ign="OFF", engine=False,
                 car=dict(door=0, lamp=0, radio=0, heat=0, trunk=0), mark="ring", status="引擎未啟動",
                 a3=("--", "--:--", "--"), active=False),
    "trouble": dict(DRIVE, rpm=0.8, kmh=0, fuel=0.09, batt=0.20, cap=30, gear="1", cruise=True,
                    lamps={"engine": "danger", "batt": "warn", "door": "warn", "bulb": "warn", "fuel": "warn"},
                    ign="WIRE", car=dict(door=1, lamp=1, radio=1, heat=1, trunk=0), mark="sq", status="煞停等待",
                    a3=("30", "12:08", "約 9 分"), speed="g1", chain="逐站", detour=True, voice=False),
}
STATES["fold"] = DRIVE
ON_KEYS = ("zombie", "corpse", "auto", "animal")   # 設計稿：閃避殭屍／屍體、自動改道、閃避動物開，速度明細關
KEY_TEXT = {"g1": "30", "g2": "50", "g3": "70", "g4": "MAX", "detour": "改道"}
LCD_LABEL = {"cap": "巡航上限", "time": "行車時間", "eta": "預計剩餘"}


def rgba(tone, tok, a=1.0):
    h = TONES[tone][tok]
    return (int(h[1:3], 16), int(h[3:5], 16), int(h[5:7], 16), round(255 * a))


_FONTS = {}


def font(size, weight="Bold"):
    k = (size, weight)
    if k not in _FONTS:
        ft = ImageFont.truetype(FONT, round(size * S))
        ft.set_variation_by_name(weight)
        _FONTS[k] = ft
    return _FONTS[k]


class Painter:
    def __init__(self, spec, tone, var):
        self.spec, self.tone, self.v = spec, tone, spec["variants"][var]
        self.atlas = Image.open(DASH / spec["atlas"]["files"][tone]["2x"]).convert("RGBA")
        self.cells = spec["atlas"]["cells"]
        w, h = self.v["size"]
        self.im = Image.new("RGBA", (w * S, h * S), (0, 0, 0, 0))

    def cell(self, name):
        x, y, w, h = self.cells[name]
        return self.atlas.crop((x * S, y * S, (x + w) * S, (y + h) * S))

    def put(self, img, x, y):
        layer = Image.new("RGBA", self.im.size, (0, 0, 0, 0))
        layer.paste(img, (round(x * S), round(y * S)))
        self.im.alpha_composite(layer)

    def draw(self, name, at, tok=None, a=1.0):
        img = self.cell(name)
        if tok:
            img = tint(img, rgba(self.tone, tok, a))
        self.put(img, *at)

    def draw_at(self, d, tok=None, a=1.0):
        self.draw(d["cell"], d["at"], tok, a)

    def centered(self, name, rect, tok, a=1.0):
        w, h = self.cells[name][2:]
        self.draw(name, (rect[0] + (rect[2] - w) / 2, rect[1] + (rect[3] - h) / 2), tok, a)

    def fill(self, rect, col):
        layer = Image.new("RGBA", self.im.size, (0, 0, 0, 0))
        x, y, w, h = rect
        ImageDraw.Draw(layer).rectangle((x * S, y * S, (x + w) * S - 1, (y + h) * S - 1), fill=col)
        self.im.alpha_composite(layer)

    def text(self, rect, s, size, col, align="l", dy=0, weight="Bold"):
        """在 rect 內垂直置中、依 align 對齊；回傳文字寬（1x）。"""
        ft = font(size, weight)
        layer = Image.new("RGBA", self.im.size, (0, 0, 0, 0))
        d = ImageDraw.Draw(layer)
        w = d.textlength(s, font=ft) / S
        x, y, rw, rh = rect
        tx = x if align == "l" else (x + rw - w if align == "r" else x + (rw - w) / 2)
        d.text((tx * S, (y + rh / 2 + dy) * S), s, font=ft, fill=col, anchor="lm")
        self.im.alpha_composite(layer)
        return w

    def quad(self, texname, pivot, ang, q, col):
        """旋轉貼圖：照 JSON notes 的四邊形慣例做仿射映射（輸出像素 → 貼圖座標）。"""
        tex = Image.open(DASH / self.spec["singles"][texname]["file"]).convert("RGBA")
        tw, th = tex.size
        a = math.radians(ang)
        dx, dy = math.sin(a), -math.cos(a)
        nx, ny = math.cos(a), math.sin(a)
        px, py = pivot[0] * S, pivot[1] * S
        w, u0, u1 = q["w"] * S, q["u0"] * S, q["u1"] * S
        # tx = (s + w/2)/w*tw，s = (X-px)nx + (Y-py)ny；ty = (u1-u)/(u1-u0)*th，u = (X-px)dx + (Y-py)dy
        ks, ku = tw / w, th / (u1 - u0)
        coeff = (nx * ks, ny * ks, (-px * nx - py * ny + w / 2) * ks,
                 -dx * ku, -dy * ku, (u1 + px * dx + py * dy) * ku)
        warped = tex.transform(self.im.size, Image.AFFINE, coeff, resample=Image.BICUBIC)
        self.im.alpha_composite(tint(warped, col))


def tint(img, col):
    a = img.getchannel("A").point(lambda v: v * col[3] // 255)
    out = Image.new("RGBA", img.size, col[:3] + (0,))
    out.putalpha(a)
    return out


def ang_of(n, v, unit):
    mx = n["max"][unit] if isinstance(n["max"], dict) else n["max"]
    return n["a0"] + max(0.0, min(1.0, v / mx)) * (n["a1"] - n["a0"])


def render(style, state, tone, unit="kmh"):
    spec = json.loads((HERE / f"spec/{style}.json").read_text(encoding="utf-8"))
    st = STATES[state]
    var = "fold" if state == "fold" else "full"
    P = Painter(spec, tone, var)
    v = P.v
    for b in v["base"]:
        P.draw_at(b)
    P.draw_at(v["faces"][unit])

    pressed = {k for k, on in st["car"].items() if on} | {k for k in ON_KEYS} | {st["speed"]}
    if st["voice"]:
        pressed.add("vol")
    if style == "r1" and st["engine"]:   # R1 ENGINE 是帶燈鍵；R2 是撥桿（states）
        pressed.add("eng")
    lit = set(pressed)
    lamp_rects = []
    labels = []
    for t in v["targets"]:
        tid = t["id"]
        if t.get("when") == "blocked" and not st["detour"]:
            continue
        if "states" in t:
            k = st["ign"] if tid == "key" else ("ON" if st["engine"] else "OFF")
            P.draw_at(t["states"][k])
            continue
        if "cell" in t:
            P.draw_at(t["cell"])
        is_down = tid in pressed
        danger = tid == "main" and st["active"]
        if is_down and "down" in t:
            P.draw_at(t["down"])
        elif danger:
            P.draw_at(t["alt"]["danger"])
        if "lamp" in t and (tid in lit or danger or tid == "detour"):
            lamp_rects.append((t["lamp"], "danger" if danger else "lamp"))
        if "label" in t:
            lb = t["label"]
            s = {"main": "關閉自動駕駛" if st["active"] else "啟動自動駕駛", "chain": st["chain"]}.get(tid, KEY_TEXT.get(tid, ""))
            ink = rgba(tone, "danger" if danger else lb["ink"], 1.0 if is_down else lb.get("upAlpha", 1.0))
            labels.append((lb, s, ink, lb["downDy"] if is_down else 0))

    for lp in v["lamps"]:
        on = st["lamps"].get(lp["id"])
        P.centered(lp["cell"], lp["rect"], on or lp["off"], 1.0 if on else lp["offAlpha"])
    for g in v["glyphs"]:
        if g["id"] == "status":
            P.centered(g["cells"][st["mark"]], g["rect"], g["ink"])
        elif g["id"] == "cc":
            P.centered(g["cell"], g["rect"], g["on"] if st["cruise"] else g["off"])
        elif g["id"] == "fside":
            P.draw_at(g["left"], g["ink"])
    if "gears" in v:
        gs = v["gears"]
        x, y, w, h = gs["rect"]
        for i, gname in enumerate(gs["order"][:3 + 5]):   # 設計稿的車：前進 5 檔
            slot = [x + i * gs["pitch"], y, gs["pitch"], h]
            if gname == st["gear"]:
                P.centered(gs["frame"], slot, gs["curInk"])
                P.centered(gs["cur"][gname], slot, gs["curInk"])
            else:
                P.centered(gs["dim"][gname], slot, gs["dimInk"], gs["dimAlpha"])
    if "cruise" in v:
        c = v["cruise"]
        col = rgba(tone, c["on"]) if st["cruise"] else rgba(tone, c["off"], c["offAlpha"])
        if st["cruise"] and c["frameOn"]:
            x, y, w, h = c["rect"]
            for r in ((x, y, w, 1), (x, y + h - 1, w, 1), (x, y, 1, h), (x + w - 1, y, 1, h)):
                P.fill(r, col)
        P.centered(c["icon"]["cell"], c["icon"]["rect"], c["on"] if st["cruise"] else c["off"],
                   1 if st["cruise"] else c["offAlpha"])
        P.text(c["text"]["rect"], "70", c["text"]["size"], col, "l")

    cap, run, eta = st["a3"]
    vals = {"status": st["status"], "trip": "目標 消防局，最後一點", "cap": cap, "time": run, "eta": eta,
            "tag": "檔位", "gear": st["gear"], "ccv": "70"}
    xend = {}
    for t in v["texts"]:
        tid = t["id"]
        col = rgba(tone, t["ink"], t.get("alpha", 1.0))
        if tid == "ccv" and not st["cruise"]:
            col = rgba(tone, t["off"])
        if "follow" in t:
            r = xend[t["follow"]]
            rect = [r[0] + t["gap"], r[1], 400, r[3]]
            P.text(rect, vals[tid], t["size"], col, "l")
            continue
        rect = list(t["rect"])
        s = vals[tid]
        if "labelInk" in t:   # 標籤＋值當一組，依 align 對齊
            lab = LCD_LABEL[tid]
            lw = font(t["size"], "Medium").getlength(lab) / S
            tw = lw + t["gap"] + font(t["size"]).getlength(s) / S
            x0 = rect[0] + {"l": 0, "c": (rect[2] - tw) / 2, "r": rect[2] - tw}[t["align"]]
            P.text([x0, rect[1], lw, rect[3]], lab, t["size"], rgba(tone, t["labelInk"]), "l", weight="Medium")
            rect = [x0 + lw + t["gap"], rect[1], tw - lw - t["gap"], rect[3]]
            w = P.text(rect, s, t["size"], col, "l")
        else:
            w = P.text(rect, s, t["size"], col, t["align"])
        xend[tid] = [rect[0] + w, rect[1], 0, rect[3]]
    for lb, s, ink, dy in labels:
        P.text(lb["rect"], s, lb["size"], ink, lb["align"], dy)
    for r, tok in lamp_rects:
        P.fill(r, rgba(tone, tok))

    k = 1 if unit == "kmh" else 1 / 1.609
    capn = None if st["cap"] is None else st["cap"] * k
    vals_n = {"rpm": st["rpm"], "spd": st["kmh"] * k, "fuel": st["fuel"], "bat": st["batt"], "cap": capn}
    for c in v.get("caps", []):
        if capn is not None:
            P.quad(c["tex"], c["pivot"], ang_of(c, capn, unit), c["quad"], rgba(tone, c["ink"]))
    for n in v["needles"]:
        a = ang_of(n, vals_n[n["id"]], unit)
        sx, sy, sa = n["shadow"]
        P.quad(n["tex"], [n["pivot"][0] + sx, n["pivot"][1] + sy], a, n["quad"], (0, 0, 0, round(255 * sa)))
        etok, ea = spec["edgeInk"][tone]
        P.quad(n["edge"], n["pivot"], a, n["quad"], rgba(tone, etok, ea))
        P.quad(n["tex"], n["pivot"], a, n["quad"], rgba(tone, n["ink"]))
    for sl in v.get("sliders", []):
        if sl["id"] == "cap" and capn is None:
            continue
        val = vals_n[sl["id"]]
        mx = sl["max"][unit] if isinstance(sl["max"], dict) else sl["max"]
        x = sl["x0"] + max(0, min(1, val / mx)) * (sl["x1"] - sl["x0"])
        P.draw(sl["cell"], (x - sl["ax"], sl["y"]), "ink" if sl["id"] == "cap" else None)
    if "volume" in v:
        vo = v["volume"]
        kx = vo["x0"] + 0.7 * (vo["x1"] - vo["x0"])
        tx, ty, tw, th = vo["track"]
        P.fill([tx, ty, kx - tx, th], rgba(tone, vo["fillInk"] if st["voice"] else vo["mutedInk"]))
        P.draw(vo["knob"]["cell"], (kx - vo["knob"]["ax"], vo["knob"]["y"]))
    for hb in v["hubs"]:
        w, h = P.cells[hb["cell"]][2:]
        P.draw(hb["cell"], (hb["pivot"][0] - w / 2, hb["pivot"][1] - h / 2))
    return P.im


def design_crop(style, state, tone):
    cands = [DESIGN / f"{style}-s-{state}-{tone}-crop.png"]
    if state == "drive":
        cands.append(DESIGN / f"{style}-{tone}-crop.png")
    for p in cands:
        if p.exists():
            return p


def compare(style, state, tone):
    mine = render(style, state, tone)
    bg = (0x2A, 0x2A, 0x2A, 255)
    pad = 32
    framed = Image.new("RGBA", (mine.width + 2 * pad, mine.height + 2 * pad), bg)
    framed.alpha_composite(mine, (pad, pad))
    OUTD.mkdir(parents=True, exist_ok=True)
    framed.save(OUTD / f"{style}-{state}-{tone}.png")
    d = design_crop(style, state, tone)
    if not d:
        return None
    ref = Image.open(d).convert("RGBA")
    out = Image.new("RGBA", (max(ref.width, framed.width), ref.height + framed.height + 8), (255, 255, 255, 255))
    out.alpha_composite(ref, (0, 0))
    out.alpha_composite(framed, (0, ref.height + 8))
    p = OUTD / f"compare-{style}-{state}-{tone}.png"
    out.save(p)
    return p


def main(argv=None):
    ap = argparse.ArgumentParser()
    ap.add_argument("--style", choices=("r1", "r2"), default="r1")
    ap.add_argument("--state", choices=tuple(STATES), default="drive")
    ap.add_argument("--tone", choices=tuple(TONES), default="amber")
    ap.add_argument("--unit", choices=("kmh", "mph"), default="kmh")
    ap.add_argument("--compare", action="store_true")
    a = ap.parse_args(argv)
    if a.compare:
        for style in ("r1", "r2"):
            for state in STATES:
                for tone in ("amber", "ivory"):
                    p = compare(style, state, tone)
                    print(p or f"（沒有設計稿）{style} {state} {tone}")
        return 0
    OUTD.mkdir(parents=True, exist_ok=True)
    out = OUTD / f"{a.style}-{a.state}-{a.tone}{'' if a.unit == 'kmh' else '-mph'}.png"
    render(a.style, a.state, a.tone, a.unit).save(out)
    print(out)
    return 0


if __name__ == "__main__":
    sys.exit(main())
