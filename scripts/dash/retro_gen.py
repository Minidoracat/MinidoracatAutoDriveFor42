"""復古款 R1「九三儀表組」、R2「九三橫帶儀表台」的分層 HTML 產生器（retro_bake.py 截圖用）。

由 temp/stitch-dash-1206/r1-gen.py、r2-gen.py 改寫：幾何與 CSS 照設計稿，差別是
- 一頁＝一個 (款, 色調, 倍率)，頁裡由上到下疊好幾塊「變體面板」（data-p）：
  shell 鍵全凸起的外殼、down 鍵全按下、blind 車況鍵換盲蓋、alt 另一組狀態（主鈕危險色、
  熄火鎖芯、mph 錶面、改道鍵…）、ign_* 鎖芯其他狀態、fold／fold_down 收合版，最後一塊 over 是
  透明底的小零件（軸心蓋、推桿滑塊、R2 平移游標、白色染色圖示）。烘圖程式照 data-c 量到的矩形裁切。
- 會動的東西（指針、軸心蓋、燈亮、文字、狀態符號）都不畫在不透明面板上，由 Lua 疊。
- 鍵上中文與顯示幕文字不烘：只留固定寬高的空槽（class ph），量出矩形給 Lua 用遊戲字型畫。
- 圖示用 scripts/dash/icons.py 的向量圖示（依倍率算成剛好像素大小的 PNG 當 CSS mask），不連網。
- 字型：scripts/dash/fonts/NotoSansTC-Latin-VF.ttf（只排英文印字）。

用法（repo 根目錄）：python scripts/dash/retro_gen.py [--out temp/dash-retro/html]  # 只寫 HTML 方便看
"""
import base64
import io
import json
import math
import sys
from pathlib import Path

HERE = Path(__file__).resolve().parent
sys.path.insert(0, str(HERE))
import icons  # noqa: E402

TONES = json.loads((HERE / "spec" / "tones.json").read_text(encoding="utf-8"))["retro"]
FONT = HERE / "fonts" / "NotoSansTC-Latin-VF.ttf"
PANEL_GAP = 40   # 面板之間的空白（透明）
MARGIN = 20      # 頁面四周


def _i_lamp_off(p):
    """燈泡＋斜線（Material light_off）。只烘進復古款警示燈，不進 icons.ICONS、不產 i_*.png。"""
    icons.i_lamp(p)
    p.erase().line([(3, 3), (21, 21)], icons.W + 2.6)
    p.paint().line([(3, 3), (21, 21)])


def _i_car_repair(p):
    """車頭＋升降架（Material car_repair，設計稿 r1／r2 的引擎故障燈）。座標照官方 24 px outlined 字形換算。"""
    p.fill([(5, 8.6), (6.65, 3.8), (7.1, 3.25), (7.7, 3), (16.3, 3), (16.9, 3.25), (17.35, 3.8), (19, 8.6),
            (19, 15.2), (18.6, 15.8), (18, 16), (17.6, 15.8), (17, 15.2), (17, 14), (7, 14), (7, 15.2),
            (6.4, 15.8), (6, 16), (5.4, 15.8), (5, 15.2)])
    p.erase().fill([(7.65, 7), (8.35, 5), (15.65, 5), (16.35, 7)])
    p.box(7, 9, 17, 12)
    p.paint().dot((9, 10.5), 1)
    p.dot((15, 10.5), 1)
    p.box(4, 17, 20, 19)
    p.box(11, 19, 13, 22)


icons.i_lamp_off = _i_lamp_off  # icons.render 用模組 globals() 找 i_<name>
icons.i_car_repair = _i_car_repair

_URI = {}


def ico_uri(name, px):
    k = (name, px)
    if k not in _URI:
        buf = io.BytesIO()
        icons.render(name, px).save(buf, "PNG")
        _URI[k] = "data:image/png;base64," + base64.b64encode(buf.getvalue()).decode()
    return _URI[k]


class Ctx:
    """單頁的倍率（決定圖示 PNG 的像素大小）。"""
    scale = 1


def ico(name, size, style=""):
    """HTML 圖示：currentColor 填色、mask 用剛好 size×倍率 像素的 PNG（不讓瀏覽器縮放）。"""
    u = ico_uri(name, round(size * Ctx.scale))
    return (f'<i class="ico" style="width:{size}px;height:{size}px;-webkit-mask-image:url({u});'
            f'mask-image:url({u});{style}"></i>')


def ico_at(x, y, name, size, cls="cink", rot=0):
    """絕對定位在 (x, y) 為中心的圖示（疊在錶面 SVG 上）。"""
    r = f"transform:rotate({rot}deg);" if rot else ""
    return f'<span class="abs {cls}" style="left:{f(x - size / 2)}px;top:{f(y - size / 2)}px">{ico(name, size, r)}</span>'


def kebab(k):
    return "".join("-" + c.lower() if c.isupper() else c for c in k)


def lum(hx):
    def ch(v):
        v /= 255
        return v / 12.92 if v <= 0.03928 else ((v + 0.055) / 1.055) ** 2.4
    r, g, b = (int(hx[i:i + 2], 16) for i in (1, 3, 5))
    return 0.2126 * ch(r) + 0.7152 * ch(g) + 0.0722 * ch(b)


def needle_edge(tone):
    """指針描邊（review-v2：兩款都加）：亮錶面用錶面色、暗錶面用近黑 .78。回傳 (token, alpha)。"""
    return ("face", 1.0) if lum(TONES[tone]["face"]) > 0.4 else ("lampBg", 0.78)


def tone_css(tone):
    t = TONES[tone]
    decl = "".join(f"--{kebab(k)}:{v};" for k, v in t.items())
    tok, a = needle_edge(tone)
    edge = f"var(--{kebab(tok)})" if a == 1 else "rgb(0 0 0/.78)"
    return f":root{{{decl}--needle-stroke:{edge}}}"


def pol(cx, cy, r, deg):
    a = math.radians(deg)
    return cx + r * math.sin(a), cy - r * math.cos(a)


def f(v):
    return f"{v:.2f}".rstrip("0").rstrip(".")


def arc(cx, cy, r, d0, d1):
    x0, y0 = pol(cx, cy, r, d0)
    x1, y1 = pol(cx, cy, r, d1)
    big = 1 if d1 - d0 > 180 else 0
    return f'M{f(x0)} {f(y0)}A{f(r)} {f(r)} 0 {big} 1 {f(x1)} {f(y1)}'


def tick(cx, cy, r0, r1, deg, cls, w):
    x0, y0 = pol(cx, cy, r0, deg)
    x1, y1 = pol(cx, cy, r1, deg)
    return f'<line class="{cls}" x1="{f(x0)}" y1="{f(y0)}" x2="{f(x1)}" y2="{f(y1)}" stroke-width="{w}"/>'


def text(x, y, s, size, cls="ink", weight=700, anchor="middle"):
    return (f'<text x="{f(x)}" y="{f(y)}" font-size="{size}" font-weight="{weight}" class="{cls}" '
            f'text-anchor="{anchor}" dominant-baseline="central">{s}</text>')


def ph(c, w, h, extra=""):
    """空槽：只佔位、量矩形（Lua 在這裡畫文字或染色小圖）。"""
    wcss = "flex:1;" if w == "flex" else f"width:{w}px;"
    return f'<span class="ph" data-c="{c}" style="{wcss}height:{h}px;{extra}"></span>'


