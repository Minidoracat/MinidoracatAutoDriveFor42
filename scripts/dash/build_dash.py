# -*- coding: utf-8 -*-
"""新儀表的產生器：scripts/dash/spec/*.json → media/lua/client/MDAD_DashSpec.lua（MDADDash.SPEC），
以及現代款共用的幾張白色遮罩貼圖（dash/m_*.png）。

用法（repo 根目錄）：
    python scripts/dash/build_dash.py              # 烘現代款貼圖、復古圖集（retro_bake.main），再產生 Lua
    python scripts/dash/build_dash.py --spec-only  # 只產生 Lua
    python scripts/dash/build_dash.py --check      # 不寫檔；Lua 和規格不一致或貼圖缺檔就 exit 1（verify_local 用）

規格格式見 scripts/dash/spec/SCHEMA.md。鍵名 `_` 開頭的欄位不輸出；色值 `#RRGGBB` 轉成 {r,g,b,a}。
"""
import json
import os
import re
import sys

HERE = os.path.dirname(os.path.abspath(__file__))
REPO = os.path.dirname(os.path.dirname(HERE))
SPEC = os.path.join(HERE, "spec")
MEDIA = os.path.join(REPO, "MOD", "MinidoracatAutoDriveFor42", "Contents", "mods", "MinidoracatAutoDriveFor42",
                     "42", "media")
OUT = os.path.join(MEDIA, "lua", "client", "MDAD_DashSpec.lua")
DASH = os.path.join(MEDIA, "ui", "MinidoracatAutoDrive", "dash")
# 現代款貼圖（Lua 端 MDAD_DashModern.lua 用同一組名稱）
MODERN_TEX = ("m_ring_1x", "m_ring_2x", "m_strip", "m_box_1x", "m_box_2x", "m_boxf_1x", "m_boxf_2x")
SS = 8  # 超取樣倍數
HEX = re.compile(r"^#([0-9A-Fa-f]{6})$")
IDENT = re.compile(r"^[A-Za-z_][A-Za-z0-9_]*$")
LUA_WORDS = {"and", "break", "do", "else", "elseif", "end", "false", "for", "function", "if", "in", "local",
             "nil", "not", "or", "repeat", "return", "then", "true", "until", "while"}


def num(v):
    if isinstance(v, bool):
        return "true" if v else "false"
    if isinstance(v, int):
        return str(v)
    s = f"{v:.4f}".rstrip("0").rstrip(".")
    return s if s not in ("", "-0") else "0"


def lua(v, ind=""):
    if isinstance(v, bool) or isinstance(v, (int, float)):
        return num(v)
    if v is None:
        return "nil"
    if isinstance(v, str):
        m = HEX.match(v)
        if m:
            h = m.group(1)
            r, g, b = (int(h[i:i + 2], 16) / 255 for i in (0, 2, 4))
            return f"{{ r = {num(r)}, g = {num(g)}, b = {num(b)}, a = 1 }}"
        if not v.isascii():
            raise SystemExit(f"非 ASCII 字串（Lua 字串常值只准 ASCII）：{v!r}")
        return '"' + v.replace("\\", "\\\\").replace('"', '\\"') + '"'
    nxt = ind + " "
    if isinstance(v, list):
        if all(isinstance(x, (int, float, str)) and not (isinstance(x, str) and HEX.match(x)) for x in v):
            return "{ " + ", ".join(lua(x) for x in v) + " }"
        return "{\n" + "".join(f"{nxt}{lua(x, nxt)},\n" for x in v) + ind + "}"
    if isinstance(v, dict):
        items = [(k, x) for k, x in v.items() if not k.startswith("_")]
        if not items:
            return "{}"
        parts = []
        for k, x in items:
            key = k if IDENT.match(k) and k not in LUA_WORDS else f'["{k}"]'
            parts.append(f"{nxt}{key} = {lua(x, nxt)},\n")
        return "{\n" + "".join(parts) + ind + "}"
    raise SystemExit(f"不支援的型別 {type(v)}")


