-- MDAD_HUD.lua 離線行為測試：假 ISUI/PZAPI 驅動 production HUD。
-- 測可見性、250ms getter 節流、按鈕入口、政策鎖、收合持久化、ModOptions、
-- MiniMap v1/v2 設定、telemetry 預設／setter 與零 getter render。

local assertions = 0
local failures = 0

local function check(value, label)
    assertions = assertions + 1
    if value then return end
    failures = failures + 1
    io.stderr:write("FAIL " .. label .. "\n")
end

local function checkEq(actual, expected, label)
    check(actual == expected, label .. " (expected=" .. tostring(expected)
        .. ", actual=" .. tostring(actual) .. ")")
end

local function makeEvent()
    local event = { handlers = {} }
    event.Add = function(fn)
        event.handlers[#event.handlers + 1] = fn
    end
    return event
end

Events = {
    OnEnterVehicle = makeEvent(),
    OnExitVehicle = makeEvent(),
    OnSwitchVehicleSeat = makeEvent(),
    OnCreatePlayer = makeEvent(),
    OnPlayerDeath = makeEvent(),
    OnResolutionChange = makeEvent(),
    OnGameStart = makeEvent(),
    OnGameBoot = makeEvent(),
    OnMainMenuEnter = makeEvent(),
}

local function fire(event, ...)
    for i = 1, #event.handlers do event.handlers[i](...) end
end

local texts = {
    UI_MinidoracatAutoDrive_Start = "START",
    UI_MinidoracatAutoDrive_Stop = "STOP",
    UI_MinidoracatAutoDrive_GearChill = "CHILL",
    UI_MinidoracatAutoDrive_GearStandard = "STANDARD",
    UI_MinidoracatAutoDrive_GearSport = "SPORT",
    UI_MinidoracatAutoDrive_GearInsane = "MAX",
    UI_MinidoracatAutoDrive_HUDStatusArrive = "ARRIVE",
    UI_MinidoracatAutoDrive_HUDStatusYield = "YIELD",
    UI_MinidoracatAutoDrive_HUDStatusYieldResume = "RESUME IN %1 S",
    UI_MinidoracatAutoDrive_HUDStatusUnstick = "UNSTICK",
    UI_MinidoracatAutoDrive_HUDStatusSide = "SIDE",
    UI_MinidoracatAutoDrive_HUDStatusUturn = "Turning in place",
    UI_MinidoracatAutoDrive_HUDStatusUturnSlow = "Tight spot: slow turn", -- 1013c：長度對齊真實英文字串
    -- 1017g 自動掛回三段（長度對齊真實英文字串）
    UI_MinidoracatAutoDrive_HUDStatusRehitchWait = "Awaiting trailer: %1 s",
    UI_MinidoracatAutoDrive_HUDStatusRehitchFound = "Trailer found",
    UI_MinidoracatAutoDrive_HUDStatusRehitchBack = "Backing to trailer",
    UI_MinidoracatAutoDrive_HUDStatusBlocked = "BLOCKED",
    UI_MinidoracatAutoDrive_HUDStatusDodging = "DODGE",
    UI_MinidoracatAutoDrive_HUDStatusBuild = "BUILD",
    UI_MinidoracatAutoDrive_HUDStatusFollow = "FOLLOW",
    -- 0925 降速短原因（長度對齊真實英文字串）
    UI_MinidoracatAutoDrive_HUDStatusSlow_curve = "Corner: slower",
    UI_MinidoracatAutoDrive_HUDStatusSlow_vis = "Look-ahead limit",
    UI_MinidoracatAutoDrive_HUDStatusSlow_road = "Checking road",
    UI_MinidoracatAutoDrive_HUDStatusSlow_dodge = "Dodging: slower",
    UI_MinidoracatAutoDrive_HUDStatusSlow_zombie = "Zombies: slower",
    UI_MinidoracatAutoDrive_HUDStatusSlow_animal = "Waiting: animal",
    UI_MinidoracatAutoDrive_HUDStatusSlow_player = "Waiting: player",
    UI_MinidoracatAutoDrive_HUDStatusSlow_traffic = "Traffic: slower",
    UI_MinidoracatAutoDrive_HUDStatusSlow_return = "Rejoining lane",
    UI_MinidoracatAutoDrive_HUDStatusSlow_tow = "Trailer: slower",
    UI_MinidoracatAutoDrive_HUDStatusSlow_other = "Safety: slower",
    UI_MinidoracatAutoDrive_HUDStatusSlow_plan = "Easing off",
    UI_MinidoracatAutoDrive_HUDSpeedTip = "%1|%2|%3|%4|%5|%6|%7|%8",
    UI_MinidoracatAutoDrive_HUDSpeedVehicleReal = "%1~%2",
    UI_MinidoracatAutoDrive_HUDSpeedServerNone = "NOLIMIT",
    UI_MinidoracatAutoDrive_HUDSpeedGearMax = "GEARMAX",
    UI_MinidoracatAutoDrive_HUDSpeedFactorValue = "%1/%2",
    UI_MinidoracatAutoDrive_HUDSpeedColCaps = "CAPS",
    UI_MinidoracatAutoDrive_SectionDrive = "AD: Driving",
    UI_MinidoracatAutoDrive_SectionVoice = "AD: Voice & pauses",
    UI_MinidoracatAutoDrive_SectionDisplay = "AD: Display",
    UI_MinidoracatAutoDrive_SectionDiag = "AD: Diagnostics",
    UI_MinidoracatAutoDrive_HUDSpeedColLive = "LIVE",
    UI_MinidoracatAutoDrive_HUDSpeedRowVehicle = "VEHICLE",
    UI_MinidoracatAutoDrive_HUDSpeedRowServer = "SERVER",
    UI_MinidoracatAutoDrive_HUDSpeedRowSandbox = "SANDBOX",
    UI_MinidoracatAutoDrive_HUDSpeedRowGear = "GEAR",
    UI_MinidoracatAutoDrive_HUDSpeedRowCurve = "CORNER LIMIT",
    UI_MinidoracatAutoDrive_HUDSpeedRowVis = "VIS LIMIT",
    UI_MinidoracatAutoDrive_HUDSpeedRowFactor = "FACTOR LIMIT",
    UI_MinidoracatAutoDrive_HUDSpeedRowTarget = "TARGET",
    UI_MinidoracatAutoDrive_HUDSpeedRowWhy = "WHY",
    UI_MinidoracatAutoDrive_HUDSpeedLegend = "GREEN HEADROOM, RED/AMBER HOLDING",
    UI_MinidoracatAutoDrive_HUDSpeed = "SPEED",
    UI_MinidoracatAutoDrive_SlowWhy_curve = "CURVE",
    UI_MinidoracatAutoDrive_SlowWhy_none = "NONE",
    UI_MinidoracatAutoDrive_SlowWhy_vehicle = "VEHICLE",
    UI_MinidoracatAutoDrive_SlowWhy_idle = "IDLE",
    UI_MinidoracatAutoDrive_HUDStatusReady = "READY",
    UI_MinidoracatAutoDrive_HUDStatusEngineOff = "ENGINE OFF",
    UI_MinidoracatAutoDrive_HUDStatusNoRoute = "NO ROUTE",
    UI_MinidoracatAutoDrive_HUDStatusNoGPS = "NO GPS",
    UI_MinidoracatAutoDrive_HUDStatusNoNav = "NO NAV",
    UI_MinidoracatAutoDrive_HUDStatusNotReady = "NOT READY",
    UI_MinidoracatAutoDrive_HUDSpeedUnit = "km/h",
    UI_MinidoracatAutoDrive_HUDSpeedUnitMph = "mph",
    UI_MinidoracatAutoDrive_HUDCruiseCap = "CRUISE LIMIT",
    UI_MinidoracatAutoDrive_HUDGear = "MODE",
    UI_MinidoracatAutoDrive_HUDEnergy = "BAT %1%% FUEL %2%%",
    UI_MinidoracatAutoDrive_HUDDriveTime = "DRIVE TIME",
    UI_MinidoracatAutoDrive_HUDEta = "TIME LEFT",
    UI_MinidoracatAutoDrive_HUDEtaMinutes = "~%1 min",
    UI_MinidoracatAutoDrive_HUDEtaUnder = "< 1 min",
    UI_MinidoracatAutoDrive_HUDEtaTipKm = "%1 km to go",
    UI_MinidoracatAutoDrive_HUDEtaTipM = "%1 m to go",
    UI_MinidoracatAutoDrive_HUDEtaTipMi = "%1 mi to go",
    UI_MinidoracatAutoDrive_HUDEtaTipFt = "%1 ft to go",
    UI_MinidoracatAutoDrive_HUDZombie = "Z",
    UI_MinidoracatAutoDrive_HUDCorpse = "C",
    UI_MinidoracatAutoDrive_HUDOn = "ON",
    UI_MinidoracatAutoDrive_HUDOff = "OFF",
    UI_MinidoracatAutoDrive_HUDForcedOn = "LOCK ON",
    UI_MinidoracatAutoDrive_HUDForcedOff = "LOCK OFF",
    UI_MinidoracatAutoDrive_HUDPolicyToggle = "TOGGLE",
    UI_MinidoracatAutoDrive_HUDTipHead = "%1: %2",
    UI_MinidoracatAutoDrive_HUDZombieName = "ZSLOW",
    UI_MinidoracatAutoDrive_HUDCorpseName = "CSLOW",
    UI_MinidoracatAutoDrive_HUDSlowOnlyNote = "SLOW ONLY, %1 %2",
    UI_MinidoracatAutoDrive_ZombieDodge = "DODGE",
    UI_MinidoracatAutoDrive_HUDWingsFallbackToast = "WINGS FALLBACK",
    UI_MinidoracatAutoDrive_HUDPolicyLocked = "LOCKED",
    UI_MinidoracatAutoDrive_HUDPolicyLockedOn = "LOCKED ON NOTE",
    UI_MinidoracatAutoDrive_HUDPolicyLockedOff = "LOCKED OFF SAFETY",
    UI_MinidoracatAutoDrive_HUDZombieTipOn = "Z DETECT %1-%2 BAND %3\nZ CAPS %4/%5/%6\nZ NON-OBSTACLE",
    UI_MinidoracatAutoDrive_HUDZombieTipOff = "Z DETECT %1-%2 BAND %3\nZ CAP OFF\nOTHER SAFETY",
    UI_MinidoracatAutoDrive_HUDCorpseTipOn = "C DETECT %1-%2 BAND %3\nC CAP %4\nC NON-OBSTACLE",
    UI_MinidoracatAutoDrive_HUDCorpseTipOff = "C DETECT %1-%2 BAND %3\nC CAP OFF\nOTHER SAFETY",
    UI_MinidoracatAutoDrive_HUDCollapse = "COLLAPSE",
    UI_MinidoracatAutoDrive_HUDExpand = "EXPAND",
    UI_MinidoracatAutoDrive_HUDStyleButton = "STYLE",
    UI_MinidoracatAutoDrive_HUDHideButton = "HIDE",
    UI_MinidoracatAutoDrive_HUDShowButton = "SHOW",
    UI_MinidoracatAutoDrive_HUDVoice = "VOICE",
    UI_MinidoracatAutoDrive_HUDTheme = "THEME",
    UI_MinidoracatAutoDrive_HUDDetourButton = "REROUTE",
    UI_MinidoracatAutoDrive_HUDDetourTip = "REROUTE TIP",
    UI_MinidoracatAutoDrive_HUDAuto = "AUTO",
    UI_MinidoracatAutoDrive_HUDAutoTip = "AUTO TIP",
    UI_MinidoracatAutoDrive_HUDAnimal = "ANIMAL",
    UI_MinidoracatAutoDrive_HUDAnimalTip = "ANIMAL TIP %1",
    UI_MinidoracatAutoDrive_AnimalDodgeOff = "LV OFF",
    UI_MinidoracatAutoDrive_AnimalDodgeLarge = "LV LARGE",
    UI_MinidoracatAutoDrive_AnimalDodgeAll = "LV ALL",
    UI_MinidoracatAutoDrive_HUDStatusBlocked = "HOLDING",
    UI_MinidoracatAutoDrive_HUDThemeMetal = "METAL",
    UI_MinidoracatAutoDrive_HUDThemeMinimal = "GLASS",
    UI_MinidoracatAutoDrive_HUDThemeFamily = "FAMILY",
    UI_MinidoracatAutoDrive_EngineOff = "ENGINE REASON",
    UI_MinidoracatAutoDrive_TelemetryNoFile = "NO LOG",
    -- 多停靠點行程（addon-api §6）：Driver 回傳的原因鍵、HUD 短標籤與行程文案
    UI_MinidoracatAutoDrive_TripBusy = "ANOTHER CONTROLLER HAS THIS LEG",
    UI_MinidoracatAutoDrive_TripState = "TRIP STATE CANNOT DRIVE",
    UI_MinidoracatAutoDrive_TripStale = "TRIP CHANGED, START AGAIN",
    UI_MinidoracatAutoDrive_TripNotStopped = "STOP THE CAR FIRST",
    UI_MinidoracatAutoDrive_TripRoadEnd = "ROAD ENDS, WALK THE REST",
    UI_MinidoracatAutoDrive_TripLost = "TRIP CONTROL ENDED",
    UI_MinidoracatAutoDrive_HUDStatusTripBusy = "TAKEN OVER",
    UI_MinidoracatAutoDrive_HUDStatusTripState = "TRIP NOT READY",
    UI_MinidoracatAutoDrive_HUDStatusTripStale = "TRIP CHANGED",
    UI_MinidoracatAutoDrive_HUDStatusTripNotStopped = "STOP FIRST",
    UI_MinidoracatAutoDrive_HUDStatusTripRoadEnd = "ROAD END",
    UI_MinidoracatAutoDrive_HUDStatusTripLost = "CONTROL RETURNED",
    UI_MinidoracatAutoDrive_HUDTripStart = "TRIP START",
    UI_MinidoracatAutoDrive_HUDTripResume = "TRIP RESUME",
    UI_MinidoracatAutoDrive_HUDTripManual = "WALK THERE",
    UI_MinidoracatAutoDrive_HUDTripAt = "PT %1, %2",
    UI_MinidoracatAutoDrive_HUDTripTip = "TRIP %1 OF %2: %3",
    UI_MinidoracatAutoDrive_HUDTripPhaseDraft = "PHASE DRAFT",
    UI_MinidoracatAutoDrive_HUDTripPhaseNavigating = "PHASE NAV",
    UI_MinidoracatAutoDrive_HUDTripPhaseApproach = "PHASE APPROACH",
    UI_MinidoracatAutoDrive_HUDTripPhaseWaiting = "PHASE WAITING",
    UI_MinidoracatAutoDrive_HUDTripPhasePaused = "PHASE PAUSED",
    UI_MinidoracatAutoDrive_HUDTripPhaseCompleted = "TRIP DONE",
    UI_MinidoracatAutoDrive_FsdArrived = "ARRIVED %1",
    -- 接續模式（v7 快照 schemaVersion 2）：藥丸短字、選單兩項、拒絕原因與階段字
    UI_MinidoracatAutoDrive_HUDTripContinue = "TRIP CONTINUE",
    UI_MinidoracatAutoDrive_HUDCancelPrep = "CANCEL PREP",
    UI_MinidoracatAutoDrive_HUDActionStart = "Start",
    UI_MinidoracatAutoDrive_HUDActionStop = "Stop",
    UI_MinidoracatAutoDrive_HUDActionContinue = "Continue",
    UI_MinidoracatAutoDrive_HUDActionCancel = "Cancel",
    UI_MinidoracatAutoDrive_HUDActionWalk = "Walk",
    UI_MinidoracatAutoDrive_HUDContAuto = "CONT AUTO",
    UI_MinidoracatAutoDrive_HUDContStep = "CONT STEP",
    UI_MinidoracatAutoDrive_HUDContMenuAuto = "MENU AUTO",
    UI_MinidoracatAutoDrive_HUDContMenuStep = "MENU STEP",
    UI_MinidoracatAutoDrive_HUDContTip = "CONT TIP",
    UI_MinidoracatAutoDrive_HUDContFailed = "CONT FAILED SENTENCE",
    UI_MinidoracatAutoDrive_HUDStatusContFailed = "MODE UNCHANGED",
    UI_MinidoracatAutoDrive_HUDStatusTripWaiting = "STOPPED OVER",
    UI_MinidoracatAutoDrive_HUDStatusTripDone = "TRIP COMPLETE",
    UI_MinidoracatAutoDrive_HUDTripDriving = "DRIVE TO %1 THEN %2",
    UI_MinidoracatAutoDrive_HUDTripDrivingLast = "DRIVE TO %1 LAST",
    UI_MinidoracatAutoDrive_HUDTripPrep = "PREP %1",
    UI_MinidoracatAutoDrive_HUDTripTargets = "%1 -> %2",
    UI_MinidoracatAutoDrive_HUDTripHoldShort = "(WAIT)",
    UI_MinidoracatAutoDrive_HUDTripWalkTo = "WALK TO %1",
    UI_MinidoracatAutoDrive_HUDTripStopover = "AT %1 NEXT %2",
    UI_MinidoracatAutoDrive_HUDTripStopoverEnd = "AT %1 DONE",
    UI_MinidoracatAutoDrive_HUDTripHold = "(HOLD)",
    UI_MinidoracatAutoDrive_HUDStatusTripSkipped = "STOP SKIPPED",
    UI_MinidoracatAutoDrive_HUDStatusTripUnavailable = "CONTINUATION BLOCKED",
    UI_MinidoracatAutoDrive_TripUnavailable = "CANNOT CONTINUE SENTENCE",
    UI_MinidoracatAutoDrive_TripNoRoad = "NO ROUTE SENTENCE",
    UI_MinidoracatAutoDrive_HUDTripSkipped = "SKIPPED %1 NEXT %2",
    UI_MinidoracatAutoDrive_HUDTripSkippedEnd = "SKIPPED %1 DONE",
    UI_MinidoracatAutoDrive_DashRpmUnit = "r/min", -- 和舊的寫死 " rpm" 不同，退回寫死會被 (dash-v-read) 抓到
}

local getTextCalls = 0
function getText(key, ...)
    getTextCalls = getTextCalls + 1
    local value = texts[key] or key
    local n = select("#", ...)
    for i = 1, n do
        -- 引擎用 String.formatted 帶入參數（Translator.java:530），參數裡的 % 照字面
        value = value:gsub("%%" .. i, (tostring(select(i, ...)):gsub("%%", "%%%%")))
    end
    return value:gsub("%%%%", "%%")
end

UIFont = { Small = "small", Medium = "medium" }
local measureCalls = 0
local textManager = {
    MeasureStringX = function(_, font, text)
        measureCalls = measureCalls + 1
        return #text * (font == UIFont.Medium and 9 or 7)
    end,
    getFontHeight = function(_, font)
        return font == UIFont.Medium and 18 or 14
    end,
}
function getTextManager() return textManager end

ISPanel = {}
function ISPanel:derive(name)
    local class = { Type = name }
    class.__index = class
    setmetatable(class, { __index = self })
    return class
end
function ISPanel.new(class, x, y, w, h)
    local o = { x = x, y = y, width = w, height = h, children = {}, visible = true }
    setmetatable(o, class)
    return o
end
function ISPanel:initialise() end
function ISPanel:instantiate()
    if self.javaObject then return end
    -- UIElement.DrawText(font, text, x, y, zoom, …)（側翼縮小字走這支）：記下來給 (wings-zoom) 斷言
    local owner = self
    self.javaObject = { DrawText = function(_, font, text, x, y, zoom)
        owner.zoomDraws = owner.zoomDraws or {}
        owner.zoomDraws[#owner.zoomDraws + 1] = { text = text, x = x, y = y, zoom = zoom }
    end }
    if self.createChildren then self:createChildren() end
end
function ISPanel:addChild(child)
    self.children[#self.children + 1] = child
    child.parent = self
end
function ISPanel:setVisible(value) self.visible = value == true end
function ISPanel:isVisible() return self.visible end
function ISPanel:setAlwaysOnTop(value) self.alwaysOnTopSet = value == true end
function ISPanel:addToUIManager() self.added = true end
function ISPanel:removeFromUIManager() self.added = false end
function ISPanel:bringToTop() self.bringToTopCalls = (self.bringToTopCalls or 0) + 1 end
function ISPanel:setX(value) self.x = value end
function ISPanel:setY(value) self.y = value end
function ISPanel:setWidth(value) self.width = value end
function ISPanel:setHeight(value) self.height = value end
function ISPanel:getHeight() return self.height end
function ISPanel:getAbsoluteX() return self.x end
function ISPanel:getAbsoluteY() return self.y end
function ISPanel:getXScroll() return 0 end
function ISPanel:getX() return self.x end
function ISPanel:getY() return self.y end
function ISPanel:onMouseUp() self.moving = false end
function ISPanel:onMouseUpOutside() self.moving = false end
-- ISPanel.lua:49-50：moveWithMouse=false 時回 isWantMouseEvents()（HUD 面板＝false，按下穿透到世界）
function ISPanel:onMouseDown() return false end
function ISPanel:getYScroll() return 0 end
function ISPanel:setCapture(value) self.captured = value == true end
function ISPanel:getMouseX() return self.mouseX or 0 end
function ISPanel:drawRect(x, y, w, h, a, r, g, b)
    self.rects = (self.rects or 0) + 1
    if not self.firstRect then
        self.firstRect = { x = x, y = y, w = w, h = h, a = a, r = r, g = g, b = b }
    end
end
function ISPanel:drawRectBorder() self.borders = (self.borders or 0) + 1 end
function ISPanel:drawText() self.textDraws = (self.textDraws or 0) + 1 end
-- 原版 ISUIElement.drawText（ISUIElement.lua:1293）：HUD.zoomText 沒縮放時轉回它；這裡轉給實例所屬類別的 drawText
ISUIElement = { drawText = function(self, ...) return getmetatable(self).__index.drawText(self, ...) end }

ISButton = {}
ISButton.__index = ISButton
function ISButton:new(x, y, w, h, title, target, onclick)
    return setmetatable({
        x = x, y = y, width = w, height = h, title = title,
        target = target, onclick = onclick, visible = true, enable = true,
        backgroundColor = { r = 0, g = 0, b = 0, a = 1 },
        backgroundColorMouseOver = { r = 0.3, g = 0.3, b = 0.3, a = 1 },
        borderColor = { r = 0.7, g = 0.7, b = 0.7, a = 1 },
        textColor = { r = 1, g = 1, b = 1, a = 1 },
        textureColor = { r = 1, g = 1, b = 1, a = 1 },
    }, self)
end
function ISButton:initialise() end
function ISButton:setX(value) self.x = value end
function ISButton:setY(value) self.y = value end
function ISButton:setWidth(value) self.width = value end
function ISButton:setHeight(value) self.height = value end
function ISButton:setVisible(value) self.visible = value == true end
function ISButton:drawRectBorder() end
function ISButton:drawTextureScaled() end
-- ISUIElement:isVisible（ISUIElement.lua）——ISButton 繼承同一個讀取面
function ISButton:isVisible() return self.visible end
-- ISButton.lua:179-190：image／forceImageSize；render 以 textureColor 染色（:222-226）
function ISButton:setImage(image) self.image = image end
function ISButton:forceImageSize(w, h) self.forcedWidthImage, self.forcedHeightImage = w, h end
function ISButton:setBackgroundRGBA(r, g, b, a)
    self.backgroundColor.r, self.backgroundColor.g = r, g
    self.backgroundColor.b, self.backgroundColor.a = b, a
end
function ISButton:setBorderRGBA(r, g, b, a)
    self.borderColor.r, self.borderColor.g = r, g
    self.borderColor.b, self.borderColor.a = b, a
end
function ISButton:setTextureRGBA(r, g, b, a)
    self.textureColor.r, self.textureColor.g = r, g
    self.textureColor.b, self.textureColor.a = b, a
end
function ISButton:setEnable(value)
    self.enable = value == true
    if not self.borderColorEnabled then
        self.borderColorEnabled = {
            r = self.borderColor.r, g = self.borderColor.g,
            b = self.borderColor.b, a = self.borderColor.a,
        }
        self.backgroundColorEnabled = {
            r = self.backgroundColor.r, g = self.backgroundColor.g,
            b = self.backgroundColor.b, a = self.backgroundColor.a,
        }
    end
    if self.enable then
        local bc, bg = self.borderColorEnabled, self.backgroundColorEnabled
        self:setTextureRGBA(1, 1, 1, 1)
        self:setBorderRGBA(bc.r, bc.g, bc.b, bc.a)
        self:setBackgroundRGBA(bg.r, bg.g, bg.b, bg.a)
    else
        self:setTextureRGBA(0.3, 0.3, 0.3, 1)
        self:setBorderRGBA(0.7, 0.1, 0.1, 0.7)
        self:setBackgroundRGBA(0, 0, 0, 1)
    end
end
function ISButton:setTitle(value) self.title = value end
function ISButton:getParent() return self.parent end
function ISButton:detachFromParent()
    if self.parent then self.parent:removeChild(self) end
end
-- ISBaseObject:derive 的等價（ISButton = ISPanel:derive，ISButton.lua:3）：接續模式
-- 藥丸是 ISButton 的子類，底色／命中沿用原版，glyph 與短字自己畫。
function ISButton:derive(name)
    local class = { Type = name }
    class.__index = class
    setmetatable(class, { __index = self })
    return class
end
-- ISButton:prerender 畫底色／邊框（ISButton.lua:111-140）、render 畫圖與標題（:196-240）
function ISButton:prerender() self.prerenders = (self.prerenders or 0) + 1 end
function ISButton:render() self.renders = (self.renders or 0) + 1 end
function ISButton:drawRect(x, y, w, h, a, r, g, b)
    self.rects = self.rects or {}
    self.rects[#self.rects + 1] = { x = x, y = y, w = w, h = h, a = a, r = r, g = g, b = b }
end
function ISButton:drawText(text, x, y)
    self.texts = self.texts or {}
    self.texts[#self.texts + 1] = { text = text, x = x, y = y }
end

-- 原版 ISButton:onMouseUp 走 self.onclick(self.target, self, ...)（ISButton.lua:47-48）。
local function click(button)
    button.onclick(button.target, button)
end

-- 原版右鍵選單樁：get 取玩家單例並清空（ISContextMenu.lua:1166-1196）；點擊走
-- option.onSelect(option.target, option.param1…)（:66-70），notAvailable／isDisabled 會被擋下（:66）。
ISContextMenu = {}
ISContextMenu.get = function(player, x, y)
    local menu = { player = player, x = x, y = y, options = {}, visible = true }
    function menu:getIsVisible() return self.visible end
    function menu:addOption(name, target, onSelect, param1, param2)
        local option = { name = name, target = target, onSelect = onSelect, param1 = param1, param2 = param2 }
        self.options[#self.options + 1] = option
        return option
    end
    function menu:pick(name)
        for i = 1, #self.options do
            local option = self.options[i]
            if option.name == name then
                if option.notAvailable or option.isDisabled then return false end
                option.onSelect(option.target, option.param1, option.param2)
                return true
            end
        end
        return false
    end
    ISContextMenu.lastMenu = menu
    return menu
end

local optionSets = {}
local function newOptions(id)
    -- order：ESC 頁由上到下的列（"#"＋小標題鍵、"-"＝分隔線、其餘＝option id），(esc-titles) 用
    local options = { id = id, dict = {}, order = {} }
    function options:addDescription() end
    function options:addTitle(name) self.order[#self.order + 1] = "#" .. name end
    function options:addSeparator() self.order[#self.order + 1] = "-" end
    function options:addComboBox(optionId)
        self.order[#self.order + 1] = optionId
        local option = { selected = 1, items = {} }
        function option:addItem(name, selected)
            self.items[#self.items + 1] = name
            if selected then self.selected = #self.items; self.default = #self.items end
        end
        function option:getValue() return self.selected end
        function option:setValue(value) self.selected = value end
        self.dict[optionId] = option
        return option
    end
    function options:addTickBox(optionId, _, default)
        self.order[#self.order + 1] = optionId
        local option = { value = default == true, default = default == true }
        function option:getValue() return self.value end
        function option:setValue(value) self.value = value == true end
        self.dict[optionId] = option
        return option
    end
    -- PZAPI/ModOptions.lua:206-215：slider option 只有 value（數字）
    function options:addSlider(optionId, _, min, max, step, default)
        self.order[#self.order + 1] = optionId
        local option = { value = default, default = default, min = min, max = max, step = step }
        function option:getValue() return self.value end
        function option:setValue(value) self.value = value end
        self.dict[optionId] = option
        return option
    end
    -- PZAPI/ModOptions.lua:230-245：button option 只記 onclick；MainOptions.lua:2979
    -- 以 setOnClick(onclick, args) 接線，點擊呼叫 onclick(target, button)。
    function options:addButton(optionId, name, tooltip, onclick)
        self.order[#self.order + 1] = optionId
        local option = { type = "button", name = name, tooltip = tooltip, onclick = onclick }
        self.dict[optionId] = option
        return option
    end
    function options:getOption(optionId) return self.dict[optionId] end
    optionSets[id] = options
    return options
end
PZAPI = { ModOptions = {} }
function PZAPI.ModOptions:create(id) return newOptions(id) end
local optionSaveCalls = 0
function PZAPI.ModOptions:save() optionSaveCalls = optionSaveCalls + 1 end

-- MDAD_Voice 樁：只記錄呼叫，HUD 的語音回饋契約（開啟時試播 start、拉桿放開試播 arrive）靠它驗
local voiceCalls = {}
MDAD_VOICE_STUB = { play = function(event, pn) voiceCalls[#voiceCalls + 1] = event .. "@" .. tostring(pn); return true end,
    PACKS = { "zh", "en", "ja" }, ACTORS = { "stacy", "yui", "classic" } }

local nowMs = 1000
function getTimestampMs() return nowMs end
function isServer() return false end
function isClient() return false end
function getDebug() return false end
function instanceof(object, name) return object and object._class == name end
local activePlayers = 1
local viewportWidth = 1920
function getNumActivePlayers() return activePlayers end
function getPlayerScreenLeft(playerNum) return playerNum == 1 and viewportWidth or 0 end
function getPlayerScreenTop() return 0 end
function getPlayerScreenWidth() return viewportWidth end
function getPlayerScreenHeight() return 1080 end
-- 原版儀表在玩家畫面水平置中（1920 寬＝704、2560 寬＝1024；分割畫面第二位玩家在他自己那半邊）。
-- x 沒明確賦值時跟著 viewportWidth 算；情境要釘位置就直接賦值，還原用 dash.x = nil。
local function newDashboard(pn)
    local dash = setmetatable({
        width = 512, height = 110, y = 970, visible = true, inManager = true,
        vehicle = true, children = {},
        backgroundTex = {
            getWidth = function() return 512 end,
            getHeight = function() return 110 end,
        },
    }, { __index = function(self, key)
        if key ~= "x" then return nil end
        return getPlayerScreenLeft(pn) + math.floor((getPlayerScreenWidth(pn) - rawget(self, "width")) / 2)
    end })
    function dash:getWidth() return self.width end
    function dash:getHeight() return self.height end
    function dash:getX() return self.x end
    function dash:getY() return self.y end
    function dash:isReallyVisible() return self.visible and self.inManager end
    function dash:addChild(child)
        if child.parent and child.parent ~= self then child:detachFromParent() end
        self.children[#self.children + 1] = child
        child.parent = self
    end
    function dash:removeChild(child)
        for i = #self.children, 1, -1 do
            if self.children[i] == child then table.remove(self.children, i) end
        end
        -- 忠實模擬 vanilla ISUIElement.removeChild：Java parent/陣列清掉，
        -- Lua child.parent 不清；production destroyPanel 必須自行歸 nil。
    end
    return dash
end
local dashboards = { [0] = newDashboard(0), [1] = newDashboard(1) }
function getPlayerVehicleDashboard(playerNum) return dashboards[playerNum] end
-- 原版 getPlayerMiniMap（ISPlayerData.lua）；預設沒有小地圖，側掛避開小地圖的情境自己放。
TestMiniMaps = {}
function getPlayerMiniMap(playerNum) return TestMiniMaps[playerNum] end
-- 原版 getPlayerData（ISPlayerData.lua:3）；預設沒有左側欄，新儀表避開側欄的情境自己放 equipped。
TestPlayerData = {}
function getPlayerData(playerNum) return TestPlayerData[playerNum] end
local escapeVisible = false
MainScreen = { instance = {
    inGame = true,
    isReallyVisible = function() return escapeVisible end,
} }
-- MainOptions 可在 ESC 關閉後仍留 visible=true；HUD 不得因此永久隱藏。
MainOptions = { instance = { isReallyVisible = function() return true end } }
ISUIHandler = { allUIVisible = true }

local getters = { speed = 0, battery = 0, fuel = 0 }
local vehicle = {
    _module = true,
    _speed = 47.4,
    _battery = 0.78,
    _fuel = 46.2,
}
function vehicle:isDriver(playerObj) return playerObj._vehicle == self end
function vehicle:getCurrentSpeedKmHour() getters.speed = getters.speed + 1; return self._speed end
function vehicle:getBatteryCharge() getters.battery = getters.battery + 1; return self._battery end
function vehicle:getRemainingFuelPercentage() getters.fuel = getters.fuel + 1; return self._fuel end
function vehicle:getMaxSpeed() return 120 end

local player = { _class = "IsoPlayer", _vehicle = vehicle, _md = {} }
function player:isLocalPlayer() return true end
function player:isDead() return false end
function player:getVehicle() return self._vehicle end
function player:getPlayerNum() return 0 end
function player:getModData() return self._md end
local player2 = { _class = "IsoPlayer", _vehicle = vehicle, _md = {} }
setmetatable(player2, { __index = player })
function player2:getPlayerNum() return 1 end
local players = { [0] = player, [1] = player2 }
function getSpecificPlayer(playerNum) return players[playerNum] end

local sandbox = { NeedItemForAutoDrive = true }
local policies = { ZombieAreaSlowdown = 2, CorpseSlowdown = 2 }
local state = {
    active = true,
    token = "follow",
    gear = 2,
    cap = 50,        -- session 快取回報的巡航上限（hudState 路徑）
    idleCap = 30,    -- 停用態由 Drive.effectiveCap 重算的上限；兩者刻意不同值
    zombie = true,
    corpse = true,
    prefs = { zombie = true, corpse = true },
    startReason = nil,
}
MDAD = {
    MOD_ID = "MinidoracatAutoDriveFor42",
    POLICY_FORCE_ON = 1,
    POLICY_PLAYER = 2,
    POLICY_FORCE_OFF = 3,
}
MDAD.Voice = MDAD_VOICE_STUB
function MDAD.sandbox(name, default)
    local value = sandbox[name]
    if value == nil then return default end
    return value
end
function MDAD.policy3(name) return policies[name] or MDAD.POLICY_PLAYER end
function MDAD.isAutoInstalled(v) return v._module == true end
MDAD.Drive = {}
-- 同 MDAD_Driver.lua haloGood／haloBad：翻譯後經 HaloTextHelper（Toast 另有測試）
function MDAD.Drive.haloGood(p, key) HaloTextHelper.addGoodText(p, getText(key)) end
function MDAD.Drive.haloBad(p, key) HaloTextHelper.addBadText(p, getText(key)) end
function MDAD.Drive.hudState()
    -- 0908c 契約：第 7 值＝本趟／末趟現實秒數（nil＝尚無紀錄）。停用態前 6 值維持
    -- nil（inactive），第 7 值仍回報凍結的末趟秒數。
    if not state.active then
        return nil, nil, nil, nil, nil, nil, state.elapsed
    end
    return state.token, state.gear, state.cap, state.zombie, state.corpse,
        state.resumeIn, state.elapsed, state.legReportWhy
end
function MDAD.Drive.hudStartReason() return state.startReason end
function MDAD.Drive.hudStopReason() return state.stopKey, state.stopAgoMs end
function MDAD.Drive.etaSeconds() return state.eta, state.etaDist, state.etaGoal, state.targetGoal end
function MDAD.Drive.slowdownInfo() return 2, 48, 3, 25, 15, 10, 20 end
function MDAD.Drive.effectiveCap() return state.idleCap end
function MDAD.Drive.getGear() return state.gear end
function MDAD.Drive.setGear(_, gear) state.gear = gear; return true end
function MDAD.Drive.cycleGear()
    state.gear = state.gear % 4 + 1
    return state.gear
end
function MDAD.Drive.getSlowPref(_, kind) return state.prefs[kind] end
function MDAD.Drive.setSlowPref(_, kind, value)
    state.prefs[kind] = value == true
    if kind == "zombie" then state.zombie = value == true else state.corpse = value == true end
    return true
end
function MDAD.Drive.toggle()
    state.active = not state.active
end
local detourCalls = 0
local detourResult = true
function MDAD.Drive.requestDetour(pn)
    detourCalls = detourCalls + 1
    if detourResult then state.token = "follow" end
    return detourResult, detourResult and nil or "through"
end

local trajectoryClearCalls = 0
local trajectoryWidthSet = nil
MDADOverlay = {
    clearTrail = function() trajectoryClearCalls = trajectoryClearCalls + 1 end,
    setTrajectoryWidth = function(value) trajectoryWidthSet = value; return true end,
}
-- 1212 H4：四個分類各一個 owner；mm(kind, id) 跨分類以 option id 找 tick／combo／slider／action
local miniMapSections = {}
local miniMapRegisterCalls = 0
MinidoracatMiniMapAPI = {
    settingsApiVersion = 1,
    registerSettingsSection = function(owner, spec)
        miniMapRegisterCalls = miniMapRegisterCalls + 1
        miniMapSections[owner] = spec
        return true
    end,
}
local function mm(kind, id)
    for _, spec in pairs(miniMapSections) do
        for _, item in ipairs(spec[kind] or {}) do
            if item.label == "UI_MinidoracatAutoDrive_" .. id then return item end
        end
    end
end

local realRequire = require
local source = "MOD/MinidoracatAutoDriveFor42/Contents/mods/MinidoracatAutoDriveFor42/42/media/lua/client/MDAD_HUD.lua"
-- 測試環境沒有引擎的 ISUI 檔案，重新執行 HUD chunk 時要把 require 吃掉。
local function loadHUD()
    require = function() return true end
    dofile(source)
    require = realRequire
end
dofile("MOD/MinidoracatAutoDriveFor42/Contents/mods/MinidoracatAutoDriveFor42/42/media/lua/shared/MDAD_Dynamics.lua")
dofile("MOD/MinidoracatAutoDriveFor42/Contents/mods/MinidoracatAutoDriveFor42/42/media/lua/shared/MDAD_Storage.lua")
loadHUD()

check(type(MDAD.HUD) == "table", "HUD facade published")
check(type(MDAD.HUD.Panel) == "table", "HUD panel class published")
fire(Events.OnGameStart)
local panel = MDAD.HUD.ensure(0)
check(panel.added, "panel added to UIManager")
check(panel.alwaysOnTopSet ~= true,
    "HUD stays on the dashboard's normal UIManager layer so later settings/modal windows cover it")
checkEq(panel.bringToTopCalls or 0, 0,
    "HUD root never requests bringToTop; settings/modal ordering remains authoritative")
check(panel.visible, "eligible local driver sees HUD")
checkEq(panel._style, 1, "default theme is metal")
checkEq(panel._layout, 1, "default layout is full")
check(panel.width >= 510 and panel.height >= 78, "full panel base dimensions")
checkEq(panel._statusText, "FOLLOW", "active status token translated")
checkEq(panel._speedText, "47", "speed rounded")
checkEq(panel._capText, "50", "effective cruise cap shown")
checkEq(panel._energyText, "BAT 78% FUEL 46%", "battery and fuel formatted")
-- (tip-head) 首行「名稱：開／關」；(tip-dodge-note) 第 2 行說明這顆只管減速、閃避是 ZombieDodge 並帶它目前的值
checkEq(panel.zombieButton.tooltip,
    "ZSLOW: ON\nSLOW ONLY, DODGE ON\nZ DETECT 2-48 BAND 3\nZ CAPS 25/15/10\nZ NON-OBSTACLE\nTOGGLE",
    "(tip-head) (tip-dodge-note) zombie tooltip: name/value head, slow-only note, range, density caps, player scope")
checkEq(panel.corpseButton.tooltip,
    "CSLOW: ON\nSLOW ONLY, DODGE ON\nC DETECT 2-48 BAND 3\nC CAP 20\nC NON-OBSTACLE\nTOGGLE",
    "(tip-head) (tip-dodge-note) corpse tooltip: name/value head, slow-only note, range, one-body cap, player scope")
do
    local dodge = optionSets.MinidoracatAutoDrive:getOption("ZombieDodge")
    local was = dodge:getValue()
    dodge:setValue(not was)
    panel:refresh(nowMs)
    local want = "SLOW ONLY, DODGE " .. (was and "OFF" or "ON")
    check(panel.zombieButton.tooltip:find(want, 1, true) and panel.corpseButton.tooltip:find(want, 1, true),
        "(tip-dodge-note) the slow-only note follows the live ZombieDodge value on both pills")
    dodge:setValue(was)
    panel:refresh(nowMs)
    check(panel.voiceButton.tooltip:find("^VOICE: ") and panel.speedButton.tooltip:find("^SPEED: ")
        and panel.autoButton.tooltip:find("^AUTO: ON\n") and not panel.animalButton.tooltip:find("^ANIMAL: "),
        "(tip-head) voice / speed / auto tooltips open with their name and value; animal keeps its own format")
    checkEq(panel.volumeSlider.tooltip, "UI_MinidoracatAutoDrive_VoiceVolume: " .. panel.volumeSlider.valueText
        .. "%\nUI_MinidoracatAutoDrive_VoiceVolume_tooltip",
        "(slider-tip) volume slider tooltip reads its name and current percentage, then the option help")
end
do
    local originalInfo = MDAD.Drive.slowdownInfo
    local ahead = 63.999999999
    MDAD.Drive.slowdownInfo = function() return 2, ahead, 3, 25, 15, 10, 20 end
    panel:refresh(nowMs)
    checkEq(panel.zombieButton.tooltip:match("DETECT (%S+)"), "2-63",
        "zombie range uses whole metres without overstating completed coverage")
    checkEq(panel.corpseButton.tooltip:match("DETECT (%S+)"), "2-63",
        "corpse range does not expose fractional scan arithmetic")
    ahead = 64.25
    panel:refresh(nowMs)
    checkEq(panel.zombieButton.tooltip:match("DETECT (%S+)"), "2-64",
        "zombie range still follows updated effective sensing distance")
    checkEq(panel.corpseButton.tooltip:match("DETECT (%S+)"), "2-64",
        "corpse range refreshes at the same metre boundary")
    MDAD.Drive.slowdownInfo = originalInfo
    panel:refresh(nowMs)
end
check(panel.isCollapsed == nil, "does not use engine-reserved isCollapsed field")
-- 2026-09-02 使用者裁定：四個控制（樣式／隱藏／語音／音量）都在 HUD 本體，
-- 不再掛原版儀表板；金屬主題＝右側 2×2 方塊（樣式／隱藏 ↑，語音／音量 ↓）＋直分隔線。
local function isChild(child)
    for i = 1, #panel.children do
        if panel.children[i] == child then return true end
    end
    return false
end
check(isChild(panel.themeButton) and isChild(panel.collapseButton)
    and isChild(panel.voiceButton) and isChild(panel.volumeSlider)
    and #dashboards[0].children == 0,
    "style/hide/voice/volume controls are HUD children; vanilla dashboard untouched")
check(panel.themeButton.visible and panel.collapseButton.visible
    and panel.voiceButton.visible and panel.volumeSlider.visible,
    "all four controls visible in full metal layout")
check(panel.themeButton.title == "STYLE" and panel.collapseButton.title == "HIDE",
    "control buttons carry translated labels, not glyph codes")
-- 1212 重設計：金屬拆掉 2×2 方塊——主鈕貼第 1 列右緣；第 2 列右端依序 電油字、語音、音量拉桿、樣式、收合。
do
    local row = panel.gearButtons[1].y
    local v, s, t, c = panel.voiceButton, panel.volumeSlider, panel.themeButton, panel.collapseButton
    check(v.y == row and s.y == row and t.y == row and c.y == row
        and s.x == v.x + v.width + 4 and t.x == s.x + s.width + 4 and c.x == t.x + t.width + 4
        and c.x + c.width == panel.width - 8
        and panel._energyX + #panel._energyText * 7 + 4 <= v.x
        and panel._blockX == nil
        and panel.actionButton.x + panel.actionButton.width == panel.width - 8
        and panel.actionButton.y < row,
        "(metal-row2) metal: energy, voice, volume, style and collapse close row two; the main button owns row one's right edge")
end
check(panel.voiceButton.title == "VOICE ON", "voice pill reflects option default on")
checkEq(panel.volumeSlider.value, 70, "volume slider reflects option default")
checkEq(panel.y + panel.height, dashboards[0].y + 7,
    "HUD overlaps transparent inset and touches first visible dashboard row")

-- 策略列五顆（殭屍／屍體／自動改道／閃避動物／速度明細）：看得到的每一顆都在面板內、
-- 不碰任何其他看得到的子元件；完整版面另不得壓到同列的電量／油量字（字不是子元件）。
local POLICY_PILLS = { "zombieButton", "corpseButton", "autoButton", "animalButton", "speedButton" }
local function checkPolicyPills(p, label)
    local bad, energyHit = 0, false
    local energyY = p._style == 4 and p._energyY or p._bottomTextY
    for _, name in ipairs(POLICY_PILLS) do
        local a = p[name]
        if a.visible then
            if a.x < 0 or a.y < 0 or a.x + a.width > p.width or a.y + a.height > p.height then
                bad = bad + 1
            end
            for i = 1, #p.children do
                local b = p.children[i]
                if b ~= a and b.visible and a.x < b.x + b.width and b.x < a.x + a.width
                        and a.y < b.y + b.height and b.y < a.y + a.height then
                    bad = bad + 1
                end
            end
            if p._effectiveLayout == 1 and not p._collapsed and p._energyX and energyY
                    and energyY >= a.y and energyY < a.y + a.height and a.x + a.width > p._energyX then
                energyHit = true
            end
        end
    end
    checkEq(bad, 0, label .. ": policy pills stay inside the panel and overlap no other visible control")
    check(not energyHit, label .. ": policy pills stay clear of the battery and fuel text")
end

-- 自動改道藥丸（2026-09-02 使用者：ESC 選項也要在 HUD 上）：每個主題都緊接在屍體藥丸
-- 之後、同列同尺寸、與其他藥丸同時顯示／隱藏；讀寫的是 ESC／MiniMap 共用的 AutoDetour 選項。
-- 閃避動物藥丸接在自動改道之後、速度明細之前，同列同尺寸同進退。
local function checkAutoPill(label)
    local a, c = panel.autoButton, panel.corpseButton
    check(a.visible == c.visible and a.y == c.y and a.height == c.height and a.width == c.width
        and a.x == c.x + c.width + 4 and a.x + a.width <= panel.width,
        label .. ": auto-reroute pill follows the corpse pill on the same row")
    local an = panel.animalButton
    check(an.visible == a.visible and an.y == a.y and an.height == a.height and an.width == a.width
        and an.x == a.x + a.width + 4 and an.x + an.width <= panel.width,
        label .. ": animal-dodge pill follows the auto-reroute pill on the same row")
    local sp = panel.speedButton
    check(sp.visible == an.visible and sp.y == an.y and sp.height == an.height and sp.width == an.width
        and sp.x == an.x + an.width + 4 and sp.x + sp.width <= panel.width,
        label .. ": speed-details button follows the animal-dodge pill on the same row")
    checkPolicyPills(panel, label)
end
checkAutoPill("metal")
check(panel.autoButton.title == "AUTO ON" and panel.autoButton.enable == true
    and panel.autoButton.tooltip == "AUTO: ON\nAUTO TIP\nTOGGLE",
    "auto-reroute pill reflects the option default (on since 0928m) and explains itself")
click(panel.autoButton)
check(MDAD.HUD.autoDetour() == false
    and optionSets.MinidoracatAutoDrive:getOption("AutoDetour"):getValue() == false
    and panel.autoButton.title == "AUTO OFF",
    "clicking the auto-reroute pill writes the shared AutoDetour option and relabels")
checkEq(optionSaveCalls, 1, "auto-reroute pill persists ModOptions immediately")
click(panel.autoButton)
check(MDAD.HUD.autoDetour() == true and panel.autoButton.title == "AUTO ON",
    "second click turns auto-reroute back on")
optionSaveCalls = 0

-- 閃避動物藥丸：兩態——點一下在「關」與上次開啟的等級（modData MDADHudAnimalLast，預設大型）
-- 之間切換，寫入一律經 HUD.setAnimalDodge；ESC／MiniMap 改等級後下一輪 refresh 就反映。
do
    local animalOption = optionSets.MinidoracatAutoDrive:getOption("AnimalDodge")
    local realSet, writes = MDAD.HUD.setAnimalDodge, {}
    MDAD.HUD.setAnimalDodge = function(v)
        writes[#writes + 1] = v
        return realSet(v)
    end
    local ap = panel.animalButton
    local function green() return ap.textColor.g - ap.textColor.r > 0.15 end -- 灰（muted）g 也略高於 r
    check(ap.visible and ap.title == "ANIMAL ON" and ap.enable == true and green()
        and ap.tooltip == "ANIMAL TIP LV LARGE",
        "animal-dodge pill shows the large-animal default as on (green) and names the level")
    click(ap)
    check(MDAD.HUD.animalDodge() == 1 and animalOption:getValue() == 1 and writes[1] == 1
        and player._md.MDADHudAnimalLast == 2 and ap.title == "ANIMAL OFF" and not green()
        and ap.tooltip == "ANIMAL TIP LV OFF",
        "clicking an on animal pill remembers the level and turns dodging off through the setter")
    checkEq(optionSaveCalls, 1, "animal-dodge pill persists ModOptions immediately")
    click(ap)
    check(MDAD.HUD.animalDodge() == 2 and writes[2] == 2 and ap.title == "ANIMAL ON",
        "clicking an off animal pill restores the remembered large-animal level")
    animalOption:setValue(3) -- ESC／MiniMap 改成所有動物
    panel:refresh(nowMs)
    check(ap.title == "ANIMAL ON" and green() and ap.tooltip == "ANIMAL TIP LV ALL",
        "an ESC change to all animals shows on the pill at the next refresh")
    click(ap)
    check(MDAD.HUD.animalDodge() == 1 and player._md.MDADHudAnimalLast == 3,
        "turning off from all animals remembers all animals")
    click(ap)
    check(MDAD.HUD.animalDodge() == 3 and writes[4] == 3 and #writes == 4,
        "turning back on restores all animals, never a hard-coded level")
    player._md.MDADHudAnimalLast = "junk"
    animalOption:setValue(1)
    panel:refresh(nowMs)
    click(ap)
    checkEq(MDAD.HUD.animalDodge(), 2, "a corrupt remembered level falls back to large animals")
    MDAD.HUD.setAnimalDodge = realSet
    player._md.MDADHudAnimalLast = nil
    panel:refresh(nowMs)
    optionSaveCalls = 0
end

click(panel.themeButton)
check(panel._style == 2
    and optionSets.MinidoracatAutoDrive:getOption("HUDTheme"):getValue() == 2,
    "style button cycles metal → glass and syncs ModOptions")
checkEq(optionSaveCalls, 1, "style button persists ModOptions immediately")
checkEq(panel.themeButton.tooltip, "THEME: GLASS", "style tooltip names the current theme")
check(panel._blockX == nil and panel.voiceButton.y == panel.themeButton.y
    and panel.themeButton.y == panel.actionButton.y + math.floor((panel.actionButton.height - panel.themeButton.height) / 2)
    and panel.collapseButton.x == panel.themeButton.x + panel.themeButton.width + 4
    and panel.voiceButton.x == panel.collapseButton.x + panel.collapseButton.width + 4
    and panel.voiceButton.x + panel.voiceButton.width <= panel.actionButton.x
    and panel.volumeSlider.y == panel.gearButtons[1].y
    and panel.volumeSlider.x + panel.volumeSlider.width == panel.width - 8
    and panel._energyX + 7 * #panel._energyText <= panel.volumeSlider.x,
    "glass theme: trio inline on row one, slider at the right end of row two after energy")
checkAutoPill("glass")
click(panel.themeButton)
check(panel._style == 3
    and optionSets.MinidoracatAutoDrive:getOption("HUDTheme"):getValue() == 3,
    "style button cycles glass → family")
check(panel._headerH > 0 and panel.themeButton.y < panel._headerH
    and panel.voiceButton.y == panel.themeButton.y and panel.volumeSlider.y == panel.themeButton.y
    and panel.volumeSlider.x == panel.voiceButton.x + panel.voiceButton.width + 4
    and panel._dotY < panel._headerH and panel._speedY < panel._headerH
    and panel._capLabelY >= panel._headerH and panel.actionButton.y >= panel._headerH
    and panel.height > 78,
    "family theme: header strip holds status/speed plus controls; cruise and action move below")
checkAutoPill("family")
-- 側翼段用 2560 寬：假字型讓翼寬膨脹（文字模式右翼 policyW 119×5＋電量 126＝757），1920 時儀表右側只有 704，
-- 會被逐側空間判定摺起；實機 1920 左翼約 357、右翼約 297，兩側都放得下。離開側掛前換回 1920。
viewportWidth = 2560
click(panel.themeButton)
check(panel._style == 4
    and optionSets.MinidoracatAutoDrive:getOption("HUDTheme"):getValue() == 4,
    "style button cycles family → wings")
-- 側掛（2026-09-02 使用者裁定，設計稿 D1）：兩片貼在儀表板左右緣、高度等於可見儀表板，
-- 中段完全不畫（讓出路面）；左右各有自己的 chevron 與 modData，可以只留左翼常駐。
local dashX, dashY = dashboards[0].x, dashboards[0].y
check(panel.height == dashboards[0].height - 7
    and panel.y == dashY + 7
    and panel.x + panel._wingLeftW == dashX
    and panel._wingRightX == panel._wingLeftW + panel._wingDashW
    and panel.width == panel._wingLeftW + panel._wingDashW + panel._wingRightW,
    "wings theme: both wings hug the visible dashboard edges and leave the middle untouched")
check(panel.actionButton.x + panel.actionButton.width <= panel._wingLeftW
    and panel.wingButton.visible and panel.wingButton.y == panel.actionButton.y + math.floor((panel.actionButton.height - panel.wingButton.height) / 2)
    and panel.wingButton.x + panel.wingButton.width + 4 == panel.actionButton.x
    and panel.gearButtons[1].x >= panel._wingRightX
    and panel.zombieButton.x >= panel._wingRightX
    and panel.volumeSlider.x + panel.volumeSlider.width <= panel.width
    and panel.wingButton.visible and panel.collapseButton.visible,
    "wings theme: left wing owns the main button, right wing owns gear/policy/settings")
checkAutoPill("wings")
check(panel.autoButton.x >= panel._wingRightX and panel.autoButton.visible,
    "wings theme: auto-reroute pill lives on the right wing")
-- 行車時間（0908d）：左翼展開時與巡航同款——欄名一列、數值一列，兩欄並排。
do
    state.elapsed = 45296
    panel:refresh(nowMs)
    local capRight = math.max(
        panel._capX + textManager:MeasureStringX(UIFont.Small, panel._capLabel),
        panel._capValueX + textManager:MeasureStringX(UIFont.Small, panel._capText))
    local timeRight = math.max(
        panel._timeX + textManager:MeasureStringX(UIFont.Small, panel._timeLabel),
        panel._timeValueX + textManager:MeasureStringX(UIFont.Small, panel._clockText))
    check(panel._timeLabelY == panel._capLabelY and panel._timeValueY == panel._capValueY
        and panel._capValueY == panel._capLabelY + textManager:getFontHeight(UIFont.Small)
        and panel._capValueX == panel._capX and panel._timeValueX == panel._timeX
        and panel._timeX >= capRight and timeRight + 4 <= panel.wingButton.x,
        "wings theme: both columns stack the name over the value on the same two rows, clear of the chevron")
    -- 預計剩餘（1005i）：同兩列接在行車時間後面、停在 chevron 之前；欄名翻得很長、下列變成最寬那列時，
    -- 是左翼變寬，不是撞上 chevron。違規證明：左翼寬度不算預計剩餘欄＝長欄名那條紅。
    local function etaClear(label)
        local etaRight = panel._etaX + math.max(
            textManager:MeasureStringX(UIFont.Small, panel._etaLabel),
            textManager:MeasureStringX(UIFont.Small, getText("UI_MinidoracatAutoDrive_HUDEtaMinutes", "999")))
        check(panel._style == 4 and panel._etaX >= timeRight
            and panel._etaLabelY == panel._capLabelY and panel._etaValueY == panel._capValueY
            and etaRight + 4 <= panel.wingButton.x, label)
    end
    etaClear("wings theme: the estimate column follows the drive time and clears the chevron")
    local etaLabel = texts.UI_MinidoracatAutoDrive_HUDEta
    texts.UI_MinidoracatAutoDrive_HUDEta = string.rep("E", 24)
    panel:applyLayout()
    panel:refresh(nowMs)
    etaClear("wings theme: a long estimate label widens the left wing instead of running into the chevron")
    texts.UI_MinidoracatAutoDrive_HUDEta = etaLabel
    panel:applyLayout()
    state.elapsed = nil
    panel:refresh(nowMs)
end
local openLeftW, openRightW = panel._wingLeftW, panel._wingRightW
click(panel.collapseButton)
check(panel._wingR == true and panel._wingL == false
    and player._md.MDADHudWingR == true and player._md.MDADHudWingL == nil
    and panel._wingRightW < openRightW and panel._wingLeftW == openLeftW
    and not panel.gearButtons[1].visible and not panel.volumeSlider.visible
    and not panel.autoButton.visible and not panel.animalButton.visible
    and panel.actionButton.visible,
    "folding the right wing keeps the left one resident and persists per side")
click(panel.wingButton)
check(panel._wingL == true and player._md.MDADHudWingL == true
    and panel._wingLeftW < openLeftW and not panel.actionButton.visible
    and panel.wingButton.visible and panel.collapseButton.visible,
    "both wings folded leaves two badges with their own expand chevrons")
do
    local clockW = textManager:MeasureStringX(UIFont.Small, "00:00:00")
    check(panel._timeX == nil
        and panel._timeValueX >= panel._speedX + textManager:MeasureStringX(UIFont.Medium, "120")
        and panel._timeValueX + clockW + 4 <= panel.wingButton.x,
        "wings theme: the folded left badge drops the column name and keeps the bare clock")
end
click(panel.wingButton)
click(panel.collapseButton)
check(panel._wingL == false and panel._wingR == false
    and panel._wingLeftW == openLeftW and panel._wingRightW == openRightW,
    "expanding each wing restores its own geometry")
-- 中段（儀表板所在）必須一個像素都不畫，否則「不遮路面」這個賣點就沒了。
local wingBands = {}
function panel:drawRect(x, y, w, h) wingBands[#wingBands + 1] = { x, w } end
panel:drawBackground()
panel.drawRect = nil
local gapL, gapR = panel._wingLeftW, panel._wingRightX
local painted = 0
for i = 1, #wingBands do
    local x, w = wingBands[i][1], wingBands[i][2]
    if x + w > gapL and x < gapR then painted = painted + 1 end
end
check(#wingBands > 0 and painted == 0 and gapR > gapL,
    "wings background paints both wings and leaves the dashboard gap untouched")
-- 小地圖壓到展開的右翼（1009）：右翼在版面層被收起、chevron 改說明原因、點了不改 modData；
-- 小地圖關掉或移開後，下一輪 refresh 就重排回玩家自己的收合偏好。違規證明：拿掉
-- layoutWings 的收起＝第一條紅；拿掉 refresh 的比對＝放上、關掉、移開小地圖都不重排，從第一條起連續紅。
do
    local mm = { x = 0, y = 0, w = 300, h = 300, shown = true }
    function mm:isReallyVisible() return self.shown end
    function mm:getAbsoluteX() return self.x end
    function mm:getAbsoluteY() return self.y end
    function mm:getWidth() return self.w end
    function mm:getHeight() return self.h end
    local openRightW = panel._wingRightW
    local rightEdge = dashboards[0].x + dashboards[0].width + openRightW
    local wingTop = dashboards[0].y + 7
    local function place(x, y, shown)
        mm.x, mm.y, mm.shown = x, y, shown
        panel:refresh(nowMs)
    end
    local function openAndMine(label)
        check(panel._style == 4 and panel._wingRBlocked == false and panel._wingRFolded == false
            and panel._wingRightW == openRightW and panel.gearButtons[1].visible
            and panel.collapseButton.tooltip == "UI_MinidoracatAutoDrive_HUDWingRHide", label)
    end
    TestMiniMaps[0] = mm
    place(rightEdge - 20, 1080 - 10 - 300, true)
    check(panel._wingRBlocked == true and panel._wingRFolded == true and panel._wingR == false
        and player._md.MDADHudWingR ~= true and not panel.gearButtons[1].visible
        and panel._wingRightW < openRightW and panel.collapseButton.visible,
        "wings theme: a visible minimap over the unfolded right wing folds it without touching modData")
    checkEq(panel.collapseButton.tooltip, "UI_MinidoracatAutoDrive_HUDWingRBlocked",
        "wings theme: the blocked right chevron explains the minimap instead of offering to unfold")
    local mdBefore, savesBefore = player._md.MDADHudWingR, optionSaveCalls
    click(panel.collapseButton)
    check(panel._wingR == false and player._md.MDADHudWingR == mdBefore
        and optionSaveCalls == savesBefore and panel._wingRFolded == true,
        "wings theme: clicking the blocked chevron does not flip the player's preference")
    place(mm.x, mm.y, false)
    openAndMine("wings theme: closing the minimap re-lays out on the next refresh and unfolds the right wing")
    place(rightEdge - 20, 1080 - 10 - 300, true)
    check(panel._wingRBlocked == true, "wings theme: reopening the minimap folds the right wing again")
    place(rightEdge + 4 + 1, 1080 - 10 - 300, true)
    openAndMine("wings theme: dragging the minimap clear of the right wing (and its gap) unfolds it")
    place(rightEdge - 20, wingTop - 300, true)
    openAndMine("wings theme: a minimap above the wing row does not fold the right wing")
    click(panel.collapseButton)
    check(panel._wingR == true and player._md.MDADHudWingR == true and panel._wingRBlocked == false,
        "wings theme: with the minimap clear the chevron still folds by preference")
    place(rightEdge - 20, 1080 - 10 - 300, true)
    check(panel._wingR == true and panel._wingRFolded == true and panel._wingRBlocked == false
        and panel.collapseButton.tooltip == "UI_MinidoracatAutoDrive_HUDWingRShow",
        "wings theme: a wing the player folded is not reported as blocked (moving the minimap would not unfold it)")
    place(rightEdge + 4 + 1, 1080 - 10 - 300, true)
    check(panel._wingR == true and panel._wingRFolded == true and panel._wingRBlocked == false
        and panel.collapseButton.tooltip == "UI_MinidoracatAutoDrive_HUDWingRShow",
        "wings theme: after the minimap leaves, a wing the player folded stays folded")
    click(panel.collapseButton)
    TestMiniMaps[0] = nil
    panel:refresh(nowMs)
    openAndMine("wings theme: no minimap leaves the unfolded right wing as before")
end
viewportWidth = 1920
click(panel.themeButton)
check(panel._style == 1, "style button cycles wings → metal")
check(not panel.wingButton.visible, "leaving the wings theme hides the left-wing chevron (2026-09-02 實機截圖回歸)")
click(panel.collapseButton)
check(not panel.wingButton.visible, "collapsed badge of a top-mounted theme never shows the wing chevron")
click(panel.collapseButton)
checkEq(optionSaveCalls, 4, "each style switch persists")

escapeVisible = true
panel:update()
check(not panel.visible, "ESC root hides HUD before 250ms data refresh")
escapeVisible = false
nowMs = nowMs + 100
panel:update()
check(panel.visible, "closing ESC root restores HUD")
escapeVisible = true
checkEq(panel.bringToTopCalls or 0, 0,
    "ESC/dashboard hide-and-restore cycles never raise HUD root above existing modals")
panel:prerender()
check(not panel.visible, "ESC opened between UI ticks hides HUD")
escapeVisible = false
nowMs = nowMs + 100
panel:update()
dashboards[0].inManager = false -- removeFromUIManager：visible 保持 true
panel:update()
check(dashboards[0].visible and not panel.visible,
    "dashboard UIManager removal hides HUD before 250ms data refresh")
dashboards[0].inManager = true
nowMs = nowMs + 100
panel:update()
check(panel.visible, "dashboard UIManager restore immediately recovers HUD")

-- 選配 MOD 換掉原版儀表（MinidoracatTeslaAPI.hudRect，契約見 hud-voice.md）：可見＝當成儀表，頂邊不透明（inset 0）；
-- 矩形數字變了（提醒膠囊長高）下一個 UI tick 重排、沒變不重排；API 不在／丟錯／visible=false＝原版儀表規則。
do
    local theme = optionSets.MinidoracatAutoDrive:getOption("HUDTheme")
    local dash = dashboards[0]
    -- 2560 寬（理由同上面側翼段），Tesla 儀表照實機置中：(2560 - 552) / 2
    viewportWidth = 2560
    local ts = { x = 1004, y = 968, w = 552, h = 112, visible = true }
    MinidoracatTeslaAPI = { hudRect = function()
        if ts.err then error("tesla boom") end
        return ts.x, ts.y, ts.w, ts.h, ts.visible
    end }
    local layouts = 0
    panel.applyLayout = function(self)
        layouts = layouts + 1
        return MDAD.HUD.Panel.applyLayout(self)
    end
    local function tick() nowMs = nowMs + 100; panel:update() end
    local function setTheme(s) theme:setValue(s); panel:applyLayout(); panel:refresh(nowMs) end
    local function docked(label)
        if panel._style == 4 then
            check(panel.visible and panel.y == ts.y and panel.height == ts.h
                and panel.x + panel._wingLeftW == ts.x and panel._wingDashW == ts.w
                and panel._wingRightX == panel._wingLeftW + ts.w, label)
        else
            check(panel.visible and panel.y + panel.height == ts.y
                and panel.x == math.floor((viewportWidth - panel.width) / 2), label)
        end
    end
    -- 進來時是側掛：先驗 update 自己就換回原版幾何（不靠 setTheme 的 applyLayout），再逐主題驗。
    local function vanillaWings(label)
        check(panel.visible and panel._style == 4 and panel.y == dash.y + 7 and panel.height == dash.height - 7
            and panel.x + panel._wingLeftW == dash.x and panel._wingDashW == dash.width, label .. " (wings)")
    end
    local function vanilla(label)
        vanillaWings(label .. " on the next UI tick")
        setTheme(1)
        check(panel.visible and panel.y + panel.height == dash.y + 7, label .. " (metal)")
        setTheme(4)
        vanillaWings(label)
    end
    dash.visible = false -- 對方 MOD 把原版儀表 setVisible(false)
    tick()
    docked("(tesla) metal: a visible Tesla dashboard shows the HUD with its bottom on the Tesla top edge (no 7px inset)")
    for s = 2, 4 do
        setTheme(s)
        check(panel._style == s, "(tesla) theme " .. s .. " fits beside/above the Tesla dashboard")
        docked("(tesla) theme " .. s .. ": HUD hugs the Tesla dashboard")
    end
    layouts = 0
    tick(); tick()
    checkEq(layouts, 0, "(tesla) an unchanged Tesla rect never re-lays out the HUD")
    ts.y, ts.h = 930, 150
    tick()
    checkEq(layouts, 1, "(tesla) a taller Tesla dashboard re-lays out once on the next UI tick")
    docked("(tesla) wings: the HUD follows the Tesla dashboard when an alert pill makes it taller")
    panel:prerender()
    check(panel.visible and layouts == 1, "(tesla) prerender keeps the HUD on a visible Tesla dashboard without re-layout")
    setTheme(1)
    docked("(tesla) metal: the stacked HUD sits on the taller Tesla dashboard")
    setTheme(4)
    local mm = { x = ts.x + ts.w + 10, y = ts.y + 3 - 300, w = 300, h = 300 }
    function mm:isReallyVisible() return true end
    function mm:getAbsoluteX() return self.x end
    function mm:getAbsoluteY() return self.y end
    function mm:getWidth() return self.w end
    function mm:getHeight() return self.h end
    TestMiniMaps[0] = mm
    panel:refresh(nowMs)
    check(panel._wingRBlocked == true and panel._wingRFolded == true,
        "(tesla) wings: a minimap reaching the Tesla dashboard's top row folds the right wing (no 7px inset)")
    TestMiniMaps[0] = nil
    panel:refresh(nowMs)
    check(panel._wingRBlocked == false and panel._wingRFolded == false, "(tesla) wings: removing the minimap unfolds it again")

    ts.visible = false
    tick()
    check(not panel.visible, "(tesla) visible=false with the vanilla dashboard hidden hides the HUD like before")
    dash.visible = true
    tick()
    vanilla("(tesla) visible=false falls back to the vanilla dashboard with the 7px inset")
    ts.visible, dash.visible = true, false
    tick()
    docked("(tesla) wings: the HUD returns to the Tesla dashboard when it shows again")
    ts.err = true
    tick()
    check(not panel.visible, "(tesla) a throwing hudRect is ignored: vanilla rules apply (dashboard hidden, HUD hidden)")
    dash.visible = true
    tick()
    vanilla("(tesla) a throwing hudRect falls back to the vanilla dashboard")
    MinidoracatTeslaAPI = nil
    tick()
    vanilla("(tesla) without the API the HUD docks to the vanilla dashboard as before")
    panel.applyLayout = nil
    viewportWidth = 1920
    theme:setValue(1)
    panel:applyLayout()
    tick()
end

-- FSD 卡片（1024a，MDAD_FSD.lua／MDAD_Scene.lua）：貼著選配儀表 MOD（hudRect 可見）時 HUD 改畫成同寬卡片、貼在它上方
-- CARD_GAP；六種狀態的晶片／主鈕、電量／油量列不畫、主題控制不出現、收合成晶片、場景快照換自車座標、prerender 零配置；
-- API 不在＝原本四主題（上面 (tesla) 段是模組不在時的退路）。違規證明：F.refresh 不看停止原因＝(fsd-takeover) 紅；
-- F.draw 改畫 _energyText＝(fsd-energy) 紅；Scene 右向量反號＝(fsd-scene) 紅。
do
    local client = "MOD/MinidoracatAutoDriveFor42/Contents/mods/MinidoracatAutoDriveFor42/42/media/lua/client/"
    local dash = dashboards[0]
    local ts = { x = 684, y = 968, w = 506, h = 112 }  -- S=1 的 Tesla 儀表寬（MDAD_FSD.lua DESIGN_W，2026-10-26 552→506）
    MinidoracatTeslaAPI = { hudRect = function() return ts.x, ts.y, ts.w, ts.h, true end }
    Vector3f = { new = function()
        local v = {}
        function v:x() return self.vx end
        function v:z() return self.vz end
        return v
    end }
    vehicle.getForwardVector = function(_, out) out.vx, out.vz = 0, -1 return out end -- 車頭朝北
    vehicle.getX = function() return 100 end
    vehicle.getY = function() return 100 end
    local arriveMs, cleared = nil, 0
    MDAD.Drive.hudArrive = function() return arriveMs end
    MDAD.Drive.clearArrive = function() arriveMs, cleared = nil, cleared + 1 end
    local world = { rN = 2, rLX = { 97, 97 }, rLY = { 100, 60 }, rRX = { 103, 103 }, rRY = { 100, 60 },
        zN = 1, zX = { 102 }, zY = { 90 }, zK = { "zombie" }, zB = { true },
        vN = 1, vX = { 97 }, vY = { 80 }, vFx = { -1 }, vFy = { 0 }, vHL = { 2.3 }, vHW = { 0.9 }, vStill = { true } }
    MDADOverlay.trail = function() return { 100, 100 }, { 98, 60 }, { false, true }, 2, world end
    -- 1025a：沒有 session 時卡片展開才被動掃描（MDADOverlay.scanPassive）；自駕中與收成晶片都不掃
    local scans = 0
    MDAD.Drive.isActive = function() return state.active end
    MDADOverlay.scanPassive = function() scans = scans + 1 end
    -- 停著的車用 parkedSide／parkedTop（1025a）：只比 r 分量計數，不配置（下面 500 次 prerender 量 0 KB）
    function ISPanel:drawPolygon(_, _, _, _, _, _, _, _, _, r)
        self.polys = (self.polys or 0) + 1
        local C = MDADFSD and MDADFSD.COLORS
        if not C then return end
        if r == C.parkedSide.r then self.pSide = (self.pSide or 0) + 1 elseif r == C.parkedTop.r then self.pTop = (self.pTop or 0) + 1 end
    end
    function ISPanel:setStencilRect() self.stencil = (self.stencil or 0) + 1 end
    function ISPanel:clearStencilRect() self.stencil = self.stencil - 1 end
    require = function() return true end
    dofile(client .. "MDAD_Scene.lua")
    dofile(client .. "MDAD_FSD.lua")
    require = realRequire
    local T = MDADFSD.COLORS
    local function tick() nowMs = nowMs + 300; panel:update() end
    local function same(c, want) return c and c.r == want.r and c.g == want.g and c.b == want.b end
    -- 大字狀態走 javaObject:DrawText（縮放）：記最後一筆、不配置（下面 500 次 prerender 量 0 KB），段尾還原
    local bigDraw, savedJDraw = {}, panel.javaObject.DrawText
    panel.javaObject.DrawText = function(_, font, s, x, y, z)
        bigDraw.font, bigDraw.s, bigDraw.x, bigDraw.y, bigDraw.z = font, s, x, y, z
    end

    dash.visible = false
    state.active, state.token, state.stopKey, state.stopAgoMs = true, "follow", nil, nil
    tick()
    local W, H = panel.width, panel.height
    check(panel._fsd == true and panel.visible, "(fsd) a visible Tesla dashboard turns the HUD into the FSD card")
    check(W == ts.w and panel.x == ts.x and panel.y + H + 8 == ts.y,
        "(fsd) card is as wide as the dashboard and sits 8px above it (" .. panel.x .. "," .. panel.y .. " " .. W .. "x" .. H .. ")")
    check(H >= 160 and H <= 200, "(fsd) card is about 180 tall at 1x (" .. H .. ")")
    check(not panel.themeButton:isVisible() and not panel.volumeSlider:isVisible() and not panel.cycleButton:isVisible()
        and not panel.wingButton:isVisible(), "(fsd) theme, volume slider, gear cycle and wing chevron are not on the card")
    local kids = { panel.zombieButton, panel.corpseButton, panel.autoButton, panel.animalButton, panel.speedButton,
        panel.voiceButton, panel.collapseButton, panel.actionButton, panel.capTip, panel.posButton }
    for i = 1, 4 do kids[#kids + 1] = panel.gearButtons[i] end
    local inside, overlap, allVisible = true, nil, true
    for i = 1, #kids do
        local a = kids[i]
        allVisible = allVisible and a:isVisible()
        if a.x < 0 or a.y < 0 or a.x + a.width > W or a.y + a.height > H then inside = false end
        for j = i + 1, #kids do
            local b = kids[j]
            if a.x < b.x + b.width and b.x < a.x + a.width and a.y < b.y + b.height and b.y < a.y + a.height then
                overlap = (a.title or "?") .. "/" .. (b.title or "?")
            end
        end
    end
    check(allVisible and inside and overlap == nil,
        "(fsd) 4 driving styles, 5 policy keys, voice, collapse, main button, cap and position key sit inside the card"
            .. " without overlap (" .. tostring(overlap) .. ")")
    -- 1212：巡航上限是底列一行（底邊貼場景底），位置鈕在同一行右端；場景占卡片一半
    local cap, pb = panel.capTip, panel.posButton
    check(cap.y + cap.height == panel._fSY + panel._fSH and cap.x == panel._fCX and pb.y == cap.y
        and pb.x + pb.width == panel._fCX + panel._fCW and cap.x + cap.width <= pb.x
        and cap.y >= panel.actionButton.y + panel.actionButton.height and panel._fSW == 253,
        "(fsd-cap-bottom) cruise limit is one line on the bottom row with the position key at its right end ("
            .. cap.x .. "," .. cap.y .. " " .. cap.width .. "x" .. cap.height .. " / pos " .. pb.x .. "," .. pb.y .. ")")
    check(panel._fState == "engaged" and same(panel._fChipC, T.accent) and panel._fChip == "FOLLOW"
        and same(panel._fCapC, T.accent) and same(panel._fPathC, T.accentFill),
        "(fsd-engaged) engaged: blue chip, blue cap, blue path (green is left for charging)")
    check(panel.actionButton.title == "STOP" and same(panel.actionButton.textColor, T.danger),
        "(fsd-engaged) main button stops, red text")
    check(panel.gearButtons[state.gear]._fOn and same(panel.gearButtons[state.gear].backgroundColor, T.track)
        and panel.zombieButton._fOn and same(panel.zombieButton.textureColor, T.accent),
        "(fsd) selected style and enabled policies use the accent (plus an underline in render)")
    -- 1123：卡片不透明度只縮底色（卡片、場景、路面、按鈕底），文字與強調色不變淡；改回 100% 還原
    do
        local opt = optionSets.MinidoracatAutoDrive:getOption("FSDOpacity")
        local bgA, textA, accentA = T.bg.a, T.text.a, T.accent.a
        local function near(a, b) return math.abs(a - b) < 1e-6 end
        opt:setValue(3)
        tick()
        check(near(T.bg.a, bgA * 0.6) and near(T.scene.a, 0.6) and near(T.road.a, 0.6)
            and near(panel.actionButton.backgroundColor.a, 0.6)
            and T.text.a == textA and T.accent.a == accentA and T.curb.a == 1 and panel.actionButton.textColor.a == textA,
            "(fsd-opacity) 60% fades card, scene, road and button backgrounds only (bg " .. T.bg.a .. ")")
        opt:setValue(1)
        tick()
        check(near(T.bg.a, bgA) and near(T.scene.a, 1) and near(panel.actionButton.backgroundColor.a, 1),
            "(fsd-opacity) back to 100% restores the original alphas")
    end
    -- 1123e 顯示單位（Units 選項）：卡片的單位字、剩餘路程與「減速到」跟著換；切回公制還原。
    -- 違規證明：F.refresh 的 distText 不帶 p._imperial＝(fsd-units) 距離紅；「減速到」不乘 p._spK＝(fsd-units-slow) 紅。
    do
        local opts = optionSets.MinidoracatAutoDrive
        local savedEta, savedDist, savedCap, savedInfo = state.eta, state.etaDist, state.cap, MDAD.Drive.speedInfo
        texts.UI_MinidoracatAutoDrive_FsdSlowTo = "%1>%2"
        texts.UI_MinidoracatAutoDrive_HUDStatusSlow_curve = "CORNER"
        MDAD.Drive.speedInfo = function() return 120, 120, nil, 18.4, "curve-coast", 25, 104 end
        state.eta, state.etaDist, state.cap = 600, 3000, 70
        tick()
        nowMs = nowMs + 2100
        tick()
        check(panel._fCapV == "70 km/h" and panel.capTip.valueText == "70 km/h" and panel.capTip.labelText == "CRUISE LIMIT"
            and string.find(tostring(panel._fEta), "3.0 km", 1, true) ~= nil,
            "(fsd-units) metric: km/h cap and kilometres left (" .. tostring(panel._fCapV) .. " / " .. tostring(panel._fEta) .. ")")
        checkEq(panel._fWhy, "CORNER>18 km/h", "(fsd-units-slow) metric: slowing to the target in km/h")
        check(MDADFSD.distText(994) == "990 m" and MDADFSD.distText(152, true) == "500 ft"
            and MDADFSD.distText(153, true) == "0.1 mi" and MDADFSD.distText(nil, true) == nil,
            "(fsd-units) distance text: metres by default, feet below 0.1 mi and miles from there when imperial")
        opts:getOption("Units"):setValue(2)
        opts:apply()
        tick()
        check(panel._fCapV == "43 mph" and string.find(tostring(panel._fEta), "1.9 mi", 1, true) ~= nil
            and panel._capText == "43",
            "(fsd-units) imperial: mph cap, 70 km/h shown as 43, miles left (" .. tostring(panel._fCapV) .. " / "
                .. tostring(panel._fEta) .. " / " .. tostring(panel._capText) .. ")")
        checkEq(panel._fWhy, "CORNER>11 mph", "(fsd-units-slow) imperial: slowing to the target in mph")
        opts:getOption("Units"):setValue(1)
        opts:apply()
        state.eta, state.etaDist, state.cap, MDAD.Drive.speedInfo = savedEta, savedDist, savedCap, savedInfo
        texts.UI_MinidoracatAutoDrive_FsdSlowTo = nil
        texts.UI_MinidoracatAutoDrive_HUDStatusSlow_curve = "Corner: slower"
        nowMs = nowMs + 2000
        tick()
        nowMs = nowMs + 1100 -- 降速短原因要恢復滿 1 秒才換回
        tick()
        check(panel._fCapV == panel._capText .. " km/h" and panel._fState == "engaged",
            "(fsd-units) back to metric restores km/h (" .. tostring(panel._fCapV) .. " / " .. tostring(panel._fState) .. ")")
    end
    local snap = MDADScene.get(0, nowMs)
    check(snap and snap.version == 1 and snap.pathN == 2 and snap.pathX[1] == 0 and snap.pathY[1] == 2
        and snap.pathY[2] == 40 and snap.pathDodge[2] == true and snap.roadN == 2 and snap.roadLX[1] == -3
        and snap.roadRX[2] == 3 and snap.roadLY[2] == 40,
        "(fsd-scene) path and curbs in ego metres: x right, y ahead (heading north)")
    check(snap.zomN == 1 and snap.zomX[1] == 2 and snap.zomY[1] == 10 and snap.zomBand[1] == true
        and snap.vehN == 1 and snap.vehX[1] == -3 and snap.vehY[1] == 20 and snap.vehDX[1] == -1 and snap.vehDY[1] == 0
        and snap.vehMoving[1] == false and snap.state == "follow" and snap.cap == state.cap,
        "(fsd-scene) zombies and vehicles (west-facing parked car) in ego metres; state and cap from Drive.hudState")
    local ca, sa, mx, my = MDADScene.motion(snap, snap.t + 100)
    check(ca == 1 and sa == 0 and mx == 0 and math.abs(my - 47.4 / 3.6 * 0.1) < 1e-9,
        "(fsd-scene) per-frame extrapolation moves the scene by speed x dt only")
    check(MDADScene.get(0, snap.t + 600) == nil, "(fsd-scene) a snapshot older than 500 ms is not handed out")
    local drawn, rawText = {}, panel.drawText
    panel.drawText = function(self, s) drawn[#drawn + 1] = s end
    panel.polys, panel.stencil, panel.pSide, panel.pTop = 0, 0, 0, 0
    panel:prerender()
    panel.drawText = rawText
    local energy = false
    for i = 1, #drawn do if tostring(drawn[i]):find("BAT", 1, true) then energy = true end end
    check(not energy, "(fsd-energy) the battery-shown-as-fuel line is not drawn on the card")
    check(bigDraw.s == panel._fChip and bigDraw.z == panel._fBigZ and bigDraw.font == panel._fBigF
        and bigDraw.x == panel._fCX + panel._fDotS + 6,
        "(fsd-big-status) the state word is drawn scaled through javaObject:DrawText (" .. tostring(bigDraw.s) .. ")")
    -- 假字型 Large 高＝Small 高：一要縮就低於 Small 字高，改 Small 字型照寬縮（不截字）
    texts.UI_MinidoracatAutoDrive_HUDStatusFollow = string.rep("W", 40)
    tick()
    local bigRoom = panel._fCW - panel._fDotS - 6
    check(panel._fChip == texts.UI_MinidoracatAutoDrive_HUDStatusFollow and panel._fBigF == UIFont.Small
        and math.abs(panel._fBigZ * 280 - bigRoom) < 0.01,
        "(fsd-big-status-fit) a word too long even at Small height switches to the Small font and scales to the column ("
            .. tostring(panel._fBigF) .. " z=" .. tostring(panel._fBigZ) .. ")")
    texts.UI_MinidoracatAutoDrive_HUDStatusFollow = "FOLLOW"
    tick()
    check(panel.polys == 12 and panel.stencil == 0, "(fsd) scene = road 1 + curbs 2 + path 1 + car 5 (4 sides + top) + ego 3"
        .. " polygons inside a balanced stencil (" .. panel.polys .. ")")
    -- 2026-10-25 使用者裁定：停著的車對路面與場景底色 ≥3:1（WCAG 相對亮度）
    local function lum(c)
        local function ch(v) return v <= 0.03928 and v / 12.92 or ((v + 0.055) / 1.055) ^ 2.4 end
        return 0.2126 * ch(c.r) + 0.7152 * ch(c.g) + 0.0722 * ch(c.b)
    end
    local function contrast(a, b)
        local la, lb = lum(a), lum(b)
        if la < lb then la, lb = lb, la end
        return (la + 0.05) / (lb + 0.05)
    end
    local minC = math.min(contrast(T.parkedSide, T.road), contrast(T.parkedTop, T.road),
        contrast(T.parkedSide, T.scene), contrast(T.parkedTop, T.scene))
    check(panel.pSide == 4 and panel.pTop == 1 and minC >= 3,
        string.format("(fsd-parked) parked car: 4 sides parkedSide + top parkedTop, contrast >= 3:1 on road and scene (%.2f)", minC))
    local py1, py2 = snap.pathY[1], snap.pathY[2]
    snap.pathY[1], snap.pathY[2] = -8, -3
    panel.polys = 0
    panel:prerender()
    snap.pathY[1], snap.pathY[2] = py1, py2
    check(panel.polys == 11, "(fsd-path-behind) a path segment already behind the ego centre is not drawn (" .. panel.polys .. ")")
    collectgarbage("collect")
    collectgarbage("stop")
    local before = collectgarbage("count")
    for _ = 1, 500 do panel:prerender() end
    local grew = collectgarbage("count") - before
    collectgarbage("restart")
    check(grew < 0.5, "(fsd) 500 card prerenders allocate nothing (" .. string.format("%.2f", grew) .. " KB)")

    state.token = "dodging"
    tick()
    check(panel._fState == "slowing" and same(panel._fChipC, T.accent) and panel._fWhy == "DODGE"
        and same(panel._fWhyC, T.warn), "(fsd-slowing) still blue, the reason shows under the chip")
    state.token = "blocked"
    tick()
    check(panel._fState == "blocked" and same(panel._fChipC, T.danger) and panel.detourButton:isVisible()
        and panel.detourButton.x < panel.actionButton.x and panel.detourButton.title == "REROUTE"
        and panel.actionButton.x + panel.actionButton.width <= W,
        "(fsd-blocked) red chip, reroute key before the stop key")
    check(scans == 0, "(fsd-passive) no passive scan while a session drives (" .. scans .. ")")
    state.active, state.token = false, nil
    state.stopKey, state.stopAgoMs = "UI_MinidoracatAutoDrive_StopStuck", 65000
    tick()
    check(panel._fState == "takeover" and same(panel._fChipC, T.danger) and not panel.detourButton:isVisible()
        and panel.statusTip:isVisible() == (panel._fWhy ~= nil) and same(panel._fPathC, T.danger),
        "(fsd-takeover) forced stop: red take-over chip, reason kept until the next drive")
    check(scans == 1, "(fsd-passive) manual driving: the expanded card scans passively (" .. scans .. ")")
    state.stopKey, state.stopAgoMs = nil, nil
    arriveMs = 1000
    panel._tripLabel = "DINER" -- 行程站名（readItinerary 只在行程變了才重寫，這裡直接給）
    tick()
    check(panel._fState == "arrived" and same(panel._fChipC, T.ok) and panel._fsdDone
        and panel.actionButton.title == "UI_MinidoracatAutoDrive_FsdDone",
        "(fsd-arrived) arrived: green chip with trip time, main button finishes")
    check(panel._fEta == nil and not panel.etaTip:isVisible(),
        "(fsd-arrived-no-dup) arrived: the station name is not repeated on the ETA line (" .. tostring(panel._fEta) .. ")")
    panel._tripLabel = nil
    click(panel.actionButton)
    tick()
    check(cleared == 1 and panel._fState == "standby" and same(panel._fChipC, T.text2)
        and same(panel.actionButton.backgroundColor, T.accentFill) and same(panel._fPathC, T.text3),
        "(fsd-standby) Done clears the arrival; standby is grey with a blue start key")

    -- 晶片右端的展開箭頭（1212）：假 getTexture 記路徑，查 MOD 樹有這張圖
    local texPaths, arrows = {}, 0
    getTexture = function(path) texPaths[path] = true return {} end
    function ISPanel:drawTextureScaled() arrows = arrows + 1 end
    click(panel.collapseButton)
    tick()
    local visibleKids = 0
    for i = 1, #panel.children do if panel.children[i]:isVisible() then visibleKids = visibleKids + 1 end end
    check(panel._collapsed and panel.height < 40 and visibleKids == 1 and panel.collapseButton.width == panel.width
        and panel.y + panel.height + 8 == ts.y and panel._fPill ~= nil,
        "(fsd-pill) the card folds into one chip above the dashboard; tapping it expands")
    panel:prerender()
    local arrowFile = io.open("MOD/MinidoracatAutoDriveFor42/Contents/mods/MinidoracatAutoDriveFor42/42/"
        .. "media/ui/MinidoracatAutoDrive/hud_chevron_up.png", "rb")
    if arrowFile then arrowFile:close() end
    check(panel._fPill == "READY | CRUISE LIMIT " .. panel._fCapV and arrows == 1 and arrowFile ~= nil
        and texPaths["media/ui/MinidoracatAutoDrive/hud_chevron_up.png"]
        and panel.width == panel._fPad * 2 + panel._fDotS + 6 + #panel._fPill * 7 + panel._fArrowS + 6,
        "(fsd-pill) chip = state | cap label value unit, then the expand arrow (" .. tostring(panel._fPill) .. " / "
            .. panel.width .. ")")
    texts.UI_MinidoracatAutoDrive_HUDCruiseCap = string.rep("W", 70)
    panel:applyLayout() -- 欄名只在整版重排時讀
    tick()
    check(panel._fPill == "READY | " .. panel._fCapV and panel.width <= ts.w,
        "(fsd-pill) a chip wider than the dashboard drops the cap label first (" .. tostring(panel._fPill) .. ")")
    texts.UI_MinidoracatAutoDrive_HUDCruiseCap = "CRUISE LIMIT"
    panel:applyLayout()
    tick()
    getTexture, ISPanel.drawTextureScaled = nil, nil
    local scansFolded = scans
    tick()
    check(scans == scansFolded, "(fsd-passive) a folded card does not scan")
    click(panel.collapseButton)
    tick()
    check(not panel._collapsed and panel.height == H, "(fsd-pill) expanding restores the card")

    -- 儀表 MOD 的充電卡（chargeCardRect，舊版沒有）開著：卡片一律收成晶片疊在它上方（2026-10-27 使用者裁定），
    -- 不寫 modData；關掉回到玩家原本的狀態（原本展開就展開、原本收合就收著）。
    local cc = { x = 700, y = 760, w = 520, h = 200, visible = true }
    local mdWas = player._md.MDADHudCollapsed
    MinidoracatTeslaAPI.chargeCardRect = function() return cc.x, cc.y, cc.w, cc.h, cc.visible end
    tick()
    check(panel._collapsed and panel._fForced and panel.height < 40 and panel.y + panel.height + 8 == cc.y
        and player._md.MDADHudCollapsed == mdWas,
        "(fsd-charge-pill) an open charge card folds the FSD card into a chip above it, the player's collapse choice untouched ("
            .. panel.y .. ")")
    click(panel.collapseButton)
    tick()
    check(panel._collapsed and panel._fForced and panel.height < 40,
        "(fsd-charge-pill) tapping the forced chip keeps it a chip while the charge card is open")
    cc.visible = false
    tick()
    check(not panel._collapsed and not panel._fForced and panel.height == H and panel.y + H + 8 == ts.y,
        "(fsd-charge) closing the charge card expands the card back above the dashboard")
    click(panel.collapseButton)
    tick()
    cc.visible = true
    tick()
    check(panel._collapsed and not panel._fForced and panel.y + panel.height + 8 == cc.y,
        "(fsd-charge-pill) a card the player folded is not forced: it stays the player's chip above the charge card")
    cc.visible = false
    tick()
    check(panel._collapsed and player._md.MDADHudCollapsed == true,
        "(fsd-charge) closing the charge card leaves the player's folded card folded")
    click(panel.collapseButton)
    tick()
    check(not panel._collapsed and player._md.MDADHudCollapsed == false, "(fsd-charge) the player expands it again")

    -- 速度明細（1027a）：FSD 卡片已疊在儀表上方，明細改放卡片側邊（底邊對齊），右邊不夠放左側，兩側都不夠才退回上方；
    -- 1027b：充電卡開著（卡片是晶片）改貼充電卡側邊。預設位置夾回畫面頂；FSD 拖過的位置另存一組，一般車拖過的位置
    -- 不搬過來、也不被 FSD 的蓋掉。
    local info = { 120, 120, nil, 18, "curve-coast", 25, 104 }
    local realInfo = MDAD.Drive.speedInfo
    MDAD.Drive.speedInfo = function() return info[1], info[2], info[3], info[4], info[5], info[6], info[7] end
    local pinOpt = optionSets.MinidoracatAutoDrive:getOption("SpeedDetails")
    pinOpt:setValue(true)
    player._md.MDADHudSpeedBoxX, player._md.MDADHudSpeedBoxY = 40, 30 -- 一般車拖過的位置
    tick()
    local pin = panel.pinBox
    check(pin and pin.visible and not panel._collapsed and pin.x == panel.x + panel.width + 4
        and pin.y + pin.height == panel.y + panel.height,
        "(fsd-pin) speed details sit right of the FSD card with bottoms aligned; a spot dragged on other cars is not used ("
            .. tostring(pin and pin.x) .. "," .. tostring(pin and pin.y) .. ")")
    local tsX = ts.x
    ts.x = viewportWidth - ts.w - 2
    tick()
    check(pin.visible and pin.x == panel.x - 4 - pin.width and pin.y + pin.height == panel.y + panel.height,
        "(fsd-pin-left) no room on the right: left of the card, bottoms aligned (" .. pin.x .. "," .. pin.y .. ")")
    ts.x = 10
    viewportWidth = ts.x + ts.w + 14
    tick()
    check(pin.visible and pin.y + pin.height + 4 == panel.y and pin.x >= panel.x
        and pin.x + pin.width <= panel.x + panel.width,
        "(fsd-pin-above) no room on either side: back above the card (" .. pin.x .. "," .. pin.y .. ")")
    viewportWidth, ts.x = 1920, tsX
    cc.visible = true
    tick()
    check(panel._collapsed and pin.visible and pin.x == cc.x + cc.w + 4 and pin.y + pin.height == cc.y + cc.h,
        "(fsd-pin-charge) chip over an open charge card: details sit right of the charge card, bottoms aligned ("
            .. pin.x .. "," .. pin.y .. ")")
    local ccX = cc.x
    cc.x = viewportWidth - cc.w - 2
    tick()
    check(pin.x == cc.x - 4 - pin.width and pin.y + pin.height == cc.y + cc.h,
        "(fsd-pin-charge) no room right of the charge card: left of it (" .. pin.x .. "," .. pin.y .. ")")
    cc.x, ts.x = 10, 10
    viewportWidth = cc.x + cc.w + 14
    tick()
    check(panel._collapsed and pin.y + pin.height + 4 == panel.y,
        "(fsd-pin-charge) no room beside the charge card either: back above the chip (" .. pin.x .. "," .. pin.y .. ")")
    cc.y = 150
    tick()
    check(panel._collapsed and pin.visible and pin.y == 0 and panel.y - 4 - pin.height < 0,
        "(fsd-pin-clamp) above a chip near the top: the default spot is clamped onto the screen (" .. pin.y .. ")")
    viewportWidth, ts.x, cc.x, cc.y = 1920, tsX, ccX, 760
    tick()
    pin.moving = true
    pin:setX(300); pin:setY(200)
    pin:onMouseUpOutside(0, 0)
    tick()
    check(pin.x == 300 and pin.y == 200 and player._md.MDADHudSpeedBoxFsdX == 300
        and player._md.MDADHudSpeedBoxX == 40,
        "(fsd-pin-drag) dragging on the FSD card remembers its own spot and leaves the other cars' spot alone")

    -- 2026-12-09 issue #12 卡片位置（FSDCardPos：1 上方、2 左側、3 右側、4 自訂可拖）。側邊底邊對齊儀表底、間距 8×S，放不下
    -- 換另一側再退上方；自訂存「卡片底邊中點相對儀表底邊中點、S 單位」到本機檔，拖動只在自訂生效。違規證明在 temp/vp_1209.py。
    do
        cc.visible = false
        pinOpt:setValue(false)
        local files, savedS = {}, getModStorage
        local wargs = {}
        local store = {}
        function store:writer(path)
            wargs.append = false
            local f = {}
            function f:write(s) files[path] = s end
            function f:close() end
            return f
        end
        function store:appender() wargs.append = true end
        function store:reader(path)
            local s = files[path]
            if not s then return nil end
            return { readLine = function() return s end, close = function() end }
        end
        getModStorage = function() return store end
        local mouse = { x = 0, y = 0, down = false }
        getMouseX = function() return mouse.x end
        getMouseY = function() return mouse.y end
        isMouseButtonDown = function() return mouse.down end
        local path = MDADFSD.posFile(0)
        local function pos(v)
            check(MDAD.HUD.setFsdCardPos(v), "(fsd-pos) FSDCardPos " .. v .. " is accepted")
            tick()
        end
        local function bottom() return panel.y + panel.height end
        local function overTs(b)
            return b.x < ts.x + ts.w and ts.x < b.x + b.width and b.y < ts.y + ts.h and ts.y < b.y + b.height
        end
        tick()
        check(not panel._collapsed and MDAD.HUD.fsdCardPos() == 1 and panel._fPosAt == 1 and bottom() + 8 == ts.y,
            "(fsd-pos) the card still defaults to above the dashboard")
        check(not MDAD.HUD.setFsdCardPos(5) and not MDAD.HUD.setFsdCardPos(1.5), "(fsd-pos) out-of-range values are refused")
        pos(3)
        check(panel._fPosAt == 3 and panel.x == ts.x + ts.w + 8 and bottom() == ts.y + ts.h,
            "(fsd-pos-right) right: 8px right of the dashboard, bottoms aligned (" .. panel.x .. "," .. panel.y .. ")")
        pos(2)
        check(panel._fPosAt == 2 and panel.x + panel.width == ts.x - 8 and bottom() == ts.y + ts.h,
            "(fsd-pos-left) left: 8px left of the dashboard, bottoms aligned (" .. panel.x .. "," .. panel.y .. ")")
        local tsX = ts.x
        viewportWidth, ts.x = 1280, 387
        tick()
        check(panel._fPosAt == 1 and bottom() + 8 == ts.y and panel.x == ts.x,
            "(fsd-pos-narrow) 1280 wide: neither side fits, back above the dashboard (" .. panel.x .. "," .. panel.y .. ")")
        viewportWidth, ts.x = 1920, tsX
        tick()
        -- 1212 位置鈕：展開的卡片上點它開選單，四個位置、目前那項停用；選別項當場換位置
        pos(1)
        click(panel.posButton)
        local menu = ISContextMenu.lastMenu
        local names = {}
        for i = 1, #menu.options do names[i] = menu.options[i].name end
        check(panel.posButton:isVisible() and #menu.options == 4 and menu.options[1].isDisabled
            and menu.options[1].checkMark and not menu.options[1].notAvailable
            and not menu.options[3].isDisabled and menu.x == panel.x + panel.posButton.x
            and menu.y == panel.y + panel.posButton.y + panel.posButton.height
            and names[3] == "UI_MinidoracatAutoDrive_FSDCardPosRight",
            "(fsd-pos-menu) the position key lists the four spots, the current one greyed with a tick (" .. table.concat(names, ",") .. ")")
        -- (menu-tip) 選單開著時位置鈕的提示收掉（原版提示在游標下 8px，會蓋住選單第一項）；選單收起後照原版
        do
            local shown, vanilla = true, 0
            local savedUpd = ISButton.updateTooltip
            ISButton.updateTooltip = function() vanilla = vanilla + 1 end
            panel.posButton.tooltipUI = { getIsVisible = function() return shown end,
                setVisible = function(_, v) shown = v end, removeFromUIManager = function() end }
            panel.posButton:updateTooltip()
            local hidden = shown == false and vanilla == 0 and panel.posButton._menu == menu
            menu.visible = false
            panel.posButton:updateTooltip()
            check(hidden and vanilla == 1 and panel.posButton._menu == nil,
                "(menu-tip) the key's tooltip stays hidden while its menu is open and comes back once the menu closes")
            ISButton.updateTooltip, panel.posButton.tooltipUI, menu.visible = savedUpd, nil, true
        end
        check(not menu:pick("UI_MinidoracatAutoDrive_FSDCardPosAbove"), "(fsd-pos-menu) picking the current spot does nothing")
        check(menu:pick("UI_MinidoracatAutoDrive_FSDCardPosRight") and MDAD.HUD.fsdCardPos() == 3 and panel._fPosAt == 3
            and panel.x == ts.x + ts.w + 8,
            "(fsd-pos-menu) picking Right writes the option and moves the card at once (" .. panel.x .. ")")
        -- 小地圖壓到右側：換左側；移開回右側。只靠 refresh 的 reposition，不整版重排
        pos(3)
        local mm = { x = 1300, y = 800, w = 300, h = 280, shown = true }
        function mm:isReallyVisible() return self.shown end
        function mm:getAbsoluteX() return self.x end
        function mm:getAbsoluteY() return self.y end
        function mm:getWidth() return self.w end
        function mm:getHeight() return self.h end
        local layouts, realLayout = 0, MDADHUDPanel.applyLayout
        panel.applyLayout = function(s) layouts = layouts + 1 return realLayout(s) end
        TestMiniMaps[0] = mm
        tick()
        check(panel._fPosAt == 2 and panel.x + panel.width == ts.x - 8,
            "(fsd-pos-minimap) a minimap over the right spot moves the card to the left (" .. panel.x .. ")")
        mm.shown = false
        tick()
        check(panel._fPosAt == 3 and panel.x == ts.x + ts.w + 8 and layouts == 0,
            "(fsd-pos-minimap) minimap gone: back to the right without a relayout (" .. layouts .. ")")
        panel.applyLayout = nil
        TestMiniMaps[0] = nil
        -- 原版左側欄擋到左側：換右側
        pos(2)
        local eq = { visible = true }
        function eq:isVisible() return self.visible end
        function eq:getX() return 0 end
        function eq:getY() return 600 end
        function eq:getWidth() return 200 end
        function eq:getHeight() return 480 end
        TestPlayerData[0] = { equipped = eq }
        tick()
        check(panel._fPosAt == 3 and panel.x == ts.x + ts.w + 8,
            "(fsd-pos-sidebar) the vanilla left sidebar over the left spot moves the card to the right")
        TestPlayerData[0] = nil
        tick()
        -- 儀表的提醒膠囊長高（hudRect 往上長、底邊不動）：側邊卡片不動
        local y0 = panel.y
        ts.y, ts.h = 900, 180
        tick()
        check(panel._fPosAt == 2 and panel.y == y0, "(fsd-pos-alert) the dashboard growing upward leaves a side card in place")
        ts.y, ts.h = 968, 112
        tick()
        -- 儀表不貼底（Tesla 之後若可拖）：照矩形算，不假設貼底
        pos(3)
        ts.y = 500
        tick()
        check(panel._fPosAt == 3 and panel.x == ts.x + ts.w + 8 and bottom() == ts.y + ts.h,
            "(fsd-pos-nobottom) a dashboard off the screen bottom: bottoms still aligned to it (" .. panel.y .. ")")
        ts.y = 968
        tick()
        -- 晶片：靠儀表那一緣是錨
        click(panel.collapseButton)
        tick()
        check(panel._collapsed and panel.x == ts.x + ts.w + 8 and bottom() == ts.y + ts.h,
            "(fsd-pos-pill) right: the chip's left edge is 8px from the dashboard, bottoms aligned")
        pos(2)
        check(panel._collapsed and panel.x + panel.width == ts.x - 8 and bottom() == ts.y + ts.h,
            "(fsd-pos-pill) left: the chip's right edge is 8px from the dashboard, bottoms aligned")
        click(panel.collapseButton)
        tick()
        -- 充電卡開著：照舊收成晶片（10-27 裁定），晶片留在儀表旁、不寫 modData；關掉展開回側邊
        pos(3)
        local mdWas2 = player._md.MDADHudCollapsed
        cc.visible = true
        tick()
        check(panel._collapsed and panel._fForced and panel._fPosAt == 3 and panel.x == ts.x + ts.w + 8
            and bottom() == ts.y + ts.h and player._md.MDADHudCollapsed == mdWas2,
            "(fsd-pos-charge) right: an open charge card still folds the card, the chip stays beside the dashboard")
        cc.visible = false
        tick()
        check(not panel._collapsed and panel._fPosAt == 3 and panel.x == ts.x + ts.w + 8,
            "(fsd-pos-charge) closing the charge card expands it back on the right")
        -- 速度明細：不蓋儀表、不蓋卡片
        player._md.MDADHudSpeedBoxFsdX, player._md.MDADHudSpeedBoxFsdY = nil, nil
        pinOpt:setValue(true)
        for _, v in ipairs({ 2, 3 }) do
            pos(v)
            local pin = panel.pinBox
            local overCard = pin.x < panel.x + panel.width and panel.x < pin.x + pin.width
                and pin.y < bottom() and panel.y < pin.y + pin.height
            check(pin.visible and not overTs(pin) and not overCard,
                "(fsd-pos-pin) mode " .. v .. ": speed details overlap neither the dashboard nor the card ("
                    .. pin.x .. "," .. pin.y .. " " .. pin.width .. "x" .. pin.height .. ")")
        end
        pinOpt:setValue(false)
        -- 1280 寬＋左側＋晶片：兩側都放不下的明細退回晶片上方時，不得往右伸進儀表（oracle MED-1）
        viewportWidth, ts.x = 1280, 387
        pinOpt:setValue(true)
        pos(2)
        click(panel.collapseButton)
        tick()
        local pin = panel.pinBox
        check(panel._collapsed and pin.visible and not overTs(pin),
            "(fsd-pos-pin) 1280 wide, left chip: speed details stay off the dashboard (" .. pin.x .. "," .. pin.y .. ")")
        -- 診斷行同理：從晶片左緣往右伸會壓到儀表，改往左讓
        MDAD.HUD.setDiagLine(true)
        tick()
        local dg = panel.diagBox
        check(dg and dg.visible and not overTs(dg), "(fsd-pos-diag) left chip: the diagnostics line stays off the dashboard ("
            .. tostring(dg and dg.x) .. ")")
        MDAD.HUD.setDiagLine(false)
        pinOpt:setValue(false)
        click(panel.collapseButton)
        viewportWidth, ts.x = 1920, tsX
        tick()

        -- 拖動：固定位置不吃按下
        pos(3)
        check(panel:onMouseDown(10, 10) == false and not panel._fDrag and not panel.captured,
            "(fsd-drag-locked) above/left/right: a press on the card passes through and starts no drag")
        pos(4)
        check(panel._fPosAt == 1 and bottom() + 8 == ts.y, "(fsd-drag) custom with nothing saved sits above the dashboard")
        local x0
        x0, y0 = panel.x, panel.y
        mouse.x, mouse.y, mouse.down = 800, 850, true
        check(panel:onMouseDown(100, 50) == true and panel._fDrag and panel.captured,
            "(fsd-drag) custom: a press on the card's empty area is taken and captures the mouse")
        mouse.x = 803
        panel:prerender()
        mouse.down = false
        check(panel:onMouseUp() == true and panel.x == x0 and panel.y == y0 and files[path] == nil
            and not panel._fDrag and not panel.captured,
            "(fsd-drag-click) moving 3px does not move the card or write the file")
        mouse.x, mouse.y, mouse.down = 800, 850, true
        panel:onMouseDown(100, 50)
        mouse.x, mouse.y = 1320, 1000
        panel:prerender()
        check(panel.x == x0 + 520 and bottom() == 1080, "(fsd-drag-clamp) dragging follows the cursor, clamped to the screen")
        tick()
        check(panel.x == x0 + 520 and bottom() == 1080, "(fsd-drag-refresh) a refresh mid-drag does not pull the card back")
        mouse.down = false
        panel:onMouseUpOutside()
        tick()
        check(files[path] == "520.00 0.00" and panel._fPosAt == 4 and panel.x == x0 + 520 and bottom() == 1080
            and not panel.captured and wargs.append == false,
            "(fsd-drag-move) release overwrites the file with the offset from the dashboard and the card stays there ("
                .. tostring(files[path]) .. ")")
        -- 放開被上層別的介面吃掉：下一次 refresh 收尾
        mouse.x, mouse.y, mouse.down = 1400, 1000, true
        panel:onMouseDown(100, 50)
        mouse.x = 1440
        panel:prerender()
        mouse.down = false
        tick()
        check(not panel._fDrag and not panel.captured and files[path] == "560.00 0.00" and panel.x == x0 + 560,
            "(fsd-drag-lost-up) a release eaten by another window ends the drag at the next refresh")
        -- 讀檔、相交退回、夾回畫面、跟著 S 放大
        files[path], MDADFSD.cdx[0] = "0 -50", nil
        tick()
        check(panel._fPosAt == 1 and bottom() + 8 == ts.y,
            "(fsd-drag-overlap) a saved spot over the dashboard falls back to above")
        files[path], MDADFSD.cdx[0] = "5000 -5000", nil
        tick()
        check(panel._fPosAt == 4 and panel.x == 1920 - panel.width and panel.y == 0,
            "(fsd-drag-clamp) a saved spot off the screen is clamped back on (" .. panel.x .. "," .. panel.y .. ")")
        -- 充電卡開著時自訂位置壓到它（強制晶片）：退到充電卡上方；關掉回自訂位置
        files[path], MDADFSD.cdx[0] = "0 -180", nil
        cc.visible = true
        tick()
        check(panel._collapsed and panel._fPosAt == 1 and bottom() + 8 == cc.y,
            "(fsd-drag-charge) a saved spot on the open charge card falls back above it (" .. panel.y .. ")")
        cc.visible = false
        tick()
        check(not panel._collapsed and panel._fPosAt == 4 and bottom() == 900, "(fsd-drag-charge) closing it goes back to the saved spot")
        files[path], MDADFSD.cdx[0] = "520 0", nil
        viewportWidth, ts.x, ts.y, ts.w, ts.h = 3840, 1414, 856, 1012, 224
        tick()
        check(panel._fPosAt == 4 and panel.x == 1414 + 506 + 1040 - panel.width / 2 and bottom() == 1080,
            "(fsd-drag-scale) at S=2 the saved offset doubles (" .. panel.x .. ")")
        -- 存檔端也除 S：拖 100 px＝偏移 +50
        mouse.x, mouse.y, mouse.down = 2600, 1000, true
        panel:onMouseDown(100, 50)
        mouse.x = 2700
        panel:prerender()
        mouse.down = false
        panel:onMouseUpOutside()
        check(files[path] == "570.00 0.00", "(fsd-drag-scale) at S=2 a 100px drag saves +50 (" .. tostring(files[path]) .. ")")
        files[path], MDADFSD.cdx[0] = "520 0", nil
        viewportWidth, ts.x, ts.y, ts.w, ts.h = 1920, tsX, 968, 506, 112
        tick()
        -- 晶片：點一下照舊展開；拖動不展開，位置存成晶片底邊中點
        click(panel.collapseButton)
        tick()
        local b = panel.collapseButton
        local function press(mx)
            mouse.x, mouse.y, mouse.down = mx, 1070, true
            b.pressed = true
            b.onmousedown(b.target, b, 2, 2)
        end
        local function release()
            mouse.down = false
            if b.pressed then
                b.pressed = false
                click(b)
            end
            panel:onMouseUpOutside()
            tick()
        end
        press(1300)
        release()
        check(not panel._collapsed and not panel._fDrag and not panel.captured,
            "(fsd-drag-pill-tap) custom: tapping the chip still expands it")
        click(panel.collapseButton)
        tick()
        local px = panel.x
        press(1300)
        mouse.x = 1340
        panel:prerender()
        release()
        check(panel._collapsed and panel.x == px + 40 and files[path] == "560.00 0.00",
            "(fsd-drag-pill) dragging the chip moves it without expanding and saves its spot (" .. tostring(files[path]) .. ")")
        click(panel.collapseButton)
        tick()
        -- 拖到一半被隱藏（下車、ESC）：清 capture、不存
        mouse.x, mouse.y, mouse.down = 1400, 1000, true
        panel:onMouseDown(100, 50)
        mouse.x = 1500
        panel:prerender()
        panel:setHudVisible(false)
        check(not panel._fDrag and not panel.captured and files[path] == "560.00 0.00",
            "(fsd-drag-hide) hiding mid-drag releases the mouse and saves nothing")
        mouse.down = false
        panel:setHudVisible(true)
        tick()
        -- 拖動中整版重排（提醒膠囊長高）：不取消，放開照存（oracle LOW-1）
        mouse.x, mouse.y, mouse.down = 1400, 1000, true
        panel:onMouseDown(100, 50)
        mouse.x = 1460
        panel:prerender()
        local dragX = panel.x
        ts.y, ts.h = 900, 180
        tick()
        check(panel._fDrag and panel.x == dragX, "(fsd-drag-relayout) a relayout mid-drag keeps the drag and the card in place")
        mouse.down = false
        panel:onMouseUpOutside()
        check(not panel._fDrag and files[path] == "620.00 0.00",
            "(fsd-drag-relayout) the release after it still saves (" .. tostring(files[path]) .. ")")
        ts.y, ts.h = 968, 112
        tick()
        pos(1)
        check(panel._fPosAt == 1 and bottom() + 8 == ts.y, "(fsd-pos) back to above")
        local dual = dofile("scripts/storage_fixture.lua")("C:/Zomboid")
        dual.old[path], MDADFSD.cdx[0] = "520 0", nil
        pos(4)
        check(panel._fPosAt == 4 and panel.x == x0 + 520, "RC4 FSD reads the old saved position")
        mouse.x, mouse.y, mouse.down = 1000, 1000, true
        panel:onMouseDown(100, 50)
        mouse.x = 1040
        panel:prerender()
        mouse.down = false
        panel:onMouseUpOutside()
        for i = 1, 2 do
            MDADFSD.cdx[0] = nil
            tick()
            check(panel.x == x0 + 560 and dual.new[path] == "560.00 0.00" and dual.old[path] == "520 0",
                "RC4 FSD reopens the saved private position " .. i)
        end
        for _, bad in ipairs({ "", "broken", "520 0 junk" }) do
            dual.new[path], MDADFSD.cdx[0] = bad, nil
            tick()
            check(panel._fPosAt == 1, "RC4 invalid private position falls back above, not to old position")
        end
        dual.close()
        pos(1)
        getModStorage, getMouseX, getMouseY, isMouseButtonDown = savedS, nil, nil, nil
        MDADFSD.cdx[0] = nil
        pinOpt:setValue(true)
    end

    -- 1212 16 語字寬（scripts/dash_width.lua 的遊戲字型與真翻譯）：卡片寬 464（S≈0.92）與 506，控制列（含接續藥丸）與右欄
    -- 七種狀態都在卡片內、不重疊，主鈕字不被截；大字狀態縮到放得下，字高不小於 Small（Small 字型也放不下才照寬縮）；
    -- 每種狀態收合的晶片不比卡片寬。找不到遊戲字型印 SKIP。
    do
        local DW = dofile("scripts/dash_width.lua")
        UIFont.Large = "large"
        if not DW.lang("EN") then
            print("[SKIP] (fsd-width) game fonts not found (set PZ_PATH)")
        else
            local tm = textManager
            local savedMS, savedFH, savedGT = tm.MeasureStringX, tm.getFontHeight, getText
            local savedEta, savedDist = state.eta, state.etaDist
            local bad, bigBad = {}, {}
            local function clash(tag, list, x0, x1)
                for i = 1, #list do
                    local a = list[i]
                    if a:isVisible() then
                        if a.x < x0 or a.x + a.width > x1 or a.y < 0 or a.y + a.height > panel.height then
                            return tag .. " out " .. (a.title or "?") .. " " .. a.x .. "+" .. a.width
                        end
                        for j = i + 1, #list do
                            local b = list[j]
                            if b:isVisible() and a.x < b.x + b.width and b.x < a.x + a.width and a.y < b.y + b.height
                                and b.y < a.y + a.height then
                                return tag .. " overlap " .. (a.title or "?") .. "/" .. (b.title or "?")
                            end
                        end
                    end
                end
            end
            local states = {
                { "follow", function() state.active, state.token = true, "follow" end, "engaged" },
                { "assist", function() state.active, state.token = true, "yield" end, "assist" },
                { "unstick", function() state.active, state.token = true, "unstick" end, "slowing" },
                { "blocked", function() state.active, state.token = true, "blocked" end, "blocked" },
                { "takeover", function()
                    state.active, state.token = false, nil
                    state.stopKey, state.stopAgoMs = "UI_MinidoracatAutoDrive_StopStuck", 65000
                end, "takeover" },
                { "arrived", function()
                    state.stopKey, state.stopAgoMs, arriveMs = nil, nil, 1000
                    panel._tripLabel = "Muldraugh Police Station"
                end, "arrived" },
                { "standby", function() arriveMs, panel._tripLabel = nil, nil end, "standby" },
            }
            state.eta, state.etaDist = 600, 3000
            for _, lang in ipairs(DW.LANGS) do
                local L = DW.lang(lang)
                tm.MeasureStringX, tm.getFontHeight, getText = L.measure, L.height, L.text
                for _, w in ipairs({ 464, 506 }) do
                    ts.w = w
                    local tag = lang .. "@" .. w
                    state.active, state.token = true, "follow"
                    tick()
                    panel._contAvail = true
                    panel:applyLayout()
                    local row = { panel.zombieButton, panel.corpseButton, panel.autoButton, panel.animalButton,
                        panel.speedButton, panel.voiceButton, panel.collapseButton, panel.contButton }
                    for i = 1, 4 do row[#row + 1] = panel.gearButtons[i] end
                    local why = clash(tag .. " row", row, 0, panel.width)
                    if not panel.contButton:isVisible() then why = tag .. " row: no continuation pill" end
                    if why then bad[#bad + 1] = why end
                    panel._contAvail = false
                    panel:applyLayout()
                    for _, s in ipairs(states) do
                        s[2]()
                        tick()
                        tick()
                        local cx, cw = panel._fCX, panel._fCW
                        local col = { panel.detourButton, panel.actionButton, panel.homeButton, panel.capTip,
                            panel.posButton, panel.statusTip, panel.etaTip }
                        why = clash(tag .. " " .. s[1], col, cx, cx + cw)
                        if panel._fState ~= s[3] then why = tag .. " " .. s[1] .. " state " .. tostring(panel._fState) end
                        local ab = panel.actionButton
                        if not why and tm:MeasureStringX(UIFont.Small, ab.title) > ab.width then
                            why = tag .. " " .. s[1] .. " main key clipped: " .. ab.title
                        end
                        for _, t in ipairs({ panel._fWhy or "", panel._fEta or "" }) do
                            if not why and tm:MeasureStringX(UIFont.Small, t) > cw then why = tag .. " " .. s[1] .. " line: " .. t end
                        end
                        if why then bad[#bad + 1] = why end
                        local room = cw - panel._fDotS - 6
                        local f, z = panel._fBigF, panel._fBigZ
                        local bw, bh = tm:MeasureStringX(f, panel._fChip) * z, tm:getFontHeight(f) * z
                        if bw > room + 0.01 or (f == UIFont.Large and bh < tm:getFontHeight(UIFont.Small) - 0.01)
                            or panel._fBigY < panel._fChipY then
                            bigBad[#bigBad + 1] = tag .. " " .. s[1] .. " " .. tostring(panel._fChip) .. " "
                                .. string.format("%.0f/%d z=%.2f", bw, room, z)
                        end
                        click(panel.collapseButton)
                        tick()
                        if panel.width > ts.w then bad[#bad + 1] = tag .. " " .. s[1] .. " chip " .. panel.width .. " > " .. ts.w end
                        click(panel.collapseButton)
                        tick()
                    end
                end
            end
            tm.MeasureStringX, tm.getFontHeight, getText = savedMS, savedFH, savedGT
            state.eta, state.etaDist = savedEta, savedDist
            check(#bad == 0, "(fsd-width) 16 languages x 464/506: control row with the continuation pill and the right column"
                .. " in seven states stay inside the card without overlap or clipped keys (" .. table.concat(bad, "; ") .. ")")
            check(#bigBad == 0, "(fsd-big-status-fit) 16 languages x 464/506: the big state word fits its column at no less"
                .. " than Small height (" .. table.concat(bigBad, "; ") .. ")")
            -- (fsd-4x-blocked) 1212b E：4x 大字配窄卡（504/464）受阻時，先保留停止短字再決定改道鈕用文字／圖示／換列；
            -- 每顆按鈕寬度 > 0、標題都在按鈕內、兩顆不相交。
            local FONTS = (os.getenv("PZ_PATH") or "D:/SteamLibrary/steamapps/common/ProjectZomboid") .. "/media/fonts/"
            local f4cache = {}
            local function readRaw(p)
                local f = io.open(p, "rb")
                if not f then return nil end
                local s = f:read("*a")
                f:close()
                return s
            end
            local function utf8W(m, s)
                local w, i, n = 0, 1, #(s or "")
                while i <= n do
                    local c, cp, len = string.byte(s, i), 0, 1
                    if c < 0x80 then cp = c
                    elseif c < 0xE0 then cp, len = (c % 0x20) * 64 + string.byte(s, i + 1) % 64, 2
                    elseif c < 0xF0 then cp, len = ((c % 0x10) * 64 + string.byte(s, i + 1) % 64) * 64 + string.byte(s, i + 2) % 64, 3
                    else cp, len = (((c % 8) * 64 + string.byte(s, i + 1) % 64) * 64 + string.byte(s, i + 2) % 64) * 64 + string.byte(s, i + 3) % 64, 4 end
                    w = w + (m.adv[cp] or 0)
                    i = i + len
                end
                return w
            end
            local function font4x(lang)
                local names = {}
                for _, code in ipairs(lang == "EN" and { "EN" } or { "EN", lang }) do
                    local s = readRaw(FONTS .. code .. "/fonts.txt")
                    for name, body in (s or ""):gmatch("font%s+(%w+)%s*(%b{})") do
                        local fn = body:match("fnt%s*=%s*([^,%s]+)")
                        if fn then names[name] = fn end
                    end
                end
                local f, small = {}, nil
                for _, name in ipairs({ "Small", "Medium", "Large" }) do
                    local fn = names[name]
                    for _, c in ipairs(fn and { lang .. "/4x/" .. fn, lang .. "/" .. fn, "EN/4x/" .. fn, "EN/" .. fn, fn } or {}) do
                        if not f4cache[c] then
                            local s = readRaw(FONTS .. c)
                            if s then
                                local m = { h = tonumber(s:match("lineHeight=(%d+)")), adv = {} }
                                for id, adv in s:gmatch("char id=(%d+)[^\n]-xadvance=(%-?%d+)") do
                                    m.adv[tonumber(id)] = tonumber(adv)
                                end
                                f4cache[c] = m
                            end
                        end
                        if f4cache[c] then
                            if UIFont[name] ~= nil then f[UIFont[name]] = f4cache[c] end
                            if name == "Small" then small = f4cache[c] end
                            break
                        end
                    end
                end
                return function(_, font, s) return utf8W(f[font] or small, s) end,
                    function(_, font) return (f[font] or small).h end
            end
            local bad4xNoIcon = {}
            for _, lang in ipairs(DW.LANGS) do
                local L = DW.lang(lang)
                local m4, h4 = font4x(lang)
                tm.MeasureStringX, tm.getFontHeight, getText = m4, h4, L.text
                for _, w in ipairs({ 464, 504 }) do
                    ts.w = w
                    local tag = lang .. "@" .. w
                    state.active, state.token = true, "blocked"
                    panel:applyLayout()
                    tick()
                    tick()
                    local cx, cw = panel._fCX, panel._fCW
                    local db, ab = panel.detourButton, panel.actionButton
                    local why = nil
                    if not (db:isVisible() and ab:isVisible()) then
                        why = tag .. " hidden"
                    elseif db.width <= 0 or ab.width <= 0 then
                        why = tag .. " non-pos w=" .. db.width .. "/" .. ab.width
                    elseif tm:MeasureStringX(UIFont.Small, db.title or "") > db.width then
                        why = tag .. " detour clip " .. tostring(db.title) .. " w=" .. db.width
                    elseif tm:MeasureStringX(UIFont.Small, ab.title or "") > ab.width then
                        why = tag .. " stop clip " .. tostring(ab.title) .. " w=" .. ab.width
                    elseif lang == "TR" and not (db.image == nil and db.y < ab.y) then
                        why = tag .. " expected wrapped detour row"
                    else
                        local col = { db, ab, panel.homeButton, panel.capTip, panel.posButton, panel.statusTip, panel.etaTip }
                        why = clash(tag, col, cx, cx + cw)
                    end
                    if why then bad4xNoIcon[#bad4xNoIcon + 1] = why end
                end
            end
            tm.MeasureStringX, tm.getFontHeight, getText = savedMS, savedFH, savedGT
            check(#bad4xNoIcon == 0, "(fsd-4x-blocked-noicon) 16 languages x 464/504 at 4x font without detour icon"
                .. " wrap cleanly without clipping or overlap (" .. table.concat(bad4xNoIcon, "; ") .. ")")
        end
        UIFont.Large = nil
        ts.w = 506
        state.active, state.token, state.stopKey, state.stopAgoMs, arriveMs = false, nil, nil, nil, nil
        panel._tripLabel = nil
        tick()
        panel:applyLayout()
        tick()
    end

    panel.javaObject.DrawText = savedJDraw
    MinidoracatTeslaAPI = nil
    dash.visible = true
    tick()
    check(not panel._fsd and panel.capTip.fsd == nil and panel.themeButton:isVisible() and not panel._collapsed,
        "(fsd) other cars keep the four themes; a chip forced by the charge card does not follow the player out")
    -- 1212 H0：位置鈕只屬 FSD 卡片；四主題展開與收合都不出現（剛離開卡片時它還開著，這裡就是收掉的證明）
    do
        local themeOpt = optionSets.MinidoracatAutoDrive:getOption("HUDTheme")
        local savedTheme, shown = themeOpt:getValue(), {}
        for s = 1, 4 do
            themeOpt:setValue(s)
            for _, folded in ipairs({ false, true }) do
                panel:setCollapsed(folded)
                tick()
                if panel.posButton:isVisible() then shown[#shown + 1] = s .. (folded and "/folded" or "") end
            end
        end
        themeOpt:setValue(savedTheme)
        panel:setCollapsed(false)
        tick()
        check(#shown == 0 and not panel.posButton:isVisible(),
            "(pos-hidden-outside-fsd) the card position key never shows on the four themes, open or folded ("
                .. table.concat(shown, ",") .. ")")
    end
    check(panel:onMouseDown(5, 5) == false and panel:onMouseUp() == false,
        "(fsd-drag-up-nontesla) other cars: the panel passes presses through and returns false on release")
    check(pin.x == 40 and pin.y == 30, "(fsd-pin-drag) other cars still use their own dragged spot")
    player._md.MDADHudSpeedBoxX, player._md.MDADHudSpeedBoxY = nil, nil
    player._md.MDADHudSpeedBoxFsdX, player._md.MDADHudSpeedBoxFsdY = nil, nil
    pinOpt:setValue(false)
    MDAD.Drive.speedInfo = realInfo
    state.active, state.token = true, "follow"
    MDADFSD, MDADScene, Vector3f, MDADOverlay.trail, MDADOverlay.scanPassive = nil, nil, nil, nil, nil
    MDAD.Drive.isActive = nil
    MDAD.Drive.hudArrive, MDAD.Drive.clearArrive = nil, nil
    vehicle.getForwardVector, vehicle.getX, vehicle.getY = nil, nil, nil
    tick()
end

-- 新儀表（1207，MDAD_Dash.lua／MDAD_DashModern.lua／MDAD_DashSpec.lua）：HUDTheme 5–11 換掉原版儀表。
-- 違規證明（temp/vp_dash1207.py）：D.sync 不設 mdadHidden、油量警告門檻改 25、按鍵不看暫停、提示不上移、
-- 實例不設 onRightMouseDown，各自讓下面對應的段落紅。標準 Lua 的短字串會內部化，每幀拼字串量不到配置，只有 Kahlua 會。
do
    local client = "MOD/MinidoracatAutoDriveFor42/Contents/mods/MinidoracatAutoDriveFor42/42/media/lua/client/"
    local dash = dashboards[0]
    local opts = optionSets.MinidoracatAutoDrive
    local themeOpt = opts:getOption("HUDTheme")
    -- 字型：Small 19、Large 33＝設計行高的 1 倍；字寬＝半個字高（大字時速也用 Large 放大）
    local savedFH, savedMS, savedTex, savedCore = textManager.getFontHeight, textManager.MeasureStringX, getTexture, getCore
    local fh = { small = 19, large = 33, medium = 24 }
    local function fontProfile(n)
        fh.small, fh.large = n, math.floor(n * 33 / 19 + 0.5)
    end
    UIFont.Large = "large"
    textManager.getFontHeight = function(_, f) return fh[f] or fh.small end
    textManager.MeasureStringX = function(_, f, t) return #t * math.floor((fh[f] or fh.small) / 2) end
    -- 原版儀表：還在 UIManager（inManager）與可見（visible）分開；UIManager.getUI():contains 只認它的 javaObject
    dash.javaObject = {}
    function dash:isVisible() return self.visible end
    function dash:setVisible(v) self.visible = v == true end
    local uiList = { contains = function(_, o) return o == dash.javaObject and dash.inManager end }
    UIManager = { getUI = function() return uiList end }
    -- 車輛：每個 getter 計數（prerender 必須是 0）
    local V = {}
    local function resetV()
        V.run, V.started, V.starting, V.keys, V.hot = true, true, false, true, false
        V.cond, V.battery, V.allLocked, V.anyLocked = 80, 0.78, false, false
        V.lights, V.lightOk, V.radio, V.radioOn, V.heater, V.heatOn = false, true, true, false, true, false
        V.bed, V.trunkLocked, V.reg, V.regSpeed = true, false, false, 0
        V.tank, V.amount, V.capacity, V.pct, V.left, V.right = true, 30, 60, 50, true, false
        V.gear, V.rpm, V.speed, V.engOk, V.tcl, V.haveKey = "2", 2400, 47.4, true, nil, true
    end
    resetV()
    local vcalls = 0
    local function g(f) return function(...) vcalls = vcalls + 1 return f(...) end end
    local dv = { _module = true }
    dv.isDriver = function(_, pl) return pl._vehicle == dv end
    dv.getMaxSpeed = function() return 120 end
    dv.getKeyId = function() return 7 end
    dv.setKeysInIgnition = function(_, on) V.keys = on end
    dv.getCurrentSpeedKmHour = g(function() return V.speed end)
    dv.getBatteryCharge = g(function() return V.battery end)
    dv.getRemainingFuelPercentage = g(function() return V.pct end)
    dv.isEngineRunning = g(function() return V.run end)
    dv.isEngineStarted = g(function() return V.started end)
    dv.isStarting = g(function() return V.starting end)
    dv.isKeysInIgnition = g(function() return V.keys end)
    dv.isHotwired = g(function() return V.hot end)
    dv.areAllDoorsLocked = g(function() return V.allLocked end)
    dv.isAnyDoorLocked = g(function() return V.anyLocked end)
    dv.getHeadlightsOn = g(function() return V.lights end)
    dv.getHeadlightCanEmmitLight = g(function() return V.lightOk end)
    dv.isTrunkLocked = g(function() return V.trunkLocked end)
    dv.isRegulator = g(function() return V.reg end)
    dv.getRegulatorSpeed = g(function() return V.regSpeed end)
    dv.leftSideFuel = g(function() return V.left end)
    dv.rightSideFuel = g(function() return V.right end)
    dv.getTransmissionNumberLetter = g(function() return V.gear end)
    dv.getEngineSpeed = g(function() return V.rpm end)
    dv.getPartCount = function() return 1 end
    local checkPart = { getLuaFunction = function() return "checkEngine" end }
    dv.getPartByIndex = function() return checkPart end
    local script4 = { getGearRatioCount = function() return 4 end }
    dv.getScript = function() return script4 end
    VehicleUtils = { callLua = function() return V.engOk end }
    local radioDD = { getIsTurnedOn = function() return V.radioOn end, setIsTurnedOn = function(_, on) V.radioOn = on end }
    local parts = {
        Engine = { getCondition = function() return V.cond end },
        Radio = { getInventoryItem = function() return {} end, getDeviceData = function() return radioDD end },
        TruckBed = {},
        GasTank = { isContainer = function() return true end, getContainerContentType = function() return "Gasoline" end,
            getContainerCapacity = function() return V.capacity end,
            getContainerContentAmount = function() return V.amount end, getArea = function() return "GasTank" end },
        TCLConfig = { getTable = function() return V.tcl end },
    }
    local present = { Radio = "radio", TruckBed = "bed", GasTank = "tank", TCLConfig = "tcl" }
    dv.getPartById = g(function(_, id)
        local flag = present[id]
        if flag and not V[flag] then return nil end
        return parts[id]
    end)
    local heaterPart = { getModData = function() return { active = V.heatOn } end }
    dv.getHeater = g(function() return V.heater and heaterPart or nil end)
    local sounds, calls = {}, {}
    player.getInventory = function() return { haveThisKeyId = function() return V.haveKey end } end
    player.playSound = function(_, s) sounds[#sounds + 1] = s end
    local function rec(name) return function() calls[#calls + 1] = name end end
    ISVehicleMenu = { onShutOff = rec("shutoff"), onStartEngine = rec("start"), onToggleHeadlights = rec("lights"),
        onToggleTrunkLocked = rec("trunk"), onToggleHeater = rec("heater"), onSignalDevice = rec("radio") }
    ISVehiclePartMenu = { onLockDoors = function(_, _, lock) calls[#calls + 1] = "doors:" .. tostring(lock) end }
    ISRadioWindow = { isActive = function() return false end, closeIfActive = rec("closeRadio") }
    local gameSpeed = 1
    function getGameSpeed() return gameSpeed end
    function setGameSpeed(v) gameSpeed = v calls[#calls + 1] = "speed:" .. v end
    local soundMgr = { playUISound = function(_, s) calls[#calls + 1] = "ui:" .. s end }
    getSoundManager = function() return soundMgr end
    BaseVehicle = { getFakeSpeedModifier = function() return 1 end }
    local perf = { getUIRenderFPS = function() return 60 end }
    getPerformance = function() return perf end
    Keyboard, KeybindId = { KEY_LSHIFT = 42 }, { FORWARD = 17, BACKWARD = 31 }
    getKeyName = function(k) return "K" .. tostring(k) end
    local core = { getKey = function(_, id) return id end }
    getCore = function() return core end
    local texture = { paths = {} } -- paths：要過的貼圖路徑，段末逐一查檔案在不在
    getTexture = function(path) texture.paths[path] = true return texture end
    ISButton.isButton = true
    function ISButton:updateTooltip() self.tipUpdates = (self.tipUpdates or 0) + 1 end
    function ISButton:getAbsoluteY() return (self.parent and self.parent.y or 0) + self.y end
    local savedPanelAbsY = ISPanel.getAbsoluteY
    function ISPanel:getAbsoluteY() return (self.parent and self.parent.y or 0) + self.y end
    function ISPanel:drawTextureScaled() self.texDraws = (self.texDraws or 0) + 1 end
    function ISPanel:getMouseY() return self.mouseY or 0 end
    local savedDrawText = panel.javaObject.DrawText
    panel.javaObject.DrawText = function() panel.dashTexts = (panel.dashTexts or 0) + 1 end
    panel.javaObject.setConsumeMouseEvents = function(_, v) panel.consume = v end
    panel.javaObject.DrawSubTextureRGBA = function() panel.subDraws = (panel.subDraws or 0) + 1 end
    require = function() return true end
    -- 遊戲的載入順序（檔名不分大小寫排序，LuaManager.java:1188）：Dash → Modern → Retro → Spec
    dofile(client .. "MDAD_Dash.lua")
    dofile(client .. "MDAD_DashModern.lua")
    dofile(client .. "MDAD_DashRetro.lua")
    dofile(client .. "MDAD_DashSpec.lua")
    -- (dash-loadfail) MDAD_Dash.lua 載入到一半出錯（這裡藏掉它載入時 derive 的 ISButton）：後面三檔不建半套
    -- MDADDash，全域留 nil，HUD 才退回四主題、不會每次 applyLayout 呼叫缺的函式
    local failEnv = setmetatable({}, { __index = function(_, k)
        if k ~= "ISButton" and k ~= "MDADDash" then return _G[k] end
    end })
    local failOk = pcall(assert(loadfile(client .. "MDAD_Dash.lua", "t", failEnv)))
    for _, f in ipairs({ "MDAD_DashModern.lua", "MDAD_DashRetro.lua", "MDAD_DashSpec.lua" }) do
        assert(loadfile(client .. f, "t", failEnv))()
    end
    check(not failOk and rawget(failEnv, "MDADDash") == nil,
        "(dash-loadfail) MDAD_Dash.lua failing halfway leaves MDADDash unset and the later dashboard files skip themselves")
    require = realRequire
    MDAD.HUD.addDashToneOptions()
    local D = MDADDash
    local savedVeh = player._vehicle
    player._vehicle = dv
    local function tick() nowMs = nowMs + 300 panel:update() end
    local function frames(n) for _ = 1, n do panel:prerender() panel:render() end end
    local function read() panel._dv.nextMs = 0 D.update(panel, nowMs) return panel._dv end
    local function useTheme(i) themeOpt:setValue(i) opts:apply() tick() end
    -- 面板內所有可見熱區：都在面板裡、彼此不重疊
    local function zonesOk()
        local vis = {}
        for i = 1, #panel._dKids do
            local c = panel._dKids[i]
            if c.visible then vis[#vis + 1] = c end
        end
        for i = 1, #vis do
            local a = vis[i]
            if a.x < 0 or a.y < 0 or a.x + a.width > panel.width + 0.5 or a.y + a.height > panel.height + 0.5 then
                return false, "outside " .. tostring(a.internal or a.title) .. " " .. a.x .. "," .. a.y .. " " .. a.width
            end
            for j = i + 1, #vis do
                local b = vis[j]
                if a.x < b.x + b.width and b.x < a.x + a.width and a.y < b.y + b.height and b.y < a.y + a.height then
                    return false, "overlap " .. tostring(a.internal or a.title) .. "/" .. tostring(b.internal or b.title)
                end
            end
        end
        return true, #vis .. " zones"
    end

    dash.visible, dash.inManager = true, true
    useTheme(1)
    local metalY, zombiePre = panel.y, panel.zombieButton.prerender
    useTheme(5)
    check(panel._dash == true and panel._dId == "A" and panel._dVar == "full" and dash.visible == false
        and dash.mdadHidden == true and panel.visible,
        "(dash-takeover) choosing dashboard A hides the vanilla dashboard and shows the new one")
    check(panel.width == 960 and panel.height == 132 and panel.x == 480 and panel.y == 1080 - 132,
        "(dash-takeover) A is 960x132 at 1x, bottom-centred (" .. panel.x .. "," .. panel.y .. " " .. panel.width
            .. "x" .. panel.height .. ")")
    local ok, why = zonesOk()
    check(ok, "(dash-layout-A) every hot zone sits inside the panel without overlap (" .. why .. ")")
    check(panel._dKeys.eng.visible and panel._dKeys.radio.visible and panel._dKeys.heat.visible
        and panel.zombieButton.visible and panel.actionButton.visible and panel.themeButton.visible
        and not panel.cycleButton.visible and not panel.wingButton.visible and not panel._dKeys.more.visible
        and not panel.detourButton.visible,
        "(dash-layout-A) A shows the vanilla keys and the autodrive controls; gear cycle, wing chevron and E's more key stay hidden")
    -- 1212b C：新儀表下 volumeSlider 用 D.sliderPre（更新 tooltip 並上移、不重畫原版拉桿），不再用 D.noop
    check(panel.zombieButton.prerender == D.zonePre and panel.volumeSlider.prerender == D.sliderPre
        and rawget(panel, "onRightMouseDown") == nil and panel.consume == true,
        "(dash-takeover) children become transparent hot zones; right clicks on A are eaten like on the vanilla dashboard")
    -- 提示改放按鈕上方（原版放下方，會掉出畫面底）
    local eng = panel._dKeys.eng
    eng.tooltipUI = { desiredX = 10, desiredY = 2000, isVisible = function() return true end,
        getHeight = function() return 40 end }
    eng:prerender()
    checkEq(eng.tooltipUI.desiredY, panel.y + eng.y - 48, "(dash-tip) a key's tooltip moves above the key")
    eng.tooltipUI = nil
    -- 音量提示不能壓住儀表；只有金屬主題還需要拉桿自己畫滑軌。
    for _, case in ipairs({ { 1, "metal" }, { 5, "A" }, { 10, "R1" } }) do
        useTheme(case[1])
        local sl = panel.volumeSlider
        sl.tipUpdates = 0
        local r0, t0 = sl.rects or 0, sl.textDraws or 0
        sl.tooltipUI = { desiredX = 10, desiredY = 2000, maxLineWidth = 1000, isVisible = function() return true end,
            getHeight = function() return 115 end }
        sl:prerender()
        check(sl.tipUpdates == 1 and sl.tooltipUI.desiredY + sl.tooltipUI:getHeight() < panel.y
            and sl.tooltipUI.maxLineWidth <= 300,
            "(dash-slider-tip) " .. case[2] .. " volume help wraps and clears the entire panel")
        if case[1] ~= 1 then
            check((sl.rects or 0) == r0 and (sl.textDraws or 0) == t0,
                "(dash-slider-tip) " .. case[2] .. " does not draw the vanilla slider")
        end
        sl.tooltipUI = nil
    end
    useTheme(5)

    -- 車況（V1–V13）
    local s = read()
    check(s.eng == "ok" and s.key == "on" and s.keyIcon == "key" and s.bat == "ok" and s.batIcon == "bat_full"
        and s.door == "off" and s.doorIcon == "lock_open" and s.lamp == "off" and s.radio == "off" and s.hasRadio
        and s.heat == "off" and s.hasHeat and s.trunk == "off" and s.hasTrunk and s.hasDoor
        and s.fuel == 0.5 and s.fuelGrade == "ok" and s.fuelText == "50%" and s.fside == "fuel_l"
        and s.gear == "2" and s.rpmText == "2400 r/min" and s.spdText == "47",
        "(dash-v-read) a running car reads as in the vanilla dashboard")
    V.cond = 40 s = read()
    local warnEng = s.eng
    V.cond = 20 s = read()
    check(warnEng == "warn" and s.eng == "bad", "(dash-v-read) engine condition <50 warns and <25 fails")
    V.cond, V.run = 80, false
    s = read()
    check(s.eng == "warn0" and s.key == "acc" and s.gear == "P" and s.rpmText == "0 r/min",
        "(dash-v-read) started but not running: amber engine without a badge, key in accessory, park")
    V.started, V.engOk = false, false
    s = read()
    check(s.eng == "bad", "(dash-v-read) key in but a part check fails: engine shows the failure")
    V.keys, V.engOk = false, true
    s = read()
    check(s.eng == "off" and s.key == "off" and s.keyIcon == "keyhole" and s.bat == "off" and s.fuelGrade == "off"
        and s.fuelText == "--" and s.fuel == 0,
        "(dash-v-read) no key and engine off: engine, battery and fuel are dark")
    V.keys, V.run, V.started, V.hot = true, true, true, true
    s = read()
    check(s.keyIcon == "cable" and s.key == "on", "(dash-v-read) hotwired and running: the wire icon is lit")
    V.hot, V.battery = false, 0.2
    s = read()
    local lowBat = s.bat == "warn" and s.batIcon == "bat_low"
    V.battery = 0
    s = read()
    check(lowBat and s.bat == "bad" and s.batIcon == "bat_dead", "(dash-v-read) battery <25% warns, empty fails")
    V.battery, V.anyLocked = 0.78, true
    s = read()
    local half = s.door == "half" and s.doorIcon == "lock"
    V.allLocked = true
    s = read()
    check(half and s.door == "on", "(dash-v-read) some doors locked is half, all locked is on")
    V.allLocked, V.anyLocked, V.lights = false, false, true
    s = read()
    local lit = s.lamp == "on"
    V.lightOk = false
    s = read()
    check(lit and s.lamp == "bad", "(dash-v-read) headlights on but unable to light are a failure")
    V.lights, V.lightOk, V.pct = false, true, 20
    s = read()
    local okFuel = s.fuelGrade == "ok"
    V.pct = 10
    s = read()
    local lowFuel = s.fuelGrade == "warn" and s.fuelText == "10%"
    V.pct = 3
    s = read()
    check(okFuel and lowFuel and s.fuelGrade == "bad", "(dash-v-read) fuel 20% is fine, <15% warns and <5% fails")
    V.pct, V.reg, V.regSpeed = 50, true, 60
    s = read()
    check(s.cc == true and s.ccText == "60", "(dash-v-read) speed regulator on shows its set speed")
    V.reg, V.radio, V.heater, V.bed, V.tcl = false, false, false, false, { disableDoorLocker = "1" }
    read()
    tick()
    ok, why = zonesOk()
    check(not panel._dKeys.radio.visible and not panel._dKeys.heat.visible and not panel._dKeys.trunk.visible
        and not panel._dKeys.door.visible and panel._dKeys.lamp.visible and ok,
        "(dash-v-read) no radio, heater, truck bed or door lock: those keys disappear and the rest reflow (" .. why .. ")")
    resetV()
    read()
    tick()

    -- 點擊照原版（ISVehicleDashboard.lua:502-565）
    calls = {}
    click(panel._dKeys.eng)
    V.run = false
    click(panel._dKeys.eng)
    click(panel._dKeys.door)
    click(panel._dKeys.lamp)
    click(panel._dKeys.trunk)
    click(panel._dKeys.heat)
    click(panel._dKeys.radio)
    check(table.concat(calls, ",") == "shutoff,start,doors:true,lights,trunk,heater,ui:VehicleRadioButton,radio",
        "(dash-v-click) each key calls the vanilla action (" .. table.concat(calls, ",") .. ")")
    calls, V.radioOn = {}, true
    click(panel._dKeys.radio)
    check(V.radioOn == false and calls[1] == "ui:VehicleRadioButton", "(dash-v-click) a playing radio is switched off")
    V.started = false
    click(panel._dKeys.key)
    local keyOut = V.keys == false
    V.run, V.started = true, true
    calls, gameSpeed = {}, 0
    click(panel._dKeys.eng)
    local paused = #calls == 0
    gameSpeed = 3
    click(panel._dKeys.eng)
    check(keyOut and paused and calls[1] == "speed:1" and calls[2] == "shutoff",
        "(dash-v-click) key toggles while off; paused game ignores keys; fast-forward drops to 1x first")
    resetV()
    gameSpeed = 1

    -- 插拔鑰匙音效：接管當下不出聲，之後照原版
    dash.wasKeyInIgnition, sounds = nil, {}
    read()
    V.keys, V.run, V.started = false, false, false
    read()
    V.keys = true
    read()
    check(#sounds == 2 and sounds[1] == "VehicleRemoveIgnitionKey" and sounds[2] == "VehicleInsertIgnitionKey",
        "(dash-keysound) no sound on takeover, then remove/insert sounds (" .. table.concat(sounds, ",") .. ")")
    resetV()
    read()

    -- 受損閃爍：讀走原版的計時器並自己倒數
    dash.flickingTimer = 3
    read()
    check(dash.flickingTimer == 0 and panel._dFlick == 3, "(dash-flick) the vanilla flicker timer is taken over")
    frames(1)
    local a1 = panel._dFA
    frames(3)
    check(a1 == 0.2 and panel._dFA == 1 and panel._dFlick == 0, "(dash-flick) lamps blink, then return to full alpha")

    -- 色調
    opts:getOption("DashToneA"):setValue(2)
    opts:apply()
    check(panel._dTone == D.SPEC.tones.modern.ice, "(dash-tone) DashToneA 2 paints A in the ice tone")
    -- 速度明細框與診斷行跟色調（1207h，2026-12-07 使用者裁定；MDAD_Dash.lua D.pinPalette）：現代＝色調的 surface／muted／text；
    -- 復古深色 LCD（琥珀）＝LCD 底與 LCD 字；淺色 LCD（白字紅針）＝錶殼 bezel 配鍵字；離開新儀表回金屬原色。
    -- 違規證明（temp/vp_1207h.py）：HUD 不讀 _dPal、淺色也用 LCD 底、leave 不清 _dPal，各讓下面一項紅。
    local savedInfo, savedR1 = MDAD.Drive.speedInfo, opts:getOption("DashToneR1"):getValue()
    MDAD.Drive.speedInfo = function() return 120, 120, nil, 18.4, "curve-coast", 25, 104 end
    opts:getOption("SpeedDetails"):setValue(true)
    MDAD.HUD.setDiagLine(true)
    local function boxColors()
        panel:refresh(nowMs)
        local got = {}
        for _, name in ipairs({ "pinBox", "diagBox" }) do
            local b, last = panel[name], nil
            b.firstRect = nil
            b.drawText = function(_, _, _, _, r, g, bl) last = { r = r, g = g, b = bl } end
            b.drawTextRight = function() end -- 值欄（狀態色，不跟色調）
            b:prerender()
            b.drawText, b.drawTextRight = nil, nil
            got[name], got[name .. "Text"] = b.firstRect, last
        end
        return got
    end
    local function same(c, t) return c ~= nil and t ~= nil and c.r == t.r and c.g == t.g and c.b == t.b end
    local ice = D.SPEC.tones.modern.ice
    local k = boxColors()
    check(same(k.pinBox, ice.surface) and same(k.diagBox, ice.surface) and same(k.pinBoxText, ice.muted)
        and same(k.diagBoxText, ice.text),
        "(dash-pin-tone) A in ice: speed details and diag line use the tone's surface, muted and text")
    local retro = D.SPEC.tones.retro
    opts:getOption("DashToneR1"):setValue(1)
    useTheme(10)
    k = boxColors()
    check(panel._dId == "R1" and same(k.pinBox, retro.amber.lcdBg) and same(k.diagBoxText, retro.amber.lcdInk)
        and same(k.pinBoxText, retro.amber.lcdInkDim),
        "(dash-pin-tone) R1 amber (dark LCD): the boxes take the LCD background and ink")
    opts:getOption("DashToneR1"):setValue(3)
    opts:apply()
    k = boxColors()
    check(same(k.pinBox, retro.white.bezel) and same(k.diagBox, retro.white.bezel)
        and same(k.diagBoxText, retro.white.keyInk) and k.pinBoxText and math.abs(k.pinBoxText.r - 0.62) < 0.001,
        "(dash-pin-tone) R1 white (light LCD, status colors unreadable on it): bezel with key ink, HUD muted legend")
    useTheme(1)
    k = boxColors()
    check(k.pinBox and math.abs(k.pinBox.r - 0.204) < 0.001 and k.diagBoxText and math.abs(k.diagBoxText.r - 0.93) < 0.001,
        "(dash-pin-tone) back on metal the boxes return to the metal face and text")
    opts:getOption("SpeedDetails"):setValue(false)
    MDAD.HUD.setDiagLine(false)
    opts:getOption("DashToneR1"):setValue(savedR1)
    MDAD.Drive.speedInfo = savedInfo
    useTheme(5)
    opts:getOption("DashToneA"):setValue(1)
    opts:apply()
    tick()

    -- prerender 不讀車、不翻譯、不配置
    frames(2)
    vcalls, getTextCalls = 0, 0
    collectgarbage("stop")
    local kb = collectgarbage("count")
    frames(200)
    local grown = collectgarbage("count") - kb
    collectgarbage("restart")
    check(vcalls == 0 and getTextCalls == 0 and grown < 1,
        "(dash-prerender-pure) 200 frames: 0 vehicle getters, 0 getText, " .. string.format("%.2f", grown) .. " KB")
    check((panel.texDraws or 0) > 0 and (panel.dashTexts or 0) > 0, "(dash-prerender-pure) frames actually draw")

    -- 收合
    panel._collapsed = true
    panel:applyLayout()
    tick()
    ok, why = zonesOk()
    check(panel._dVar == "fold" and panel.width < 960 and not panel.zombieButton.visible and panel.collapseButton.visible
        and panel._dKeys.eng.visible and ok,
        "(dash-fold) folded A keeps the vanilla keys and the status pill (" .. panel.width .. ", " .. why .. ")")
    panel._collapsed = false
    panel:applyLayout()
    tick()

    -- 沒裝自駕模組的車：只有收合版面、展開鈕停用
    dv._module = false
    tick()
    local collapsedBefore = panel._collapsed
    click(panel.collapseButton)
    check(panel.visible and panel._dBare and panel._dVar == "fold" and not panel.collapseButton.enable
        and panel._collapsed == collapsedBefore and panel._statusText == "UI_MinidoracatAutoDrive_DashNoModule",
        "(dash-bare) a car without the module still gets the folded dashboard, expand disabled")
    dv._module = true
    tick()
    check(not panel._dBare and panel._dVar == "full" and panel.collapseButton.enable,
        "(dash-bare) back in a car with the module: full layout again")

    -- 每一款 × 展開／收合 × 字高 × 畫面寬：放得下、不重疊（規格還沒有的款式跳過）
    for style = D.FIRST, D.FIRST + #D.IDS - 1 do
        local id = D.idOf(style)
        if D.usable(id) then
            themeOpt:setValue(style)
            opts:apply()
            local bad = nil
            for _, folded in ipairs({ false, true }) do
                panel._collapsed = folded
                for _, n in ipairs({ 16, 19, 26, 38 }) do
                    for _, w in ipairs({ 960, 1366, 1920, 3840 }) do
                        fontProfile(n)
                        viewportWidth = w
                        panel:applyLayout()
                        tick()
                        ok, why = zonesOk()
                        local over = panel._dSide and panel._dSide > panel._dW
                        if not ok or over or panel._dId ~= id or panel.width > w - 8 or panel.x < 0 then
                            bad = bad or (tostring(panel._dVar) .. " " .. n .. "px@" .. w .. ": " .. tostring(why)
                                .. (over and (" D pods " .. panel._dSide .. " > " .. panel._dW) or "") .. " w=" .. panel.width)
                        end
                    end
                end
            end
            check(bad == nil, "(dash-layout-" .. id .. ") full and folded, 16/19/26/38 px fonts on 960..3840 wide"
                .. " screens fit without overlap (" .. tostring(bad) .. ")")
            panel._collapsed = false
            fontProfile(19)
            viewportWidth = 1920
        end
    end

    -- (dash-b-narrow) B 款畫面不夠寬（左右各留不到 8 px）改走三列窄版，夠寬回 full
    useTheme(6)
    viewportWidth = 960
    panel:applyLayout()
    local bNarrow = panel._dVar
    viewportWidth = 1920
    panel:applyLayout()
    check(panel._dId == "B" and bNarrow == "narrow" and panel._dVar == "full",
        "(dash-b-narrow) B uses the narrow variant on a 960 wide screen and the full one at 1920 ("
            .. tostring(bNarrow) .. "/" .. tostring(panel._dVar) .. ")")

    -- (dash-d-minimap) D 款右塊碰到小地圖就整塊移到它左邊（相隔 MM_GAP）；小地圖寬到兩塊相撞，右塊收成藥丸、
    -- 藥丸也在小地圖左邊；小地圖關掉，下一輪 update 就回右下角。違規證明（temp 鏡像）：mmAvoid 不設 _dShift、
    -- 或拿掉 refresh 的小地圖比對，都是前兩條紅。
    do
        local function pod(at)
            for _, b in ipairs(panel._dTree) do if b.at == (at or "br") then return b.node end end
        end
        useTheme(8)
        tick()
        -- (dash-d-gap) 兩塊之間的空隙：右鍵回 false 穿透到世界；塊上的右鍵回 true，照原版儀表吃掉
        local lp = pod("bl")
        local gy = lp.y + lp.H / 2
        local rd, ru = panel.onRightMouseDown, panel.onRightMouseUp
        check(rd ~= nil and ru ~= nil and rd(panel, lp.x + lp.W + 10, gy) == false and rd(panel, lp.x + 5, gy) == true
            and ru(panel, pod().x + 5, pod().y + 5) == true,
            "(dash-d-gap) right clicks in the gap between D's pods reach the world; on a pod they are eaten")
        local home = panel.x + pod().x + pod().W
        local mm = { x = 1920 - 8 - 260, y = 1080 - 8 - 260, w = 260, h = 260, shown = true }
        function mm:isReallyVisible() return self.shown end
        function mm:getAbsoluteX() return self.x end
        function mm:getAbsoluteY() return self.y end
        function mm:getWidth() return self.w end
        function mm:getHeight() return self.h end
        TestMiniMaps[0] = mm
        tick()
        local gap = D.MM_GAP * panel._dS
        local r = pod()
        local edge = panel.x + r.x + r.W
        check(panel._dId == "D" and panel._dVar == "full" and panel._dShift > 0 and math.abs(edge - (mm.x - gap)) < 1,
            "(dash-d-minimap) D's right pod moves left of the minimap, MM_GAP apart (right edge " .. edge
                .. ", minimap x " .. mm.x .. ")")
        mm.x, mm.w = 700, 1212
        tick()
        r = pod()
        edge = r and (panel.x + r.x + r.W)
        check(panel._dVar == "fold" and edge and math.abs(edge - (mm.x - gap)) < 1 and not D.sideOverlap(panel),
            "(dash-d-minimap) a minimap too wide for both pods folds the right pod into the pill, left of the minimap ("
                .. tostring(panel._dVar) .. " " .. tostring(edge) .. ")")
        mm.x, mm.w = 200, 1712
        tick()
        r, lp = pod(), pod("bl")
        check(panel._dVar == "fold" and r.x >= lp.x + lp.W + gap - 1,
            "(dash-d-minimap) a minimap wider still: the pill stops right of the left pod instead of covering it ("
                .. r.x .. " vs " .. (lp.x + lp.W) .. ")")
        mm.shown = false
        tick()
        r = pod()
        check(panel._dVar == "full" and panel._dShift == 0 and panel.x + r.x + r.W == home,
            "(dash-d-minimap) closing the minimap puts the right pod back in the corner")
        TestMiniMaps[0] = nil
        tick()
        useTheme(5)
        check(rawget(panel, "onRightMouseDown") == nil and panel.consume == true,
            "(dash-d-gap) back on A: right clicks are eaten again and the whole panel takes the mouse")
    end

    -- (dash-sidebar) 原版左側欄長到儀表的高度（小畫面、大字級）：置中款左右各讓出側欄寬，D 款左塊從側欄右邊開始；
    -- 側欄短或藏起來就照舊。違規證明（temp 鏡像）：sideBarInset 回 0 前兩條紅、arrange 不加 lx 第二條紅。
    do
        local sb = { x = 10, y = 10, w = 64, h = 1060, shown = true }
        function sb:isVisible() return self.shown end
        function sb:getX() return self.x end
        function sb:getY() return self.y end
        function sb:getWidth() return self.w end
        function sb:getHeight() return self.h end
        TestPlayerData[0] = { equipped = sb }
        viewportWidth = 1000
        useTheme(5)
        local clear = sb.x + sb.w + D.MM_GAP * panel._dS
        check(panel._dInset > 0 and panel.x >= clear - 1 and panel.x + panel.width <= 1000 - clear + 1,
            "(dash-sidebar) A on a 1000 wide screen stays clear of a full-height vanilla sidebar (x " .. panel.x
                .. ", clear " .. clear .. ")")
        useTheme(8)
        local lp
        for _, b in ipairs(panel._dTree) do if b.at == "bl" then lp = b.node end end
        clear = sb.x + sb.w + D.MM_GAP * panel._dS
        check(panel._dInset > 0 and panel.x + lp.x >= clear - 1 and not D.sideOverlap(panel) and panel._dVar == "full",
            "(dash-sidebar) D's left pod starts right of the vanilla sidebar and, with no minimap, both pods stay full"
                .. " and scale to fit (" .. (panel.x + lp.x) .. " vs " .. clear .. ", " .. tostring(panel._dVar) .. ")")
        sb.h = 500
        useTheme(5)
        local shortX = panel.x
        sb.h, sb.shown = 1060, false
        panel:applyLayout()
        check(panel._dInset == 0 and shortX == panel.x and panel.x < clear,
            "(dash-sidebar) a short or hidden sidebar leaves the layout alone (x " .. shortX .. "/" .. panel.x .. ")")
        TestPlayerData[0] = nil
        viewportWidth = 1920
        panel:applyLayout()
    end

    -- 復古款：鍵的按下／盲蓋、R2 檔位排、長字縮短、每幀不讀車不配置
    local function rIdx(id)
        for i, t in ipairs(panel._rVar.targets) do if t.id == id then return i end end
    end
    useTheme(10)
    frames(1)
    local engI, radioI = rIdx("eng"), rIdx("radio")
    local downRun = panel._rDn[engI] == true and panel._rLit[engI] == true
    V.run, V.started = false, false
    read()
    frames(1)
    local upOff = panel._rDn[engI] == false
    V.radio = false
    read()
    tick()
    frames(1)
    check(panel._dId == "R1" and downRun and upOff and panel._rOn[radioI] == "blind" and not panel._dKeys.radio.visible,
        "(dash-r1-keys) R1: engine key down and lit while running, up when off; no radio = blind cap, not clickable")
    resetV()
    read()
    -- 顯示單位（Units）：新儀表的現速與單位字跟著英制換（A、R1）；R1 換 mph 錶面（指針滿格 80 mph，公里 120）
    do
        local T = D.TXT
        opts:getOption("Units"):setValue(2)
        opts:apply()
        tick()
        local u = read()
        local r1 = T.spd(panel, u) == "29" and T.unit(panel) == "mph" and panel._rUnit == "mph"
            and panel._rVar.faces.mph ~= nil
        useTheme(5)
        u = read()
        local a = T.spd(panel, u) == "29" and T.unit(panel) == "mph"
        opts:getOption("Units"):setValue(1)
        opts:apply()
        useTheme(10)
        u = read()
        check(r1 and a and T.spd(panel, u) == "47" and T.unit(panel) == "km/h" and panel._rUnit == "kmh",
            "(dash-units) imperial shows 47 km/h as 29 mph on A and R1, R1 swaps to the mph dial; metric restores km/h")
        -- 選擇視窗的單位預覽（1207j）：preview.units 先於存檔的公制，面板重排就換；清掉 preview 回存檔
        D.preview = { style = 10, units = 2 }
        panel:applyLayout()
        u = read()
        local pv = T.spd(panel, u) == "29" and T.unit(panel) == "mph" and MDAD.HUD.imperial() == true
        D.preview = nil
        panel:applyLayout()
        u = read()
        check(pv and T.spd(panel, u) == "47" and T.unit(panel) == "km/h" and MDAD.HUD.imperial() == false,
            "(dash-units) a picker preview of mph shows 29 mph while Units stays metric; clearing it restores km/h")
    end
    useTheme(11)
    local row = table.concat(panel._rG or {}, "")
    check(panel._dId == "R2" and row == "PRN1234", "(dash-r2-gears) R2 gear row shows P R N and the car's 4 forward gears ("
        .. row .. ")")
    local cut = D.Retro.fit(textManager, UIFont.Small, "abcdefghijklmnopqrstuvwxyz", 100, 1)
    local cutZh = D.Retro.fit(textManager, UIFont.Small, "自動駕駛中請稍候", 100, 1)
    check(cut == "abcdefghij..." and cutZh == "自動駕...",
        "(dash-r-fit) long LCD text shrinks to 0.8 then cuts on a UTF-8 boundary with ... (" .. tostring(cut) .. ", "
            .. tostring(cutZh) .. ")")
    -- 主鈕：完整字放不下時改用短字，不截尾（啟動與停止兩種都換）
    local mainI = rIdx("main")
    local keep = {}
    for _, k in ipairs({ "Start", "Stop", "HUDActionStart", "HUDActionStop" }) do
        keep[k] = texts["UI_MinidoracatAutoDrive_" .. k]
        texts["UI_MinidoracatAutoDrive_" .. k] = k:find("HUDAction") and "GO" or "START AUTODRIVE ON THIS ROUTE"
    end
    tick()
    check(panel._rLb[mainI].str == "GO", "(dash-r-fit) the main key falls back to the short action word instead of"
        .. " cutting the full one (" .. tostring(panel._rLb[mainI].str) .. ")")
    for k, v in pairs(keep) do texts["UI_MinidoracatAutoDrive_" .. k] = v end
    tick()
    -- 顯示幕標籤（R2）：標籤＋值放不下先一起縮到 0.8 倍內、再換短標籤、最後才拿掉；
    -- 檔位標籤靠右、往左加寬（四字放得下），放不下換短字，再不行就不顯示，不截成 "..."
    do
        local K, keepL = "UI_MinidoracatAutoDrive_", {}
        for _, k in ipairs({ "HUDCruiseCap", "DashCapS", "HUDGear", "DashGearS" }) do keepL[k] = texts[K .. k] or false end
        local function lay(cap, capS, gear, gearS)
            texts[K .. "HUDCruiseCap"], texts[K .. "DashCapS"] = cap, capS
            texts[K .. "HUDGear"], texts[K .. "DashGearS"] = gear, gearS
            useTheme(11)
            panel:applyLayout()
            tick()
            panel._capText = "50"
            D.Retro.texts(panel, panel._rVar, D.state(panel))
            local c, t
            for i, x in ipairs(panel._rVar.texts) do
                if x.id == "cap" then c = panel._rTx[i] elseif x.id == "tag" then t = panel._rTx[i] end
            end
            return c, t, D.LINE * panel._dS / textManager:getFontHeight(UIFont.Small)
        end
        local c, t, z0 = lay("ABCDEFGH", "CRZ", "MODEXYZ", "MOD")
        check(c.lbl == "ABCDEFGH" and c.str == "50" and c.lz < z0 * 0.99 and c.lz >= z0 * 0.8 - 1e-9
            and math.abs(c.z - c.lz) < 1e-6 and t.str == "MOD",
            "(dash-r-lbl) a label that just misses shrinks together with its value (<= 0.8x); a gear tag that would be"
                .. " cut uses the short word (" .. tostring(c.lbl) .. " " .. tostring(c.lz) .. "/" .. tostring(z0) .. ", "
                .. tostring(t.str) .. ")")
        c, t, z0 = lay("ABCDEFGHIJKLMNO", "CRZ", "MODE", "XX")
        check(c.lbl == "CRZ" and c.str == "50" and math.abs(c.lz - z0) < 1e-6 and t.str == "MODE",
            "(dash-r-lbl) a label too long even at 0.8x falls back to the short label at full size; a 4-letter gear"
                .. " tag fits the widened slot (" .. tostring(c.lbl) .. ", " .. tostring(t.str) .. ")")
        c, t = lay("ABCDEFGHIJKLMNO", "ABCDEFGHIJKLMNO", "MODEXYZ", "LONGERX")
        check(c.lbl == nil and c.str == "50" and t.str == nil,
            "(dash-r-lbl) when the short label does not fit either, the label goes and the value stays; a gear tag"
                .. " with no fitting short word is hidden, never cut to '...' (" .. tostring(c.lbl) .. ", "
                .. tostring(t.str) .. ")")
        for k, v in pairs(keepL) do texts[K .. k] = v or nil end
        useTheme(11)
        panel:applyLayout()
        tick()
    end
    for _, st in ipairs({ 10, 11 }) do
        useTheme(st)
        frames(2)
        vcalls, getTextCalls, panel.subDraws = 0, 0, 0
        collectgarbage("stop")
        local kb2 = collectgarbage("count")
        frames(200)
        local grew = collectgarbage("count") - kb2
        collectgarbage("restart")
        check(vcalls == 0 and getTextCalls == 0 and grew < 1 and panel.subDraws > 0,
            "(dash-prerender-pure) " .. panel._dId .. " 200 frames: 0 vehicle getters, 0 getText, "
                .. string.format("%.2f", grew) .. " KB, atlas drawn")
    end

    -- E 抽屜：預設打開；按「更多」收起並存進 modData，重建面板後讀回；收著時「更多」只看電池與車頭燈
    player._md = player._md or {}
    player._md.MDADDashDrawerShut = nil
    panel._dDrawer = nil
    useTheme(9)
    local openFirst = panel._dId == "E" and panel._dVar == "full"
    D.onKey(panel, panel._dKeys.more)
    local shut = panel._dVar == "drawer" and player._md.MDADDashDrawerShut == true
    panel._dDrawer = nil
    panel:applyLayout()
    local kept = panel._dVar == "drawer"
    D.onKey(panel, panel._dKeys.more)
    check(openFirst and shut and kept and panel._dVar == "full" and player._md.MDADDashDrawerShut == false,
        "(dash-e-drawer) E drawer opens by default, More closes it into modData, a rebuilt panel keeps it, More reopens")
    local G = D.Modern.moreGrade
    check(G({ bat = "warn", lamp = "bad" }) == "bad" and G({ bat = "bad", lamp = "on" }) == "bad"
        and G({ bat = "warn", lamp = "on" }) == "warn" and G({ bat = "ok", lamp = "off", door = "off" }) == nil,
        "(dash-e-more) closed-drawer More badge: headlight fault or dead battery = fault, low battery = warn, doors ignored")
    -- (dash-route-bar) E 款航線進度（1212a M10）：分母是這一站看過的最大剩餘距離，1000→500→0 公尺＝0／0.5／1；
    -- 估計暫時缺值（重算剖面那幾輪）保留上一輪；換站從 0 重來、停止清掉。
    do
        local savedActive, savedEta, savedDist = state.active, state.eta, state.etaDist
        state.active, state.eta = true, 120
        local seen = {}
        for i, d in ipairs({ 1000, 500, 0, -1 }) do
            state.etaDist = d >= 0 and d or nil
            tick()
            seen[i] = panel._dRoute
        end
        panel._dRouteStop = "previous stop"
        state.etaDist = 800
        tick()
        local nextStop = panel._dRoute
        -- (dash-route-bar-target) 1212b D：單站（無 stopId）換目標，進度歸零且分母不殘留舊值
        state.etaGoal, state.targetGoal, state.etaDist = "g:1", "g:1", 1000
        tick()
        state.etaDist = 500
        tick()
        local midSingle = panel._dRoute
        state.etaGoal, state.targetGoal, state.etaDist = "g:2", "g:2", 400
        tick()
        local afterTarget, maxAfterTarget = panel._dRoute, panel._dRouteMax
        -- (dash-route-bar-stale) 1212b D：換目標同一個 refresh 裡 ETA 還是舊目標距離，分母不得被舊值墊高
        state.targetGoal = "g:3"
        state.etaGoal, state.etaDist = "g:2", 900
        tick()
        local staleMax, staleRoute = panel._dRouteMax, panel._dRoute
        state.etaGoal, state.etaDist = "g:3", 300
        tick()
        local freshMax, freshRoute = panel._dRouteMax, panel._dRoute
        state.etaGoal, state.targetGoal = nil, nil
        state.active = false
        tick()
        check(seen[1] == 0 and seen[2] == 0.5 and seen[3] == 1 and seen[4] == 1 and nextStop == 0
            and panel._dRoute == nil,
            "(dash-route-bar) E's route bar goes 0/0.5/1 over 1000/500/0 m, holds through a missing estimate, "
                .. "restarts at the next stop and clears when stopped (got " .. tostring(seen[1]) .. ","
                .. tostring(seen[2]) .. "," .. tostring(seen[3]) .. "," .. tostring(seen[4]) .. ","
                .. tostring(nextStop) .. "," .. tostring(panel._dRoute) .. ")")
        check(midSingle == 0.5 and afterTarget == 0 and maxAfterTarget == 400,
            "(dash-route-bar-target) changing destination without a stopId resets progress and max distance (got mid="
                .. tostring(midSingle) .. ", after=" .. tostring(afterTarget) .. ", max=" .. tostring(maxAfterTarget) .. ")")
        check(staleMax == nil and staleRoute == nil and freshMax == 300 and freshRoute == 0,
            "(dash-route-bar-stale) a stale ETA from the previous target on the switch refresh does not inflate the new denominator (got stale="
                .. tostring(staleMax) .. "/" .. tostring(staleRoute) .. ", fresh=" .. tostring(freshMax) .. "/" .. tostring(freshRoute) .. ")")
        state.active, state.eta, state.etaDist = savedActive, savedEta, savedDist
        tick()
    end
    useTheme(5)

    -- Tesla 儀表顯示中：新儀表讓位給 FSD 卡片路徑，原版儀表不被設回可見
    MinidoracatTeslaAPI = { hudRect = function() return 684, 968, 506, 112, true end }
    dash.visible = false
    tick()
    check(not panel._dash and dash.mdadHidden == nil and dash.visible == false,
        "(dash-tesla) a Tesla dashboard takes over; leaving the new dashboard does not show the vanilla one")
    MinidoracatTeslaAPI = nil
    dash.visible = true -- 原版上車處理器（setVehicle）把原版儀表設回可見
    fire(Events.OnEnterVehicle, player)
    check(panel._dash and dash.visible == false,
        "(dash-tesla) from a Tesla into a regular car: the enter-vehicle event hides the vanilla dashboard on the spot")
    -- 實際流程：下了 Tesla 走一段（10Hz 已清掉 _tsX、原版儀表不在場）才上一般車；原版 addToUIManager 延到下一幀，
    -- 上車事件當下原版儀表還不在 UIManager（Java UIManager.AddUI 只排進 toAdd）
    MinidoracatTeslaAPI = { hudRect = function() return 684, 968, 506, 112, true end }
    tick()
    local inFsd = panel._tsX ~= nil and not panel._dash
    MinidoracatTeslaAPI = nil
    player._vehicle, dash.vehicle, dash.inManager = nil, nil, false
    tick()
    tick()
    local walked = panel._tsX == nil
    player._vehicle, dash.vehicle, dash.visible = dv, true, true
    fire(Events.OnEnterVehicle, player)
    dash.inManager = true
    check(inFsd and walked and panel._dash and dash.visible == false,
        "(dash-tesla) out of a Tesla, on foot, then into a regular car: the enter-vehicle event hides the vanilla dashboard")

    -- 樣式選擇視窗開著時換到乘客座（不發 OnExitVehicle）：HUD 不在駕駛座那支替它關窗＝取消
    local closedPn
    MDADDashPicker = { close = function(pn) closedPn = pn end }
    dv.isDriver = function() return false end
    tick()
    MDADDashPicker = nil
    dv.isDriver = function(_, pl) return pl._vehicle == dv end
    tick()
    check(closedPn == panel.playerNum,
        "(dash-pick-seat) moving to a passenger seat with the style picker open closes it (= cancel)")

    -- 隱藏全部 UI／手把開物品欄（原版儀表被移出 UIManager）
    ISUIHandler.allUIVisible = false
    tick()
    local hidden = not panel.visible and dash.visible == false
    ISUIHandler.allUIVisible = true
    dash.visible = true
    tick()
    check(hidden and panel.visible and dash.visible == false, "(dash-uihide) hidden with the UI, back without the vanilla one")
    -- 別人直接藏（ISUIHandler.setVisibleAllUI(false) 只逐一 setVisible(false)、不改 allUIVisible）：新儀表模式下
    -- 原版儀表本來就藏著、沒有別的訊號，HUD 不得自己打開；別人設回可見後照常更新
    panel:setVisible(false)
    tick()
    tick()
    local stayed = not panel.visible
    panel:setVisible(true)
    tick()
    check(stayed and panel.visible and dash.visible == false,
        "(dash-uihide) hidden directly by someone else stays hidden until they show it again")
    dash.inManager = false
    tick()
    local gone = not panel.visible
    dash.inManager = true
    tick()
    check(gone and panel.visible, "(dash-joypad) vanilla dashboard out of UIManager hides the new one; back shows it")

    -- 16 語字寬：換成遊戲字型與真翻譯再排一次（scripts/dash_width.lua）
    dofile("scripts/dash_width.lua").gate({ panel = panel, D = D, tm = textManager, check = check, tick = tick,
        zonesOk = zonesOk, useTheme = useTheme, setViewport = function(w) viewportWidth = w end })
    fontProfile(19)
    -- 畫過的每一張貼圖都在 MOD 樹裡（假 getTexture 什麼路徑都回一張圖，打錯名字離線看不出來）
    local missing = {}
    for path in pairs(texture.paths) do
        local f = io.open("MOD/MinidoracatAutoDriveFor42/Contents/mods/MinidoracatAutoDriveFor42/42/" .. path, "rb")
        if f then f:close() else missing[#missing + 1] = path end
    end
    table.sort(missing)
    check(#missing == 0 and next(texture.paths) ~= nil, "(dash-tex) every texture the dashboards asked for exists ("
        .. #missing .. " missing: " .. table.concat(missing, ", ") .. ")")

    -- 選回金屬：原版還原、熱區還原
    useTheme(1)
    check(not panel._dash and dash.visible and dash.mdadHidden == nil and panel.y == metalY
        and panel.zombieButton.prerender == zombiePre and rawget(panel.volumeSlider, "prerender") == nil
        and panel.onRightMouseDown == nil and not panel._dKeys.eng.visible,
        "(dash-takeover) back to metal restores the vanilla dashboard, the 7px inset and the children")

    player._vehicle = savedVeh
    player.getInventory, player.playSound = nil, nil
    panel.javaObject.DrawText, panel.javaObject.setConsumeMouseEvents = savedDrawText, nil
    panel.javaObject.DrawSubTextureRGBA = nil
    textManager.getFontHeight, textManager.MeasureStringX, getTexture, getCore = savedFH, savedMS, savedTex, savedCore
    UIFont.Large = nil
    ISButton.isButton, ISButton.updateTooltip, ISButton.getAbsoluteY = nil, nil, nil
    ISPanel.drawTextureScaled, ISPanel.getMouseY, ISPanel.getAbsoluteY = nil, nil, savedPanelAbsY
    dash.javaObject, dash.isVisible, dash.setVisible = nil, nil, nil
    UIManager, VehicleUtils, ISVehicleMenu, ISVehiclePartMenu, ISRadioWindow = nil, nil, nil, nil, nil
    getGameSpeed, setGameSpeed, getSoundManager, BaseVehicle, getPerformance = nil, nil, nil, nil, nil
    Keyboard, KeybindId, getKeyName = nil, nil, nil
    -- 遊戲裡儀表檔比 HUD 早載入、之後不會消失；(mm-ids-unchanged) 重註冊時放回來，驗齒輪視窗也有各款色調
    MDADDashForOptions, MDADDash, MDADDashKey = MDADDash, nil, nil
    tick()
end
check(panel._capLabelY < panel._capValueY and panel._capValueX == panel._capX
    and panel._timeLabelY == panel._capLabelY and panel._timeValueY == panel._capValueY
    and panel._timeValueX == panel._timeX and panel._timeX > panel._capX
    and panel._capValueY + textManager:getFontHeight(UIFont.Small) <= panel._dividerY,
    "full layout stacks name over value for both cruise and drive time inside the top row")
local speedReads = getters.speed
nowMs = nowMs + 100
panel:update()
checkEq(getters.speed, speedReads, "under 250ms reuses Java getter cache")
nowMs = nowMs + 200
panel:update()
checkEq(getters.speed, speedReads + 1, "after 250ms refreshes Java getters")

local renderSpeedReads = getters.speed
local renderTextReads = getTextCalls
local renderMeasureReads = measureCalls
panel.firstRect = nil
panel:prerender()
checkEq(getters.speed, renderSpeedReads, "prerender performs no vehicle getter")
checkEq(getTextCalls, renderTextReads, "prerender performs no translation lookup")
checkEq(measureCalls, renderMeasureReads, "prerender performs no text measurement")
check((panel.rects or 0) > 0 and (panel.textDraws or 0) > 0, "metal HUD draws background and cache")
check(panel.firstRect and panel.firstRect.x == 6 and panel.firstRect.y == 0
    and math.abs(panel.firstRect.r - 0.353) < 0.001,
    "metal background begins with vanilla #5A5A5A chamfer")

-- 金屬背景是與原版 dashboard 對齊的像素契約：外緣 #5A5A5A 三段由外往內，
-- 主色 #343434 再疊三段做出 6px chamfer，最後一條高光、一條陰影。
-- do block 讓量測用的 local 不佔主 chunk 的活躍 slot。
do
    local bands = {}
    function panel:drawRect(x, y, w, h, a, r, g, b)
        bands[#bands + 1] = { x, y, w, h, a, r, g, b }
    end
    panel:drawBackground()
    panel.drawRect = nil
    local pw, ph = panel.width, panel.height
    local edge, face = 0.353, 0.204
    local expected = {
        { 6, 0, pw - 12, ph, 1.0, edge, edge, edge },
        { 3, 3, pw - 6, ph - 6, 1.0, edge, edge, edge },
        { 0, 6, pw, ph - 12, 1.0, edge, edge, edge },
        { 8, 2, pw - 16, ph - 4, 0.98, face, face, face },
        { 5, 5, pw - 10, ph - 10, 0.98, face, face, face },
        { 2, 8, pw - 4, ph - 16, 0.98, face, face, face },
        { 8, 2, pw - 16, 1, 0.72, 0.42, 0.42, 0.42 },
        { 8, ph - 4, pw - 16, 2, 0.88, 0.025, 0.025, 0.025 },
    }
    checkEq(#bands, #expected, "metal background draws exactly the measured chamfer bands")
    for i = 1, #expected do
        local got, want = bands[i], expected[i]
        local same = got ~= nil
        for k = 1, 8 do
            if not got or math.abs(got[k] - want[k]) > 0.001 then same = false end
        end
        check(same, "metal chamfer band " .. i .. " keeps vanilla geometry and colour")
    end
end

panel.vehicle = nil
panel:setHudVisible(true)
panel:prerender()
check(not panel.visible,
    "prerender nil-vehicle guard hides root, not only background")
panel.vehicle = vehicle
panel._forceRefresh = true
panel:update()

click(panel.gearButtons[1])
checkEq(state.gear, 1, "full gear button calls shared setGear")
local selectedBg = panel.gearButtons[1].backgroundColor
local normalBg = panel.gearButtons[2].backgroundColor
check(panel._gear == 1 and (
        selectedBg.r ~= normalBg.r or selectedBg.g ~= normalBg.g
        or selectedBg.b ~= normalBg.b or selectedBg.a ~= normalBg.a),
    "selected gear receives distinct RGBA visual state")
click(panel.cycleButton)
checkEq(state.gear, 2, "compact gear control calls shared cycleGear")
click(panel.zombieButton)
checkEq(state.prefs.zombie, false, "player-choice zombie pill toggles preference")
panel:refresh(nowMs)
checkEq(panel.zombieButton.tooltip,
    "ZSLOW: OFF\nSLOW ONLY, DODGE ON\nZ DETECT 2-48 BAND 3\nZ CAP OFF\nOTHER SAFETY\nTOGGLE",
    "disabled zombie tooltip says only its dedicated cap is removed")
policies.ZombieAreaSlowdown = MDAD.POLICY_FORCE_ON
-- 偏好先設回 true：政策鎖若失效，onZombie 會把它翻成 false，斷言才抓得到。
state.zombie = true
state.prefs.zombie = true
panel:refresh(nowMs)
check(panel.zombieButton.enable == false and panel.zombieButton.title == "Z LOCK ON",
    "forced policy disables pill and labels it locked")
check(panel.zombieButton.tooltip:find("Z CAPS 25/15/10", 1, true) ~= nil
    and panel.zombieButton.tooltip:find("LOCKED ON NOTE", 1, true) ~= nil,
    "forced-on zombie tooltip keeps strategy detail and explains the lock")
panel:onZombie()
checkEq(state.prefs.zombie, true, "locked pill cannot mutate player preference")
policies.ZombieAreaSlowdown = MDAD.POLICY_PLAYER
policies.CorpseSlowdown = MDAD.POLICY_FORCE_OFF
state.corpse = false
panel:refresh(nowMs)
checkEq(panel.corpseButton.tooltip,
    "CSLOW: LOCK OFF\nSLOW ONLY, DODGE ON\nC DETECT 2-48 BAND 3\nC CAP OFF\nOTHER SAFETY\nLOCKED OFF SAFETY",
    "forced-off corpse tooltip explains dedicated-cap cancellation and remaining safety")
policies.CorpseSlowdown = MDAD.POLICY_PLAYER
state.corpse = true

click(panel.actionButton)
checkEq(state.active, false, "action button calls shared toggle")
checkEq(panel.actionButton.title, "START", "inactive action changes to start")
state.startReason = "UI_MinidoracatAutoDrive_EngineOff"
panel:refresh(nowMs)
checkEq(panel._statusText, "ENGINE OFF", "inactive reason uses short HUD label")
checkEq(panel.actionButton.tooltip, "ENGINE REASON", "full reason remains tooltip")
checkEq(panel._capText, "30", "inactive HUD recomputes cap via Drive.effectiveCap")
-- 1224a Tesla 插著充電線（Drive.pluggedIn）：停用態有自己的短標籤，完整句子進 tooltip。違規證明：REASON_KEYS 拿掉那列＝紅。
texts.UI_MinidoracatAutoDrive_HUDStatusPluggedIn = "UNPLUG FIRST"
texts.UI_MinidoracatAutoDrive_PluggedIn = "CABLE SENTENCE"
state.startReason = "UI_MinidoracatAutoDrive_PluggedIn"
panel:refresh(nowMs)
check(panel._statusText == "UNPLUG FIRST" and panel.actionButton.tooltip == "CABLE SENTENCE",
    "plugged-in reason: own short label, full sentence in the tooltip (" .. tostring(panel._statusText) .. " / "
        .. tostring(panel.actionButton.tooltip) .. ")")
state.startReason = "UI_MinidoracatAutoDrive_EngineOff"
panel:refresh(nowMs)

-- 被迫停止的原因（1005h，Drive.hudStopReason）：停用態狀態列換成停止短標籤，狀態字與主鈕 tooltip＝完整原因＋停了多久
-- （整分鐘；不到一分鐘說「剛剛」）；沒列到的原因鍵退 other；紀錄沒了就回到啟動守門。
texts.UI_MinidoracatAutoDrive_HUDStatusStop_animal = "STOP ANIMAL"
texts.UI_MinidoracatAutoDrive_HUDStatusStop_other = "FORCE STOPPED"
texts.UI_MinidoracatAutoDrive_AnimalBlockStop = "ANIMAL SENTENCE"
texts.UI_MinidoracatAutoDrive_HUDStopAgo = "%1 MIN AGO"
texts.UI_MinidoracatAutoDrive_HUDStopJustNow = "JUST NOW"
state.stopKey, state.stopAgoMs = "UI_MinidoracatAutoDrive_AnimalBlockStop", 59999
panel:refresh(nowMs)
check(panel._statusText == "STOP ANIMAL" and panel.statusTip.visible
    and panel.statusTip.tooltip == "ANIMAL SENTENCE\nJUST NOW"
    and panel.actionButton.tooltip == "ANIMAL SENTENCE\nJUST NOW",
    "forced stop: short reason on the status, full reason and age on the status and the main button ("
        .. tostring(panel._statusText) .. " / " .. tostring(panel.statusTip.tooltip) .. ")")
state.stopAgoMs = 12 * 60000 + 59999
panel:refresh(nowMs)
checkEq(panel.statusTip.tooltip, "ANIMAL SENTENCE\n12 MIN AGO", "forced-stop age counts whole minutes")
state.stopKey = "UI_SomeAddon_CustomGate"
panel:refresh(nowMs)
checkEq(panel._statusText, "FORCE STOPPED", "an unmapped forced-stop reason falls back to the generic label")
-- 裝了地圖錶時的缺 GPS 原因（2026-10-06 使用者裁定）：被迫停止與原版 NeedGPS 同為「裝置失效」短標籤；
-- 停用態用自己的短標籤；完整原因句照樣進 tooltip。違規證明：HUD 表拿掉 NeedGPSOrWatch 任一列＝紅。
texts.UI_MinidoracatAutoDrive_HUDStatusStop_device = "STOP DEVICE"
texts.UI_MinidoracatAutoDrive_NeedGPSOrWatch = "NEED GPS OR WATCH SENTENCE"
texts.UI_MinidoracatAutoDrive_HUDStatusNoGPSOrWatch = "NO GPS/WATCH"
state.stopKey, state.stopAgoMs = "UI_MinidoracatAutoDrive_NeedGPSOrWatch", 1000
panel:refresh(nowMs)
check(panel._statusText == "STOP DEVICE" and panel.statusTip.tooltip == "NEED GPS OR WATCH SENTENCE\nJUST NOW",
    "watch-aware GPS reason: forced stop shows the device label and the full sentence ("
        .. tostring(panel._statusText) .. " / " .. tostring(panel.statusTip.tooltip) .. ")")
-- 1110c 自己的車低於地板／翻覆的交還：各有自己的短標籤（不退 other），完整原因句進 tooltip。
-- 違規證明：HUD.STOP_KEYS 拿掉 VehicleSunk 那列＝紅；兩列指到同一個標籤＝紅。
texts.UI_MinidoracatAutoDrive_HUDStatusStop_sunk = "STOP SUNK"
texts.UI_MinidoracatAutoDrive_HUDStatusStop_overturned = "STOP OVERTURNED"
texts.UI_MinidoracatAutoDrive_VehicleSunk = "SUNK SENTENCE"
state.stopKey, state.stopAgoMs = "UI_MinidoracatAutoDrive_VehicleSunk", 1000
panel:refresh(nowMs)
check(panel._statusText == "STOP SUNK" and panel.statusTip.tooltip == "SUNK SENTENCE\nJUST NOW",
    "body fault: a sunk handback shows its own label and the full sentence ("
        .. tostring(panel._statusText) .. " / " .. tostring(panel.statusTip.tooltip) .. ")")
state.stopKey = "UI_MinidoracatAutoDrive_VehicleOverturned"
panel:refresh(nowMs)
checkEq(panel._statusText, "STOP OVERTURNED", "body fault: an overturned handback shows its own label")
-- 1123e 煞車力接近零的交還：自己的短標籤與完整句（不退 other）。違規證明：HUD.STOP_KEYS 拿掉 BrakeFault 那列＝紅。
texts.UI_MinidoracatAutoDrive_HUDStatusStop_brake = "STOP BRAKES"
texts.UI_MinidoracatAutoDrive_BrakeFault = "BRAKE SENTENCE"
state.stopKey = "UI_MinidoracatAutoDrive_BrakeFault"
panel:refresh(nowMs)
check(panel._statusText == "STOP BRAKES" and panel.statusTip.tooltip == "BRAKE SENTENCE\nJUST NOW",
    "brake fault: a near-zero braking force handback shows its own label and the full sentence ("
        .. tostring(panel._statusText) .. " / " .. tostring(panel.statusTip.tooltip) .. ")")
-- 1224b 開著時有人插充電線而交還：沿用「請先拔線」短標籤（不退 other）。違規證明：HUD.STOP_KEYS 拿掉 PluggedIn 那列＝紅。
state.stopKey = "UI_MinidoracatAutoDrive_PluggedIn"
panel:refresh(nowMs)
check(panel._statusText == "UNPLUG FIRST" and panel.statusTip.tooltip == "CABLE SENTENCE\nJUST NOW",
    "plugged-in handback: keeps the unplug label and the full sentence ("
        .. tostring(panel._statusText) .. " / " .. tostring(panel.statusTip.tooltip) .. ")")
-- 1218 終點到不了（Driver Drive.KEY_END_STOP）：自己的短標籤與完整句（不退 other、不跟 stuck 共用）。
-- 違規證明：HUD.STOP_KEYS 拿掉 StopEndUnreachable 那列＝紅。
texts.UI_MinidoracatAutoDrive_HUDStatusStop_end = "STOP END"
texts.UI_MinidoracatAutoDrive_StopEndUnreachable = "END SENTENCE"
state.stopKey = "UI_MinidoracatAutoDrive_StopEndUnreachable"
panel:refresh(nowMs)
check(panel._statusText == "STOP END" and panel.statusTip.tooltip == "END SENTENCE\nJUST NOW",
    "end unreachable: the handback shows its own label and the full sentence ("
        .. tostring(panel._statusText) .. " / " .. tostring(panel.statusTip.tooltip) .. ")")
state.stopKey, state.stopAgoMs = nil, nil
state.startReason = "UI_MinidoracatAutoDrive_NeedGPSOrWatch"
panel:refresh(nowMs)
check(panel._statusText == "NO GPS/WATCH" and panel.actionButton.tooltip == "NEED GPS OR WATCH SENTENCE",
    "watch-aware GPS reason: start gate shows its own short label and keeps the sentence as tooltip ("
        .. tostring(panel._statusText) .. ")")
state.startReason = "UI_MinidoracatAutoDrive_EngineOff"
state.stopKey, state.stopAgoMs = nil, nil
panel:refresh(nowMs)
check(panel._statusText == "ENGINE OFF" and panel.statusTip.tooltip == "ENGINE REASON"
        and panel.actionButton.tooltip == "ENGINE REASON",
    "without a forced-stop record the status returns to the start gate (two-line status hangs the gate sentence)")

click(panel.collapseButton)
checkEq(player._md.MDADHudCollapsed, true, "collapsed state persists in player modData")
check(panel.actionButton.visible == false
    and not panel.themeButton.visible and not panel.voiceButton.visible
    and not panel.volumeSlider.visible,
    "collapsed mode is badge only: style/voice/volume hidden")
check(panel.collapseButton.visible and panel.collapseButton.title == "SHOW"
    and panel.collapseButton.x + panel.collapseButton.width <= panel.width,
    "collapsed badge keeps the expand control on itself")
-- 收合徽章：狀態燈＋現速＋純數字時間＋展開鈕；欄名省掉，時間欄仍以 "00:00:00"
-- 保留寬度，所以跨過一小時也不會推到 chevron 上。
do
    local clockW = textManager:MeasureStringX(UIFont.Small, "00:00:00")
    check(panel._timeX == nil
        and panel._timeValueX >= panel._speedX + textManager:MeasureStringX(UIFont.Medium, "120")
        and panel._timeValueX + clockW + 4 <= panel.collapseButton.x
        and panel._clockText == "--:--",
        "collapsed badge drops the column name and keeps the bare clock before the expand chevron")
end
click(panel.collapseButton)
checkEq(player._md.MDADHudCollapsed, false, "expand persists")
checkEq(panel.collapseButton.title, "HIDE", "expanded control shows the hide label")

-- 語音開關：點擊翻轉 option 並落盤；開啟瞬間試播 start 給玩家聽音量
local voiceOption = optionSets.MinidoracatAutoDrive:getOption("VoiceEnabled")
local voiceCallsBefore = #voiceCalls
click(panel.voiceButton)
check(voiceOption:getValue() == false and panel.voiceButton.title == "VOICE OFF"
    and #voiceCalls == voiceCallsBefore,
    "voice pill turns the option off, restyles, and plays nothing")
click(panel.voiceButton)
check(voiceOption:getValue() == true and panel.voiceButton.title == "VOICE ON"
    and voiceCalls[#voiceCalls] == "start@0",
    "voice pill turns the option on and previews the start line")
check(MDAD.HUD.voiceEnabled() == true and MDAD.HUD.voiceVolume() == 70,
    "voice accessors expose option state for MDAD_Voice")

-- 音量拉桿：拖曳中只改 option 值（不 apply／不落盤），放開才落盤＋試播 arrive；
-- 滾輪＝±5 且視同放開。
local volumeOption = optionSets.MinidoracatAutoDrive:getOption("VoiceVolume")
local saveBefore = optionSaveCalls
local layoutW = panel.width
local slider = panel.volumeSlider
slider.mouseX = 6 + slider:trackWidth() -- 拉到最右
slider:onMouseDown(0, 0)
check(slider.dragging and slider.captured and slider.value == 100
    and volumeOption:getValue() == 100 and optionSaveCalls == saveBefore,
    "mouse down jumps to the pointed value, captures, writes option without saving")
slider.mouseX = 6 + math.floor(slider:trackWidth() / 2)
slider:onMouseMove(0, 0)
check(slider.value == 50 and volumeOption:getValue() == 50 and optionSaveCalls == saveBefore
    and panel.width == layoutW,
    "dragging updates value in 5-steps without saving or relayout")
slider:onMouseUp(0, 0)
check(not slider.dragging and not slider.captured and optionSaveCalls == saveBefore + 1
    and voiceCalls[#voiceCalls] == "arrive@0" and MDAD.HUD.voiceVolume() == 50,
    "mouse up persists once and previews the short arrive line")
slider:onMouseWheel(-1)
check(slider.value == 55 and volumeOption:getValue() == 55 and optionSaveCalls == saveBefore + 2,
    "wheel up steps +5 and persists")
slider:onMouseWheel(1)
check(slider.value == 50 and optionSaveCalls == saveBefore + 3, "wheel down steps -5")
slider.value = 100
slider:onMouseWheel(-1)
checkEq(slider.value, 100, "wheel cannot exceed 100")
slider.value = 0
slider:onMouseWheel(1)
checkEq(slider.value, 0, "wheel cannot go below 0")
voiceOption:setValue(false)
local voiceCallsMuted = #voiceCalls
panel:refresh(nowMs)
slider:onMouseWheel(-1)
checkEq(#voiceCalls, voiceCallsMuted, "volume preview stays silent while voice is off")
voiceOption:setValue(true)
do
    local oldPending, oldVolume = MDAD.Drive.isPausePending, MDAD.HUD.voiceVolume()
    MDAD.Drive.isPausePending = function() return true end
    panel:refresh(nowMs)
    local count = #voiceCalls
    panel:onVolume(35, true)
    checkEq(#voiceCalls, count, "待暫停通知未播完：調音量不以試聽蓋掉通知")
    click(panel.voiceButton)
    click(panel.voiceButton)
    checkEq(#voiceCalls, count, "待暫停通知未播完：重開語音不以試聽蓋掉通知")
    MDAD.Drive.isPausePending = function() return false end
    count = #voiceCalls
    panel:onVolume(oldVolume, true)
    checkEq(#voiceCalls, count + 1, "沒有待暫停通知時保留原本音量試聽")
    MDAD.Drive.isPausePending = oldPending
end
-- 改道鈕（2026-09-02 車陣策略）：只在「煞停等待」出現、接在狀態字後、點了走 Drive.requestDetour
check(not panel.detourButton.visible, "detour button hidden while inactive")
state.active, state.startReason = true, nil
state.token = "follow"
panel:refresh(nowMs)
check(not panel.detourButton.visible, "detour button hidden while following")
state.token = "blocked"
panel:refresh(nowMs)
check(panel.detourButton.visible and panel.detourButton.title == "REROUTE"
    and panel.detourButton.x == panel._statusX + math.ceil(#panel._stateText * 9 * panel._stateZoom) + 4
    and panel.detourButton.x + panel.detourButton.width + 4 <= panel._speedX
    and panel.detourButton.y >= 0,
    "blocked status shows the reroute pill right after the status text, before the speed column")
click(panel.detourButton)
check(detourCalls == 1 and not panel.detourButton.visible and panel._statusText == "FOLLOW",
    "reroute click asks the driver once and the pill disappears once unblocked")
state.token = "blocked"
panel:refresh(nowMs)
click(panel.collapseButton)
check(not panel.detourButton.visible, "collapsed badge never shows the reroute pill")
click(panel.collapseButton)
panel:refresh(nowMs)
check(panel.detourButton.visible, "expanding restores the reroute pill while still blocked")
state.token = "follow"
-- 卡頓降速（0925）：滑過狀態字看原因。只在 lowfps 出現、蓋在狀態字上、不畫東西，
-- tooltip 帶即時幀時／FPS／實際與設定視距＋門檻；收合時不出現。
MDAD.Drive.lowFpsInfo = function() return 60, 27.4, 120, 30 end
texts.UI_MinidoracatAutoDrive_HUDLowFpsTip = "%1|%2|%3|%4|%5|%6"
panel:refresh(nowMs)
check(not panel.statusTip.visible, "status tip hidden while following")
state.token = "lowfps"
panel:refresh(nowMs)
check(panel.statusTip.visible and panel.statusTip.x == panel._statusX
    and panel.statusTip.width == panel._tripMaxW
    and panel.statusTip.tooltip == "60|17|27|120|30|33",
    "low-fps status shows a hover tip over the status text with live numbers and the threshold")
click(panel.collapseButton)
panel:refresh(nowMs)
check(not panel.statusTip.visible, "collapsed badge never shows the low-fps tip")
click(panel.collapseButton)
panel:refresh(nowMs)
check(panel.statusTip.visible, "expanding restores the low-fps tip")
state.token = "follow"
panel:refresh(nowMs)
check(not panel.statusTip.visible, "low-fps tip disappears when the status clears")
-- 降速說明（0925）：巡航上限滑過看明細（極速／伺服器／檔位／巡航／目標／主因／彎道／可視）；
-- 目標低於巡航 70% 持續 2 秒才把狀態字換成短原因（琥珀），恢復 1 秒後換回。收合不顯示。
do
    local info = { 120, 120, nil, 18, "curve-coast", 25, 104 }
    MDAD.Drive.speedInfo = function() return info[1], info[2], info[3], info[4], info[5], info[6], info[7], info[8], info[9] end
    texts.UI_MinidoracatAutoDrive_HUDStatusSlow_curve = "CORNER"
    state.token, state.cap = "follow", 120
    local t0 = nowMs
    panel:refresh(t0)
    check(panel.capTip.visible and tostring(panel.capTip.tooltip):sub(1, 45) == "120 km/h|120|--|120 km/h|18 km/h|CURVE|25|104",
        "cruise-limit hover shows the speed breakdown (" .. tostring(panel.capTip.tooltip) .. ")")
    check(panel._statusText == "FOLLOW", "slow status waits before replacing the normal status")
    -- 巡航上限畫成立體按鈕：欄名／數值由按鈕畫，面板不重畫（否則按鈕底色蓋住面板的字）
    local capDraws, chipDraws = 0, 0
    local panelDraw, chipDraw = panel.drawText, panel.capTip.drawText -- 實例欄位是 HUD.zoomText（側翼縮小字），用完放回
    panel.drawText = function(_, text) if text == panel._capText then capDraws = capDraws + 1 end end
    panel:prerender()
    panel.drawText = panelDraw
    panel.capTip.drawText = function() chipDraws = chipDraws + 1 end
    panel.capTip:render()
    panel.capTip.drawText = chipDraw
    check(capDraws == 0 and chipDraws == 2 and panel.capTip.valueText == panel._capText,
        "cruise-limit button draws its own label and value (" .. capDraws .. "/" .. chipDraws .. ")")
    panel:refresh(t0 + 2100)
    check(panel._statusText == "CORNER" and panel.statusTip.visible
        and panel.statusTip.tooltip == panel.capTip.tooltip,
        "held slowdown shows the short reason and the same breakdown on the status")
    info[4] = 110
    panel:refresh(t0 + 2400)
    check(panel._statusText == "CORNER", "brief recovery keeps the reason (no flicker)")
    panel:refresh(t0 + 3500)
    check(panel._statusText == "FOLLOW" and not panel.statusTip.visible, "recovered speed restores the normal status")
    click(panel.collapseButton)
    panel:refresh(t0 + 3700)
    check(not panel.capTip.visible, "collapsed badge never shows the speed breakdown")
    click(panel.collapseButton)
    panel:refresh(t0 + 3900)
    -- 固定顯示：點巡航上限切換、存 modData；減速項（壓在巡航以下）與有餘裕項顏色不同；
    -- 收合或再點一下就不畫。
    panel:refresh(t0 + 4200)
    click(panel.speedButton)
    panel:refresh(t0 + 4500)
    local rows = panel._pinRows
    check(panel._speedPin and optionSets.MinidoracatAutoDrive:getOption("SpeedDetails"):getValue() == true
        and rows ~= nil and #rows == 10,
        "the gauge button turns on the speed details option")
    check(panel.speedButton.textColor and panel.speedButton.textColor.g > panel.speedButton.textColor.r,
        "speed-details button shows its on state in green like the other toggles")
    check(rows and rows[6][2] == "25" and rows[6][3] == rows[10][3] and rows[6][3] ~= rows[1][3],
        "a limit below the cruise limit is drawn as a slowdown, unlike headroom")
    check(rows[4][2] == "GEARMAX" and rows[4][3] == rows[2][3] and rows[8][2] == "NOLIMIT",
        "MAX gear shows no gear limit, and no obstacle factor shows none")
    info[8], info[9] = 25, "zombie"
    panel:refresh(t0 + 4520)
    rows = panel._pinRows
    check(rows[8][2] == "25/" .. texts.UI_MinidoracatAutoDrive_HUDStatusSlow_zombie and rows[8][3] == rows[6][3],
        "obstacle/zombie factor shows its speed and category as a slowdown (" .. tostring(rows[8][2]) .. ")")
    -- 動物／玩家擋路的 cap 理由碼各自歸類，不落到 other
    for _, case in ipairs({ { "animal-stop", "animal" }, { "animal-crawl", "animal" }, { "animal-gentle", "animal" },
            { "player-stop", "player" } }) do
        info[8], info[9] = 25, case[1]
        panel:refresh(t0 + 4520)
        checkEq(panel._pinRows[8][2], "25/" .. texts["UI_MinidoracatAutoDrive_HUDStatusSlow_" .. case[2]],
            case[1] .. " factor is categorised as " .. case[2])
    end
    -- (speed-cat-unmapped) 1212 M3 + 1212b K：Driver 實際會送的理由碼各歸到它真正的類別，不落到 other（安全減速）
    for _, case in ipairs({ { "start-near", "dodge" }, { "ramp", "road" }, { "lag", "dodge" }, { "proof-tight", "dodge" }, { "cut", "dodge" },
            { "blocked-approach", "dodge" }, { "curve", "curve" }, { "summon-zombie", "zombie" },
            { "dodge-next", "dodge" }, { "dodge-entry", "dodge" }, { "arrive", "plan" }, { "summon-approach", "plan" },
            { "tow-exit", "tow" } }) do
        info[8], info[9] = 25, case[1]
        panel:refresh(t0 + 4520)
        checkEq(panel._pinRows[8][2], "25/" .. texts["UI_MinidoracatAutoDrive_HUDStatusSlow_" .. case[2]],
            "(speed-cat-unmapped) " .. case[1] .. " factor is categorised as " .. case[2])
    end
    info[8], info[9] = nil, nil
    -- (pin-why-short) 主因全文超出框內寬：答案卡改短類別字，全文仍在巡航上限 tooltip
    do
        local longWhy = string.rep("A", 120)
        texts.UI_MinidoracatAutoDrive_SlowWhy_curve = longWhy
        panel:refresh(t0 + 4530)
        local why = panel._pinRows[10][2]
        check(why == texts.UI_MinidoracatAutoDrive_HUDStatusSlow_curve
            and panel._pinWhyX + #why * 7 <= panel._pinW - 24 and panel.capTip.tooltip:find(longWhy, 1, true),
            "(pin-why-short) a main reason wider than the box falls back to the short category; the full text stays in the tooltip ("
                .. tostring(why) .. ")")
        texts.UI_MinidoracatAutoDrive_SlowWhy_curve = "CURVE"
        panel:refresh(t0 + 4540)
        checkEq(panel._pinRows[10][2], "CURVE", "(pin-why-short) a main reason that fits stays in full")
    end
    -- (pin-units) 單位只寫在答案卡，英制換算數值並寫 mph；數值欄不帶單位
    do
        local units = optionSets.MinidoracatAutoDrive:getOption("Units")
        units:setValue(2)
        panel:applyLayout()
        panel:refresh(t0 + 4550)
        local r = panel._pinRows
        check(panel._pinAnsR == " / " .. r[5][1] .. " 75 mph" and r[1][2] == "75"
            and r[9][2] == string.format("%d", math.floor(info[4] * 0.621371 + 0.5))
            and not r[1][2]:find("mph", 1, true),
            "(pin-units) imperial details convert values and write the unit once on the answer card ("
                .. tostring(panel._pinAnsR) .. " / " .. tostring(r[9][2]) .. ")")
        units:setValue(1)
        panel:applyLayout()
        panel:refresh(t0 + 4560)
        checkEq(panel._pinAnsR, " / " .. panel._pinRows[5][1] .. " 120 km/h", "(pin-units) metric answer card ends with km/h")
    end
    -- 伺服器速限 70：極速 70 的車實際只到 ~58（引擎以放大後車速對照極速），車輛列顯示換算值
    MDAD.Drive.serverSpeedLimit = function() return 70 end
    info[1] = 70
    panel:refresh(t0 + 4600)
    rows = panel._pinRows
    local real = tonumber(tostring(rows[1][2]):match("~(%d+)"))
    check(rows[2][2] == "70" and real and real >= 55 and real <= 61 and rows[1][3] == rows[2][3],
        "server speed limit row shows and the vehicle top speed is converted to what is reachable ("
            .. tostring(rows[1][2]) .. ")")
    MDAD.Drive.serverSpeedLimit = nil
    info[1] = 120
    info[6], info[4] = 200, 120
    panel:refresh(t0 + 4800)
    rows = panel._pinRows
    check(rows and rows[6][3] ~= rows[7][3] and rows[6][3] == rows[9][3] and rows[9][2] == "120"
        and rows[10][2] == "NONE" and rows[10][3] == rows[9][3],
        "a limit with headroom and a target at the cruise limit share the headroom color")
    -- 明細框是獨立頂層元素（畫在 HUD 範圍外實機不顯示）：可見性跟 HUD／收合／再點一下走
    local box = panel.pinBox
    local pinDraws = 0
    check(box and box.added and box.visible and box.y + box.height <= panel.y
        and box.x >= panel.x and box.x + box.width <= panel.x + panel.width,
        "pinned details are a separate box docked above the HUD")
    check(box.x == panel.x + panel._pinX and box.y == panel.y - box.height - 4,
        "four themes keep the old dock: above the HUD over the cruise column, 4px gap")
    -- 預設停靠也夾回這位玩家的畫面（上下分割的上半畫面不夠高）；放得下就不動
    local realTop = getPlayerScreenTop
    getPlayerScreenTop = function() return panel.y - 50 end
    panel:refresh(t0 + 4850)
    check(box.y == panel.y - 50, "the default dock is clamped to the top of the player's screen (" .. box.y .. ")")
    getPlayerScreenTop = realTop
    panel:refresh(t0 + 4900)
    check(box.y == panel.y - box.height - 4, "with room the default dock is not moved")
    box.drawTextRight = function() pinDraws = pinDraws + 1 end
    box:prerender()
    check(pinDraws == 7, "pinned details draw every limit row value (" .. pinDraws .. ")")
    -- (pin-answer-first) 答案卡（目前目標／巡航上限，下一行主因）是框裡最先畫的字，位置在所有限制列之上
    do
        local drawn, ys, rightY = {}, {}, math.huge
        box.drawText = function(_, s, _, y) drawn[#drawn + 1] = s; ys[#ys + 1] = y end
        box.drawTextRight = function(_, _, _, y) rightY = math.min(rightY, y) end
        box:prerender()
        box.drawText = nil
        local r = panel._pinRows
        check(drawn[1] == panel._pinAnsL and drawn[2] == r[9][2] and drawn[3] == " / " .. r[5][1] .. " 120 km/h"
            and drawn[4] == r[10][1] and drawn[5] == r[10][2] and ys[5] < rightY,
            "(pin-answer-first) the answer card (target / cruise limit, then main reason) is drawn first, above every limit row")
        box.drawTextRight = function() pinDraws = pinDraws + 1 end
    end
    click(panel.collapseButton)
    panel:refresh(t0 + 5000)
    check(box.visible, "the details window is separate: collapsing the HUD keeps it")
    click(panel.collapseButton)
    panel:refresh(t0 + 5200)
    panel:setHudVisible(false)
    check(not box.visible, "hiding the HUD hides the pinned details")
    panel:setHudVisible(true)
    -- 拖曳放開記住螢幕位置；之後 refresh 不再拉回停靠點，且夾回畫面內
    box.moving = true
    box:setX(40); box:setY(30)
    box:onMouseUpOutside(0, 0)
    panel:refresh(t0 + 5300)
    check(box.x == 40 and box.y == 30 and player._md.MDADHudSpeedBoxX == 40,
        "dragging the details window remembers its position")
    local realCore = getCore
    getCore = function() return { getScreenWidth = function() return 100 end,
        getScreenHeight = function() return 400 end } end
    panel:refresh(t0 + 5350)
    check(box.x == math.max(0, 100 - box.width) and box.y == 30, "remembered position is clamped back on screen")
    getCore = realCore
    -- 停止自駕時也看得到上限組成（目標／主因顯示未在自駕）
    state.active = false
    info[4], info[5], info[6], info[7] = nil, nil, nil, nil
    panel:refresh(t0 + 5400)
    rows = panel._pinRows
    check(panel.capTip.visible and box.visible and rows and rows[1][2] == "120" and rows[9][2] == "--"
        and rows[10][2] == "IDLE", "details stay available while auto-drive is stopped")
    state.active = true
    click(panel.capTip)
    panel:refresh(t0 + 5500)
    check(not panel._speedPin and optionSets.MinidoracatAutoDrive:getOption("SpeedDetails"):getValue() == false
        and not box.visible,
        "second click unpins the speed details")
    MDAD.Drive.speedInfo = nil
    state.cap = 50
end
-- 車輛極速低於檔位上限（2026-10-19 玩家回報：極速 65 的廂型車選 70 檔，直路貼著極速跑，主因卻寫「彎道」）：
-- 「被壓低」以巡航上限與車輛極速取小為準；貼著極速時主因寫極速、只有車輛列在限；真的被彎道壓低照舊標彎道。
do
    local info = { 65, 120, 70, 65, "curve-coast", 120, 86 }
    MDAD.Drive.speedInfo = function() return info[1], info[2], info[3], info[4], info[5], info[6], info[7] end
    state.token, state.cap = "follow", 70
    local t1 = nowMs + 20000
    click(panel.speedButton)
    panel:refresh(t1)
    panel:refresh(t1 + 2100)
    local rows = panel._pinRows
    check(rows and rows[10][2] == "VEHICLE" and rows[10][3] == rows[3][3] and rows[9][3] == rows[3][3]
        and rows[4][3] == rows[3][3] and rows[1][3] ~= rows[3][3],
        "(vmax-gear) at its own top speed below the gear limit: reason says top speed, only the vehicle row limits")
    -- 極速 20 的車（坦克類 MOD）選 70 檔：貼著極速也不把狀態字換成彎道減速
    info[1], info[4] = 20, 20
    panel:refresh(t1 + 2200)
    panel:refresh(t1 + 4400)
    check(panel._pinRows[10][2] == "VEHICLE" and panel._statusText == "FOLLOW",
        "(vmax-low) a slow vehicle at its top speed is not reported as slowed (" .. tostring(panel._statusText) .. ")")
    -- 同一台車被壓到 15：主因是彎道，但只低到極速的 75%，狀態字的 70% 門檻也以極速為準、不換字
    info[4] = 15
    panel:refresh(t1 + 4410)
    panel:refresh(t1 + 6600)
    check(panel._pinRows[10][2] == "CURVE" and panel._statusText == "FOLLOW",
        "(vmax-ratio) the slow-status threshold is 70% of the vehicle top speed, not of the gear limit ("
            .. tostring(panel._statusText) .. ")")
    -- 真的被彎道壓到 40：主因照舊是彎道，持續 2 秒換狀態字
    info[1], info[4] = 65, 40
    panel:refresh(t1 + 6700)
    panel:refresh(t1 + 8900)
    check(panel._pinRows[10][2] == "CURVE" and panel._statusText == "CORNER",
        "(vmax-curve) a real corner slowdown below the vehicle top speed still shows the corner reason")
    click(panel.speedButton)
    MDAD.Drive.speedInfo = nil
    state.cap = 50
end
-- 讓位狀態（2026-09-06）：按著＝「手動操作中」；放手後 hudState 第 6 值＝幾秒後恢復 → 倒數文案
state.token = "yield"
panel:refresh(nowMs)
checkEq(panel._statusText, "YIELD", "yield without countdown shows the manual-control label")
state.resumeIn = 2
panel:refresh(nowMs)
checkEq(panel._statusText, "RESUME IN 2 S", "yield countdown formats the seconds into the status text")
state.resumeIn = nil
-- 側向脫困進行中（1006；Drive.hudState 鍵 side）：專屬文字、與倒車脫困同色
do
    state.token = "unstick"
    panel:refresh(nowMs)
    local unstickColor = panel._statusColor
    state.token = "side"
    panel:refresh(nowMs)
    check(panel._statusText == "SIDE" and panel._statusColor == unstickColor,
        "side-escape token shows its own label in the unstick colour")
end
-- 調頭中（1013c；Drive.hudState 鍵 uturn／uturnslow）：原地調頭中／空間不足慢速調頭，專屬文字、與倒車脫困同色（車在動、不是卡住）
-- 違規證明：STATUS_KEYS 拿掉 uturnslow＝文字退成鍵名紅；statusColor 不認 uturn＝顏色紅。
do
    state.token = "unstick"
    panel:refresh(nowMs)
    local unstickColor = panel._statusColor
    state.token = "uturn"
    panel:refresh(nowMs)
    check(panel._statusText == "Turning in place" and panel._statusColor == unstickColor,
        "in-place U-turn token shows its own label in the unstick colour (" .. tostring(panel._statusText) .. ")")
    state.token = "uturnslow"
    panel:refresh(nowMs)
    check(panel._statusText == "Tight spot: slow turn" and panel._statusColor == unstickColor,
        "wide-arc U-turn token shows its own label in the unstick colour (" .. tostring(panel._statusText) .. ")")
end
-- 自動掛回三段（1017g；Drive.hudState 鍵 rehitchwait／rehitchfound／rehitchback）：等掛車帶倒數秒數（第 6 值）、找到掛車、
-- 倒車對準，專屬文字、與倒車脫困同色；倒數只給等掛車那段用。
-- 違規證明：STATUS_KEYS 拿掉 rehitchwait 或 refresh 不帶秒數＝文字紅；statusColor 不認 rehitchback＝顏色紅。
do
    state.token = "unstick"
    panel:refresh(nowMs)
    local unstickColor = panel._statusColor
    state.token, state.resumeIn = "rehitchwait", 12
    panel:refresh(nowMs)
    check(panel._statusText == "Awaiting trailer: 12 s" and panel._statusColor == unstickColor,
        "(rh-wait) rehitch wait shows the countdown in the unstick colour (" .. tostring(panel._statusText) .. ")")
    state.token = "rehitchfound"
    panel:refresh(nowMs)
    check(panel._statusText == "Trailer found" and panel._statusColor == unstickColor,
        "(rh-found) trailer-found token shows its own label (" .. tostring(panel._statusText) .. ")")
    state.token = "rehitchback"
    panel:refresh(nowMs)
    check(panel._statusText == "Backing to trailer" and panel._statusColor == unstickColor,
        "(rh-back) reversing-to-trailer token shows its own label (" .. tostring(panel._statusText) .. ")")
    state.resumeIn = nil
end
state.token = "follow"
panel:refresh(nowMs)
checkEq(panel._statusText, "FOLLOW", "countdown value is ignored outside yield")
state.active, state.startReason = false, "UI_MinidoracatAutoDrive_EngineOff"
panel:refresh(nowMs)

-- 行車時間（0908d，hudState 第 7 值）：格式進位、停用凍結、缺值退路，欄名固定不隨狀態改字，
-- 以及「每 250ms 換一次字串不得動到版面」這條硬契約。
do
    state.active, state.startReason, state.token = true, nil, "follow"
    local driveTimeLabel = panel._timeLabel
    state.elapsed = nil
    panel:refresh(nowMs)
    checkEq(panel._clockText, "--:--", "no drive on record shows the placeholder instead of a zero clock")
    state.elapsed = 0
    panel:refresh(nowMs)
    checkEq(panel._clockText, "00:00", "a fresh start reads zero, not the previous drive")
    state.elapsed = 605
    panel:refresh(nowMs)
    checkEq(panel._clockText, "10:05", "under an hour stays MM:SS with padded seconds")
    state.elapsed = 3599
    panel:refresh(nowMs)
    checkEq(panel._clockText, "59:59", "the last second under an hour is still MM:SS")
    local underHourWidth, underHourValueX = panel.width, panel._timeValueX
    state.elapsed = 3600
    panel:refresh(nowMs)
    checkEq(panel._clockText, "1:00:00", "crossing one hour switches to H:MM:SS")
    state.elapsed = 45296
    panel:refresh(nowMs)
    checkEq(panel._clockText, "12:34:56", "hours are unpadded, minutes and seconds padded")
    check(panel.width == underHourWidth and panel._timeValueX == underHourValueX,
        "the clock never relayouts: MM:SS and H:MM:SS share one reserved column")
    -- 位置：接在巡航欄之後、與巡航欄同兩列，且整欄停在主鈕與金屬控制方塊之前
    local capRight = math.max(
        panel._capX + textManager:MeasureStringX(UIFont.Small, panel._capLabel),
        panel._capValueX + textManager:MeasureStringX(UIFont.Small, panel._capText))
    local timeRight = math.max(
        panel._timeX + textManager:MeasureStringX(UIFont.Small, panel._timeLabel),
        panel._timeValueX + textManager:MeasureStringX(UIFont.Small, panel._clockText))
    check(panel._timeX >= capRight and panel._timeLabelY == panel._capLabelY
        and panel._timeValueY == panel._capValueY
        and timeRight <= panel.actionButton.x,
        "full metal: the drive-time column mirrors the cruise column and clears the action button")
    state.active, state.startReason = false, "UI_MinidoracatAutoDrive_EngineOff"
    panel:refresh(nowMs)
    check(panel._statusText == "ENGINE OFF" and panel._clockText == "12:34:56"
        and panel._timeLabel == driveTimeLabel,
        "stopping freezes the last drive time under the very same column name")
    state.elapsed = 0
    panel:refresh(nowMs)
    checkEq(panel._clockText, "00:00", "a completed zero-second drive is still a record")
    state.elapsed = 359999
    panel:refresh(nowMs)
    checkEq(panel._clockText, "99:59:59", "the last second before the ceiling is still a real duration")
    state.elapsed = 360000
    panel:refresh(nowMs)
    checkEq(panel._clockText, "100h+", "long drives use an explicit overflow marker, not a false duration")
    state.elapsed = math.huge
    panel:refresh(nowMs)
    checkEq(panel._clockText, "--:--", "non-finite elapsed time is refused, not rendered")
    state.elapsed = nil
    panel:refresh(nowMs)
    checkEq(panel._clockText, "--:--", "an inactive HUD with nothing on record shows the placeholder")
    state.elapsed = -1
    panel:refresh(nowMs)
    checkEq(panel._clockText, "--:--", "a negative elapsed value is refused, not rendered")
    state.active, state.startReason, state.token = true, nil, "follow"
    state.elapsed = 900
    panel:refresh(nowMs)
    checkEq(panel._clockText, "15:00", "restoring the full contract resumes the live clock")
    -- prerender 只畫快取：數值在 refresh 算好、欄名在 layout 算好，畫面路徑不得再 getText／量測
    local textsBefore, measuresBefore = getTextCalls, measureCalls
    panel:prerender()
    check(getTextCalls == textsBefore and measureCalls == measuresBefore,
        "prerender draws the cached column name and clock without translating or measuring")
    state.active, state.startReason = false, "UI_MinidoracatAutoDrive_EngineOff"
    state.elapsed = nil
    panel:refresh(nowMs)
end

-- 預計剩餘（1005i，hudState 之外另讀 Drive.etaSeconds）：自駕中才有估計；分鐘四捨五入、不到 1 分另寫、顯示上限 999；
-- 分鐘邊界前後各 10 秒遲滯；欄位接在行車時間後面、同兩列，整欄停在回家鈕／主鈕與金屬控制方塊之前，換字不動版面。
-- 違規證明：拿掉遲滯＝(eta-hyst) 紅；欄位 x 不加行車時間欄寬＝(eta-place) 紅；停用態沿用舊字＝(eta-idle) 紅。
do
    local fmt = MDAD.HUD.etaText
    checkEq(fmt(nil), nil, "(eta-fmt) no estimate gives no text")
    checkEq(fmt(-1), nil, "(eta-fmt) a negative estimate is refused")
    checkEq(fmt(math.huge), nil, "(eta-fmt) a non-finite estimate is refused")
    checkEq((fmt(0)), "< 1 min", "(eta-fmt) arriving now reads under a minute")
    checkEq((fmt(59)), "< 1 min", "(eta-fmt) 59 s is still under a minute")
    checkEq((fmt(60)), "~1 min", "(eta-fmt) a full minute")
    local text, shown = fmt(149)
    check(text == "~2 min" and shown == 2, "(eta-fmt) rounds to the nearest minute and reports it for the next round")
    checkEq((fmt(3900)), "~65 min", "(eta-fmt) an hour and more stays in minutes")
    checkEq((fmt(1e6)), "~999 min", "(eta-fmt) the reserved width caps the text at 999")
    -- 顯示 2 分時，估計在 80–160 秒（1:30–2:30 各外擴 10 秒）都不改字
    checkEq((fmt(84, 2)), "~2 min", "(eta-hyst) 84 s keeps the shown 2 minutes")
    checkEq((fmt(78, 2)), "~1 min", "(eta-hyst) 78 s leaves the band and reads 1 minute")
    checkEq((fmt(159, 2)), "~2 min", "(eta-hyst) 159 s keeps 2 minutes")
    checkEq((fmt(161, 2)), "~3 min", "(eta-hyst) 161 s moves on to 3 minutes")
    checkEq((fmt(52, 1)), "~1 min", "(eta-hyst) the last minute holds down to 50 s")
    checkEq((fmt(48, 1)), "< 1 min", "(eta-hyst) below 50 s it reads under a minute")
    checkEq((fmt(68, 0)), "< 1 min", "(eta-hyst) under-a-minute holds up to 70 s")
    checkEq((fmt(72, 0)), "~1 min", "(eta-hyst) past 70 s it reads a minute again")

    state.active, state.startReason, state.token = true, nil, "follow"
    state.eta = 119
    panel:refresh(nowMs)
    checkEq(panel._etaText, "~2 min", "(eta-live) the active HUD shows the estimate")
    state.eta = 84
    panel:refresh(nowMs)
    checkEq(panel._etaText, "~2 min", "(eta-hyst) the panel keeps the shown minute across refreshes")
    local width, valueX = panel.width, panel._etaValueX
    state.eta = 20
    panel:refresh(nowMs)
    check(panel._etaText == "< 1 min" and panel.width == width and panel._etaValueX == valueX,
        "(eta-place) a new estimate only changes the text, never the layout")
    -- 滑鼠提示（1005j）：沿路線還剩多遠；四捨五入到 10 公尺、滿 1 公里改用公里一位小數。
    -- 違規證明：提示區不加欄名寬／不跨兩列＝(eta-tip) 位置紅；公尺不取整＝(eta-tip-fmt) 紅。
    local tipFmt = MDAD.HUD.etaTipText
    checkEq(tipFmt(nil), nil, "(eta-tip-fmt) no distance gives no tooltip")
    checkEq(tipFmt(-1), nil, "(eta-tip-fmt) a negative distance is refused")
    checkEq(tipFmt(math.huge), nil, "(eta-tip-fmt) a non-finite distance is refused")
    checkEq(tipFmt(4), "0 m to go", "(eta-tip-fmt) metres round to the nearest 10")
    checkEq(tipFmt(994), "990 m to go", "(eta-tip-fmt) 994 m stays in metres")
    checkEq(tipFmt(995), "1.0 km to go", "(eta-tip-fmt) what would round to 1000 m switches to km")
    checkEq(tipFmt(12340), "12.3 km to go", "(eta-tip-fmt) kilometres keep one decimal")
    state.etaDist = 850
    panel:refresh(nowMs)
    local tip, fh = panel.etaTip, textManager:getFontHeight(UIFont.Small)
    check(tip.visible and tip.tooltip == "850 m to go" and tip.x == panel._etaX and tip.y == panel._etaLabelY
        and tip.height == panel._etaValueY - panel._etaLabelY + fh
        and tip.width == math.max(textManager:MeasureStringX(UIFont.Small, panel._etaLabel),
            textManager:MeasureStringX(UIFont.Small, panel._etaText)),
        "(eta-tip) full metal: hovering the whole estimate column (name and value) shows the distance left")
    panel:setCollapsed(true)
    panel:refresh(nowMs)
    check(not panel.etaTip.visible, "(eta-tip) the collapsed badge has no estimate column and no tooltip zone")
    panel:setCollapsed(false)
    panel:refresh(nowMs)
    local timeRight = panel._timeX + math.max(
        textManager:MeasureStringX(UIFont.Small, panel._timeLabel),
        textManager:MeasureStringX(UIFont.Small, "00:00:00"))
    local etaRight = panel._etaX + math.max(
        textManager:MeasureStringX(UIFont.Small, panel._etaLabel),
        textManager:MeasureStringX(UIFont.Small, getText("UI_MinidoracatAutoDrive_HUDEtaMinutes", "999")))
    local stopX = panel.homeButton.visible and panel.homeButton.x or panel.actionButton.x
    check(panel._etaLabel == "TIME LEFT" and panel._etaX >= timeRight
        and panel._etaLabelY == panel._capLabelY and panel._etaValueY == panel._capValueY
        and panel._etaValueX == panel._etaX and etaRight <= stopX,
        "(eta-place) full metal: the estimate column follows the drive time on the same two rows, clear of the buttons")
    state.eta = nil
    panel:refresh(nowMs)
    checkEq(panel._etaText, "--", "(eta-live) an active drive without an estimate yet shows the placeholder")
    check(not panel.etaTip.visible, "(eta-tip) no estimate yet, no tooltip zone")
    state.eta = 300
    state.active, state.startReason = false, "UI_MinidoracatAutoDrive_EngineOff"
    panel:refresh(nowMs)
    check(panel._etaText == "--" and panel._etaMin == nil and not panel.etaTip.visible,
        "(eta-idle) a stopped HUD shows no estimate, forgets the shown minute and drops the tooltip zone")
    state.eta, state.etaDist = nil, nil
end

-- 記下切換前的完整版可見性，讓下面那條斷言驗的是「換過去」而不只是「換過來」。
local fullLayoutShowedGears = panel.gearButtons[1].visible and not panel.cycleButton.visible

local options = optionSets.MinidoracatAutoDrive
check(type(options) == "table", "ModOptions namespace registered")
check(options:getOption("ShowTrajectory"):getValue() == true
    and options:getOption("TrajectoryWidth"):getValue() == 2,
    "trajectory options register visible=true and standard width defaults")
-- (mm-sections-4) 1212 H4：齒輪視窗拆成四個分類（駕駛／語音與暫停／顯示與外觀／診斷與回報），各自 owner、圖標與 order；
-- v1 不帶 actions／sliders 與主 MOD 版面欄位
do
    local P, ok = "MinidoracatAutoDriveFor42", true
    local want = {
        [P] = { "SectionDrive", "gauge", 15 }, [P .. ".voice"] = { "SectionVoice", "bell", 15.1 },
        [P .. ".display"] = { "SectionDisplay", "sidebar", 15.2 }, [P .. ".diag"] = { "SectionDiag", "document", 15.3 },
    }
    local n = 0
    for owner, spec in pairs(miniMapSections) do
        n = n + 1
        local w = want[owner]
        ok = ok and w ~= nil and spec.label == "UI_MinidoracatAutoDrive_" .. w[1] and spec.icon == w[2]
            and spec.order == w[3] and spec.group == "addon" and spec.lane == nil and spec.actions == nil
            and spec.sliders == nil and texts["UI_MinidoracatAutoDrive_" .. w[1]] ~= nil
    end
    check(ok and n == 4, "(mm-sections-4) MiniMap gets four sections (drive/voice/display/diag) with their own owner, icon and order 15..15.3")
end
-- 每個 tick／combo 的 default 必須等於 ESC 的預設——v5 的「重設此分類」跳過沒 default 的 tick，漏寫就會把開著的選項重設成 false。
do
    for _, spec in pairs(miniMapSections) do
        for i, tick in ipairs(spec.ticks or {}) do
            local id = tick.label:gsub("^UI_MinidoracatAutoDrive_", "")
            local esc = options:getOption(id)
            check(esc ~= nil and type(tick.default) == "boolean" and tick.default == esc.default,
                "tick " .. id .. " has an explicit default equal to the ESC default")
        end
        for i, combo in ipairs(spec.combos or {}) do
            local id = combo.label:gsub("^UI_MinidoracatAutoDrive_", "")
            local esc = options:getOption(id)
            check(esc ~= nil and combo.default == esc.default and #combo.items == #esc.items,
                "combo " .. id .. " mirrors the ESC default and item count")
        end
    end
    local theme, layout, scale = mm("combos", "HUDTheme"), mm("combos", "HUDLayout"), mm("combos", "HUDScale")
    local fsdO, fsdP = mm("combos", "FSDOpacity"), mm("combos", "FSDCardPos")
    check(#theme.items == 11 and theme.items[1] == "UI_MinidoracatAutoDrive_HUDThemeMetal"
        and layout.items[2] == "UI_MinidoracatAutoDrive_HUDLayoutCompact"
        and scale.items[1] == "UI_MinidoracatAutoDrive_HUDScale75"
        and theme.default == 1 and layout.default == 1 and scale.default == 2
        and #fsdO.items == 3 and fsdO.default == 1 and fsdO.tooltip == "UI_MinidoracatAutoDrive_FSDOpacity_tooltip"
        and #fsdP.items == 4 and fsdP.default == 1 and fsdP.tooltip == "UI_MinidoracatAutoDrive_FSDCardPos_tooltip"
        and miniMapSections["MinidoracatAutoDriveFor42.display"].combos[1] == theme,
        "HUD theme/layout/scale/FSD-opacity/FSD-position combos keep defaults 1/1/2/1/1; theme leads the display section")
end
-- (esc-titles) ESC 頁四組和齒輪分類用同一組帶「自駕：」的 Section* 鍵（原版 Mods 分頁是所有 MOD 一長串，1212e 改回）；匯出診斷是診斷組第一個
do
    local order = table.concat(options.order, " ")
    local titles = {}
    for _, row in ipairs(options.order) do
        if row:sub(1, 1) == "#" or row == "-" then titles[#titles + 1] = row end
    end
    checkEq(table.concat(titles, " "),
        "#UI_MinidoracatAutoDrive_SectionDrive - #UI_MinidoracatAutoDrive_SectionVoice - #UI_MinidoracatAutoDrive_SectionDisplay"
            .. " - #UI_MinidoracatAutoDrive_SectionDiag",
        "(esc-titles) ESC options get four titled groups that name the mod, separated by lines")
    check(order:find("#UI_MinidoracatAutoDrive_SectionDrive AutoDetour ", 1, true)
        and order:find("#UI_MinidoracatAutoDrive_SectionVoice VoiceEnabled ", 1, true)
        and order:find("#UI_MinidoracatAutoDrive_SectionDisplay HUDTheme ", 1, true)
        and order:find("#UI_MinidoracatAutoDrive_SectionDiag ExportDiag ReportIssue ", 1, true),
        "(esc-titles) each ESC group starts with its first option; export diagnostics leads the diag group (" .. order .. ")")
    check(miniMapSections["MinidoracatAutoDriveFor42"].label == "UI_MinidoracatAutoDrive_SectionDrive"
        and miniMapSections["MinidoracatAutoDriveFor42.voice"].label == "UI_MinidoracatAutoDrive_SectionVoice"
        and miniMapSections["MinidoracatAutoDriveFor42.display"].label == "UI_MinidoracatAutoDrive_SectionDisplay"
        and miniMapSections["MinidoracatAutoDriveFor42.diag"].label == "UI_MinidoracatAutoDrive_SectionDiag",
        "(esc-titles) MiniMap gear sections use the same prefixed Section* labels")
end
-- (esc-combo-width) ESC 頁每個下拉選項在 16 語都放得下（遊戲字型 1x Small＋真翻譯，scripts/dash_width.lua）。原版下拉收合與
-- 展開是同一個寬度（ISComboBox.lua:168），字從 x=10 畫、裁到 width－箭頭－6（:285-287）；預設字級 comboWidth＝195
-- （MainOptions.lua:439，E2E1212b 實機 195x25），EN 截圖在約 167px 處被裁。門檻 164 留 3px。細節放提示，標籤寫短。
do
    local DW = dofile("scripts/dash_width.lua")
    if not DW.lang("EN") then
        print("[SKIP] (esc-combo-width) game fonts not found (set PZ_PATH)")
    else
        local over, n = {}, 0
        for _, lang in ipairs(DW.LANGS) do
            local L = DW.lang(lang)
            for _, id in ipairs(options.order) do
                local o = options.dict[id]
                for _, key in ipairs(o and o.items or {}) do
                    local w = L.measure(nil, UIFont.Small, L.text(key))
                    n = n + 1
                    if w > 164 then over[#over + 1] = lang .. " " .. (key:gsub("^UI_MinidoracatAutoDrive_", "")) .. "=" .. w end
                end
            end
        end
        check(n > 500 and #over == 0, "(esc-combo-width) every ESC dropdown item fits 164px in 16 languages ("
            .. n .. " measured; over: " .. table.concat(over, ", ") .. ")")
    end
end
-- 診斷行（1010，DiagLine 預設關）：開著時 HUD 上方一行「限速理由碼 目標/實速 狀態 rev」，refresh 算好、prerender 零
-- getter／零翻譯／零量測；獨立頂層框貼面板上緣外側，四個主題都不碰面板，停靠的速度明細框在它上面。
do
    local tick = mm("ticks", "DiagLine")
    check(tick.label == "UI_MinidoracatAutoDrive_DiagLine" and tick.default == false and tick.get() == false
        and options:getOption("DiagLine") ~= nil and options:getOption("DiagLine").default == false
        and MDAD.HUD.diagLine() == false,
        "diag line is the last MiniMap tick, defaults off, and shares the ESC option")
    local savedInfo, savedSpeed, savedRev = MDAD.Drive.speedInfo, vehicle._speed, MDAD.Drive.REV
    MDAD.Drive.speedInfo = function() return 120, 120, nil, 18.4, "curve-coast" end
    MDAD.Drive.REV = "9999z"
    local savedActive, savedToken = state.active, state.token
    local savedBoxX, savedBoxY = player._md.MDADHudSpeedBoxX, player._md.MDADHudSpeedBoxY
    state.active, state.token = true, "follow"
    vehicle._speed = -3.6
    player._md.MDADHudSpeedBoxX, player._md.MDADHudSpeedBoxY = nil, nil
    panel:refresh(nowMs)
    check(panel.visible and panel._diagText == nil and not (panel.diagBox and panel.diagBox.visible),
        "diag line option off: no diag line")
    tick.set(true)
    panel:refresh(nowMs)
    checkEq(panel._diagText, "curve-coast 18/-4 follow 9999z",
        "diag line shows the cap reason code, target/actual km/h (signed), state and rev")
    local box = panel.diagBox or {}
    check(box and box.added and box.visible and box.x == panel.x and box.y + box.height <= panel.y,
        "diag line is a separate box docked just above the HUD's left edge")
    local s0, t0, m0 = getters.speed, getTextCalls, measureCalls
    local drawn = {}
    if box.prerender then
        box.drawText = function(_, text) drawn[#drawn + 1] = text end
        panel:prerender()
        box:prerender()
        box.drawText = nil
    end
    check(getters.speed == s0 and getTextCalls == t0 and measureCalls == m0,
        "prerender with the diag line performs no getter, translation or measurement")
    check(#drawn == 1 and drawn[1] == panel._diagText, "diag box draws exactly the cached line")
    options:getOption("SpeedDetails"):setValue(true)
    for theme = 1, 4 do
        options:getOption("HUDTheme"):setValue(theme)
        options:apply()
        panel:refresh(nowMs)
        local b, pin = panel.diagBox or {}, panel.pinBox
        local hitPanel = not b.x or b.x < panel.x + panel.width and panel.x < b.x + b.width
            and b.y < panel.y + panel.height and panel.y < b.y + b.height
        check(b.visible and not hitPanel, "theme " .. theme .. ": diag line stays outside the HUD (overlaps no control)")
        check(pin and pin.visible and b.y and pin.y + pin.height <= b.y,
            "theme " .. theme .. ": docked speed details sit above the diag line")
    end
    options:getOption("SpeedDetails"):setValue(false)
    options:getOption("HUDTheme"):setValue(1)
    options:apply()
    panel:refresh(nowMs)
    panel:setHudVisible(false)
    check(not box.visible, "hiding the HUD hides the diag line")
    panel:setHudVisible(true)
    tick.set(false)
    panel:refresh(nowMs)
    check(panel._diagText == nil and not box.visible, "turning the option off removes the diag line")
    MDAD.Drive.speedInfo, vehicle._speed, MDAD.Drive.REV = savedInfo, savedSpeed, savedRev
    state.active, state.token = savedActive, savedToken
    player._md.MDADHudSpeedBoxX, player._md.MDADHudSpeedBoxY = savedBoxX, savedBoxY
    panel:refresh(nowMs)
end
-- 顯示單位（1123e，Units 選項；2026-11-23 使用者核准，玩家要 mph）：英制只換顯示——現速、巡航上限、檔位鈕與提示、速度明細、
-- 剩餘路程；診斷行照舊 km/h。切回公制全部還原。70 km/h＝43.496 mph 在取整邊界：現速欄有 0.8 的遲滯。
-- 違規證明：refresh 的現速不乘 _spK＝(units-speed) 紅；applyLayout 不換 _gearShort＝(units-gear) 紅；refreshSpeedTip 的 n() 不乘
-- ＝(units-tip) 紅；診斷行跟著換算＝(units-diag) 紅；speedShown 拿掉遲滯＝(units-hyst) 紅；distParts 英尺不取 50＝(units-dist) 紅；
-- GEAR_MPH 寫錯一格＝(units-gear) 換算紅；speedShown 不貼巡航上限、帶邊沒遲滯、refresh 沒把上限傳進去或手動時也傳＝(units-cap) 紅。
do
    local H = MDAD.HUD
    local units, esc = mm("combos", "Units"), options:getOption("Units")
    check(units.label == "UI_MinidoracatAutoDrive_Units" and #units.items == 2 and units.default == 1
        and units.items[1] == "UI_MinidoracatAutoDrive_UnitsMetric" and units.items[2] == "UI_MinidoracatAutoDrive_UnitsImperial"
        and units.tooltip == "UI_MinidoracatAutoDrive_Units_tooltip" and esc ~= nil and esc.default == 1
        and H.imperial() == false,
        "(units-opt) the units combo is the last HUD combo, defaults to metric and shares the ESC option")
    for i, kmh in ipairs({ 30, 50, 70 }) do
        checkEq(H.GEAR_MPH[i], string.format("%d", math.floor(kmh * H.MPH + 0.5)),
            "(units-gear) gear " .. i .. " mph label is the rounded conversion of " .. kmh .. " km/h")
    end
    local tipFmt = H.etaTipText
    checkEq(tipFmt(nil, true), nil, "(units-dist) no distance gives no tooltip")
    checkEq(tipFmt(4, true), "0 ft to go", "(units-dist) feet round to the nearest 50")
    checkEq(tipFmt(100, true), "350 ft to go", "(units-dist) 328 ft shows as 350 ft")
    checkEq(tipFmt(152, true), "500 ft to go", "(units-dist) just under 0.095 mi stays in feet")
    checkEq(tipFmt(153, true), "0.1 mi to go", "(units-dist) what would round to 0.1 mi switches to miles")
    checkEq(tipFmt(16093.44, true), "10.0 mi to go", "(units-dist) miles keep one decimal")
    checkEq(tipFmt(995, false), "1.0 km to go", "(units-dist) metric is unchanged when the flag is false")
    check(H.speedShown(43.4, nil) == 43 and H.speedShown(43.6, 43) == 43 and H.speedShown(43.4, 44) == 44
        and H.speedShown(44.4, 43) == 44 and H.speedShown(0.3, 5) == 0 and H.speedShown(-12.2, nil) == 12,
        "(units-hyst) the shown speed keeps the last value within 0.8, moves beyond it, and still reaches 0")
    -- E2E units-sp 1123：換主題後第一筆 43.6 取整成 44 就黏住，畫面「44 mph／上限 43」
    check(H.speedShown(43.62, nil, 43.496) == 43 and H.speedShown(43.62, 44, 43.496) == 43
        and H.speedShown(44.4, 43, 43.496) == 44 and H.speedShown(42.6, 43, 43.496) == 43
        and H.speedShown(30.6, nil, 43.496) == 31 and H.speedShown(0.2, 43, 43.496) == 0,
        "(units-cap) near the cruise limit the shown speed reads the limit; elsewhere it rounds as before")
    -- 帶邊也有遲滯（進 0.6、出 0.8）：車速在上限＋0.75 附近抖時不能每次 refresh 換字
    check(H.speedShown(44.25, 44, 43.496) == 44 and H.speedShown(44.25, 43, 43.496) == 43
        and H.speedShown(44.05, 44, 43.496) == 43,
        "(units-cap) the limit band has hysteresis: enter within 0.6, leave beyond 0.8")

    local savedInfo, savedSpeed, savedRev = MDAD.Drive.speedInfo, vehicle._speed, MDAD.Drive.REV
    local sActive, sToken, sCap, sGear, sEta, sDist = state.active, state.token, state.cap, state.gear, state.eta, state.etaDist
    local savedChill = texts.UI_MinidoracatAutoDrive_GearChill
    texts.UI_MinidoracatAutoDrive_GearChill = "CHILL (%1)"
    texts.UI_MinidoracatAutoDrive_GearInsane_tooltip = "MAX %1/%2/%3"
    MDAD.Drive.speedInfo = function() return 120, 120, nil, 18.4, "curve-coast", 25, 104 end
    MDAD.Drive.REV = "9999z"
    state.active, state.token, state.cap, state.gear, state.eta, state.etaDist = true, "follow", 70, 1, 600, 3000
    vehicle._speed = 70
    options:apply()
    panel:refresh(nowMs)
    check(panel._unitText == "km/h" and panel._speedText == "70" and panel._capText == "70"
        and panel.gearButtons[1].title == "30" and panel.gearButtons[3].title == "70" and panel.cycleButton.title == "30"
        and panel.gearButtons[1].tooltip == "CHILL (30 km/h)" and panel.etaTip.tooltip == "3.0 km to go",
        "(units-metric) metric baseline: km/h, 30/50/70 gear keys, kilometres left (" .. tostring(panel._unitText) .. " "
            .. tostring(panel._speedText) .. "/" .. tostring(panel._capText) .. " " .. tostring(panel.gearButtons[1].tooltip)
            .. " " .. tostring(panel.etaTip.tooltip) .. ")")

    local saves = optionSaveCalls
    check(units.set(2) and esc:getValue() == 2 and units.get() == 2 and H.imperial() == true and optionSaveCalls == saves + 1
        and not units.set(3) and esc:getValue() == 2,
        "(units-opt) the MiniMap combo writes and persists the shared option; an invalid index is refused")
    panel:refresh(nowMs)
    check(panel._unitText == "mph" and panel._speedText == "43" and panel._capText == "43",
        "(units-speed) imperial: 70 km/h shows as 43 mph for the speed and the cruise limit (" .. tostring(panel._unitText)
            .. " " .. tostring(panel._speedText) .. "/" .. tostring(panel._capText) .. ")")
    check(panel.gearButtons[1].title == "19" and panel.gearButtons[2].title == "31" and panel.gearButtons[3].title == "43"
        and panel.gearButtons[4].title == "MAX" and panel.cycleButton.title == "19"
        and panel.gearButtons[1].tooltip == "CHILL (19 mph)" and panel.cycleButton.tooltip == "CHILL (19 mph)",
        "(units-gear) imperial: gear keys read 19/31/43/MAX and the tooltip names the mph cap ("
            .. tostring(panel.gearButtons[1].title) .. " " .. tostring(panel.gearButtons[1].tooltip) .. ")")
    check(string.find(tostring(panel.capTip.tooltip), "75 mph|75|--|43 mph|11 mph|CURVE|16|65", 1, true) == 1,
        "(units-tip) imperial: every number in the speed breakdown is converted (" .. tostring(panel.capTip.tooltip) .. ")")
    checkEq(panel.etaTip.tooltip, "1.9 mi to go", "(units-dist) imperial: the estimate tooltip shows miles left")
    vehicle._speed = 70.3 -- 43.68 mph：離巡航上限 0.19，顯示上限的讀數
    panel._speedN = nil
    panel:refresh(nowMs)
    checkEq(panel._speedText .. "/" .. panel._capText, "43/43", "(units-cap) 43.68 mph at a 43 mph limit reads 43, not 44")
    checkEq(panel.gearButtons[4].tooltip, "MAX 19/31/43", "(units-gear) the MAX tooltip gets the three gear speeds as separate arguments")
    state.active, state.idleCap = false, 70 -- 手動駕駛（停用態上限同樣 70＝43 mph）：現速照實取整，不貼上限
    panel._speedN = nil
    panel:refresh(nowMs)
    checkEq(panel._speedText .. "/" .. panel._capText, "44/43", "(units-cap) with autodrive off 43.68 mph rounds to 44")
    state.active, state.idleCap = true, 30
    panel._speedN = nil
    panel:refresh(nowMs)
    state.cap = 100 -- 62 mph：離上限遠，只剩遲滯
    panel:refresh(nowMs)
    checkEq(panel._speedText, "43", "(units-hyst) 43.68 mph keeps showing 43")
    vehicle._speed = 71.5 -- 44.43 mph
    panel:refresh(nowMs)
    checkEq(panel._speedText, "44", "(units-hyst) 44.43 mph moves to 44")
    vehicle._speed = 70.3
    panel:refresh(nowMs)
    checkEq(panel._speedText, "44", "(units-hyst) back at 43.68 mph it keeps showing 44")
    state.cap = 70
    local tick = mm("ticks", "DiagLine")
    tick.set(true)
    panel:refresh(nowMs)
    checkEq(panel._diagText, "curve-coast 18/70 follow 9999z", "(units-diag) the diag line stays in km/h")
    tick.set(false)
    vehicle._speed = 60 -- 37.28 mph：和上限 43 分得開的讀數
    panel:refresh(nowMs)
    local drawn = {}
    local panelDraw = panel.drawText -- 實例欄位（HUD.zoomText），用完放回
    panel.drawText = function(_, text) drawn[tostring(text)] = true end
    panel:prerender()
    panel.drawText = panelDraw
    check(drawn["mph"] == true and drawn["km/h"] == nil and drawn["37"] == true,
        "(units-speed) imperial: the panel paints the mph unit next to the converted speed")

    check(units.set(1) and H.imperial() == false, "(units-opt) switching back to metric")
    vehicle._speed = 70
    panel:refresh(nowMs)
    check(panel._unitText == "km/h" and panel._speedText == "70" and panel._capText == "70"
        and panel.gearButtons[1].title == "30" and panel.cycleButton.title == "30"
        and panel.gearButtons[1].tooltip == "CHILL (30 km/h)" and panel.etaTip.tooltip == "3.0 km to go"
        and string.find(tostring(panel.capTip.tooltip), "120 km/h|120|--|70 km/h|18 km/h|CURVE|25|104", 1, true) == 1,
        "(units-metric) back to metric restores every label (" .. tostring(panel._speedText) .. " "
            .. tostring(panel.capTip.tooltip) .. ")")
    texts.UI_MinidoracatAutoDrive_GearChill = savedChill
    texts.UI_MinidoracatAutoDrive_GearInsane_tooltip = nil
    MDAD.Drive.speedInfo, vehicle._speed, MDAD.Drive.REV = savedInfo, savedSpeed, savedRev
    state.active, state.token, state.cap, state.gear, state.eta, state.etaDist = sActive, sToken, sCap, sGear, sEta, sDist
    options:apply()
    panel:refresh(nowMs)
end
check(mm("ticks", "VoiceEnabled").label == "UI_MinidoracatAutoDrive_VoiceEnabled"
    and mm("ticks", "VoiceEnabled").get() == true,
    "MiniMap exposes the voice tick and defaults it on")
mm("ticks", "VoiceEnabled").set(false)
check(MDAD.HUD.voiceEnabled() == false
    and options:getOption("VoiceEnabled"):getValue() == false,
    "MiniMap voice tick writes the shared VoiceEnabled option")
mm("ticks", "VoiceEnabled").set(true)
check(mm("ticks", "AutoDetour").label == "UI_MinidoracatAutoDrive_AutoDetour"
    and mm("ticks", "AutoDetour").get() == true
    and MDAD.HUD.autoDetour() == true,
    "auto-detour tick defaults on (0928m)")
mm("ticks", "AutoDetour").set(false)
check(MDAD.HUD.autoDetour() == false
    and options:getOption("AutoDetour"):getValue() == false,
    "MiniMap auto-detour tick writes the shared AutoDetour option")
mm("ticks", "AutoDetour").set(true)
check(options:getOption("ExportTelemetry"):getValue() == false
    and options:getOption("TelemetryRetentionDays"):getValue() == 3
    and MDAD.HUD.telemetryEnabled() == false
    and MDAD.HUD.telemetryRetentionDays() == 7,
    "telemetry defaults to off and 7-day retention")
local telemetrySaves = optionSaveCalls
check(MDAD.HUD.setTelemetryEnabled(true)
    and MDAD.HUD.telemetryEnabled()
    and options:getOption("ExportTelemetry"):getValue() == true
    and optionSaveCalls == telemetrySaves + 1,
    "telemetry enabled setter persists")
check(MDAD.HUD.setTelemetryRetentionDays(14)
    and MDAD.HUD.telemetryRetentionDays() == 14
    and options:getOption("TelemetryRetentionDays"):getValue() == 4,
    "retention setter maps 14 days to combo index 4")
local invalidRetentionSaves = optionSaveCalls
check(not MDAD.HUD.setTelemetryRetentionDays(2)
    and MDAD.HUD.telemetryRetentionDays() == 14
    and optionSaveCalls == invalidRetentionSaves,
    "invalid retention days rejected without saving")
-- 側向脫困 tick（1006 實驗；2026-10-06 使用者裁定：玩家選項、預設關）
check(mm("ticks", "SideEscape").label == "UI_MinidoracatAutoDrive_SideEscape"
    and mm("ticks", "SideEscape").get() == false
    and MDAD.HUD.sideEscape() == false
    and options:getOption("SideEscape") ~= nil,
    "side-escape tick defaults off and shares the SideEscape option")
mm("ticks", "SideEscape").set(true)
check(MDAD.HUD.sideEscape() == true
    and options:getOption("SideEscape"):getValue() == true,
    "MiniMap side-escape tick writes the shared SideEscape option")
check(MDAD.HUD.setSideEscape(false) and MDAD.HUD.sideEscape() == false,
    "HUD.setSideEscape writes back off")
-- 閃避殭屍 tick（0906c；預設開）
check(mm("ticks", "ZombieDodge").label == "UI_MinidoracatAutoDrive_ZombieDodge"
    and mm("ticks", "ZombieDodge").get() == true
    and MDAD.HUD.zombieDodge() == true,
    "zombie-dodge tick defaults on")
mm("ticks", "ZombieDodge").set(false)
check(MDAD.HUD.zombieDodge() == false
    and options:getOption("ZombieDodge"):getValue() == false,
    "MiniMap zombie-dodge tick writes the shared ZombieDodge option")
mm("ticks", "ZombieDodge").set(true)
mm("ticks", "ExportTelemetry").set(false)
check(not MDAD.HUD.telemetryEnabled()
    and options:getOption("ExportTelemetry"):getValue() == false,
    "MiniMap telemetry tick writes the same AutoDrive ModOptions value")
do
    local stuckTick, arrivalTick = mm("ticks", "PauseOnStuck"), mm("ticks", "PauseOnArrival")
    check(stuckTick and stuckTick.get() == true and MDAD.HUD.pauseOnStuck() == true
        and options:getOption("PauseOnStuck"):getValue() == true,
        "受困暫停在 MiniMap、ESC 與 Driver getter 預設開啟")
    check(arrivalTick and arrivalTick.get() == true and MDAD.HUD.pauseOnArrival() == true
        and options:getOption("PauseOnArrival"):getValue() == true,
        "抵達暫停在 MiniMap、ESC 與 Driver getter 預設開啟")
    stuckTick.set(false)
    check(stuckTick.get() == false and options:getOption("PauseOnStuck"):getValue() == false
        and MDAD.HUD.pauseOnStuck() == false,
        "MiniMap 關閉受困暫停同步反映到 ESC 與 Driver getter")
    check(arrivalTick.get() == true and options:getOption("PauseOnArrival"):getValue() == true
        and MDAD.HUD.pauseOnArrival() == true,
        "關閉受困暫停不更動抵達暫停")
    stuckTick.set(true)
    arrivalTick.set(false)
    check(arrivalTick.get() == false and options:getOption("PauseOnArrival"):getValue() == false
        and MDAD.HUD.pauseOnArrival() == false,
        "MiniMap 關閉抵達暫停同步反映到 ESC 與 Driver getter")
    check(stuckTick.get() == true and options:getOption("PauseOnStuck"):getValue() == true
        and MDAD.HUD.pauseOnStuck() == true,
        "關閉抵達暫停不更動已開啟的受困暫停")
    stuckTick.set(false)
    options:getOption("PauseOnStuck"):setValue(true)
    options:apply()
    check(stuckTick.get() == true and MDAD.HUD.pauseOnStuck() == true,
        "ESC 開啟受困暫停同步反映到 MiniMap 與 Driver getter")
    check(arrivalTick.get() == false and options:getOption("PauseOnArrival"):getValue() == false
        and MDAD.HUD.pauseOnArrival() == false,
        "ESC 開啟受困暫停不更動抵達暫停")
    options:getOption("PauseOnArrival"):setValue(true)
    options:apply()
    check(arrivalTick.get() == true and MDAD.HUD.pauseOnArrival() == true,
        "ESC 開啟抵達暫停同步反映到 MiniMap 與 Driver getter")
    check(stuckTick.get() == true and options:getOption("PauseOnStuck"):getValue() == true
        and MDAD.HUD.pauseOnStuck() == true,
        "ESC 開啟抵達暫停不更動受困暫停")
end
-- (optout-hook-*) 1212b A-hook：關閉「分享診斷」（ESC 套用／MiniMap 齒輪）當下同步呼叫 MDADUpload.optOut()；開著時改別的選項不得誤觸
do
    local savedUpload, optOutCalls = MDADUpload, 0
    MDADUpload = { optOut = function() optOutCalls = optOutCalls + 1 end }
    options:getOption("ShareDiagnostics"):setValue(true)
    options:apply()
    checkEq(optOutCalls, 0, "(optout-hook-keep) applying options with ShareDiagnostics enabled does not call optOut")
    options:getOption("ShareDiagnostics"):setValue(false)
    options:apply()
    check(optOutCalls >= 1, "(optout-hook-esc) turning off ShareDiagnostics in ESC apply calls MDADUpload.optOut")
    local afterEsc = optOutCalls
    local shareTick = mm("ticks", "ShareDiagnostics")
    shareTick.set(true)
    checkEq(optOutCalls, afterEsc, "(optout-hook-keep) enabling ShareDiagnostics via MiniMap does not call optOut")
    local savedApply = options.apply
    options.apply = function() end -- 獨立驗證 setShareDiagnostics 自己就有撤回 hook，不依賴 ESC apply
    shareTick.set(false)
    options.apply = savedApply
    check(optOutCalls > afterEsc, "(optout-hook-mm) turning off ShareDiagnostics via MiniMap calls MDADUpload.optOut")
    shareTick.set(true)
    MDADUpload = savedUpload
end
mm("combos", "TelemetryRetentionDays").set(5)
check(MDAD.HUD.telemetryRetentionDays() == 30
    and options:getOption("TelemetryRetentionDays"):getValue() == 5,
    "MiniMap retention combo writes shared option as days")
-- 語音語言 combo（2026-09-02）：index 1 跟隨、2..4＝Voice.PACKS；MiniMap 與 ESC 共用同一 option
local voiceLangCombo = mm("combos", "VoiceLanguage")
check(voiceLangCombo.label == "UI_MinidoracatAutoDrive_VoiceLanguage"
    and #voiceLangCombo.items == 4
    and voiceLangCombo.items[1] == "UI_MinidoracatAutoDrive_VoiceLangAuto"
    and voiceLangCombo.items[4] == "UI_MinidoracatAutoDrive_VoiceLang_ja"
    and voiceLangCombo.default == 1,
    "voice language combo lists follow + the three packs in Voice.PACKS order")
checkEq(MDAD.HUD.voiceLanguage(), "auto", "voice language defaults to follow-game-language")
voiceLangCombo.set(4)
check(MDAD.HUD.voiceLanguage() == "ja"
    and options:getOption("VoiceLanguage"):getValue() == 4,
    "MiniMap voice language combo writes the shared option and maps index to pack")
local voiceLangSaves = optionSaveCalls
check(not MDAD.HUD.setVoiceLanguageIndex(5) and not MDAD.HUD.setVoiceLanguageIndex(0)
    and MDAD.HUD.voiceLanguage() == "ja" and optionSaveCalls == voiceLangSaves,
    "out-of-range voice language index rejected without saving")
-- 語音聲音 combo（2026-09-29）：index＝Voice.ACTORS 順序，1＝stacy 為預設；MiniMap 與 ESC 共用
local voiceActorCombo = mm("combos", "VoiceActor")
check(voiceActorCombo.label == "UI_MinidoracatAutoDrive_VoiceActor"
    and #voiceActorCombo.items == 3
    and voiceActorCombo.items[1] == "UI_MinidoracatAutoDrive_VoiceActor_stacy"
    and voiceActorCombo.items[2] == "UI_MinidoracatAutoDrive_VoiceActor_yui"
    and voiceActorCombo.items[3] == "UI_MinidoracatAutoDrive_VoiceActor_classic"
    and voiceActorCombo.default == 1,
    "voice actor combo lists Voice.ACTORS with stacy as default")
checkEq(MDAD.HUD.voiceActor(), "stacy", "voice actor defaults to stacy")
voiceActorCombo.set(2)
check(MDAD.HUD.voiceActor() == "yui"
    and options:getOption("VoiceActor"):getValue() == 2,
    "MiniMap voice actor combo writes the shared option and maps index to actor")
local voiceActorSaves = optionSaveCalls
check(not MDAD.HUD.setVoiceActorIndex(4) and not MDAD.HUD.setVoiceActorIndex(0)
    and MDAD.HUD.voiceActor() == "yui" and optionSaveCalls == voiceActorSaves,
    "out-of-range voice actor index rejected without saving")
options:getOption("VoiceActor"):setValue(9)
checkEq(MDAD.HUD.voiceActor(), "stacy", "corrupt voice actor option reads back as stacy")
voiceActorCombo.set(1)
-- 手動介入後 combo（2026-09-06 使用者裁定預設「不自動恢復」）：index 1＝0ms（介入即關閉），
-- 2..5＝2/3/5/10 秒；Driver 讀 manualResumeMs、MiniMap 與 ESC 共用同一 option
local manualResumeCombo = mm("combos", "ManualResume")
check(manualResumeCombo.label == "UI_MinidoracatAutoDrive_ManualResume"
    and #manualResumeCombo.items == 5
    and manualResumeCombo.items[1] == "UI_MinidoracatAutoDrive_ManualResumeOff"
    and manualResumeCombo.items[5] == "UI_MinidoracatAutoDrive_ManualResume10"
    and manualResumeCombo.default == 1,
    "manual-resume combo lists off + 2/3/5/10 s with off as default")
check(MDAD.HUD.manualResumeMs() == 0 and MDAD.HUD.manualResumeIndex() == 1
    and options:getOption("ManualResume"):getValue() == 1,
    "manual resume defaults to 0 ms = intervention switches autodrive off")
manualResumeCombo.set(2)
check(MDAD.HUD.manualResumeMs() == 2000
    and options:getOption("ManualResume"):getValue() == 2,
    "MiniMap manual-resume combo writes the shared option and maps index 2 to 2000 ms")
manualResumeCombo.set(5)
checkEq(MDAD.HUD.manualResumeMs(), 10000, "index 5 maps to 10000 ms")
local manualResumeSaves = optionSaveCalls
check(not MDAD.HUD.setManualResumeIndex(6) and not MDAD.HUD.setManualResumeIndex(0)
    and MDAD.HUD.manualResumeMs() == 10000 and optionSaveCalls == manualResumeSaves,
    "out-of-range manual-resume index rejected without saving")
manualResumeCombo.set(1)
checkEq(MDAD.HUD.manualResumeMs(), 0, "back to off = 0 ms")
-- 調頭方式 combo（2026-09-06 使用者裁定預設「溫和」）：index 1＝gentle、2＝fast；Driver 每次
-- 調頭開始讀 uturnMode；MiniMap 與 ESC 共用同一 option
local uturnCombo = mm("combos", "UTurnMode")
check(uturnCombo.label == "UI_MinidoracatAutoDrive_UTurnMode"
    and #uturnCombo.items == 2
    and uturnCombo.items[1] == "UI_MinidoracatAutoDrive_UTurnGentle"
    and uturnCombo.items[2] == "UI_MinidoracatAutoDrive_UTurnFast"
    and uturnCombo.default == 1,
    "U-turn combo lists gentle + fast with gentle as default")
check(MDAD.HUD.uturnMode() == "gentle" and MDAD.HUD.uturnIndex() == 1
    and options:getOption("UTurnMode"):getValue() == 1,
    "U-turn style defaults to gentle")
uturnCombo.set(2)
check(MDAD.HUD.uturnMode() == "fast" and options:getOption("UTurnMode"):getValue() == 2,
    "MiniMap U-turn combo writes the shared option and maps index 2 to fast")
local uturnSaves = optionSaveCalls
check(not MDAD.HUD.setUTurnIndex(3) and not MDAD.HUD.setUTurnIndex(0)
    and MDAD.HUD.uturnMode() == "fast" and optionSaveCalls == uturnSaves,
    "out-of-range U-turn index rejected without saving")
options:getOption("UTurnMode"):setValue(9)
checkEq(MDAD.HUD.uturnMode(), "gentle", "corrupt U-turn option reads back as gentle")
uturnCombo.set(1)
do
    local perception = mm("combos", "PerceptionDistance")
    checkEq(MDAD.HUD.perceptionDistance(), 120, "new sensing default is 120 metres")
    perception.set(1)
    checkEq(MDAD.HUD.perceptionDistance(), 48, "MiniMap can select the lower sensing distance")
    check(MDAD.HUD.setPerceptionDistance(200) and perception.get() == 5,
        "distance setter and MiniMap use the same persisted option")
    local saves = optionSaveCalls
    check(not MDAD.HUD.setPerceptionDistance(121) and not perception.set(0)
        and not perception.set(0 / 0) and optionSaveCalls == saves
        and MDAD.HUD.perceptionDistance() == 200, "invalid distances/indices do not overwrite preferences")
    options:getOption("PerceptionDistance"):setValue(0 / 0)
    checkEq(MDAD.HUD.perceptionDistance(), 120, "corrupt sensing setting returns the documented default")
    perception.set(3)
end
-- 閃避動物 combo：1＝關閉、2＝大型動物（預設）、3＝所有動物；ESC 與 MiniMap 共用同一 option
do
    local escAnimal = options:getOption("AnimalDodge")
    check(escAnimal ~= nil and #escAnimal.items == 3 and escAnimal:getValue() == 2,
        "ESC registers the AnimalDodge combo with three items and large animals as default")
    local animal = mm("combos", "AnimalDodge")
    check(animal.label == "UI_MinidoracatAutoDrive_AnimalDodge"
        and animal.items == MDAD.HUD.ANIMAL_DODGE_KEYS and #animal.items == 3
        and animal.default == 2 and animal.get() == 2,
        "MiniMap AnimalDodge combo defaults to large animals")
    checkEq(MDAD.HUD.animalDodge(), 2, "animal dodge defaults to large animals")
    check(MDAD.HUD.setAnimalDodge(3) and MDAD.HUD.animalDodge() == 3 and escAnimal:getValue() == 3,
        "animal dodge setter writes the shared option")
    local saves = optionSaveCalls
    check(not MDAD.HUD.setAnimalDodge(0) and not MDAD.HUD.setAnimalDodge(4)
        and not MDAD.HUD.setAnimalDodge(2.5) and not animal.set(0 / 0)
        and optionSaveCalls == saves and MDAD.HUD.animalDodge() == 3,
        "invalid animal dodge indices do not overwrite the preference")
    escAnimal:setValue(9)
    checkEq(MDAD.HUD.animalDodge(), 2, "corrupt animal dodge option reads back as large animals")
    escAnimal:setValue(0 / 0)
    checkEq(MDAD.HUD.animalDodge(), 2, "NaN animal dodge option reads back as large animals")
    animal.set(2)
end
options:getOption("VoiceLanguage"):setValue(9)
checkEq(MDAD.HUD.voiceLanguage(), "auto", "corrupt voice language option reads back as follow")
voiceLangCombo.set(1)
local trajectorySaves = optionSaveCalls
check(MDAD.HUD.setTrajectoryVisible(false), "trajectory visibility setter accepts false")
check(options:getOption("ShowTrajectory"):getValue() == false
    and not MDAD.HUD.trajectoryVisible()
    and trajectoryClearCalls > 0
    and optionSaveCalls == trajectorySaves + 1,
    "visibility setter updates ModOptions, clears active trails, and persists")
mm("ticks", "ShowTrajectory").set(true)
check(MDAD.HUD.trajectoryVisible()
    and options:getOption("ShowTrajectory"):getValue() == true,
    "MiniMap tick callback writes the same AutoDrive ModOptions value")
mm("combos", "TrajectoryWidth").set(3)
check(MDAD.HUD.trajectoryWidth() == 3
    and options:getOption("TrajectoryWidth"):getValue() == 3
    and trajectoryWidthSet == 3,
    "MiniMap width combo writes shared option and applies thickness immediately")
local invalidWidthSaves = optionSaveCalls
check(not MDAD.HUD.setTrajectoryWidth(4)
    and optionSaveCalls == invalidWidthSaves,
    "invalid trajectory width is rejected without saving")
MDAD.HUD.setTrajectoryWidth(2)
fire(Events.OnGameBoot)
check(miniMapRegisterCalls == 4,
    "OnGameBoot does not duplicate a successful MiniMap settings registration (four sections once)")
local copyLatestPn = nil
local copyFolderPn = nil
local copyReportPn = nil
MDADDiagnostics = {
    copyLatestPath = function(pn)
        copyLatestPn = pn
        return true
    end,
    copyFolderPath = function(pn)
        copyFolderPn = pn
        return true
    end,
    copyReportLink = function(pn)
        copyReportPn = pn
        return true
    end,
}
MinidoracatMiniMapAPI.settingsApiVersion = 2
fire(Events.OnGameBoot)
checkEq(miniMapRegisterCalls, 8, "API v2 upgrade re-registers the four sections once")
-- (mm-diag-export-first) 回報先用「匯出診斷（單一檔案）」：診斷分類的動作它排第一，其他三個分類沒有動作
do
    local acts, others = miniMapSections["MinidoracatAutoDriveFor42.diag"].actions, 0
    for owner, spec in pairs(miniMapSections) do
        if owner ~= "MinidoracatAutoDriveFor42.diag" and spec.actions then others = others + 1 end
    end
    check(acts and #acts == 4 and acts[1].label == "UI_MinidoracatAutoDrive_ExportDiag"
        and acts[2].label == "UI_MinidoracatAutoDrive_ReportIssue" and others == 0,
        "(mm-diag-export-first) v2 diag section leads with export diagnostics, then report issue")
end
local latestAction = mm("actions", "CopyLatestTelemetry")
local folderAction = mm("actions", "CopyTelemetryFolder")
local reportAction = mm("actions", "ReportIssue")
check(latestAction.label == "UI_MinidoracatAutoDrive_CopyLatestTelemetry"
    and type(latestAction.tooltip) == "string" and latestAction.tooltip ~= ""
    and type(latestAction.run) == "function"
    and latestAction.enabled == nil,
    "copy-latest action omits builder-time disk probing")
check(folderAction.label == "UI_MinidoracatAutoDrive_CopyTelemetryFolder"
    and type(folderAction.tooltip) == "string" and folderAction.tooltip ~= ""
    and type(folderAction.run) == "function"
    and folderAction.enabled == nil,
    "copy-folder action has required fields and omits enabled")
latestAction.run(1)
checkEq(copyLatestPn, 1, "copy-latest run receives playerNum")
folderAction.run(0)
checkEq(copyFolderPn, 0, "copy-folder run receives playerNum")
latestAction.run(0)
checkEq(copyLatestPn, 0, "copy-latest click handles no-file state inside Diagnostics")
check(reportAction.label == "UI_MinidoracatAutoDrive_ReportIssue"
    and reportAction.tooltip == "UI_MinidoracatAutoDrive_ReportIssue_tooltip"
    and type(reportAction.run) == "function"
    and reportAction.enabled == nil,
    "report-issue action has label/tooltip/run and omits enabled")
reportAction.run(1)
checkEq(copyReportPn, 1, "report-issue run copies the link for the given playerNum")
local reportButton = options:getOption("ReportIssue")
check(reportButton ~= nil and reportButton.type == "button"
    and reportButton.name == "UI_MinidoracatAutoDrive_ReportIssue"
    and reportButton.tooltip == "UI_MinidoracatAutoDrive_ReportIssue_tooltip",
    "ESC options register a report-issue button with label and tooltip")
copyReportPn = nil
reportButton.onclick(nil, reportButton)
checkEq(copyReportPn, 0, "ESC report-issue button copies the link for the local main player")
-- 匯出診斷（1010）：MiniMap v2 第 4 個 action 與 ESC 按鈕都交給 MDADDiagExport.start（帶各自的 playerNum）
do
    local exportPn = nil
    local savedExport = MDADDiagExport
    MDADDiagExport = { start = function(pn) exportPn = pn; return true end }
    local action = mm("actions", "ExportDiag")
    check(action and action.label == "UI_MinidoracatAutoDrive_ExportDiag"
        and action.tooltip == "UI_MinidoracatAutoDrive_ExportDiag_tooltip" and type(action.run) == "function",
        "MiniMap v2 diag actions include the export-diagnostics action")
    if action then action.run(1) end
    checkEq(exportPn, 1, "export action starts the export for the given playerNum")
    local button = options:getOption("ExportDiag")
    check(button and button.type == "button" and button.name == "UI_MinidoracatAutoDrive_ExportDiag"
        and button.tooltip == "UI_MinidoracatAutoDrive_ExportDiag_tooltip",
        "ESC options register an export-diagnostics button")
    exportPn = nil
    if button then button.onclick(nil, button) end
    checkEq(exportPn, 0, "ESC export button exports for the local main player")
    MDADDiagExport = savedExport
end
-- 主 MOD 升到 v4：重註冊一次，多出語音音量滑桿（同一個 VoiceVolume option）
MinidoracatMiniMapAPI.settingsApiVersion = 4
fire(Events.OnGameBoot)
checkEq(miniMapRegisterCalls, 12, "API v4 upgrade re-registers the four sections once")
do
    local sliders = miniMapSections["MinidoracatAutoDriveFor42.voice"].sliders
    local slider = sliders and sliders[1]
    local esc = options:getOption("VoiceVolume")
    check(slider ~= nil and #sliders == 1
        and slider.label == "UI_MinidoracatAutoDrive_VoiceVolume"
        and slider.tooltip == "UI_MinidoracatAutoDrive_VoiceVolume_tooltip"
        and slider.min == esc.min and slider.max == esc.max and slider.step == esc.step
        and slider.default == esc.default and slider.default == 70
        and string.format(slider.fmt, 70) == "70%",
        "v4 spec adds the voice-volume slider mirroring the ESC slider range, step and default")
    local before, saves = esc:getValue(), optionSaveCalls
    check(slider.set(35) == true and esc:getValue() == 35 and MDAD.HUD.voiceVolume() == 35
        and slider.get() == 35 and optionSaveCalls == saves + 1,
        "MiniMap volume slider writes and persists the shared VoiceVolume option")
    esc:setValue(before)
    -- HUD 外觀 combo 走 setClientOption（apply＋save）：HUD 立刻換主題／佈局，與 ESC 套用同一路徑
    local theme = mm("combos", "HUDTheme")
    local layout = mm("combos", "HUDLayout")
    local scale = mm("combos", "HUDScale")
    saves = optionSaveCalls
    check(theme.set(3) and layout.set(2) and scale.set(3)
        and panel._style == 3 and panel._layout == 2
        and theme.get() == 3 and layout.get() == 2 and scale.get() == 3
        and options:getOption("HUDScale"):getValue() == 3 and optionSaveCalls == saves + 3,
        "MiniMap HUD combos write the shared options and re-apply the panel layout")
    check(not theme.set(12) and not theme.set(0) and not layout.set(1.5) and not scale.set(0 / 0)
        and optionSaveCalls == saves + 3 and theme.get() == 3,
        "invalid HUD combo indices do not overwrite preferences")
    options:getOption("HUDTheme"):setValue(12)
    checkEq(theme.get(), 1, "corrupt theme option reads back as the default")
    theme.set(1)
    layout.set(1)
    scale.set(2)
end
-- 主 MOD 升到 v5：再重註冊一次，同版本的 OnGameBoot 不重複
MinidoracatMiniMapAPI.settingsApiVersion = 5
fire(Events.OnGameBoot)
fire(Events.OnGameBoot)
checkEq(miniMapRegisterCalls, 16, "API v5 upgrade re-registers the four sections exactly once")
check(mm("sliders", "VoiceVolume") ~= nil and mm("actions", "ExportDiag") ~= nil
    and miniMapSections.MinidoracatAutoDriveFor42.order == 15,
    "v5 spec keeps actions, the volume slider and the v5 fields")
-- (mm-sections-4) 四個分類任一個被拒（回 false）就不記版本：下次 OnGameBoot 整組重註冊，全部成功後才停
do
    local api, realRegister = MinidoracatMiniMapAPI, MinidoracatMiniMapAPI.registerSettingsSection
    api.registerSettingsSection = function(owner, spec)
        local ok = realRegister(owner, spec)
        return ok and owner ~= "MinidoracatAutoDriveFor42.voice"
    end
    api.settingsApiVersion = 6
    MDADDash = MDADDashForOptions
    local calls = miniMapRegisterCalls
    fire(Events.OnGameBoot)
    fire(Events.OnGameBoot)
    local retried = miniMapRegisterCalls - calls
    api.registerSettingsSection = realRegister
    fire(Events.OnGameBoot)
    fire(Events.OnGameBoot)
    MDADDash = nil
    check(retried == 8 and miniMapRegisterCalls - calls == 12,
        "(mm-sections-4) one rejected section keeps the version unrecorded so the next boot re-registers all four ("
            .. retried .. "/" .. (miniMapRegisterCalls - calls) .. ")")
    api.settingsApiVersion = 5
end
-- (mm-ids-unchanged) 滑桿（v4）與儀表色調都在時，四分類的 tick／combo／slider 聯集＝ESC 頁所有非按鈕選項，
-- 不多不少、不重複（id 都沒改）
do
    local seen, missing, extra, dup = {}, {}, {}, {}
    for _, spec in pairs(miniMapSections) do
        for _, kind in ipairs({ "ticks", "combos", "sliders" }) do
            for _, item in ipairs(spec[kind] or {}) do
                local id = item.label:gsub("^UI_MinidoracatAutoDrive_", "")
                if seen[id] then dup[#dup + 1] = id end
                seen[id] = true
                if not options:getOption(id) then extra[#extra + 1] = id end
            end
        end
    end
    for id, option in pairs(options.dict) do
        if option.type ~= "button" and not seen[id] then missing[#missing + 1] = id end
    end
    check(#missing == 0 and #extra == 0 and #dup == 0 and seen.DashToneA and seen.VoiceVolume,
        "(mm-ids-unchanged) the four sections hold exactly the ESC options (missing " .. table.concat(missing, ",")
            .. " / extra " .. table.concat(extra, ",") .. " / dup " .. table.concat(dup, ",") .. ")")
end
-- (mm-blocks) 設定 API v6 分類內小標題：blocks 是 1～8 個非空字串、每項 block 是 1..#blocks 的整數、每個小標題至少一項。
-- 型別或範圍錯了 v6 整筆拒收這個分類（整個分類消失）；v5 只複製認得的欄位，所以不守衛版本、四個分類都帶
do
    local bad = {}
    for owner, spec in pairs(miniMapSections) do
        local blocks, used = spec.blocks, {}
        local okBlocks = type(blocks) == "table" and #blocks >= 1 and #blocks <= 8
        for i = 1, okBlocks and #blocks or 0 do
            if type(blocks[i]) ~= "string" or blocks[i] == "" then okBlocks = false end
        end
        if not okBlocks then bad[#bad + 1] = owner .. ":blocks" end
        for _, kind in ipairs({ "ticks", "combos", "sliders", "actions" }) do
            for _, item in ipairs(spec[kind] or {}) do
                local b = item.block
                if b ~= nil and not (okBlocks and type(b) == "number" and b == math.floor(b) and b >= 1 and b <= #blocks) then
                    bad[#bad + 1] = owner .. ":" .. item.label
                elseif b then
                    used[b] = true
                end
            end
        end
        for i = 1, okBlocks and #blocks or 0 do
            if not used[i] then bad[#bad + 1] = owner .. ":empty-" .. i end
        end
    end
    check(#bad == 0, "(mm-blocks) every section has 1-8 sub-titles, each item's block is in range and no sub-title is empty ("
        .. table.concat(bad, ",") .. ")")
end
options:getOption("HUDTheme"):setValue(2)
options:getOption("HUDLayout"):setValue(2)
options:getOption("HUDScale"):setValue(1)
options:apply()
checkEq(panel._style, 2, "ModOptions applies minimal theme")
checkEq(panel._layout, 2, "ModOptions applies compact layout")
check(fullLayoutShowedGears
    and panel.cycleButton.visible and not panel.gearButtons[1].visible,
    "compact layout swaps four buttons for cycle button")
check(panel._capLabelY == panel._capValueY and panel._capValueX > panel._capX,
    "compact layout keeps cruise label/value inline")
local unitRight = panel._unitX
    + textManager:MeasureStringX(UIFont.Small, panel._unitText)
check(unitRight + 3 <= panel._capX,
    "0.75x compact speed unit ends before cruise column")
local capRight = panel._capValueX
    + textManager:MeasureStringX(UIFont.Small, panel._capText)
check(capRight + 3 <= panel.cycleButton.x,
    "compact cruise value ends before cycle button")
-- 精簡單行：行車時間也是同列基線的「欄名＋數值」，整欄插在巡航值與檔位鈕之間
do
    state.elapsed = 45296
    panel:refresh(nowMs)
    local timeRight = panel._timeValueX
        + textManager:MeasureStringX(UIFont.Small, panel._clockText)
    check(panel._timeX >= capRight
        and panel._timeLabelY == panel._capLabelY and panel._timeValueY == panel._capValueY
        and panel._timeValueX > panel._timeX
            + textManager:MeasureStringX(UIFont.Small, panel._timeLabel)
        and timeRight + 3 <= panel.cycleButton.x,
        "compact layout keeps the drive-time name and clock inline on the cruise baseline")
    -- 預計剩餘：有空位就同列接在行車時間後面、停在檔位鈕之前
    state.eta = 245
    panel:refresh(nowMs)
    local etaRight = panel._etaValueX
        + textManager:MeasureStringX(UIFont.Small, getText("UI_MinidoracatAutoDrive_HUDEtaMinutes", "999"))
    check(panel._etaX ~= nil and panel._etaX >= timeRight
        and panel._etaLabelY == panel._capLabelY and panel._etaValueY == panel._capValueY
        and panel._etaValueX > panel._etaX + textManager:MeasureStringX(UIFont.Small, panel._etaLabel)
        and etaRight + 3 <= panel.cycleButton.x,
        "compact layout keeps the estimate name and value inline after the drive time")
    local wasActive, wasToken, wasReason = state.active, state.token, state.startReason
    state.active, state.token, state.startReason, state.etaDist = true, "follow", nil, 2310
    panel:refresh(nowMs)
    local zone = panel.etaTip
    check(zone.visible and zone.tooltip == "2.3 km to go" and zone.x == panel._etaX and zone.y == panel._etaLabelY
        and zone.height == textManager:getFontHeight(UIFont.Small)
        and zone.x + zone.width == panel._etaValueX + textManager:MeasureStringX(UIFont.Small, panel._etaText),
        "(eta-tip) compact layout: the tooltip zone covers the inline name and value")
    state.active, state.token, state.startReason = wasActive, wasToken, wasReason
    state.eta, state.etaDist = nil, nil
    state.elapsed = nil
    panel:refresh(nowMs)
end
click(panel.collapseButton)
check(panel.collapseButton.title == "SHOW"
    and panel.y + panel.height == dashboards[0].y + 7,
    "0.75x badge overlaps transparent inset and keeps its own expand control")
click(panel.collapseButton)

local compactWidth = panel.width
options:getOption("HUDScale"):setValue(3)
fire(Events.OnResolutionChange)
check(panel.added and panel.width > compactWidth,
    "resolution change re-applies layout instead of dropping the panel")

-- OnCreatePlayer 會重建所有 dashboard；即使只收到 resolution/apply，
-- HUD 也必須拋掉舊實例、重掛按鈕並用新 dashboard Y 定位。
local oldDashboard = dashboards[0]
local replacementDashboard = newDashboard(0)
replacementDashboard.y = 940
dashboards[0] = replacementDashboard
fire(Events.OnResolutionChange)
check(panel._dashboard == replacementDashboard
    and #oldDashboard.children == 0 and #replacementDashboard.children == 0,
    "dashboard recreation re-docks the panel; vanilla dashboards never receive children")
checkEq(panel.y + panel.height, replacementDashboard.y + 7,
    "dashboard recreation refreshes visible-edge docking anchor")

texts.UI_MinidoracatAutoDrive_HUDStatusNoNav = string.rep("N", 24)
state.startReason = "UI_MinidoracatAutoDrive_NavApiMissing"
options:getOption("HUDLayout"):setValue(1)
options:getOption("HUDScale"):setValue(2)
options:apply()
panel:refresh(nowMs)
local translatedStatusRight = panel._statusX
    + textManager:MeasureStringX(UIFont.Small, panel._statusText)
check(panel._showStatusText and translatedStatusRight <= panel._speedX,
    "measured long NoNav status ends before speed column")

-- 被迫停止的短標籤也在 STATUS_WIDTH_KEYS（1005h）：比其他狀態字都長也不壓速度欄
texts.UI_MinidoracatAutoDrive_HUDStatusStop_trailer = string.rep("T", 60)
options:apply()
state.stopKey, state.stopAgoMs = "UI_MinidoracatAutoDrive_TrailerCorner", 0
panel:refresh(nowMs)
check(panel._statusText == string.rep("T", 60) and panel._showStatusText
        and panel._statusX + textManager:MeasureStringX(UIFont.Small, panel._statusText) <= panel._speedX,
    "measured long forced-stop label ends before speed column")
state.stopKey, state.stopAgoMs = nil, nil
texts.UI_MinidoracatAutoDrive_HUDStatusStop_trailer = nil
options:apply()

-- 1224a 插線短標籤也在 STATUS_WIDTH_KEYS。違規證明：STATUS_WIDTH_KEYS 拿掉 HUDStatusPluggedIn＝紅。
do
    local key, savedReason = "UI_MinidoracatAutoDrive_HUDStatusPluggedIn", state.startReason
    local oldText = texts[key]
    texts[key], state.startReason = string.rep("P", 90), "UI_MinidoracatAutoDrive_PluggedIn"
    options:apply()
    panel:refresh(nowMs)
    check(panel._statusText == string.rep("P", 90) and panel._showStatusText
            and panel._statusX + textManager:MeasureStringX(UIFont.Small, panel._statusText) <= panel._speedX,
        "measured long plugged-in label ends before speed column")
    texts[key], state.startReason = oldText, savedReason
    options:apply()
end

-- 自動掛回三段的短標籤（1017g）也在 STATUS_WIDTH_KEYS：比其他狀態字都長也不壓速度欄；等掛車那段以最大參數量寬
-- 違規證明：STATUS_WIDTH_KEYS 拿掉任一鍵＝這條紅。
do
    local savedActive, savedReason, savedToken = state.active, state.startReason, state.token
    state.active, state.startReason = true, nil
    for _, case in ipairs({ { "rehitchwait", "HUDStatusRehitchWait", 12 }, { "rehitchfound", "HUDStatusRehitchFound" },
            { "rehitchback", "HUDStatusRehitchBack" } }) do
        local key = "UI_MinidoracatAutoDrive_" .. case[2]
        local oldText = texts[key]
        texts[key] = string.rep("R", 56) .. (case[3] and " %1" or "")
        options:apply()
        state.token, state.resumeIn = case[1], case[3]
        panel:refresh(nowMs)
        check(panel._showStatusText and #panel._statusText >= 56
                and panel._statusX + textManager:MeasureStringX(UIFont.Small, panel._statusText) <= panel._speedX,
            "(rh-width) measured long " .. case[1] .. " label ends before speed column")
        texts[key] = oldText
    end
    state.active, state.startReason, state.token, state.resumeIn = savedActive, savedReason, savedToken, nil
    options:apply()
end

-- 窄分割畫面＋長語系＋1.25x：OnCreatePlayer 會重建**所有** dashboard
-- 並改 viewport；既有 P0 與新 P1 都要立即 re-layout/reparent/dock。
texts.UI_MinidoracatAutoDrive_HUDStatusNoNav = string.rep("N", 48)
viewportWidth = 640
activePlayers = 2
state.startReason = "UI_MinidoracatAutoDrive_NavApiMissing"
options:getOption("HUDLayout"):setValue(1)
options:getOption("HUDScale"):setValue(3)
local preSplitDashboard0 = dashboards[0]
dashboards[0], dashboards[1] = newDashboard(0), newDashboard(1)
dashboards[0].y, dashboards[1].y = 930, 930
fire(Events.OnCreatePlayer, 1, player2)
local panel2 = MDAD.HUD.ensure(1)
local splitPanels = { panel, panel2 }
for slot = 0, 1 do
    local candidate = splitPanels[slot + 1]
    local dash = dashboards[slot]
    check(candidate._effectiveLayout == 1 or candidate._effectiveLayout == 2,
        "split slot " .. slot .. " selects a valid effective layout")
    check(candidate.width <= viewportWidth - 16,
        "split slot " .. slot .. " HUD stays inside viewport width")
    local slotLeft = getPlayerScreenLeft(slot)
    check(candidate.x >= slotLeft
        and candidate.x + candidate.width <= slotLeft + getPlayerScreenWidth(slot),
        "split slot " .. slot .. " HUD x stays inside its own viewport")
    for i = 1, #candidate.children do
        local child = candidate.children[i]
        if child.visible then
            check(child.x >= 0 and child.x + child.width <= candidate.width,
                "split slot " .. slot .. " control " .. i .. " stays inside panel")
        end
    end
    if candidate._effectiveLayout == 2 and candidate._capValueX then
        local capRight2 = candidate._capValueX
            + textManager:MeasureStringX(UIFont.Small, candidate._capText)
        check(capRight2 + 3 <= candidate.cycleButton.x,
            "split slot " .. slot .. " compact cruise ends before cycle button")
    end
    if candidate._showStatusText then
        local statusRight = candidate._statusX
            + textManager:MeasureStringX(UIFont.Small, candidate._statusText)
        check(statusRight <= candidate._speedX,
            "split slot " .. slot .. " long status ends before speed column")
    else
        check(candidate._timeX == nil and candidate._timeValueX == nil,
            "split slot " .. slot .. " ultra-narrow degradation drops the whole drive-time column")
    end
    check(candidate.collapseButton.parent == candidate
        and candidate.collapseButton.x + candidate.collapseButton.width <= candidate.width
        and candidate.themeButton.x >= 0 and #dash.children == 0,
        "split slot " .. slot .. " controls stay inside own HUD")
    check(candidate.zombieButton.visible == candidate.corpseButton.visible
        and candidate.autoButton.visible == candidate.corpseButton.visible,
        "split slot " .. slot .. " policy pills hide or show together")
    checkEq(candidate.y + candidate.height, dash.y + 7,
        "split slot " .. slot .. " HUD touches own visible dashboard edge")
end
checkEq(#preSplitDashboard0.children, 0,
    "existing P0 controls leave the dashboard rebuilt by OnCreatePlayer")
viewportWidth = 1920
activePlayers = 1

-- 多停靠點行程（addon-api §6）：HUD 只讀公開的 getNavLeg／getNavItinerary，
-- 接續一律走 Drive.continueItinerary。這段守的是狀態切換、revision 節流、
-- 舊主 MOD 降級與「四主題／精簡／窄 viewport 都不能裁掉操作」。
do
    local trip = {
        phase = nil,
        revision = 7,
        stopId = nil,
        legCalls = 0,
        snapshotCalls = 0,
        continueCalls = 0,
        continueOk = true,
        continueReason = nil,
        data = {
            schemaVersion = 1,
            count = 3,
            currentStopId = nil,
            stops = {
                { id = 1, x = 100, y = 200, label = "HOME", status = "arrived" },
                { id = 2, x = 300, y = 400, label = "GAS STATION", status = "pending" },
                { id = 3, x = 500, y = 600, status = "pending" },
            },
        },
    }
    -- 契約回傳形狀：(legToken, stopId, x, y, phase, revision)；無行程 (nil, "noitinerary")。
    MinidoracatMiniMapAPI.getNavLeg = function()
        trip.legCalls = trip.legCalls + 1
        if not trip.phase then return nil, "noitinerary" end
        return trip.legToken, trip.stopId, 300, 400, trip.phase, trip.revision
    end
    MinidoracatMiniMapAPI.getNavItinerary = function()
        trip.snapshotCalls = trip.snapshotCalls + 1
        if not trip.phase then return nil, "noitinerary" end
        trip.data.revision = trip.revision
        trip.data.phase = trip.phase
        return trip.data
    end
    MDAD.Drive.continueItinerary = function()
        trip.continueCalls = trip.continueCalls + 1
        if trip.continueOk then return true end
        return false, trip.continueReason
    end

    texts.UI_MinidoracatAutoDrive_HUDStatusNoNav = "NO NAV"
    options:getOption("HUDTheme"):setValue(1)
    options:getOption("HUDLayout"):setValue(1)
    options:getOption("HUDScale"):setValue(2)
    options:apply()
    state.active, state.token, state.startReason = false, "follow", nil

    -- 舊主 MOD：版本不足或函式缺席都必須整段降級成原本的單站 HUD。
    trip.phase = "draft"
    MinidoracatMiniMapAPI.navApiVersion = 5
    panel:refresh(nowMs)
    check(panel._hasTrip == false and panel._tripText == nil
        and panel.actionButton.title == "START",
        "navApiVersion 5 keeps the single-stop HUD; no trip line, no trip action")
    MinidoracatMiniMapAPI.navApiVersion = 6
    local liveLeg = MinidoracatMiniMapAPI.getNavLeg
    MinidoracatMiniMapAPI.getNavLeg = nil
    panel:refresh(nowMs)
    check(panel._hasTrip == false and panel.actionButton.title == "START",
        "v6 version field without the trip functions still degrades to the single-stop HUD")
    MinidoracatMiniMapAPI.getNavLeg = liveLeg

    -- draft：目前站是第一個 pending（已完成前綴保留），主鈕變成「開始行程」。
    panel:refresh(nowMs)
    check(panel._hasTrip, "v6 itinerary switches the HUD into trip mode")
    checkEq(panel.actionButton.title, "TRIP START", "draft offers the start-trip action")
    check(panel._tripText and panel._tripText:find("GAS STATION", 1, true)
        and panel._tripText ~= panel._tripCounter,
        "the trip line names the stop being headed to instead of only its N/M counter")
    checkEq(panel._tripCounter, "2/3", "the counter stays available as the secondary short form")
    check(panel.actionButton.tooltip and panel.actionButton.tooltip:find("GAS STATION", 1, true),
        "the full readable trip hint reaches the main button tooltip")
    check(panel._tripDrawY == panel._textY + textManager:getFontHeight(UIFont.Small) + 4
        and panel._tripTextY == panel._tripDrawY and panel._tripTextX == panel._statusX
        and panel._tripDrawY + textManager:getFontHeight(UIFont.Small) <= panel._dividerY,
        "full layout stacks the trip line under the status line without touching the button row")
    check(panel._unitY > panel._textY,
        "the km/h unit stays on the speed baseline when the status column becomes two lines")
    check(panel._tripTextX + textManager:MeasureStringX(UIFont.Small, panel._tripText)
        <= panel._statusX + panel._tripMaxW,
        "trip line stays inside its own column")

    -- 行駛中：安全狀態與改道鈕優先，主鈕回到停止自駕且不經過行程入口。
    state.active, state.token = true, "blocked"
    panel:refresh(nowMs)
    checkEq(panel._statusText, "HOLDING", "trip mode never hides the driving safety status")
    check(panel.detourButton.visible, "reroute pill is still reachable in trip mode")
    check(panel.detourButton.y + panel.detourButton.height <= panel._tripDrawY,
        "the trip second line stays clear of the reroute button (the button only spans the first line)")
    state.token = "arrive"
    panel:refresh(nowMs)
    local acceptedArrivalStatus = panel._statusText
    state.legReportWhy = "UI_MinidoracatAutoDrive_TripBusy"
    panel:refresh(nowMs)
    check(panel._statusText ~= acceptedArrivalStatus
        and panel.actionButton.tooltip:find(getText("UI_MinidoracatAutoDrive_TripBusy"), 1, true),
        "a rejected arrival stays visible with its cause instead of claiming arrival")
    state.legReportWhy = nil
    panel:refresh(nowMs)
    checkEq(panel._statusText, acceptedArrivalStatus, "a resolved arrival clears the old failure")
    state.token = "blocked"
    panel:refresh(nowMs)
    checkEq(panel.actionButton.title, "STOP", "an active session keeps the disengage action")
    local activeCalls = trip.continueCalls
    click(panel.actionButton)
    check(trip.continueCalls == activeCalls and state.active == false,
        "stopping autodrive never routes through the trip continuation entry")
    state.token = "follow"

    -- waiting：主鈕＝前往下一站，且真的呼叫 Driver 的有副作用入口。
    trip.phase = "waiting"
    trip.data.currentStopId = 1
    trip.revision = trip.revision + 1
    panel:refresh(nowMs)
    local reachedAt = panel.actionButton.tooltip:find("HOME", 1, true)
    local nextAt = panel.actionButton.tooltip:find("GAS STATION", 1, true)
    check(reachedAt and nextAt and reachedAt < nextAt,
        "waiting names the stop just reached before the one it will head to next")
    checkEq(panel.actionButton.title, "TRIP CONTINUE",
        "waiting labels the main button as an explicit autodrive continuation")
    local waitingCalls = trip.continueCalls
    click(panel.actionButton)
    checkEq(trip.continueCalls, waitingCalls + 1,
        "the next-stop button calls Drive.continueItinerary once")

    -- 被拒：狀態列看得到原因、完整句在 tooltip，且原因會過期回到常態啟動守門。
    trip.continueOk, trip.continueReason = false, "UI_MinidoracatAutoDrive_TripNotStopped"
    click(panel.actionButton)
    checkEq(panel._statusText, "STOP FIRST",
        "a rejected trip start shows the driver's reason instead of doing nothing")
    check(panel.actionButton.tooltip
        and panel.actionButton.tooltip:find("STOP THE CAR FIRST", 1, true),
        "the full rejection sentence reaches the main button tooltip")
    nowMs = nowMs + 6000
    panel:refresh(nowMs)
    checkEq(panel._statusText, "STOPPED OVER",
        "the rejection notice expires back to the phase wording, not to the single-stop 'ready'")
    -- 被迫停止的原因（1005h）壓過行程階段字；主鈕剛被拒的 5 秒提示仍優先，過期回到停止原因。
    state.stopKey, state.stopAgoMs = "UI_MinidoracatAutoDrive_AnimalBlockStop", 0
    panel:refresh(nowMs)
    checkEq(panel._statusText, "STOP ANIMAL", "a forced stop outranks the trip phase wording")
    trip.continueOk, trip.continueReason = false, "UI_MinidoracatAutoDrive_TripNotStopped"
    click(panel.actionButton)
    checkEq(panel._statusText, "STOP FIRST", "a fresh start rejection still shows before the forced-stop reason")
    nowMs = nowMs + 6000
    panel:refresh(nowMs)
    checkEq(panel._statusText, "STOP ANIMAL", "once the rejection expires the forced-stop reason comes back")
    state.stopKey, state.stopAgoMs = nil, nil
    trip.continueOk, trip.continueReason = true, nil

    -- 無名稱的站退座標；快照只在 phase／revision／目前站變更時重取。
    trip.data.stops[2].status = "arrived"
    trip.phase, trip.stopId, trip.legToken = "navigating", 3, "leg3"
    trip.data.currentStopId = 3
    trip.revision = trip.revision + 1
    panel:refresh(nowMs)
    check(panel._tripText and panel._tripText:find("500", 1, true)
        and panel._tripText:find("LAST", 1, true),
        "a stop without a label falls back to its coordinates and reports it is the last one")
    local snapshots = trip.snapshotCalls
    local legReads = trip.legCalls
    panel:refresh(nowMs)
    panel:refresh(nowMs)
    check(trip.snapshotCalls == snapshots and trip.legCalls == legReads + 2,
        "unchanged revision reuses the cached snapshot; only the zero-alloc leg getter runs")
    trip.revision = trip.revision + 1
    panel:refresh(nowMs)
    checkEq(trip.snapshotCalls, snapshots + 1, "a revision bump refetches the snapshot exactly once")

    -- prerender 仍是純快取繪製（行程行不得引入 getText／量測），三段文字各自的基線也要對：
    -- 狀態在上、行程在下、km/h 仍貼著現速，不會被兩行狀態欄拉走。
    local renderTexts, renderMeasures = getTextCalls, measureCalls
    local painted = {}
    panel.zoomDraws = {}
    local panelDraw = panel.drawText
    panel.drawText = function(_, text, x, y) painted[#painted + 1] = { text = text, y = y } end
    panel:prerender()
    panel.drawText = panelDraw
    local function paintedY(text)
        for i = 1, #painted do
            if painted[i].text == text then return painted[i].y end
        end
        return nil
    end
    check(getTextCalls == renderTexts and measureCalls == renderMeasures and #painted > 0,
        "trip mode prerender draws from cache only: no translation lookup, no measurement")
    local stateDraw = panel.zoomDraws[1]
    check(stateDraw and stateDraw.text == panel._stateText and stateDraw.y == panel._textY
        and paintedY(panel._tripText) == panel._tripDrawY
        and paintedY(panel._unitText) == panel._unitY
        and panel._unitY ~= panel._textY,
        "status, trip line and the km/h unit each paint on their own baseline")

    -- approach：契約禁止自駕再次接管，主鈕顯示手動前往，按下只回報原因。
    trip.phase = "approach"
    trip.revision = trip.revision + 1
    panel:refresh(nowMs)
    checkEq(panel.actionButton.title, "WALK THERE", "approach offers no autodrive action")
    checkEq(panel._statusText, "READY", "approach without a driver reason keeps the normal status")
    local approachCalls = trip.continueCalls
    click(panel.actionButton)
    check(trip.continueCalls == approachCalls and panel._statusText == "ROAD END",
        "the manual-walk button reports why instead of starting autodrive or doing nothing")

    -- paused／completed 的主鈕語意
    trip.phase = "paused"
    trip.revision = trip.revision + 1
    panel:refresh(nowMs)
    checkEq(panel.actionButton.title, "TRIP RESUME", "paused offers the resume action")
    trip.phase = "completed"
    trip.data.stops[3].status = "arrived"
    trip.data.currentStopId = nil
    trip.revision = trip.revision + 1
    panel:refresh(nowMs)
    check(panel.actionButton.title == "START" and panel._tripText == "ARRIVED PT 500, 600",
        "(trip-done-place) a completed trip stops offering trip actions and names where it ended instead of repeating trip done ("
            .. tostring(panel._tripText) .. ")")
    local x3, y3 = trip.data.stops[3].x, trip.data.stops[3].y
    trip.data.stops[3].x, trip.data.stops[3].y = nil, nil
    trip.revision = trip.revision + 1
    panel:refresh(nowMs)
    checkEq(panel._tripText, "TRIP DONE", "(trip-done-place) a last stop with no name or position falls back to trip done")
    trip.data.stops[3].x, trip.data.stops[3].y = x3, y3
    trip.revision = trip.revision + 1
    panel:refresh(nowMs)

    -- 1212 雙行狀態欄（金屬完整版）：六種狀態主鈕同位同大；完成＝綠點＋行程完成（M1：TripState 不當原因）；
    -- 尚無路線＝灰點＋短提示、主鈕中性；被迫停止＝紅字，長句往上展開，原位留時間與行程。
    do
        local fontH = textManager:getFontHeight(UIFont.Small)
        local GREEN, MUTED, RED, TEXT, BLUE = { 0.47, 0.74, 0.45 }, { 0.62, 0.64, 0.61 }, { 0.78, 0.40, 0.34 },
            { 0.93, 0.92, 0.87 }, { 0.43, 0.65, 0.70 }
        local function rgb(c, ref)
            return c ~= nil and math.abs(c.r - ref[1]) < 1e-6 and math.abs(c.g - ref[2]) < 1e-6
                and math.abs(c.b - ref[3]) < 1e-6
        end
        local rects = {}
        local function rect(name)
            local b = panel.actionButton
            rects[#rects + 1] = { name = name, key = b.x .. "," .. b.y .. "," .. b.width .. "," .. b.height }
        end
        -- 完成：Driver 的啟動守門在行程完成時回 TripState（hudStartReason）；先讓手動前往的 5 秒提示過期
        nowMs = nowMs + 6000
        state.startReason = "UI_MinidoracatAutoDrive_TripState"
        panel:refresh(nowMs)
        check(panel._stateText == getText("UI_MinidoracatAutoDrive_HUDStatusTripDone")
            and rgb(panel._statusColor, GREEN) and rgb(panel._stateColor, TEXT)
            and rgb(panel.actionButton.textColor, MUTED) and panel._whyText == nil and panel._chipX ~= nil,
            "(status-done-green) a completed trip reads trip done on a green dot with a neutral main button and the N/M chip ("
                .. tostring(panel._stateText) .. ")")
        rect("done")
        -- 準備中：行程等待接續、沒有守門
        trip.phase = "waiting"
        trip.data.stops[3].status = "pending"
        trip.data.currentStopId = 2
        trip.revision = trip.revision + 1
        state.startReason = nil
        panel:refresh(nowMs)
        check(rgb(panel.actionButton.textColor, GREEN) and panel._stateY ~= nil
            and panel._tripDrawY == panel._stateY + fontH + 4,
            "(status-two-line) with a trip: two status lines and a startable state keeps the green main button")
        rect("ready")
        -- (status-main-not-stopped) / (status-main-waiting-empty) 1212b F：未停穩或 waiting 無剩餘站時主鈕是中性色，停穩且有站才綠
        state.startReason = "UI_MinidoracatAutoDrive_TripNotStopped"
        panel:refresh(nowMs)
        local notStoppedNeutral = rgb(panel.actionButton.textColor, MUTED)
        -- (status-not-stopped-calm) 1212d：玩家剛按停止、車還在滑只是等停穩，灰點白字，不用錯誤的紅
        check(rgb(panel._statusColor, MUTED) and rgb(panel._stateColor, TEXT)
            and panel._whyFull == getText("UI_MinidoracatAutoDrive_TripNotStopped"),
            "(status-not-stopped-calm) a rolling car after a stop reads on a grey dot in plain text, not red")
        state.startReason = nil
        panel:refresh(nowMs)
        check(notStoppedNeutral and rgb(panel.actionButton.textColor, GREEN),
            "(status-main-not-stopped) a rolling trip start guard keeps the main button neutral and turns green once stopped")
        trip.data.stops[3].status = "arrived"
        trip.revision = trip.revision + 1
        panel:refresh(nowMs)
        check(panel._tripRemaining == 0 and rgb(panel.actionButton.textColor, MUTED),
            "(status-main-waiting-empty) waiting with zero remaining stops keeps the main button neutral")
        trip.data.stops[3].status = "pending"
        trip.revision = trip.revision + 1
        panel:refresh(nowMs)
        -- (status-line2-single-stop-no-chip) 1212b Q：單站行程第 2 行不顯示「1/1」晶片，總站數 > 1 才顯示
        local savedStops, savedCount, savedCur = trip.data.stops, trip.data.count, trip.data.currentStopId
        trip.data.stops = { { id = 1, label = "ONLY", status = "pending" } }
        trip.data.count, trip.data.currentStopId = 1, 1
        trip.phase = "navigating"
        trip.revision = trip.revision + 1
        panel:refresh(nowMs)
        check(panel._tripTotal == 1 and panel._chipX == nil,
            "(status-line2-single-stop-no-chip) a single-stop trip omits the 1/1 chip on status line two")
        trip.data.stops, trip.data.count, trip.data.currentStopId = savedStops, savedCount, savedCur
        trip.phase = "waiting"
        trip.revision = trip.revision + 1
        panel:refresh(nowMs)
        -- (status-line2-chip-edge) 1212b I：第 2 行原因或行程字寬度落在差 1..gap px 臨界區間時，站數晶片仍須留在欄內不消失
        do
            local savedMaxW = panel._tripMaxW
            local gap = panel._detourGap
            local chipW = textManager:MeasureStringX(UIFont.Small, panel._tripCounter) + 8
            local edgeWhy = string.rep("W", 12) -- 84px
            local whyW = textManager:MeasureStringX(UIFont.Small, edgeWhy)
            local okWhy, okTrip = true, true
            for delta = 1, gap do
                -- maxW = whyW + chipW + gap*2 - delta：舊碼預留 chipW+gap 會放行 edgeWhy，前進 gap*2 後把晶片擠爆
                panel._tripMaxW = whyW + chipW + gap * 2 - delta
                panel._whyFull, panel._whyShort = edgeWhy, nil
                panel._tripText, panel._whyText, panel._chipX, panel._chipW = nil, nil, nil, nil
                panel:placeStatusLine2(nil)
                if not (panel._chipX ~= nil and panel._chipX + panel._chipW <= panel._statusX + panel._tripMaxW) then
                    okWhy = false
                end
                panel._whyFull, panel._whyShort = nil, nil
                panel._tripShort = nil
                panel._tripText, panel._whyText, panel._chipX, panel._chipW = nil, nil, nil, nil
                panel:placeStatusLine2(edgeWhy)
                if not (panel._chipX ~= nil and panel._chipX + panel._chipW <= panel._statusX + panel._tripMaxW) then
                    okTrip = false
                end
            end
            panel._tripMaxW = savedMaxW
            panel:refresh(nowMs)
            check(okWhy and okTrip,
                "(status-line2-chip-edge) at 1..gap px tight widths on status line two, the stop-count chip stays visible inside the column (why="
                    .. tostring(okWhy) .. ", trip=" .. tostring(okTrip) .. ")")
        end
        -- (status-width-areawait) 1212b W：AreaWait 狀態字須納入 STATUS_WIDTH_KEYS 保留寬度
        do
            local savedArea = texts.UI_MinidoracatAutoDrive_HUDStatusAreaWait
            local baseMaxW = panel._tripMaxW
            texts.UI_MinidoracatAutoDrive_HUDStatusAreaWait = string.rep("A", 120)
            panel:applyLayout()
            local grownMaxW = panel._tripMaxW
            texts.UI_MinidoracatAutoDrive_HUDStatusAreaWait = savedArea
            panel:applyLayout()
            check(grownMaxW > baseMaxW,
                "(status-width-areawait) HUDStatusAreaWait is measured in STATUS_WIDTH_KEYS (base="
                    .. tostring(baseMaxW) .. ", grown=" .. tostring(grownMaxW) .. ")")
        end
        -- 無框架時，仍能從提示看完整原因。
        state.stopKey, state.stopAgoMs = "UI_MinidoracatAutoDrive_AnimalBlockStop", 5 * 60000
        panel:refresh(nowMs)
        check(rgb(panel._stateColor, RED) and panel._whyText == "ANIMAL SENTENCE 5 MIN AGO"
            and panel._whyX == panel._statusX and panel._tripTextY == panel._tripDrawY,
            "(status-stop-line2) a forced stop is red with the whole sentence and its age on line two when it fits ("
                .. tostring(panel._whyText) .. ")")
        rect("stopped")
        local sentence = texts.UI_MinidoracatAutoDrive_AnimalBlockStop
        texts.UI_MinidoracatAutoDrive_AnimalBlockStop = string.rep("ANIMAL ", math.ceil(panel._tripMaxW / 49) + 1)
        panel:refresh(nowMs)
        local lineRight = panel._chipX and panel._chipX + panel._chipW
            or panel._tripText and panel._tripTextX + textManager:MeasureStringX(UIFont.Small, panel._tripText)
            or panel._whyX + textManager:MeasureStringX(UIFont.Small, panel._whyText)
        check(panel._whyText == "5 MIN AGO" and panel._tripText ~= nil and panel._tripTextX > panel._whyX
            and panel.statusTip.tooltip:find("ANIMAL ANIMAL", 1, true) ~= nil
            and lineRight <= panel._statusX + panel._tripMaxW,
            "(status-stop-line2) without the framework the age, next stop and tooltip still fit")
        do
            local baseH, baseY = panel.height, panel.y
            local actionY, gearY = panel.actionButton.y, panel.gearButtons[1].y
            local savedUI, savedDraw = MinidoracatUI, panel.drawText
            local calls, drawn = 0, {}
            local first, last = string.rep("ANIMAL ", math.floor((panel.width - 64) / 49)) .. "STOP", "CHECK ROUTE"
            texts.UI_MinidoracatAutoDrive_AnimalBlockStop = first .. " " .. last
            MinidoracatUI = { v1 = { API_MAJOR = 1, API_REVISION = 16, CAPABILITIES = { textWrap = true },
                Text = { wrap = function(text, width, font)
                    calls = calls + 1
                    if text == first .. " " .. last and width == panel.width - panel._statusX - panel._dotX
                            and font == UIFont.Small then return { first, last } end
                end } } }
            panel:refresh(nowMs)
            local extra = fontH * 2 + panel._detourGap
            check(panel.height == baseH + extra and panel.y == baseY - extra
                and panel.actionButton.y == actionY + extra and panel.gearButtons[1].y == gearY + extra
                and panel._tripTextY == panel._tripDrawY and panel._tripText ~= nil and panel._whyText == "5 MIN AGO"
                and panel.statusTip.visible and panel.statusTip.y == panel._stateY,
                "(status-stop-expand) grow up without moving controls, hiding the tooltip or losing the next stop")
            panel.drawText = function(_, text, x, y)
                if x == panel._statusX and y < panel._stateY then drawn[#drawn + 1] = {text, y} end
            end
            local reads, measures = getTextCalls, measureCalls
            panel:prerender()
            panel.drawText = savedDraw
            check(#drawn == 2 and drawn[1][1] == first and drawn[2][1] == last
                and drawn[1][2] >= 0 and drawn[2][2] == drawn[1][2] + fontH
                and drawn[2][2] + fontH <= panel._stateY and reads == getTextCalls and measures == measureCalls,
                "(status-stop-draw) draw the complete reason above the status without remeasuring")
            state.stopAgoMs = 6 * 60000
            panel:refresh(nowMs)
            check(calls == 1 and panel.height == baseH + extra,
                "(status-stop-stable) an updated age does not rewrap the same long reason")
            panel:setCollapsed(true)
            panel:refresh(nowMs)
            local folded = not panel._stopLines and panel.height < baseH
            panel:setCollapsed(false)
            panel:refresh(nowMs)
            check(folded and panel.height == baseH + extra,
                "(status-stop-fold) folding hides the reason; reopening restores it")
            texts.UI_MinidoracatAutoDrive_AnimalBlockStop = sentence
            panel:refresh(nowMs)
            check(not panel._stopLines and panel.height == baseH and panel.y == baseY
                and panel.actionButton.y == actionY and panel.gearButtons[1].y == gearY,
                "(status-stop-shrink) a short reason restores the original panel")
            texts.UI_MinidoracatAutoDrive_AnimalBlockStop = first .. " " .. last
            panel:refresh(nowMs)
            state.stopKey, state.stopAgoMs = nil, nil
            panel:refresh(nowMs)
            check(not panel._stopLines and panel.height == baseH and panel.y == baseY and not panel._stopTip,
                "(status-stop-clear) clearing the forced stop leaves no banner or tooltip")
            MinidoracatUI.v1.Text.wrap = function() error("unavailable") end
            state.stopKey, state.stopAgoMs = "UI_MinidoracatAutoDrive_AnimalBlockStop", 0
            panel:refresh(nowMs)
            check(panel.height == baseH and panel.statusTip.visible and panel.statusTip.tooltip:find(last, 1, true),
                "(status-stop-fallback) a failed wrap keeps the original panel and the complete tooltip")
            texts.UI_MinidoracatAutoDrive_AnimalBlockStop = sentence
            MinidoracatUI = savedUI
        end
        state.stopKey, state.stopAgoMs = nil, nil
        -- 其他啟動守門：紅字，完整原因在第 2 行，主鈕按不下去＝中性
        state.startReason = "UI_MinidoracatAutoDrive_EngineOff"
        panel:refresh(nowMs)
        check(panel._stateText == "ENGINE OFF" and rgb(panel._stateColor, RED) and panel._whyText == "ENGINE REASON"
            and rgb(panel.actionButton.textColor, MUTED),
            "(status-why-line2) a start guard is red on line one with its sentence on line two and a neutral main button")
        -- 尚無路線（沒有行程）：1212b G：只有 notarget 才用灰點＋HUDHintNoRoute；building 走建路中、noroad 走找不到路（紅），不另請求路線
        texts.UI_MinidoracatAutoDrive_HUDHintNoRoute = "SET A DESTINATION"
        texts.UI_MinidoracatAutoDrive_RouteNotReady = "NO ROUTE YET SENTENCE"
        texts.UI_MinidoracatAutoDrive_SummonCode_NO_ROUTE = "NO ROUTE FOUND"
        trip.phase = nil
        trip.revision = trip.revision + 1
        state.startReason = "UI_MinidoracatAutoDrive_RouteNotReady"
        local savedRouteState, savedReq = MDAD.Drive.routeState, MinidoracatMiniMapAPI.requestRoute
        local reqCalls = 0
        MinidoracatMiniMapAPI.requestRoute = function() reqCalls = reqCalls + 1; return nil, "noroad" end
        MDAD.Drive.routeState = { [0] = "notarget" }
        panel:refresh(nowMs)
        check(rgb(panel._statusColor, MUTED) and rgb(panel._stateColor, TEXT) and panel._whyText == "SET A DESTINATION"
            and rgb(panel.actionButton.textColor, MUTED) and panel.statusTip.tooltip == "NO ROUTE YET SENTENCE",
            "(status-noroute-neutral) no route: grey dot, plain state, the short hint on line two, neutral main button")
        check(panel._noRoute == true and reqCalls == 0,
            "(status-route-notarget) notarget uses grey no-route hint without requesting a route")
        MDAD.Drive.routeState[0] = "building"
        panel:refresh(nowMs)
        check(panel._noRoute == false and rgb(panel._statusColor, BLUE) and rgb(panel._stateColor, TEXT)
            and panel._stateText == "BUILD" and panel._whyText ~= "SET A DESTINATION"
            and rgb(panel.actionButton.textColor, MUTED) and reqCalls == 0,
            "(status-route-building) building shows preparing state on blue dot instead of set-destination hint (state="
                .. tostring(panel._stateText) .. ", why=" .. tostring(panel._whyText) .. ")")
        MDAD.Drive.routeState[0] = "noroad"
        panel:refresh(nowMs)
        check(panel._noRoute == false and rgb(panel._statusColor, RED) and rgb(panel._stateColor, RED)
            and panel._whyText == "NO ROUTE FOUND" and rgb(panel.actionButton.textColor, MUTED) and reqCalls == 0,
            "(status-route-noroad) noroad stays red with no-route-found reason instead of grey set-destination hint (why="
                .. tostring(panel._whyText) .. ")")
        MDAD.Drive.routeState, MinidoracatMiniMapAPI.requestRoute = savedRouteState, savedReq
        panel:refresh(nowMs)
        check(panel._stateY ~= nil and panel._tripDrawY == panel._stateY + fontH + 4,
            "(status-two-line) without a trip the status column still has two lines")
        rect("noroute")
        state.startReason = nil
        state.active, state.token = true, "follow"
        panel:refresh(nowMs)
        check(rgb(panel.actionButton.textColor, RED), "(status-main-fixed) driving keeps the red stop button")
        rect("driving")
        state.token = "blocked"
        panel:refresh(nowMs)
        check(panel.detourButton.visible, "(status-main-fixed) blocked shows the reroute pill")
        rect("blocked")
        state.active, state.token = false, "follow"
        local same = true
        for i = 2, #rects do
            if rects[i].key ~= rects[1].key then same = false end
        end
        check(same and #rects == 6, "(status-main-fixed) the main button keeps one rectangle across six states ("
            .. rects[1].name .. "=" .. rects[1].key .. ", " .. rects[#rects].name .. "=" .. rects[#rects].key .. ")")
        -- 第 1 行 Medium 縮到 fontH+4：換一個較高的 Medium 字型，縮放比照算、欄高不跟著長
        panel:refresh(nowMs)
        local fh = textManager.getFontHeight
        textManager.getFontHeight = function(_, f) return f == UIFont.Medium and 24 or fontH end
        panel:applyLayout()
        panel:refresh(nowMs)
        panel.zoomDraws = {}
        panel:prerender()
        local d = panel.zoomDraws[1]
        check(d ~= nil and d.text == panel._stateText and math.abs(d.zoom * 24 - (fontH + 4)) < 1e-9
            and panel._tripDrawY - panel._stateY == fontH + 4
            and panel._tripDrawY + fontH + 2 - panel._stateY <= fontH * 2 + 2 + 4,
            "(status-two-line) line one is Medium zoomed to the small line height plus 4; the column grows at most 4px")
        textManager.getFontHeight = fh
        panel:applyLayout()
    end

    trip.phase = "waiting"
    trip.data.stops[3].status = "pending"
    trip.data.currentStopId = 2
    trip.revision = trip.revision + 1

    -- 四主題＋精簡單行＋窄分割 viewport：行程行可以退讓，操作控制不能被裁掉。
    for _, layoutMode in ipairs({ 1, 2 }) do
        options:getOption("HUDLayout"):setValue(layoutMode)
        for theme = 1, 4 do
            options:getOption("HUDTheme"):setValue(theme)
            options:apply()
            panel:refresh(nowMs)
            local label = "layout " .. layoutMode .. " theme " .. theme
            check(panel.actionButton.visible and panel.actionButton.x >= 0
                and panel.actionButton.x + panel.actionButton.width <= panel.width,
                label .. ": trip action stays reachable inside the panel")
            check(panel.actionButton.title == "TRIP CONTINUE",
                label .. ": trip action keeps its waiting-phase meaning")
            checkPolicyPills(panel, label)
            if panel._tripText then
                local right = panel._tripTextX
                    + textManager:MeasureStringX(UIFont.Small, panel._tripText)
                local limit = panel._tripDrawY and (panel._statusX + panel._tripMaxW)
                    or panel._speedX
                check(right <= limit, label .. ": trip line never overruns the next column")
            end
        end
    end
    options:getOption("HUDTheme"):setValue(1)
    options:getOption("HUDLayout"):setValue(1)
    options:getOption("HUDScale"):setValue(3)
    viewportWidth = 640
    fire(Events.OnResolutionChange)
    panel:refresh(nowMs)
    check(panel.width <= viewportWidth - 16 and panel.actionButton.visible
        and panel.actionButton.x >= 0
        and panel.actionButton.x + panel.actionButton.width <= panel.width,
        "narrow split viewport keeps the trip action inside the panel")
    if panel._tripText then
        check(panel._tripTextX
            + textManager:MeasureStringX(UIFont.Small, panel._tripText) <= panel._speedX,
            "narrow split viewport trip line still ends before the speed column")
    end
    viewportWidth = 1920
    options:getOption("HUDScale"):setValue(2)

    -- 收合徽章只剩狀態燈／現速／時間；行程行讓位，展開後回來。
    panel:setCollapsed(true)
    panel:refresh(nowMs)
    check(panel._tripText == nil, "collapsed badge drops the trip line")
    panel:setCollapsed(false)
    panel:refresh(nowMs)
    check(panel._tripText ~= nil, "expanding restores the trip line")

    -- 行程消失（清空／換角色）：面板必須回到原本的單站 HUD。
    trip.phase = nil
    panel:refresh(nowMs)
    check(panel._hasTrip == false and panel._tripText == nil
        and panel.actionButton.title == "START",
        "losing the itinerary returns the HUD to the single-stop layout")

    MinidoracatMiniMapAPI.navApiVersion = nil
    MinidoracatMiniMapAPI.getNavLeg = nil
    MinidoracatMiniMapAPI.getNavItinerary = nil
    MDAD.Drive.continueItinerary = nil
    options:apply()
    panel:refresh(nowMs)
end

-- 接續模式（navApiVersion 7／快照 schemaVersion 2）：HUD 只讀 trip.autoContinue，
-- 寫入只有「玩家從原版選單挑了」這一條路，走 API.setNavContinuation(pn, revision, bool)。
-- 這段守的是：不自己寫、不自己發車；expectedRevision 被拒有原因；模式與停靠旗標的
-- 顯示優先序；v6／缺 setter／舊快照都不得出現假亮的新控制；四主題與精簡單行下
-- 新藥丸不覆蓋任何既有控制；waiting 的「已停靠 A／接著去 B」兩個名字不互換。
do
    local trip = {
        phase = "navigating", revision = 20, stopId = 2, autoContinue = true,
        legCalls = 0, snapshotCalls = 0, setCalls = 0,
        setOk = true, setReason = nil, continueCalls = 0,
    }
    trip.data = {
        schemaVersion = 2,
        count = 3,
        currentStopId = 2,
        autoContinue = true,
        stops = {
            { id = 1, x = 100, y = 200, label = "HOME", status = "arrived" },
            { id = 2, x = 300, y = 400, label = "GAS STATION", status = "pending" },
            -- 第三站被玩家標成「一定停等」：自動接續下仍然要看得出來
            { id = 3, x = 500, y = 600, label = "CABIN", status = "pending", pause = true },
        },
    }
    MinidoracatMiniMapAPI.navApiVersion = 7
    MinidoracatMiniMapAPI.getNavLeg = function()
        trip.legCalls = trip.legCalls + 1
        if not trip.phase then return nil, "noitinerary" end
        return "leg", trip.stopId, 300, 400, trip.phase, trip.revision
    end
    MinidoracatMiniMapAPI.getNavItinerary = function()
        trip.snapshotCalls = trip.snapshotCalls + 1
        if not trip.phase then return nil, "noitinerary" end
        trip.data.revision = trip.revision
        trip.data.autoContinue = trip.autoContinue
        return trip.data
    end
    -- 契約：setNavContinuation(pn, expectedRevision, enabled) → true, "ok" 或 false, reason[, detail]
    MinidoracatMiniMapAPI.setNavContinuation = function(pn, expected, enabled)
        trip.setCalls = trip.setCalls + 1
        if pn ~= 0 or expected ~= trip.revision then return false, "stale" end
        if not trip.setOk then return false, trip.setReason, "detail" end
        trip.revision = trip.revision + 1
        trip.autoContinue = enabled == true
        return true, "ok"
    end
    MDAD.Drive.continueItinerary = function()
        trip.continueCalls = trip.continueCalls + 1
        return true
    end
    state.active, state.token, state.startReason, state.legReportWhy = false, "follow", nil, nil
    nowMs = nowMs + 6000
    options:getOption("HUDTheme"):setValue(1)
    options:getOption("HUDLayout"):setValue(1)
    options:getOption("HUDScale"):setValue(2)
    options:apply()
    panel:refresh(nowMs)

    -- 只是顯示：讀快照不寫設定、也不碰自駕
    check(panel.contButton.visible and panel.contButton.valueText == "CONT AUTO",
        "a v7 snapshot shows the continuation pill carrying the trip's own value")
    checkEq(trip.setCalls, 0, "reading the trip never writes the continuation setting")
    checkEq(trip.continueCalls, 0, "showing the continuation control never starts autodrive")
    check(panel._tripFull and panel._tripFull:find("GAS STATION", 1, true)
        and panel._tripFull:find("(HOLD)", 1, true) == nil,
        "an ordinary auto-continued target is not marked as a forced wait")

    -- 目前目標本身被標成停等：模式是自動，但旗標優先顯示
    trip.data.currentStopId, trip.stopId = 3, 3
    trip.data.stops[2].status = "arrived"
    trip.revision = trip.revision + 1
    panel:refresh(nowMs)
    check(panel._tripFull and panel._tripFull:find("CABIN", 1, true)
        and panel._tripFull:find("(HOLD)", 1, true),
        "auto mode still shows that this particular stop waits for you")

    -- waiting：兩個站名不互換，主鈕是明確的「繼續自駕」，狀態字講階段
    trip.phase = "waiting"
    trip.data.currentStopId, trip.stopId = 2, 2
    trip.data.stops[3].status = "pending"
    trip.revision = trip.revision + 1
    panel:refresh(nowMs)
    local atPos = panel._tripFull and panel._tripFull:find("GAS STATION", 1, true)
    local nextPos = panel._tripFull and panel._tripFull:find("CABIN", 1, true)
    check(atPos and nextPos and atPos < nextPos,
        "waiting reports the stop already reached first, then the one it will head to")
    check(panel._tripFull:find("(HOLD)", 1, true),
        "the forced wait of the next stop is visible while auto mode is on")
    checkEq(panel.actionButton.title, "TRIP CONTINUE",
        "waiting offers an explicit autodrive continuation")
    checkEq(panel._statusText, "STOPPED OVER",
        "waiting states the phase instead of the single-stop 'ready to engage'")

    -- 選單：兩項、目前值不可再選、挑了才寫一次，且帶畫面上那份快照的 revision
    local setsBefore, continuesBefore = trip.setCalls, trip.continueCalls
    click(panel.contButton)
    local menu = ISContextMenu.lastMenu
    check(menu and #menu.options == 2 and menu.player == 0,
        "the pill opens the vanilla context menu for this player with exactly the two modes")
    check(menu.options[1].isDisabled == true and menu.options[1].checkMark == true
        and menu.options[2].isDisabled ~= true and panel.contButton._menu == menu,
        "the mode already in force is greyed with a tick and cannot be re-picked; the other one can")
    checkEq(trip.setCalls, setsBefore, "opening the menu writes nothing by itself")
    check(menu:pick("MENU STEP"), "the stop-by-stop option is selectable")
    checkEq(trip.continueCalls, continuesBefore,
        "switching the continuation mode never starts autodrive or claims a leg")
    checkEq(state.active, false, "switching the mode never toggles the single-stop session either")
    checkEq(panel.contButton.valueText, "CONT STEP", "the pill immediately shows the stored new value")
    check(panel._tripFull and panel._tripFull:find("(HOLD)", 1, true) == nil,
        "stop-by-stop mode drops the per-stop wait marker: every stop waits anyway")
    checkEq(panel.contButton.tooltip, "CONT TIP",
        "the pill explains itself in a tooltip instead of relying on its colour")

    -- 繪製只讀快取；圖形與字的位置由實際 draw capture 驗收，不綁 draw-call 數量。
    local glyphTexts, glyphMeasures = getTextCalls, measureCalls
    panel.contButton:render()
    check(getTextCalls == glyphTexts and measureCalls == glyphMeasures,
        "painting the pill performs no translation lookup and no text measurement")

    -- expectedRevision 過期：被拒要有一句能行動的原因，值不得假裝改掉。
    -- 契約：API 回傳的 reason 是 enum（stale／…），不是翻譯鍵，HUD 不做鍵探測。
    click(panel.contButton)
    local staleMenu = ISContextMenu.lastMenu
    trip.revision = trip.revision + 1
    panel:refresh(nowMs)
    check(staleMenu:pick("MENU AUTO"), "the old menu can still receive the delayed click")
    checkEq(panel._statusText, "MODE UNCHANGED",
        "a stale-revision rejection is reported on the HUD instead of failing silently")
    check(panel.actionButton.tooltip
        and panel.actionButton.tooltip:find("CONT FAILED SENTENCE", 1, true),
        "the full rejection sentence reaches the main button tooltip")
    checkEq(panel.contButton.valueText, "CONT STEP",
        "a rejected switch keeps showing the value that is really stored")
    trip.setOk, trip.setReason = false, "nonav"
    click(panel.contButton)
    ISContextMenu.lastMenu:pick("MENU AUTO")
    checkEq(panel._statusText, "MODE UNCHANGED",
        "any other rejection enum is reported the same actionable way, never as a raw token")
    -- 行駛安全狀態不能被通知蓋掉，但切換失敗仍須有完整文字出口。
    for _, token in ipairs({ "follow", "build", "blocked" }) do
        state.active, state.token = true, token
        trip.phase, trip.revision = "navigating", trip.revision + 1
        panel:refresh(nowMs)
        local status, mode = panel._statusText, trip.autoContinue
        click(panel.contButton)
        ISContextMenu.lastMenu:pick(mode and "MENU STEP" or "MENU AUTO")
        check(panel._statusText == status and trip.autoContinue == mode,
            token .. ": rejected mode changes preserve driving status and the saved mode")
        check(panel.contButton.tooltip:find("CONT FAILED SENTENCE", 1, true),
            token .. ": the mode control exposes its full failure while driving")
    end
    state.active, state.token = false, "follow"
    trip.phase, trip.revision = "waiting", trip.revision + 1
    trip.setOk, trip.setReason = true, nil
    nowMs = nowMs + 6000
    panel:refresh(nowMs)

    -- 快照自己帶的 trip.reason（Core enum）：被擋下的接續要壓過階段字，
    -- 但 manual／cancelled 是正常停止，不能講成錯誤。
    trip.data.reason = "unavailable"
    trip.revision = trip.revision + 1
    panel:refresh(nowMs)
    checkEq(panel._statusText, "CONTINUATION BLOCKED",
        "a gate-blocked continuation outranks the stopover phase wording")
    check(panel.actionButton.tooltip
        and panel.actionButton.tooltip:find("CANNOT CONTINUE SENTENCE", 1, true),
        "the blocked-continuation sentence reaches the main button tooltip")
    checkEq(panel.actionButton.title, "TRIP CONTINUE",
        "a blocked continuation still lets the player retry explicitly")
    trip.data.reason = "manual"
    trip.revision = trip.revision + 1
    panel:refresh(nowMs)
    checkEq(panel._statusText, "STOPPED OVER",
        "a normal manual stop keeps the phase wording instead of an error")
    trip.data.reason = "noroad"
    trip.revision = trip.revision + 1
    panel:refresh(nowMs)
    checkEq(panel._statusText, "NO ROUTE",
        "no-route reuses the existing route failure label instead of a new invented one")
    trip.data.reason = nil
    trip.revision = trip.revision + 1
    panel:refresh(nowMs)

    -- 目前站是被略過而不是已停靠：顯示要誠實
    trip.data.stops[2].status = "skipped"
    trip.revision = trip.revision + 1
    panel:refresh(nowMs)
    check(panel._tripFull and panel._tripFull:find("SKIPPED GAS STATION", 1, true)
        and panel._tripFull:find("CABIN", 1, true),
        "a skipped current stop is reported as skipped, not as a stop that was reached")
    checkEq(panel._statusText, "STOP SKIPPED", "the phase label says skipped too")
    trip.data.stops[2].status = "arrived"
    trip.revision = trip.revision + 1
    panel:refresh(nowMs)

    -- HUD 永遠不因 phase 變化播聲音（完成／停靠的語音只由 Driver 事件發）
    local voiceBefore = #voiceCalls
    for _, phaseName in ipairs({ "navigating", "waiting", "completed", "paused", "approach" }) do
        trip.phase = phaseName
        trip.revision = trip.revision + 1
        panel:refresh(nowMs)
    end
    checkEq(#voiceCalls, voiceBefore,
        "no trip phase transition, completion included, ever plays a voice line from the HUD")
    trip.phase = "waiting"
    trip.revision = trip.revision + 1
    panel:refresh(nowMs)

    -- Driver 的錯誤與車控危險提示永遠壓過行程字
    state.active, state.token = true, "blocked"
    state.legReportWhy = "UI_MinidoracatAutoDrive_TripLost"
    panel:refresh(nowMs)
    checkEq(panel._statusText, "CONTROL RETURNED",
        "a driver failure still outranks every trip phase wording")
    state.legReportWhy = nil
    panel:refresh(nowMs)
    checkEq(panel._statusText, "HOLDING",
        "braking and waiting keeps priority over the trip message")
    state.token = "build"
    panel:refresh(nowMs)
    checkEq(panel.actionButton.title, "CANCEL PREP",
        "the preparation phase reads as a cancel, not as stopping a moving car")
    state.active, state.token = false, "follow"

    -- 沒有待辦站的 waiting：不得假裝可以出發
    trip.data.stops[3].status = "arrived"
    trip.data.currentStopId, trip.stopId = 3, 3
    trip.revision = trip.revision + 1
    panel:refresh(nowMs)
    check(panel.actionButton.title == "START" and panel._tripFull == "AT CABIN DONE",
        "a waiting stop with nothing left pending falls back to the single-stop action")
    local idleContinues = trip.continueCalls
    click(panel.actionButton)
    checkEq(trip.continueCalls, idleContinues,
        "that fallback never routes through the trip continuation entry")
    state.active = false
    trip.data.stops[3].status = "pending"
    trip.data.currentStopId, trip.stopId = 2, 2
    trip.phase = "waiting"
    trip.revision = trip.revision + 1
    panel:refresh(nowMs)

    -- 降級：v6、缺 setter、舊快照都不得出現一顆假亮的新控制
    MinidoracatMiniMapAPI.navApiVersion = 6
    panel:refresh(nowMs)
    check(panel._hasTrip and not panel.contButton.visible
        and panel.contButton.valueText == nil,
        "v6 keeps the trip HUD but offers no continuation control at all")
    local v6Sets = trip.setCalls
    panel:onContinuation()
    checkEq(trip.setCalls, v6Sets, "the continuation entry is inert without the v7 setter")
    MinidoracatMiniMapAPI.navApiVersion = 7
    local liveSetter = MinidoracatMiniMapAPI.setNavContinuation
    MinidoracatMiniMapAPI.setNavContinuation = nil
    panel:refresh(nowMs)
    check(not panel.contButton.visible,
        "a v7 version field without the setter still shows no continuation control")
    MinidoracatMiniMapAPI.setNavContinuation = liveSetter
    trip.autoContinue = nil
    trip.revision = trip.revision + 1
    panel:refresh(nowMs)
    check(not panel.contButton.visible,
        "a snapshot that carries no autoContinue value shows no continuation control")
    trip.autoContinue = true
    trip.revision = trip.revision + 1
    panel:refresh(nowMs)
    check(panel.contButton.visible and panel.contButton.valueText == "CONT AUTO",
        "the control returns once the schema really carries the value")

    -- 四主題＋精簡單行：新藥丸永遠在面板內，且不覆蓋任何既有控制
    local function noOverlap(a, b, label)
        check(not (a.visible and b.visible
                and a.x < b.x + b.width and b.x < a.x + a.width
                and a.y < b.y + b.height and b.y < a.y + a.height), label)
    end
    -- 2560 寬：假字型的右翼比 1920 儀表右側寬，側掛會被逐側空間判定摺右翼、藏起續行藥丸（實機 1920 放得下）
    viewportWidth = 2560
    for _, layoutMode in ipairs({ 1, 2 }) do
        options:getOption("HUDLayout"):setValue(layoutMode)
        for theme = 1, 4 do
            options:getOption("HUDTheme"):setValue(theme)
            options:apply()
            panel:refresh(nowMs)
            local label = "layout " .. layoutMode .. " theme " .. theme
            check(panel.contButton.visible, label .. ": continuation pill stays reachable")
            check(not (panel._etaX ~= nil and not panel.zombieButton.visible),
                label .. ": the estimate column never outlives the policy pills (it yields first)")
            if panel.autoButton.visible then checkAutoPill(label) end
            check(panel.contButton.x >= 0
                and panel.contButton.x + panel.contButton.width <= panel.width
                and panel.contButton.y >= 0
                and panel.contButton.y + panel.contButton.height <= panel.height,
                label .. ": continuation pill stays inside the panel")
            check(panel.contButton.valueText ~= nil,
                label .. ": continuation pill always carries its short word, not colour alone")
            noOverlap(panel.contButton, panel.corpseButton, label .. ": clear of the corpse pill")
            noOverlap(panel.contButton, panel.autoButton, label .. ": clear of the auto-reroute pill")
            noOverlap(panel.contButton, panel.actionButton, label .. ": clear of the main button")
            noOverlap(panel.contButton, panel.volumeSlider, label .. ": clear of the volume slider")
            noOverlap(panel.contButton, panel.themeButton, label .. ": clear of the style button")
            noOverlap(panel.contButton, panel.collapseButton, label .. ": clear of the hide button")
            noOverlap(panel.contButton, panel.voiceButton, label .. ": clear of the voice button")
            noOverlap(panel.contButton, panel.gearButtons[4], label .. ": clear of the gear row")
        end
    end
    viewportWidth = 1920
    options:getOption("HUDTheme"):setValue(1)
    options:getOption("HUDLayout"):setValue(1)
    options:apply()
    panel:setCollapsed(true)
    panel:refresh(nowMs)
    check(not panel.contButton.visible, "the collapsed badge drops the continuation pill too")
    panel:setCollapsed(false)
    panel:refresh(nowMs)

    -- 行程消失：控制與值都要收乾淨
    trip.phase = nil
    panel:refresh(nowMs)
    check(not panel.contButton.visible and panel.contButton.valueText == nil
        and panel.actionButton.title == "START",
        "losing the itinerary removes the continuation control and its value")

    MinidoracatMiniMapAPI.navApiVersion = nil
    MinidoracatMiniMapAPI.getNavLeg = nil
    MinidoracatMiniMapAPI.getNavItinerary = nil
    MinidoracatMiniMapAPI.setNavContinuation = nil
    MDAD.Drive.continueItinerary = nil
    options:apply()
    panel:refresh(nowMs)
end

-- 回家鈕（MiniMap navApiVersion 8：getNavHome／goNavHome）：能力守衛分級（v7、缺任一函式、
-- 非數字版本都不出現）；家座標只在 250ms refresh 讀、prerender 不碰；五種回傳各自的提示；
-- HUD 絕不發車（不 toggle、不 continueItinerary）；四主題×兩版面都貼主鈕左側、不覆蓋其他控制。
do
    texts.UI_MinidoracatMiniMap_GoHome = "GO HOME"
    texts.UI_MinidoracatMiniMap_BtnGoHome = "HOME TIP"
    texts.UI_MinidoracatMiniMap_HomeNotSet = "NO HOME SET SENTENCE"
    texts.UI_MinidoracatMiniMap_AlreadyHome = "ALREADY HOME SENTENCE"
    texts.UI_MinidoracatAutoDrive_HUDHomeReady = "HOME READY PRESS START"
    texts.UI_MinidoracatAutoDrive_HUDHomeDriving = "DRIVING HOME"
    texts.UI_MinidoracatAutoDrive_HUDHomeBusy = "STOP AUTODRIVE FIRST"
    texts.UI_MinidoracatAutoDrive_HUDHomeFailed = "HOME FAILED"
    texts.UI_MinidoracatAutoDrive_NeedGPS = "NEED GPS SENTENCE"
    local halos = {}
    HaloTextHelper = {
        addGoodText = function(p, text) halos[#halos + 1] = { p = p, good = true, text = text } end,
        addBadText = function(p, text) halos[#halos + 1] = { p = p, good = false, text = text } end,
    }
    local home = { x = 1000, y = 2000, label = "MY BASE", getCalls = 0, goCalls = 0 }
    local api = MinidoracatMiniMapAPI
    -- 契約：getNavHome(pn) → (x, y, label) 或 (nil, reason)；goNavHome(pn) → (ok, reason, detailKey)
    api.getNavHome = function(pn)
        home.getCalls = home.getCalls + 1
        if pn ~= 0 then return nil, "badargs" end
        if not home.x then return nil, "nohome" end
        return home.x, home.y, home.label
    end
    api.goNavHome = function(pn)
        home.goCalls, home.lastPn = home.goCalls + 1, pn
        return home.ok, home.reason, home.detail
    end
    local toggles, continues = 0, 0
    local liveToggle = MDAD.Drive.toggle
    MDAD.Drive.toggle = function() toggles = toggles + 1; state.active = not state.active end
    MDAD.Drive.continueItinerary = function() continues = continues + 1; return true end
    -- (fsd-done-stale) Tesla 抵達後沒按「完成」就換坐一般車：卡片的完成旗標還在，一般版面的主鈕仍要照常啟動（1212b）
    do
        local liveFSD, dones = MDADFSD, 0
        MDADFSD = { done = function() dones = dones + 1 end }
        panel._fsdDone, panel._fsd = true, false
        local t0 = toggles
        panel:onAction()
        check(dones == 0 and toggles == t0 + 1,
            "(fsd-done-stale) a stale FSD arrival flag must not hijack a normal car's main button (done "
                .. dones .. ", toggles " .. (toggles - t0) .. ")")
        MDADFSD, panel._fsdDone, panel._fsd = liveFSD, nil, nil
        state.active, toggles = false, t0
    end
    state.active, state.token, state.startReason, state.legReportWhy = false, "follow", nil, nil
    options:getOption("HUDTheme"):setValue(1)
    options:getOption("HUDLayout"):setValue(1)
    options:apply()

    -- 能力守衛：v7 Core／v8 缺任一函式／字串版本都不得出現，也不得去探 getNavHome
    api.navApiVersion = 7
    panel:refresh(nowMs)
    check(not panel.homeButton.visible, "a v7 core shows no home button")
    checkEq(home.getCalls, 0, "a v7 core is never probed for a home")
    api.navApiVersion = 8
    local liveGo, liveGet = api.goNavHome, api.getNavHome
    api.goNavHome = nil
    panel:refresh(nowMs)
    check(not panel.homeButton.visible, "a v8 version field without goNavHome shows no home button")
    api.goNavHome, api.getNavHome = liveGo, nil
    panel:refresh(nowMs)
    check(not panel.homeButton.visible, "a v8 version field without getNavHome shows no home button")
    api.getNavHome, api.navApiVersion = liveGet, "8"
    panel:refresh(nowMs)
    check(not panel.homeButton.visible, "a non-numeric version field shows no home button")
    checkEq(home.getCalls, 0, "no degraded core is ever asked for a home")
    local goBefore = home.goCalls
    panel:onHome()
    checkEq(home.goCalls, goBefore, "the home entry is inert without the v8 API")

    api.navApiVersion = 8
    panel:refresh(nowMs)
    local hb, ab = panel.homeButton, panel.actionButton
    check(hb.visible and hb.enable, "a v8 core shows an enabled home button")
    checkEq(hb.title, "GO HOME", "without the framework house icon the button falls back to translated text")
    checkEq(hb.tooltip, "HOME TIP\nMY BASE", "the tooltip explains the action and names the saved home")
    check(hb.x + hb.width + 4 == ab.x and hb.y >= ab.y and hb.y + hb.height <= ab.y + ab.height,
        "the home button sits right next to the main action on the same row")
    local setTextR = hb.textColor.r

    -- 節流：250ms 內的 UI tick 與每幀 prerender 都不跨界讀家
    local reads = home.getCalls
    nowMs = nowMs + 100
    panel:update()
    panel:prerender()
    checkEq(home.getCalls, reads, "home is not re-read inside the 250ms window or while painting")
    nowMs = nowMs + 200
    panel:update()
    checkEq(home.getCalls, reads + 1, "home is re-read once per 250ms refresh")
    local tipTexts = getTextCalls
    panel:refresh(nowMs)
    local perRefresh = getTextCalls - tipTexts
    home.label = "MY BASE 2"
    tipTexts = getTextCalls
    panel:refresh(nowMs)
    checkEq(hb.tooltip, "HOME TIP\nMY BASE 2", "a renamed home refreshes the tooltip")
    check(getTextCalls - tipTexts > perRefresh, "the tooltip is rebuilt only when the home changed")

    -- 未設家：照樣可按，外觀較暗；按下說明怎麼設
    home.x = nil
    panel:refresh(nowMs)
    check(hb.visible and hb.enable, "without a home the button stays clickable")
    check(hb.textColor.r < setTextR, "without a home the button reads dimmer than with one")
    checkEq(hb.tooltip, "HOME TIP\nNO HOME SET SENTENCE", "the tooltip says how to set a home")
    home.x = 1000

    local function press(ok, reason, detail)
        home.ok, home.reason, home.detail = ok, reason, detail
        local n = #halos
        click(hb)
        return halos[n + 1], #halos - n
    end
    -- ok＋停著：只提示可以出發，絕不發車
    local halo, n = press(true, "ok")
    checkEq(home.lastPn, 0, "the button passes its own player number")
    check(n == 1 and halo.good and halo.text == "HOME READY PRESS START" and halo.p == player,
        "ok while parked tells the player they can engage autodrive to leave")
    check(toggles == 0 and continues == 0 and state.active == false,
        "going home never starts autodrive by itself")
    -- ok＋自駕中：Driver 自然改往家，HUD 只確認、不 toggle
    state.active, state.token = true, "follow"
    panel:refresh(nowMs)
    halo, n = press(true, "ok")
    check(n == 1 and halo.good and halo.text == "DRIVING HOME",
        "ok while driving confirms the drive now heads home")
    check(toggles == 0 and continues == 0 and state.active == true,
        "going home while driving neither stops nor restarts autodrive")
    state.active = false
    panel:refresh(nowMs)
    -- prompted：MiniMap 已開確認窗，HUD 不重複提示
    _, n = press(true, "prompted")
    checkEq(n, 0, "prompted adds no HUD notice on top of the MiniMap confirmation")
    -- 失敗：每個 enum 都是完整句，不外露 enum
    local failures = {
        { "nohome", nil, "NO HOME SET SENTENCE" },
        { "athome", nil, "ALREADY HOME SENTENCE" },
        { "busy", nil, "STOP AUTODRIVE FIRST" },
        { "notstopped", nil, "STOP THE CAR FIRST" },
        { "blocked", "UI_MinidoracatAutoDrive_NeedGPS", "NEED GPS SENTENCE" },
        { "blocked", nil, "HOME FAILED" },
        { "failed", nil, "HOME FAILED" },
        { "stale", nil, "HOME FAILED" },
    }
    for _, case in ipairs(failures) do
        halo, n = press(false, case[1], case[2])
        check(n == 1 and halo.good == false and halo.text == case[3],
            case[1] .. (case[2] and "+detail" or "") .. ": reported as " .. case[3])
    end
    check(toggles == 0 and continues == 0 and state.active == false,
        "no refusal path touches the autodrive session either")

    -- 版面：四主題×兩版面都貼主鈕左側、在面板內、不蓋任何既有控制；收合／摺左翼時隱藏
    local function overlap(a, b)
        return a.visible and b.visible and a.x < b.x + b.width and b.x < a.x + a.width
            and a.y < b.y + b.height and b.y < a.y + a.height
    end
    for _, layoutMode in ipairs({ 1, 2 }) do
        options:getOption("HUDLayout"):setValue(layoutMode)
        for theme = 1, 4 do
            options:getOption("HUDTheme"):setValue(theme)
            options:apply()
            panel:refresh(nowMs)
            local label = "layout " .. layoutMode .. " theme " .. theme
            check(hb.visible and hb.x >= 0 and hb.y >= 0 and hb.x + hb.width <= panel.width
                and hb.y + hb.height <= panel.height, label .. ": home button visible inside the panel")
            check(hb.x + hb.width <= ab.x and ab.x - (hb.x + hb.width) <= 8
                and hb.y < ab.y + ab.height and ab.y < hb.y + hb.height,
                label .. ": home button sits beside the main action")
            for _, other in ipairs({ "actionButton", "collapseButton", "wingButton", "themeButton",
                    "voiceButton", "volumeSlider", "cycleButton", "zombieButton", "corpseButton",
                    "autoButton", "speedButton", "contButton", "detourButton" }) do
                check(not overlap(hb, panel[other]), label .. ": home button clear of " .. other)
            end
            for i = 1, 4 do
                check(not overlap(hb, panel.gearButtons[i]), label .. ": home button clear of gear " .. i)
            end
            -- 側掛左翼下列：行車時間欄的字不得碰到左移後的 chevron（字不是子元件，
            -- 上面的控制重疊檢查看不到它）
            if panel._style == 4 and panel._timeX then
                local timeRight = panel._timeX + math.max(
                    textManager:MeasureStringX(UIFont.Small, panel._timeLabel),
                    textManager:MeasureStringX(UIFont.Small, panel._clockText))
                check(timeRight <= panel.wingButton.x,
                    label .. ": the drive-time column stays clear of the shifted left-wing chevron")
            end
        end
    end
    options:getOption("HUDLayout"):setValue(1)
    options:getOption("HUDTheme"):setValue(4)
    options:apply()
    panel:setWing("left", true)
    check(not hb.visible, "a folded left wing hides the home button with the main action")
    panel:setWing("left", false)
    options:getOption("HUDTheme"):setValue(1)
    options:apply()
    panel:setCollapsed(true)
    panel:refresh(nowMs)
    check(not hb.visible, "the collapsed badge hides the home button")
    panel:setCollapsed(false)
    panel:refresh(nowMs)

    -- 降回 v7：按鈕收掉、主鈕回到原位
    api.navApiVersion = nil
    panel:refresh(nowMs)
    check(not hb.visible, "losing the v8 API removes the home button again")
    api.getNavHome, api.goNavHome = nil, nil
    MDAD.Drive.toggle = liveToggle
    MDAD.Drive.continueItinerary = nil
    HaloTextHelper = nil
    panel:refresh(nowMs)
end

vehicle._module = false
sandbox.NeedItemForAutoDrive = true
panel:refresh(nowMs)
check(not panel.visible, "missing required module hides HUD")
sandbox.NeedItemForAutoDrive = false
panel:refresh(nowMs)
check(panel.visible, "sandbox bypass shows HUD without module")
ISUIHandler.allUIVisible = false
panel:refresh(nowMs)
check(not panel.visible, "global UI hide also hides HUD")
ISUIHandler.allUIVisible = true
panel:refresh(nowMs)
check(panel.visible, "HUD converges visible after global UI returns")

player._vehicle = nil
dashboards[0].vehicle = nil
fire(Events.OnExitVehicle, player)
check(not panel.visible, "exit event hides HUD immediately")
player._vehicle = vehicle
dashboards[0].vehicle = true
fire(Events.OnEnterVehicle, player)
check(panel.visible, "enter event restores HUD immediately")
fire(Events.OnPlayerDeath, player)
check(not panel.added and panel._dashboard == nil,
    "player death removes panel and drops the dashboard reference")
fire(Events.OnPlayerDeath, player2)
check(not panel2.added, "second split-screen panel cleans up independently")

-- Driver 載入失敗（Kahlua 結構上限超標＝整個 MDAD_Driver.lua chunk 一行都不執行，
-- MDAD.Drive 不存在）。HUD 必須印一行安裝級診斷就退場：不發布 facade、不註冊事件。
-- 少了這條，每 250ms 一輪的 hudState 會變成 "attempted index: hudState of
-- non-table" 洗爆 console，把真正的根因那一行推出捲軸。
local function handlerCount()
    local n = 0
    for _, event in pairs(Events) do n = n + #event.handlers end
    return n
end
local liveHUD, liveDrive = MDAD.HUD, MDAD.Drive
for _, broken in ipairs({ { case = "MDAD.Drive missing", drive = nil },
                          { case = "Drive.hudState missing", drive = {} } }) do
    local baseline = handlerCount()
    local logged = 0
    local realPrint = print
    print = function() logged = logged + 1 end
    MDAD.HUD, MDAD.Drive = nil, broken.drive
    loadHUD()
    print = realPrint
    check(MDAD.HUD == nil, broken.case .. ": HUD facade not published")
    checkEq(handlerCount(), baseline, broken.case .. ": no engine events registered")
    checkEq(logged, 1, broken.case .. ": exactly one install-level diagnostic line")
end
-- 正面對照：閘門不是「永遠退場」——Drive 完整時同一份檔案照樣發布 HUD。
MDAD.Drive = liveDrive
loadHUD()
check(type(MDAD.HUD) == "table" and type(MDAD.HUD.Panel) == "table",
    "intact Drive still publishes the HUD facade through the same guard")
MDAD.HUD = liveHUD

-- 圖示模式（2026-09-02 使用者裁定：控制鈕改圖示省空間，說明看 tooltip）：
-- getTexture 回得到 hud_*.png 時，控制鈕／策略藥丸收成方鈕、標題清空、字形依狀態染色；
-- 缺圖（getTexture 回 nil）＝整套退回文字寬與文字標題。快取在 chunk 層，故重載 HUD 再測。
local iconLoads = {}
function getTexture(path)
    iconLoads[#iconLoads + 1] = path
    if path:find("^media/ui/MinidoracatAutoDrive/hud_") then
        return { path = path, getWidthOrig = function() return 32 end, getHeightOrig = function() return 32 end }
    end
    return nil
end
MDAD.HUD = nil -- 讓 chunk 重跑（頂部 `if MDAD.HUD then return end`），圖示快取歸零
loadHUD()
local iconPanel = MDAD.HUD.Panel:new(0)
iconPanel:initialise(); iconPanel:instantiate()
iconPanel:refresh(nowMs)
check(iconPanel.themeButton.width == iconPanel.themeButton.height
    and iconPanel.collapseButton.width == iconPanel.collapseButton.height
    and iconPanel.voiceButton.width == iconPanel.voiceButton.height
    and iconPanel.zombieButton.width == iconPanel.zombieButton.height,
    "icons present: control buttons and policy pills become squares")
check(iconPanel.themeButton.image and iconPanel.themeButton.image.path:find("hud_palette.png", 1, true)
    and iconPanel.themeButton.title == ""
    and iconPanel.collapseButton.image.path:find("hud_chevron_down.png", 1, true)
    and iconPanel.voiceButton.image.path:find("hud_speaker_on.png", 1, true)
    and iconPanel.zombieButton.image.path:find("hud_zombie.png", 1, true)
    and iconPanel.corpseButton.image.path:find("hud_corpse.png", 1, true)
    and iconPanel.autoButton.image.path:find("hud_detour.png", 1, true)
    and iconPanel.autoButton.width == iconPanel.autoButton.height and iconPanel.autoButton.title == ""
    and iconPanel.animalButton.image.path:find("hud_animal.png", 1, true)
    and iconPanel.animalButton.width == iconPanel.animalButton.height and iconPanel.animalButton.title == "",
    "icons present: glyphs replace titles (palette / chevron / speaker / zombie / corpse / detour / paw)")
check(iconPanel.voiceButton.textureColor.g > 0.7 and iconPanel.voiceButton.textureColor.r < 0.5,
    "voice-on glyph is tinted green (state lives in the tint, explanation in the tooltip)")
iconPanel:setCollapsed(true)
check(iconPanel.collapseButton.image.path:find("hud_chevron_up.png", 1, true),
    "collapsed badge flips the chevron upward")
iconPanel:setCollapsed(false)
optionSets.MinidoracatAutoDrive:getOption("HUDTheme"):setValue(4)
iconPanel:applyLayout()
check(iconPanel.wingButton.image.path:find("hud_chevron_right.png", 1, true)
    and iconPanel.collapseButton.image.path:find("hud_chevron_left.png", 1, true),
    "wings theme: each chevron points toward the dashboard while expanded")
iconPanel:setWing("left", true)
check(iconPanel.wingButton.image.path:find("hud_chevron_left.png", 1, true),
    "folded left wing points outward to expand")
optionSets.MinidoracatAutoDrive:getOption("HUDTheme"):setValue(1)
local seen = 0
for i = 1, #iconLoads do if iconLoads[i]:find("hud_palette.png", 1, true) then seen = seen + 1 end end
checkEq(seen, 1, "each icon is looked up once and cached for the chunk lifetime")

-- (hud-width) 遊戲字型＋真翻譯 16 語（圖示模式＝正式出貨的方鈕）：1920 寬、1x 字級，金屬與玻璃都排得出雙行完整版、主鈕在面板內。
do
    local W = dofile("scripts/dash_width.lua")
    if not W.lang("EN") then
        print("[SKIP] (hud-width) game fonts not found (set PZ_PATH)")
    else
        local savedMS, savedFH, savedGT = textManager.MeasureStringX, textManager.getFontHeight, getText
        local bad, widths = {}, {}
        for _, lang in ipairs(W.LANGS) do
            local L = W.lang(lang)
            textManager.MeasureStringX, textManager.getFontHeight, getText = L.measure, L.height, L.text
            for _, theme in ipairs({ 1, 2 }) do
                optionSets.MinidoracatAutoDrive:getOption("HUDTheme"):setValue(theme)
                iconPanel:applyLayout()
                iconPanel:refresh(nowMs)
                if theme == 1 then widths[#widths + 1] = lang .. "=" .. iconPanel.width end
                if not iconPanel._stateY or iconPanel.width > viewportWidth
                    or iconPanel.actionButton.x + iconPanel.actionButton.width > iconPanel.width then
                    bad[#bad + 1] = lang .. " theme " .. theme .. " w=" .. iconPanel.width
                end
            end
        end
        textManager.MeasureStringX, textManager.getFontHeight, getText = savedMS, savedFH, savedGT
        optionSets.MinidoracatAutoDrive:getOption("HUDTheme"):setValue(1)
        iconPanel:applyLayout()
        print("(hud-width) metal 1920 widths: " .. table.concat(widths, " "))
        check(#bad == 0, "(hud-width) 16 languages lay out the two-line full metal and glass HUD at 1920 ("
            .. table.concat(bad, "; ") .. ")")
        -- (pin-two-col) 速度明細：1x 預設字級下 CN／CH／KO／EN／TR／JP／PL 雙欄（寬 <= 字高x36），其餘 9 語單欄；都在畫面內
        -- (pin-one-col-fallback) 畫面太窄（寬-16 放不下雙欄）時連 CH 也退單欄
        local TWO = { CN = true, CH = true, KO = true, EN = true, TR = true, JP = true, PL = true }
        local pinBad, whyBad, pinW = {}, {}, {}
        for _, lang in ipairs(W.LANGS) do
            local L = W.lang(lang)
            textManager.MeasureStringX, textManager.getFontHeight, getText = L.measure, L.height, L.text
            iconPanel:applyLayout()
            pinW[#pinW + 1] = lang .. "=" .. iconPanel._pinW .. (iconPanel._pinTwo and "x2" or "x1")
            if iconPanel._pinTwo ~= (TWO[lang] == true) or iconPanel._pinW > viewportWidth - 16
                or iconPanel._pinTwo and iconPanel._pinW > iconPanel._smallH * 36 then
                pinBad[#pinBad + 1] = lang .. " w=" .. iconPanel._pinW .. " two=" .. tostring(iconPanel._pinTwo)
            end
            local prefixW = L.measure(nil, UIFont.Small, L.text("UI_MinidoracatAutoDrive_HUDSpeedRowWhy") .. " ")
            for _, k in ipairs({ "SlowWhy_none", "SlowWhy_vehicle", "SlowWhy_idle" }) do
                local w = prefixW + L.measure(nil, UIFont.Small, L.text("UI_MinidoracatAutoDrive_" .. k))
                if w > iconPanel._pinW - 24 then
                    whyBad[#whyBad + 1] = lang .. " " .. k .. " " .. w .. ">" .. (iconPanel._pinW - 24)
                end
            end
        end
        local L = W.lang("CH")
        textManager.MeasureStringX, textManager.getFontHeight, getText = L.measure, L.height, L.text
        local savedVw = viewportWidth
        iconPanel:applyLayout()
        viewportWidth = iconPanel._pinW + 15
        iconPanel:applyLayout()
        local narrowOne = iconPanel._pinTwo == false and iconPanel._pinW <= viewportWidth - 16
        viewportWidth = savedVw
        textManager.MeasureStringX, textManager.getFontHeight, getText = savedMS, savedFH, savedGT
        iconPanel:applyLayout()
        print("(pin-two-col) speed details 1x widths: " .. table.concat(pinW, " "))
        check(#pinBad == 0, "(pin-two-col) speed details go two-column in exactly the 7 languages that fit 36 font heights ("
            .. table.concat(pinBad, "; ") .. ")")
        check(#whyBad == 0, "(pin-why-no-overflow) all three categoryless SlowWhy lines fit inside _pinW - 24 across 16 languages ("
            .. table.concat(whyBad, "; ") .. ")")
        check(narrowOne, "(pin-one-col-fallback) a screen narrower than the two-column box drops CH to one column")
        -- (pin-server-none-fit) 1212b B：右欄因素無因素時顯示 HUDSpeedServerNone，rv 初值須納入它
        local savedNone = texts.UI_MinidoracatAutoDrive_HUDSpeedServerNone
        texts.UI_MinidoracatAutoDrive_HUDSpeedServerNone = string.rep("N", 60)
        iconPanel:applyLayout()
        local rlW = math.max(
            textManager:MeasureStringX(UIFont.Small, getText("UI_MinidoracatAutoDrive_HUDSpeedRowCurve")),
            textManager:MeasureStringX(UIFont.Small, getText("UI_MinidoracatAutoDrive_HUDSpeedRowVis")),
            textManager:MeasureStringX(UIFont.Small, getText("UI_MinidoracatAutoDrive_HUDSpeedRowFactor")))
        local noneMinRight = 8 + 14 + rlW + 12 + 60 * 7 + 8
        local pinWWithLongNone = iconPanel._pinW
        texts.UI_MinidoracatAutoDrive_HUDSpeedServerNone = savedNone
        iconPanel:applyLayout()
        check(pinWWithLongNone >= noneMinRight,
            "(pin-server-none-fit) measurePin includes HUDSpeedServerNone in the right column width (got "
                .. tostring(pinWWithLongNone) .. ", need >=" .. tostring(noneMinRight) .. ")")
        -- (fsd-4x-blocked) 1212b E（有圖示模式）：4x 大字配窄卡（504/464）受阻時，先保留停止短字再把改道鈕切為同列圖示方鈕
        do
            local FONTS = (os.getenv("PZ_PATH") or "D:/SteamLibrary/steamapps/common/ProjectZomboid") .. "/media/fonts/"
            local f4c = {}
            local function readRaw(p) local f = io.open(p, "rb"); if not f then return nil end; local s = f:read("*a"); f:close(); return s end
            local function utf8W(m, s)
                local w, i, n = 0, 1, #(s or "")
                while i <= n do
                    local c, cp, len = string.byte(s, i), 0, 1
                    if c < 0x80 then cp = c
                    elseif c < 0xE0 then cp, len = (c % 0x20) * 64 + string.byte(s, i + 1) % 64, 2
                    elseif c < 0xF0 then cp, len = ((c % 0x10) * 64 + string.byte(s, i + 1) % 64) * 64 + string.byte(s, i + 2) % 64, 3
                    else cp, len = (((c % 8) * 64 + string.byte(s, i + 1) % 64) * 64 + string.byte(s, i + 2) % 64) * 64 + string.byte(s, i + 3) % 64, 4 end
                    w = w + (m.adv[cp] or 0); i = i + len
                end
                return w
            end
            local function font4x(lang)
                local names = {}
                for _, code in ipairs(lang == "EN" and { "EN" } or { "EN", lang }) do
                    local s = readRaw(FONTS .. code .. "/fonts.txt")
                    for name, body in (s or ""):gmatch("font%s+(%w+)%s*(%b{})") do
                        local fn = body:match("fnt%s*=%s*([^,%s]+)")
                        if fn then names[name] = fn end
                    end
                end
                local f, small = {}, nil
                for _, name in ipairs({ "Small", "Medium", "Large" }) do
                    local fn = names[name]
                    for _, c in ipairs(fn and { lang .. "/4x/" .. fn, lang .. "/" .. fn, "EN/4x/" .. fn, "EN/" .. fn, fn } or {}) do
                        if not f4c[c] then
                            local s = readRaw(FONTS .. c)
                            if s then
                                local m = { h = tonumber(s:match("lineHeight=(%d+)")), adv = {} }
                                for id, adv in s:gmatch("char id=(%d+)[^\n]-xadvance=(%-?%d+)") do m.adv[tonumber(id)] = tonumber(adv) end
                                f4c[c] = m
                            end
                        end
                        if f4c[c] then
                            if UIFont[name] ~= nil then f[UIFont[name]] = f4c[c] end
                            if name == "Small" then small = f4c[c] end
                            break
                        end
                    end
                end
                return function(_, font, s) return utf8W(f[font] or small, s) end, function(_, font) return (f[font] or small).h end
            end
            local savedFsd, savedTesla, savedLarge = MDADFSD, MinidoracatTeslaAPI, UIFont.Large
            local savedActive, savedToken = state.active, state.token
            UIFont.Large = "large"
            dofile("MOD/MinidoracatAutoDriveFor42/Contents/mods/MinidoracatAutoDriveFor42/42/media/lua/client/MDAD_FSD.lua")
            local tsW = 504
            MinidoracatTeslaAPI = { hudRect = function() return 4, 968, tsW, 112, true end }
            local badIcon = {}
            for _, lang in ipairs(W.LANGS) do
                local L = W.lang(lang)
                local m4, h4 = font4x(lang)
                textManager.MeasureStringX, textManager.getFontHeight, getText = m4, h4, L.text
                for _, w in ipairs({ 464, 504 }) do
                    tsW = w
                    state.active, state.token = true, "blocked"
                    iconPanel:syncDashboardBeforeRefresh()
                    iconPanel:refresh(nowMs)
                    iconPanel:refresh(nowMs)
                    local cx, cw = iconPanel._fCX, iconPanel._fCW
                    local db, ab = iconPanel.detourButton, iconPanel.actionButton
                    local tag = lang .. "@" .. w
                    local why = nil
                    if not (db:isVisible() and ab:isVisible()) then
                        why = tag .. " hidden"
                    elseif db.width <= 0 or ab.width <= 0 then
                        why = tag .. " non-pos w=" .. db.width .. "/" .. ab.width
                    elseif textManager:MeasureStringX(UIFont.Small, db.title or "") > db.width then
                        why = tag .. " detour clip " .. tostring(db.title) .. " w=" .. db.width
                    elseif textManager:MeasureStringX(UIFont.Small, ab.title or "") > ab.width then
                        why = tag .. " stop clip " .. tostring(ab.title) .. " w=" .. ab.width
                    elseif db.x < cx or db.x + db.width > cx + cw or ab.x < cx or ab.x + ab.width > cx + cw then
                        why = tag .. " out of col"
                    elseif db.x < ab.x + ab.width and ab.x < db.x + db.width and db.y < ab.y + ab.height and ab.y < db.y + db.height then
                        why = tag .. " overlap"
                    elseif (lang == "TR" or lang == "RU") and not (db.image ~= nil and db.y == ab.y) then
                        why = tag .. " expected same-row icon detour"
                    end
                    if why then badIcon[#badIcon + 1] = why end
                end
            end
            textManager.MeasureStringX, textManager.getFontHeight, getText = savedMS, savedFH, savedGT
            state.active, state.token = savedActive, savedToken
            MinidoracatTeslaAPI, UIFont.Large, MDADFSD = savedTesla, savedLarge, savedFsd
            iconPanel._tsX, iconPanel._fsd = nil, false
            iconPanel:applyLayout()
            iconPanel:refresh(nowMs)
            check(#badIcon == 0, "(fsd-4x-blocked) 16 languages x 464/504 at 4x font with detour icon keep detour as a"
                .. " same-row square glyph and stop unclipped (" .. table.concat(badIcon, "; ") .. ")")
        end
    end
end

-- 真 PZ 字型與原版 ISButton 的離線 draw capture 所對應的幾何回歸：
-- 真字高 1x＝Small 19／Medium 29、4x＝Small 38／Medium 45，量寬以「一個 CJK 佔一格
-- 字高、半形佔半格」估。捕捉到的三類問題都守在這裡：320 寬時樣式／語音／收合／檔位
-- 掉出面板、巡航欄的字壓到主鈕、4x 側掛把檔位列推到負 Y 且底列超出儀表板高度。
-- 圖示模式（方鈕）與離線繪製同條件；本測試量寬仍是下列估算模型。
do
    local realMeasure, realHeight = textManager.MeasureStringX, textManager.getFontHeight
    local themeOption = optionSets.MinidoracatAutoDrive:getOption("HUDTheme")
    -- v8 回家鈕一起進幾何回歸；框架 house 圖示在時收成方鈕（UIFor42 rev 4 art icon）。
    MinidoracatUI = { v1 = { API_MAJOR = 1, API_REVISION = 6, Icons = { get = function(name)
        if name == "house" then return { path = "mui_art_house.png" } end
        return nil
    end } } }
    MinidoracatMiniMapAPI.navApiVersion = 8
    MinidoracatMiniMapAPI.getNavHome = function() return 10, 20, "HOME" end
    MinidoracatMiniMapAPI.goNavHome = function() return true, "ok" end
    MinidoracatMiniMapAPI.getNavLeg = function() return nil, nil, nil, nil, "waiting", 1 end
    MinidoracatMiniMapAPI.getNavItinerary = function()
        return { revision = 1, count = 2, currentStopId = 1, autoContinue = true, stops = {
            { id = 1, label = "HOME", status = "arrived", pause = false },
            { id = 2, label = "CABIN", status = "pending", pause = false },
        } }
    end
    MinidoracatMiniMapAPI.setNavContinuation = function() return true, "ok" end
    iconPanel:setWing("left", false)
    iconPanel:setWing("right", false)
    iconPanel:refresh(nowMs)
    check(iconPanel.homeButton.visible and iconPanel.homeButton.image
        and iconPanel.homeButton.image.path == "mui_art_house.png"
        and iconPanel.homeButton.title == ""
        and iconPanel.homeButton.width == iconPanel.homeButton.height,
        "framework house icon present: the home button becomes a square glyph button")

    local function useFontProfile(smallH, mediumH)
        textManager.getFontHeight = function(_, font)
            return font == UIFont.Medium and mediumH or smallH
        end
        textManager.MeasureStringX = function(_, font, text)
            local h = font == UIFont.Medium and mediumH or smallH
            local half, width, i = math.floor(h / 2), 0, 1
            while i <= #text do
                local byte = text:byte(i)
                if byte >= 0xF0 then width, i = width + h, i + 4
                elseif byte >= 0xE0 then width, i = width + h, i + 3
                elseif byte >= 0xC0 then width, i = width + h, i + 2
                else width, i = width + half, i + 1 end
            end
            return width
        end
        -- TextManager.MeasureStringY（ISButton:render 以它置中標題；單行＝字高）
        textManager.MeasureStringY = function(_, font)
            return font == UIFont.Medium and mediumH or smallH
        end
    end
    -- 「可見的子元件有幾個掉出面板」：一格斷言涵蓋全部控制，出事時看數字就知道規模。
    local function outside(p)
        local n = 0
        for i = 1, #p.children do
            local child = p.children[i]
            if child.visible and (child.x < 0 or child.y < 0
                    or child.x + child.width > p.width
                    or child.y + child.height > p.height) then
                n = n + 1
            end
        end
        return n
    end

    for _, profile in ipairs({ { name = "1x", small = 19, medium = 29 },
                               { name = "4x", small = 38, medium = 45 } }) do
        useFontProfile(profile.small, profile.medium)
        for _, width in ipairs({ 320, 640, 1920 }) do
            viewportWidth = width
            for theme = 1, 4 do
                themeOption:setValue(theme)
                iconPanel:applyLayout()
                iconPanel:refresh(nowMs)
                local label = "CH " .. profile.name .. " " .. width .. "px theme " .. theme
                checkEq(outside(iconPanel), 0,
                    label .. ": every visible control stays inside the panel")
                checkPolicyPills(iconPanel, label)
                check(iconPanel.actionButton.visible and iconPanel.collapseButton.visible,
                    label .. ": the main action and the fold entry never degrade away")
                local hb = iconPanel.homeButton
                if hb.visible then
                    for i = 1, #iconPanel.children do
                        local other = iconPanel.children[i]
                        check(other == hb or not (other.visible
                                and hb.x < other.x + other.width and other.x < hb.x + hb.width
                                and hb.y < other.y + other.height and other.y < hb.y + hb.height),
                            label .. ": the home button overlaps no other visible control")
                    end
                end
                -- 側翼縮小字（_tz）時字寬照縮後算，同 production textWidth
                local function sw(s)
                    local w = textManager:MeasureStringX(UIFont.Small, s)
                    return iconPanel._tz and math.ceil(w * iconPanel._tz) or w
                end
                if iconPanel._capX then
                    local capRight = math.max(iconPanel._capX + sw(iconPanel._capLabel),
                        iconPanel._capValueX + sw(iconPanel._capText))
                    check(capRight <= (hb.visible and hb.x or iconPanel.actionButton.x),
                        label .. ": cruise text never reaches the main button")
                else
                    check(iconPanel._capValueX == nil,
                        label .. ": a yielded cruise column leaves no stale coordinate")
                end
                if iconPanel._speedX == nil then
                    check(iconPanel._effectiveLayout == 2 and not iconPanel._showStatusText,
                        label .. ": only the ultra-narrow single row may drop the speed column")
                end
                -- 預計剩餘（1005i）：有座標時整欄（欄名與最寬數值）接在行車時間欄之後、面板之內、不壓任何可見控制
                if iconPanel._etaX then
                    local fh = iconPanel._fontH
                    local ex = iconPanel._etaX
                    local er = math.max(ex + sw(iconPanel._etaLabel),
                        iconPanel._etaValueX + sw(getText("UI_MinidoracatAutoDrive_HUDEtaMinutes", "999")))
                    local ey = math.min(iconPanel._etaLabelY, iconPanel._etaValueY)
                    local eb = math.max(iconPanel._etaLabelY, iconPanel._etaValueY) + fh
                    local tr = math.max(iconPanel._timeX + sw(iconPanel._timeLabel),
                        iconPanel._timeValueX + sw("00:00:00"))
                    local hits = 0
                    for i = 1, #iconPanel.children do
                        local c = iconPanel.children[i]
                        if c == iconPanel.etaTip then c = { visible = false } end -- 提示區本來就蓋在這欄上
                        if c.visible and ex < c.x + c.width and c.x < er and ey < c.y + c.height and c.y < eb then
                            hits = hits + 1
                        end
                    end
                    check(ex >= tr and er <= iconPanel.width and hits == 0,
                        label .. ": the estimate column follows the drive time inside the panel and covers no control ("
                        .. hits .. " hits)")
                    -- 滑鼠提示區（1005j）：自駕中有估計時蓋住整欄字、不出這一欄
                    local was = { state.active, state.token, state.eta, state.etaDist }
                    state.active, state.token, state.eta, state.etaDist = true, "follow", 245, 2310
                    iconPanel:refresh(nowMs)
                    local z = iconPanel.etaTip
                    check(z.visible and z.x == ex and z.y == ey and z.y + z.height == eb and z.x + z.width <= er
                        and z.tooltip ~= nil, label .. ": the distance tooltip zone covers the estimate column only")
                    state.active, state.token, state.eta, state.etaDist = was[1], was[2], was[3], was[4]
                    iconPanel:refresh(nowMs)
                end
            end
        end
    end

    -- 一般解析度不得無故退化：1x／1920 四個主題都照選的走，仍是完整展開版面。
    useFontProfile(19, 29)
    viewportWidth = 1920
    for theme = 1, 4 do
        themeOption:setValue(theme)
        iconPanel:applyLayout()
        checkEq(iconPanel._style, theme,
            "CH 1x 1920px keeps the chosen theme " .. theme)
        checkEq(iconPanel._effectiveLayout, 1,
            "CH 1x 1920px theme " .. theme .. " stays on the full layout")
        check(iconPanel._etaX ~= nil, "CH 1x 1920px theme " .. theme .. " shows the estimate column")
    end
    themeOption:setValue(4)
    iconPanel:applyLayout()
    check(iconPanel.height <= dashboards[0].height - 7
        and iconPanel.actionButton.visible and iconPanel.gearButtons[1].visible,
        "CH 1x wings still fit the visible dashboard band with both wings open")

    -- 側翼縮小字（1109b，使用者選 A）：三列排不進可見儀表高時，側翼的 Small 字縮到剛好排得下（列高＝字高＋6），
    -- 不退回金屬。4x（38px）在本 fixture 的 103px 可見帶縮成 25px。
    -- 4000 寬：假字型 38px 的左翼約 1118，比 1920／2560 置中儀表的左側（704／1024）寬，會被逐側空間判定退回金屬。
    viewportWidth = 4000
    useFontProfile(38, 45)
    themeOption:setValue(4)
    iconPanel:applyLayout()
    check(iconPanel._style == 4 and iconPanel._tz ~= nil and iconPanel.gearButtons[1].y >= 0
        and outside(iconPanel) == 0 and iconPanel.y == dashboards[0].y + 7
        and iconPanel.height == dashboards[0].height - 7,
        "CH 4x wings shrink their text to fit the 103px band instead of handing over to the top layout")
    -- 畫面太窄（左翼展開＋儀表＋摺起的右翼都放不下）才退回：上掛金屬貼在儀表板上方，不得壓進儀表板
    -- (wings-fallback-hidden-silent) / (wings-fallback-toast-once) / (wings-noted-cleared-on-destroy) 1212b O：
    -- 面板尚未可見（例如 createChildren 還沒上車時）不得先跳 Toast 或鎖住 wingsNoted；面板可見（refresh）才跳一次，
    -- 連續重排不重複；側翼排成功後再退回才再跳；destroyPanel 清掉 wingsNoted。
    local toasts = {}
    local savedDiag = MDADDiagnostics
    MDADDiagnostics = { toast = function(text) toasts[#toasts + 1] = text end }
    viewportWidth = 900
    -- 1. 還沒上車／面板不可見時建立面板（createChildren 呼叫 applyLayout）：不得跳 Toast 也不得記 wingsNoted
    MDAD.HUD.wingsNoted[1] = nil
    local hiddenP = MDAD.HUD.Panel:new(1)
    hiddenP:initialise()
    hiddenP:instantiate()
    hiddenP:setVisible(false)
    hiddenP:applyLayout()
    check(#toasts == 0 and MDAD.HUD.wingsNoted[1] == nil,
        "(wings-fallback-hidden-silent) createChildren/applyLayout on an off-screen panel does not toast or mark wingsNoted (toasts="
            .. #toasts .. ", noted=" .. tostring(MDAD.HUD.wingsNoted[1]) .. ")")
    -- 2. 面板可見（refresh）時才跳一次；連續 applyLayout/refresh 不重複；排回側翼後再退回才再跳
    iconPanel:applyLayout()
    iconPanel:refresh(nowMs)
    iconPanel:applyLayout()
    iconPanel:refresh(nowMs)
    iconPanel:applyLayout()
    iconPanel:refresh(nowMs)
    local onceN = #toasts
    viewportWidth = 4000
    iconPanel:applyLayout()
    iconPanel:refresh(nowMs)
    viewportWidth = 900
    iconPanel:applyLayout()
    iconPanel:refresh(nowMs)
    iconPanel:applyLayout()
    iconPanel:refresh(nowMs)
    check(onceN == 1 and #toasts == 2 and toasts[1] == "WINGS FALLBACK",
        "(wings-fallback-toast-once) falling back to metal toasts once per fallback when visible, not every layout pass (got "
            .. onceN .. " then " .. #toasts .. ")")
    -- 3. destroyPanel（例如玩家死亡）清掉 wingsNoted
    local p1Managed = MDAD.HUD.ensure(1)
    MDAD.HUD.wingsNoted[1] = true
    fire(Events.OnPlayerDeath, players[1])
    check(MDAD.HUD.wingsNoted[1] == nil and p1Managed ~= nil,
        "(wings-noted-cleared-on-destroy) destroyPanel clears HUD.wingsNoted[playerNum]")
    MDADDiagnostics = savedDiag
    checkEq(iconPanel._style, 1, "CH 4x wings hand over to the top-mounted layout on a screen too narrow for them")
    check(iconPanel._tz == nil and iconPanel.gearButtons[1].y >= 0
        and (not iconPanel.volumeSlider.visible
            or iconPanel.volumeSlider.y + iconPanel.volumeSlider.height <= iconPanel.height)
        and iconPanel.y + iconPanel.height == dashboards[0].y + 7,
        "CH 4x wings fallback docks above the dashboard at full font size instead of overflowing it")
    click(iconPanel.themeButton)
    checkEq(themeOption:getValue(), 5, "theme button cycles from Wings on to the first new dashboard")
    useFontProfile(19, 29)
    viewportWidth = 1920
    iconPanel:applyLayout()
    checkEq(iconPanel._style, 1, "restoring font size keeps the user's saved Metal selection")

    -- (wings-zoom) 本 fixture 的儀表高 110（可見 103）；42.21 原版儀表實機可見 114（E2E s3wings-*-1109c），
    -- 原版那段另在下面 (wings-zoom-114) 換儀表高驗。三列（列距＝gap）排得下就照原字（_tz nil、列距＝gap）；
    -- 排不下就縮成 fitH＝floor((可見高－2×gap)／3)－6，列距照舊＝gap、全部控制在可見帶內、樣式鈕不說退回。
    local scaleOption = optionSets.MinidoracatAutoDrive:getOption("HUDScale")
    local oldScale = scaleOption:getValue()
    local SCALES = { 0.75, 1.0, 1.25 }
    local function setDashH(d, h)
        d.height = h
        d.backgroundTex = { getWidth = function() return 512 end, getHeight = function() return h end }
    end
    local function fallbackTip(p)
        return (p.themeButton.tooltip or ""):find("UI_MinidoracatAutoDrive_HUDWingsFallback", 1, true) ~= nil
    end
    local function checkZoomed(p, small, s, band, label)
        local gap = math.max(3, math.floor(4 * SCALES[s] + 0.5))
        local rowFull = math.max(small + 6, math.floor(22 * SCALES[s] + 0.5))
        local fits = rowFull * 3 + gap * 2 <= band
        local fitH = math.floor((band - gap * 2) / 3) - 6
        local rowH = p.gearButtons[1].height
        local g1 = p.zombieButton.y - p.gearButtons[1].y - rowH
        local g2 = p.themeButton.y - p.zombieButton.y - rowH
        check(p._style == 4 and not fallbackTip(p) and g1 == gap and g2 == gap
            and (fits and p._tz == nil and p._fontH == small or not fits and p._tz == fitH / small and p._fontH == fitH)
            and p.gearButtons[1].visible and p.volumeSlider.visible and p.actionButton.visible
            and outside(p) == 0 and p.height == band,
            label .. ": wings stay, text " .. p._fontH .. "px (want " .. (fits and small or fitH) .. "), row gap "
                .. g1 .. "/" .. g2 .. " (want " .. gap .. "), every control inside the " .. band .. "px band")
    end
    viewportWidth = 2560
    themeOption:setValue(4)
    for _, small in ipairs({ 16, 19, 26, 33, 38 }) do
        useFontProfile(small, small + 10)
        for s = 1, 3 do
            scaleOption:setValue(s)
            iconPanel:applyLayout(); iconPanel:refresh(nowMs)
            checkZoomed(iconPanel, small, s, 103, "(wings-zoom) " .. small .. "px scale " .. s)
        end
    end
    -- (wings-zoom-114) 42.21 原版儀表（貼圖 121、可見 114）：33／38px 不退回，縮成 30／29／28px（縮放小／標準／大）
    setDashH(dashboards[0], 121)
    for _, small in ipairs({ 33, 38 }) do
        useFontProfile(small, small + 10)
        for s = 1, 3 do
            scaleOption:setValue(s)
            iconPanel:applyLayout(); iconPanel:refresh(nowMs)
            checkZoomed(iconPanel, small, s, 114, "(wings-zoom-114) " .. small .. "px scale " .. s)
        end
    end
    -- 縮小字實際以 UIElement.DrawText 的 zoom 參數畫；按鈕標題照縮後的寬高重新置中（ISButton:render 用原寬高置中）
    scaleOption:setValue(2)
    iconPanel:applyLayout()
    local z = iconPanel._tz
    iconPanel.zoomDraws = nil
    iconPanel:drawText("abc", 10, 20, 1, 1, 1, 1, UIFont.Small)
    local ab = iconPanel.actionButton
    local abDraws = {}
    ab.javaObject = { DrawText = function(_, _, text, x, y, zoom) abDraws[#abDraws + 1] = { x = x, y = y, zoom = zoom } end }
    ab:drawText(ab.title, 5, 7, 1, 1, 1, 1, UIFont.Small)
    ab.javaObject = nil
    local tw = textManager:MeasureStringX(UIFont.Small, ab.title)
    check(z == 29 / 38 and iconPanel.zoomDraws and iconPanel.zoomDraws[1].zoom == z and iconPanel.zoomDraws[1].x == 10
        and abDraws[1] and abDraws[1].zoom == z and math.abs(abDraws[1].x - (5 + tw * (1 - z) / 2)) < 1e-6,
        "(wings-zoom-114) 38px draws wing text at zoom 29/38 and recentres button titles by the shrunk width")
    -- 明細框、診斷行是獨立頂層框，字照原尺寸畫：行高用原字高（38），不跟側翼縮成 29
    local function nfmt(v) return tostring(v) end
    iconPanel:buildPinRows(nfmt, 120, 120, nil, 70, 60, "-", nil, 90, 100, "120", 120, nil, "-", nil, nil, 70)
    local oldDiagOn = MDAD.HUD.diagLine
    MDAD.HUD.diagLine = function() return true end
    iconPanel:refreshDiagLine("follow", 60, "curve-coast")
    MDAD.HUD.diagLine = oldDiagOn
    check(iconPanel._pinLineH == 38 + 1 and iconPanel._diagH == 38 + 4
        and iconPanel._diagW == textManager:MeasureStringX(UIFont.Small, iconPanel._diagText) + 8,
        "(wings-zoom-114) speed details and the diag line keep the full 38px text while the wings shrink to 29px")
    -- 分割畫面：每個面板各自一份縮放。P2 的儀表夠高（不縮），排完它 P1 照舊縮、畫字照舊用 P1 的倍率
    local oldDash1H = dashboards[1].height
    setDashH(dashboards[1], 200)
    -- P2 不縮字＝38px 左翼約 1118，要 4000 寬的半邊畫面才放得下（P1 已排好，不重排）
    viewportWidth = 4000
    local p2 = MDAD.HUD.Panel:new(1)
    p2:initialise(); p2:instantiate()
    p2:applyLayout()
    iconPanel.zoomDraws = nil
    iconPanel:drawText("abc", 0, 0, 1, 1, 1, 1, UIFont.Small)
    p2:drawText("abc", 0, 0, 1, 1, 1, 1, UIFont.Small)
    check(p2._style == 4 and p2._tz == nil and p2._fontH == 38 and iconPanel._tz == z and iconPanel._fontH == 29
        and iconPanel.zoomDraws and iconPanel.zoomDraws[1].zoom == z and p2.zoomDraws == nil,
        "(wings-zoom-split) a second player's tall dashboard keeps full-size text without unshrinking player 1")
    setDashH(dashboards[1], oldDash1H)
    viewportWidth = 2560
    -- (wings-fallback) 縮小字之後只剩兩種會退回金屬，樣式鈕 tooltip 說明原因：
    -- 畫面太窄（寬度），或儀表矮到縮到遊戲最小字 16px 也排不下三列（例：別的 MOD 的矮儀表）。
    -- 儀表高 71（可見 64）：縮放「小」時 13px 字就排得下三列，最小 16px 的下限讓它退回而不是縮到看不清。
    useFontProfile(19, 29)
    viewportWidth = 900
    iconPanel:applyLayout(); iconPanel:refresh(nowMs)
    check(iconPanel._style == 1 and fallbackTip(iconPanel) and iconPanel._tz == nil,
        "(wings-fallback) a screen too narrow for the wings falls back to metal and explains it on the style button")
    viewportWidth = 2560
    setDashH(dashboards[0], 71)
    for s = 1, 3 do
        scaleOption:setValue(s)
        iconPanel:applyLayout(); iconPanel:refresh(nowMs)
        check(iconPanel._style == 1 and fallbackTip(iconPanel) and iconPanel._tz == nil
            and iconPanel._fontH == 19 and iconPanel.y + iconPanel.height == dashboards[0].y + 7,
            "(wings-fallback) scale " .. s .. ": a 64px dashboard is too short even at 16px text; metal at full font")
    end
    setDashH(dashboards[0], 110)
    -- 退回後玩家改選金屬：樣式鈕不再說「側掛放不下」
    themeOption:setValue(1)
    iconPanel:applyLayout(); iconPanel:refresh(nowMs)
    check(not fallbackTip(iconPanel), "(wings-fallback) choosing metal after a wings fallback drops the fallback note")
    scaleOption:setValue(oldScale)
    viewportWidth = 1920
    -- (wings-side-space) 儀表置中、左右翼各貼一側：兩側空間要各自夠（1212a，1024×768 實機左翼被夾在螢幕左緣、
    -- 主鈕壓進儀表底下）。總寬有餘但左側差 20px＝退回金屬；左側夠、右側放不下展開的右翼＝摺右翼，不出畫面。
    do
        local dash0, oldX = dashboards[0], rawget(dashboards[0], "x")
        themeOption:setValue(4)
        viewportWidth = 2560
        iconPanel:applyLayout()
        local openL, openR = iconPanel._wingLeftW, iconPanel._wingRightW
        local wingsFirst = iconPanel._style == 4 and not iconPanel._wingLFolded and not iconPanel._wingRFolded
        viewportWidth = openL + dash0.width + openR + 100
        dash0.x = openL - 20
        iconPanel:applyLayout()
        local leftShort = iconPanel._style == 1 and iconPanel.y + iconPanel.height == dash0.y + 7
        dash0.x = openL + 120
        iconPanel:applyLayout()
        check(wingsFirst and leftShort and iconPanel._style == 4 and iconPanel._wingRFolded == true
            and not iconPanel._wingLFolded and iconPanel.x + iconPanel._wingLeftW == dash0.x
            and iconPanel.x + iconPanel.width <= viewportWidth,
            "(wings-side-space) a left side 20px short of the open left wing falls back to metal; a right side too "
                .. "narrow for the open right wing folds it; the panel stays on screen (x " .. iconPanel.x
                .. ", w " .. iconPanel.width .. ", screen " .. viewportWidth .. ")")
        -- (wings-narrow-pref) 寬度強制摺起、偏好是展開：箭頭說明寬度不夠、點了不寫偏好，拉寬後自動展開（1212b，Codex 審查）
        iconPanel:refresh(nowMs)
        local prefBefore = iconPanel._wingR
        local narrowTip = iconPanel.collapseButton.tooltip == getText("UI_MinidoracatAutoDrive_HUDWingNarrow")
        iconPanel:onCollapse()
        local prefKept = iconPanel._wingR == prefBefore and prefBefore ~= true
        dash0.x = oldX
        viewportWidth = 2560
        iconPanel:applyLayout()
        check(narrowTip and prefKept and iconPanel._style == 4 and iconPanel._wingRFolded == false
                and iconPanel._wingRNarrow == false,
            "(wings-narrow-pref) a width-forced right fold explains itself, ignores the chevron click without saving "
                .. "a fold preference, and unfolds again once the screen is wide enough (tip " .. tostring(narrowTip)
                .. ", pref kept " .. tostring(prefKept) .. ", folded " .. tostring(iconPanel._wingRFolded) .. ")")
        dash0.x = oldX
        viewportWidth = 1920
        themeOption:setValue(1)
        iconPanel:applyLayout()
    end

    -- 英文完整主鈕比窄版剩餘空間長；原版 ISButton 不會自動裁切標題。
    local oldContinue, oldCancel = texts.UI_MinidoracatAutoDrive_HUDTripContinue,
        texts.UI_MinidoracatAutoDrive_HUDCancelPrep
    local oldEntry = MDAD.Drive.continueItinerary
    local oldActive, oldToken = state.active, state.token
    MDAD.Drive.continueItinerary = function() return true end
    texts.UI_MinidoracatAutoDrive_HUDTripContinue = "Continue autodrive"
    texts.UI_MinidoracatAutoDrive_HUDCancelPrep = "Cancel preparation"
    useFontProfile(38, 45)
    viewportWidth = 320
    for _, mode in ipairs({ "idle", "build" }) do
        state.active, state.token = mode == "build", mode
        iconPanel:applyLayout(); iconPanel:refresh(nowMs)
        local full = mode == "build" and "Cancel preparation" or "Continue autodrive"
        check(textManager:MeasureStringX(UIFont.Small, iconPanel.actionButton.title)
                <= iconPanel.actionButton.width - 12,
            mode .. ": a long action title must fit rather than overflow a valid rectangle")
        check(iconPanel.actionButton.tooltip and iconPanel.actionButton.tooltip:find(full, 1, true),
            mode .. ": shortened action retains its full meaning in the tooltip")
    end
    texts.UI_MinidoracatAutoDrive_HUDTripContinue = oldContinue
    texts.UI_MinidoracatAutoDrive_HUDCancelPrep = oldCancel
    MDAD.Drive.continueItinerary = oldEntry
    state.active, state.token = oldActive, oldToken

    textManager.MeasureStringX, textManager.getFontHeight = realMeasure, realHeight
    viewportWidth = 1920
    themeOption:setValue(1)
    MinidoracatMiniMapAPI.navApiVersion = nil
    MinidoracatMiniMapAPI.getNavLeg = nil
    MinidoracatMiniMapAPI.getNavItinerary = nil
    MinidoracatMiniMapAPI.setNavContinuation = nil
    MinidoracatMiniMapAPI.getNavHome = nil
    MinidoracatMiniMapAPI.goNavHome = nil
    MinidoracatUI = nil
    iconPanel:applyLayout()
    iconPanel:refresh(nowMs)
end
iconPanel:removeFromUIManager()
getTexture = nil
MDAD.HUD = nil
loadHUD()
MDAD.HUD = liveHUD

-- 缺 ModOptions 仍有兩顆策略鈕與 v7 模式控制；不能為隱藏的改道鈕留假空位。
do
    local savedOptions, savedAPI = PZAPI, MinidoracatMiniMapAPI
    PZAPI, MDAD.HUD = nil, nil
    MinidoracatMiniMapAPI = {
        navApiVersion = 7,
        getNavLeg = function() return nil, nil, nil, nil, "waiting", 1 end,
        getNavItinerary = function()
            return { revision = 1, count = 2, currentStopId = 1, autoContinue = true, stops = {
                { id = 1, label = "HOME", status = "arrived", pause = false },
                { id = 2, label = "CABIN", status = "pending", pause = false },
            } }
        end,
        setNavContinuation = function() return true, "ok" end,
    }
    loadHUD()
    local noOptions = MDAD.HUD.Panel:new(0)
    noOptions:initialise(); noOptions:instantiate(); noOptions:refresh(nowMs)
    check(noOptions.contButton.visible and not noOptions.autoButton.visible,
        "without ModOptions the trip mode remains available but auto-detour stays hidden")
    check(noOptions.contButton.x + noOptions.contButton.width <= noOptions._energyX,
        "without ModOptions the trip mode stays clear of the battery and fuel text")
    noOptions:removeFromUIManager()
    PZAPI, MinidoracatMiniMapAPI, MDAD.HUD = savedOptions, savedAPI, liveHUD
end

-- 匯出診斷（1010，client/MDAD_DiagExport.lua）：假檔案系統套引擎的副檔名白名單（ini/cfg/txt/log/json、禁 ..，
-- LuaManager.java:1035、6728）；分 tick 搬檔、回讀行數＋末行驗證落盤、最近 3 趟依 drive／part 排序、紀錄關著照樣匯出環境。
do
    local exportSrc = "MOD/MinidoracatAutoDriveFor42/Contents/mods/MinidoracatAutoDriveFor42/42/media/lua/client/MDAD_DiagExport.lua"
    local diagSrc = io.open("MOD/MinidoracatAutoDriveFor42/Contents/mods/MinidoracatAutoDriveFor42/42/media/lua/client/MDAD_Diagnostics.lua"):read("*a")
    check(diagSrc:find("D.envStamp = envStamp", 1, true) and diagSrc:find("D.encodeProfile = encodeProfile", 1, true),
        "Diagnostics publishes envStamp/encodeProfile, the telemetry-header sources the export reuses")
    local saved = { getModStorage, fileExists, MDADDiagnostics, MDADVehicleProfile, MDAD.HUD, PZAPI, SandboxVars,
        HaloTextHelper, Clipboard, getCore, isClient, getWorld, getLotDirectories, getMyDocumentFolder, getFileSeparator,
        MDAD.Drive.REV, MDAD.Drive.isActive, MDAD.BUILD, vehicle.getScriptName, vehicle.getVehicleTowing, MDADDiagExport }
    local fs, writes, dropPath = {}, {}, nil
    local ALLOWED = { ini = true, cfg = true, txt = true, log = true, json = true }
    local EXPORT = "MinidoracatAutoDrive/Export/diag-export.txt"
    local TEL = "MinidoracatAutoDrive/Telemetry/"
    local function write(path, append)
        local ext = path:match("%.(%w+)$")
        if path:find("..", 1, true) or not (ext and ALLOWED[ext]) then return nil end
        if not append or fs[path] == nil then fs[path] = "" end
        return { write = function(_, s)
            if path == EXPORT then writes[#writes + 1] = #s end
            if path ~= dropPath then fs[path] = fs[path] .. s end
        end, close = function() end }
    end
    local function read(path)
        local content = fs[path]
        if content == nil then return nil end
        local pos = 1
        return { readLine = function()
            if pos > #content then return nil end
            local i = content:find("\n", pos, true) or (#content + 1)
            local line = content:sub(pos, i - 1)
            pos = i + 1
            return line
        end, close = function() end }
    end
    getModStorage = function() return { reader = function(_, p) return read(p) end,
        writer = function(_, p) return write(p, false) end, appender = function(_, p) return write(p, true) end } end
    fileExists = function(p)
        local private = "C:/Users/u/Zomboid/mod_storage/minidoracatautodrivefor42/"
        return p:sub(1, #private) == private and fs[p:sub(#private + 1)] ~= nil
    end
    local toasts, clip = {}, nil
    MDADDiagnostics = {
        envStamp = function() return ',"game":"42.21.0","mode":"sp","mods":"ModA@1.0;ModB@2","opts":"detour=true"' end,
        encodeProfile = function(p) return '{"valid":' .. tostring(p.valid) .. ',"fallback":' .. tostring(p.fallback) .. '}' end,
        toast = function(text, kind) toasts[#toasts + 1] = kind .. ":" .. text end,
    }
    MDADVehicleProfile = { build = function() return { valid = false, fallback = true, geometryValid = false,
        scriptName = "Base.PickUpTruck" } end }
    local telOn = false
    MDAD.HUD = { telemetryEnabled = function() return telOn end, shareDiagnostics = function() return true end,
        telemetryRetentionDays = function() return 7 end }
    PZAPI = { ModOptions = { getOptions = function(_, id)
        if id ~= "MinidoracatAutoDrive" then return nil end
        return { dict = { DiagLine = { getValue = function() return true end }, ExportDiag = { type = "button" } } }
    end } }
    SandboxVars = { MinidoracatAutoDrive = { AutoDriveMaxSpeed = 90 } }
    HaloTextHelper = { addGoodText = function() end, addBadText = function() end }
    Clipboard = { setClipboard = function(text) clip = text end }
    getCore = function() return { getVersion = function() return "42.21.0" end } end
    isClient = function() return false end
    getWorld = function() return { getMap = function() return "Muldraugh, KY" end } end
    getLotDirectories = function() return { size = function() return 2 end,
        get = function(_, i) return i == 0 and "Muldraugh, KY" or "Riverside, KY" end } end
    getMyDocumentFolder = function() return "C:/Users/u/Zomboid" end
    getFileSeparator = function() return "/" end
    MDAD.Drive.REV, MDAD.BUILD = "9999z", "0.99.0"
    MDAD.Drive.isActive = function() return true end
    vehicle.getScriptName = function() return "Base.PickUpTruck" end
    vehicle.getVehicleTowing = function() return { getScriptName = function() return "Base.Trailer" end } end
    Events.OnTickEvenPaused = makeEvent()
    MDADDiagExport = nil
    dofile(exportSrc)
    local E = MDADDiagExport
    check(type(E) == "table" and #Events.OnTickEvenPaused.handlers == 1,
        "export module loads and pumps on OnTickEvenPaused (runs while paused)")
    local function run()
        local ticks = 0
        while E.busy() and ticks < 500 do
            fire(Events.OnTickEvenPaused)
            ticks = ticks + 1
        end
        return ticks
    end
    local function has(text) return (fs[EXPORT] or ""):find(text, 1, true) ~= nil end
    local function toasted(text) for i = 1, #toasts do if toasts[i]:find(text, 1, true) then return true end end return false end
    local path = "C:/Users/u/Zomboid/mod_storage/minidoracatautodrivefor42/MinidoracatAutoDrive/Export/diag-export.txt"

    -- 1. 紀錄關著、沒有任何紀錄檔：照樣匯出環境段，提示開啟後重現
    check(E.start(0) == true, "export starts with telemetry off")
    check(E.start(0) == false and toasted("UI_MinidoracatAutoDrive_ExportDiagBusy"), "a second export while one runs is refused")
    run()
    check(not E.busy() and fs[EXPORT] ~= nil, "export finishes and writes the whitelisted .txt under Export/")
    for _, needle in ipairs({ "rev: 9999z", "build: 0.99.0", "game: 42.21.0", "mode: sp",
            'header: {"v":1,"t":"env"', '"mods":"ModA@1.0;ModB@2"', '"profile":{"valid":false,"fallback":true}',
            "map: Muldraugh, KY", "lots: Muldraugh, KY;Riverside, KY", "telemetry: ExportTelemetry=false",
            "vehicle: Base.PickUpTruck towing=Base.Trailer autodrive=true", "profile: valid=false fallback=true",
            "DiagLine=true", "AutoDriveMaxSpeed=90" }) do
        check(has(needle), "env section has " .. needle)
    end
    check(not has("ExportDiag="), "button options (no value) are not dumped")
    check(fs[EXPORT]:sub(-#E.END - 1) == E.END .. "\n", "export ends with the end marker")
    check(toasted("good:UI_MinidoracatAutoDrive_ExportDiagStarted") and toasted("good:UI_MinidoracatAutoDrive_ExportDiagDone")
        and clip == path, "success notifies with the absolute path and copies it")
    check(toasted("bad:UI_MinidoracatAutoDrive_ExportDiagTelemetryOff"), "telemetry off: export hints to enable it and reproduce")

    -- 2. 紀錄開著：最近 3 趟（drive 欄）由舊到新、同趟依 part；讀不到的檔標 unreadable；index 裡的怪檔名不拼路徑
    telOn, toasts, writes = true, {}, {}
    local big = {}
    for i = 1, 300 do big[i] = '{"t":"s","i":' .. i .. ',"pad":"' .. string.rep("x", 1000) .. '"}' end
    fs[TEL .. "session-001.log"] = '{"t":"h","slot":1}\n{"t":"s","old":1}\n'
    fs[TEL .. "session-002.log"] = '{"t":"h","slot":2,"ts":2000}\n'
    fs[TEL .. "session-005.log"] = '{"t":"h","slot":5,"ts":2500,"part":2}\n'
    fs[TEL .. "session-003.log"] = '{"t":"h","slot":3,"ts":3000}\n'
    fs[TEL .. "session-004.log"] = '{"t":"h","slot":4,"ts":4000}\n' .. table.concat(big, "\n") .. "\n"
    fs[TEL .. "session-index.txt"] = table.concat({
        "1\t1000\t1100\t40\tarrive\tsession-001.log\t1000\t1",
        "5\t2500\t2600\t30\tarrive\tsession-005.log\t2000\t2",
        "2\t2000\t2500\t20\tcontinued\tsession-002.log\t2000\t1",
        "4\t4000\t0\t300000\tactive\tsession-004.log\t4000\t1",
        "6\t4100\t0\t10\tactive\tsession-006.log\t4000\t2",
        "3\t3000\t3100\t20\tStopStuck\tsession-003.log\t3000\t1",
        "7\t3500\t3600\t10\tarrive\t../../evil.log\t3500\t1",
    }, "\n") .. "\n"
    check(E.start(0) == true, "export starts with telemetry on")
    local ticks = run()
    local out = fs[EXPORT] or ""
    local p2, p5 = out:find("== file session-002.log", 1, true), out:find("== file session-005.log", 1, true)
    local p3, p4 = out:find("== file session-003.log", 1, true), out:find("== file session-004.log", 1, true)
    check(p2 and p5 and p3 and p4 and p2 < p5 and p5 < p3 and p3 < p4,
        "the 3 newest drives are exported oldest first, parts in order")
    check(not out:find("== file session-001.log", 1, true), "drives older than the newest 3 are left out")
    check(out:find("== file session-006.log unreadable ==", 1, true) ~= nil, "a missing part is marked unreadable")
    check(not out:find("== file ../../evil.log", 1, true), "index rows with unsafe file names are never opened")
    check(out:find('"i":300,', 1, true) ~= nil and out:find("-- session-index.txt --", 1, true) ~= nil,
        "the whole latest session and the index are in the export")
    local maxWrite = 0
    for i = 1, #writes do if writes[i] > maxWrite then maxWrite = writes[i] end end
    check(#writes >= 5 and maxWrite <= E.TICK_BYTES + 2048 and ticks >= 10,
        "large files are copied and verified over several ticks (writes=" .. #writes .. " max=" .. maxWrite
            .. " ticks=" .. ticks .. ")")
    check(toasted("good:UI_MinidoracatAutoDrive_ExportDiagDone") and not toasted("ExportDiagTelemetryOff"),
        "telemetry on: success without the enable hint")
    local savedMax = E.MAX_BYTES
    E.MAX_BYTES = 300150
    local picked = E.pickFiles({ "4\t4000\t0\t300000\tactive\tsession-004.log\t4000\t1",
        "6\t4100\t0\t100\tactive\tsession-006.log\t4000\t2", "3\t3000\t3100\t100\tarrive\tsession-003.log\t3000\t1" })
    check(#picked == 2 and picked[1].file == "session-004.log" and picked[2].file == "session-006.log",
        "the size cap stops adding older drives but keeps the newest one")
    E.MAX_BYTES = savedMax
    -- part 是續檔序號、沒有 64 上限（64 是槽數）：超長一趟的 part 65 以後（最接近事故的尾段）不能被漏掉
    picked = E.pickFiles({ "9\t9000\t0\t10\tactive\tsession-009.log\t5000\t65",
        "8\t8000\t9000\t10\tcontinued\tsession-008.log\t5000\t64" })
    check(#picked == 2 and picked[1].file == "session-008.log" and picked[1].part == 64
        and picked[2].file == "session-009.log" and picked[2].part == 65,
        "parts 64 and 65 of one drive are both exported, in part order")
    toasts = {}
    local savedIndex = fs[TEL .. "session-index.txt"]
    fs[TEL .. "session-010.log"] = '{"t":"h","slot":10,"ts":9100,"part":66}\n{"t":"s","tail":66}\n'
    fs[TEL .. "session-011.log"] = '{"t":"h","slot":11,"ts":9000,"part":65}\n{"t":"s","tail":65}\n'
    fs[TEL .. "session-index.txt"] = "10\t9100\t0\t40\tactive\tsession-010.log\t6000\t66\n"
        .. "11\t9000\t9100\t40\tcontinued\tsession-011.log\t6000\t65\n"
    check(E.start(0) == true, "export starts when every remaining part is beyond 64")
    run()
    out = fs[EXPORT] or ""
    local q65, q66 = out:find("== file session-011.log", 1, true), out:find("== file session-010.log", 1, true)
    check(q65 and q66 and q65 < q66 and out:find('"tail":66', 1, true) ~= nil
        and toasted("good:UI_MinidoracatAutoDrive_ExportDiagDone"),
        "all parts beyond 64: the session tail is exported (not just the env section)")
    fs[TEL .. "session-index.txt"] = savedIndex
    fs[TEL .. "latest.txt"] = "session-007.log\n"
    picked = E.pickFiles({})
    check(#picked == 1 and picked[1].file == "session-007.log", "no index: falls back to latest.txt")

    -- 3. PrintWriter 吞錯：write 不丟錯但沒落盤＝回讀對不上，報失敗、不報成功
    toasts, dropPath = {}, EXPORT
    check(E.start(0) == true, "export starts even when the disk silently drops writes")
    run()
    dropPath = nil
    check(toasted("bad:UI_MinidoracatAutoDrive_ExportDiagFailed") and not toasted("ExportDiagDone"),
        "a silently dropped export is reported as failed after the read-back")

    local dual = dofile("scripts/storage_fixture.lua")("C:/Users/u/Zomboid")
    dual.old = fs
    dual.old[EXPORT] = "old export"
    dual.new[TEL .. "session-003.log"] = '{"t":"h","slot":3,"ts":3100,"rev":"different-drive"}\n'
    clip, toasts = nil, {}
    check(E.start(0), "RC4 private export starts")
    run()
    check(clip == dual.private .. EXPORT and dual.old[EXPORT] == "old export" and dual.new[EXPORT]:find('"i":300,')
        and not dual.new[EXPORT]:find("different-drive", 1, true), "old sessions exported, mismatched session excluded")
    dual.filter = function(_, s) return (s:gsub("exportedTs: %d+", "exportedTs: stale")) end
    clip, toasts = nil, {}
    check(E.start(0), "RC4 stale export test starts")
    run()
    check(not clip and toasted("ExportDiagFailed"), "same line count and end marker do not validate a stale export")
    dual.close()

    getModStorage, fileExists, MDADDiagnostics, MDADVehicleProfile, MDAD.HUD, PZAPI, SandboxVars,
        HaloTextHelper, Clipboard, getCore, isClient, getWorld, getLotDirectories, getMyDocumentFolder, getFileSeparator,
        MDAD.Drive.REV, MDAD.Drive.isActive, MDAD.BUILD, vehicle.getScriptName, vehicle.getVehicleTowing, MDADDiagExport =
        saved[1], saved[2], saved[3], saved[4], saved[5], saved[6], saved[7], saved[8], saved[9], saved[10], saved[11],
        saved[12], saved[13], saved[14], saved[15], saved[16], saved[17], saved[18], saved[19], saved[20], saved[21]
end

-- OI-495：MP 重登後角色 modData 換成伺服器那份（實機：三收合 true、明細框 257,143 → false/false/false/nil/nil）。
-- MP 存本機私根檔、重登讀回 modData；SP 照舊只存 modData。
do
    local savedMd, savedClient, savedFsd = player._md, isClient, panel._fsd
    local savedMd2 = player2._md
    local savedDoc, savedSep = getMyDocumentFolder, getFileSeparator
    getMyDocumentFolder = function() return "C:/Users/u/Zomboid" end -- 落盤確認（MDADStorage.exists）要定位私根
    getFileSeparator = function() return "/" end
    local FILE = "MinidoracatAutoDrive/hud-prefs-0.txt"
    local fs = dofile("scripts/storage_fixture.lua")("C:/Users/u/Zomboid")
    local reads, writes, readback = 0, 0, false
    local rawReader, rawWriter = fs.reader, fs.writer
    -- reads＝載入讀檔；緊接在成功開檔寫入後的那次讀取是 HUD.prefsSave 的落盤確認，不算
    function fs:reader(p)
        if readback then readback = false else reads = reads + 1 end
        return rawReader(self, p)
    end
    function fs:writer(p, a)
        writes = writes + 1
        local w = rawWriter(self, p, a)
        readback = w ~= nil
        return w
    end
    -- 重登＝新 Lua 場（快取清空）＋伺服器給的 modData＋新面板第一次讀收合狀態
    local function relog(md)
        MDAD.HUD.prefs = {}
        player._md = md or {}
        panel._collapseLoaded = false
        panel:loadCollapsed(player)
    end
    local function state() return panel._collapsed, panel._wingL, panel._wingR, player._md.MDADHudSpeedBoxX,
        player._md.MDADHudSpeedBoxY end

    -- 舊版單機存檔：modData 照讀照寫，完全不碰檔
    isClient = function() return false end
    panel._fsd = nil
    relog({ MDADHudCollapsed = true, MDADHudWingL = true, MDADHudSpeedBoxX = 40, MDADHudSpeedBoxY = 30 })
    check(panel._collapsed == true and panel._wingL == true and panel._wingR == false,
        "(prefs-sp) a legacy SP save still restores fold states from modData")
    panel:setWing("right", true)
    panel:saveSpeedBox(41, 31)
    check(player._md.MDADHudWingR == true and player._md.MDADHudSpeedBoxX == 41 and reads == 0 and writes == 0
        and fs.new[FILE] == nil, "(prefs-sp) SP keeps storing in modData only and never touches the local file")

    -- MP 沒有本機檔：沿用舊 modData，讀了不寫；第一次變更才把七格整行寫出
    isClient = function() return true end
    relog({ MDADHudCollapsed = true, MDADHudSpeedBoxX = 40, MDADHudSpeedBoxY = 30 })
    check(panel._collapsed == true and panel._wingL == false and player._md.MDADHudSpeedBoxX == 40
        and reads == 1 and writes == 0, "(prefs-mp) no local file falls back to the old modData without writing")
    panel:setWing("left", true)
    check(writes == 1 and fs.new[FILE] == "1 1 0 40.00 30.00 - -",
        "(prefs-mp) the first change writes all seven values, old modData included (" .. tostring(fs.new[FILE]) .. ")")

    -- 實機重現條件：左右翼、收合、一般明細框 257,143，FSD 明細框另一組；重登拿到空 modData
    panel:setWing("right", true)
    panel:setCollapsed(true)
    panel:saveSpeedBox(257, 143)
    panel._fsd = true
    panel:saveSpeedBox(300, 200)
    panel._fsd = nil
    local w0 = writes
    panel:setCollapsed(true)
    panel:saveSpeedBox(257, 143)
    panel:loadCollapsed(player)
    check(writes == w0, "(prefs-mp) unchanged values and repeated loads do not rewrite the file")
    relog({})
    local c, l, r, x, y = state()
    check(c == true and l == true and r == true and x == 257 and y == 143 and player._md.MDADHudSpeedBoxFsdX == 300
        and player._md.MDADHudSpeedBoxFsdY == 200 and reads == 2,
        "(prefs-mp) a rejoin with an empty server modData restores all three folds and both speed boxes ("
            .. table.concat({ tostring(c), tostring(l), tostring(r), tostring(x), tostring(y) }, "/") .. ")")
    -- 同一場換角色（死亡重生）：不再讀檔，本場生效值接到新 modData
    panel:setWing("left", false)
    player._md = {}
    panel._collapseLoaded = false
    panel:loadCollapsed(player)
    check(reads == 2 and panel._wingL == false and panel._wingR == true and player._md.MDADHudSpeedBoxX == 257,
        "(prefs-mp) a new character in the same session takes this session's values without rereading")

    -- 殘缺檔：欄數不足、壞欄、多欄、讀檔丟錯都整檔不用，沿用 modData；下次變更整行重寫
    for _, bad in ipairs({ "1 1", "1 1 1 257 abc - -", "1 1 1 257 143 - - 9", "2 1 1 257 143 - -", "" }) do
        fs.new[FILE] = bad
        relog({ MDADHudWingR = true, MDADHudSpeedBoxX = 12, MDADHudSpeedBoxY = 34 })
        c, l, r, x, y = state()
        check(c == false and l == false and r == true and x == 12 and y == 34,
            "(prefs-mp) damaged file '" .. bad .. "' is ignored and modData is used")
    end
    fs.forbidden = FILE
    relog({ MDADHudCollapsed = true })
    check(panel._collapsed == true, "(prefs-mp) a reader error falls back to modData")
    fs.forbidden = nil
    panel:setWing("left", true)
    check(fs.new[FILE] == "1 1 0 - - - -", "(prefs-mp) the next change replaces a damaged file whole ("
        .. tostring(fs.new[FILE]) .. ")")

    -- 寫失敗（拒開、丟錯）：本場偏好不丟（面板、modData、換角色都還在），同值再設會重試
    fs.new[FILE] = "0 0 0 - - - -"
    relog({})
    fs.refuse = FILE
    panel:setCollapsed(true)
    fs.refuse, fs.forbidden = nil, FILE
    panel:saveSpeedBox(257, 143)
    fs.forbidden = nil
    check(panel._collapsed == true and player._md.MDADHudCollapsed == true and player._md.MDADHudSpeedBoxX == 257
        and fs.new[FILE] == "0 0 0 - - - -", "(prefs-mp) a failed write keeps this session's values in panel and modData")
    player._md = {}
    panel._collapseLoaded = false
    panel:loadCollapsed(player)
    check(panel._collapsed == true and player._md.MDADHudSpeedBoxX == 257,
        "(prefs-mp) after a failed write the session values survive a respawn instead of the stale file")
    panel:setCollapsed(true)
    check(fs.new[FILE] == "1 0 0 257.00 143.00 - -", "(prefs-mp) setting the same value retries the unsaved write ("
        .. tostring(fs.new[FILE]) .. ")")
    -- 靜默短寫（PrintWriter 吞錯，write／close 照常回來）：沒落盤不算寫成，同值再設會重試
    fs.filter = function(p, text) if p == FILE then return "" end return text end
    panel:setWing("right", true)
    fs.filter = nil
    panel:setWing("right", true)
    check(fs.new[FILE] == "1 0 1 257.00 143.00 - -", "(prefs-mp) a silently dropped write is retried on the same value ("
        .. tostring(fs.new[FILE]) .. ")")
    panel:setWing("right", false)

    -- 每位分割畫面玩家一檔
    MDAD.HUD.prefs = {}
    player2._md = {}
    panel2._collapseLoaded = false
    panel2:loadCollapsed(player2)
    panel2:setCollapsed(true)
    check(fs.new["MinidoracatAutoDrive/hud-prefs-1.txt"] == "1 0 0 - - - -" and fs.new[FILE] == "1 0 0 257.00 143.00 - -",
        "(prefs-mp) each split-screen player number has its own file")
    panel2:setCollapsed(false)
    player2._md = savedMd2

    fs.close()
    isClient, player._md, panel._fsd = savedClient, savedMd, savedFsd
    getMyDocumentFolder, getFileSeparator = savedDoc, savedSep
    panel._collapseLoaded = false
    panel:loadCollapsed(player)
end

print("HUD assertions " .. assertions .. ", failures " .. failures)
if failures > 0 then os.exit(1) end
