-- MDAD_DashPicker.lua：儀表板樣式選擇視窗（P2 縮圖牆，設計 temp/stitch-dash-1206/agy-picker.md）。
-- HUD 的樣式鈕在框架可用時開它（MDAD_HUD.lua onTheme），否則照舊輪換。
-- 點卡片／色調／單位只改 MDADDash.preview 並 relayout，不寫任何選項；「套用」才寫 HUDTheme 與有變的 DashTone<id>、Units。
-- 取消、標題列 X、Esc、close(playerNum)、下車、死亡、回主選單＝清 preview、relayout、關窗，不寫選項。
-- 字串一律在開窗或換選取時算好；prerender 不配置、不呼叫 getText。不支援手把（使用者裁定）。
MDADDashPicker = MDADDashPicker or {}
local P = MDADDashPicker

local floor, max, min = math.floor, math.max, math.min

local K = "UI_MinidoracatAutoDrive_"
P.THUMB = "media/ui/MinidoracatAutoDrive/dash/thumb_"
P.SIDS = { "metal", "minimal", "family", "wings", "a", "b", "c", "d", "e", "r1", "r2" } -- index＝HUDTheme
P.SIZES = { [5] = "960 x 132", [6] = "1240 x 86", [7] = "1000 x 136", [8] = "1888 x 120", [9] = "880 x 136",
    [10] = "960 x 148", [11] = "960 x 148" } -- 設計尺寸（*-notes.md）；HUD 主題沒有
-- 三組：欄數與縮圖高（設計字高 19 時的 px）；HUD 主題四張都沒縮圖就是 P2 的文字卡
P.GROUPS = {
    { first = 1, last = 4, cols = 4, thumb = 64, key = "Hud" },
    { first = 5, last = 9, cols = 3, thumb = 64, key = "Modern" },
    { first = 10, last = 11, cols = 2, thumb = 96, key = "Retro" },
}
-- 色塊取哪個 token：現代＝accent；復古多半是指示燈 lamp，象牙的特徵是錶面 face（brief-v3 色票）
P.SWATCH = { gold = "accent", ice = "accent", teal = "accent", violet = "accent", mono = "accent",
    amber = "lamp", green = "lamp", white = "lamp", ivory = "face" }
P.DESIGN_W = 1120   -- P2 設計寬（字高 19）
P.BOTTOM_SAFE = 168 -- 視窗底緣留給預覽中的儀表
P.PAD, P.GAP = 10, 8
P._tex = {}         -- sid -> Texture 或 false（缺圖）；資產隨 MOD 發佈，開過一次就不再找

local WHITE = { r = 1, g = 1, b = 1, a = 1 }

local function ui()
    local UI = MinidoracatUI and MinidoracatUI.v1
    if UI and UI.API_MAJOR == 1 and UI.Window and UI.ScrollPanel and UI.Button and UI.Skin and UI.Theme
        and UI.Text then
        return UI
    end
    return nil
end

function P.available()
    local HUD = MDAD and MDAD.HUD
    return ui() ~= nil and MDADDash ~= nil and MDADDash.IDS ~= nil and HUD ~= nil and HUD.hasModOptions ~= nil
        and HUD.hasModOptions() == true
end

local function texOf(sid)
    local t = P._tex[sid]
    if t == nil then
        t = getTexture(P.THUMB .. sid .. ".png") or false
        P._tex[sid] = t
    end
    return t or nil
end

-- 款式 style 的色調資訊：id、色調名單（HUD 主題回 nil）
local function toneNames(style)
    local D = MDADDash
    local id = style >= D.FIRST and D.idOf(style) or nil
    return id, id and D.TONE_NAMES[D.family(id)] or nil
end

local function measure(win, str)
    return getTextManager():MeasureStringX(win._font, str)
end

-- ---------------------------------------------------------------- 繪製（每幀；只讀快取）

-- 卡片右側色塊 j（共 n 個）的 x
local function swatchX(win, c, j, n)
    local s = win._sw
    return c.x + c.w - 8 - (n - j + 1) * s - (n - j) * 4