def generate():
    names = sorted(f for f in os.listdir(SPEC) if f.endswith(".json"))
    tones = None
    styles = {}
    for f in names:
        with open(os.path.join(SPEC, f), encoding="utf-8") as fh:
            d = json.load(fh)
        if f == "tones.json":
            tones = d
        else:
            sid = d.get("id")
            if not sid:
                raise SystemExit(f"{f} 缺 id")
            styles[sid.upper()] = d  # Lua 端用 HUDTheme 的代號 A..E、R1、R2（復古 JSON 的 id 是小寫）
    if tones is None:
        raise SystemExit("缺 spec/tones.json")
    body = ["-- MDAD_DashSpec.lua -- 產生檔，不要手改：scripts/dash/build_dash.py 由 scripts/dash/spec/*.json 產生",
            "-- （verify_local 檢查兩邊一致）。格式見 scripts/dash/spec/SCHEMA.md。",
            "if not MDADDash then return end -- MDAD_Dash.lua 沒載成功：不建半套（HUD 退回四主題）",
            "MDADDash.SPEC = {",
            f" tones = {lua(tones, ' ')},"]
    for sid in sorted(styles):
        key = sid if IDENT.match(sid) else f'["{sid}"]'
        body.append(f" {key} = {lua(styles[sid], ' ')},")
    body.append("}")
    return "\n".join(body) + "\n"

def _alpha_png(mask):
    from PIL import Image
    out = Image.new("RGBA", mask.size, (255, 255, 255, 0))
    out.putalpha(mask)
    return out


def modern_textures():
    """回傳 {名稱: PIL.Image}。全部純白＋alpha，Lua 端染色。"""
    from PIL import Image, ImageDraw
    res = {}
    for sc in (1, 2):
        # A 款環的底環：設計 112x112、r 48、線寬 8，從 135 度順時針掃 270 度（PIL arc 角度＝SVG：0 東、順時針）
        n = 112 * sc * SS
        im = Image.new("L", (n, n), 0)
        c, r, w = n / 2, 48 * sc * SS, 8 * sc * SS
        ImageDraw.Draw(im).arc((c - r - w / 2, c - r - w / 2, c + r + w / 2, c + r + w / 2), 135, 135 + 270,
                               fill=255, width=int(w))
        res[f"m_ring_{sc}x"] = _alpha_png(im.resize((112 * sc, 112 * sc), Image.LANCZOS))
        # 28x28 圖示鈕：1 px 邊框、圓角 6（box）與實心圓角（boxf）
        n = 28 * sc * SS
        for name, fill in (("m_box", False), ("m_boxf", True)):
            im = Image.new("L", (n, n), 0)
            d = ImageDraw.Draw(im)
            if fill:
                d.rounded_rectangle((0, 0, n - 1, n - 1), radius=6 * sc * SS, fill=255)
            else:
                d.rounded_rectangle((0, 0, n - 1, n - 1), radius=6 * sc * SS, outline=255, width=sc * SS)
            res[f"{name}_{sc}x"] = _alpha_png(im.resize((28 * sc, 28 * sc), Image.LANCZOS))
    # 值弧分段用的徑向條：寬 4（切向）x 高 20（徑向）＝設計 10 px：線寬 8＋兩側各 1 px 羽化（切片 0 實證 1）
    strip = Image.new("L", (4, 20), 0)
    for y in range(20):
        d = (y + 0.5) / 2.0
        a = max(0.0, min(1.0, 4.5 - abs(d - 5.0)))
        for x in range(4):
            strip.putpixel((x, y), int(round(a * 255)))
    res["m_strip"] = _alpha_png(strip)
    assert set(res) == set(MODERN_TEX), sorted(res)
    return res


def write_modern():
    os.makedirs(DASH, exist_ok=True)
    for name, im in modern_textures().items():
        im.save(os.path.join(DASH, name + ".png"))



def main(argv=None):
    argv = sys.argv[1:] if argv is None else argv
    text = generate()
    if "--check" in argv:
        bad = []
        cur = open(OUT, encoding="utf-8", newline="").read() if os.path.exists(OUT) else None
        if cur != text:
            bad.append("MDAD_DashSpec.lua 和 scripts/dash/spec 不一致：跑 python scripts/dash/build_dash.py --spec-only")
        bad += [f"缺 dash/{n}.png：跑 python scripts/dash/build_dash.py" for n in MODERN_TEX
                if not os.path.exists(os.path.join(DASH, n + ".png"))]
        for b in bad:
            print(b)
        if not bad:
            print(f"MDAD_DashSpec.lua 與 spec 一致，現代款貼圖 {len(MODERN_TEX)} 張齊全")
        return 1 if bad else 0
    if "--spec-only" not in argv:
        write_modern()
        if "--modern-only" in argv:
            print(f"現代款貼圖 {len(MODERN_TEX)} 張")
            return 0
        sys.path.insert(0, HERE)
        import retro_bake
        rc = retro_bake.main([])
        if rc:
            return rc
        text = generate()  # 烘圖會改寫 r1.json／r2.json
    with open(OUT, "w", encoding="utf-8", newline="") as fh:
        fh.write(text)
    print(f"寫入 {os.path.relpath(OUT, REPO)}（{len(text)} bytes）")
    return 0


if __name__ == "__main__":
    sys.exit(main())
