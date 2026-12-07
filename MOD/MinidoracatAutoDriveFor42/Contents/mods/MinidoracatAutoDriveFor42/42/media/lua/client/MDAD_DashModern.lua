-- MDAD_DashModern.lua — 新儀表現代款（A–E）的繪製。版面、熱區、車況讀取在 MDAD_Dash.lua；本檔只照節點樹的
-- 快取欄位畫（每幀不配置 table／closure、不讀遊戲狀態，環的轉速與時速例外：每幀兩個純量讀取）。
-- 外觀規則：temp/stitch-dash-1206/brief-v3.md「現代款：每種樣子怎麼畫」與各款 *-states.html 的 CSS。
-- 圓角用 UI 框架的 Skin（9-slice，MinidoracatUI V1.lua）；框架不在時退成直角（fail-soft）。
-- 值弧用貼圖 drawPolygon 分段（切片 0 實證 1：純色多邊形有鋸齒、羽化貼圖沒有），每段 5 度。

if not MDADDash then return end -- MDAD_Dash.lua 沒載成功：不建半套（HUD 退回四主題）
local D = MDADDash
local M = {}
D.Modern = M

local floor, max, min, cos, sin = math.floor, math.max, math.min, math.cos, math.sin
local RAD = math.pi / 180
local TEX = "media/ui/MinidoracatAutoDrive/dash/"
local ARC0, ARC = 135, 270 -- 環從 135 度（左下）順時針掃 270 度
local STEP = 5

-- 圖示鈕的樣子（brief-v3「每種樣子怎麼畫」）：c＝圖示色、ul＝底線（1 全寬、0.5 半寬靠左）、badge＝右上徽記
M.ST = {
    off = { c = "muted" },
    on = { c = "accent", ul = 1 },
    ok = { c = "ok", ul = 1 },
    acc = { c = "accent" },
    half = { c = "accent", ul = 0.5 },
    warn = { c = "warn", ul = 1, badge = "badge_warn" },
    warn0 = { c = "warn", ul = 1 },
    bad = { c = "danger", ul = 1, badge = "badge_err" },
}
-- 這幾顆是車況燈：受損閃爍時跟著閃（原版閃的是 V 鍵底色）
M.LAMP = { eng = true, key = true, bat = true, door = true, lamp = true, radio = true, heat = true, trunk = true }

-- ib 的 v → 狀態、圖示（s＝面板的車況表 p._dv）
M.IB = {
    eng = function(p, s) return s.eng, "engine" end,
    key = function(p, s) return s.key, s.keyIcon end,
    bat = function(p, s) return s.bat, s.batIcon end,
    door = function(p, s) return s.door, s.doorIcon end,
    lamp = function(p, s) return s.lamp, "lamp" end,
    radio = function(p, s) return s.radio, "radio" end,
    heat = function(p, s) return s.heat, "heat" end,
    trunk = function(p, s) return s.trunk, "trunk" end,
    zombie = function(p) return p._zombieOn and "on" or "off", "zombie" end,
    corpse = function(p) return p._corpseOn and "on" or "off", "corpse" end,
    auto = function(p) return p._dAuto and "on" or "off", "reroute" end,
    animal = function(p) return p._dAnimal and "on" or "off", "animal" end,
    speed = function(p) return p._speedPin and "on" or "off", "speedinfo" end,
    home = function(p) return "off", "home" end,
    vol = function(p) return p._voiceOn and "on" or "off", p._voiceOn and "vol_on" or "vol_off" end,
    theme = function() return "off", "palette" end,
    fold = function() return "off", "expand_more" end,
    unfold = function() return "off", "expand_less" end,
}

local tex = {}
local function T(name)
    local t = tex[name]
    if t == nil then
        t = getTexture(TEX .. name .. ".png") or false
        tex[name] = t
    end
    return t or nil
end
M.tex = T
-- 圖示貼圖另一張快取（以短名為鍵）：每幀拼 "i_" .. name 會配置字串
local itex = {}
local function icon(name)
    local t = itex[name]
    if t == nil then
        t = getTexture(TEX .. "i_" .. name .. ".png") or false
        itex[name] = t
    end
    return t or nil
end

local function skin()
    local ui = MinidoracatUI and MinidoracatUI.v1
    return ui and ui.API_MAJOR == 1 and ui.Skin or nil
end

local SHAPE = { [3] = "round3", [6] = "round6", [10] = "round10", [20] = "round20" }

