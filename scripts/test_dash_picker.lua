-- test_dash_picker.lua：P2 儀表樣式選擇視窗（client/MDAD_DashPicker.lua）的離線契約。
-- 真的 MDAD_DashSpec.lua＋MDAD_Dash.lua（preview 契約）＋假 PZ／假 MinidoracatUI 框架。
-- 違規證明：MDAD_PICKER_SRC=<改過的副本> lua scripts/test_dash_picker.lua
local ROOT = "MOD/MinidoracatAutoDriveFor42/Contents/mods/MinidoracatAutoDriveFor42/42/media/lua/client/"
local SRC = os.getenv("MDAD_PICKER_SRC") or (ROOT .. "MDAD_DashPicker.lua")

local fails, asserts = 0, 0
local function check(c, msg)
    asserts = asserts + 1
    if not c then fails = fails + 1; print("[FAIL] " .. msg) end
end

-- ---------------------------------------------------------------- 假 PZ
local FONT_H = 19
local screen = { w = 1920, h = 1080 }
local textCalls = 0
-- 回 key 去掉 MOD 前綴：量出的寬度接近真字串，頁尾的單位組、色調鈕、按鈕才排得下
function getText(k) textCalls = textCalls + 1; return (k:gsub("^UI_MinidoracatAutoDrive_", "")) end
local tm = {}
function tm:getFontHeight() return FONT_H end
function tm:MeasureStringX(_, s) return #s * 7 end
function getTextManager() return tm end
UIFont = { Small = "Small" }
local texMap = {}
function getTexture(path) return texMap[path] end
function getPlayerScreenLeft() return 0 end
function getPlayerScreenTop() return 0 end
function getPlayerScreenWidth() return screen.w end
function getPlayerScreenHeight() return screen.h end
local handlers = {}
local function event(name) return { Add = function(fn) handlers[name] = fn end } end
Events = { OnExitVehicle = event("OnExitVehicle"), OnPlayerDeath = event("OnPlayerDeath"),
    OnMainMenuEnter = event("OnMainMenuEnter") }

-- 假 ISUIElement：draw 只累加計數（不配置，render-pure 才量得出被測碼自己的配置）
ISPanel = {}
ISPanel.__index = ISPanel
function ISPanel:derive(name)
    local o = {}
    setmetatable(o, self)
    self.__index = self
    o.Type = name
    return o
end
function ISPanel.new(class, x, y, w, h)
    local o = setmetatable({}, class)
    class.__index = class
    o.x, o.y, o.width, o.height, o.visible, o.kids = x, y, w, h, true, {}
    o.nRect, o.nBorder, o.nText, o.nTex = 0, 0, 0, 0
    return o