GRAD = ('<radialGradient id="{id}" cx="40%" cy="35%" r="70%">'
        '<stop offset="0" style="stop-color:color-mix(in srgb,var(--key-face) 45%,white)"/>'
        '<stop offset=".7" style="stop-color:var(--key-face)"/>'
        '<stop offset="1" style="stop-color:color-mix(in srgb,var(--key-face) 50%,black)"/></radialGradient>')
HUBGRAD = ('<radialGradient id="{id}" cx="38%" cy="32%" r="75%">'
           '<stop offset="0" style="stop-color:color-mix(in srgb,var(--key-face) 55%,white)"/>'
           '<stop offset="1" style="stop-color:color-mix(in srgb,var(--key-face) 60%,black)"/></radialGradient>')


def ignition_svg(style, ign, uid):
    """點火鎖芯（V9）。ign：ON／OFF（鑰匙柄指向）、EMPTY（沒插鑰匙：空鑰匙孔）、WIRE（接線發動：空鑰匙孔＋兩條剪開的電線）。
    R2 的接線發動照 R1 畫法（review-v3）。印字 9 px（review-v2：小字放到 ≥9 px）。"""
    if style == "r1":
        W, H, cx, cy, r, span, lr, ring = 80, 62, 40, 34, 16, 55, 13, 1
    else:
        W, H, cx, cy, r, span, lr, ring = 84, 58, 37, 33, 13.5, 48, 9, 1.5
    pos = {"OFF": -span, "ON": 0, "START": span}
    g = [f'<defs>{GRAD.format(id=uid)}</defs>']
    for s, a in pos.items():
        g.append(tick(cx, cy, r + 2, r + 4.5, a, "skey", 1.5))
        x, y = pol(cx, cy, r + lr, a)
        anc = "middle" if style == "r1" or a == 0 else ("end" if a < 0 else "start")
        g.append(text(x, y, s, 9, "key", 700, anc))
    if ign == "WIRE":   # 兩條剪開的電線從鎖芯後面垂下，銅芯外露
        dx, y0, y1 = (4, 44, 56) if style == "r1" else (3, 43, 55)
        for x0, x1, cls in ((cx - dx, cx - 15, "wire1"), (cx + dx, cx + 15, "wire2")):
            g.append(f'<path d="M{f(x0)} {y0}Q{f(x0)} {y1 - 2} {f(x1)} {y1}" class="{cls}" fill="none" '
                     f'stroke-width="3.2" stroke-linecap="round"/>')
            g.append(f'<path d="M{f(x1)} {y1}l{(x1 - x0) * 0.35:.2f} 1" class="skey" stroke-width="1.6" stroke-linecap="round"/>')
    g.append(f'<circle cx="{cx}" cy="{cy}" r="{r + ring}" class="cylring"/>')
    g.append(f'<circle cx="{cx}" cy="{cy}" r="{r}" fill="url(#{uid})"/>')
    if ign in ("WIRE", "EMPTY"):   # 空的鑰匙孔
        hh = 16 if style == "r1" else 14
        g.append(f'<rect x="{f(cx - 1.5)}" y="{f(cy - hh / 2)}" width="3" height="{hh}" rx="1" class="keyhole"/>')
    else:
        kw, kh, kr = (8, 26, 3) if style == "r1" else (7.6, 21, 2.5)
        g.append(f'<g transform="translate({cx} {cy}) rotate({pos[ign]})">'
                 f'<rect x="{f(-kw / 2)}" y="{f(-kh / 2)}" width="{kw}" height="{kh}" rx="{kr}" class="keyhead"/>'
                 f'<circle cx="0" cy="{-8 if style == "r1" else -6}" r="1.5" class="keyhole"/></g>')
    return f'<svg width="{W}" height="{H}" viewBox="0 0 {W} {H}">{"".join(g)}</svg>'


CARKEYS = ("door", "lamp", "radio", "heat", "trunk")
CAR_ICON = {"door": "lock", "lamp": "lamp", "radio": "radio", "heat": "heat", "trunk": "trunk"}


def key(v, kid, inner, w, h, lamp=True, cls=""):
    """實體按鍵。v["k"]：up 全凸起、down 全按下、blind 車況鍵換成盲蓋。按下態本體不動、內容下移 2 px。"""
    if v.get("k") == "blind" and kid in CARKEYS:
        return f'<i class="blind" data-c="k:{kid}" style="width:{w}px;height:{h}px"></i>'
    st = "dn" if v.get("k") == "down" or v.get(kid) == "down" else "up"
    lmp = f'<i class="lmp" data-c="lmp:{kid}"></i>' if lamp else ""
    nol = "" if lamp else " nolmp"
    return (f'<button class="k {st}{nol} {cls}" data-c="k:{kid}" style="width:{w}px;height:{h}px">'
            f'{lmp}<span class="kc">{inner}</span></button>')


BASE_CSS = r"""
*{box-sizing:border-box;margin:0;padding:0}
html,body{background:transparent}
body{padding:%(m)dpx;font-family:"MDADSans",sans-serif;-webkit-font-smoothing:antialiased}
.dash{position:relative;margin-bottom:%(g)dpx;overflow:hidden}
.ico{display:block;flex:none;background:currentColor;-webkit-mask-size:100%% 100%%;mask-size:100%% 100%%}
.abs{position:absolute;display:block}
.ph{display:block;flex:none}
.cink{color:var(--ink)}
.blind{display:block;flex:none;position:relative;border-radius:3px;
  background:linear-gradient(180deg,color-mix(in srgb,var(--bezel) 82%%,white),color-mix(in srgb,var(--bezel) 88%%,black));
  box-shadow:inset 0 0 0 1px rgb(0 0 0/.6),inset 0 2px 0 rgb(255 255 255/.07)}
.blind::before,.blind::after{content:"";position:absolute;top:50%%;width:4px;height:4px;margin-top:-2px;border-radius:50%%;
  background:color-mix(in srgb,var(--bezel) 50%%,black);box-shadow:0 1px 0 rgb(255 255 255/.12)}
.blind::before{left:4px}.blind::after{right:4px}
.dash.over{background:none!important;box-shadow:none!important;display:flex!important;flex-wrap:wrap;align-items:flex-start;
  gap:6px;padding:4px!important;height:auto!important;border-radius:0!important}
.cb{display:block;flex:none;position:relative}
.cb svg,.ignbox svg{display:block}
.white{color:#fff}
.pad3{padding:3px}
.k.dn{top:0!important}
.k.dn .kc{position:relative;top:2px}
"""

