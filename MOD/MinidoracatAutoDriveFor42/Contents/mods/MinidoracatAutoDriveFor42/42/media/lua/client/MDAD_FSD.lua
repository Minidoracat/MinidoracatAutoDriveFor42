-- MDAD_FSD.lua — FSD 卡片（1024a）。坐換掉原版儀表的選配儀表 MOD 的車（MDAD.HUD.teslaRect 可見）時，HUD 面板
-- （MDADHUDPanel）不走四種主題，改成貼在那個儀表上方、同寬的一張卡：左邊航向朝上的場景，右欄狀態晶片／巡航上限／
-- 預計抵達／主鈕，下排檔位與策略鍵；可收成一顆晶片。其他車完全不經過本檔。
--
-- 分工：控制鈕、回呼、250ms refresh 算的字串全部沿用 MDAD_HUD（同一批 ISButton 子元件，只換位置與配色）；本檔只管
-- 卡片版面（layout／reposition）、狀態對照與配色（refresh 尾端）、繪製（prerender／render）。場景資料讀
-- MDADScene 快照（MDAD_Scene.lua，HUD update 每 0.1 秒 build）；prerender 只讀快照＋一次 getTimestampMs 外推，
-- 不讀遊戲狀態、不配置 table／closure。線段一律 drawPolygon（引擎 DrawLine 的寬度往斜角推，MiniMap 踩過），
-- 場景用 setStencilRect 裁在自己的矩形內。
-- 引擎出處：UIElement.DrawPolygon（UIElement.java:531-546，貼圖 nil＝純色，GenericSpriteRenderState.java:962）、
-- setStencilRect／clearStencilRect（UIElement.java:1875-1926；Lua 包裝 ISUIElement.lua:459、1254）、
-- 子元件畫在面板 prerender 之後、render 之前（UIElement.java:1615-1635）。

if not MDADStorage then require "MDAD_Storage" end
MDADFSD = MDADFSD or {}
local F = MDADFSD

local floor, max, sqrt = math.floor, math.max, math.sqrt

local function rgb(r, g, b, a)
    return { r = r / 255, g = g / 255, b = b / 255, a = a or 1 }
end

-- 色票＝選配儀表 MOD 的儀表 token（它的 references/hud.md「顏色」），綠色只給抵達（充電／回收的語意），自駕中是藍。
local T = {
    bg = rgb(18, 20, 23, 0.94), surface = rgb(30, 34, 39), track = rgb(46, 52, 59),
    text = rgb(243, 245, 247), text2 = rgb(174, 182, 191), text3 = rgb(142, 152, 163),
    accent = rgb(91, 140, 255), accentFill = rgb(62, 106, 225), ok = rgb(61, 214, 140),
    warn = rgb(245, 181, 68), danger = rgb(255, 107, 107), white = rgb(255, 255, 255),
    scene = rgb(14, 16, 19), road = rgb(32, 37, 43), curb = rgb(58, 65, 72), parked = rgb(74, 82, 91),
    ego = rgb(230, 233, 237), glass = rgb(42, 48, 55), clear = rgb(0, 0, 0, 0), hover = rgb(46, 52, 59, 0.6),
    -- 停著的車（2026-10-25 使用者裁定：對路面與場景底色 ≥3:1，WCAG 相對亮度）：側面對路面 3.11、頂面 4.17
    parkedSide = rgb(104, 113, 123), parkedTop = rgb(124, 134, 145),
}
F.COLORS = T
-- 卡片不透明度（2026-11-23 使用者裁定只做 FSD 卡片）：只縮底色（卡片底、場景底、路面、按鈕底），文字、圖示、
-- 路徑與場景裡的物件不變淡。BASE_A＝100% 時的 alpha；選項在 HUD（FSDOpacity），refresh 每 250ms 讀一次。
local BASE_A = { bg = T.bg.a, scene = T.scene.a, road = T.road.a, surface = T.surface.a, track = T.track.a }
F.OPACITY = { 1, 0.8, 0.6 }
F._opacity = 1 -- 重新載入時 T 剛重建＝100%
function F.setOpacity(o)
    if o == F._opacity then return end
    F._opacity = o
    for k, a in pairs(BASE_A) do T[k].a = a * o end
end

-- 透視：前方 y 公尺的縮放 w＝D0/(D0+y)；畫面 y 從自車往上壓縮到 FAR，橫向乘 w。NEAR＝自車後方也畫到的距離，
-- YMIN 防除以 0。KF＝橫向相對縱向的放大（路面看起來比 1:1 寬，同原廠視覺）。
local D0, FAR, NEAR, YMIN, KF = 15, 52, -4, -9, 1.3
local PATH_HW = 0.55  -- 路徑帶半寬（公尺）
-- 軟目標畫成直立柱、車輛畫成有高度的方塊（高度用橫向比例 pK×w 換像素）：場景高度只有約 130px 卻涵蓋 56m，
-- 30–50m 外的車只有 1–2px 深，平面多邊形看起來是一條線（實機 1024a6 車牆截圖）。
local ZOM_W, ZOM_H = 0.5, 1.6
local VEH_H = 1.4
local EGO_HW, EGO_HL = 0.95, 2.35
-- DESIGN_W：Tesla 儀表的設計寬（S=1 時 hudRect 的寬，Tesla references/hud.md 的 hudRect 契約；2026-10-26 拿掉尾門鍵後 552→506）
local DESIGN_W, CARD_GAP = 506, 8
local AMBER = { dodging = true, unstick = true, side = true, lowfps = true, areawait = true, rehitch = true,
    rehitchwait = true, rehitchfound = true, rehitchback = true, uturn = true, uturnslow = true }
local HOT = { zombie = true, animal = true, player = true }

-- 每幀的投影參數與外推量（prerender 寫、proj／mv 讀；純量 upvalue，不配置）
local pcx, pyE, pH, pInv, pK = 0, 0, 1, 1, 1
local ca, sa, mx, my = 1, 0, 0, 0
local LX, LY, RX, RY = {}, {}, {}, {}

local function proj(x, y)
    if y < YMIN then y = YMIN end
    local w = D0 / (D0 + y)
    return pcx + x * pK * w, pyE - pH * (1 - w) * pInv, w
end

local function mv(x, y)
    local X, Y = x - mx, y - my
    return X * ca - Y * sa, X * sa + Y * ca