local function fillR(p, x, y, w, h, c, r, a)
    local sk = r and r > 0 and skin()
    if sk then return sk.fill(p, x, y, w, h, c, SHAPE[r], a) end
    p:drawRect(x, y, w, h, (c.a or 1) * (a or 1), c.r, c.g, c.b)
end

local function borderR(p, x, y, w, h, c, r, a)
    local sk = r and r > 0 and skin()
    if sk then return sk.border(p, x, y, w, h, c, SHAPE[r], a) end
    p:drawRectBorder(x, y, w, h, (c.a or 1) * (a or 1), c.r, c.g, c.b)
end
M.fillR, M.borderR = fillR, borderR

local function text(p, str, x, y, font, z, c, a)
    p.javaObject:DrawText(font, str, x, y, z, c.r, c.g, c.b, (c.a or 1) * (a or 1))
end

-- 文字在節點框內垂直置中（字型實際行高 × 縮放）
local function textY(p, n, font, z)
    return n.y + floor((n.H - getTextManager():getFontHeight(font) * z) / 2 + 0.5)
end

local function img(p, t, x, y, w, h, c, a)
    if t then p:drawTextureScaled(t, x, y, w, h, (c.a or 1) * (a or 1), c.r, c.g, c.b) end
end

-- 1x／2x 貼圖：S>1.05 用 2x（切片 0 實證 4）
local PICK = { m_ring = { "m_ring_1x", "m_ring_2x" }, m_box = { "m_box_1x", "m_box_2x" },
    m_boxf = { "m_boxf_1x", "m_boxf_2x" } }
local function pick(p, base) return T(PICK[base][p._dS > 1.05 and 2 or 1]) end

-- 值弧：r＝中線半徑、half＝半線寬（含羽化），frac 0..1
local function arc(p, cx, cy, r, half, frac, c)
    if frac <= 0 then return end
    local strip = T("m_strip")
    local a1 = ARC0 + ARC * min(1, frac)
    local a = ARC0
    local ro, ri = r + half, r - half
    while a < a1 - 0.01 do
        local b = min(a + STEP, a1)
        local c0, s0, c1, s1 = cos(a * RAD), sin(a * RAD), cos(b * RAD), sin(b * RAD)
        if strip then
            p:drawPolygon(strip, cx + ro * c0, cy + ro * s0, cx + ro * c1, cy + ro * s1,
                cx + ri * c1, cy + ri * s1, cx + ri * c0, cy + ri * s0, c.r, c.g, c.b, c.a or 1)
        else
            p:drawPolygon(nil, cx + ro * c0, cy + ro * s0, cx + ro * c1, cy + ro * s1,
                cx + ri * c1, cy + ri * s1, cx + ri * c0, cy + ri * s0, c.r, c.g, c.b, c.a or 1)
        end
        a = b
    end
end

-- 徑向短線（巡航上限刻線）：r0..r1、寬 w、角度 deg
local function tick(p, cx, cy, r0, r1, w, deg, c)
    local ca, sa = cos(deg * RAD), sin(deg * RAD)
    local hx, hy = -sa * w / 2, ca * w / 2
    p:drawPolygon(nil, cx + r1 * ca + hx, cy + r1 * sa + hy, cx + r1 * ca - hx, cy + r1 * sa - hy,
        cx + r0 * ca - hx, cy + r0 * sa - hy, cx + r0 * ca + hx, cy + r0 * sa + hy, c.r, c.g, c.b, c.a or 1)
end

local function hovered(z) return z ~= nil and z.mouseOver == true and z.enable ~= false end

-- ---------------------------------------------------------------- 葉節點

local P = {}
M.P = P