# ── R1 ──────────────────────────────────────────────────────────────
R1_CSS = r"""
.dash{width:960px;height:148px;border-radius:6px;
  background:linear-gradient(180deg,color-mix(in srgb,var(--bezel) 82%,white) 0,var(--bezel) 10px,var(--bezel) 120px,color-mix(in srgb,var(--bezel) 70%,black) 100%);
  box-shadow:inset 0 1px 0 rgb(255 255 255/.12),inset 0 -2px 0 rgb(0 0 0/.4);display:flex;gap:10px;padding:8px 10px}
.dash.fold{width:686px}
.zone{position:relative;height:132px;border-radius:6px;flex:none}
.gz{width:340px;background:var(--face);
  box-shadow:inset 0 3px 6px rgb(0 0 0/.75),inset 0 -1px 0 rgb(255 255 255/.10),0 0 0 1px rgb(0 0 0/.55)}
.gsvg{position:absolute;left:0;top:0}
.ink{fill:var(--ink)} .fred{fill:var(--redline)} .key{fill:var(--key-ink)}
.sink{stroke:var(--ink)} .sred{stroke:var(--redline)} .red{stroke:var(--redline)} .skey{stroke:var(--key-ink)}
.rim{fill:none;stroke:var(--ink-dim);stroke-width:1.5}
.hubedge{stroke:rgb(0 0 0/.6);stroke-width:1}
.cylring{fill:color-mix(in srgb,var(--bezel) 60%,black)}
.keyhead{fill:color-mix(in srgb,var(--key-face) 70%,white);stroke:rgb(0 0 0/.55);stroke-width:1}
.keyhole{fill:var(--bezel)}
.wire1{stroke:var(--needle)} .wire2{stroke:var(--ink-dim)}
.minilcd{position:absolute;left:163px;top:94px;width:62px;height:22px;border-radius:3px;background:var(--lcd-bg);
  box-shadow:inset 0 1px 2px rgb(0 0 0/.6);display:flex;align-items:center;justify-content:space-between;padding:0 5px}
.minilcd .mlr{display:flex;align-items:center;gap:1px}
.sz{width:170px;display:flex;flex-direction:column;gap:6px}
.lampwin{height:26px;border-radius:3px;background:var(--lamp-bg);display:flex;justify-content:space-around;align-items:center;
  box-shadow:inset 0 2px 3px rgb(0 0 0/.8),0 1px 0 rgb(255 255 255/.08)}
.lampwin .ph{width:18px;height:18px}
.ign{height:62px;display:flex;align-items:center;justify-content:space-between}
.ignbox{display:block;flex:none}
.keys5{display:flex;justify-content:space-between}
.cz,.pz{width:410px;padding:5px 6px 6px;display:flex;flex-direction:column;gap:5px;
  background:linear-gradient(180deg,color-mix(in srgb,var(--bezel) 70%,black),color-mix(in srgb,var(--bezel) 85%,black));
  box-shadow:inset 0 0 0 1px rgb(0 0 0/.6),inset 0 1px 0 rgb(255 255 255/.07)}
.pz{width:136px;justify-content:space-between}
.lcd{position:relative;height:50px;border-radius:3px;background:var(--lcd-bg);color:var(--lcd-ink);padding:4px 10px;
  box-shadow:inset 0 2px 4px rgb(0 0 0/.7);display:flex;flex-direction:column;justify-content:space-between}
.pz .lcd{flex:1;height:auto;justify-content:center;gap:12px}
.l1{display:flex;align-items:center;gap:8px;height:20px}
.pz .l1{gap:7px}
.l2{display:flex;gap:20px;height:20px}
.lsoft{position:absolute;right:6px;top:4px;width:48px;height:42px;border:1.5px solid var(--lcd-ink);border-radius:3px;
  color:var(--lcd-ink);display:flex;flex-direction:column;align-items:center;justify-content:center;gap:1px}
.row{height:30px;display:flex;align-items:center;gap:4px}
.pz .row{justify-content:flex-end}
.tag{margin-left:4px}
.sp{flex:1}
.fader{position:relative;width:64px;height:30px;flex:none}
.fader .tr{position:absolute;left:0;right:0;top:13px;height:4px;border-radius:2px;background:var(--lamp-bg);box-shadow:0 1px 0 rgb(255 255 255/.08)}
.kb{position:relative;width:10px;height:18px;border-radius:2px;
  background:linear-gradient(180deg,color-mix(in srgb,var(--key-face) 60%,white),var(--key-face) 45%,color-mix(in srgb,var(--key-face) 60%,black));
  box-shadow:0 1px 2px rgb(0 0 0/.7)}
.kb::after{content:"";position:absolute;left:1px;right:1px;top:8px;height:2px;background:var(--key-ink)}
.k{position:relative;border:0;border-radius:3px;color:var(--key-ink);font:700 14px/1 "MDADSans",sans-serif;
  display:flex;align-items:center;justify-content:center;padding:6px 6px 0;flex:none;white-space:nowrap}
.k.up{background:linear-gradient(180deg,color-mix(in srgb,var(--key-face) 78%,white) 0,var(--key-face) 35%,color-mix(in srgb,var(--key-face) 75%,black) 100%);
  box-shadow:0 2px 0 color-mix(in srgb,var(--key-face) 40%,black),0 3px 3px rgb(0 0 0/.5),inset 0 1px 0 rgb(255 255 255/.18)}
.k.dn{background:linear-gradient(180deg,color-mix(in srgb,var(--key-face) 65%,black) 0,color-mix(in srgb,var(--key-face) 88%,black) 40%,var(--key-face) 100%);
  box-shadow:inset 0 2px 4px rgb(0 0 0/.75),0 1px 0 rgb(255 255 255/.10)}
.k .kc{display:flex;align-items:center;gap:2px}
.lmp{position:absolute;left:50%;top:3px;width:14px;height:3px;margin-left:-7px;border-radius:1px;background:var(--lamp-bg);
  box-shadow:0 0 0 1px rgb(0 0 0/.35)}
.k.danger{background:var(--danger-surface);color:var(--danger);box-shadow:inset 0 0 0 1px var(--danger),0 2px 0 rgb(0 0 0/.6),0 3px 3px rgb(0 0 0/.5);padding:6px 9px 0}
"""

# 儀表窗（340×132）幾何
R1_TACH = (68, 68, 54)
R1_SPEEDO = (194, 66, 64)
R1_FUEL = (300, 34, 28)
R1_BATT = (300, 98, 28)
R1_SWEEP = 240
R1_SMALL = 55
R1_SPD_MAX = {"kmh": 120, "mph": 80}


def r1_cup(cx, cy, r):
    return (f'<circle cx="{f(cx)}" cy="{f(cy)}" r="{r}" fill="url(#cup)"/>'
            f'<circle cx="{f(cx)}" cy="{f(cy)}" r="{r - 0.75}" class="rim"/>')