end

local function poly(p, x1, y1, x2, y2, x3, y3, x4, y4, c, a)
    p:drawPolygon(nil, x1, y1, x2, y2, x3, y3, x4, y4, c.r, c.g, c.b, a or c.a)
end

-- 螢幕空間固定像素寬的線（四邊形）
local function line(p, x1, y1, x2, y2, hw, c)
    local dx, dy = x2 - x1, y2 - y1
    local len = sqrt(dx * dx + dy * dy)
    if len < 0.5 then return end
    local nx, ny = -dy / len * hw, dx / len * hw
    poly(p, x1 + nx, y1 + ny, x2 + nx, y2 + ny, x2 - nx, y2 - ny, x1 - nx, y1 - ny, c)
end

local function skin()
    local ui = MinidoracatUI and MinidoracatUI.v1
    return ui and ui.API_MAJOR == 1 and ui.Skin or nil
end

local function fill(p, x, y, w, h, c)
    local fw = skin()
    if fw then return fw.fill(p, x, y, w, h, c, "round") end
    p:drawRect(x, y, w, h, c.a, c.r, c.g, c.b)
end

-- 自車座標的軸對齊矩形 [x0,x1]×[y0,y1]（公尺）投影成四邊形（前窄後寬）
local function box(p, x0, y0, x1, y1, c)
    local ax, ay = proj(x0, y1)
    local bx, by = proj(x1, y1)
    local cx, cy = proj(x1, y0)
    local dx, dy = proj(x0, y0)
    poly(p, ax, ay, bx, by, cx, cy, dx, dy, c)
end

local function rect(b, x, y, w, h)
    b:setX(x)
    b:setY(y)
    b:setWidth(w)
    b:setHeight(h)
end

local function copy(t, s)
    t.r, t.g, t.b, t.a = s.r, s.g, s.b, s.a
end

-- ISButton 配色：不呼叫 setEnable（HUD updateButtons 已依策略鎖設好可否點擊，setEnable 會用快照覆寫顏色）。
local function tint(b, bg, fg)
    copy(b.backgroundColor, bg)
    copy(b.backgroundColorMouseOver, T.hover)
    b.borderColor.a = 0
    copy(b.textColor, fg)
    if b.textureColor then copy(b.textureColor, fg) end
end

local function textW(font, s)
    return getTextManager():MeasureStringX(font, s or "")
end

local function fits(s, w)
    return s ~= nil and textW(UIFont.Small, s) <= w
end

-- 大字狀態縮到 Small 字高還放得下（F.refresh 的縮放下限；抵達站名放不下就退「已抵達」）
function F.bigFits(p, s, w)
    return s ~= nil and textW(UIFont.Large, s) * (p._fontH or 16) <= w * (p._fLargeH or 24)
end

-- 沿路線還剩多遠：數值與進位規則同 HUD 的滑鼠提示（HUD.distParts），這裡只接短單位字。
F.DIST_UNIT = { "km", "m", "mi", "ft" }
function F.distText(m, imperial)
    local text, unit = MDAD.HUD.distParts(m, imperial)
    return text and (text .. " " .. F.DIST_UNIT[unit]) or nil
end

local function hideAll(p)
    for i = 1, 4 do p.gearButtons[i]:setVisible(false) end
    p.cycleButton:setVisible(false)
    p.zombieButton:setVisible(false)
    p.corpseButton:setVisible(false)
    p.autoButton:setVisible(false)
    p.animalButton:setVisible(false)
    p.speedButton:setVisible(false)
    p.contButton:setVisible(false)
    p.actionButton:setVisible(false)
    p.homeButton:setVisible(false)
    p.themeButton:setVisible(false)
    p.wingButton:setVisible(false)
    p.voiceButton:setVisible(false)
    p.detourButton:setVisible(false)
    p.posButton:setVisible(false)
    p.statusTip:setVisible(false)
    p.capTip:setVisible(false)
    p.etaTip:setVisible(false)
    p.volumeSlider:setVisible(false)
    p.collapseButton:setVisible(true)
end

-- 卡片位置（2026-12-09 issue #12，選項 FSDCardPos＝HUD.fsdCardPos）：1 儀表上方（預設，2026-10-24 裁定）、2 左側、3 右側、
-- 4 自訂（玩家拖過的位置，見下方拖動）。卡片與晶片共用一套：底邊是錨、往上長；側邊時底邊對齊儀表底、靠儀表那一緣離儀表
-- CARD_GAP×S。側邊出畫面或壓到充電卡／小地圖／原版左側欄就換另一側，再不行退上方；自訂位置夾回畫面，壓到儀表或充電卡
-- 也退上方。上方＝貼儀表上方 CARD_GAP×S、水平置中，充電卡開著（_ccY＝它的頂邊，HUD.chargeCardTop）就疊在它上方，是無條件退路。
-- 只假設儀表矩形在哪（hudRect），不假設它貼底或置中。
local function hit(x, y, w, h, rx, ry, rw, rh)
    return rx ~= nil and x < rx + rw and rx < x + w and y < ry + rh and ry < y + h
end

-- side＝側邊候選（另外避開小地圖與原版左側欄；自訂位置是玩家自己放的，不管這兩個）
local function usable(p, x, y, w, h, side)
    local pn = p.playerNum
    local left, top = getPlayerScreenLeft(pn), getPlayerScreenTop(pn)
    if x < left or y < top or x + w > left + getPlayerScreenWidth(pn) or y + h > top + getPlayerScreenHeight(pn) then
        return false
    end
    if hit(x, y, w, h, p._tsX, p._tsY, p._tsW, p._tsH) then return false end
    if p._ccY then
        local cy, cx, cw, ch = MDAD.HUD.chargeCardTop(pn)
        if hit(x, y, w, h, cx, cy, cw, ch) then return false end
    end
    if not side then return true end
    local mx, my, mw, mh = p:miniMapRect()
    if hit(x, y, w, h, mx, my, mw, mh) then return false end
    local pd = getPlayerData(pn)
    local eq = pd and pd.equipped -- ISEquippedItem（ISPlayerDataObject.lua:98），先例 MDAD_Dash.lua D.sideBarInset
    return not (eq and eq:isVisible() and hit(x, y, w, h, eq:getX(), eq:getY(), eq:getWidth(), eq:getHeight()))
end

