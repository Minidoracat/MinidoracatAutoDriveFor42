-- MDAD_Dash.lua — 新駕駛儀表（HUDTheme 5–11：現代 A–E、復古 R1／R2）的共同底層。
--
-- 新儀表是 MDADHUDPanel 的第三種版面（另兩種是四主題與 FSD 卡片）。子元件（ISButton 等）照舊用 HUD 的回呼與
-- 250ms refresh 算好的字串，在新儀表模式下改成透明熱區（實例上的 prerender／render 換掉，離開時設回 nil），
-- 外觀全部由本檔與 MDAD_DashModern／MDAD_DashRetro 畫。原版儀表（ISVehicleDashboard）在新儀表模式下
-- setVisible(false)，它的 V 鍵（引擎、鑰匙、車門…）改由本檔的 MDADDashKey 熱區照原版的點擊函式操作
-- （ISVehicleDashboard.lua:502-565），車況照原版的判斷讀（:231-391）。
--
-- 版面：MDADDash.SPEC（MDAD_DashSpec.lua，scripts/dash/build_dash.py 產生；格式 scripts/dash/spec/SCHEMA.md）
-- 是一棵 flex 樹。layout／refresh（250ms）時量尺寸、擺位、放熱區；每幀只走樹、用快取欄位畫，不配置。
-- 載入時不碰 MDAD.HUD（本檔先載入）；HUD 呼叫進來時才讀。
-- 引擎出處：UIManager.getUI（UIManager.java）、consumeMouseEvents 與 onMouseMove 的回傳（UIElement.java:1218-1248）、
-- onRightMouseDown 回 false＝不吃（UIElement.java:1504-1522）、DrawText 帶 zoom（UIElement.java:178）。

-- 檔尾才設全域 MDADDash：本檔載入到一半出錯時它留 nil，後面的 Modern／Retro／Spec 整檔跳過，HUD 退回四主題
-- （不會留下缺函式的半套表讓 applyLayout 每次出錯）。載入順序 Dash→Modern→Picker→Retro→Spec（LuaManager.java:1188）。
local D = {}

local floor, ceil, max, min, abs = math.floor, math.ceil, math.max, math.min, math.abs

D.IDS = { "A", "B", "C", "D", "E", "R1", "R2" } -- HUDTheme 5..11
D.FIRST = 5
D.TONE_NAMES = { modern = { "gold", "ice", "teal", "violet", "mono" }, retro = { "amber", "green", "white", "ivory" } }
D.ICON = "media/ui/MinidoracatAutoDrive/dash/i_"
D.LINE = 19              -- 設計稿 14px 字＝UIFont.Small 1 倍的行高
D.FONT_H = { s = 19, l = 32.6, xl = 54.3 } -- 設計行高（14／24／40 px 字）；縮放倍率＝設計行高×S／字型實際行高
D.EDGE = 16              -- D 款兩塊離畫面左右的距離（設計 px）
D.MM_GAP = 8             -- D 款右塊避開小地圖的間距
D.READ_MS = 100          -- 車況讀取週期
D.AMBER = { dodging = true, unstick = true, side = true, lowfps = true, areawait = true, rehitch = true,
    rehitchwait = true, rehitchfound = true, rehitchback = true, uturn = true, uturnslow = true }

-- ---------------------------------------------------------------- 樣式與色調

function D.idOf(style) return style and D.IDS[style - D.FIRST + 1] or nil end
function D.isRetro(id) return id == "R1" or id == "R2" end
function D.family(id) return D.isRetro(id) and "retro" or "modern" end

-- P2 預覽中（MDAD_DashPicker）就用預覽的款式，否則用存檔的 HUDTheme
function D.styleIndex(saved)
    local pv = D.preview
    return pv and pv.style or saved
end