end
function ISPanel:initialise() end
function ISPanel:addChild(c) c.parent = self; self.kids[#self.kids + 1] = c end
function ISPanel:setX(v) self.x = v end
function ISPanel:setY(v) self.y = v end
function ISPanel:getX() return self.x end
function ISPanel:getY() return self.y end
function ISPanel:setWidth(v) self.width = v end
function ISPanel:setHeight(v) self.height = v end
function ISPanel:setVisible(v) self.visible = v end
function ISPanel:getIsVisible() return self.visible end
function ISPanel:addToUIManager() self.inUI = true end
function ISPanel:removeFromUIManager() self.inUI = false end
function ISPanel:bringToTop() self.tops = (self.tops or 0) + 1 end
function ISPanel:drawRect() self.nRect = self.nRect + 1 end
function ISPanel:drawRectBorder() self.nBorder = self.nBorder + 1 end
function ISPanel:drawText() self.nText = self.nText + 1 end
function ISPanel:drawTextureScaledAspect() self.nTex = self.nTex + 1 end
ISButton = ISPanel:derive("ISButton") -- MDAD_Dash.lua 載入時 derive
-- 滑鼠：元件的 mouse＝{x, y}（元件內座標），nil＝不在上面
function ISPanel:isMouseOver() return self.mouse ~= nil end
function ISPanel:getMouseX() return self.mouse and self.mouse[1] or -1 end
function ISPanel:getMouseY() return self.mouse and self.mouse[2] or -1 end
function ISPanel:getAbsoluteY() return (self.parent and self.parent:getAbsoluteY() or 0) + self.y end
local mouseSX = 321 -- 螢幕座標的滑鼠 x
function getMouseX() return mouseSX end
local core = { getScreenWidth = function() return screen.w end }
function getCore() return core end
-- 原版 ISButton:updateTooltip（ISButton.lua:316-346）的形狀：滑鼠在上且有 tooltip 就建／顯示提示框、放在元件底下，否則收掉
function ISButton.updateTooltip(self)
    if self:isMouseOver() and self.tooltip then
        if not self.tooltipUI then
            self.tooltipUI = ISPanel.new(ISPanel, 0, 0, 0, 0)
            self.tooltipUI.visible = false
            self.tooltipUI.setDesiredPosition = function(t, x, y) t.x, t.y = x, y end
        end
        local t = self.tooltipUI
        if not t.visible then
            t:addToUIManager()
            t:setVisible(true)
        end
        t.description = self.tooltip
        t:setDesiredPosition(getMouseX(), self:getAbsoluteY() + self.height + 8)
    elseif self.tooltipUI and self.tooltipUI.visible then
        self.tooltipUI:setVisible(false)
        self.tooltipUI:removeFromUIManager()
    end
end

-- 假 MinidoracatUI v1
local PALETTE = {}
for _, t in ipairs({ "selected", "card", "accent", "border", "textDisabled", "text", "textMuted", "textFaint", "well" }) do
    PALETTE[t] = { r = 0.5, g = 0.5, b = 0.5, a = 1 }
end
local Window = ISPanel:derive("Window")
function Window.new(o)
    local w = ISPanel.new(Window, o.x or 0, o.y or 0, o.width or 240, o.height or 160)
    w.theme, w.title, w.onClose, w._titleH = o.theme, o.title, o.onClose, math.max(24, FONT_H + 10)
    return w
end
function Window:contentTop() return self._titleH end
function Window:close()
    self:setVisible(false)
    if self.onClose then self.onClose(self) end
end
local Scroll = ISPanel:derive("Scroll")
function Scroll.new() return ISPanel.new(Scroll, 0, 0, 200, 200) end
function Scroll:contentWidth() return self.width - 12 end
local Button = ISPanel:derive("Button")
function Button.new(o)
    local b = ISPanel.new(Button, o.x or 0, o.y or 0, o.width or 1, o.height or FONT_H + 10)
    b.title, b.style, b.target, b.onClick = o.title, o.style, o.target, o.onClick
    return b
end
local function press(b) b.onClick(b.target, b) end
MinidoracatUI = { v1 = {
    API_MAJOR = 1, Window = Window, ScrollPanel = Scroll, Button = Button,
    Theme = { create = function() return { colors = PALETTE } end },
    Skin = {
        fill = function(el, x, y, w, h, c) el:drawRect(x, y, w, h, c.a, c.r, c.g, c.b) end,
        border = function(el, x, y, w, h, c) el:drawRectBorder(x, y, w, h, c.a, c.r, c.g, c.b) end,
    },
    Text = { fit = function(s, w)
        if w <= 0 then return "" end
        if #s * 7 <= w then return s end
        return string.sub(s, 1, math.max(0, math.floor(w / 7) - 3)) .. "..."
    end },
} }

-- 假 HUD：選項表＋寫入紀錄
local options, writes, relayouts, hasMO = {}, {}, 0, true
local THEME_KEYS = {}
for i = 1, 11 do THEME_KEYS[i] = "UI_Theme" .. i end
MDAD = { HUD = {
    THEME_KEYS = THEME_KEYS,
    optionIndex = function(id, def, mx)
        local v = options[id]
        if type(v) == "number" and v >= 1 and v <= mx then return v end
        return def
    end,
    setClientOption = function(id, v) writes[#writes + 1] = id .. "=" .. v; options[id] = v end,
    stageClientOption = function(id, v) writes[#writes + 1] = id .. "=" .. v .. "~"; options[id] = v end,
    relayout = function() relayouts = relayouts + 1 end,
    hasModOptions = function() return hasMO end,
} }

dofile(ROOT .. "MDAD_Dash.lua") -- 遊戲的載入順序：Dash 在 Spec 前（檔名不分大小寫排序）
dofile(ROOT .. "MDAD_DashSpec.lua")
local D = MDADDash
local retroReady = { R1 = true, R2 = true }
D.Modern = {}
D.Retro = { ready = function(id) return retroReady[id] == true end }
dofile(SRC)
local P = MDADDashPicker

local function reset(opts)
    if P.win then P.cancel() end
    for k in pairs(options) do options[k] = nil end
    for k, v in pairs(opts or {}) do options[k] = v end
    for i = #writes, 1, -1 do writes[i] = nil end
    relayouts = 0
    P._tex = {}
end
local function cardOf(style)
    for _, c in ipairs(P.win._cards) do if c.style == style then return c end end
end
local function clickCard(style)
    local c = cardOf(style)
    return P.win._wall:onMouseDown(c.x + 4, c.y + 4)
end
local function openPicker(pn)
    return P.open({ playerNum = pn or 0 })
end
local saved = { HUDTheme = 6, DashToneA = 2, DashToneC = 1, DashToneR1 = 3 }

-- ---------------------------------------------------------------- 可用性與開窗
reset(saved)
check(P.available() == true, "(dash-open) 框架＋modOptions 齊全時 available")
hasMO = false
check(P.available() == false, "(dash-open) 沒有 modOptions 時 available=false（HUD 退回輪換）")
hasMO = true
local ui = MinidoracatUI
MinidoracatUI = nil
check(P.available() == false and openPicker(0) == false and P.win == nil, "(dash-open) 框架缺席不開窗")
MinidoracatUI = ui
check(openPicker(0) == true and P.win ~= nil and P.win.inUI and P.win.visible, "(dash-open) 開窗並加入 UIManager")
local win = P.win
check(win._style == 6 and win._saved == 6 and win._tones.A == 2 and win._tones.R1 == 3 and win._tones.B == 1,
    "(dash-open) 草稿＝存檔值")
check(openPicker(0) == true and P.win == win and win.tops == 2, "(dash-open) 再按一次只放到最上層")
check(relayouts == 0 and D.preview == nil, "(dash-open) 開窗不預覽")

-- ---------------------------------------------------------------- (dash-preview)
check(P.select(7) == true and D.preview and D.styleIndex(6) == 7 and relayouts == 1,
    "(dash-preview) select 只設 preview.style 並 relayout")
check(P.setTone("C", 3) == true and D.toneIndex("C") == 3 and relayouts == 2, "(dash-preview) setTone 經 preview 生效")
clickCard(5)
check(win._style == 5 and D.styleIndex(6) == 5, "(dash-preview) 點卡片切換選取")
local c10 = cardOf(10)
local s = win._sw
local sx2 = c10.x + c10.w - 8 - 3 * s - 2 * 4 -- 第 2 個色塊（共 4）
win._wall:onMouseDown(sx2 + 1, c10.ty + 1)
check(win._style == 10 and D.toneIndex("R1") == 2, "(dash-preview) 點復古卡色塊＝選它並換色調")
local chip = win._chips[4]
win._foot:onMouseDown(chip.x + 2, win._row2Y + 2)
check(D.toneIndex("R1") == 4 and win._tones.R1 == 4, "(dash-preview) 點頁尾色調鈕換色調")
P.select(1)
check(win._chips == nil and type(win._fNoTone) == "string", "(dash-preview) HUD 主題沒有色調鈕、改顯示提示")
check(#writes == 0 and options.HUDTheme == 6 and options.DashToneR1 == 3, "(dash-preview) 預覽不寫任何選項")
check(cardOf(6).tagX and win._saved == 6, "(dash-preview) 使用中標籤仍標存檔款")

-- ---------------------------------------------------------------- (dash-cancel)
local function cancelCase(label, how)
    reset(saved)
    openPicker(0)
    local w = P.win
    P.select(8)
    P.setTone("D", 5)
    local before = relayouts
    how(w)
    check(P.win == nil and D.preview == nil and #writes == 0 and options.HUDTheme == 6 and options.DashToneD == nil
        and relayouts == before + 1 and w.visible == false and w.inUI == false,
        "(dash-cancel) " .. label .. "：清 preview、relayout、關窗、不寫選項")
end
cancelCase("取消鈕", function(w) press(w._cancelBtn) end)
cancelCase("標題列 X", function(w) w:close() end)
cancelCase("close(0)", function() P.close(0) end)
cancelCase("Esc", function(w) check(w:onEscape() == true, "(dash-cancel) Esc 回 true＝已處理") end)
reset(saved)
openPicker(0)
P.close(1)
check(P.win ~= nil, "(dash-cancel) close(別的玩家) 不關")

-- ---------------------------------------------------------------- (dash-apply)
reset(saved)
openPicker(0)
win = P.win
P.setTone("A", 3) -- 換別款的色調會先選它
P.setTone("A", 2) -- 改回存檔值＝沒變
P.select(7)
P.setTone("C", 4)
press(win._applyBtn)
check(#writes == 2 and writes[1] == "DashToneC=4~" and writes[2] == "HUDTheme=7",
    "(dash-apply) 只寫 HUDTheme 與有變的 DashTone；色調只設值，最後 HUDTheme 一次套用存檔: " .. table.concat(writes, ","))
check(D.preview == nil and P.win == nil and win.inUI == false and relayouts >= 1, "(dash-apply) 套用後清 preview 並關窗")

-- ---------------------------------------------------------------- (dash-exit)
local function who(pn) return { getPlayerNum = function() return pn end } end
reset(saved)
openPicker(0)
P.select(9)
handlers.OnExitVehicle(who(1))
check(P.win ~= nil, "(dash-exit) 別的玩家下車不關")
handlers.OnExitVehicle(who(0))
check(P.win == nil and D.preview == nil and #writes == 0, "(dash-exit) 下車＝取消")
reset(saved)
openPicker(0)
P.select(9)
handlers.OnPlayerDeath(who(0))
check(P.win == nil and D.preview == nil and #writes == 0, "(dash-exit) 死亡＝取消")
reset(saved)
openPicker(0)
P.select(9)
handlers.OnMainMenuEnter()
check(P.win == nil and D.preview == nil and #writes == 0, "(dash-exit) 回主選單＝取消")

-- ---------------------------------------------------------------- (dash-thumb-missing)
reset(saved)
local okOpen = pcall(openPicker, 0)
local okDraw = okOpen and pcall(P.win._wall.prerender, P.win._wall)
check(okOpen and okDraw and P.win._wall.nTex == 0 and P.win._wall.nBorder > 0,
    "(dash-thumb-missing) 縮圖全缺不報錯、畫佔位框")
check(cardOf(1).th == 0 and cardOf(5).th > 0 and cardOf(5).tex == nil, "(dash-thumb-missing) HUD 主題退文字卡、現代留佔位框")
reset(saved)
for _, sid in ipairs(P.SIDS) do texMap[P.THUMB .. sid .. ".png"] = { sid = sid } end
openPicker(0)
P.win._wall:prerender()
check(P.win._wall.nTex == 11 and cardOf(1).th > 0, "(dash-thumb-missing) 有縮圖時 11 張都畫")
for k in pairs(texMap) do texMap[k] = nil end

-- ---------------------------------------------------------------- (dash-unusable)
retroReady.R2 = false
reset(saved)
openPicker(0)
win = P.win
check(cardOf(11).enabled == false and cardOf(10).enabled == true, "(dash-unusable) 不能用的款卡片停用")
check(P.select(11) == false and win._style == 6, "(dash-unusable) select 不能用的款回 false")
clickCard(11)
check(win._style == 6 and P.setTone("R2", 2) == false and D.preview == nil and relayouts == 0,
    "(dash-unusable) 點停用卡片／換它的色調都不預覽")
retroReady.R2 = true

-- ---------------------------------------------------------------- (dash-small-screen)
local function colsOf(first, last)
    local xs, n = {}, 0
    for st = first, last do
        local x = cardOf(st).x
        if not xs[x] then xs[x] = true; n = n + 1 end
    end
    return n
end
reset(saved)
openPicker(0)
check(colsOf(5, 9) == 3 and colsOf(1, 4) == 4 and colsOf(10, 11) == 2, "(dash-small-screen) 1920x1080 三組 4／3／2 欄")
check(P.win.y + P.win.height <= 1080 - 168, "(dash-small-screen) 1080p 底緣在 168 之上")
screen.w, screen.h, FONT_H = 960, 540, 16
reset(saved)
openPicker(0)
win = P.win
check(colsOf(5, 9) == 2 and colsOf(1, 4) == 2, "(dash-small-screen) 960x540 換兩欄")
check(win.y + win.height <= 540 - 168 and win.x >= 0 and win.x + win.width <= 960,
    string.format("(dash-small-screen) 960x540 視窗在畫面內、底緣 <= 372（y=%d h=%d）", win.y, win.height))
check(win._scroll.height < win._wall.height, "(dash-small-screen) 960x540 縮圖牆可捲動")
check(win._cancelBtn.x + win._cancelBtn.width <= win._applyBtn.x and win._applyBtn.x + win._applyBtn.width
    <= win._foot.width and win._applyBtn.width >= 84, "(dash-small-screen) 按鈕不重疊、不超出頁尾、寬 >= 84")
local lastChip = win._chips[#win._chips]
check(win._uLblX >= 0 and lastChip.x + lastChip.w + 16 <= win._uLblX
    and win._uPills[2].x + win._uPills[2].w + 16 <= win._cancelBtn.x,
    "(dash-small-screen) 960x540 單位組在取消左邊、色調鈕停在它前面")
screen.w, screen.h, FONT_H = 1920, 1080, 19

-- ---------------------------------------------------------------- (dash-render-pure)
reset(saved)
openPicker(0)
P.select(10) -- 復古卡 4 色塊＋色調鈕都畫
local wall, foot = P.win._wall, P.win._foot
wall:prerender(); foot:prerender() -- 暖身
textCalls = 0
collectgarbage("collect")
collectgarbage("stop")
local kb0 = collectgarbage("count")
for _ = 1, 200 do
    wall:prerender()
    foot:prerender()
end
local bytes = (collectgarbage("count") - kb0) * 1024
collectgarbage("restart")
check(bytes < 1024, string.format("(dash-render-pure) 200 幀配置 %.0f bytes < 1KB", bytes))
check(textCalls == 0, "(dash-render-pure) render 不呼叫 getText: " .. textCalls)
reset(saved)

-- ---------------------------------------------------------------- (dash-swatch-tip)
-- 復古卡色塊的滑鼠提示＝色調名稱（1207h，2026-12-07 使用者裁定）。違規證明（temp/vp_1207h.py）：wallPrerender 不呼叫
-- wallTip、提示框不移到色塊那列下方、關窗不收提示框，各讓下面一項紅。
do
    reset(saved)
    openPicker(0)
    local w = P.win
    local wl, r1, sw = w._wall, cardOf(10), w._sw
    local function hover(x, y)
        wl.mouse = x and { x, y } or nil
        wl:prerender()
        local t = wl.tooltipUI
        return t and t.visible and t.description or nil
    end
    local sx3 = r1.x + r1.w - 8 - 2 * sw - 4 -- 第 3 個色塊（共 4）＝白字紅針
    check(hover(sx3 + 1, r1.ty + 1) == w._toneText.white and w._toneText.white == "DashTone_white",
        "(dash-swatch-tip) hovering an R1 swatch shows that tone's name")
    local tip = wl.tooltipUI
    check(tip and tip.y == wl:getAbsoluteY() + r1.ty + w._fontH + 8 and tip.x == 321,
        "(dash-swatch-tip) the tip sits under the swatch row, not under the whole wall (" .. tostring(tip and tip.y) .. ")")
    mouseSX, tip.width = 1900, 100
    hover(sx3 + 1, r1.ty + 1)
    check(tip.x == 1820, "(dash-swatch-tip) a tip near the right edge is kept on screen (x=" .. tostring(tip.x) .. ")")
    mouseSX = 321
    check(hover(r1.x + 4, r1.y + 4) == nil and hover(sx3 + 1, r1.ty + 1) ~= nil and hover(nil) == nil,
        "(dash-swatch-tip) off the swatch or off the wall the tip goes away")
    -- 現代卡的單一色塊只是目前色調的標示：沒有提示，點它＝點卡片（選款、色調不變）
    local a5 = cardOf(5)
    local ax, toneA = a5.x + a5.w - 8 - sw + 1, w._tones.A
    local noTip = hover(ax, a5.ty + 1) == nil
    wl:onMouseDown(ax, a5.ty + 1)
    check(noTip and w._style == 5 and w._tones.A == toneA and toneA ~= 1,
        "(dash-swatch-tip) a modern card's single swatch has no tip and clicking it keeps the tone")
    hover(sx3 + 1, r1.ty + 1)
    collectgarbage("collect")
    collectgarbage("stop")
    local kb0, t0 = collectgarbage("count"), textCalls
    for _ = 1, 200 do wl:prerender() end
    local bytes = (collectgarbage("count") - kb0) * 1024
    collectgarbage("restart")
    check(bytes < 1024 and textCalls == t0,
        string.format("(dash-swatch-tip) 200 hovered frames allocate %.0f bytes < 1KB and call no getText", bytes))
    P.cancel()
    check(tip and tip.visible == false and tip.inUI == false, "(dash-swatch-tip) closing the window removes a showing tip")
end

-- ---------------------------------------------------------------- (dash-units-pick)
-- 頁尾單位組（1207j，2026-12-07 使用者裁定：km/h／mph 兩顆鈕、套用才存、窄時色調鈕先讓）
do
    reset(saved)
    openPicker(0)
    local w = P.win
    local pl = w._uPills
    check(w._units == 1 and w._origUnits == 1 and w._pv.units == 1,
        "(dash-units-pick) the draft starts at the saved unit (metric when unset)")
    w._foot:onMouseDown(pl[2].x + 2, w._row2Y + 2)
    check(D.preview and D.preview.units == 2 and w._units == 2 and #writes == 0 and relayouts == 1,
        "(dash-units-pick) clicking mph previews it and writes nothing")
    P.cancel()
    check(D.preview == nil and #writes == 0 and options.Units == nil, "(dash-units-pick) cancel drops the unit preview")
    reset(saved)
    openPicker(0)
    P.setUnits(2)
    press(P.win._applyBtn)
    check(#writes == 2 and writes[1] == "Units=2~" and writes[2] == "HUDTheme=6",
        "(dash-units-pick) apply stages Units, then HUDTheme saves once: " .. table.concat(writes, ","))
    reset({ HUDTheme = 6, Units = 2 })
    openPicker(0)
    w = P.win
    P.setUnits(1)
    P.setUnits(2)
    check(P.setUnits(3) == false and w._units == 2, "(dash-units-pick) setUnits rejects values other than 1 and 2")
    press(w._applyBtn)
    check(#writes == 1 and writes[1] == "HUDTheme=6", "(dash-units-pick) apply without a unit change does not write Units")
end

-- ---------------------------------------------------------------- (dash-pick-width)
-- 16 語：遊戲字型＋真翻譯（scripts/dash_width.lua），1920x1080 與 1366x768 開窗、逐款選取，
-- 組標題、卡片名、頁尾名稱／說明／提示都不被 Text.fit 截尾，色調鈕不退成只剩色塊，單位組不壓到色調鈕與「取消」
do
    local W = dofile("scripts/dash_width.lua")
    if not W.lang("EN") then
        print("[SKIP] (dash-pick-width) game fonts not found (set PZ_PATH)")
    else
        local UIv1 = MinidoracatUI.v1
        local savedFit, savedMS, savedFH, savedGT = UIv1.Text.fit, tm.MeasureStringX, tm.getFontHeight, getText
        local savedKeys = {}
        local real = { "Metal", "Minimal", "Family", "Wings", "DashA", "DashB", "DashC", "DashD", "DashE", "DashR1", "DashR2" }
        for i = 1, 11 do savedKeys[i], THEME_KEYS[i] = THEME_KEYS[i], "UI_MinidoracatAutoDrive_HUDTheme" .. real[i] end
        local bad, cuts = {}, {}
        UIv1.Text.fit = function(s, w, font)
            if w > 0 and tm:MeasureStringX(font, s) <= w then return s end
            cuts[#cuts + 1] = s
            return "..."
        end
        for _, lang in ipairs(W.LANGS) do
            local L = W.lang(lang)
            tm.MeasureStringX, tm.getFontHeight, getText = L.measure, L.height, L.text
            FONT_H = L.height(nil, UIFont.Small)
            -- 960x540（頁尾設計寬 920）只查單位組不重疊：名字截尾、色調鈕退成色塊是窄畫面本來的退法
            for _, size in ipairs({ { 1920, 1080 }, { 1366, 768 }, { 960, 540, narrow = true } }) do
                screen.w, screen.h = size[1], size[2]
                reset(saved)
                for i = #cuts, 1, -1 do cuts[i] = nil end
                openPicker(0)
                for style = 1, 11 do
                    P.select(style)
                    for _, ch in ipairs(P.win._chips or {}) do
                        if ch.text == "" then cuts[#cuts + 1] = "tone chips compact @" .. style end
                    end
                    local w, chips = P.win, P.win._chips
                    local last = chips and chips[#chips]
                    if (last and last.x + last.w + 16 > w._uLblX)
                        or w._uPills[2].x + w._uPills[2].w + 16 > w._cancelBtn.x then
                        cuts[#cuts + 1] = "units overlap @" .. style
                    end
                end
                if size.narrow then
                    for i = #cuts, 1, -1 do
                        if not cuts[i]:find("^units overlap") then table.remove(cuts, i) end
                    end
                end
                if #cuts > 0 then bad[#bad + 1] = lang .. "@" .. size[1] .. ": " .. table.concat(cuts, " | ") end
            end
        end
        UIv1.Text.fit, tm.MeasureStringX, tm.getFontHeight, getText = savedFit, savedMS, savedFH, savedGT
        for i = 1, 11 do THEME_KEYS[i] = savedKeys[i] end
        screen.w, screen.h, FONT_H = 1920, 1080, 19
        reset(saved)
        check(#bad == 0, "(dash-pick-width) 16 語在 1920x1080 與 1366x768 都不截字、960x540 單位組不重疊（" .. #bad .. " 組："
            .. table.concat(bad, "; ", 1, math.min(#bad, 8)) .. "）")
    end
end

print(string.format("test_dash_picker: %d 項斷言、%d 項失敗", asserts, fails))