function F.posMode()
    local hud = MDAD.HUD
    return type(hud.fsdCardPos) == "function" and hud.fsdCardPos() or 1
end

-- 自訂位置存本機檔（每位分割畫面玩家一檔，跨存檔與角色）：一行「dx dy」＝卡片底邊中點相對儀表底邊中點的偏移，以 S 為單位，
-- 換解析度、字級時跟著儀表走。不存角色 modData：MP 伺服器存的是自己那份玩家（GameServer.java:3062），客戶端寫的到不了；
-- 不用 layout.ini：它依解析度分組，換解析度就變成「選項是自訂、位置卻回預設」。cdx[pn]＝false：讀過、沒存過。
F.cdx, F.cdy = F.cdx or {}, F.cdy or {}
function F.posFile(pn) return "MinidoracatAutoDrive/fsd-card-" .. tostring(pn) .. ".txt" end
function F.customOffset(pn)
    local dx = F.cdx[pn]
    if dx == nil then
        dx = false
        local ok, r = pcall(MDADStorage.reader, F.posFile(pn))
        if ok and r then
            local read, line = pcall(function() return r:readLine() end)
            pcall(function() r:close() end)
            local a, b = tostring(read and line or ""):match("^(%-?[%d%.]+) (%-?[%d%.]+)$")
            a, b = tonumber(a), tonumber(b)
            if a and b and a * 0 == 0 and b * 0 == 0 then dx, F.cdy[pn] = a, b end
        end
        F.cdx[pn] = dx
    end
    if dx then return dx, F.cdy[pn] end
end

function F.reposition(p)
    if p._fDrag then
        -- 拖動中不拉回（refresh 每 250ms 呼叫）；放開被上層別的介面吃掉時在這裡收尾
        if not isMouseButtonDown(0) then return F.dragEnd(p, nil) end
        if p._fDragMoved then return end
    end
    local pn, S = p.playerNum, p._fS or 1
    local gap = floor(CARD_GAP * S + 0.5)
    local w, h = p.width, p.height
    local mode = F.posMode()
    local x, y, at
    if mode == 2 or mode == 3 then
        local by = p._tsY + p._tsH - h
        local a, b = p._tsX - gap - w, p._tsX + p._tsW + gap
        if mode == 3 then a, b = b, a end
        if usable(p, a, by, w, h, true) then
            x, y, at = a, by, mode
        elseif usable(p, b, by, w, h, true) then
            x, y, at = b, by, 5 - mode
        end
    elseif mode == 4 then
        local dx, dy = F.customOffset(pn)
        if dx then
            local left, top = getPlayerScreenLeft(pn), getPlayerScreenTop(pn)
            x = floor(p._tsX + p._tsW / 2 + dx * S - w / 2 + 0.5)
            y = floor(p._tsY + p._tsH + dy * S - h + 0.5)
            x = max(left, math.min(left + getPlayerScreenWidth(pn) - w, x))
            y = max(top, math.min(top + getPlayerScreenHeight(pn) - h, y))
            if usable(p, x, y, w, h, false) then at = 4 else x = nil end
        end
    end
    p._fPosAt = at or 1 -- 實際用到的位置（側邊換邊時是另一側）：E2E 與 test_hud 讀
    if not x then
        x = p._tsX + floor((p._tsW - w) / 2)
        y = (p._ccY or p._tsY) - h - gap
        local top = getPlayerScreenTop(pn)
        if y < top + 4 then y = top + 4 end
    end
    p:setX(x)
    p:setY(y)
end

-- 拖動（只在「自訂」）：卡片空白處按下（MDADHUDPanel:onMouseDown；按在按鈕上引擎先派給子元件，UIElement.java:1069-1093）
-- 或晶片／收合鍵按下（collapseButton.onmousedown，ISButton.lua:55-64）開始。capture 放在頂層面板（UIManager 只看頂層的
-- isCapture，UIManager.java:470-490）。位移用絕對游標（getMouseX）算、不累加 dx：上層別的介面吃掉某幀移動時不漂。
-- 移動超過 4px 才動，同時清掉收合鍵的 pressed，放開就不展開／收合（ISButton.lua:33-49）。
function F.dragBegin(p)
    if not (p._fsd and F.posMode() == 4) then return false end
    p._fDrag, p._fDragMoved = true, false
    p._fDragMX, p._fDragMY, p._fDragPX, p._fDragPY = getMouseX(), getMouseY(), p:getX(), p:getY()
    p:setCapture(true)
    return true
end

function F.dragMove(p)
    if not p._fDrag then return end
    if not isMouseButtonDown(0) then return F.dragEnd(p, nil) end
    local dx, dy = getMouseX() - p._fDragMX, getMouseY() - p._fDragMY
    if not p._fDragMoved then
        if dx * dx + dy * dy <= 16 then return end
        p._fDragMoved = true
        p.collapseButton.pressed = false
    end
    local pn = p.playerNum
    local left, top = getPlayerScreenLeft(pn), getPlayerScreenTop(pn)
    p:setX(max(left, math.min(left + getPlayerScreenWidth(pn) - p.width, p._fDragPX + dx)))
    p:setY(max(top, math.min(top + getPlayerScreenHeight(pn) - p.height, p._fDragPY + dy)))
end

-- 放開：有動過就存偏移再排一次（壓到儀表或充電卡會退上方，見 reposition）。cancel＝隱藏或離開 FSD 版面，不存。
function F.dragEnd(p, cancel)
    if not p._fDrag then return end
    p._fDrag = false
    p:setCapture(false)
    if p._fDragMoved and not cancel and p._tsX then
        local pn, S = p.playerNum, p._fS or 1
        local dx = (p:getX() + p.width / 2 - p._tsX - p._tsW / 2) / S
        local dy = (p:getY() + p.height - p._tsY - p._tsH) / S
        local ok, w = pcall(MDADStorage.writer, F.posFile(pn), false)
        if ok and w then
            pcall(function() w:write(string.format("%.2f %.2f", dx, dy)) end)
            pcall(function() w:close() end)
        end
        -- 排版重新讀實際保存值，避免 PrintWriter 吞錯後只在本場看似成功。
        F.cdx[pn] = nil
    end
    p._fDragMoved = false
    if p._fsd then F.reposition(p) end
end