-- A 款圓環：轉速環（中間檔位＋轉速字）與時速環（中間時速＋單位、環上巡航上限刻線）
function P.ring(p, n, C, s)
    local d = n.W
    local k = d / 112
    local x, y = n.x, n.y
    local cx, cy = x + d / 2, y + d / 2
    img(p, pick(p, "m_ring"), x, y, d, d, C.border, 1)
    local top -- 中間文字區塊的頂邊（設計：padding-top 4，內容在 4..112 置中）
    if n.src == "rpm" then
        arc(p, cx, cy, 48 * k, 5 * k, s.rpmF, C.text)
        top = y + 35 * k
        local fl, zl = D.font(p, "l")
        local fs, zs = D.font(p, "s")
        local g = s.gear
        local tm = getTextManager()
        text(p, g, cx - tm:MeasureStringX(fl, g) * zl / 2,
            top + (28 * k - tm:getFontHeight(fl) * zl) / 2, fl, zl, C.text, 1)
        text(p, s.rpmText, cx - tm:MeasureStringX(fs, s.rpmText) * zs / 2,
            top + 28 * k + (18 * k - tm:getFontHeight(fs) * zs) / 2, fs, zs, C.muted, 1)
    else
        arc(p, cx, cy, 48 * k, 5 * k, s.spdF, C.text)
        if s.capF then
            tick(p, cx, cy, 44 * k, 52 * k, max(2, 2 * k), ARC0 + ARC * s.capF, C.text)
        end
        top = y + 28 * k
        local fx, zx = D.font(p, "xl")
        local fs, zs = D.font(p, "s")
        local tm = getTextManager()
        text(p, s.spdText, cx - tm:MeasureStringX(fx, s.spdText) * zx / 2,
            top + (42 * k - tm:getFontHeight(fx) * zx) / 2, fx, zx, C.text, 1)
        local u = p._unitText
        text(p, u, cx - tm:MeasureStringX(fs, u) * zs / 2,
            top + 42 * k + (18 * k - tm:getFontHeight(fs) * zs) / 2, fs, zs, C.muted, 1)
    end
end

-- 方形圖示鈕
function P.ib(p, n, C, s)
    local f = M.IB[n.v]
    if not f then return end
    local stName, iconName = f(p, s)
    local st = M.ST[stName] or M.ST.off
    local x, y, w, h = n.x, n.y, n.W, n.H
    local S = p._dS
    local z = n._z
    local a = 1
    if z and z.enable == false then a = 0.45 end
    if M.LAMP[n.v] then a = a * (p._dFA or 1) end
    if n.v == "home" and not p._homeSet then a = a * 0.6 end
    if n.b ~= 0 then
        if hovered(z) then img(p, pick(p, "m_boxf"), x, y, w, h, C.surface, 1) end
        img(p, pick(p, "m_box"), x, y, w, h, C.border, 1)
    elseif hovered(z) then
        img(p, pick(p, "m_boxf"), x, y, w, h, C.surface, 1)
    end
    local c = C[st.c]
    local is = floor(20 * S + 0.5)
    img(p, icon(iconName), x + floor((w - is) / 2), y + floor((h - is) / 2), is, is, c, a)
    if st.ul then
        local inset = floor(5 * S + 0.5)
        local uw = st.ul == 1 and (w - inset * 2) or floor(10 * S + 0.5)
        p:drawRect(x + inset, y + h - floor(5 * S + 0.5), uw, max(1, floor(2 * S + 0.5)), (c.a or 1) * a, c.r, c.g, c.b)
    end
    if st.badge then M.badge(p, x + w, y, st.badge, c, C) end
end

-- 徽記 12px，右上角超出按鈕 3px；底下墊一塊底色，跟按鈕邊框分開
function M.badge(p, right, top, name, c, C)
    local S = p._dS
    local bs = floor(12 * S + 0.5)
    local bx, by = right - bs + floor(3 * S + 0.5), top - floor(3 * S + 0.5)
    p:drawRect(bx, by, bs, bs, 1, C.bg.r, C.bg.g, C.bg.b)
    img(p, icon(name), bx, by, bs, bs, c, 1)
end

-- 裸圖示
function P.ic(p, n, C, s)
    local v, name, c, badge = n.v, nil, C.muted, nil
    local a = 1
    if v == "fuel" then
        name = "fuel"
        local g = s.fuelGrade
        if g == "warn" then c, badge = C.warn, "badge_warn" elseif g == "bad" then c, badge = C.danger, "badge_err" end
        a = p._dFA or 1
    elseif v == "fside" then
        name, c = s.fside, C.text
    elseif v == "cc" then
        name, c = "cruise", s.cc and C.accent or C.muted
    elseif v == "chain" then
        name = "route"
    elseif v == "more" then
        name = "more"
    end
    if not name then return end
    img(p, icon(name), n.x, n.y, n.W, n.H, c, a)
    if badge then M.badge(p, n.x + n.W, n.y, badge, c, C) end
end