def r1_gauges(unit):
    """儀表窗錶面（不含指針、軸心蓋、巡航上限三角、加油口三角：那些由 Lua 疊）。unit＝kmh／mph。"""
    g = ['<defs><radialGradient id="cup" cx="50%" cy="42%" r="58%">'
         '<stop offset="0" style="stop-color:var(--face)"/><stop offset=".82" style="stop-color:var(--face)"/>'
         '<stop offset="1" style="stop-color:color-mix(in srgb,var(--face) 70%,black)"/></radialGradient></defs>']
    ov = []
    cx, cy, r = R1_TACH
    g.append(r1_cup(cx, cy, r))
    ang = lambda v: -R1_SWEEP / 2 + v / 7 * R1_SWEEP
    g.append(f'<path d="{arc(cx, cy, r - 6, ang(6), ang(7))}" class="red" stroke-width="5" fill="none"/>')
    for i in range(0, 15):
        v = i / 2
        major = i % 2 == 0
        g.append(tick(cx, cy, r - 4, r - (12 if major else 8), ang(v), "sred" if v >= 6 else "sink", 2 if major else 1.2))
        if major:
            x, y = pol(cx, cy, r - 20, ang(v))
            g.append(text(x, y, int(v), 12, "fred" if v >= 6 else "ink"))
    g.append(text(cx, cy + 24, "RPM", 9))
    g.append(text(cx, cy + 34, "x1000", 9, "ink", 600))

    cx, cy, r = R1_SPEEDO
    g.append(r1_cup(cx, cy, r))
    mx = R1_SPD_MAX[unit]
    ang = lambda v: -R1_SWEEP / 2 + v / mx * R1_SWEEP
    if unit == "kmh":
        for v in range(0, 121, 5):
            if v % 20 == 0:
                g.append(tick(cx, cy, r - 5, r - 14, ang(v), "sink", 2))
                x, y = pol(cx, cy, r - (29 if v >= 100 else 24), ang(v))   # 三位數往內收，不然壓到長刻度
                g.append(text(x, y, v, 12))
            elif v % 10 == 0:
                g.append(tick(cx, cy, r - 5, r - 11, ang(v), "sink", 1.4))
            else:
                g.append(tick(cx, cy, r - 5, r - 8, ang(v), "sink", 1))
    else:   # mph 0–80：每 10 一個數字（長刻度）、每 5 一個中刻度
        for v in range(0, 81, 5):
            if v % 10 == 0:
                g.append(tick(cx, cy, r - 5, r - 14, ang(v), "sink", 2))
                x, y = pol(cx, cy, r - 24, ang(v))
                g.append(text(x, y, v, 12))
            else:
                g.append(tick(cx, cy, r - 5, r - 10, ang(v), "sink", 1.2))
    g.append(text(cx, cy + 17, "km/h" if unit == "kmh" else "mph", 10))

    def small(gauge, red_to, labels):
        cx, cy, r = gauge
        px, py = cx, cy + 8
        ang = lambda v: -R1_SMALL + v * 2 * R1_SMALL
        out = [r1_cup(cx, cy, r),
               f'<path d="{arc(px, py, r - 7, ang(0), ang(red_to))}" class="red" stroke-width="4" fill="none"/>']
        for i in range(0, 5):
            v = i / 4
            out.append(tick(px, py, r - 5, r - (12 if i % 2 == 0 else 9), ang(v), "sred" if v < red_to else "sink",
                            1.8 if i % 2 == 0 else 1.2))
        if labels:
            out.append(text(cx - 18, py + 6, labels[0], 9))
            out.append(text(cx + 18, py + 6, labels[1], 9))
        return out

    g += small(R1_FUEL, 1 / 8, ("E", "F"))
    cx, cy, _ = R1_FUEL
    ov.append(ico_at(cx + 1, cy + 19, "fuel", 13))
    g += small(R1_BATT, 0.22, None)
    cx, cy, _ = R1_BATT
    ov.append(ico_at(cx, cy + 19, "bat_full", 14, rot=90))
    return f'<svg class="gsvg" width="340" height="132" viewBox="0 0 340 132">{"".join(g)}</svg>{"".join(ov)}'


def r1_panel(name, v):
    fold = v.get("fold", False)
    gz = (f'<div class="zone gz" data-c="gz">{r1_gauges(v.get("unit", "kmh"))}'
          f'<div class="minilcd" data-c="minilcd">{ph("txt:gear", 14, 14)}'
          f'<span class="mlr">{ph("ccIcon", 14, 14)}{ph("txt:ccv", 18, 14)}</span></div></div>')
    sz = (f'<div class="zone sz">'
          f'<div class="lampwin" data-c="lampwin">' + "".join(ph(f"wl:{k}", 18, 18) for k in R1_LAMPS) + '</div>'
          f'<div class="ign"><div class="ignbox" data-c="k:key">{ignition_svg("r1", v.get("ign", "ON"), "cyl-" + name)}</div>'
          f'{key(v, "eng", "ENGINE", 82, 30)}</div>'
          f'<div class="keys5">' + "".join(key(v, k, ico(CAR_ICON[k], 18), 30, 30) for k in CARKEYS) + '</div></div>')
    if fold:
        cz = (f'<div class="zone pz" data-c="pz"><div class="lcd" data-c="lcd">'
              f'<div class="l1">{ph("dot", 9, 9)}{ph("txt:status", "flex", 20)}</div>'
              f'<div class="l1">{ph("txt:time", "flex", 20)}</div></div>'
              f'<div class="row">{key(v, "fold", ico("expand_less", 18), 30, 30, lamp=False)}</div></div>')
    else:
        soft = ""
        if v.get("detour"):
            soft = f'<div class="lsoft" data-c="soft">{ico("reroute", 16)}{ph("lbl:detour", 40, 16)}</div>'
        main_cls = "danger" if v.get("main") == "danger" else ""
        vol_icon = "vol_on" if v.get("k") == "down" else "vol_off"   # 凸起＝語音關、按下＝語音開
        cz = (f'<div class="zone cz"><div class="lcd" data-c="lcd">'
              f'<div class="l1">{ph("dot", 9, 9)}{ph("txt:status", "flex", 20)}</div>'
              f'<div class="l2">{ph("txt:cap", 89, 20)}{ph("txt:time", 101, 20)}{ph("txt:eta", 109, 20)}</div>{soft}</div>'
              f'<div class="row">{key(v, "main", ph("lbl:main", 84, 14), 102, 30, cls=main_cls)}'
              f'<span class="ph tag" data-c="txt:tag" style="width:28px;height:20px"></span>'
              + key(v, "g1", ph("lbl:g1", 18, 14), 30, 30) + key(v, "g2", ph("lbl:g2", 18, 14), 30, 30)
              + key(v, "g3", ph("lbl:g3", 18, 14), 30, 30) + key(v, "g4", ph("lbl:g4", 28, 14), 40, 30)
              + '<span class="sp"></span>'
              + key(v, "chain", ico("route", 18) + ph("lbl:chain", 28, 14), 60, 30, lamp=False)
              + key(v, "home", ico("home", 18), 30, 30, lamp=False) + '</div>'
              '<div class="row">'
              + key(v, "zombie", ico("zombie", 18), 30, 30) + key(v, "corpse", ico("corpse", 18), 30, 30)
              + key(v, "auto", ico("detour", 18), 30, 30) + key(v, "animal", ico("animal", 18), 30, 30)
              + key(v, "speed", ico("speedinfo", 18), 30, 30) + '<span class="sp"></span>'
              + key(v, "vol", ico(vol_icon, 18), 30, 30)
              + '<div class="fader" data-c="volume"><i class="tr" data-c="track"></i></div><span class="sp"></span>'
              + key(v, "theme", ico("palette", 18), 30, 30, lamp=False)
              + key(v, "fold", ico("expand_more", 18), 30, 30, lamp=False) + '</div></div>')
    cls = "dash fold" if fold else "dash"
    return f'<div class="{cls}" data-p="{name}">{gz}{sz}{cz}</div>'


R1_LAMPS = ("engine", "batt", "door", "bulb", "fuel")
LAMP_ICON = {"engine": "car_repair", "batt": "bat_dead", "door": "lock_open", "bulb": "lamp_off", "fuel": "fuel"}


def hub_svg(r, uid):
    n = 2 * math.ceil(r) + 4
    c = n / 2
    return (f'<svg width="{n}" height="{n}" viewBox="0 0 {n} {n}"><defs>{HUBGRAD.format(id=uid)}</defs>'
            f'<circle cx="{f(c)}" cy="{f(c)}" r="{r}" fill="url(#{uid})" class="hubedge"/></svg>')


def cell(name, inner, cls=""):
    return f'<span class="cb {cls}" data-c="cell:{name}">{inner}</span>'


