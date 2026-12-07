-- MDAD_DashRetro.lua — 復古款 R1／R2：每個色調一張烘好的圖集＋絕對座標規格。
--
-- 規格是 scripts/dash/spec/r1.json、r2.json（scripts/dash/retro_bake.py 產生），說明在 JSON 的 _notes：
-- 座標是 1x、從面板左上角算；角度 0 朝上、順時針為正；旋轉四邊形的頂點與 UV 順序；畫序；白色格子乘色。
-- 按下的鍵＝把「按下」的格子蓋在同一個位置（DrawSubTextureRGBA，UIElement.java:729）；指針、巡航上限三角是
-- 帶貼圖的四邊形（drawPolygon，切片 0 實證 1）。
-- refresh（250ms）放熱區、排字；每幀只讀面板欄位與 10Hz 讀好的車況，不讀遊戲、不 getText、不配置。

if not MDADDash then return end -- MDAD_Dash.lua 沒載成功：不建半套（HUD 退回四主題）
local D = MDADDash
local R = {}
D.Retro = R

local floor, max, min, sin, cos, rad = math.floor, math.max, math.min, math.sin, math.cos, math.rad
local TEX = "media/ui/MinidoracatAutoDrive/dash/"
local WHITE = { r = 1, g = 1, b = 1, a = 1 }
local BLACK = { r = 0, g = 0, b = 0, a = 1 }

local texCache = {}
local function T(file)
    local t = texCache[file]
    if t == nil then
        t = getTexture(TEX .. file) or false
        texCache[file] = t
    end
    return t or nil
end
R.tex = T

local function toneName(id) return D.TONE_NAMES.retro[D.toneIndex(id)] end

-- 這款這個色調的圖集與指針貼圖讀得到（只試 1x：2x 等畫面真的放大才載）
function R.ready(id)
    local spec = D.SPEC and D.SPEC[id]
    local files = spec and spec.atlas and spec.atlas.files[toneName(id)]
    return files ~= nil and T(files["1x"]) ~= nil and T(spec.singles.needle.file) ~= nil
end

-- ---------------------------------------------------------------- 熱區與狀態

R.GEAR = { g1 = 1, g2 = 2, g3 = 3, g4 = 4 }
-- 車上沒有這個設備：鍵畫盲蓋、不能按
R.BLIND = { door = "door", radio = "radio", heat = "heat", trunk = "trunk" }
-- 鍵照樣畫（烘在外殼上），條件不成立時只是不能按
R.WHEN = { home = "home", chain = "cont", theme = "opts", vol = "opts", volume = "opts" }

function R.zone(p, id)
    local g = R.GEAR[id]
    if g then return p.gearButtons[g] end
    if id == "volume" then return p.volumeSlider end
    return D.zoneOf(p, id)
end

local function when(p, s, w)
    local f = w and D.WHEN[w]
    return f == nil or f(p, s) == true
end

-- 鍵呈按下＋鍵燈亮的狀態（brief-v3「復古款」：開著＝燈亮＋按下；車門部分鎖、車頭燈壞照樣是開著的樣子）
R.DOWN = {
    eng = function(p, s) return s.run or s.eng == "warn0" end,
    door = function(p, s) return s.door ~= "off" end,
    lamp = function(p, s) return s.lamp ~= "off" end,
    radio = function(p, s) return s.radio == "on" end,
    heat = function(p, s) return s.heat == "on" end,
    trunk = function(p, s) return s.trunk == "on" end,
    zombie = function(p) return p._zombieOn end,
    corpse = function(p) return p._corpseOn end,
    auto = function(p) return p._dAuto end,
    animal = function(p) return p._dAnimal end,
    speed = function(p) return p._speedPin end,
    vol = function(p) return p._voiceOn end,
}

-- 鎖芯與 R2 引擎撥桿：整塊烘好的狀態圖
R.STATE = {
    key = function(p, s)
        if s.keyIcon == "cable" then return "WIRE" end
        if s.key == "on" then return "ON" end
        if s.key == "acc" then return "OFF" end
        return "EMPTY"
    end,
    eng = function(p, s) return (s.run or s.eng == "warn0") and "ON" or "OFF" end,
}

