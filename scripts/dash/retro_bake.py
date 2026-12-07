"""復古款 R1／R2 烘圖：retro_gen 的分層 HTML → 無頭 Edge 1x／2x 截圖 → 裁切 → 打包圖集 → PNG＋版面 JSON。

輸出
- MOD .../media/ui/MinidoracatAutoDrive/dash/r1_<tone>_<1x|2x>.png、r2_…（每色調一張圖集，共 16 張）
- 同目錄 r_needle.png、r_needle_edge.png、r_captri.png（純白單張，Lua 畫時乘色、旋轉）
- scripts/dash/spec/r1.json、r2.json（只寫 1x 座標；2x 圖集的格子座標恰好 ×2）

用法（repo 根目錄）：python scripts/dash/retro_bake.py
build_dash.py 會 import 本檔呼叫 main([])，回傳 0＝成功。
"""
import json
import math
import re
import subprocess
import sys
import tempfile
from concurrent.futures import ThreadPoolExecutor
from pathlib import Path

from PIL import Image, ImageChops, ImageDraw

HERE = Path(__file__).resolve().parent
sys.path.insert(0, str(HERE))
import retro_gen as G  # noqa: E402

ROOT = HERE.parents[1]
OUT = ROOT / "MOD/MinidoracatAutoDriveFor42/Contents/mods/MinidoracatAutoDriveFor42/42/media/ui/MinidoracatAutoDrive/dash"
SPEC = HERE / "spec"
EDGE_CANDIDATES = ("C:/Program Files (x86)/Microsoft/Edge/Application/msedge.exe",
                   "C:/Program Files/Microsoft/Edge/Application/msedge.exe")
ATLAS_W = 1024   # 1x 圖集寬；2x 為 2048
GAP = 2          # 格子間距（1x）；每格四邊外擴 1 px 複製邊緣像素，防雙線性取樣滲到隔壁
SS = 8           # 單張貼圖超取樣倍數


def edge_exe():
    for p in EDGE_CANDIDATES:
        if Path(p).exists():
            return p
    raise SystemExit("找不到 Microsoft Edge（msedge.exe）")


def run_edge(args):
    return subprocess.run([edge_exe(), "--headless=new", "--disable-gpu", "--hide-scrollbars",
                           "--virtual-time-budget=8000", *args], capture_output=True, text=True,
                          encoding="utf-8", errors="replace", timeout=180)


def measure(html_path):
    """dump-dom 取頁尾 script 量好的矩形：{面板名: {data-c: [x, y, w, h]（相對面板）, "_panel": 面板在頁上的矩形}}。"""
    r = run_edge(["--dump-dom", html_path.as_uri()])
    m = re.search(r'<pre id="rects"[^>]*>(.*?)</pre>', r.stdout, re.S)
    if not m:
        raise SystemExit(f"量不到版面：{html_path}\n{r.stderr[-800:]}")
    return json.loads(m.group(1).replace("&quot;", '"').replace("&amp;", "&"))


def screenshot(html_path, png, scale, height):
    # 平行跑的 Edge 各給一個 profile，避免共用預設 profile 互相干擾
    run_edge([f"--user-data-dir={png.with_suffix('.profile')}", "--default-background-color=00000000", f"--screenshot={png}",
              f"--window-size={960 + 2 * G.MARGIN},{height}", f"--force-device-scale-factor={scale}",
              html_path.as_uri()])
    im = Image.open(png).convert("RGBA")
    im.load()
    return im


def ri(r):
    """量到的矩形取整數（版面都是整數寬高；R2 燈列 space-between 會有半像素，取最近）。"""
    return [round(v) for v in r]


def grow_left(r, px):
    """矩形右緣不動、左緣往左擴 px（靠右對齊的標籤拿左邊的空隙）。"""
    return [r[0] - px, r[1], r[2] + px, r[3]]


def kx(r):
    """按鍵裁切框：凸起鍵的投影往下 3 px、按下鍵的內陰影與亮邊都在鍵內外 1–2 px，所以左右各擴 2、下擴 5。"""
    x, y, w, h = ri(r)
    return [x - 2, y, w + 4, h + 5]


# ── 各款要裁哪些格子 ──────────────────────────────────────────────────
R1_KEYS = ("eng", "door", "lamp", "radio", "heat", "trunk", "main", "g1", "g2", "g3", "g4", "chain", "home",
           "zombie", "corpse", "auto", "animal", "speed", "vol", "theme", "fold")
R2_KEYS = ("door", "lamp", "radio", "heat", "trunk", "main", "detour", "chain", "home", "g1", "g2", "g3", "g4",
           "theme", "fold", "zombie", "corpse", "auto", "animal", "speed", "vol")
SPLIT = {"r1": 540, "r2": 638}   # 底圖左右拆塊的位置（收合版只換右半）
FOLD_W = {"r1": 686, "r2": 648}