def tri_svg(pts, w, h):
    d = "M" + " L".join(f"{f(x)} {f(y)}" for x, y in pts) + "Z"
    return f'<svg width="{w}" height="{h}" viewBox="0 0 {w} {h}"><path d="{d}" fill="#fff"/></svg>'


def css_dot(size, kind):
    st = {"dot": "border-radius:50%;background:#fff", "ring": "border-radius:50%;border:1.5px solid #fff",
          "sq": "background:#fff"}[kind]
    return f'<i style="display:block;width:{size}px;height:{size}px;{st}"></i>'


# 加油口方向三角（白，Lua 乘 ink）：(cell 名, 頂點, 寬, 高, 相對錶心的左上角)
R1_FSIDE = (("triL", ((1, 4), (5, 0.8), (5, 7.2)), 6, 8, (-8, 15)),
            ("triR", ((5, 4), (1, 0.8), (1, 7.2)), 6, 8, (5, 15)))


def r1_over():
    o = [cell("hubT", hub_svg(6, "h1")), cell("hubS", hub_svg(7, "h2")), cell("hubM", hub_svg(3.5, "h3")),
         cell("knob", '<i class="kb" style="display:block"></i>', "pad3")]
    o += [cell(f"wl_{k}", ico(LAMP_ICON[k], 18), "white") for k in R1_LAMPS]
    o += [cell(f"st_{k}", css_dot(9, k), "white") for k in ("dot", "ring", "sq")]
    o.append(cell("st_tri", ico("st_tri", 9), "white"))
    o.append(cell("ccIcon", ico("cruise", 14), "white"))
    o += [cell(n, tri_svg(p, w, h), "white") for n, p, w, h, _ in R1_FSIDE]
    return f'<div class="dash over" data-p="over">{"".join(o)}</div>'


R1_VARIANTS = (
    ("shell", {}),
    ("down", {"k": "down"}),
    ("blind", {"k": "blind"}),
    ("alt", {"main": "danger", "ign": "OFF", "unit": "mph", "detour": True}),
    ("ign_empty", {"ign": "EMPTY"}),
    ("ign_wire", {"ign": "WIRE"}),
    ("fold", {"fold": True}),
    ("fold_down", {"fold": True, "k": "down"}),
)

# ── R2 ──────────────────────────────────────────────────────────────
R2_CSS = r"""
.dash{width:960px;height:148px;border-radius:5px 5px 2px 2px;
  background:linear-gradient(180deg,color-mix(in srgb,var(--bezel) 76%,white) 0,var(--bezel) 8px,var(--bezel) 130px,color-mix(in srgb,var(--bezel) 65%,black) 100%);
  box-shadow:inset 0 2px 0 rgb(255 255 255/.14),inset 0 -2px 0 rgb(0 0 0/.5),inset 1px 0 0 rgb(255 255 255/.06),inset -1px 0 0 rgb(255 255 255/.06);
  display:flex;gap:8px;padding:8px 10px 6px}
.dash.fold{width:648px}
.zone{position:relative;height:134px;border-radius:3px;flex:none}
.lz{width:204px;padding:6px 8px;display:flex;flex-direction:column;justify-content:space-between;
  background:linear-gradient(180deg,color-mix(in srgb,var(--bezel) 72%,black),color-mix(in srgb,var(--bezel) 88%,black));
  box-shadow:inset 0 1px 3px rgb(0 0 0/.7),inset 0 -1px 0 rgb(255 255 255/.08)}
.ign-row{height:58px;display:flex;align-items:center;justify-content:space-between}
.ignbox{display:block;flex:none}
.ign-sep{width:1px;height:46px;background:rgb(0 0 0/.55);box-shadow:1px 0 0 rgb(255 255 255/.07)}
.zone-groove{height:2px;background:rgb(0 0 0/.6);box-shadow:0 1px 0 rgb(255 255 255/.08);margin:2px 0}
.veh-keys{height:36px;display:flex;align-items:center;gap:4px;padding:0 1px}
.mz{width:416px;display:flex;flex-direction:column;justify-content:space-between}
.telltale{height:24px;border-radius:3px;background:var(--lamp-bg);padding:0 8px;display:flex;align-items:center;justify-content:space-between;
  box-shadow:inset 0 2px 3px rgb(0 0 0/.85),0 1px 0 rgb(255 255 255/.08)}
.tsep{display:block;width:1px;height:14px;background:rgb(255 255 255/.12)}
.lamps{display:flex;align-items:center;gap:14px}
.cruise{display:flex;align-items:center;gap:3px;border:1px solid transparent;padding:0 3px;height:18px}
.cluster{position:relative;height:60px;border-radius:3px;background:var(--face);
  box-shadow:inset 0 3px 6px rgb(0 0 0/.72),inset 0 -1px 0 rgb(255 255 255/.08),0 0 0 1px rgb(0 0 0/.6)}
.csvg{position:absolute;left:0;top:0}
.ink{fill:var(--ink)} .inkdim{fill:var(--ink-dim)} .fred{fill:var(--redline)}
.key{fill:var(--key-ink)} .keylit{fill:var(--lamp)} .keydim{fill:var(--ink-dim)}
.sink{stroke:var(--ink)} .sinkdim{stroke:var(--ink-dim)} .sred{stroke:var(--redline)} .red{stroke:var(--redline)}
.sdim{stroke:color-mix(in srgb,var(--ink-dim) 45%,transparent)} .skey{stroke:var(--key-ink)}
.needle{fill:var(--needle);stroke:var(--needle-stroke);stroke-width:0.65;stroke-linejoin:round}
.nbase{fill:var(--needle);stroke:var(--needle-stroke);stroke-width:0.55}
.nshadow{fill:rgb(0 0 0/.38)}
.hubedge{stroke:rgb(0 0 0/.6);stroke-width:1}
.cylring{fill:color-mix(in srgb,var(--bezel) 55%,black);stroke:rgb(0 0 0/.6);stroke-width:1}
.keyhead{fill:color-mix(in srgb,var(--key-face) 70%,white);stroke:rgb(0 0 0/.55);stroke-width:1}
.keyhole{fill:var(--lamp-bg);stroke:rgb(255 255 255/.22);stroke-width:0.8}
.wire1{stroke:var(--needle)} .wire2{stroke:var(--ink-dim)}
.tbezel{stroke:rgb(0 0 0/.65);stroke-width:1}
.tslot{fill:var(--lamp-bg);stroke:rgb(255 255 255/.08);stroke-width:0.8}
.tlampring{fill:var(--lamp-bg);stroke:rgb(0 0 0/.6);stroke-width:1}
.tlamp{fill:var(--lamp)} .tlamp-off{fill:var(--lamp-bg)}
.leveredge{stroke:rgb(0 0 0/.6);stroke-width:0.8}
.lcd{height:44px;border-radius:3px;background:var(--lcd-bg);color:var(--lcd-ink);padding:3px 10px;
  box-shadow:inset 0 2px 4px rgb(0 0 0/.72),0 1px 0 rgb(255 255 255/.08);
  display:flex;flex-direction:column;justify-content:space-between}
.l1{display:flex;align-items:center;gap:7px;height:18px}
.l2{display:flex;justify-content:space-between;height:18px}
.lcd-fold{height:44px;display:flex;align-items:center;gap:6px}
.lcd.pill{flex:1;height:44px;flex-direction:row;align-items:center;justify-content:space-between;padding:0 12px}
.rz{width:304px;padding:8px;display:flex;flex-direction:column;justify-content:space-between;
  background:linear-gradient(180deg,color-mix(in srgb,var(--bezel) 72%,black),color-mix(in srgb,var(--bezel) 88%,black));
  box-shadow:inset 0 1px 3px rgb(0 0 0/.7),inset 0 -1px 0 rgb(255 255 255/.08)}
.row{height:34px;display:flex;align-items:center;gap:4px}
.tag{margin-right:2px}
.sp{flex:1}
.fader{position:relative;width:72px;height:34px;flex:none}
.fader .tr{position:absolute;left:2px;right:2px;top:15px;height:4px;border-radius:2px;background:var(--lamp-bg);box-shadow:0 1px 0 rgb(255 255 255/.08)}
.kb{position:relative;width:10px;height:20px;border-radius:2px;
  background:linear-gradient(180deg,color-mix(in srgb,var(--key-face) 60%,white),var(--key-face) 45%,color-mix(in srgb,var(--key-face) 60%,black));
  box-shadow:0 1px 2px rgb(0 0 0/.75)}
.kb::after{content:"";position:absolute;left:2px;right:2px;top:9px;height:2px;background:var(--key-ink)}
.k{position:relative;border:0;border-radius:3px;color:var(--key-ink);font:700 14px/1 "MDADSans",sans-serif;
  display:flex;align-items:center;justify-content:center;padding:6px 4px 0;flex:none;white-space:nowrap}
.k.nolmp{padding-top:0}
.k.up{background:linear-gradient(180deg,color-mix(in srgb,var(--key-face) 78%,white) 0,var(--key-face) 35%,color-mix(in srgb,var(--key-face) 74%,black) 100%);
  box-shadow:0 2px 0 color-mix(in srgb,var(--key-face) 40%,black),0 3px 3px rgb(0 0 0/.5),inset 0 1px 0 rgb(255 255 255/.18)}
.k.up:not(.nolmp):not(.danger) .kc{opacity:.72}
.k.dn{background:linear-gradient(180deg,color-mix(in srgb,var(--key-face) 62%,black) 0,color-mix(in srgb,var(--key-face) 86%,black) 42%,var(--key-face) 100%);
  box-shadow:inset 0 2px 4px rgb(0 0 0/.8),0 1px 0 rgb(255 255 255/.10)}
.k .kc{display:flex;align-items:center;gap:3px}
.lmp{position:absolute;left:50%;top:4px;width:16px;height:3px;margin-left:-8px;border-radius:1px;background:var(--lamp-bg);
  box-shadow:0 0 0 1px rgb(0 0 0/.35)}
.k.danger{background:var(--danger-surface);color:var(--danger);
  box-shadow:inset 0 0 0 1px var(--danger),0 2px 0 rgb(0 0 0/.65),0 3px 3px rgb(0 0 0/.5)}
.k.danger .lmp,.k.primary .lmp{width:24px;margin-left:-12px}
.k.primary .kc,.k.full .kc{opacity:1!important}
.gl{display:block;font-weight:700;text-align:center;font-variant-numeric:tabular-nums}
.gframe{display:block;width:15px;height:18px;border:1px solid #fff;border-radius:2px}
"""