-- 文字色：auto＝依狀態
function M.textColor(p, n, C, s)
    local c = n.c
    if c ~= "auto" then return C[c or "text"] or C.text end
    local src = n.src
    if src == "fuelpct" then
        local g = s.fuelGrade
        return g == "warn" and C.warn or g == "bad" and C.danger or g == "off" and C.muted or C.text
    elseif src == "ccv" then
        return s.cc and C.accent or C.muted
    end
    return C.muted
end

function P.t(p, n, C, s)
    local str = n._text
    -- 每 0.1 秒會變的字直接讀車況表（版面量的是保留寬度）
    local src = n.src
    if src == "fuelpct" then str = s.fuelText elseif src == "ccv" then str = s.ccText end
    if not str or str == "" then return end
    local font, z = D.font(p, n.f)
    text(p, str, n.x, textY(p, n, font, z), font, z, M.textColor(p, n, C, s), 1)
end

function P.bar(p, n, C, s)
    local frac, c = 0, C.text
    if n.src == "fuel" then
        frac = s.fuelShown
        local g = s.fuelGrade
        c = g == "warn" and C.warn or g == "bad" and C.danger or C.text
    elseif n.src == "rpm" then
        frac = s.rpmF
    elseif n.src == "route" then
        frac = p._dRoute or 0
    end
    local x, y, w, h = n.x, n.y, n.W, n.H
    p:drawRect(x, y, w, h, C.border.a or 1, C.border.r, C.border.g, C.border.b)
    local fw = floor(w * max(0, min(1, frac)) + 0.5)
    if fw > 0 then p:drawRect(x, y, fw, h, c.a or 1, c.r, c.g, c.b) end
end

-- 速度檔 30／50／70／MAX：外框圓角 6，格間 1px 分隔；選中＝surface 底、text 字、底部 2px accent
function P.seg(p, n, C, s)
    local x, y, w, h = n.x, n.y, n.W, n.H
    fillR(p, x, y, w, h, C.bg, 6, 1)
    local S = p._dS
    local sep = max(1, floor(S))
    local labels, sel = p._gearShort, p._gear
    local font, z = D.font(p, "s")
    local tm = getTextManager()
    local ty = y + floor((h - tm:getFontHeight(font) * z) / 2 + 0.5)
    for i = 1, 4 do
        local ix, iw = n._ix[i], n._iw[i]
        local b = p.gearButtons[i]
        if i == sel then
            p:drawRect(ix, y + 1, iw, h - 2, 1, C.surface.r, C.surface.g, C.surface.b)
            p:drawRect(ix, y + h - 1 - max(1, floor(2 * S + 0.5)), iw, max(1, floor(2 * S + 0.5)), 1,
                C.accent.r, C.accent.g, C.accent.b)
        elseif hovered(b) then
            p:drawRect(ix, y + 1, iw, h - 2, 0.6, C.surface.r, C.surface.g, C.surface.b)
        end
        local c = i == sel and C.text or C.muted
        local lw = tm:MeasureStringX(font, labels[i]) * z
        text(p, labels[i], ix + floor((iw - lw) / 2 + 0.5), ty, font, z, c, b.enable == false and 0.45 or 1)
        if i < 4 then p:drawRect(ix + iw, y, sep, h, 1, C.border.r, C.border.g, C.border.b) end
    end
    borderR(p, x, y, w, h, C.border, 6, 1)
end

-- 音量條：軌 4px（border），填 accent（語音關＝muted），鈕 12px（text）。軌道位置照 MDADHUDSlider 的點擊換算
-- （左右各留半顆鈕 6px、寬 trackWidth()），畫的和點的才會對齊。
function P.slider(p, n, C, s)
    local sl = p.volumeSlider
    local S = p._dS
    local knob = floor(12 * S + 0.5)
    local x, y, h = n.x, n.y, n.H
    local tx, tw = x + 6, sl:trackWidth()
    local th = max(2, floor(4 * S + 0.5))
    local ty = y + floor((h - th) / 2)
    p:drawRect(tx, ty, tw, th, 1, C.border.r, C.border.g, C.border.b)
    local ratio = (sl.value or 0) / 100
    local fw = floor(tw * ratio + 0.5)
    local fc = p._voiceOn and C.accent or C.muted
    if fw > 0 then p:drawRect(tx, ty, fw, th, 1, fc.r, fc.g, fc.b) end
    local sk = skin()
    local kx, ky = tx + fw - floor(knob / 2), y + floor((h - knob) / 2)
    if sk and sk.dot then
        sk.dot(p, kx, ky, knob, C.text)
    else
        p:drawRect(kx, ky, knob, knob, 1, C.text.r, C.text.g, C.text.b)
    end