end

-- 卡片牆座標 (x, y) 下的復古卡色塊（點擊與滑鼠提示共用；熱區比色塊各大 2px）：回 卡片, 第幾個
local function swatchAt(win, x, y)
    local cards, s = win._cards, win._sw
    for i = 1, #cards do
        local c = cards[i]
        local sw = c.swatches
        if c.enabled and sw and #sw > 1 and y >= c.ty - 2 and y < c.ty + win._fontH + 2 then
            for j = 1, #sw do
                local sx = swatchX(win, c, j, #sw)
                if x >= sx - 2 and x < sx + s + 2 then return c, j end
            end
        end
    end
    return nil
end

local function drawCard(self, win, c)
    local C, UI = win._colors, win._UI
    local Skin = UI.Skin
    local sel = win._style == c.style
    local x, y, w, h = c.x, c.y, c.w, c.h
    Skin.fill(self, x, y, w, h, sel and C.selected or C.card, "round6")
    if sel then -- 2px 琥珀框
        Skin.border(self, x, y, w, h, C.accent, "round6")
        Skin.border(self, x + 1, y + 1, w - 2, h - 2, C.accent, "round6")
    else
        Skin.border(self, x, y, w, h, C.border, "round6")
    end
    local a = c.enabled and 1 or 0.4
    if c.th > 0 then
        if c.tex then
            self:drawTextureScaledAspect(c.tex, x + 8, y + 8, w - 16, c.th, a, 1, 1, 1)
        else
            Skin.border(self, x + 8, y + 8, w - 16, c.th, C.border, "round3")
        end
    end
    local col = (not c.enabled) and C.textDisabled or (sel and C.accent or C.text)
    local ty, font = c.ty, win._font
    self:drawText(c.label, x + 8, ty, col.r, col.g, col.b, 1, font)
    if win._saved == c.style then
        Skin.border(self, c.tagX, ty - 1, win._tagW, win._fontH + 2, C.textMuted, "round3")
        self:drawText(win._inUse, c.tagX + 6, ty, C.text.r, C.text.g, C.text.b, 1, font)
    end
    local sw = c.swatches
    if sw then
        local s, n = win._sw, #sw
        local cur = win._tones[c.id]
        local sy = ty + floor((win._fontH - s) / 2)
        if n == 1 then
            local t = c.colors[cur]
            self:drawRect(swatchX(win, c, 1, 1), sy, s, s, a, t.r, t.g, t.b)
        else
            for j = 1, n do
                local t, sx = c.colors[j], swatchX(win, c, j, n)
                self:drawRect(sx, sy, s, s, a, t.r, t.g, t.b)
                if j == cur then self:drawRectBorder(sx - 2, sy - 2, s + 4, s + 4, a, 1, 1, 1) end
            end
        end
    end
end

-- 復古卡色塊的滑鼠提示＝色調名稱（2026-12-07 使用者裁定）。借原版 ISButton.updateTooltip（ISButton.lua:316-346）
-- 建／收 ISToolTip；tooltip 只在呼叫期間設（同 MinidoracatUI Controls.lua itemTip）。原版把框放在元件底下，也就是
-- 整片卡片牆的下面，這裡改放到色塊那列下方，左右夾在螢幕內（ISToolTip 自己不夾，ISToolTip.lua:67-79）。
local function wallTip(self, win)
    local c, j
    if self:isMouseOver() then c, j = swatchAt(win, self:getMouseX(), self:getMouseY()) end
    local text = c and win._toneText[c.swatches[j]] or nil
    if not (text or self.tooltipUI) then return end
    self.tooltip = text
    ISButton.updateTooltip(self)
    self.tooltip = nil
    local tip = self.tooltipUI
    if text and tip then
        local x = max(0, min(getMouseX(), getCore():getScreenWidth() - tip.width))
        tip:setDesiredPosition(x, self:getAbsoluteY() + c.ty + win._fontH + 8)
    end
end

local function wallPrerender(self)
    local win = self._win
    local C, font = win._colors, win._font
    local heads = win._heads
    for g = 1, #heads do
        local hd = heads[g]
        self:drawText(hd.title, 0, hd.y, C.text.r, C.text.g, C.text.b, 1, font)
        self:drawText(hd.sub, hd.subX, hd.y, C.textMuted.r, C.textMuted.g, C.textMuted.b, 1, font)
    end
    local cards = win._cards
    for i = 1, #cards do drawCard(self, win, cards[i]) end
    wallTip(self, win)
end

local function footPrerender(self)
    local win = self._win
    local C, font, H = win._colors, win._font, win._fontH
    local Skin = win._UI.Skin
    self:drawRect(0, 0, self.width, 1, C.border.a, C.border.r, C.border.g, C.border.b)
    local y1 = P.PAD
    self:drawText(win._fName, 0, y1, C.text.r, C.text.g, C.text.b, 1, font)
    self:drawText(win._fDesc, win._fDescX, y1, C.textMuted.r, C.textMuted.g, C.textMuted.b, 1, font)
    self:drawText(win._hint, win._hintX, y1, C.textFaint.r, C.textFaint.g, C.textFaint.b, 1, font)
    local y2 = win._row2Y
    local ty = y2 + floor((win._ctrlH - H) / 2)
    -- 單位組（2026-12-07 使用者裁定：km/h／mph 兩顆鈕、套用才存、窄時色調鈕先讓）
    self:drawText(win._unitsLabel, win._uLblX, ty, C.textMuted.r, C.textMuted.g, C.textMuted.b, 1, font)
    local pills = win._uPills
    for j = 1, 2 do
        local pl, on = pills[j], j == win._units
        Skin.fill(self, pl.x, y2, pl.w, win._ctrlH, on and C.selected or C.well, "pill")
        Skin.border(self, pl.x, y2, pl.w, win._ctrlH, on and C.accent or C.border, "pill")
        local tc = on and C.accent or C.text
        self:drawText(win._unitText[j], pl.x + 10, ty, tc.r, tc.g, tc.b, 1, font)
    end
    local chips = win._chips
    if not chips then
        self:drawText(win._fNoTone, 0, ty, C.textFaint.r, C.textFaint.g, C.textFaint.b, 1, font)
        return
    end
    self:drawText(win._toneLabel, 0, ty, C.textMuted.r, C.textMuted.g, C.textMuted.b, 1, font)
    local cur, s = win._tones[win._chipId], win._sw
    for j = 1, #chips do
        local ch = chips[j]
        local on = j == cur
        Skin.fill(self, ch.x, y2, ch.w, win._ctrlH, on and C.selected or C.well, "pill")
        Skin.border(self, ch.x, y2, ch.w, win._ctrlH, on and C.accent or C.border, "pill")
        local t = ch.color
        self:drawRect(ch.x + 8, y2 + floor((win._ctrlH - s) / 2), s, s, 1, t.r, t.g, t.b)
        if ch.text ~= "" then
            local tc = on and C.accent or C.text
            self:drawText(ch.text, ch.x + 8 + s + 6, ty, tc.r, tc.g, tc.b, 1, font)
        end
    end
end

-- ---------------------------------------------------------------- 狀態

local function setPreview(win)
    win._pv.style = win._style
    MDADDash.preview = win._pv
    MDAD.HUD.relayout()
end

-- 選取改變時重算頁尾字串與色調鈕（不在每幀做）
local function refreshFooter(win)
    local UI, font = win._UI, win._font
    local style = win._style
    local fit = UI.Text.fit
    local leftW = win._hintX - 16
    win._fName = fit(win._names[style], floor(leftW * 0.4), font)
    win._fDescX = measure(win, win._fName) + 12
    local desc = win._descs[style]
    if P.SIZES[style] then desc = desc .. "  " .. P.SIZES[style] end
    win._fDesc = fit(desc, leftW - win._fDescX, font)
    local id, names = toneNames(style)
    local room = win._uLblX - 16 -- 色調鈕排到單位組左邊為止
    win._chipId = id
    if not names then
        win._chips = nil
        win._fNoTone = fit(win._noTone, room, font)
        return
    end
    local s, x0 = win._sw, measure(win, win._toneLabel) + 10
    local fam = MDADDash.family(id)
    local chips, total = {}, 0
    for j = 1, #names do
        local text = win._toneText[names[j]]
        chips[j] = { text = text, w = 8 + s + 6 + measure(win, text) + 10, color = win._swatch[fam][j] }
        total = total + chips[j].w + 6
    end
    local compact = x0 + total > room -- 放不下就只留色塊
    local x = x0
    for j = 1, #chips do
        local ch = chips[j]
        if compact then ch.text, ch.w = "", s + 16 end
        ch.x = x
        x = x + ch.w + 6
    end
    win._chips = chips
end

local function cardOf(win, style)
    local cards = win._cards
    for i = 1, #cards do
        if cards[i].style == style then return cards[i] end
    end
    return nil
end

-- 選取款式（只預覽）；不能用的款回 false
function P.select(style)
    local win = P.win
    local c = win and cardOf(win, style)
    if not c or not c.enabled then return false end
    win._style = style
    refreshFooter(win)
    setPreview(win)
    return true
end

-- 改 id 那一款的色調（只預覽）；不是選取中的款就先選它
function P.setTone(id, idx)
    local win = P.win
    if not win or not id then return false end
    local D = MDADDash
    local names = D.TONE_NAMES[D.family(id)]
    local style
    for i = 1, #D.IDS do
        if D.IDS[i] == id then style = D.FIRST + i - 1 end
    end
    if not style or type(idx) ~= "number" or idx < 1 or idx > #names then return false end
    if win._style ~= style and not P.select(style) then return false end
    win._tones[id] = idx
    setPreview(win)
    return true
end

-- 換顯示單位（只預覽）：1＝公制、2＝英制；HUD.imperial() 先讀 preview.units
function P.setUnits(u)
    local win = P.win
    if not win or (u ~= 1 and u ~= 2) then return false end
    win._units = u
    win._pv.units = u
    setPreview(win)
    return true
end

local function finish(win, write)
    if P.win ~= win or not win then return end
    P.win = nil
    local HUD, D = MDAD.HUD, MDADDash
    if write then
        -- 有變的色調先只設值，最後 HUDTheme 一次套用＋存檔（ModOptions.ini 只寫一次）
        for i = 1, #D.IDS do
            local id = D.IDS[i]
            if win._tones[id] ~= win._orig[id] then HUD.stageClientOption("DashTone" .. id, win._tones[id]) end
        end
        if win._units ~= win._origUnits then HUD.stageClientOption("Units", win._units) end
        HUD.setClientOption("HUDTheme", win._style)
    end
    D.preview = nil
    HUD.relayout()
    local tip = win._wall and win._wall.tooltipUI -- 提示框是另一個頂層元件，視窗關了不會自己收
    if tip and tip:getIsVisible() then
        tip:setVisible(false)
        tip:removeFromUIManager()
    end
    win:setVisible(false)
    win:removeFromUIManager()
end

function P.apply() finish(P.win, true) end
function P.cancel() finish(P.win, false) end

-- HUD destroyPanel、事件用：該玩家的視窗開著就取消；playerNum＝nil 關任何一個
function P.close(playerNum)
    local win = P.win
    if win and (playerNum == nil or win._pn == playerNum) then finish(win, false) end
end

-- ---------------------------------------------------------------- 版面

local function onWallDown(self, x, y)
    local win = self._win
    local sc, j = swatchAt(win, x, y)
    if sc then -- 復古卡上的色塊直接換色調
        P.setTone(sc.id, j)
        return true
    end
    local cards = win._cards
    for i = 1, #cards do
        local c = cards[i]
        if x >= c.x and x < c.x + c.w and y >= c.y and y < c.y + c.h then
            if c.enabled then P.select(c.style) end
            return true
        end
    end
    return true
end

local function onFootDown(self, x, y)
    local win = self._win
    if y < win._row2Y or y >= win._row2Y + win._ctrlH then return true end
    local pills = win._uPills
    for j = 1, 2 do
        if x >= pills[j].x and x < pills[j].x + pills[j].w then
            P.setUnits(j)
            return true
        end
    end
    local chips = win._chips
    if chips then
        for j = 1, #chips do
            if x >= chips[j].x and x < chips[j].x + chips[j].w then
                P.setTone(win._chipId, j)
                return true
            end
        end
    end
    return true
end

-- 卡片與組標題的座標（內容座標）；回內容高
local function layoutWall(win, cw, narrow)
    local H, k, pad, gap = win._fontH, win._k, P.PAD, P.GAP
    local fit, font = win._UI.Text.fit, win._font
    local D = MDADDash
    local cards, heads = {}, {}
    local y = 0
    for g = 1, #P.GROUPS do
        local grp = P.GROUPS[g]
        local subW = min(measure(win, win._groupSub[g]), floor(cw * 0.6))
        heads[g] = { y = y, title = fit(win._groupTitle[g], cw - subW - 16, font),
            sub = fit(win._groupSub[g], subW, font), subX = cw - subW }
        y = y + H + 6
        local cols = narrow and 2 or grp.cols
        local w = floor((cw - gap * (cols - 1)) / cols)
        local th = floor(grp.thumb * k)
        if grp.first == 1 then -- HUD 主題：一張縮圖都沒有就是 P2 的文字卡
            local any = false
            for s = grp.first, grp.last do any = any or texOf(P.SIDS[s]) ~= nil end
            if not any then th = 0 end
        end
        local h = th > 0 and (8 + th + 6 + H + 8) or (H + 21)
        for s = grp.first, grp.last do
            local n = s - grp.first
            local col = n % cols -- kahlua-mod-ok: n >= 0
            local row = floor(n / cols)
            local c = { style = s, x = col * (w + gap), y = y + row * (h + gap), w = w, h = h, th = th,
                tex = th > 0 and texOf(P.SIDS[s]) or nil }
            c.ty = c.y + (th > 0 and (8 + th + 6) or floor((h - H) / 2))
            local id, names = toneNames(s)
            c.id = id
            c.enabled = s < D.FIRST or D.usable(id) == true
            local right = c.x + w - 8
            if names then
                local fam = D.family(id)
                c.colors = win._swatch[fam]
                c.swatches = D.isRetro(id) and names or win._one
                local n2 = #c.swatches
                right = right - n2 * win._sw - (n2 - 1) * 4 - 8
            end
            c.tagX = right - win._tagW
            local nameRoom = (win._saved == s and c.tagX or right) - (c.x + 8) - 6
            c.label = fit(win._names[s], nameRoom, font)
            cards[#cards + 1] = c
        end
        y = y + floor((grp.last - grp.first) / cols + 1) * (h + gap) - gap
        if g < #P.GROUPS then y = y + 12 end
    end
    win._cards, win._heads = cards, heads
    return y
end

-- 依玩家畫面放置：三欄放不下就兩欄；高度放不下就縮短捲動區，底緣不進畫面底 BOTTOM_SAFE
local function layout(win)
    local pn = win._pn
    local sx, sy = getPlayerScreenLeft(pn), getPlayerScreenTop(pn)
    local sw, sh = getPlayerScreenWidth(pn), getPlayerScreenHeight(pn)
    local pad, H = P.PAD, win._fontH
    local full = floor(P.DESIGN_W * win._k)
    local narrow = full > sw - 20
    local W = min(full, sw - 20)
    local titleH = win:contentTop()
    local footH = pad + H + 6 + win._ctrlH + pad
    win:setWidth(W)
    local scroll = win._scroll
    scroll:setX(pad)
    scroll:setY(titleH + pad)
    scroll:setWidth(W - pad * 2)
    local cw = scroll:contentWidth()
    local wallH = layoutWall(win, cw, narrow)
    local wall = win._wall
    wall:setWidth(cw)
    wall:setHeight(wallH)
    local maxH = sh - P.BOTTOM_SAFE - 10
    local viewH = max(H * 3, min(wallH, maxH - titleH - pad - 6 - footH))
    scroll:setHeight(viewH)
    local foot = win._foot
    foot:setX(pad)
    foot:setY(titleH + pad + viewH + 6)
    foot:setWidth(W - pad * 2)
    foot:setHeight(footH)
    local winH = titleH + pad + viewH + 6 + footH
    win:setHeight(winH)
    -- 頁尾按鈕與提示
    local fw = W - pad * 2
    local bw = max(floor(84 * win._k), measure(win, win._applyText) + 24, measure(win, win._cancelText) + 24)
    win._row2Y = pad + H + 6
    win._applyBtn:setWidth(bw)
    win._cancelBtn:setWidth(bw)
    win._applyBtn:setX(fw - bw)
    win._cancelBtn:setX(fw - bw * 2 - 8)
    win._applyBtn:setY(win._row2Y)
    win._cancelBtn:setY(win._row2Y)
    -- 單位組靠在取消左邊：「單位」＋ km/h、mph 兩顆膠囊鈕（和色調鈕同樣子）
    local pills = win._uPills
    local w1, w2 = measure(win, win._unitText[1]) + 20, measure(win, win._unitText[2]) + 20
    pills[2].x, pills[2].w = win._cancelBtn:getX() - 16 - w2, w2
    pills[1].x, pills[1].w = pills[2].x - 6 - w1, w1
    win._uLblX = pills[1].x - 10 - measure(win, win._unitsLabel)
    local hintW = min(measure(win, win._hintText), floor(fw * 0.45))
    win._hint = win._UI.Text.fit(win._hintText, hintW, win._font)
    win._hintX = fw - measure(win, win._hint)
    win._narrow = narrow
    refreshFooter(win)
    win:setX(sx + floor((sw - W) / 2))
    win:setY(sy + max(10, floor((sh - P.BOTTOM_SAFE - winH) / 2)))
end

local function onCancelClick() P.cancel() end
local function onApplyClick() P.apply() end

local function build(UI, pn)
    local D, HUD = MDADDash, MDAD.HUD
    local font = UIFont.Small
    local win = UI.Window.new{ title = getText(K .. "DashPickTitle"), font = font, opaque = true,
        theme = UI.Theme.create({ radius = 6 }), minWidth = 200, minHeight = 120 }
    win.onClose = function(w) finish(w, false) end
    win.onEscape = function(w) finish(w, false) return true end
    win._UI, win._pn, win._font = UI, pn, font
    win._colors = win.theme.colors
    local H = getTextManager():getFontHeight(font)
    win._fontH, win._k, win._ctrlH = H, max(1, H / 19), H + 10
    win._sw = floor(14 * win._k)
    -- 草稿：開窗當下的存檔值
    win._saved = HUD.optionIndex("HUDTheme", 1, #P.SIDS)
    win._style = win._saved
    win._tones, win._orig = {}, {}
    for i = 1, #D.IDS do
        local id = D.IDS[i]
        local v = HUD.optionIndex("DashTone" .. id, 1, #D.TONE_NAMES[D.family(id)])
        win._tones[id], win._orig[id] = v, v
    end
    win._units = HUD.optionIndex("Units", 1, 2)
    win._origUnits = win._units
    win._pv = { style = win._style, tones = win._tones, units = win._units }
    -- 字串快取
    win._names, win._descs = {}, {}
    for s = 1, #P.SIDS do
        win._names[s] = getText(HUD.THEME_KEYS[s])
        win._descs[s] = getText(K .. "DashPickDesc_" .. P.SIDS[s])
    end
    win._groupTitle, win._groupSub = {}, {}
    for g = 1, #P.GROUPS do
        win._groupTitle[g] = getText(K .. "DashPickGroup" .. P.GROUPS[g].key)
        win._groupSub[g] = getText(K .. "DashPickGroup" .. P.GROUPS[g].key .. "Sub")
    end
    win._toneText, win._swatch = {}, {}
    for fam, names in pairs(D.TONE_NAMES) do
        win._swatch[fam] = {}
        for j = 1, #names do
            local name = names[j]
            win._toneText[name] = getText(K .. "DashTone_" .. name)
            local t = D.SPEC and D.SPEC.tones and D.SPEC.tones[fam] and D.SPEC.tones[fam][name]
            win._swatch[fam][j] = t and t[P.SWATCH[name]] or WHITE
        end
    end
    win._one = { 1 } -- 現代卡只畫一個色塊（目前的草稿色調）
    win._toneLabel = getText(K .. "DashPickTone")
    win._inUse = getText(K .. "DashPickInUse")
    win._tagW = measure(win, win._inUse) + 12
    win._hintText = getText(K .. "DashPickHint")
    win._noTone = getText(K .. "DashPickNoTone")
    win._unitsLabel = getText(K .. "DashPickUnits")
    win._unitText = { getText(K .. "HUDSpeedUnit"), getText(K .. "HUDSpeedUnitMph") }
    win._uPills = { {}, {} }
    win._applyText, win._cancelText = getText(K .. "DashPickApply"), getText(K .. "DashPickCancel")
    -- 子元件
    local scroll = UI.ScrollPanel.new{ theme = win.theme, font = font }
    local wall = ISPanel:new(0, 0, 10, 10)
    wall:initialise()
    wall.background = false
    wall._win = win
    wall.prerender = wallPrerender
    wall.onMouseDown = onWallDown
    scroll:addChild(wall)
    win:addChild(scroll)
    local foot = ISPanel:new(0, 0, 10, 10)
    foot:initialise()
    foot.background = false
    foot._win = win
    foot.prerender = footPrerender
    foot.onMouseDown = onFootDown
    win:addChild(foot)
    win._cancelBtn = UI.Button.new{ width = 84, height = win._ctrlH, title = win._cancelText, style = "normal",
        theme = win.theme, font = font, target = win, onClick = onCancelClick }
    win._applyBtn = UI.Button.new{ width = 84, height = win._ctrlH, title = win._applyText, style = "primary",
        theme = win.theme, font = font, target = win, onClick = onApplyClick }
    foot:addChild(win._cancelBtn)
    foot:addChild(win._applyBtn)
    win._scroll, win._wall, win._foot = scroll, wall, foot
    layout(win)
    win:addToUIManager()
    win:setVisible(true)
    win:bringToTop()
    return win
end

-- HUD 樣式鈕：開窗；同一位玩家已開著就放到最上層
function P.open(panel)
    local UI = ui()
    if not UI or not P.available() then return false end
    local pn = panel and panel.playerNum or 0
    local win = P.win
    if win and win._pn == pn then
        win:bringToTop()
        return true
    end
    if win then finish(win, false) end
    P.win = build(UI, pn)
    return true
end

-- ---------------------------------------------------------------- 事件：等同取消

local function playerNumOf(character)
    return character and character.getPlayerNum and character:getPlayerNum() or nil
end

function P.onExitVehicle(character)
    local pn = playerNumOf(character)
    if pn ~= nil then P.close(pn) end
end

function P.onPlayerDeath(player)
    local pn = playerNumOf(player)
    if pn ~= nil then P.close(pn) end
end

function P.onMainMenuEnter() P.close(nil) end

if Events then
    if Events.OnExitVehicle then Events.OnExitVehicle.Add(P.onExitVehicle) end
    if Events.OnPlayerDeath then Events.OnPlayerDeath.Add(P.onPlayerDeath) end
    if Events.OnMainMenuEnter then Events.OnMainMenuEnter.Add(P.onMainMenuEnter) end
end