R2_LAMPS = ("engine", "batt", "door", "bulb", "fuel")
R2_GEARS = ("P", "R", "N", "1", "2", "3", "4", "5", "6", "7", "8")
R2_GEAR_PITCH = 16   # 檔位排固定格距：最多 11 格（P R N＋前進 8 檔）
R2_BAND = (16.0, 216.0)
R2_SPD_MAX = {"kmh": 120, "mph": 80}
R2_FUEL = (307.0, 51.0, 38.0, 52.0)   # cx, cy, r, 半角
R2_BATT = (381.0, 51.0, 36.0, 46.0)


def toggle_svg(on, uid):
    """引擎電門撥桿（V2）：ON／OFF 兩張烘好的狀態圖（含 RUN 燈與上下印字的亮暗）。印字 9 px。"""
    g = ['<defs>'
         f'<linearGradient id="tg{uid}" x1="0" y1="0" x2="0" y2="1">'
         '<stop offset="0" style="stop-color:color-mix(in srgb,var(--key-face) 55%,white)"/>'
         '<stop offset="1" style="stop-color:color-mix(in srgb,var(--key-face) 55%,black)"/></linearGradient>'
         f'<linearGradient id="tl{uid}" x1="0" y1="0" x2="1" y2="0">'
         '<stop offset="0" style="stop-color:color-mix(in srgb,var(--key-face) 20%,white)"/>'
         '<stop offset="0.55" style="stop-color:color-mix(in srgb,var(--key-face) 65%,white)"/>'
         '<stop offset="1" style="stop-color:color-mix(in srgb,var(--key-face) 60%,black)"/></linearGradient></defs>']
    g.append(text(5, 13, "ENG", 9, "key", 700, "start"))
    g.append('<circle cx="14" cy="29" r="5" class="tlampring"/>')
    g.append(f'<circle cx="14" cy="29" r="3.5" class="{"tlamp" if on else "tlamp-off"}"/>')
    g.append(text(5, 46, "RUN", 9, "keylit" if on else "keydim", 700, "start"))
    g.append(text(62, 6, "ON", 9, "key" if on else "keydim", 700, "middle"))
    g.append(f'<rect x="41" y="12" width="42" height="34" rx="3" fill="url(#tg{uid})" class="tbezel"/>')
    g.append('<rect x="51" y="16" width="22" height="26" rx="2" class="tslot"/>')
    g.append(text(62, 52.5, "OFF", 9, "keydim" if on else "key", 700, "middle"))
    g.append(f'<circle cx="62" cy="30" r="7.5" fill="url(#tg{uid})" class="cylring"/>')
    if on:
        g.append('<rect x="60" y="16" width="6.5" height="14" rx="3" class="nshadow"/>')
        g.append(f'<rect x="58" y="14" width="8" height="15" rx="3.5" fill="url(#tl{uid})" class="leveredge"/>')
        g.append(f'<ellipse cx="62" cy="15" rx="4" ry="2.6" fill="url(#tl{uid})" class="leveredge"/>')
    else:
        g.append('<rect x="60" y="31" width="6.5" height="14" rx="3" class="nshadow"/>')
        g.append(f'<rect x="58" y="31" width="8" height="15" rx="3.5" fill="url(#tl{uid})" class="leveredge"/>')
        g.append(f'<ellipse cx="62" cy="45" rx="4" ry="2.6" fill="url(#tl{uid})" class="leveredge"/>')
    return f'<svg width="92" height="58" viewBox="0 0 92 58">{"".join(g)}</svg>'