function D.toneIndex(id)
    local names = D.TONE_NAMES[D.family(id)]
    local pv = D.preview
    if pv and pv.tones and pv.tones[id] then return pv.tones[id] end
    local HUD = MDAD.HUD
    return HUD and HUD.optionIndex and HUD.optionIndex("DashTone" .. id, 1, #names) or 1
end

function D.tone(id)
    local spec = D.SPEC
    local fam = D.family(id)
    local t = spec and spec.tones and spec.tones[fam]
    return t and t[D.TONE_NAMES[fam][D.toneIndex(id)]] or nil
end

-- 速度明細框與診斷行（HUD drawSpeedPin／drawDiagLine）跟色調（2026-12-07 使用者裁定）：現代用 surface／border／text／muted；
-- 復古 LCD 是深色（琥珀、翡翠）用 LCD 那組；淺色 LCD（白字紅針、象牙）上綠、琥珀狀態值的對比只有 1.1，改用錶殼 bezel 配鍵字，
-- 次要字沒給（muted＝nil）＝HUD 照用自己的 C.muted（對 bezel 6.2）。值的綠／琥珀／紅狀態色由 HUD 畫、不換。
-- 依色調表快取，只在 layout 呼叫。
D._pin = {}
function D.pinPalette(t)
    if not t then return nil end
    local pal = D._pin[t]
    if pal then return pal end
    if t.surface then
        pal = { surface = t.surface, edge = t.border, text = t.text, muted = t.muted }
    elseif t.lcdBg.r + t.lcdBg.g + t.lcdBg.b < 1.5 then
        pal = { surface = t.lcdBg, edge = t.lcdInkDim, text = t.lcdInk, muted = t.lcdInkDim }
    else
        pal = { surface = t.bezel, edge = t.inkDim, text = t.keyInk }
    end
    D._pin[t] = pal
    return pal
end

-- 款式能不能用：規格在、復古款另要圖集讀得到。不能用時 HUD 退回金屬主題。
function D.usable(id)
    local spec = D.SPEC and D.SPEC[id]
    if not spec or not D.tone(id) then return false end
    if D.isRetro(id) then return D.Retro ~= nil and D.Retro.ready(id) end
    return D.Modern ~= nil
end

-- HUD applyLayout 呼叫：這個面板要不要走新儀表（貼著選配儀表 MOD 時一律走 FSD 卡片）
function D.wants(p)
    if p._tsX then return false end
    local id = D.idOf(p._style)
    return id ~= nil and D.usable(id)
end

-- ---------------------------------------------------------------- 原版儀表接管

-- 原版儀表「在場」：有車且仍在 UIManager（手把開物品欄、隱藏全部 UI 會暫時移出）
function D.present(vd)
    return vd ~= nil and vd.vehicle ~= nil and vd.javaObject ~= nil and UIManager.getUI():contains(vd.javaObject)
end

-- 新儀表模式下藏住原版儀表；離開時還原。事件處理器（上下車、換座位、進遊戲）、HUD 的 10Hz sync 與每幀繪製都呼叫。
function D.sync(p)
    local vd = getPlayerVehicleDashboard(p.playerNum)
    if not vd then return end
    if p._dash then
        if vd.vehicle then
            vd.mdadHidden = true
            if vd:isVisible() then vd:setVisible(false) end
        end
    elseif vd.mdadHidden then
        vd.mdadHidden = nil
        local HUD = MDAD.HUD
        if vd.vehicle and ISUIHandler.allUIVisible ~= false and not (HUD and HUD.teslaRect(p.playerNum)) then
            vd:setVisible(true)
        end
    end
end

-- 沒裝自駕模組的車（沙盒要求自駕模組時 HUD 原本不顯示）：新儀表照樣接管，只用收合版面。
function D.bareVehicle(p, pl)
    if not p._dash or not pl or not pl:isLocalPlayer() or pl:isDead() then return nil end
    local v = pl:getVehicle()
    if not v or not v:isDriver(pl) then return nil end
    return v
end

-- ---------------------------------------------------------------- 熱區

-- V 鍵（原版儀表的圖示）與 V1 檔位／V10 定速的提示：透明 ISButton，點擊照原版、沒有按鍵音（原版 ISImage 沒有）。
MDADDashKey = ISButton:derive("MDADDashKey")
function MDADDashKey:prerender()
    self:updateTooltip()
    D.tipAbove(self.tooltipUI, self)
end
function MDADDashKey:render() end
function MDADDashKey:onMouseUp(x, y)
    if not self:isVisible() then return end
    local process = self.pressed == true
    self.pressed = false
    if self.onclick and self.enable and process then self.onclick(self.target, self) end
end

-- 儀表貼著畫面底：原版把提示放在按鈕下方（ISButton.lua:335-339），會被畫面底切掉或蓋住儀表。
-- 先跑原版，再把預期位置改到按鈕上方；放不下（頂端）就留原位。ISToolTip:render 每幀讀 desiredX/Y（ISToolTip.lua:74-77）。
function D.tipAbove(t, anchor)
    if t and t.desiredY and t:isVisible() then
        local y = anchor:getAbsoluteY() - t:getHeight() - 8
        if y >= 0 then t.desiredY = y end
    end
end

function D.zonePre(self)
    self:updateTooltip()
    D.tipAbove(self.tooltipUI, self)
end
-- 多行說明會讓 ISButton 把換行寬度改成 1000；恢復原版單行提示的寬度，整框放在儀表上方。
function D.sliderPre(self)
    ISButton.updateTooltip(self)
    if self.tooltipUI then self.tooltipUI.maxLineWidth = 300 end
    D.tipAbove(self.tooltipUI, self.target)
end
function D.noop() end

D.KEY_IDS = { "eng", "key", "bat", "door", "lamp", "radio", "heat", "trunk", "gear", "cc", "more" }
D.KEY_TIPS = { eng = "Tooltip_Dashboard_Engine", bat = "Tooltip_Dashboard_Battery", door = "Tooltip_Dashboard_LockedDoors",
    lamp = "Tooltip_Dashboard_Headlights", radio = "Tooltip_Dashboard_Radio", heat = "Tooltip_Dashboard_Heater",
    gear = "Tooltip_Dashboard_Shift", more = "UI_MinidoracatAutoDrive_DashMoreTip" }
-- 熱區 id → HUD 子元件欄位名
D.ZONE = { zombie = "zombieButton", corpse = "corpseButton", auto = "autoButton", animal = "animalButton",
    speed = "speedButton", home = "homeButton", chain = "contButton", main = "actionButton", detour = "detourButton",
    theme = "themeButton", fold = "collapseButton", unfold = "collapseButton", vol = "voiceButton",
    slider = "volumeSlider", status = "statusTip", cap = "capTip", eta = "etaTip" }
D.HUD_KIDS = { "cycleButton", "zombieButton", "corpseButton", "autoButton", "animalButton", "speedButton", "contButton",
    "actionButton", "homeButton", "themeButton", "collapseButton", "wingButton", "voiceButton", "detourButton",
    "statusTip", "capTip", "etaTip", "volumeSlider" }

function D.ensureKeys(p)
    if p._dKeys then return p._dKeys end
    local keys = {}
    for i = 1, #D.KEY_IDS do
        local id = D.KEY_IDS[i]
        local b = MDADDashKey:new(0, 0, 10, 10, "", p, D.onKey)
        b:initialise()
        b.internal = id
        b.tooltip = D.KEY_TIPS[id] and getText(D.KEY_TIPS[id]) or nil
        b:setVisible(false)
        p:addChild(b)
        keys[id] = b
    end
    keys.cc.tooltip = getText("Tooltip_Dashboard_SpeedRegulator", getKeyName(Keyboard.KEY_LSHIFT),
        getKeyName(getCore():getKey(KeybindId.FORWARD)), getKeyName(getCore():getKey(KeybindId.BACKWARD)))
    keys.gear.onclick, keys.cc.onclick, keys.bat.onclick = nil, nil, nil
    p._dKeys = keys
    -- 所有會當熱區的子元件（含 V 鍵），換外觀與藏起來都走這份清單
    local kids = {}
    for i = 1, 4 do kids[#kids + 1] = p.gearButtons[i] end
    for i = 1, #D.HUD_KIDS do kids[#kids + 1] = p[D.HUD_KIDS[i]] end
    for i = 1, #D.KEY_IDS do kids[#kids + 1] = keys[D.KEY_IDS[i]] end
    p._dKids = kids
    return keys
end

function D.zoneOf(p, id)
    if not id then return nil end
    local k = p._dKeys[id]
    if k then return k end
    local name = D.ZONE[id]
    return name and p[name] or nil
end

-- 進出新儀表：子元件換成透明熱區／還原
function D.enter(p)
    D.ensureKeys(p)
    for i = 1, #p._dKids do
        local c = p._dKids[i]
        if c.isButton then
            c.prerender, c.render = D.zonePre, D.noop
        elseif c == p.volumeSlider then
            c.prerender, c.render = D.sliderPre, D.noop
        else
            c.prerender, c.render = D.noop, D.noop
        end
    end
    p.volumeSlider.valueW = 0 -- 新儀表不畫數值字：軌道佔滿熱區（MDADHUDSlider:trackWidth）
    p._dash = true
end

function D.leave(p)
    if not p._dash then return end
    p._dash = nil
    for i = 1, #p._dKids do
        local c = p._dKids[i]
        c.prerender, c.render = nil, nil
    end
    for i = 1, #D.KEY_IDS do p._dKeys[D.KEY_IDS[i]]:setVisible(false) end
    p.onRightMouseDown, p.onRightMouseUp, p.onMouseMove = nil, nil, nil
    if p.javaObject then p.javaObject:setConsumeMouseEvents(true) end
    p._detourAllowed, p._showStatusText = nil, nil
    p._dTree, p._dVar, p._dPinX, p._dPal = nil, nil, nil, nil
    D.sync(p)
end

-- ---------------------------------------------------------------- 車況（原版儀表的判斷，ISVehicleDashboard.lua:231-391）

function D.state(p)
    local s = p._dv
    if not s then
        s = { eng = "off", key = "off", keyIcon = "keyhole", bat = "off", batIcon = "bat_full", door = "off",
            doorIcon = "lock_open", lamp = "off", radio = "off", heat = "off", trunk = "off", hasRadio = false,
            hasHeat = false, hasTrunk = false, hasDoor = true, hasFuel = false, fuel = 0, fuelShown = 0,
            fuelGrade = "off", fuelN = -1, fuelText = "--", fside = nil, cc = false, ccN = -1, ccText = "--",
            gear = "P", spdN = nil, spdText = "0", rpmN = -1, rpmText = "0", run = false, live = false,
            rpmT = 0, rpmF = 0, spdT = 0, spdF = 0, capF = nil, fake = 1, engOk = true, engMs = 0, drawMs = nil,
            rpmRT = 0, rpmRF = 0, kmhT = 0, kmhF = 0, batV = 0, batF = 0, gearN = 5, gearVeh = nil, nextMs = 0 }
        p._dv = s
    end
    return s
end

-- 原版 checkEngineFull（ISVehicleDashboard.lua:393-401）：每個零件的 checkEngine 腳本都要過
function D.engineOk(v)
    for i = 0, v:getPartCount() - 1 do
        local part = v:getPartByIndex(i)
        local fn = part and part:getLuaFunction("checkEngine")
        if fn and not VehicleUtils.callLua(fn, v, part) then return false end
    end
    return true
end

-- Tsar's Common Library 的車可以關掉車門鎖（TCL_ISVehicleDashboard.lua:8-12，原版儀表藏掉那顆）
function D.doorLockable(v)
    local part = v:getPartById("TCLConfig")
    local t = part and part:getTable("TCLConfig")
    return not (t and t.disableDoorLocker == "1")
end

-- 10Hz：V1–V13 的值與分級、字串（數字變了才重建）、鑰匙音效與受損閃爍的接手
function D.read(p, v, pl, now)
    local s = D.state(p)
    local run, started, starting = v:isEngineRunning(), v:isEngineStarted(), v:isStarting()
    local keys, hot = v:isKeysInIgnition(), v:isHotwired()
    local live = run or keys
    s.run, s.live = run, live
    -- V2 引擎（門檻：耐久 <25 故障、<50 警告；發動中＝警告色不帶徽記；插鑰匙沒發動時零件檢查不過＝故障）
    if keys and not run and not started and now >= s.engMs then
        s.engOk, s.engMs = D.engineOk(v), now + 250
    end
    if run then
        local part = v:getPartById("Engine")
        local cond = part and part:getCondition() or 100
        s.eng = cond < 25 and "bad" or cond < 50 and "warn" or "ok"
    elseif started then
        s.eng = "warn0"
    elseif keys and not s.engOk then
        s.eng = "bad"
    else
        s.eng = "off"
    end
    -- V9 鑰匙
    if hot then
        s.key, s.keyIcon = (run or starting) and "on" or "off", "cable"
    elseif run or starting then
        s.key, s.keyIcon = "on", "key"
    elseif keys then
        s.key, s.keyIcon = "acc", "key"
    else
        s.key, s.keyIcon = "off", "keyhole"
    end
    -- 插拔鑰匙音效（原版在 prerender 播，:313-327；原版被藏起來時由這裡接手，共用它的 wasKeyInIgnition）
    local inKey = (keys or run or starting) and not hot
    local vd = getPlayerVehicleDashboard(p.playerNum)
    if vd then
        if vd.wasKeyInIgnition == nil then
            vd.wasKeyInIgnition = inKey -- 接管當下不出聲
        elseif inKey ~= vd.wasKeyInIgnition then
            vd.wasKeyInIgnition = inKey
            pl:playSound(inKey and "VehicleInsertIgnitionKey" or "VehicleRemoveIgnitionKey")
        end
        -- 受損閃爍：原版 damageChecker 只設計時器（:143-153），倒數在它的 prerender；讀走後歸 0，由新儀表倒數
        if vd.flickingTimer and vd.flickingTimer > 0 then
            p._dFlick, p._dFlickA, p._dFlickUp = vd.flickingTimer, 0, true
            vd.flickingTimer = 0
        end
    end
    -- V3 電池（插鑰匙或運轉才算；≤0 故障、<25% 警告）
    local charge = v:getBatteryCharge()
    if live then
        s.bat = charge <= 0 and "bad" or charge < 0.25 and "warn" or "ok"
        s.batIcon = charge <= 0 and "bat_dead" or charge < 0.25 and "bat_low" or "bat_full"
    else
        s.bat, s.batIcon = "off", "bat_full"
    end
    s.batV = live and max(0, min(1, charge)) or 0
    -- V4 車門鎖
    s.hasDoor = D.doorLockable(v)
    s.door = v:areAllDoorsLocked() and "on" or v:isAnyDoorLocked() and "half" or "off"
    s.doorIcon = s.door == "off" and "lock_open" or "lock"
    -- V5 車頭燈
    if v:getHeadlightsOn() then
        s.lamp = v:getHeadlightCanEmmitLight() and "on" or "bad"
    else
        s.lamp = "off"
    end
    -- V6 收音機（沒裝收音機整顆不顯示）
    local radio = v:getPartById("Radio")
    s.hasRadio = radio ~= nil and radio:getInventoryItem() ~= nil
    local dd = s.hasRadio and radio:getDeviceData() or nil
    s.radio = dd and dd:getIsTurnedOn() and "on" or "off"
    -- V7 暖氣（同 Tsar's Common Library 的判斷：getHeater() 為 nil 不顯示）
    local heater = v:getHeater()
    s.hasHeat = heater ~= nil
    s.heat = heater and heater:getModData().active and "on" or "off"
    -- V8 後車廂（原版只在有 TruckBed 時顯示）
    s.hasTrunk = v:getPartById("TruckBed") ~= nil
    s.trunk = v:isTrunkLocked() and "on" or "off"
    -- V10 定速（顯示用玩家的單位）
    s.cc = v:isRegulator()
    local spK = p._spK or 1
    local ccN = floor(v:getRegulatorSpeed() * spK + 0.5)
    if ccN ~= s.ccN then s.ccN, s.ccText = ccN, tostring(ccN) end
    -- V11 油量（插鑰匙或運轉才有讀數；<5% 故障、<15% 警告）
    local tank = v:getPartById("GasTank")
    s.hasFuel = tank ~= nil and tank:isContainer() and tank:getContainerContentType() ~= nil
    if s.hasFuel then
        local cap = tank:getContainerCapacity()
        s.fuel = (live and cap > 0) and tank:getContainerContentAmount() / cap or 0
        local pct = v:getRemainingFuelPercentage()
        s.fuelGrade = not live and "off" or pct < 5 and "bad" or pct < 15 and "warn" or "ok"
        local n = live and floor(pct + 0.5) or -1
        if n ~= s.fuelN then s.fuelN, s.fuelText = n, n < 0 and "--" or (tostring(n) .. "%") end
        s.fside = tank:getArea() and (v:leftSideFuel() and "fuel_l" or v:rightSideFuel() and "fuel_r") or nil
    end
    -- V1 檔位、V12 轉速、V13 時速：字與值弧的目標值（每幀只往目標平滑，不讀遊戲）
    s.gear = run and v:getTransmissionNumberLetter() or "P"
    if s.gearVeh ~= v then -- R2 檔位排只畫這台車有的前進檔（VehicleScript.java:1930）
        local sc = v:getScript()
        s.gearVeh, s.gearN = v, sc and sc:getGearRatioCount() or 5
    end
    local es = run and v:getEngineSpeed() or 0
    local rpm = floor(es / 100 + 0.5) * 100
    if rpm ~= s.rpmN then s.rpmN, s.rpmText = rpm, tostring(rpm) .. " " .. p._dLbl.rpm end
    s.rpmT = run and max(0, min(1, (es - 1000) / 6000)) or 0
    s.rpmRT = es / 1000 -- 復古錶面刻 0–7（x1000 rpm），指真實轉速
    local kmh = v:getCurrentSpeedKmHour()
    local fake = BaseVehicle.getFakeSpeedModifier()
    s.fake = fake
    s.spdT = min(1, abs(kmh) / 120 * fake)
    s.kmhT = abs(kmh) * fake
    -- 現速字同四主題（HUD.speedShown：英制帶上一輪值做遲滯，自駕中貼上限）
    local cap = p._dCap
    local n = MDAD.HUD.speedShown(kmh * spK, p._imperial and s.spdN or nil,
        p._imperial and p._active and cap and cap * spK or nil)
    if n ~= s.spdN then s.spdN, s.spdText = n, tostring(n) end
end

-- 每幀：指針與值弧往 10Hz 的目標值平滑（時間常數 80ms），不讀遊戲
function D.smooth(s)
    local now = getTimestampMs()
    local last = s.drawMs or now
    s.drawMs = now
    local dt = now - last
    local k = dt <= 0 and 0 or dt >= 400 and 1 or 1 - math.exp(-dt / 80)
    s.rpmF = s.rpmF + (s.rpmT - s.rpmF) * k
    s.spdF = s.spdF + (s.spdT - s.spdF) * k
    s.rpmRF = s.rpmRF + (s.rpmRT - s.rpmRF) * k
    s.kmhF = s.kmhF + (s.kmhT - s.kmhF) * k
    s.batF = s.batF + (s.batV - s.batF) * k
    -- 油量顯示值的平滑（原版 :242-246：上升 0.015、下降 0.05，以 30 FPS 為基準）
    local fk = 30 / max(1, getPerformance():getUIRenderFPS())
    local cur, shown = s.fuel, s.fuelShown
    if shown < cur then
        s.fuelShown = min(shown + 0.015 * fk, cur)
    elseif shown > cur then
        s.fuelShown = max(shown - 0.05 * fk, cur)
    end
end

-- 原版 V 鍵的點擊（ISVehicleDashboard.lua:502-565）
D.CLICK = {
    eng = function(pl, v)
        if v:isEngineRunning() then ISVehicleMenu.onShutOff(pl) else ISVehicleMenu.onStartEngine(pl) end
    end,
    key = function(pl, v)
        if v:isEngineRunning() then
            ISVehicleMenu.onShutOff(pl)
        elseif not v:isEngineStarted() then
            v:setKeysInIgnition(not v:isKeysInIgnition())
        end
    end,
    door = function(pl, v) ISVehiclePartMenu.onLockDoors(pl, v, not v:isAnyDoorLocked()) end,
    lamp = function(pl) ISVehicleMenu.onToggleHeadlights(pl) end,
    trunk = function(pl) ISVehicleMenu.onToggleTrunkLocked(pl) end,
    heat = function(pl) ISVehicleMenu.onToggleHeater(pl) end,
    radio = function(pl, v)
        local radio = v:getPartById("Radio")
        if not radio or not radio:getInventoryItem() or not radio:getDeviceData() then return end
        getSoundManager():playUISound("VehicleRadioButton")
        if radio:getDeviceData():getIsTurnedOn() then
            radio:getDeviceData():setIsTurnedOn(false)
            if ISRadioWindow.isActive(pl, radio) then ISRadioWindow.closeIfActive(pl, radio) end
            return
        end
        if ISRadioWindow.isActive(pl, radio) then
            ISRadioWindow.closeIfActive(pl, radio)
        else
            ISVehicleMenu.onSignalDevice(pl, radio)
        end
    end,
}

function D.onKey(p, button)
    local id = button.internal
    if id == "more" then
        p._dDrawer = not D.drawerOpen(p)
        local pl = getSpecificPlayer(p.playerNum)
        local md = pl and pl:getModData()
        if md then md[D.DRAWER_MD] = not p._dDrawer end
        p:applyLayout()
        p._forceRefresh = true
        return
    end
    local fn = D.CLICK[id]
    if not fn then return end
    if getGameSpeed() == 0 then return end
    if getGameSpeed() > 1 then setGameSpeed(1) end
    local pl, v = getSpecificPlayer(p.playerNum), p.vehicle
    if not pl or not v then return end
    fn(pl, v)
    D.state(p).nextMs = 0
end

-- HUD update（約 10Hz）
function D.update(p, now)
    local s = D.state(p)
    if now < s.nextMs then return end
    s.nextMs = now + D.READ_MS
    local v, pl = p.vehicle, getSpecificPlayer(p.playerNum)
    if v and pl then D.read(p, v, pl, now) end
end

-- ---------------------------------------------------------------- 版面（迷你 flex）

function D.clone(n)
    local c = {}
    for k, v in pairs(n) do
        if k ~= "kids" then c[k] = v end
    end
    if n.kids then
        c.kids = {}
        for i = 1, #n.kids do c.kids[i] = D.clone(n.kids[i]) end
    end
    if n.k == "seg" then c._ix, c._iw = {}, {} end
    return c
end

-- 一份面板一份節點樹（分割畫面兩位玩家用同一款也互不干擾）
function D.tree(p, id, var)
    p._dTrees = p._dTrees or {}
    local key = id .. "/" .. var
    local t = p._dTrees[key]
    if not t then
        local src = D.SPEC[id].variants[var].blocks
        t = {}
        for i = 1, #src do t[i] = { at = src[i].at or "bc", node = D.clone(src[i].node) } end
        p._dTrees[key] = t
    end
    return t
end

function D.pad(n)
    local pd = n.pad
    if not pd then return 0, 0, 0, 0 end
    if type(pd) == "number" then return pd, pd, pd, pd end
    if #pd == 2 then return pd[1], pd[2], pd[1], pd[2] end
    return pd[1], pd[2], pd[3], pd[4]
end

-- 可見條件（SCHEMA.md「when」）；ib／btn／熱區的條件由 v、hot 或 k 自動決定
D.WHEN = {
    fuel = function(p, s) return s.hasFuel end,
    radio = function(p, s) return s.hasRadio end,
    heat = function(p, s) return s.hasHeat end,
    trunk = function(p, s) return s.hasTrunk end,
    opts = function(p) return p._dOpts end,
    cont = function(p) return p._contAvail == true end,
    home = function(p) return p._homeAvail == true end,
    blocked = function(p) return p._blocked == true end,
    drawer = function(p) return p._dDrawer == true end,
    door = function(p, s) return s.hasDoor end,
}
D.AUTO_WHEN = { radio = "radio", heat = "heat", trunk = "trunk", home = "home", detour = "blocked", theme = "opts",
    vol = "opts", slider = "opts", chain = "cont", fuel = "fuel", door = "door" }

function D.visible(p, n)
    local w = n.when or D.AUTO_WHEN[n.v or n.hot or n.k]
    if not w then return true end
    local f = D.WHEN[w]
    return f == nil or f(p, p._dv) == true
end

-- 字型與縮放：設計行高 × S ÷ 字型實際行高。大字（xl）也用 Large 放大：SDF 字型（SdfBold 等）要 SDF shader，
-- 一般 UI 畫字不套、Lua 也套不了，畫出來糊成一團（verify_local 34 擋）
function D.font(p, f)
    f = f or "s"
    local font = f == "s" and UIFont.Small or UIFont.Large
    return font, p._dFz[f]
end

function D.textW(p, f, str)
    if not str or str == "" then return 0 end
    local font, z = D.font(p, f)
    return getTextManager():MeasureStringX(font, str) * z
end

-- 文字來源（SCHEMA.md「t 的 src」）
D.TXT = {
    status = function(p) return p._statusText end,
    trip = function(p) return p._tripFull end,
    capv = function(p) return p._capText end,
    time = function(p) return p._clockText end,
    eta = function(p) return p._etaText end,
    gear = function(p, s) return s.gear end,
    spd = function(p, s) return s.spdText end,
    unit = function(p) return p._unitText end,
    rpmt = function(p, s) return s.rpmText end,
    fuelpct = function(p, s) return s.fuelText end,
    ccv = function(p, s) return s.ccText end,
    chain = function(p) return p.contButton.valueText end,
    ["lbl:cap"] = function(p) return p._capLabel end,
    ["lbl:time"] = function(p) return p._timeLabel end,
    ["lbl:eta"] = function(p) return p._etaLabel end,
    ["lbl:gear"] = function(p) return p._gearLabel end,
    ["lbl:veh"] = function(p) return p._dLbl.veh end,
    ["lbl:drive"] = function(p) return p._dLbl.drive end,
    ["lbl:policy"] = function(p) return p._dLbl.policy end,
    ["lbl:more"] = function(p) return p._dLbl.more end,
}
-- 每 0.1 秒會變的字：寬度照最寬的樣本保留，數字變了版面不跳
D.RESERVE = { fuelpct = "100%", ccv = "888", spd = "888", rpmt = "8800 ", time = "88:88" } -- rpmt 後面接翻譯的單位

D.BTN = {
    main = function(p) return p._actionFull or p.actionButton.title end,
    detour = function(p) return p._dLbl.detour end,
    more = function(p) return p._dLbl.more end,
}

-- 葉節點的自然尺寸（S＝設計 px 到螢幕 px）
D.M = {
    ring = function(p, n, S) local d = n.d * S return d, d end,
    ib = function(p, n, S) local s = (n.s or 28) * S return s, s end,
    ic = function(p, n, S) local s = (n.s or 20) * S return s, s end,
    t = function(p, n, S)
        local f = D.TXT[n.src]
        local str = f and f(p, p._dv) or nil
        n._text = str
        local w = D.textW(p, n.f, str)
        local r = D.RESERVE[n.src]
        if r then w = max(w, D.textW(p, n.f, n.src == "rpmt" and r .. p._dLbl.rpm or r)) end
        return ceil(w), D.FONT_H[n.f or "s"] * S
    end,
    bar = function(p, n, S) return (n.w or 90) * S, (n.h or 5) * S end,
    seg = function(p, n, S)
        local px, w = (n.px or 8) * S, 0
        local labels = p._gearShort
        for i = 1, 4 do
            local iw = ceil(D.textW(p, "s", labels[i]) + px * 2)
            n._iw[i] = iw
            w = w + iw
        end
        return w + 3 * max(1, floor(S)), (n.h or 29) * S
    end,
    slider = function(p, n, S) return (n.w or 64) * S, (n.h or 28) * S end,
    dot = function(p, n, S) local s = 10 * S return s, s end,
    vsep = function(p, n, S) return max(1, floor((n.w or 1) * S)), (n.h or 16) * S end,
    sp = function(p, n, S) return (n.w or 0) * S, (n.h or 0) * S end,
    btn = function(p, n, S)
        local f = D.BTN[n.v]
        local str = f and f(p) or ""
        n._text = str
        return ceil(D.textW(p, "s", str) + (n.px or 8) * 2 * S), (n.h or 28) * S
    end,
}

function D.measure(p, n)
    if not D.visible(p, n) then
        n._vis, n._mw, n._mh, n._sw = false, 0, 0, 0
        return
    end
    n._vis = true
    local S, k = p._dS, n.k
    if k == "row" or k == "col" then
        local horiz = k == "row"
        local pt, pr, pb, pl = D.pad(n)
        local gap = (n.gap or 0) * S
        local main, cross, shrink, cnt = 0, 0, 0, 0
        for i = 1, #n.kids do
            local c = n.kids[i]
            D.measure(p, c)
            if c._vis then
                if cnt > 0 then main = main + gap end
                cnt = cnt + 1
                local m = ((horiz and c.ml or c.mt) or 0) * S
                if horiz then
                    main, cross = main + m + c._mw, max(cross, c._mh)
                else
                    main, cross = main + m + c._mh, max(cross, c._mw)
                end
                shrink = shrink + c._sw
            end
        end
        if horiz then
            n._mw, n._mh, n._sw = main + (pl + pr) * S, cross + (pt + pb) * S, shrink
        else
            n._mw, n._mh, n._sw = cross + (pl + pr) * S, main + (pt + pb) * S, 0
        end
    else
        local f = D.M[k]
        local w, h = 0, 0
        if f then w, h = f(p, n, S) end
        n._mw, n._mh = w, h
        n._sw = n.shrink and w or 0
    end
    if n.w then n._mw, n._sw = n.w * S, 0 end
    if n.h then n._mh = n.h * S end
end

-- 文字放不下：行程字依序退成短句、N/M，再放不下就不畫（主鈕 tooltip 永遠有完整內容）；其他可縮文字直接不畫
function D.fitText(p, n)
    if not n.shrink or not n._text then return end
    if D.textW(p, n.f, n._text) <= n.W + 0.5 then return end
    if n.src == "trip" then
        local short, counter = p._tripShort, p._tripCounter
        if short and D.textW(p, n.f, short) <= n.W + 0.5 then n._text = short return end
        if counter and D.textW(p, n.f, counter) <= n.W + 0.5 then n._text = counter return end
    end
    n._text = nil
end

function D.place(p, n, x, y, w, h)
    n.x, n.y, n.W, n.H = floor(x + 0.5), floor(y + 0.5), floor(w + 0.5), floor(h + 0.5)
    local k = n.k
    if k == "t" then return D.fitText(p, n) end
    if k == "seg" then
        local sep, sx = max(1, floor(p._dS)), n.x
        for i = 1, 4 do
            n._ix[i] = sx
            sx = sx + n._iw[i] + sep
        end
        return
    end
    if k ~= "row" and k ~= "col" then return end
    local S = p._dS
    local horiz = k == "row"
    local pt, pr, pb, pl = D.pad(n)
    local ix, iy, iw, ih = x + pl * S, y + pt * S, w - (pl + pr) * S, h - (pt + pb) * S
    local gap = (n.gap or 0) * S
    local used, growSum, shrinkSum, cnt = 0, 0, 0, 0
    for i = 1, #n.kids do
        local c = n.kids[i]
        if c._vis then
            if cnt > 0 then used = used + gap end
            cnt = cnt + 1
            used = used + ((horiz and c.ml or c.mt) or 0) * S + (horiz and c._mw or c._mh)
            growSum = growSum + (c.grow or 0)
            shrinkSum = shrinkSum + c._sw
        end
    end
    local free = (horiz and iw or ih) - used
    local lead, between = 0, gap
    if free > 0 and growSum == 0 then
        local jc = n.jc
        if jc == "b" and cnt > 1 then
            between = gap + free / (cnt - 1)
        elseif jc == "e" then
            lead = free
        elseif jc == "c" then
            lead = free / 2
        end
    end
    local ai = n.ai or (horiz and "c" or "x")
    local cross = horiz and ih or iw
    local pos = (horiz and ix or iy) + lead
    local first = true
    for i = 1, #n.kids do
        local c = n.kids[i]
        if c._vis then
            if not first then pos = pos + between end
            first = false
            pos = pos + ((horiz and c.ml or c.mt) or 0) * S
            local size = horiz and c._mw or c._mh
            if free > 0 and growSum > 0 and c.grow then size = size + free * c.grow / growSum end
            if free < 0 and c._sw > 0 then size = size - min(c._sw, -free * c._sw / shrinkSum) end
            local cs = ai == "x" and cross or (horiz and c._mh or c._mw)
            local off = ai == "c" and (cross - cs) / 2 or ai == "e" and (cross - cs) or 0
            if horiz then
                D.place(p, c, pos, iy + off, size, cs)
            else
                D.place(p, c, ix + off, pos, cs, size)
            end
            pos = pos + size
        end
    end
end

-- 這個節點放哪顆熱區：ib／btn 用 v，其餘用 hot
function D.hotId(n)
    local k = n.k
    if k == "ib" or k == "btn" then return n.v end
    if k == "slider" then return "slider" end
    return n.hot
end

function D.assign(p, n, stamp)
    if not n._vis then return end
    if n.k == "seg" then
        for i = 1, 4 do
            local b = p.gearButtons[i]
            b._dStamp = stamp
            b:setX(n._ix[i])
            b:setY(n.y)
            b:setWidth(n._iw[i])
            b:setHeight(n.H)
            b:setVisible(true)
        end
        return
    end
    local z = D.zoneOf(p, D.hotId(n))
    if z then
        z._dStamp = stamp
        z:setX(n.x)
        z:setY(n.y)
        z:setWidth(n.W)
        z:setHeight(n.H)
        z:setVisible(true)
        n._z = z
    else
        n._z = nil
    end
    if n.kids then
        for i = 1, #n.kids do D.assign(p, n.kids[i], stamp) end
    end
end

-- 量、擺、放熱區。layout 與每次 refresh 都跑（字串會變）。回傳整體寬高（D 款兩塊時是畫面寬）。
-- _dSide：D 款兩塊加中間 MM_GAP 要的寬（layout 拿它和面板寬比、決定要不要縮；面板寬本身恆為畫面寬）。
function D.arrange(p)
    p._dSide = nil
    if D.isRetro(p._dId) then return D.Retro.arrange(p) end
    local blocks = p._dTree
    local S = p._dS
    local edge = D.EDGE * S
    local bw, bh, hasSide, leftEnd, rightW = 0, 0, false, 0, 0
    local lx = max(0, (p._dInset or 0) - edge) -- 原版左側欄蓋到時，D 款左塊從它右邊開始
    for i = 1, #blocks do
        local b = blocks[i]
        D.measure(p, b.node)
        bh = max(bh, b.node._mh)
        if b.at == "bc" then bw = max(bw, b.node._mw) else hasSide = true end
        if b.at == "bl" then leftEnd = lx + b.node._mw + D.MM_GAP * S elseif b.at == "br" then rightW = b.node._mw end
    end
    local W = bw
    if hasSide then
        W = getPlayerScreenWidth(p.playerNum) - edge * 2
        p._dSide = leftEnd + rightW
    end
    p._dW, p._dH = floor(W + 0.5), floor(bh + 0.5)
    for i = 1, #blocks do
        local b = blocks[i]
        local n = b.node
        local x = lx
        if b.at == "bc" then
            x = (W - n._mw) / 2
        elseif b.at == "br" then
            -- 小地圖寬到右塊放不進它左邊：夾在左塊右側（相撞時 pickVariant 已收成藥丸；這裡只防藥丸壓到左塊）
            x = max(W - n._mw - (p._dShift or 0), leftEnd)
        end
        D.place(p, n, x, bh - n._mh, n._mw, n._mh)
    end
    -- 熱區：先蓋章用到的，再藏起沒用到的
    local stamp = (p._dStamp or 0) + 1
    p._dStamp = stamp
    for i = 1, #blocks do D.assign(p, blocks[i].node, stamp) end
    for i = 1, #p._dKids do
        local c = p._dKids[i]
        if c._dStamp ~= stamp and c:isVisible() then c:setVisible(false) end
    end
end

-- E 抽屜：預設打開，收著時存在玩家 modData（同收合 MDADHudCollapsed 的做法）
D.DRAWER_MD = "MDADDashDrawerShut"
function D.drawerOpen(p)
    if p._dDrawer == nil then
        local pl = getSpecificPlayer(p.playerNum)
        local md = pl and pl:getModData()
        p._dDrawer = not (md and md[D.DRAWER_MD] == true)
    end
    return p._dDrawer
end

-- 選 variant：收合→fold；E 抽屜關→drawer；畫面放不下 full→narrow（B，左右至少各留 8 px）；
-- D 右塊讓開小地圖後和左塊相撞→fold（右塊收成藥丸）。沒有小地圖時兩塊放不下照常整體縮（layout 的縮放迴圈）
function D.pickVariant(p, id, availW)
    local vars = D.SPEC[id].variants
    if p._collapsed or p._dBare then return vars.fold and "fold" or "full" end
    if vars.drawer and not D.drawerOpen(p) then return "drawer" end
    if vars.narrow or id == "D" then
        p._dTree = D.tree(p, id, "full")
        D.mmAvoid(p)
        D.arrange(p)
        if vars.narrow and p._dW + 16 > availW then return "narrow" end
        if id == "D" and vars.fold and p._dShift > 0 and D.sideOverlap(p) then return "fold" end
    end
    return "full"
end

-- D 款左右兩塊會不會相撞：右塊想放的位置（未夾）和左塊之間至少留 MM_GAP
function D.sideOverlap(p)
    local l, r
    local blocks = p._dTree
    for i = 1, #blocks do
        local b = blocks[i]
        if b.at == "bl" then l = b.node elseif b.at == "br" then r = b.node end
    end
    return l ~= nil and r ~= nil and l.x + l.W + D.MM_GAP * p._dS > p._dW - r.W - (p._dShift or 0)
end

-- HUD applyLayout 走新儀表時呼叫（m＝HUD measure 的量測表，這裡只用 fontH）
function D.layout(p, m)
    if not p._dash then D.enter(p) end
    local id = D.idOf(p._style)
    p._dId, p._dSpec, p._dTone = id, D.SPEC[id], D.tone(id)
    p._dPal = D.pinPalette(p._dTone)
    p._detourAllowed, p._showStatusText, p._capChip = false, false, false
    p._speedX, p._capX, p._etaX = nil, nil, nil
    p.capTip.fsd = nil
    local HUD = MDAD.HUD
    p._dOpts = HUD.hasModOptions()
    p._dLbl = p._dLbl or {}
    local L = p._dLbl
    L.veh, L.drive = getText("UI_MinidoracatAutoDrive_DashVeh"), getText("UI_MinidoracatAutoDrive_DashDrive")
    L.policy, L.more = getText("UI_MinidoracatAutoDrive_DashPolicy"), getText("UI_MinidoracatAutoDrive_DashMore")
    L.detour = getText("UI_MinidoracatAutoDrive_HUDDetourButton")
    L.rpm = getText("UI_MinidoracatAutoDrive_DashRpmUnit")
    -- 復古鍵放不下完整字時的短字（R.KEYSHORT）；復古顯示幕的短標籤（R.LBLS）與檔位短標籤
    L.detourS, L.stepS = getText("UI_MinidoracatAutoDrive_DashKeyDetour"), getText("UI_MinidoracatAutoDrive_DashKeyStep")
    L.capS, L.gearS = getText("UI_MinidoracatAutoDrive_DashCapS"), getText("UI_MinidoracatAutoDrive_DashGearS")
    D.state(p)
    -- 縮放：字高定 S，畫面寬放不下再整體縮小（文字跟著縮 _dTz）；HUD 縮放選項不作用在新儀表
    local tm = getTextManager()
    local fontH = tm:getFontHeight(UIFont.Small)
    local base = fontH / D.LINE
    local availW = getPlayerScreenWidth(p.playerNum)
    p._dFz = p._dFz or {}
    local function scaleTo(S)
        p._dS = S
        p._dFz.s = D.FONT_H.s * S / fontH
        p._dFz.l = D.FONT_H.l * S / tm:getFontHeight(UIFont.Large)
        p._dFz.xl = D.FONT_H.xl * S / tm:getFontHeight(UIFont.Large)
    end
    -- 原版左側欄（小畫面加大字級時會長到畫面底）不蓋：先照常排，碰到側欄就讓出它的寬再排一次
    -- （置中款左右各讓一份、仍置中；D 款左塊從側欄右邊開始）
    p._dInset = 0
    for _ = 1, 2 do
        scaleTo(base)
        local room = availW - p._dInset * 2
        local var = D.pickVariant(p, id, room)
        p._dVar = var
        if D.isRetro(id) then
            p._dTree = nil
        else
            p._dTree = D.tree(p, id, var)
            D.mmAvoid(p)
        end
        D.arrange(p)
        -- 置中款左右各留 4 px（同 FSD 卡片的 (畫面寬−8)/設計寬）；D 款是兩塊加間距放進兩邊 EDGE 之間。
        -- 文字寬取整、短字替換不隨 S 線性變，照比例縮會被取整吃掉：瞄準少 1 px、最多縮四次
        local fitW = room - 8
        for _ = 1, 4 do
            local need, fit = p._dW, fitW
            if p._dSide then need, fit = p._dSide, p._dW end
            if need <= fit then break end
            scaleTo(p._dS * (fit - 1) / need)
            D.arrange(p)
        end
        if p._dInset > 0 then break end
        p._dInset = D.sideBarInset(p)
        if p._dInset == 0 then break end
    end
    p._tz = p._dFz.s ~= 1 and p._dFz.s or nil
    if D.isRetro(id) then D.Retro.layout(p) else D.Modern.layout(p) end
    p:setWidth(p._dW)
    p:setHeight(p._dH)
    if id == "D" then
        p.onMouseMove = D.onMoveSide
        p.onRightMouseDown, p.onRightMouseUp = D.inBlock, D.inBlock
    else
        -- 其他款不設右鍵＝繼承的回 nil，照原版儀表吃掉（UIElement.java:1504-1522）
        p.onMouseMove, p.onRightMouseDown, p.onRightMouseUp = nil, nil, nil
        p.javaObject:setConsumeMouseEvents(true)
    end
    D.reposition(p)
    D.sync(p) -- 版面一換成新儀表就藏原版（不等下一輪 update）
end

-- D 款：兩塊之間的空隙不吃滑鼠（不然遊戲裡的游標停在空隙上時，世界物件不會亮起、右鍵開不了世界選單）。
-- 移動：依游標在不在塊內切 consumeMouseEvents，onMouseMove 回 false＝本身不吃（UIElement.java:1218-1248）；
-- 左鍵跟著 consume（ISPanel:onMouseDown 回 isWantMouseEvents）；右鍵在塊上回 true 吃掉、空隙回 false 穿透。
function D.inBlock(p, x, y)
    local blocks = p._dTree
    for i = 1, #blocks do
        local n = blocks[i].node
        if x >= n.x and x < n.x + n.W and y >= n.y and y < n.y + n.H then return true end
    end
    return false
end

function D.onMoveSide(p, dx, dy)
    p.javaObject:setConsumeMouseEvents(D.inBlock(p, p:getMouseX(), p:getMouseY()))
    return false
end

-- D 款右塊和小地圖重疊時整塊左移到它左邊（相隔 8）。右塊貼畫面右下：右緣 right、底緣 bottom。
function D.mmAvoid(p)
    p._dShift = 0
    if p._dId ~= "D" then return end
    local mx, my, mw, mh = p:miniMapRect()
    p._dMx, p._dMy, p._dMw, p._dMh = mx, my, mw, mh
    if not mx then return end
    local S = p._dS
    local pn = p.playerNum
    local right = getPlayerScreenLeft(pn) + getPlayerScreenWidth(pn) - D.EDGE * S
    local bottom = getPlayerScreenTop(pn) + getPlayerScreenHeight(pn) - D.EDGE * S
    local blocks = p._dTree
    for i = 1, #blocks do
        local b = blocks[i]
        if b.at == "br" then
            D.measure(p, b.node)
            local w, h = b.node._mw, b.node._mh
            if my < bottom and my + mh > bottom - h and mx < right and mx + mw > right - w then
                p._dShift = right - (mx - D.MM_GAP * S)
            end
        end
    end
end

-- 原版左側欄（ISEquippedItem，getPlayerData(n).equipped，ISPlayerDataObject.lua:98）蓋不蓋得到排好的儀表
-- （置中款整塊、D 款左塊）：蓋到回「側欄右緣離畫面左緣的距離＋MM_GAP」，沒蓋到回 0。
-- shortcut: 只在重排時量；開車途中側欄變高（多人拿到管理員鈕）要等下次重排，有回報再加進 refresh 的比對
function D.sideBarInset(p)
    local pn = p.playerNum
    local pd = getPlayerData(pn)
    local eq = pd and pd.equipped
    if not eq or not eq:isVisible() then return 0 end
    local left = getPlayerScreenLeft(pn)
    local top = getPlayerScreenTop(pn) + getPlayerScreenHeight(pn) - p._dH
    if p._dId == "D" then top = top - D.EDGE * p._dS end
    local right = eq:getX() + eq:getWidth()
    if eq:getY() + eq:getHeight() <= top or right <= left + (getPlayerScreenWidth(pn) - p._dW) / 2 then return 0 end
    return right - left + D.MM_GAP * p._dS
end

function D.reposition(p)
    local pn = p.playerNum
    local left, top = getPlayerScreenLeft(pn), getPlayerScreenTop(pn)
    local width, height = getPlayerScreenWidth(pn), getPlayerScreenHeight(pn)
    local x = left + floor((width - p.width) / 2)
    local y = top + height - p.height
    if p._dId == "D" then y = y - floor(D.EDGE * p._dS + 0.5) end
    p:setX(x)
    p:setY(y)
end

-- HUD refresh 尾端（250ms）：狀態符號、提示、版面重算
function D.refresh(p, token, now, cap)
    D.update(p, now)
    local s = D.state(p)
    if p._dBare then
        p._statusText = getText("UI_MinidoracatAutoDrive_DashNoModule")
    end
    -- A1 狀態符號：受阻＝方塊、注意＝三角、進行中＝實心圓；沒在開＝空心圓（不能啟動紅、可以啟動白）
    if p._active then
        p._dDot = (p._blocked or p._reason) and "sq" or D.AMBER[token] and "tri" or "dot"
    else
        p._dDot = (p._reason or p._dBare) and "ringBad" or "ring"
    end
    p._dCap = cap
    s.capF = cap and cap > 0 and min(1, cap * s.fake / 120) or nil
    -- E 款航線進度（1212a M10；1212b D 單站換目標也歸零，且只收和目前目標相符的 ETA 樣本）：
    -- 分母是這一站／這個目標看過的最大剩餘距離；停止或換目標就歸零；估計暫時缺值保留上一輪。
    local goal = p._tripStopId
    if goal == nil then goal = p._etaCurGoal end
    if not p._active or p._dRouteStop ~= goal then p._dRouteMax, p._dRoute = nil, nil end
    p._dRouteStop = goal
    local sampleGoal = p._etaSampleGoal
    local dist = p._active and (sampleGoal == nil or sampleGoal == goal) and p._etaDist
    if dist then
        p._dRouteMax = max(p._dRouteMax or 0, dist)
        p._dRoute = p._dRouteMax > 0 and 1 - dist / p._dRouteMax or 0
    end
    -- 沒裝自駕模組：展開鈕停用（HUD updateButtons 每輪會把它設回可按，這裡在它之後）
    if p._dBare then p.collapseButton:setEnable(false) end
    p._dAuto = MDAD.HUD.autoDetour()
    p._dAnimal = MDAD.HUD.animalDodge() ~= 1
    -- V 鍵提示（原版 :291-304、361-368）
    local keys = p._dKeys
    local v, pl = p.vehicle, getSpecificPlayer(p.playerNum)
    if v and pl then
        local tip
        if v:isHotwired() then
            tip = "Tooltip_Dashboard_Hotwired"
        elseif v:isKeysInIgnition() then
            tip = "Tooltip_Dashboard_KeysIgnition"
        elseif pl:getInventory():haveThisKeyId(v:getKeyId()) then
            tip = "Tooltip_Dashboard_PutKeysInIgnition"
        else
            tip = "Tooltip_Dashboard_NoKey"
        end
        if tip ~= keys.key._dTip then keys.key._dTip, keys.key.tooltip = tip, getText(tip) end
        tip = s.trunk == "on" and "Tooltip_Dashboard_TrunkLocked" or "Tooltip_Dashboard_TrunkUnlocked"
        if tip ~= keys.trunk._dTip then keys.trunk._dTip, keys.trunk.tooltip = tip, getText(tip) end
    end
    -- 狀態字／巡航上限／預計剩餘的滑鼠提示（四主題由 HUD placeDetourButton 設；新儀表把 _detourAllowed 關了）
    p.statusTip.tooltip = p._lowFpsTip or p._stopTip or (p._slowCategory and p._speedTip) or nil
    p.capTip.tooltip = p._speedTip
    p.etaTip.tooltip = p._etaTip
    -- D 款：小地圖開關或移動就重排
    if p._dId == "D" then
        local mx, my, mw, mh = p:miniMapRect()
        if mx ~= p._dMx or my ~= p._dMy or mw ~= p._dMw or mh ~= p._dMh then return p:applyLayout() end
    end
    local w, h = p._dW, p._dH
    D.arrange(p)
    if p._dW ~= w or p._dH ~= h then
        p:setWidth(p._dW)
        p:setHeight(p._dH)
        D.reposition(p)
    end
    -- 速度明細的預設停靠點：巡航上限那一塊的中線（HUD buildPinRows 讀 _dPinX）
    local capZone = p.capTip
    p._dPinX = capZone:isVisible() and (capZone.x + capZone.width / 2) or p.width / 2
    if D.isRetro(p._dId) then D.Retro.refresh(p) else D.Modern.refresh(p) end
end

-- 每幀（HUD prerender）。原版儀表被別的 MOD 重新設成可見時，這裡一幀內再藏回去。
function D.draw(p)
    local vd = getPlayerVehicleDashboard(p.playerNum)
    if vd and vd.vehicle and vd:isVisible() then D.sync(p) end
    D.flick(p)
    D.smooth(D.state(p))
    if D.isRetro(p._dId) then return D.Retro.draw(p) end
    return D.Modern.draw(p)
end

function D.overlay(p)
    if D.isRetro(p._dId) then return D.Retro.overlay(p) end
    return D.Modern.overlay(p)
end

-- 受損閃爍：原版 getAlphaFlick（ISVehicleDashboard.lua:156-178）的同一套倒數，作用在 V 鍵燈的 alpha
function D.flick(p)
    local t = p._dFlick
    if not t or t <= 0 then
        p._dFA = 1
        return
    end
    p._dFlick = t - 1
    local a = p._dFlickA
    if p._dFlickUp then
        a = a + 0.2
        if a >= 1 then a, p._dFlickUp = 0.8, false end
    else
        a = a - 0.2
        if a <= 0 then a, p._dFlickUp = 0.2, true end
    end
    p._dFlickA, p._dFA = a, a
end

MDADDash = D