-- 警示燈窗：亮＝回色 token，熄＝nil。沒插鑰匙也沒發動時整排暗（同真車）。
R.LAMP = {
    engine = function(p, s)
        if not s.live then return nil end
        return s.eng == "bad" and "danger" or s.eng == "warn" and "warn" or nil
    end,
    batt = function(p, s)
        if not s.live then return nil end
        return s.bat == "bad" and "danger" or s.bat == "warn" and "warn" or nil
    end,
    door = function(p, s) return s.live and s.hasDoor and s.door ~= "on" and "warn" or nil end,
    bulb = function(p, s) return s.lamp == "bad" and "warn" or nil end,
    fuel = function(p, s)
        if not s.live or not s.hasFuel then return nil end
        return s.fuelGrade == "bad" and "danger" or s.fuelGrade == "warn" and "warn" or nil
    end,
}

-- 指針與 R2 推桿的值（單位：轉速 x1000 rpm、時速用玩家的單位、油量與電量 0..1）
R.VAL = {
    rpm = function(p, s) return s.rpmRF end,
    spd = function(p, s) return s.kmhF * p._spK end,
    fuel = function(p, s) return s.fuelShown end,
    bat = function(p, s) return s.batF end,
    cap = function(p, s)
        local c = p._dCap
        return c and c > 0 and c * s.fake * p._spK or nil
    end,
}

R.TXT = {
    status = function(p) return p._statusText end,
    cap = function(p) return p._capText end,
    time = function(p) return p._clockText end,
    eta = function(p) return p._etaText end,
    tag = function(p) return p._gearLabel end,
}
R.LBL = { cap = "_capLabel", time = "_timeLabel", eta = "_etaLabel" }
-- 標籤＋值縮到 0.8 倍仍放不下時改用的短標籤（p._dLbl 的鍵；字寬閘門 scripts/dash_width.lua 保證 16 語放得下）
R.LBLS = { cap = "capS" }
R.KEYTXT = {
    main = function(p) return p._actionFull or p.actionButton.title end,
    chain = function(p) return p.contButton.valueText end,
    detour = function(p) return p._dLbl.detour end,
}
-- 完整字要截尾時改用的短字（字寬閘門 scripts/dash_width.lua 保證 16 語的短字都放得下；「自動」本身就夠短）
R.KEYSHORT = {
    main = function(p) return p._actionShort end,
    chain = function(p) return p._tripAutoContinue ~= true and p._dLbl.stepS or nil end,
    detour = function(p) return p._dLbl.detourS end,
}
R.DOT = { dot = "dot", ring = "ring", ringBad = "ring", tri = "tri", sq = "sq" }

-- ---------------------------------------------------------------- 排字（250ms）

-- 放進寬 w：先縮字到 0.8 倍，再從尾端逐字去掉加 "..."；回傳字串（放不下回 nil）與縮放。
-- Kahlua 的字串是 UTF-16 字元（string.char 不檢查範圍，StringLib.java:760-768），一步一個字；
-- 離線 Lua 是 UTF-8 位元組（string.char(0x4E2D) 報錯），切點要退到字首，不然會留下半個字。
R.BYTES = not pcall(string.char, 0x4E2D)
function R.fit(tm, font, str, w, z)
    if not str or str == "" or w <= 0 then return nil, z end
    local tw = tm:MeasureStringX(font, str) * z
    if tw <= w then return str, z end
    if tw * 0.8 <= w then return str, z * w / tw end
    z = z * 0.8
    local i = #str
    while i > 0 do
        i = i - 1
        while R.BYTES and i > 0 do -- 退到 UTF-8 字首（下一個位元組不是 10xxxxxx）
            local b = string.byte(str, i + 1)
            if b < 0x80 or b >= 0xC0 then break end
            i = i - 1
        end
        local cut = string.sub(str, 1, i) .. "..."
        if tm:MeasureStringX(font, cut) * z <= w then return cut, z end
    end
    return nil, z
end

local function alignX(align, x, w, used)
    if align == "c" then return x + (w - used) / 2 end
    if align == "r" then return x + w - used end
    return x
end