def r2_cluster(unit):
    """橫帶＋扇形儀表窗錶面（不含游標、指針、軸心蓋、巡航上限三角、加油口三角）。
    review-v2／v3：時速帶數字 9.5→12 px、轉速數字 9→10 px、RPM／x1000 放到 9 px。"""
    g = []
    ov = []
    x0, x1 = R2_BAND
    mx = R2_SPD_MAX[unit]
    sx = lambda v: x0 + (v / mx) * (x1 - x0)
    g.append(f'<line x1="{f(x0)}" y1="20" x2="{f(x1)}" y2="20" class="sinkdim" stroke-width="1"/>')
    if unit == "kmh":
        for v in range(0, 121, 5):
            xv = sx(v)
            if v % 20 == 0:
                g.append(f'<line x1="{f(xv)}" y1="11" x2="{f(xv)}" y2="20" class="sink" stroke-width="1.8"/>')
                g.append(text(xv, 27.5, v, 12))
            elif v % 10 == 0:
                g.append(f'<line x1="{f(xv)}" y1="14" x2="{f(xv)}" y2="20" class="sink" stroke-width="1.2"/>')
            else:
                g.append(f'<line x1="{f(xv)}" y1="16.5" x2="{f(xv)}" y2="20" class="sinkdim" stroke-width="0.9"/>')
    else:   # mph 0–80：每 10 數字、每 5 短刻度
        for v in range(0, 81, 5):
            xv = sx(v)
            if v % 10 == 0:
                g.append(f'<line x1="{f(xv)}" y1="11" x2="{f(xv)}" y2="20" class="sink" stroke-width="1.8"/>')
                g.append(text(xv, 27.5, v, 12))
            else:
                g.append(f'<line x1="{f(xv)}" y1="15" x2="{f(xv)}" y2="20" class="sink" stroke-width="1.1"/>')
    g.append(text(242, 20, "km/h" if unit == "kmh" else "mph", 10))
    g.append('<line x1="10" y1="34" x2="262" y2="34" class="sdim" stroke-width="1"/>')
    rx = lambda v: x0 + (v / 7.0) * (x1 - x0)
    g.append(f'<rect x="{f(rx(6))}" y="38" width="{f(rx(7) - rx(6))}" height="3.5" class="red"/>')
    g.append(f'<line x1="{f(x0)}" y1="45" x2="{f(x1)}" y2="45" class="sinkdim" stroke-width="1"/>')
    for i in range(0, 15):
        v = i / 2.0
        xv = rx(v)
        cls_l = "sred" if v >= 6 else "sink"
        if i % 2 == 0:
            g.append(f'<line x1="{f(xv)}" y1="38" x2="{f(xv)}" y2="45" class="{cls_l}" stroke-width="1.8"/>')
            g.append(text(xv, 53, int(v), 10, "fred" if v >= 6 else "ink", 700))
        else:
            g.append(f'<line x1="{f(xv)}" y1="41.5" x2="{f(xv)}" y2="45" class="{cls_l}" stroke-width="1.1"/>')
    g.append(text(242, 43, "RPM", 9, "ink", 700))
    g.append(text(242, 52.5, "x1000", 9, "inkdim", 600))
    g.append('<line x1="267" y1="5" x2="267" y2="55" class="sdim" stroke-width="1"/>')

    fcx, fcy, fr, fs = R2_FUEL
    fang = lambda v: -fs + v * 2 * fs
    g.append(f'<path d="{arc(fcx, fcy, fr - 2, fang(0), fang(1))}" class="sinkdim" stroke-width="1" fill="none"/>')
    g.append(f'<path d="{arc(fcx, fcy, fr - 4.5, fang(0), fang(0.15))}" class="red" stroke-width="4" fill="none"/>')
    for i in range(0, 5):
        v = i / 4.0
        g.append(tick(fcx, fcy, fr - 2, fr - (9 if i % 2 == 0 else 6), fang(v), "sred" if v < 0.15 else "sink",
                      1.6 if i % 2 == 0 else 1.1))
    ex, ey = pol(fcx, fcy, fr - 13, -fs - 4)
    fx, fy = pol(fcx, fcy, fr - 13, fs + 4)
    g.append(text(ex - 2, ey + 2, "E", 9, "fred", 700))
    g.append(text(fx + 2, fy + 2, "F", 9, "ink", 700))
    ov.append(ico_at(fcx - 9, 36, "fuel", 11))
    g.append('<line x1="347" y1="8" x2="347" y2="52" class="sdim" stroke-width="0.8"/>')
    bcx, bcy, br, bs = R2_BATT
    bang = lambda v: -bs + v * 2 * bs
    g.append(f'<path d="{arc(bcx, bcy, br - 2, bang(0), bang(1))}" class="sinkdim" stroke-width="1" fill="none"/>')
    g.append(f'<path d="{arc(bcx, bcy, br - 4.5, bang(0), bang(0.22))}" class="red" stroke-width="4" fill="none"/>')
    for i in range(0, 5):
        v = i / 4.0
        g.append(tick(bcx, bcy, br - 2, br - (8.5 if i % 2 == 0 else 5.5), bang(v), "sred" if v < 0.22 else "sink",
                      1.6 if i % 2 == 0 else 1.1))
    bx0, by0 = pol(bcx, bcy, br - 12, -bs - 3)
    bx1, by1 = pol(bcx, bcy, br - 12, bs + 3)
    g.append(text(bx0 - 2, by0 + 2, "-", 10, "fred", 700))
    g.append(text(bx1 + 2, by1 + 2, "+", 10, "ink", 700))
    ov.append(ico_at(bcx - 8, 35, "bat_full", 12, rot=90))
    return f'<svg class="csvg" width="416" height="60" viewBox="0 0 416 60">{"".join(g)}</svg>{"".join(ov)}'


def r2_panel(name, v):
    fold = v.get("fold", False)
    lz = (f'<div class="zone lz"><div class="ign-row">'
          f'<div class="ignbox" data-c="k:key">{ignition_svg("r2", v.get("ign", "ON"), "cyl-" + name)}</div>'
          f'<i class="ign-sep"></i>'
          f'<div class="ignbox" data-c="k:eng">{toggle_svg(v.get("tog", True), name)}</div></div>'
          f'<div class="zone-groove"></div><div class="veh-keys">'
          + "".join(key(v, k, ico(CAR_ICON[k], 18), 34, 34) for k in CARKEYS) + '</div></div>')
    tell = (f'<div class="telltale" data-c="telltale">'
            f'{ph("gears", R2_GEAR_PITCH * len(R2_GEARS), 18)}<i class="tsep"></i>'
            f'<div class="lamps">' + "".join(ph(f"wl:{k}", 18, 18) for k in R2_LAMPS) + '</div><i class="tsep"></i>'
            f'<div class="cruise" data-c="cruise">{ph("ccIcon", 15, 15)}{ph("txt:ccv", 18, 16)}</div></div>')
    clus = f'<div class="cluster" data-c="cluster">{r2_cluster(v.get("unit", "kmh"))}</div>'
    if fold:
        lcd = (f'<div class="lcd-fold" data-c="lcdfold"><div class="lcd pill" data-c="lcd">'
               f'<div class="l1" style="flex:1">{ph("dot", 9, 9)}{ph("txt:status", "flex", 18)}</div>'
               f'{ph("txt:time", 48, 18)}</div>'
               + key(v, "fold", ico("expand_less", 18), 34, 34, lamp=False) + '</div>')
    else:
        lcd = (f'<div class="lcd" data-c="lcd"><div class="l1">{ph("dot", 9, 9)}{ph("txt:status", "flex", 18)}</div>'
               f'<div class="l2">{ph("txt:cap", 88, 18)}{ph("txt:time", 100, 18)}{ph("txt:eta", 108, 18)}</div></div>')
    mz = f'<div class="zone mz" data-c="mz">{tell}{clus}{lcd}</div>'
    if fold:
        return f'<div class="dash fold" data-p="{name}">{lz}{mz}</div>'
    main_cls = "danger" if v.get("main") == "danger" else "primary"
    detour = '<span class="sp"></span>'
    if v.get("detour"):   # v["detour"]＝"up"／"down"（key() 用 v[kid] 判斷按下）
        detour = key(v, "detour", ph("lbl:detour", 36, 14), 44, 34, cls="full")
    vol_icon = "vol_on" if v.get("k") == "down" else "vol_off"
    rz = ('<div class="zone rz"><div class="row">'
          + key(v, "main", ph("lbl:main", 110, 14), 126, 34, cls=main_cls) + detour
          + key(v, "chain", ico("route", 18) + ph("lbl:chain", 43, 14), 72, 34, lamp=False)
          + key(v, "home", ico("home", 18), 34, 34, lamp=False) + '</div><div class="row">'
          + '<span class="ph tag" data-c="txt:tag" style="width:28px;height:20px"></span>'
          + key(v, "g1", ph("lbl:g1", 24, 14), 32, 34) + key(v, "g2", ph("lbl:g2", 24, 14), 32, 34)
          + key(v, "g3", ph("lbl:g3", 24, 14), 32, 34) + key(v, "g4", ph("lbl:g4", 38, 14), 46, 34)
          + '<span class="sp"></span>'
          + key(v, "theme", ico("palette", 18), 30, 34, lamp=False)
          + key(v, "fold", ico("expand_more", 18), 30, 34, lamp=False) + '</div><div class="row">'
          + key(v, "zombie", ico("zombie", 18), 30, 34) + key(v, "corpse", ico("corpse", 18), 30, 34)
          + key(v, "auto", ico("detour", 18), 30, 34) + key(v, "animal", ico("animal", 18), 30, 34)
          + key(v, "speed", ico("speedinfo", 18), 30, 34) + '<span class="sp"></span>'
          + key(v, "vol", ico(vol_icon, 18), 30, 34)
          + '<div class="fader" data-c="volume"><i class="tr" data-c="track"></i></div></div></div>')
    return f'<div class="dash" data-p="{name}">{lz}{mz}{rz}</div>'