def cell_plan(style, M):
    """回傳 {cell 名: (面板名, [x, y, w, h])}，座標相對面板（1x）。"""
    s, a, fo = M["shell"], M["alt"], M["fold"]
    sp = SPLIT[style]
    plan = {"shellL": ("shell", [0, 0, sp, 148]), "shellR": ("shell", [sp, 0, 960 - sp, 148]),
            "mainDanger": ("alt", kx(s["k:main"]))}
    for st, pn in (("ON", "shell"), ("OFF", "alt"), ("EMPTY", "ign_empty"), ("WIRE", "ign_wire")):
        plan["ign_" + st] = (pn, ri(M[pn]["k:key"]))
    for kid in (R1_KEYS if style == "r1" else R2_KEYS):
        plan["dn_" + kid] = ("down", kx(s["k:" + kid]) if kid != "detour" else kx(M["down"]["k:detour"]))
    for kid in G.CARKEYS:
        plan["bl_" + kid] = ("blind", ri(M["blind"]["k:" + kid]))
    plan["dnF_fold"] = ("fold_down", kx(fo["k:fold"]))
    if style == "r1":
        gx, gy = ri(s["gz"])[:2]
        plan["face_kmh"] = ("shell", [gx + 128, gy, 132, 132])
        plan["face_mph"] = ("alt", [gx + 128, gy, 132, 132])
        x, y, w, h = ri(a["soft"])
        plan["soft"] = ("alt", [x - 1, y - 1, w + 2, h + 2])
        plan["foldR"] = ("fold", [sp, 0, FOLD_W["r1"] - sp, 148])
    else:
        cx, cy = ri(s["cluster"])[:2]
        plan["face_kmh"] = ("shell", [cx, cy, 266, 34])
        plan["face_mph"] = ("alt", [cx, cy, 266, 34])
        plan["detour"] = ("alt", kx(a["k:detour"]))
        plan["tog_on"] = ("shell", ri(s["k:eng"]))
        plan["tog_off"] = ("alt", ri(a["k:eng"]))
        mx = ri(fo["mz"])[0]
        ly = ri(fo["lcdfold"])[1]
        plan["foldLcd"] = ("fold", [mx, ly, 416, 148 - ly])
        plan["foldEdge"] = ("fold", [sp, 0, FOLD_W["r2"] - sp, 148])
    for k, r in M["over"].items():
        if k.startswith("cell:"):
            plan[k[5:]] = ("over", ri(r))
    return plan


def pack(plan):
    """shelf 打包（依高度由大到小）。回傳 ({cell: [x, y, w, h]}, 圖集高)。座標 1x。"""
    order = sorted(plan, key=lambda k: (-plan[k][1][3], -plan[k][1][2], k))
    pos, x, y, row = {}, GAP // 2, GAP // 2, 0
    for k in order:
        w, h = plan[k][1][2:]
        if x + w + GAP // 2 > ATLAS_W:
            x, y, row = GAP // 2, y + row + GAP, 0
        pos[k] = [x, y, w, h]
        x += w + GAP
        row = max(row, h)
    used = y + row + GAP // 2
    hgt = 1 << math.ceil(math.log2(used))
    return pos, hgt


def crop_cell(shots, M, pn, rect, scale):
    px, py = M[pn]["_panel"][:2]
    x, y, w, h = rect
    return shots.crop(((px + x) * scale, (py + y) * scale, (px + x + w) * scale, (py + y + h) * scale))


def blank_cells(shots, M, plan, scale):
    """每格都有可見內容；全透明＝Edge 截圖時頁面下方的圖塊還沒畫完（重負載時偶發）。"""
    return [k for k, (pn, r) in plan.items() if crop_cell(shots, M, pn, r, scale).getchannel("A").getextrema()[1] == 0]


def compose(shots, M, plan, pos, hgt, scale):
    atlas = Image.new("RGBA", (ATLAS_W * scale, hgt * scale), (0, 0, 0, 0))
    e = scale   # 外擴寬度＝1 個 1x 像素
    for k, (pn, r) in plan.items():
        im = crop_cell(shots, M, pn, r, scale)
        ax, ay = pos[k][0] * scale, pos[k][1] * scale
        W, H = im.size
        atlas.paste(im.crop((0, 0, W, 1)).resize((W, e)), (ax, ay - e))
        atlas.paste(im.crop((0, H - 1, W, H)).resize((W, e)), (ax, ay + H))
        atlas.paste(im.crop((0, 0, 1, H)).resize((e, H)), (ax - e, ay))
        atlas.paste(im.crop((W - 1, 0, W, H)).resize((e, H)), (ax + W, ay))
        for cx_, cy_, sx, sy in ((0, 0, -e, -e), (W - 1, 0, W, -e), (0, H - 1, -e, H), (W - 1, H - 1, W, H)):
            atlas.paste(im.crop((cx_, cy_, cx_ + 1, cy_ + 1)).resize((e, e)), (ax + sx, ay + sy))
        atlas.paste(im, (ax, ay))
    return atlas