function R.texts(p, var, s)
    local S, font, tm = p._dS, UIFont.Small, getTextManager()
    local fh = tm:getFontHeight(font)
    -- R1：改道鍵出現時，顯示幕文字的右端裁在 clipWhenDetour
    local clip = var.clipWhenDetour and p._blocked and var.clipWhenDetour * S or nil
    local follow = {}
    for i = 1, #var.texts do
        local x, e = var.texts[i], p._rTx[i]
        local lineH = x.size * D.LINE / 14 * S
        local z = lineH / fh
        e.font, e.ink, e.lc, e.alpha, e.dyn = font, x.ink, x.labelInk, x.alpha or 1, nil
        e.str, e.lbl, e.z = nil, nil, z
        local id = x.id
        if x.rect then
            local rx, ry, rw, rh = x.rect[1] * S, x.rect[2] * S, x.rect[3] * S, x.rect[4] * S
            if clip and rx + rw > clip then rw = max(0, clip - rx) end
            e.y = floor(ry + (rh - lineH) / 2 + 0.5)
            if id == "gear" or id == "ccv" then
                -- 每 0.1 秒會變的字：每幀照 10Hz 的值畫（R.draw），這裡只記框
                e.dyn, e.rx, e.rw, e.align, e.off = id, rx, rw, x.align, x.off
            else
                local str = R.TXT[id] and R.TXT[id](p, s) or nil
                local lbl = R.LBL[id] and p[R.LBL[id]] or nil
                if lbl == "" then lbl = nil end
                local gap = (x.gap or 0) * S
                if lbl and str then
                    -- 放不下：標籤和值一起縮到 0.8 倍內，再換短標籤，都不行才拿掉標籤
                    local sw = tm:MeasureStringX(font, str)
                    local k = (rw - gap) / ((tm:MeasureStringX(font, lbl) + sw) * z)
                    if k < 0.8 then
                        local short = R.LBLS[id] and p._dLbl[R.LBLS[id]]
                        lbl = short ~= "" and short or nil
                        k = lbl and (rw - gap) / ((tm:MeasureStringX(font, lbl) + sw) * z) or 1
                        if k < 0.8 then lbl, k = nil, 1 end
                    end
                    if k < 1 then z = z * k end
                end
                local lw = lbl and tm:MeasureStringX(font, lbl) * z + gap or 0
                local vz, src = nil, str
                str, vz = R.fit(tm, font, str, rw - lw, z)
                if id == "tag" and str and str ~= src then -- 標籤不截成 "..."：換短字，仍放不下就不顯示
                    src = p._dLbl.gearS
                    str, vz = R.fit(tm, font, src, rw, z)
                    if str ~= src then str = nil end
                end
                local vw = str and tm:MeasureStringX(font, str) * vz or 0
                local x0 = alignX(x.align, rx, rw, lw + vw)
                e.str, e.z, e.lbl, e.lz = str, vz, lbl, z
                e.lx, e.x = floor(x0 + 0.5), floor(x0 + lw + 0.5)
                follow[id] = { e.x + vw, rx + rw, e.y } -- 跟在後面的字（trip 接 status）
            end
        elseif x.follow and follow[x.follow] then
            local f = follow[x.follow]
            local x0 = f[1] + (x.gap or 0) * S
            local avail = f[2] - x0
            local cands = { p._tripFull, p._tripShort, p._tripCounter }
            for c = 1, 3 do
                local str = cands[c]
                if str and str ~= "" and tm:MeasureStringX(font, str) * z <= avail then
                    e.str = str
                    break
                end
            end
            e.x, e.y = floor(x0 + 0.5), f[3]
        end
    end
    -- 鍵上的字（主鈕、速度檔、接續、改道）
    for i = 1, #var.targets do
        local t, e = var.targets[i], p._rLb[i]
        e.str = nil
        local lb = t.label
        if lb and p._rOn[i] == true then
            local g = R.GEAR[t.id]
            local str
            if g then
                str = p._gearShort[g]
            elseif R.KEYTXT[t.id] then
                str = R.KEYTXT[t.id](p)
            end
            local lineH = lb.size * D.LINE / 14 * S
            local rx, ry, rw, rh = lb.rect[1] * S, lb.rect[2] * S, lb.rect[3] * S, lb.rect[4] * S
            local z, src = nil, str
            str, z = R.fit(tm, font, src, rw, lineH / fh)
            -- 完整字要截尾時改用短字
            local short = str ~= src and R.KEYSHORT[t.id] and R.KEYSHORT[t.id](p)
            if short then
                str, z = R.fit(tm, font, short, rw, lineH / fh)
            end
            if str then
                local w = tm:MeasureStringX(font, str) * z
                e.str, e.z = str, z
                e.x = floor(alignX(lb.align, rx, rw, w) + 0.5)
                e.y = floor(ry + (rh - fh * z) / 2 + 0.5)
            end
        end
    end
    -- R2 檔位排：P R N＋這台車的前進檔數；每格的 1x 矩形這裡先算好（每幀不配置）
    local gears = var.gears
    if gears and p._rGN ~= s.gearN then
        p._rGN = s.gearN
        local list, slots = { "P", "R", "N" }, {}
        for g = 1, min(8, s.gearN) do list[#list + 1] = tostring(g) end
        local r = gears.rect
        for i = 1, #list do slots[i] = { r[1] + (i - 1) * gears.pitch, r[2], gears.pitch, r[4] } end
        p._rG, p._rGS = list, slots
    end
end

-- D.arrange（layout 與每次 refresh）：面板大小、圖集、熱區、排字
function R.arrange(p)
    local id = p._dId
    local spec = D.SPEC[id]
    local var = spec.variants[p._dVar] or spec.variants.full
    local S = p._dS
    if p._rVar ~= var then
        p._rVar, p._rOn, p._rZ, p._rDn, p._rLit, p._rTx, p._rLb, p._rGN = var, {}, {}, {}, {}, {}, {}, nil
        for i = 1, #var.texts do p._rTx[i] = {} end
        for i = 1, #var.targets do p._rLb[i] = {} end
    end
    local tone = toneName(id)
    p._rSpec, p._rTone, p._rCells = spec, tone, spec.atlas.cells
    local files = spec.atlas.files[tone]
    local hi = S > 1.05 and T(files["2x"]) or nil
    p._rAtlas, p._rK = hi or T(files["1x"]), hi and 2 or 1
    p._rUnit = p._imperial and "mph" or "kmh"
    p._dW, p._dH = floor(var.size[1] * S + 0.5), floor(var.size[2] * S + 0.5)
    local s = D.state(p)
    local stamp = (p._dStamp or 0) + 1
    p._dStamp = stamp
    for i = 1, #var.targets do
        local t = var.targets[i]
        local on = when(p, s, t.when)
        local blind = on and R.BLIND[t.id] ~= nil and not when(p, s, R.BLIND[t.id])
        -- 不能寫成一行巢狀 and/or：Kahlua 編譯器帶 Lua 5.1.4 的布林常數 bug，那樣在遊戲裡恆得 false（家族 pitfalls.md）
        local st = false
        if on then st = blind and "blind" or true end
        p._rOn[i] = st
        local z = on and not blind and when(p, s, R.WHEN[t.id]) and R.zone(p, t.id) or nil
        p._rZ[i] = z or false
        if z then
            -- 左右（上下）邊各自取整再相減：相鄰的兩鍵縮放後不會重疊 1 px
            local r = t.rect
            local x, y = floor(r[1] * S + 0.5), floor(r[2] * S + 0.5)
            z._dStamp = stamp
            z:setX(x)
            z:setY(y)
            z:setWidth(floor((r[1] + r[3]) * S + 0.5) - x)
            z:setHeight(floor((r[2] + r[4]) * S + 0.5) - y)
            z:setVisible(true)
        end
    end
    for i = 1, #p._dKids do
        local c = p._dKids[i]
        if c._dStamp ~= stamp and c:isVisible() then c:setVisible(false) end
    end
    R.texts(p, var, s)
end

function R.layout(p) end
function R.refresh(p) end
function R.overlay(p) end

-- ---------------------------------------------------------------- 每幀

-- 圖集格子畫在 1x 座標 (x, y)，大小照格子；四邊各自取整，蓋在外殼上的按下格子不會錯開 1 px
local function cellAt(p, name, x, y, c, a)
    local q = p._rCells[name]
    if not q then return end
    local k, S = p._rK, p._dS
    c = c or WHITE
    local x0, y0 = floor(x * S + 0.5), floor(y * S + 0.5)
    p.javaObject:DrawSubTextureRGBA(p._rAtlas, q[1] * k, q[2] * k, q[3] * k, q[4] * k,
        x0, y0, floor((x + q[3]) * S + 0.5) - x0, floor((y + q[4]) * S + 0.5) - y0,
        c.r, c.g, c.b, (c.a or 1) * (a or 1))
end

-- 格子置中畫在 1x 矩形 r 裡
local function cellIn(p, name, r, c, a)
    local q = p._rCells[name]
    if q then cellAt(p, name, r[1] + (r[3] - q[3]) / 2, r[2] + (r[4] - q[4]) / 2, c, a) end
end

local function fillAt(p, r, c, a)
    local S = p._dS
    local x, y = floor(r[1] * S + 0.5), floor(r[2] * S + 0.5)
    p:drawRect(x, y, max(1, floor(r[3] * S + 0.5)), max(1, floor(r[4] * S + 0.5)), (c.a or 1) * (a or 1), c.r, c.g, c.b)
end

-- 值 → 角度（度）；max 是表時依單位取
local function frac(n, v, unit)
    local mx = n.max
    if type(mx) == "table" then mx = mx[unit] end
    local f = v / mx
    if f < 0 then return 0 end
    if f > 1 then return 1 end
    return f
end

-- 旋轉四邊形：dir=(sin a, -cos a)、nrm=(cos a, sin a)、P(u,s)=pivot+dir*u+nrm*s；
-- TL=P(u1,-w/2) TR=P(u1,+w/2) BR=P(u0,+w/2) BL=P(u0,-w/2)，對 UV (0,0)(1,0)(1,1)(0,1)
local function quad(p, tex, piv, deg, q, dx, dy, c, a)
    if not tex then return end
    local S = p._dS
    local ar = rad(deg)
    local ux, uy, nx, ny = sin(ar), -cos(ar), cos(ar), sin(ar)
    local cx, cy = (piv[1] + dx) * S, (piv[2] + dy) * S
    local u0, u1, h = q.u0 * S, q.u1 * S, q.w * S / 2
    p:drawPolygon(tex, cx + ux * u1 - nx * h, cy + uy * u1 - ny * h, cx + ux * u1 + nx * h, cy + uy * u1 + ny * h,
        cx + ux * u0 + nx * h, cy + uy * u0 + ny * h, cx + ux * u0 - nx * h, cy + uy * u0 - ny * h,
        c.r, c.g, c.b, (c.a or 1) * a)
end

local function needle(p, n, v, C, spec)
    local deg = n.a0 + frac(n, v, p._rUnit) * (n.a1 - n.a0)
    local body = T(spec.singles[n.tex].file)
    local sh = n.shadow
    if sh then quad(p, body, n.pivot, deg, n.quad, sh[1], sh[2], BLACK, sh[3]) end
    if n.edge then
        local ei = spec.edgeInk[p._rTone]
        quad(p, T(spec.singles[n.edge].file), n.pivot, deg, n.quad, 0, 0, C[ei[1]], ei[2])
    end
    quad(p, body, n.pivot, deg, n.quad, 0, 0, C[n.ink], 1)
end

local function text(p, str, x, y, font, z, c, a)
    p.javaObject:DrawText(font, str, x, y, z, c.r, c.g, c.b, (c.a or 1) * (a or 1))
end

-- 每 0.1 秒會變的字（檔位、定速值）：每幀照車況畫，量寬只在字變了時做
local function dynText(p, e, s, C)
    local str = e.dyn == "gear" and s.gear or s.ccText
    if not str then return end
    if e.dynStr ~= str then
        e.dynStr, e.dynW = str, getTextManager():MeasureStringX(e.font, str) * e.z
    end
    local c = C[e.ink]
    if e.dyn == "ccv" and not s.cc and e.off then c = C[e.off] end
    text(p, str, floor(alignX(e.align, e.rx, e.rw, e.dynW) + 0.5), e.y, e.font, e.z, c, e.alpha)
end

function R.draw(p)
    local var, C, s, spec = p._rVar, p._dTone, p._dv, p._rSpec
    if not var or not C or not s or not p._rAtlas then return end
    local S, fa = p._dS, p._dFA or 1
    -- 1. 外殼與錶面
    for i = 1, #var.base do
        local b = var.base[i]
        cellAt(p, b.cell, b.at[1], b.at[2], WHITE, 1)
    end
    local face = var.faces and var.faces[p._rUnit]
    if face then cellAt(p, face.cell, face.at[1], face.at[2], WHITE, 1) end
    -- 2. 鍵：狀態圖、底圖、盲蓋、危險鍵面、按下
    local targets = var.targets
    for i = 1, #targets do
        local t, on = targets[i], p._rOn[i]
        local dn, lit = false, false
        if on == "blind" then
            if t.blind then cellAt(p, t.blind.cell, t.blind.at[1], t.blind.at[2], WHITE, 1) end
        elseif on then
            local st = t.states and R.STATE[t.id]
            if st then
                local c = t.states[st(p, s)]
                if c then cellAt(p, c.cell, c.at[1], c.at[2], WHITE, 1) end
            end
            if t.cell then cellAt(p, t.cell.cell, t.cell.at[1], t.cell.at[2], WHITE, 1) end
            local g = R.GEAR[t.id]
            if g then
                lit = p._gear == g
            elseif R.DOWN[t.id] then
                lit = R.DOWN[t.id](p, s) == true
            end
            local z = p._rZ[i]
            dn = lit or (z and z.pressed == true and z.enable ~= false) or false
            if t.alt and t.id == "main" and p._active then
                cellAt(p, t.alt.danger.cell, t.alt.danger.at[1], t.alt.danger.at[2], WHITE, 1)
                dn, lit = "danger", true
            elseif dn and t.down then
                cellAt(p, t.down.cell, t.down.at[1], t.down.at[2], WHITE, 1)
            end
        end
        p._rDn[i] = dn
        p._rLit[i] = lit -- 按著不放只下壓、不亮燈
    end
    -- 3. 警示燈窗
    for i = 1, #var.lamps do
        local l = var.lamps[i]
        local f = R.LAMP[l.id]
        local tok = f and f(p, s)
        if tok then
            cellIn(p, l.cell, l.rect, C[tok], fa)
        else
            cellIn(p, l.cell, l.rect, C[l.off], l.offAlpha)
        end
    end
    -- 4. 符號：狀態、定速（R1）、加油口
    for i = 1, #var.glyphs do
        local g = var.glyphs[i]
        if g.id == "status" then
            local k = R.DOT[p._dDot or "ring"]
            if k and g.cells[k] then cellIn(p, g.cells[k], g.rect, C[g.ink], 1) end
        elseif g.id == "cc" then
            cellIn(p, g.cell, g.rect, C[s.cc and g.on or g.off], 1)
        elseif g.id == "fside" and s.hasFuel then
            local at = s.fside == "fuel_l" and g.left or s.fside == "fuel_r" and g.right or nil
            if at then cellAt(p, at.cell, at.at[1], at.at[2], C[g.ink], 1) end
        end
    end
    -- 5. R2 檔位排與定速
    local gears = var.gears
    if gears and p._rG then
        for i = 1, #p._rG do
            local key, slot = p._rG[i], p._rGS[i]
            if key == s.gear then
                cellIn(p, gears.cur[key], slot, C[gears.curInk], 1)
                cellIn(p, gears.frame, slot, C[gears.curInk], 1)
            else
                cellIn(p, gears.dim[key], slot, C[gears.dimInk], gears.dimAlpha)
            end
        end
    end
    local cr = var.cruise
    if cr then
        local c, a = C[s.cc and cr.on or cr.off], s.cc and 1 or cr.offAlpha
        cellIn(p, cr.icon.cell, cr.icon.rect, c, a)
        if s.cc and cr.frameOn then
            local x, y, w, h = cr.rect[1] * S, cr.rect[2] * S, cr.rect[3] * S, cr.rect[4] * S
            p:drawRectBorder(floor(x + 0.5), floor(y + 0.5), floor(w + 0.5), floor(h + 0.5), c.a or 1, c.r, c.g, c.b)
        end
        local tr = cr.text.rect
        local str = s.ccText
        if str then
            local font, tm = UIFont.Small, getTextManager()
            local z = cr.text.size * D.LINE / 14 * S / tm:getFontHeight(font)
            if p._rCcStr ~= str then p._rCcStr, p._rCcW = str, tm:MeasureStringX(font, str) * z end
            text(p, str, floor((tr[1] + tr[3] / 2) * S - p._rCcW / 2 + 0.5),
                floor((tr[2] + tr[4] / 2) * S - tm:getFontHeight(font) * z / 2 + 0.5), font, z, c, a)
        end
    end
    -- 6. 顯示幕文字與鍵上的字
    for i = 1, #var.texts do
        local e = p._rTx[i]
        if e.dyn then
            dynText(p, e, s, C)
        else
            if e.lbl then text(p, e.lbl, e.lx, e.y, e.font, e.lz, C[e.lc or e.ink], e.alpha) end
            if e.str then text(p, e.str, e.x, e.y, e.font, e.z, C[e.ink], e.alpha) end
        end
    end
    for i = 1, #targets do
        local e = p._rLb[i]
        if e.str then
            local t, dn = targets[i], p._rDn[i]
            local lb = t.label
            local ink = dn == "danger" and C[t.alt.danger.ink] or C[lb.ink]
            local a = (lb.upAlpha and t.lamp and not dn) and lb.upAlpha or 1
            text(p, e.str, e.x, e.y + (dn and floor((lb.downDy or 0) * S + 0.5) or 0), UIFont.Small, e.z, ink, a)
        end
    end
    -- 7. 鍵燈（亮才畫）
    for i = 1, #targets do
        local t = targets[i]
        if t.lamp and p._rLit[i] then
            local ink = p._rDn[i] == "danger" and C[t.alt.danger.lampInk] or C.lamp
            fillAt(p, t.lamp, ink, fa)
        end
    end
    -- 8. 巡航上限、指針、R2 推桿
    if var.caps then
        for i = 1, #var.caps do
            local n = var.caps[i]
            local v = R.VAL.cap(p, s)
            if v then
                quad(p, T(spec.singles[n.tex].file), n.pivot, n.a0 + frac(n, v, p._rUnit) * (n.a1 - n.a0),
                    n.quad, 0, 0, C[n.ink], 1)
            end
        end
    end
    if var.needles then
        for i = 1, #var.needles do
            local n = var.needles[i]
            needle(p, n, R.VAL[n.id](p, s), C, spec)
        end
    end
    if var.sliders then
        for i = 1, #var.sliders do
            local n = var.sliders[i]
            local v = R.VAL[n.id](p, s)
            if v then cellAt(p, n.cell, n.x0 + frac(n, v, p._rUnit) * (n.x1 - n.x0) - n.ax, n.y, WHITE, 1) end
        end
    end
    -- 9. 音量：軌道填到滑塊中心（語音關＝只剩滑塊）；滑塊照 MDADHUDSlider 的換算（左右各內縮 6 px）
    local vol = var.volume
    if vol then
        local sl = p.volumeSlider
        local rx, rw = vol.rect[1] * S, vol.rect[3] * S
        local cx = rx + 6 + (sl.value or 0) / 100 * (rw - 12)
        local tr = vol.track
        local tx = tr[1] * S
        if cx > tx then
            local c = C[p._voiceOn and vol.fillInk or vol.mutedInk]
            p:drawRect(floor(tx + 0.5), floor(tr[2] * S + 0.5), floor(cx - tx + 0.5), max(1, floor(tr[4] * S + 0.5)),
                c.a or 1, c.r, c.g, c.b)
        end
        cellAt(p, vol.knob.cell, cx / S - vol.knob.ax, vol.knob.y, WHITE, 1)
    end
    -- 10. 軸心蓋
    for i = 1, #var.hubs do
        local h = var.hubs[i]
        local q = p._rCells[h.cell]
        if q then cellAt(p, h.cell, h.pivot[1] - q[3] / 2, h.pivot[2] - q[4] / 2, WHITE, 1) end
    end
end