# R2 平移游標（烘好顏色、描邊與陰影的 cell；viewBox 的 x 以游標中線為 0）
R2_LN = (("lnSpd", 6.5, 22.5, 6, 19), ("lnRpm", 37.5, 48.0, 37, 13))   # 名稱, 針頂 y, 針底 y, cell 頂 y, cell 高
R2_FSIDE = (("triL", ((1, 3), (4.6, 0.5), (4.6, 5.5)), 6, 6, (-20, -18)),
            ("triR", ((5, 3), (1.4, 0.5), (1.4, 5.5)), 6, 6, (-4, -18)))   # 相對油量錶心 (307,51) 的左上角


def linear_needle_svg(y0, y1, top, h):
    d = f"M-1.5 {f(y1)} L-0.75 {f(y0)} L0.75 {f(y0)} L1.5 {f(y1)}Z"
    return (f'<svg width="8" height="{h}" viewBox="-4 {top} 8 {h}">'
            f'<g transform="translate(1.2 1.2)"><path d="{d}" class="nshadow"/></g>'
            f'<path d="{d}" class="needle"/>'
            f'<rect x="-2.4" y="{f(y1 - 2)}" width="4.8" height="3.2" rx="1" class="nbase"/></svg>')


def r2_over():
    o = [cell("hub", hub_svg(3.8, "h1")), cell("knob", '<i class="kb" style="display:block"></i>', "pad3")]
    o += [cell(n, linear_needle_svg(y0, y1, top, h)) for n, y0, y1, top, h in R2_LN]
    o.append(cell("capTri", '<svg width="10" height="10" viewBox="-5 3 10 10"><path d="M0 11 L-3.8 4.5 L3.8 4.5 Z" '
                            'class="sink" fill="none" stroke-width="1.4" stroke-linejoin="round"/></svg>'))
    o += [cell(f"wl_{k}", ico(LAMP_ICON[k], 18), "white") for k in R2_LAMPS]
    o += [cell(f"st_{k}", css_dot(9 if k == "ring" else 8, k), "white") for k in ("dot", "ring", "sq")]
    o.append(cell("st_tri", ico("st_tri", 9), "white"))
    o.append(cell("ccIcon", ico("cruise", 15), "white"))
    o += [cell(n, tri_svg(p, w, h), "white") for n, p, w, h, _ in R2_FSIDE]
    o += [cell(f"gd_{g}", f'<span class="gl" style="width:12px;height:14px;font-size:12px;line-height:14px">{g}</span>', "white")
          for g in R2_GEARS]
    o += [cell(f"gc_{g}", f'<span class="gl" style="width:13px;height:16px;font-size:14px;line-height:16px">{g}</span>', "white")
          for g in R2_GEARS]
    o.append(cell("gFrame", '<i class="gframe"></i>', "white"))
    return f'<div class="dash over" data-p="over">{"".join(o)}</div>'


R2_VARIANTS = (
    ("shell", {}),
    ("down", {"k": "down", "detour": "down"}),
    ("blind", {"k": "blind"}),
    ("alt", {"main": "danger", "ign": "OFF", "tog": False, "unit": "mph", "detour": "up"}),
    ("ign_empty", {"ign": "EMPTY"}),
    ("ign_wire", {"ign": "WIRE"}),
    ("fold", {"fold": True}),
    ("fold_down", {"fold": True, "k": "down"}),
)

STYLES = {
    "r1": (R1_CSS, r1_panel, r1_over, R1_VARIANTS),
    "r2": (R2_CSS, r2_panel, r2_over, R2_VARIANTS),
}

MEASURE_JS = r"""
document.fonts.ready.then(()=>{const out={};
document.querySelectorAll('[data-p]').forEach(p=>{const b=p.getBoundingClientRect();const m={_panel:[b.x,b.y,b.width,b.height]};
p.querySelectorAll('[data-c]').forEach(e=>{const r=e.getBoundingClientRect();m[e.dataset.c]=[r.x-b.x,r.y-b.y,r.width,r.height];});
out[p.dataset.p]=m;});
const pre=document.createElement('pre');pre.id='rects';pre.style.display='none';pre.textContent=JSON.stringify(out);document.body.appendChild(pre);});
"""


def page(style, tone, scale):
    """一頁：該款所有變體面板＋over 面板。回傳 (html, 頁寬, 頁高, 面板順序)。"""
    css, panel, over, variants = STYLES[style]
    Ctx.scale = scale
    _URI.clear()
    panels = [panel(n, v) for n, v in variants] + [over()]
    font = FONT.as_uri()
    html = (f'<!DOCTYPE html><html><head><meta charset="utf-8"><style>'
            f'@font-face{{font-family:"MDADSans";src:url("{font}") format("truetype");font-weight:100 900;font-display:block}}'
            f'{tone_css(tone)}{BASE_CSS % {"m": MARGIN, "g": PANEL_GAP}}{css}</style></head><body>'
            + "".join(panels) + f'<script>{MEASURE_JS}</script></body></html>')
    names = [n for n, _ in variants] + ["over"]
    return html, names


def page_size(style):
    n = len(STYLES[style][3])
    return 960 + 2 * MARGIN, MARGIN + n * (148 + PANEL_GAP) + 220   # over 面板高度另量；多留 220


if __name__ == "__main__":
    out = Path(sys.argv[sys.argv.index("--out") + 1]) if "--out" in sys.argv else HERE.parents[1] / "temp/dash-retro/html"
    out.mkdir(parents=True, exist_ok=True)
    for st in STYLES:
        for tn in TONES:
            h, _ = page(st, tn, 1)
            (out / f"{st}-{tn}.html").write_text(h, encoding="utf-8", newline="")
    print("寫出", out)