# ── 單張貼圖 ───────────────────────────────────────────────────────────
NEEDLE_TEX = (16, 128)   # 寬（垂直軸向的寬）、高（沿軸向）
NEEDLE_PADX, NEEDLE_PADY = 3, 4
EDGE_PX = 2.5            # 描邊環寬（貼圖像素）
CAPTRI_K = 4             # 巡航三角貼圖：每 1x 設計像素 4 個貼圖像素


def needle_textures():
    """指針本體與描邊環：上窄下寬的梯形（底寬 10、尖寬 0.375×底寬），尖朝貼圖上方（v=0）。"""
    W, H = NEEDLE_TEX
    base = W - 2 * NEEDLE_PADX
    tip = base * 0.375
    c = W / 2
    poly = [(c - base / 2, H - NEEDLE_PADY), (c - tip / 2, NEEDLE_PADY), (c + tip / 2, NEEDLE_PADY),
            (c + base / 2, H - NEEDLE_PADY)]
    sp = [(x * SS, y * SS) for x, y in poly]
    fill = Image.new("L", (W * SS, H * SS), 0)
    ImageDraw.Draw(fill).polygon(sp, fill=255)
    grow = Image.new("L", (W * SS, H * SS), 0)
    d = ImageDraw.Draw(grow)
    d.polygon(sp, fill=255)
    rw = EDGE_PX * SS
    d.line(sp + [sp[0]], fill=255, width=round(2 * rw), joint="curve")
    for x, y in sp:
        d.ellipse((x - rw, y - rw, x + rw, y + rw), fill=255)
    ring = ImageChops.subtract(grow, fill)

    def white(mask):
        m = mask.resize((W, H), Image.BOX)
        im = Image.new("RGBA", (W, H), (255, 255, 255, 0))
        im.putalpha(m)
        return im
    return white(fill), white(ring)