function F.sizePill(p)
    local w, h = p._fPillW or 160, p._fPillH or 24
    p:setWidth(w)
    p:setHeight(h)
    rect(p.collapseButton, 0, 0, w, h)
    F.reposition(p)
end

-- HUD applyLayout 在貼著選配儀表時改走這裡（m＝HUD measure 的量測表）。
function F.layout(p, m)
    p._fsd = true
    p._detourAllowed, p._showStatusText, p._capChip = false, false, false
    p._speedX, p._capX, p._etaX = nil, nil, nil
    p.capTip.fsd = true
    hideAll(p)
    p.collapseButton.onmousedown = F.dragBegin -- 晶片也能拖（只在自訂位置生效，見 F.dragBegin）
    local S = p._tsW / DESIGN_W
    local fontH = m.fontH
    local pad, gap = max(6, floor(12 * S + 0.5)), max(4, floor(CARD_GAP * S + 0.5))
    local ctrlH = max(m.ctrlH, floor(26 * S + 0.5))
    p._fS, p._fPad, p._fGap, p._fCtrlH = S, pad, gap, ctrlH
    p._fDotS = max(6, floor(8 * S + 0.5))
    p._fPillH = fontH + max(6, floor(10 * S + 0.5))
    -- 晶片右端的展開箭頭（1212）：缺圖就不畫、晶片照字寬
    local okA, arrow = pcall(getTexture, "media/ui/MinidoracatAutoDrive/hud_chevron_up.png")
    p._fArrow = okA and arrow or nil
    p._fArrowS = p._fArrow and max(10, floor(14 * S + 0.5)) or 0
    local largeH = getTextManager():getFontHeight(UIFont.Large)
    local half = floor(gap / 2)
    -- 右欄（1212）：大字狀態 largeH、說明、預計抵達、主鈕列、底列（巡航上限＋位置鈕）
    local colH = largeH + half + fontH + half + fontH + gap + ctrlH + half + fontH
    local sceneH = max(colH, floor(118 * S + 0.5))
    -- 充電卡開著就當場收成晶片（2026-10-27 使用者裁定：展開的卡片疊在充電卡上會蓋到畫面中央的車）。只改這次版面、
    -- 不寫 modData＝玩家的收合選擇不變：原本就收合的不算被迫，充電卡關掉照舊收著；被迫的那次關掉就展開回來。
    local forced = p._ccY ~= nil
    if forced and not p._collapsed then
        p._collapsed, p._fForced = true, true
    elseif not forced and p._fForced then
        p._collapsed, p._fForced = false, nil
    end
    if p._collapsed then return F.sizePill(p) end
    local W = p._tsW
    -- 場景占一半（1212，原 0.58）：右欄要放得下 16 語的大字狀態與［改道］［停止］
    local sceneW = floor(W * 0.5 + 0.5)
    p._fSX, p._fSY, p._fSW, p._fSH = pad, pad, sceneW, sceneH
    local cx = pad + sceneW + pad
    p._fCX, p._fCW = cx, W - cx - pad
    p._fChipY = pad
    p._fLargeH = largeH
    p._fWhyY = pad + largeH + half
    p._fEtaY = p._fWhyY + fontH + half
    p._fCapY = pad + sceneH - fontH
    p._fBtnY = p._fCapY - half - ctrlH
    -- 位置鈕：底列右端（巡航上限同一行），點了開選單（F.onPos）
    local pb = p.posButton
    rect(pb, W - pad - fontH, p._fCapY, fontH, fontH)
    local hud = MDAD.HUD
    if hud.setGlyph then hud.setGlyph(pb, "move", "...", S) end
    pb.tooltip = getText("UI_MinidoracatAutoDrive_FSDCardPos")
    pb:setVisible(true)
    local wF, wB = D0 / (D0 + FAR), D0 / (D0 + NEAR)
    local inv = 1 / (1 - wF)
    local ph = sceneH * 0.96 / ((wB - wF) * inv)
    p._fPInv, p._fPH, p._fPCX = inv, ph, pad + sceneW / 2
    p._fPYE = pad + sceneH - ph * (wB - 1) * inv - 1
    p._fPK = KF * ph * inv / D0
    p:setWidth(W)
    p:setHeight(pad + sceneH + gap + ctrlH + pad)
    -- 下排：左邊檔位分段鈕，右邊策略鍵（＋接續藥丸）、語音、收合。
    local rowY = pad + sceneH + gap
    local gw = max(floor(44 * S + 0.5), m.gearW)
    local sgap = max(3, floor(6 * S + 0.5))
    local pols = m.controlsOn and { p.speedButton, p.animalButton, p.autoButton, p.corpseButton, p.zombieButton }
        or { p.corpseButton, p.zombieButton }
    local cont = p._contAvail and m.contW > 0
    -- 放不下（接續藥丸在時會壓到第 4 顆檔位，1212 前的缺陷）依序：策略鍵收成方鈕（缺圖退文字寬時；說明留在 tooltip）、
    -- 縮間距。n＝間距數（右邊每顆前一個＋檔位與右邊之間一個）。
    local n = 1 + (m.controlsOn and 1 or 0) + #pols + (cont and 1 or 0)
    local free = W - 2 * pad - ctrlH * (m.controlsOn and 2 or 1) - (cont and m.contW or 0)
    local pw = m.policyW > m.ctrlH and m.policyW or ctrlH
    if #pols * pw + 4 * gw + n * sgap > free then pw = ctrlH end
    if #pols * pw + 4 * gw + n * sgap > free then sgap = max(1, floor((free - #pols * pw - 4 * gw) / n)) end
    local x = W - pad - ctrlH
    rect(p.collapseButton, x, rowY, ctrlH, ctrlH)
    if m.controlsOn then
        x = x - sgap - ctrlH
        rect(p.voiceButton, x, rowY, ctrlH, ctrlH)
        p.voiceButton:setVisible(true)
    end
    for i = 1, #pols do
        x = x - sgap - pw
        rect(pols[i], x, rowY, pw, ctrlH)
        pols[i]:setVisible(true)
    end
    if cont then
        x = x - sgap - m.contW
        p:placeContButton(x, rowY, m.contW, ctrlH, m)
        p.contButton:setVisible(true)
    end
    for i = 1, 4 do
        rect(p.gearButtons[i], pad + (i - 1) * gw, rowY, gw, ctrlH)
        p.gearButtons[i]:setVisible(true)
    end
    p.actionButton:setVisible(true)
    F.reposition(p)