end

-- A1 狀態符號
M.DOT = { dot = { "st_dot", 8, "ok" }, ring = { "st_ring", 10, "text" }, ringBad = { "st_ring", 10, "danger" },
    tri = { "st_tri", 10, "warn" }, sq = { "st_sq", 9, "danger" } }
function P.dot(p, n, C, s)
    local d = M.DOT[p._dDot or "ring"]
    local sz = floor(d[2] * p._dS + 0.5)
    img(p, icon(d[1]), n.x + floor((n.W - sz) / 2), n.y + floor((n.H - sz) / 2), sz, sz, C[d[3]], 1)
end

function P.vsep(p, n, C)
    p:drawRect(n.x, n.y, n.W, n.H, 1, C.border.r, C.border.g, C.border.b)
end

-- 「更多」鈕收著抽屜時的警示：只看抽屜裡的電池與車頭燈，故障蓋過警告（e-states-notes §五）
function M.moreGrade(s)
    if s.bat == "bad" or s.lamp == "bad" then return "bad" end
    if s.bat == "warn" then return "warn" end
    return nil
end

-- 文字鈕：main 主鈕（配色依狀態）、detour 改道、more 更多
function P.btn(p, n, C, s)
    local v = n.v
    local bg, bd, fg, ul, badge = C.bg, C.border, C.text, false, nil
    if v == "main" then
        if p._active then
            bg, bd, fg = C.dangerSurface, C.danger, C.danger
        elseif p._tripActionKey and not p._tripAction then
            bg, bd, fg = nil, C.border, C.muted
        else
            bg, bd, fg = nil, C.accent, C.accent
        end
    elseif v == "more" then
        if p._dDrawer then
            bg, bd, fg, ul = C.surface, C.accent, C.accent, true
        else
            local g = M.moreGrade(s)
            if g == "bad" then
                bd, fg, badge = C.danger, C.danger, "badge_err"
            elseif g == "warn" then
                bd, fg, badge = C.warn, C.warn, "badge_warn"
            else
                fg = C.muted
            end
        end
    end
    local z = n._z
    local x, y, w, h = n.x, n.y, n.W, n.H
    if hovered(z) then bg = C.surface end
    if bg then fillR(p, x, y, w, h, bg, 6, 1) end
    borderR(p, x, y, w, h, bd, 6, 1)
    if ul then
        local t = max(1, floor(2 * p._dS + 0.5))
        p:drawRect(x + 1, y + h - t, w - 2, t, 1, C.accent.r, C.accent.g, C.accent.b)
    end
    local str = n._text
    if str and str ~= "" then
        local font, zf = D.font(p, "s")
        if n._twStr ~= str or n._twZ ~= zf then -- 量字只在字或縮放變了時
            n._twStr, n._twZ, n._tw = str, zf, getTextManager():MeasureStringX(font, str) * zf
        end
        text(p, str, x + floor((w - n._tw) / 2 + 0.5), textY(p, n, font, zf), font, zf, fg,
            z and z.enable == false and 0.45 or 1)
    end
    if badge then M.badge(p, x + w, y, badge, fg, C) end
end

-- ---------------------------------------------------------------- 容器與進入點

function M.paint(p, n, C, s)
    if not n._vis then return end
    local k = n.k
    if k == "row" or k == "col" then
        local bg = n.bg and C[n.bg]
        if n.hot and hovered(n._z) then bg = C.surface end
        if bg then fillR(p, n.x, n.y, n.W, n.H, bg, n.r, 1) end
        local kids = n.kids
        for i = 1, #kids do M.paint(p, kids[i], C, s) end
        if n.bd then borderR(p, n.x, n.y, n.W, n.H, C[n.bd], n.r, 1) end
        if n.hot == "cap" and p._speedPin then borderR(p, n.x, n.y, n.W, n.H, C.accent, n.r, 1) end
        return
    end
    local f = P[k]
    if f then f(p, n, C, s) end
end

function M.layout(p) end

function M.refresh(p) end

function M.draw(p)
    local C, s = p._dTone, p._dv
    if not C or not s or not p._dTree then return end
    local blocks = p._dTree
    for i = 1, #blocks do M.paint(p, blocks[i].node, C, s) end
end

function M.overlay(p) end