def captri_geom(r):
    """R1 速度表巡航上限三角（空心、尖朝軸心）：設計稿尖在 r−4.5、底在 r+2 ±4°，描邊 1.5。
    回傳 (貼圖, 寬, u0, u1)：u 是沿指針軸離軸心的距離（1x）。"""
    half = (r + 2) * math.sin(math.radians(4))
    pad = 1.5
    u0, u1 = r - 4.5 - pad, r + 2 + pad
    w = 2 * (half + pad)
    K = CAPTRI_K
    TW, TH = round(w * K), round((u1 - u0) * K)
    big = Image.new("L", (TW * SS // 2, TH * SS // 2), 0)
    k = SS // 2 * K
    pts = [(w / 2, (u1 - (r - 4.5))), (w / 2 - half, (u1 - (r + 2))), (w / 2 + half, (u1 - (r + 2)))]
    sp = [(x * k, y * k) for x, y in pts]
    d = ImageDraw.Draw(big)
    sw = 1.5 * k
    d.line(sp + [sp[0]], fill=255, width=round(sw), joint="curve")
    for x, y in sp:
        d.ellipse((x - sw / 2, y - sw / 2, x + sw / 2, y + sw / 2), fill=255)
    m = big.resize((TW, TH), Image.BOX)
    im = Image.new("RGBA", (TW, TH), (255, 255, 255, 0))
    im.putalpha(m)
    return im, round(w, 3), round(u0, 3), round(u1, 3)


def needle_quad(length, tail, base):
    """把設計的指針（長 length、尾 tail、底寬 base）對到 r_needle.png 的四邊形參數。"""
    W, H = NEEDLE_TEX
    tex_base = W - 2 * NEEDLE_PADX
    k = base / tex_base                       # 設計像素／貼圖像素（垂直軸向）
    along = (length + tail) / (H - 2 * NEEDLE_PADY)
    return {"w": round(W * k, 3), "u0": round(-tail - NEEDLE_PADY * along, 3),
            "u1": round(length + NEEDLE_PADY * along, 3)}


# ── JSON ───────────────────────────────────────────────────────────────
def at(plan, name):
    return {"cell": name, "at": plan[name][1][:2]}


def label(M, lid, size=14, **kw):
    d = {"rect": ri(M["shell"]["lbl:" + lid]), "size": size, "ink": "keyInk", "align": "c", "downDy": 2}
    d.update(kw)
    return d


def key_target(M, plan, kid, lamp=True, lbl=None):
    v = M["shell"]
    t = {"id": kid, "rect": ri(v["k:" + kid]), "down": at(plan, "dn_" + kid)}
    if lamp:
        t["lamp"] = ri(v["lmp:" + kid])
    if kid in G.CARKEYS:
        t["blind"] = at(plan, "bl_" + kid)
    if lbl:
        t["label"] = lbl
    return t


def tip(tid, rect, **kw):
    d = {"id": tid, "rect": [round(v) for v in rect], "tip": True}
    d.update(kw)
    return d


def ign_states(plan):
    return {s: at(plan, "ign_" + s) for s in ("ON", "OFF", "EMPTY", "WIRE")}


# 寫進 JSON 的 "_notes"：底線開頭的鍵 build_dash.py 不轉進 Lua，所以可以寫中文（契約的 notes 欄）
NOTES = [
    "座標一律是 1x 像素、相對面板左上角；2x 圖集的格子座標恰好 ×2（atlas.cells 只寫 1x）。",
    "角度：度、0 朝正上、順時針為正；值 v 對到 a0 + clamp(v/max,0,1)*(a1-a0)。max 是表時依目前單位取 max[unit]。",
    "旋轉貼圖四邊形：dir=(sin a,-cos a)、nrm=(cos a,sin a)，P(u,s)=pivot+dir*u+nrm*s；"
    "TL=P(u1,-w/2) TR=P(u1,+w/2) BR=P(u0,+w/2) BL=P(u0,-w/2)，UV 依序 (0,0)(1,0)(1,1)(0,1)。",
    "畫序：base → faces[單位] → targets 的 states／cell／down／alt／blind → lamps → glyphs → gears／cruise → "
    "texts 與鍵上 label → 鍵燈（亮才畫）→ caps／needles（陰影、edge、本體）／sliders → volume 填色與滑塊 → hubs。",
    "白色格子（lamps、glyphs、gears 字形與框、fside、cruise 圖示、r_needle／r_needle_edge／r_captri）乘上指定 token 色；其餘照原色畫。",
    "down：按下時把 down.cell 畫在 down.at，蓋掉凸起樣子；鍵 rect、lamp rect 不動，鍵上 Lua 文字下移 label.downDy。鍵上圖示已烘在格子裡。",
    "blind：車上沒有該設備的車況鍵，畫 blind.cell，不畫 label、不亮燈、不可按。",
    "lamp：鍵燈槽暗色已烘；亮時用 lampInk（預設 lamp；主鈕危險態用 alt.danger.lampInk）填滿 lamp rect。",
    "label.upAlpha：R2 有燈鍵凸起時文字 α（按下為 1）；鍵上圖示的 α 已烘好。",
    "texts：Lua 用遊戲字型；size 為像素；align l／c／r 對齊 rect；有 labelInk 的欄位先畫標籤（巡航上限／行車時間／預計剩餘，labelInk）"
    "再隔 gap 畫值（ink），標籤＋值當一組照 align 對齊；follow＝接在該欄文字實際寬度後面 gap 處（trip 接 status）；alpha 缺省為 1。",
    "detour 目標只在受阻時存在（when=blocked）；R1 顯示時 LCD 文字右端裁在 clipWhenDetour。",
    "states：鎖芯（ON／OFF／EMPTY／WIRE）與 R2 引擎撥桿（ON／OFF）整塊烘好，永遠畫目前狀態那格。",
    "指針陰影：needle 貼圖塗黑、偏移 shadow[1..2]、α shadow[3]；描邊用 edgeInk[色調]＝(token, α)，再畫本體 ink。",
    "hubs：所有指針畫完後，格子中心對準 pivot。sliders／knob：格子左上＝(x - ax, y)，x 依值線性內插 x0..x1。",
    "volume：軌道從 track.x 填到滑塊中心（語音開＝fillInk、關＝mutedInk）；滑塊中心 x = x0 + v*(x1-x0)。",
    "gears（R2）：order 逐格、每格寬 pitch，只畫車上有的檔（P R N＋前進檔數），從槽左邊排起；非目前檔畫 dim 格（dimInk α dimAlpha）、"
    "目前檔畫 cur 格＋frame（curInk）；格子在每格內水平、垂直置中。",
    "cruise（R2）：開＝on 色並畫 1px 框（frameOn），關＝off 色 α offAlpha。",
    "glyphs.status：依狀態取 cells[dot|ring|sq|tri]，置中畫在 rect；glyphs.cc（R1）開＝on、關＝off；fside 只畫加油口那一側。",
    "lamps（警示燈）：亮＝on token（引擎預設 danger，其餘 warn，Lua 可依嚴重度改）、熄＝off token α offAlpha，圖示置中畫在 rect。",
    "tip=true 的目標只給滑鼠提示用，不可按；鍵 rect 同時是點擊區。",
    "語音鍵：凸起＝語音關（vol_off 圖示）、按下＝語音開（vol_on），兩種圖示分別烘在 shell 與 down 格子。",
]


def r1_spec(M, plan, cap):
    s, fo = M["shell"], M["fold"]
    gx, gy = s["gz"][:2]
    P = lambda cx, cy: [round(gx + cx, 2), round(gy + cy, 2)]
    spd_piv, rpm_piv = P(*G.R1_SPEEDO[:2]), P(*G.R1_TACH[:2])
    fuel_piv = P(G.R1_FUEL[0], G.R1_FUEL[1] + 8)
    bat_piv = P(G.R1_BATT[0], G.R1_BATT[1] + 8)
    ml = ri(s["minilcd"])

    eng = key_target(M, plan, "eng")
    cars = [key_target(M, plan, k) for k in G.CARKEYS]
    key = {"id": "key", "rect": ri(s["k:key"]), "states": ign_states(plan), "tip": True}
    tips = [tip("bat", [gx + 272, gy + 70, 56, 56]), tip("fuel", [gx + 272, gy + 6, 56, 56]),
            tip("gear", [ml[0], ml[1], 22, ml[3]]), tip("cc", [ml[0] + 22, ml[1], ml[2] - 22, ml[3]])]
    main = key_target(M, plan, "main", lbl=label(M, "main"))
    main["alt"] = {"danger": dict(at(plan, "mainDanger"), ink="danger", lampInk="danger")}
    soft = ri(M["alt"]["soft"])
    full_t = [key, eng] + cars + [
        main,
        key_target(M, plan, "g1", lbl=label(M, "g1")), key_target(M, plan, "g2", lbl=label(M, "g2")),
        key_target(M, plan, "g3", lbl=label(M, "g3")), key_target(M, plan, "g4", lbl=label(M, "g4")),
        key_target(M, plan, "chain", lamp=False, lbl=label(M, "chain", align="l")),
        key_target(M, plan, "home", lamp=False),
        key_target(M, plan, "zombie"), key_target(M, plan, "corpse"), key_target(M, plan, "auto"),
        key_target(M, plan, "animal"), key_target(M, plan, "speed"),
        key_target(M, plan, "vol"),
        {"id": "volume", "rect": ri(s["volume"])},
        key_target(M, plan, "theme", lamp=False), key_target(M, plan, "fold", lamp=False),
        {"id": "detour", "rect": soft, "when": "blocked", "cell": {"cell": "soft", "at": plan["soft"][1][:2]},
         "label": {"rect": ri(M["alt"]["lbl:detour"]), "size": 12, "ink": "lcdInk", "align": "c", "downDy": 0}},
        tip("status", s["txt:status"]), tip("cap", s["txt:cap"]), tip("eta", s["txt:eta"]),
    ] + tips
    fold_t = [key, eng] + cars + [
        {"id": "fold", "rect": ri(fo["k:fold"]), "down": at(plan, "dnF_fold")},
        tip("status", fo["lcd"]),
    ] + tips

    lamps = [{"id": k, "rect": ri(s["wl:" + k]), "cell": "wl_" + k, "on": "danger" if k == "engine" else "warn",
              "off": "inkDim", "offAlpha": 0.32} for k in G.R1_LAMPS]

    def glyphs(v):
        return [
            {"id": "status", "rect": ri(v["dot"]), "cells": {k: "st_" + k for k in ("dot", "ring", "sq", "tri")},
             "ink": "lcdInk"},
            {"id": "cc", "rect": ri(s["ccIcon"]), "cell": "ccIcon", "on": "lcdInk", "off": "lcdInkDim"},
            {"id": "fside", "ink": "ink",
             "left": {"cell": "triL", "at": P(G.R1_FUEL[0] + G.R1_FSIDE[0][4][0], G.R1_FUEL[1] + G.R1_FSIDE[0][4][1])},
             "right": {"cell": "triR", "at": P(G.R1_FUEL[0] + G.R1_FSIDE[1][4][0], G.R1_FUEL[1] + G.R1_FSIDE[1][4][1])}},
        ]

    mini = [{"id": "gear", "rect": ri(s["txt:gear"]), "size": 14, "ink": "lcdInk", "align": "l"},
            {"id": "ccv", "rect": ri(s["txt:ccv"]), "size": 14, "ink": "lcdInk", "off": "lcdInkDim", "align": "r"}]
    full_x = [{"id": "status", "rect": ri(s["txt:status"]), "size": 16, "ink": "lcdInk", "align": "l"},
              {"id": "trip", "follow": "status", "gap": 14, "size": 16, "ink": "lcdInk", "align": "l"},
              {"id": "cap", "rect": ri(s["txt:cap"]), "size": 14, "ink": "lcdInk", "labelInk": "lcdInkDim", "gap": 5, "align": "l"},
              {"id": "time", "rect": ri(s["txt:time"]), "size": 14, "ink": "lcdInk", "labelInk": "lcdInkDim", "gap": 5, "align": "l"},
              {"id": "eta", "rect": ri(s["txt:eta"]), "size": 14, "ink": "lcdInk", "labelInk": "lcdInkDim", "gap": 5, "align": "l"},
              # 檔位標籤靠右、往左吃掉到主鈕的空隙（英、法、西、葡、日的四字標籤才放得下；中文「檔位」右移約 2 px）
              {"id": "tag", "rect": grow_left(ri(s["txt:tag"]), 6), "size": 14, "ink": "keyInk", "alpha": 0.7, "align": "r"}] + mini
    fold_x = [{"id": "status", "rect": ri(fo["txt:status"]), "size": 16, "ink": "lcdInk", "align": "l"},
              {"id": "time", "rect": ri(fo["txt:time"]), "size": 14, "ink": "lcdInk", "labelInk": "lcdInkDim", "gap": 5, "align": "l"}] + mini

    def nd(nid, piv, length, tail, base, a, mx):
        return {"id": nid, "pivot": piv, "len": length, "tail": tail, "base": base, "a0": -a, "a1": a, "max": mx,
                "quad": needle_quad(length, tail, base), "tex": "needle", "edge": "needleEdge", "ink": "needle",
                "shadow": [1.2, 1.8, 0.35]}

    rs, rt = G.R1_SPEEDO[2], G.R1_TACH[2]
    needles = [nd("rpm", rpm_piv, rt - 7, 10, 3.2, 120, 7), nd("spd", spd_piv, rs - 6, 9, 3.2, 120, G.R1_SPD_MAX),
               nd("fuel", fuel_piv, G.R1_FUEL[2] - 9, 5, 2.6, G.R1_SMALL, 1),
               nd("bat", bat_piv, G.R1_BATT[2] - 9, 5, 2.6, G.R1_SMALL, 1)]
    _, cw, cu0, cu1 = cap
    caps = [{"id": "cap", "pivot": spd_piv, "a0": -120, "a1": 120, "max": G.R1_SPD_MAX, "tex": "captri",
             "quad": {"w": cw, "u0": cu0, "u1": cu1}, "ink": "ink"}]
    hubs = [{"cell": "hubT", "pivot": rpm_piv}, {"cell": "hubS", "pivot": spd_piv},
            {"cell": "hubM", "pivot": fuel_piv}, {"cell": "hubM", "pivot": bat_piv}]
    fd, tr = ri(s["volume"]), ri(s["track"])
    volume = {"rect": fd, "track": tr, "x0": fd[0], "x1": fd[0] + fd[2], "fillInk": "lamp", "mutedInk": "lampBg",
              "knob": {"cell": "knob", "ax": 8, "y": fd[1] + 6 - 3}}
    faces = {u: at(plan, "face_" + u) for u in ("kmh", "mph")}
    common = {"faces": faces, "lamps": lamps, "needles": needles, "caps": caps, "hubs": hubs}
    return {
        "full": dict(common, size=[960, 148], base=[at(plan, "shellL"), at(plan, "shellR")], targets=full_t,
                     glyphs=glyphs(s), texts=full_x, volume=volume, clipWhenDetour=soft[0] - 6),
        "fold": dict(common, size=[FOLD_W["r1"], 148], base=[at(plan, "shellL"), at(plan, "foldR")], targets=fold_t,
                     glyphs=glyphs(fo), texts=fold_x),
    }


def r2_spec(M, plan):
    s, a, fo = M["shell"], M["alt"], M["fold"]
    cl = ri(s["cluster"])
    P = lambda x, y: [round(cl[0] + x, 2), round(cl[1] + y, 2)]
    fuel_piv, bat_piv = P(*G.R2_FUEL[:2]), P(*G.R2_BATT[:2])
    key = {"id": "key", "rect": ri(s["k:key"]), "states": ign_states(plan), "tip": True}
    eng = {"id": "eng", "rect": ri(s["k:eng"]), "states": {"ON": at(plan, "tog_on"), "OFF": at(plan, "tog_off")}}
    up = 0.72
    gear = ri(s["gears"])
    tips = [tip("fuel", [cl[0] + 267, cl[1], 80, 60]), tip("bat", [cl[0] + 347, cl[1], 69, 60]),
            tip("gear", gear), tip("cc", s["cruise"])]
    main = key_target(M, plan, "main", lbl=label(M, "main"))
    main["alt"] = {"danger": dict(at(plan, "mainDanger"), ink="danger", lampInk="danger")}
    det = {"id": "detour", "rect": ri(a["k:detour"]), "when": "blocked", "cell": at(plan, "detour"),
           "down": at(plan, "dn_detour"), "lamp": ri(a["lmp:detour"]),
           "label": {"rect": ri(a["lbl:detour"]), "size": 14, "ink": "keyInk", "align": "c", "downDy": 2}}
    carkeys = [key_target(M, plan, k) for k in G.CARKEYS]
    full_t = [key, eng] + carkeys + [
        main, det,
        key_target(M, plan, "chain", lamp=False, lbl=label(M, "chain", align="l")),
        key_target(M, plan, "home", lamp=False),
    ] + [key_target(M, plan, g, lbl=label(M, g, upAlpha=up)) for g in ("g1", "g2", "g3", "g4")] + [
        key_target(M, plan, "theme", lamp=False), key_target(M, plan, "fold", lamp=False),
    ] + [key_target(M, plan, k) for k in ("zombie", "corpse", "auto", "animal", "speed", "vol")] + [
        {"id": "volume", "rect": ri(s["volume"])},
        tip("status", s["txt:status"]), tip("cap", s["txt:cap"]), tip("eta", s["txt:eta"]),
    ] + tips
    fold_t = [key, eng] + carkeys + [
        {"id": "fold", "rect": ri(fo["k:fold"]), "down": at(plan, "dnF_fold")}, tip("status", fo["lcd"]),
    ] + tips

    lamps = [{"id": k, "rect": ri(s["wl:" + k]), "cell": "wl_" + k, "on": "danger" if k == "engine" else "warn",
              "off": "inkDim", "offAlpha": 0.26} for k in G.R2_LAMPS]
    fx, fy = G.R2_FUEL[:2]
    fside = {"id": "fside", "ink": "ink",
             "left": {"cell": "triL", "at": P(fx + G.R2_FSIDE[0][4][0], fy + G.R2_FSIDE[0][4][1])},
             "right": {"cell": "triR", "at": P(fx + G.R2_FSIDE[1][4][0], fy + G.R2_FSIDE[1][4][1])}}

    def glyphs(v):
        return [{"id": "status", "rect": ri(v["dot"]), "cells": {k: "st_" + k for k in ("dot", "ring", "sq", "tri")},
                 "ink": "lcdInk"}, fside]

    cr = ri(s["cruise"])
    cruise = {"rect": cr, "icon": {"cell": "ccIcon", "rect": ri(s["ccIcon"])}, "text": {"rect": ri(s["txt:ccv"]), "size": 14},
              "on": "lamp", "off": "keyInk", "offAlpha": 0.48, "frameOn": True}
    gears = {"rect": gear, "pitch": G.R2_GEAR_PITCH, "order": list(G.R2_GEARS),
             "dim": {g: "gd_" + g for g in G.R2_GEARS}, "cur": {g: "gc_" + g for g in G.R2_GEARS},
             "frame": "gFrame", "dimInk": "inkDim", "dimAlpha": 0.65, "curInk": "lamp"}
    full_x = [{"id": "status", "rect": ri(s["txt:status"]), "size": 14, "ink": "lcdInk", "align": "l"},
              {"id": "trip", "follow": "status", "gap": 11, "size": 14, "ink": "lcdInk", "align": "l"},
              {"id": "cap", "rect": ri(s["txt:cap"]), "size": 14, "ink": "lcdInk", "labelInk": "lcdInkDim", "gap": 4, "align": "l"},
              {"id": "time", "rect": ri(s["txt:time"]), "size": 14, "ink": "lcdInk", "labelInk": "lcdInkDim", "gap": 4, "align": "c"},
              {"id": "eta", "rect": ri(s["txt:eta"]), "size": 14, "ink": "lcdInk", "labelInk": "lcdInkDim", "gap": 4, "align": "r"},
              # 檔位標籤靠右、往左吃到電量表右邊的隔線（德、俄也放得下）
              {"id": "tag", "rect": grow_left(ri(s["txt:tag"]), 12), "size": 14, "ink": "keyInk", "alpha": 1, "align": "r"}]
    fold_x = [{"id": "status", "rect": ri(fo["txt:status"]), "size": 14, "ink": "lcdInk", "align": "l"},
              {"id": "time", "rect": ri(fo["txt:time"]), "size": 14, "ink": "lcdInk", "align": "r"}]

    def nd(nid, piv, length, tail, base, ang):
        return {"id": nid, "pivot": piv, "len": length, "tail": tail, "base": base, "a0": -ang, "a1": ang, "max": 1,
                "quad": needle_quad(length, tail, base), "tex": "needle", "edge": "needleEdge", "ink": "needle",
                "shadow": [1.1, 1.4, 0.38]}

    needles = [nd("fuel", fuel_piv, G.R2_FUEL[2] - 5, 4, 2.8, G.R2_FUEL[3]),
               nd("bat", bat_piv, G.R2_BATT[2] - 5, 4, 2.8, G.R2_BATT[3])]
    x0, x1 = round(cl[0] + G.R2_BAND[0], 2), round(cl[0] + G.R2_BAND[1], 2)
    sliders = [{"id": "spd", "cell": "lnSpd", "x0": x0, "x1": x1, "y": cl[1] + G.R2_LN[0][3], "ax": 4, "max": G.R2_SPD_MAX},
               {"id": "rpm", "cell": "lnRpm", "x0": x0, "x1": x1, "y": cl[1] + G.R2_LN[1][3], "ax": 4, "max": 7},
               {"id": "cap", "cell": "capTri", "x0": x0, "x1": x1, "y": cl[1] + 3, "ax": 5, "max": G.R2_SPD_MAX}]
    hubs = [{"cell": "hub", "pivot": fuel_piv}, {"cell": "hub", "pivot": bat_piv}]
    fd, tr = ri(s["volume"]), ri(s["track"])
    volume = {"rect": fd, "track": tr, "x0": fd[0], "x1": fd[0] + fd[2], "fillInk": "lamp", "mutedInk": "lampBg",
              "knob": {"cell": "knob", "ax": 8, "y": fd[1] + 7 - 3}}
    faces = {u: at(plan, "face_" + u) for u in ("kmh", "mph")}
    common = {"faces": faces, "lamps": lamps, "needles": needles, "sliders": sliders, "hubs": hubs,
              "gears": gears, "cruise": cruise}
    return {
        "full": dict(common, size=[960, 148], base=[at(plan, "shellL"), at(plan, "shellR")], targets=full_t,
                     glyphs=glyphs(s), texts=full_x, volume=volume),
        "fold": dict(common, size=[FOLD_W["r2"], 148],
                     base=[at(plan, "shellL"), at(plan, "foldLcd"), at(plan, "foldEdge")], targets=fold_t,
                     glyphs=glyphs(fo), texts=fold_x),
    }


def bake_style(style, work, cap):
    # 版面量一次（色調、倍率不影響版面）
    html, names = G.page(style, "amber", 1)
    hp = work / f"{style}-measure.html"
    hp.write_text(html, encoding="utf-8", newline="")
    M = measure(hp)
    missing = [n for n in names if n not in M]
    if missing:
        raise SystemExit(f"{style} 量不到面板：{missing}")
    ov = M["over"]["_panel"]
    height = round(ov[1] + ov[3] + G.MARGIN)
    plan = cell_plan(style, M)
    pos, hgt = pack(plan)
    if hgt > 1024:
        raise SystemExit(f"{style} 圖集太高：{hgt}")

    jobs = []
    for tone in G.TONES:
        for scale in (1, 2):
            html, _ = G.page(style, tone, scale)
            hp = work / f"{style}-{tone}-{scale}.html"
            hp.write_text(html, encoding="utf-8", newline="")
            jobs.append((tone, scale, hp, work / f"{style}-{tone}-{scale}.png"))

    def shoot(j):
        for _ in range(3):
            im = screenshot(j[2], j[3], j[1], height)
            blank = blank_cells(im, M, plan, j[1])
            if not blank:
                return im
            print(f"{style} {j[0]} {j[1]}x 截圖有 {len(blank)} 格沒畫完（{blank[0]}…），重截")
        raise SystemExit(f"{style} {j[0]} {j[1]}x 重截 3 次仍有空白格子：{blank}")

    with ThreadPoolExecutor(4) as ex:
        shots = list(ex.map(shoot, jobs))
    files = {}
    for (tone, scale, _, _), im in zip(jobs, shots):
        if im.size != ((960 + 2 * G.MARGIN) * scale, height * scale):
            raise SystemExit(f"{style} {tone} {scale}x 截圖尺寸不對：{im.size}")
        atlas = compose(im, M, plan, pos, hgt, scale)
        fn = f"{style}_{tone}_{scale}x.png"
        atlas.save(OUT / fn, optimize=True)
        files.setdefault(tone, {})[f"{scale}x"] = fn

    spec = {
        "schema": 1, "id": style,
        "_notes": NOTES,
        "atlas": {"files": files, "w": ATLAS_W, "h": hgt, "gap": GAP, "cells": {k: pos[k] for k in sorted(pos)}},
        "singles": {"needle": {"file": "r_needle.png", "size": list(NEEDLE_TEX)},
                    "needleEdge": {"file": "r_needle_edge.png", "size": list(NEEDLE_TEX)}},
        "edgeInk": {t: list(G.needle_edge(t)) for t in G.TONES},
    }
    if style == "r1":
        spec["singles"]["captri"] = {"file": "r_captri.png", "size": list(cap[0].size)}
        spec["variants"] = r1_spec(M, plan, cap)
    else:
        spec["variants"] = r2_spec(M, plan)
    txt = json.dumps(spec, ensure_ascii=False, indent=1)   # 只有 _notes 是中文；其餘值 build_dash.py 會擋非 ASCII
    (SPEC / f"{style}.json").write_text(txt + "\n", encoding="utf-8", newline="")
    return hgt, len(plan)


def main(argv=None):
    OUT.mkdir(parents=True, exist_ok=True)
    needle, edge = needle_textures()
    needle.save(OUT / "r_needle.png", optimize=True)
    edge.save(OUT / "r_needle_edge.png", optimize=True)
    cap = captri_geom(G.R1_SPEEDO[2])
    cap[0].save(OUT / "r_captri.png", optimize=True)
    with tempfile.TemporaryDirectory(prefix="mdad-retro-") as td:
        for style in ("r1", "r2"):
            hgt, n = bake_style(style, Path(td), cap)
            print(f"retro {style}: {n} cells, atlas {ATLAS_W}x{hgt} / {ATLAS_W * 2}x{hgt * 2}")
    total = sum(p.stat().st_size for p in OUT.glob("r[12]_*_*x.png"))
    print(f"retro atlases: {total / 1024:.0f} KiB")
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