end

-- 右欄主鈕列（依狀態）：受阻＝［改道］［停止］，待命＝［開始］［回家］，其餘只有主鈕。寬度跟字走，不超過右欄。
-- 1212b E：受阻時先保留停止短字加最小點擊寬，再決定改道鈕用文字／圖示方鈕／換列到主鈕上方，避免大字窄卡截成負寬或重疊。
local function placeButtons(p, st)
    local x, y, h, cw = p._fCX, p._fBtnY, p._fCtrlH, p._fCW
    local padX = max(12, floor(20 * p._fS + 0.5))
    local minW = floor(56 * p._fS + 0.5)
    local gap = max(3, floor(6 * p._fS + 0.5))
    local function textBtnW(s)
        local w = textW(UIFont.Small, s) + padX
        if w < minW then w = minW end
        if w > cw then w = cw end
        return w
    end
    local function width(b) return textBtnW(b.title) end
    local ab = p.actionButton
    local full, short = p._actionFull, p._actionShort
    local detour = st == "blocked" and p._active
    p.detourButton:setVisible(detour)
    if detour then
        local db = p.detourButton
        local detText = getText("UI_MinidoracatAutoDrive_HUDDetourButton")
        local detTextW = textBtnW(detText)
        local needMain = textBtnW((not p._fsdDone and short) or ab.title or "")
        if detTextW + gap + needMain <= cw then
            db.image = nil
            db:setTitle(detText)
            rect(db, x, y, detTextW, h)
            tint(db, T.accentFill, T.white)
            x = x + detTextW + gap
        else
            local hud = MDAD.HUD
            if hud and hud.setGlyph then hud.setGlyph(db, "detour", detText, p._fS) end
            if db.image and h + gap + needMain <= cw then
                rect(db, x, y, h, h)
                tint(db, T.accentFill, T.white)
                db.tooltip = detText .. "\n" .. getText("UI_MinidoracatAutoDrive_HUDDetourTip")
                x = x + h + gap
            else
                -- 缺圖示或連圖示寬也同列塞不下：改道鈕換到主鈕上方一列，兩顆各自獨立占欄寬、不相交
                local dw = db.image and h or detTextW
                if dw > cw then dw = cw end
                local y2 = y - h - gap
                if y2 < 0 then y2 = 0 end
                rect(db, x, y2, dw, h)
                tint(db, T.accentFill, T.white)
                if db.image then db.tooltip = detText .. "\n" .. getText("UI_MinidoracatAutoDrive_HUDDetourTip") end
                local fh = p._fontH or 16
                if p._fEtaY and y2 < p._fEtaY + fh then p._fEta = nil end
                if p._fWhyY and y2 < p._fWhyY + fh then p._fWhy = nil end
            end
        end
    end
    -- 主鈕依這一輪的空間選全名或短字（HUD updateButtons 用上一輪的鈕寬選，換狀態時會卡在短字）；短字時全名放進 tooltip 開頭
    local room = p._fCX + cw - x
    if room < 1 then room = 1 end
    if not p._fsdDone and full and short then
        local want = textW(UIFont.Small, full) + padX <= room and full or short
        if ab.title ~= want then
            local tip = ab.tooltip
            if want == full then
                ab.tooltip = tip ~= full and tip and tip:sub(#full + 2) or nil -- 拿掉 updateButtons 補的「全名\n」
            else
                ab.tooltip = tip and (full .. "\n" .. tip) or full
            end
            ab:setTitle(want)
        end
    end
    local aw = width(ab)
    if aw > room then aw = room end
    rect(ab, x, y, aw, h)
    x = x + aw + gap
    local hw = p.homeButton.image and h or width(p.homeButton)
    local home = not p._active and p._homeAvail == true and x + hw <= p._fCX + cw
    p.homeButton:setVisible(home)
    if home then
        rect(p.homeButton, x, y, hw, h)
        tint(p.homeButton, T.surface, p._homeSet and T.text or T.text3)
    end
end

-- 狀態對照（refresh 尾端，250ms）：HUD 狀態鍵／停止原因／抵達紀錄 → 六種卡片狀態與晶片、說明、路徑配色。
local function classify(p, token, arrived)
    if p._active then
        if token == "arrive" then return "arrived" end
        if token == "blocked" then return "blocked" end
        if token == "yield" or token == "build" then return "assist" end
        if p._slowCategory or token ~= "follow" then return "slowing" end
        return "engaged"
    end
    if p._stopTip then return "takeover" end
    if arrived then return "arrived" end
    return "standby"
end

function F.refresh(p, token, now)
    local pn, drive, hud = p.playerNum, MDAD.Drive, MDAD.HUD
    F.setOpacity(F.OPACITY[type(hud.fsdOpacityIndex) == "function" and hud.fsdOpacityIndex() or 1] or 1)
    local arrived = not p._active and type(drive.hudArrive) == "function" and drive.hudArrive(pn, p.vehicle) ~= nil
    local st = classify(p, token, arrived)
    p._fState = st
    local cw = (p._fCW or 200) - (p._fDotS or 8) - 6
    local chip, chipC, why, whyC = nil, T.text2, nil, T.text2
    local follow = getText("UI_MinidoracatAutoDrive_HUDStatusFollow")
    if st == "engaged" then
        chip, chipC = follow, T.accent
    elseif st == "slowing" then
        chip, chipC = follow, T.accent
        why = p._statusText
        if AMBER[token] then whyC = T.warn end
        local target = p._targetKmh
        if p._slowCategory and type(target) == "number" and target * 0 == 0 then
            local slow = getText("UI_MinidoracatAutoDrive_FsdSlowTo", p._statusText,
                string.format("%d", floor(target * p._spK + 0.5)) .. " " .. p._unitText)
            if fits(slow, cw) then why = slow end
        end
    elseif st == "assist" then
        chip = p._statusText
    elseif st == "blocked" then
        chip, chipC, why = getText("UI_MinidoracatAutoDrive_FsdBlocked"), T.danger, p._statusText
    elseif st == "takeover" then
        chip, chipC, whyC = getText("UI_MinidoracatAutoDrive_FsdTakeover"), T.danger, T.danger
        why = p._reason and getText(p._reason) or nil
        if not fits(why, cw) then why = p._statusText end
    elseif st == "arrived" then
        local label = p._tripLabel
        chip, chipC = label and getText("UI_MinidoracatAutoDrive_FsdArrived", label), T.ok
        if not F.bigFits(p, chip, cw) then chip = getText("UI_MinidoracatAutoDrive_FsdArrivedNoName") end
        if not p._active then why = getText("UI_MinidoracatAutoDrive_FsdTripTime", p._clockText) end
    else
        chip = p._statusText
    end
    if why and not fits(why, cw) then why = nil end
    p._fChip, p._fChipC, p._fWhy, p._fWhyC = chip, chipC, why, whyC
    p._fHot = st == "blocked" or (st == "slowing" and HOT[p._slowCategory or ""] == true)
    if st == "engaged" or st == "slowing" or st == "arrived" then
        p._fPathC, p._fPathA = T.accentFill, 0.9
    elseif st == "blocked" or st == "takeover" then
        p._fPathC, p._fPathA = T.danger, 0.55
    else
        p._fPathC, p._fPathA = T.text3, 0.5
    end
    p._fCapC = (p._active and st ~= "assist") and T.accent or T.text2
    p._fCapV = p._capText .. " " .. p._unitText
    -- 預計抵達：剩幾分 | 幾 km | 目的地 | 第 N/M 站；放不下依序丟站數、目的地。分隔字用 ASCII（Kahlua 字面值只收 ASCII，verify 擋）。
    -- 抵達態不另列預計抵達（1212：大字已寫站名，說明列是行程時間）
    local eta = st ~= "arrived" and p._active and p._etaMin ~= nil and p._etaText or nil
    local dist = eta and F.distText(p._etaDist, p._imperial) or nil
    local counter = p._tripTotal and p._tripTotal > 1 and p._tripCounter or nil
    local function join(a, b) return a and b and (a .. " | " .. b) or a or b end
    local short = join(eta, dist)
    local line = nil
    if st ~= "arrived" then
        line = join(join(short, p._tripLabel), counter)
        if not fits(line, p._fCW or 200) then line = join(short, p._tripLabel) end
        if not fits(line, p._fCW or 200) then line = short end
    end
    p._fEta = line
    p._fsdDone = st == "arrived" and not p._active and not p._tripActionKey
    local pad, dotS = p._fPad or 8, p._fDotS or 8
    if p._collapsed then
        -- 晶片＝狀態 | 欄名 值 單位 | 剩幾分＋展開箭頭，不比卡片寬；放不下依序丟欄名、剩幾分
        local arrowS = p._fArrowS or 0
        local room = (p._tsW or DESIGN_W) - pad * 2 - dotS - 6 - (arrowS > 0 and arrowS + 6 or 0)
        local pill = join(join(chip, p._capLabel .. " " .. p._fCapV), eta)
        if not fits(pill, room) then pill = join(join(chip, p._fCapV), eta) end
        if not fits(pill, room) then pill = join(chip, p._fCapV) end
        p._fPill = pill
        local w = pad + dotS + 6 + textW(UIFont.Small, pill) + (arrowS > 0 and arrowS + 6 or 0) + pad
        if w ~= p._fPillW then
            p._fPillW = w
            F.sizePill(p)
        end
        local cb = p.collapseButton
        cb.image = nil
        cb:setTitle("")
        tint(cb, T.clear, T.text)
        return
    end
    -- 大字狀態：Large 照寬縮（最小縮到 Small 字高）；再放不下改 Small 字型照寬縮，不截字
    local big, zoom, bigH = UIFont.Large, 1, p._fLargeH or 24
    local fontH = p._fontH or 16
    if chip then
        local w = textW(big, chip)
        if w > cw then zoom = cw / w end
        if zoom * bigH < fontH then
            big, bigH, w = UIFont.Small, fontH, textW(UIFont.Small, chip)
            zoom = w > cw and cw / w or 1
        end
    end
    p._fBigF, p._fBigZ = big, zoom
    p._fBigY = (p._fChipY or pad) + floor(((p._fLargeH or 24) - bigH * zoom) / 2)
    F.restyle(p, st)
    placeButtons(p, st)
    local x = p._fCX
    -- 說明列滑過：完整停止原因＋幾分鐘前／卡頓數據／降速明細
    local tip = p._lowFpsTip or p._stopTip or (p._slowCategory and p._speedTip) or nil
    local showTip = p._fWhy ~= nil and tip ~= nil
    if showTip then
        rect(p.statusTip, x, p._fWhyY, textW(UIFont.Small, p._fWhy), fontH)
        p.statusTip.tooltip = tip
    end
    p.statusTip:setVisible(showTip)
    -- 巡航上限（底列一行 Small：欄名 值 單位）：整塊點一下切速度明細、滑過看降速明細（沿用 HUD 的 capTip，畫法見
    -- F.drawCap）。右端讓給位置鈕；放不下先丟欄名。
    local cap = p.capTip
    local label = p._capLabel
    local lw = textW(UIFont.Small, label) + floor(6 * p._fS + 0.5)
    local vw = textW(UIFont.Small, p._fCapV)
    if lw + vw + 4 > p._fCW - fontH - (p._fGap or 8) then label, lw = "", 0 end
    cap.valueText, cap.labelText, cap.valueColor, cap.pinned = p._fCapV, label, p._fCapC, p._speedPin
    cap.labelX, cap.valueX, cap.labelY = 0, lw, 0
    rect(cap, x, p._fCapY, lw + vw + 4, fontH)
    cap.tooltip = p._speedTip
    cap:setVisible(true)
    local tripTip = p._fEta and p._tripTip or nil
    if tripTip then
        rect(p.etaTip, x, p._fEtaY, textW(UIFont.Small, p._fEta), fontH)
        p.etaTip.tooltip = tripTip
    end
    p.etaTip:setVisible(tripTip ~= nil)
end

-- 子元件配色（updateButtons 之後覆寫成卡片色票）：開著的鍵＝accent 圖示＋底線（底線在 F.overlay），不只靠顏色。
function F.restyle(p, st)
    for i = 1, 4 do
        local b = p.gearButtons[i]
        b._fOn = i == p._gear
        tint(b, b._fOn and T.track or T.surface, b._fOn and T.text or T.text2)
    end
    local hud = MDAD.HUD
    local function pol(b, on)
        b._fOn = on == true
        tint(b, T.surface, b.enable == false and T.track or (b._fOn and T.accent or T.text3))
    end
    pol(p.zombieButton, p._zombieOn)
    pol(p.corpseButton, p._corpseOn)
    pol(p.autoButton, hud.autoDetour())
    pol(p.animalButton, hud.animalDodge() ~= 1)
    pol(p.speedButton, p._speedPin)
    pol(p.voiceButton, p._voiceOn)
    tint(p.contButton, T.surface, p._tripAutoContinue == true and T.accent or T.text2)
    local cb = p.collapseButton
    if hud.setGlyph then hud.setGlyph(cb, "chevron_down", getText("UI_MinidoracatAutoDrive_HUDHideButton"), p._fS) end
    tint(cb, T.surface, T.text2)
    tint(p.posButton, T.clear, T.text3)
    local ab = p.actionButton
    if p._fsdDone then
        ab:setTitle(getText("UI_MinidoracatAutoDrive_FsdDone"))
        tint(ab, T.surface, T.text)
    elseif p._active then
        tint(ab, T.surface, T.danger)
    elseif p._tripActionKey and not p._tripAction then
        tint(ab, T.surface, T.text3)
    else
        tint(ab, T.accentFill, T.white)
    end
end

-- HUD update（約 10 Hz）：卡片展開才建場景快照。沒有自駕 session（手動開）時每拍交給 MDADOverlay.scanPassive 被動掃
-- 附近的殭屍、玩家、動物與車輛（1025a；節流與分拍在它裡面）；有 session 由 Sensor 每輪寫，這裡不掃。
function F.update(p, now)
    if p._collapsed or not p.vehicle or not MDADScene then return end
    if MDADOverlay and not MDAD.Drive.isActive(p.playerNum) then MDADOverlay.scanPassive(p.playerNum, p.vehicle, now) end
    MDADScene.build(p.playerNum, p.vehicle, now, p._tripLabel)
end

-- 位置鈕（1212）：選單列四個位置（同選項 FSDCardPos），目前那項灰字打勾、不能再選；選了寫選項（apply 照 ESC 改選項
-- 那條路重排）。照 HUD onContinuation 的開法；選單開著時 HUD.menuTip 收掉位置鈕的提示。
function F.onPos(p)
    if not (ISContextMenu and type(ISContextMenu.get) == "function") then return end
    local b = p.posButton
    local menu = ISContextMenu.get(p.playerNum, p:getAbsoluteX() + b.x, p:getAbsoluteY() + b.y + b.height)
    if not menu then return end
    local keys, cur = MDAD.HUD.FSD_CARD_POS_KEYS, F.posMode()
    for i = 1, #keys do
        local o = menu:addOption(getText(keys[i]), p, F.onPosPick, i)
        if o and i == cur then o.isDisabled, o.checkMark = true, true end -- addOption 可能回 nil（ISContextMenu.lua:874-878）
    end
    b._menu = menu
end

function F.onPosPick(_, v)
    MDAD.HUD.setFsdCardPos(v)
end

-- 「完成」：收掉抵達紀錄回到待命（Drive.clearArrive），不發車。
function F.done(p)
    local drive = MDAD.Drive
    if type(drive.clearArrive) == "function" then drive.clearArrive(p.playerNum) end
    p._forceRefresh = true
end

local function drawScene(p, snap, now)
    local sx, sy, sw, sh = p._fSX, p._fSY, p._fSW, p._fSH
    local c = T.scene
    p:drawRect(sx, sy, sw, sh, c.a, c.r, c.g, c.b)
    p:setStencilRect(sx, sy, sw, sh)
    pcx, pyE, pH, pInv, pK = p._fPCX, p._fPYE, p._fPH, p._fPInv, p._fPK
    if snap then
        ca, sa, mx, my = MDADScene.motion(snap, now)
        local lw = max(1, p._fS * 0.75)
        local n = snap.roadN
        for i = 1, n do
            LX[i], LY[i] = proj(mv(snap.roadLX[i], snap.roadLY[i]))
            RX[i], RY[i] = proj(mv(snap.roadRX[i], snap.roadRY[i]))
        end
        for i = 1, n - 1 do
            poly(p, LX[i], LY[i], RX[i], RY[i], RX[i + 1], RY[i + 1], LX[i + 1], LY[i + 1], T.road)
        end
        for i = 1, n - 1 do
            line(p, LX[i], LY[i], LX[i + 1], LY[i + 1], lw, T.curb)
            line(p, RX[i], RY[i], RX[i + 1], RY[i + 1], lw, T.curb)
        end
        n = snap.pathN
        if n >= 2 then
            local xs, ys = snap.pathX, snap.pathY
            for i = 1, n do
                local i0, i1 = i > 1 and i - 1 or 1, i < n and i + 1 or n
                local tx, ty = xs[i1] - xs[i0], ys[i1] - ys[i0]
                local tl = sqrt(tx * tx + ty * ty)
                if tl < 1e-6 then tx, ty, tl = 0, 1, 1 end
                local nx, ny = ty / tl * PATH_HW, -tx / tl * PATH_HW
                LX[i], LY[i] = proj(mv(xs[i] - nx, ys[i] - ny))
                RX[i], RY[i] = proj(mv(xs[i] + nx, ys[i] + ny))
            end
            -- 軌跡起點是上一輪掃描的 lastSNow，車已往前開（70 km/h 一輪約 5m）：遠端已在車心後方的段不畫，
            -- 跨過車心的那段壓在自車底下（實機 1024a4 截圖：藍帶從車底一路畫到場景下緣）
            local pc, pa, dodge = p._fPathC, p._fPathA, snap.pathDodge
            for i = 1, n - 1 do
                if LY[i + 1] + RY[i + 1] < pyE + pyE then
                    local d = dodge[i] or dodge[i + 1]
                    poly(p, LX[i], LY[i], RX[i], RY[i], RX[i + 1], RY[i + 1], LX[i + 1], LY[i + 1],
                        d and T.accent or pc, d and 0.75 or pa)
                end
            end
        end
        local hot = p._fHot
        -- 快照是近→遠（掃描順序），由遠往近畫，近的蓋住遠的
        for i = snap.zomN, 1, -1 do
            local x, y = mv(snap.zomX[i], snap.zomY[i])
            local px, py, w = proj(x, y)
            local zw, zh = max(3, ZOM_W * pK * w), max(5, ZOM_H * pK * w)
            local k = snap.zomKind[i]
            c = k == "corpse" and T.parked or (hot and snap.zomBand[i]) and T.warn or T.text3
            if k == "corpse" then zh = zw end -- 倒地的屍體不立起來
            p:drawRect(px - zw / 2, py - zh, zw, zh, c.a, c.r, c.g, c.b)
        end
        -- 車輛：OBB 四角投影成底面，四個側面往上拉 VEH_H，頂面最後畫（前側面蓋住後側面露出的部分，不必判可見面）
        for i = snap.vehN, 1, -1 do
            local cx, cy = mv(snap.vehX[i], snap.vehY[i])
            local dx, dy = snap.vehDX[i], snap.vehDY[i]
            local DX, DY = dx * ca - dy * sa, dx * sa + dy * ca
            local hl, hw = snap.vehHL[i], snap.vehHW[i]
            local fx, fy, rx, ry = DX * hl, DY * hl, DY * hw, -DX * hw
            local x1, y1, w1 = proj(cx + fx - rx, cy + fy - ry)
            local x2, y2, w2 = proj(cx + fx + rx, cy + fy + ry)
            local x3, y3, w3 = proj(cx - fx + rx, cy - fy + ry)
            local x4, y4, w4 = proj(cx - fx - rx, cy - fy - ry)
            local h = VEH_H * pK
            local t1, t2, t3, t4 = y1 - h * w1, y2 - h * w2, y3 - h * w3, y4 - h * w4
            local moving = snap.vehMoving[i]
            local side = moving and T.parked or T.parkedSide
            poly(p, x1, y1, x2, y2, x2, t2, x1, t1, side)
            poly(p, x2, y2, x3, y3, x3, t3, x2, t2, side)
            poly(p, x3, y3, x4, y4, x4, t4, x3, t3, side)
            poly(p, x4, y4, x1, y1, x1, t1, x4, t4, side)
            poly(p, x1, t1, x2, t2, x3, t3, x4, t4, moving and T.text3 or T.parkedTop)
        end
    end
    -- 自車（航向朝上，固定在畫面下方）：車身＋前後擋風玻璃
    box(p, -EGO_HW, -EGO_HL, EGO_HW, EGO_HL, T.ego)
    box(p, -EGO_HW * 0.72, EGO_HL * 0.2, EGO_HW * 0.72, EGO_HL * 0.55, T.glass)
    box(p, -EGO_HW * 0.72, -EGO_HL * 0.85, EGO_HW * 0.72, -EGO_HL * 0.62, T.glass)
    p:clearStencilRect()
end

local function dot(p, x, y, s, c)
    p:drawRect(x, y, s, s, c.a, c.r, c.g, c.b)
end

-- HUD prerender（每幀）：只畫 refresh／layout 算好的欄位與場景快照。拖動中每幀跟游標（不靠 onMouseMove：游標在上層別的
-- 介面上時，capture 中的面板收不到移動事件，UIManager.java updateMouseMove）。
function F.draw(p)
    if p._fDrag then F.dragMove(p) end
    local fontH = p._fontH or 16
    local pad = p._fPad or 8
    local dotS = p._fDotS or 8
    if p._collapsed then
        fill(p, 0, 0, p.width, p.height, T.bg)
        local c = p._fChipC or T.text2
        local y = floor((p.height - fontH) / 2)
        dot(p, pad, floor((p.height - dotS) / 2), dotS, c)
        if p._fPill then p:drawText(p._fPill, pad + dotS + 6, y, c.r, c.g, c.b, c.a, UIFont.Small) end
        local s = p._fArrowS or 0
        if p._fArrow and s > 0 then
            c = T.text2
            p:drawTextureScaled(p._fArrow, p.width - pad - s, floor((p.height - s) / 2), s, s, c.a, c.r, c.g, c.b)
        end
        return
    end
    fill(p, 0, 0, p.width, p.height, T.bg)
    local now = getTimestampMs()
    drawScene(p, MDADScene and MDADScene.get(p.playerNum, now) or nil, now)
    local x = p._fCX
    local c = p._fChipC or T.text2
    dot(p, x, p._fChipY + floor(((p._fLargeH or fontH) - dotS) / 2), dotS, c)
    if p._fChip and p._fBigZ then
        p.javaObject:DrawText(p._fBigF, p._fChip, x + dotS + 6, p._fBigY, p._fBigZ, c.r, c.g, c.b, c.a)
    end
    if p._fWhy then
        c = p._fWhyC
        p:drawText(p._fWhy, x, p._fWhyY, c.r, c.g, c.b, c.a, UIFont.Small)
    end
    if p._fEta then
        c = T.text2
        p:drawText(p._fEta, x, p._fEtaY, c.r, c.g, c.b, c.a, UIFont.Small)
    end
end

-- HUD render（子元件之後）：選中的檔位與開著的策略鍵加 accent 底線。
local function underline(p, b)
    if not b._fOn or not b:isVisible() then return end
    local c = T.accent
    p:drawRect(b.x + 3, b.y + b.height - 2, b.width - 6, 2, c.a, c.r, c.g, c.b)
end

function F.overlay(p)
    if p._collapsed then return end
    for i = 1, 4 do underline(p, p.gearButtons[i]) end
    underline(p, p.zombieButton)
    underline(p, p.corpseButton)
    underline(p, p.autoButton)
    underline(p, p.animalButton)
    underline(p, p.speedButton)
    underline(p, p.voiceButton)
end

-- 巡航上限熱區（MDADHUDCapZone，fsd 旗標）：一行 Small「欄名 值 單位」；滑過淡底，速度明細開著加 accent 底線。
function F.drawCap(z)
    if z.mouseOver then
        local h = T.hover
        z:drawRect(0, 0, z.width, z.height, h.a, h.r, h.g, h.b)
    end
    if z.pinned then
        local a = T.accent
        z:drawRect(0, z.height - 2, z.width, 2, a.a, a.r, a.g, a.b)
    end
    local c = T.text2
    z:drawText(z.labelText, z.labelX or 0, 0, c.r, c.g, c.b, c.a, UIFont.Small)
    c = z.valueColor or T.text2
    z:drawText(z.valueText, z.valueX or 0, 0, c.r, c.g, c.b, c.a, UIFont.Small)
end
