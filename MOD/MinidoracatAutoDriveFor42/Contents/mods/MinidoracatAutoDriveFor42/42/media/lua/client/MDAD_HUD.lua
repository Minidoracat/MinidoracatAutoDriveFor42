-- MDAD_HUD.lua
-- M5.5b 駕駛 HUD：每位本機玩家各一個面板。三種主題（金屬擬物／簡約玻璃／家族卡片）
-- 由 PZAPI.ModOptions 或 HUD 上的「樣式」鈕切換；收合狀態跟角色存進 player modData。
-- 樣式／隱藏／語音／音量四個控制都在 HUD 本體上（2026-09-02 使用者裁定：舊制掛在
-- 原版儀表板右上的 18px 小鈕太不顯眼）。
--
-- 效能契約：UIElement.update 約 10Hz（UIElement.java:1661-1687），本檔再以
-- getTimestampMs 做 250ms 閘門；車輛 getter、getText、文字量測只在 refresh/layout。
-- prerender 每幀只讀 ESC root 與 dashboard identity/可見性（含 HUD.teslaRect），其餘只畫快取，不配置 table/closure。
--
-- 原版／框架出處：
--   ISPanel/ISButton 建構：ISPanel.lua:96-115、ISButton.lua:479-533
--   add/remove/always-on-top：ISUIElement.lua:1319-1323、1365-1379
--   車輛 HUD 事件與分割畫面定位：ISVehicleDashboard.lua:420-433、601-633
--   UIFor42 Skin.fill/border/dot／slider painter：MinidoracatUI/V1.lua:166-210、285-316（缺席退直角）
--   拉桿拖曳／capture 慣例：ISGameSoundVolumeControl.lua:10-35
--   ModOptions create/combo/tick/slider/apply/save：PZAPI/ModOptions.lua:121-155、206-215、247-289
--   現速／車電／油量：BaseVehicle.java:4268、VehicleParts.java:152-156、
--   BaseVehicle.java:9293-9296；原版用例 ISVehicleDashboard.lua:252、280-283、370-373。

require "MDAD"
require "MDAD_Driver"
require "MDAD_Dynamics"
require "MDAD_Voice"
if not MDADStorage then require "MDAD_Storage" end
require "ISUI/ISPanel"
require "ISUI/ISButton"

if MDAD.HUD then return end

-- Driver 載入失敗的次生防線。Kahlua 是以整個 chunk 為編譯單位：MDAD_Driver.lua 只要
-- 撞到結構上限（單一 function >60 upvalues／>190 locals）就整檔一行都不執行，
-- MDAD.Drive 根本沒建起來——2026-08-31 實機 KahluaException
-- 「MDAD_Driver.lua:4182: function at line 3207 has more than 60 upvalues」，
-- 接著 HUD 每 250ms 一輪讀 Drive.hudState，console 被
-- "attempted index: hudState of non-table: null" 洗爆，真正的根因那一行被推出捲軸，
-- 比「HUD 根本沒出現」難查一個數量級。所以這裡印一行安裝級診斷（同 Driver
-- startSession 對 MDADFollower 的慣例，不受 getDebug() 管）就退場：不建面板、
-- 不註冊事件。根因由發版閘門守（scripts/verify_mod.py 檢查 1b 的 Kahlua 結構上限），
-- 這條只保證失敗安靜且訊息讀得到。
if type(MDAD.Drive) ~= "table" or type(MDAD.Drive.hudState) ~= "function" then
    print("[" .. MDAD.MOD_ID .. "] HUD disabled: MDAD_Driver not loaded")
    return
end

if not (MinidoracatUI and MinidoracatUI.v1) then
    pcall(require, "MinidoracatUI/V1")
end

local HUD = {}
local Drive = MDAD.Drive
local REFRESH_MS = 250
-- B42.20.4 UI2.pack 的原版 dashboard atlas 實測：row 0-6 是透明斜角，
-- row 7 起 alpha>=128；主體 #343434、外緣約 #5A5A5A。
local DASH_VISIBLE_TOP_INSET = 7
local STYLE_METAL = 1
local STYLE_GLASS = 2
local STYLE_FAMILY = 3
local STYLE_WINGS = 4
local STYLE_COUNT = 11 -- 5..11＝新儀表（MDAD_Dash.lua：現代 A–E、復古 R1／R2）
local LAYOUT_FULL = 1
local LAYOUT_COMPACT = 2
local OPTION_ID = "MinidoracatAutoDrive"
local TRAJECTORY_WIDTH_DEFAULT = 2
local RETENTION_DAYS = { 1, 3, 7, 14, 30 }
-- 手動介入後（2026-09-06 使用者裁定預設「不自動恢復」）：combo index → 放手後恢復
-- 自駕的等待 ms，0＝介入即關閉。Driver 每次讓位讀 HUD.manualResumeMs。
local MANUAL_RESUME_MS = { 0, 2000, 3000, 5000, 10000 }
local MANUAL_RESUME_KEYS = {
    "UI_MinidoracatAutoDrive_ManualResumeOff",
    "UI_MinidoracatAutoDrive_ManualResume2",
    "UI_MinidoracatAutoDrive_ManualResume3",
    "UI_MinidoracatAutoDrive_ManualResume5",
    "UI_MinidoracatAutoDrive_ManualResume10",
}
-- 調頭方式（2026-09-06 使用者裁定預設「溫和」）：combo index → Driver TUNE.UTURN 的檔名；
-- Driver 每次調頭開始讀 HUD.uturnMode（下次調頭生效）。
local UTURN_MODES = { "gentle", "fast" }
local UTURN_KEYS = {
    "UI_MinidoracatAutoDrive_UTurnGentle",
    "UI_MinidoracatAutoDrive_UTurnFast",
}
local PERCEPTION_DISTANCES = MDADDynamics.PERCEPTION_DISTANCES
local PERCEPTION_DEFAULT = MDADDynamics.PERCEPTION_DEFAULT_INDEX
local PERCEPTION_KEYS = {
    "UI_MinidoracatAutoDrive_Perception48",
    "UI_MinidoracatAutoDrive_Perception80",
    "UI_MinidoracatAutoDrive_Perception120",
    "UI_MinidoracatAutoDrive_Perception160",
    "UI_MinidoracatAutoDrive_Perception200",
}
local COLLAPSED_MD_KEY = "MDADHudCollapsed"
-- 明細框拖過的位置：FSD 卡片（true）與四主題（false）各存一組，一般車拖過的位置不蓋掉特斯拉的側邊預設。
local SPEED_BOX_MD = { [false] = { "MDADHudSpeedBoxX", "MDADHudSpeedBoxY" },
    [true] = { "MDADHudSpeedBoxFsdX", "MDADHudSpeedBoxFsdY" } }
-- 側掛主題的兩片側翼各自收合，各自存一格（只留左翼常駐是合法組合）。
local WING_L_MD_KEY = "MDADHudWingL"
local WING_R_MD_KEY = "MDADHudWingR"
-- MP 重登後角色 modData 是伺服器那份（GameServer.java:3062，本 MOD 不 transmit），客戶端寫的這七格會丟（OI-495 實機重現）。
-- MP 另存本機私根檔（每位分割畫面玩家一檔，跨存檔與角色，同 FSD 卡片位置檔）：一場只讀一次、讀回寫進本機這份 modData，
-- 其餘程式照舊讀 modData；值有變才寫，不傳網路。沒檔或殘缺＝沿用 modData。SP 存檔本來就保存 modData，不碰檔。
-- 這組掛在 HUD 表上：主 chunk local 槽只剩 5（AGENTS.md 鐵則）。
HUD.PREF_KEYS = { COLLAPSED_MD_KEY, WING_L_MD_KEY, WING_R_MD_KEY, SPEED_BOX_MD[false][1], SPEED_BOX_MD[false][2],
    SPEED_BOX_MD[true][1], SPEED_BOX_MD[true][2] }
HUD.prefs = {} -- [pn]＝本場生效值（讀檔或最後一次變更；dirty＝沒寫成）；false＝讀過、沒有可用的檔
function HUD.prefsFile(pn) return "MinidoracatAutoDrive/hud-prefs-" .. tostring(pn) .. ".txt" end

-- 一行七欄：收合、左翼、右翼（0／1），一般明細框 x y、FSD 明細框 x y（數字或 -）。欄數或任一欄不合＝整檔不用。
function HUD.parsePrefs(line)
    if type(line) ~= "string" then return nil end
    local keys, p, n = HUD.PREF_KEYS, {}, 0
    for tok in string.gmatch(line, "%S+") do
        n = n + 1
        local key = keys[n]
        if not key then return nil end
        if n <= 3 then
            if tok ~= "0" and tok ~= "1" then return nil end
            p[key] = tok == "1"
        elseif tok ~= "-" then
            local v = tonumber(tok)
            if not (v and v * 0 == 0) then return nil end
            p[key] = v
        end
    end
    if n == #keys then return p end
end

-- 讀私根檔第一行（沒檔、讀不到＝nil）
function HUD.prefsLine(pn)
    local ok, r = pcall(MDADStorage.reader, HUD.prefsFile(pn))
    if not (ok and r) then return nil end
    local read, line = pcall(function() return MDADStorage.line(r:readLine()) end)
    pcall(function() r:close() end)
    return read and line or nil
end

-- 寫 modData 前呼叫：本場第一次先讀檔，之後把本場生效值蓋回這份 modData（死亡換角色也接得上）。
function HUD.prefsLoad(pn, md)
    if not (md and isClient()) then return end
    local p = HUD.prefs[pn]
    if p == nil then
        p = HUD.parsePrefs(HUD.prefsLine(pn)) or false
        HUD.prefs[pn] = p
    end
    if p then
        local keys = HUD.PREF_KEYS
        for i = 1, #keys do md[keys[i]] = p[keys[i]] end
    end
end

-- 寫完 modData 後呼叫：七格整行重寫。寫失敗仍記成本場生效值（modData 也還在），下次變更或同值再設時重試。
-- 寫成＝私根有檔且讀回同一行：PrintWriter 吞錯（家族 pitfalls getFileWriter），write／close 照常回來不代表落盤。
function HUD.prefsSave(pn, md)
    if not (md and isClient()) then return end
    local old, keys = HUD.prefs[pn], HUD.PREF_KEYS
    local p, parts, same = {}, {}, old and not old.dirty
    for i = 1, #keys do
        local key, v = keys[i], md[keys[i]]
        if i <= 3 then
            v = v == true
            parts[i] = v and "1" or "0"
        else
            if not (type(v) == "number" and v * 0 == 0) then v = nil end
            parts[i] = v and string.format("%.2f", v) or "-"
        end
        p[key] = v
        if same and old[key] ~= v then same = false end
    end
    if same then return end
    local text = table.concat(parts, " ")
    local ok, w = pcall(MDADStorage.writer, HUD.prefsFile(pn), false)
    local wrote = ok and w and pcall(function() w:write(text) end)
    if ok and w then wrote = pcall(function() w:close() end) and wrote end
    wrote = wrote and MDADStorage.exists(HUD.prefsFile(pn), false) == true and HUD.prefsLine(pn) == text
    p.dirty = not wrote or nil
    HUD.prefs[pn] = p
end
local SCALES = { 0.75, 1.0, 1.25 }
local GEAR_SHORT = { "30", "50", "70", "MAX" }
HUD.GEAR_MPH = { "19", "31", "43", "MAX" } -- 英制顯示：30／50／70 km/h 換算後取整（test_hud 鎖）
local VOICE_VOLUME_DEFAULT = 70
local VOICE_VOLUME_STEP = 5
local SLIDER_KNOB = 12
local GEAR_TOOLTIPS = {
    "UI_MinidoracatAutoDrive_GearChill",
    "UI_MinidoracatAutoDrive_GearStandard",
    "UI_MinidoracatAutoDrive_GearSport",
    "UI_MinidoracatAutoDrive_GearInsane_tooltip",
}

local STATUS_KEYS = {
    arrive = "UI_MinidoracatAutoDrive_HUDStatusArrive",
    yield = "UI_MinidoracatAutoDrive_HUDStatusYield",
    unstick = "UI_MinidoracatAutoDrive_HUDStatusUnstick",
    side = "UI_MinidoracatAutoDrive_HUDStatusSide", -- 側向脫困進行中（Drive.hudState，1006）
    rehitch = "UI_MinidoracatAutoDrive_HUDStatusRehitch", -- 自動掛回進行中（Drive.rehitchStep，1011a）
    -- 自動掛回的三段（1017g）：等掛車（帶倒數秒數，hudState 第 6 值）／找到掛車／倒車對準
    rehitchwait = "UI_MinidoracatAutoDrive_HUDStatusRehitchWait",
    rehitchfound = "UI_MinidoracatAutoDrive_HUDStatusRehitchFound",
    rehitchback = "UI_MinidoracatAutoDrive_HUDStatusRehitchBack",
    uturn = "UI_MinidoracatAutoDrive_HUDStatusUturn", -- 原地調頭中（Drive.hudState，1013c）
    uturnslow = "UI_MinidoracatAutoDrive_HUDStatusUturnSlow", -- 探測被擋、2B 大弧慢速調頭（1013c）
    blocked = "UI_MinidoracatAutoDrive_HUDStatusBlocked",
    dodging = "UI_MinidoracatAutoDrive_HUDStatusDodging",
    build = "UI_MinidoracatAutoDrive_HUDStatusBuild",
    lowfps = "UI_MinidoracatAutoDrive_HUDStatusLowFps",
    areawait = "UI_MinidoracatAutoDrive_HUDStatusAreaWait", -- 前方區域未載入、引擎煞住等待（0928a）
    follow = "UI_MinidoracatAutoDrive_HUDStatusFollow",
}

-- 停用原因 → HUD 短標籤。只列有專屬標籤的原因；其餘（例如 addon navGate
-- 回傳的自訂鍵）走 NotReady 退路，完整原因照樣進 actionButton tooltip。
local REASON_KEYS = {
    UI_MinidoracatAutoDrive_EngineOff = "UI_MinidoracatAutoDrive_HUDStatusEngineOff",
    UI_MinidoracatAutoDrive_PluggedIn = "UI_MinidoracatAutoDrive_HUDStatusPluggedIn", -- Tesla 插著充電線（Drive.pluggedIn）
    UI_MinidoracatAutoDrive_RouteNotReady = "UI_MinidoracatAutoDrive_HUDStatusNoRoute",
    UI_MinidoracatAutoDrive_NeedGPS = "UI_MinidoracatAutoDrive_HUDStatusNoGPS",
    -- 裝了地圖錶時的缺 GPS（MDAD.navDeviceReason）：短標籤也提到錶的定位模組
    UI_MinidoracatAutoDrive_NeedGPSOrWatch = "UI_MinidoracatAutoDrive_HUDStatusNoGPSOrWatch",
    UI_MinidoracatAutoDrive_NavApiMissing = "UI_MinidoracatAutoDrive_HUDStatusNoNav",
    -- 多停靠點行程（addon-api §6）：Driver 的行程回傳鍵，短標籤只有 HUD 讀。
    UI_MinidoracatAutoDrive_TripBusy = "UI_MinidoracatAutoDrive_HUDStatusTripBusy",
    UI_MinidoracatAutoDrive_TripState = "UI_MinidoracatAutoDrive_HUDStatusTripState",
    UI_MinidoracatAutoDrive_TripStale = "UI_MinidoracatAutoDrive_HUDStatusTripStale",
    UI_MinidoracatAutoDrive_TripNotStopped = "UI_MinidoracatAutoDrive_HUDStatusTripNotStopped",
    UI_MinidoracatAutoDrive_TripRoadEnd = "UI_MinidoracatAutoDrive_HUDStatusTripRoadEnd",
    UI_MinidoracatAutoDrive_TripLost = "UI_MinidoracatAutoDrive_HUDStatusTripLost",
    -- 自動步行到點但 gate(set) 不允許：行程留在 waiting，原因壓過階段字。
    UI_MinidoracatAutoDrive_TripUnavailable = "UI_MinidoracatAutoDrive_HUDStatusTripUnavailable",
    -- 接續模式切換被 MiniMap 拒絕（expectedRevision 過期）時的短標籤。
    UI_MinidoracatAutoDrive_HUDContFailed = "UI_MinidoracatAutoDrive_HUDStatusContFailed",
    -- 這一站沒有可用路線／行程操作失敗：沿用既有的路線與行程短標籤。
    UI_MinidoracatAutoDrive_TripNoRoad = "UI_MinidoracatAutoDrive_HUDStatusNoRoute",
    UI_MinidoracatAutoDrive_TripFailed = "UI_MinidoracatAutoDrive_HUDStatusTripState",
}

-- 快照 trip.reason（Core 固定 enum）→ 完整原因句。manual／cancelled 是正常停止，
-- 刻意沒有對應：那兩種只顯示階段文案，不當成錯誤。
local TRIP_REASON_KEYS = {
    unavailable = "UI_MinidoracatAutoDrive_TripUnavailable",
    noroad = "UI_MinidoracatAutoDrive_TripNoRoad",
    failed = "UI_MinidoracatAutoDrive_TripFailed",
}

-- 被迫停止的原因（Drive.hudStopReason，1005h）→ 停用態狀態列的短標籤；完整原因句與停了多久放狀態字 tooltip。
-- 標籤都不比最長的既有狀態字寬（中文 6 字），面板不會因此變寬。沒列到的（addon navGate 自訂鍵等）一律 other。
-- 主 chunk local 已貼上限：掛 HUD。
HUD.STOP_KEYS = {
    UI_MinidoracatAutoDrive_StopStuck = "UI_MinidoracatAutoDrive_HUDStatusStop_stuck",
    -- 終點窗內調頭迴圈交還（1218，Driver Drive.KEY_END_STOP）：終點就在旁邊但開不進去
    UI_MinidoracatAutoDrive_StopEndUnreachable = "UI_MinidoracatAutoDrive_HUDStatusStop_end",
    UI_MinidoracatAutoDrive_PlayerBlockStop = "UI_MinidoracatAutoDrive_HUDStatusStop_player",
    UI_MinidoracatAutoDrive_AnimalBlockStop = "UI_MinidoracatAutoDrive_HUDStatusStop_animal",
    UI_MinidoracatAutoDrive_AreaLoadStop = "UI_MinidoracatAutoDrive_HUDStatusStop_area",
    UI_MinidoracatAutoDrive_LostRoute = "UI_MinidoracatAutoDrive_HUDStatusStop_route",
    UI_MinidoracatAutoDrive_TripLost = "UI_MinidoracatAutoDrive_HUDStatusStop_route",
    UI_MinidoracatAutoDrive_RouteNotReady = "UI_MinidoracatAutoDrive_HUDStatusStop_route",
    UI_MinidoracatAutoDrive_RouteTooFar = "UI_MinidoracatAutoDrive_HUDStatusStop_far",
    UI_MinidoracatAutoDrive_TrailerCorner = "UI_MinidoracatAutoDrive_HUDStatusStop_trailer",
    UI_MinidoracatAutoDrive_TrailerRotate = "UI_MinidoracatAutoDrive_HUDStatusStop_trailer",
    UI_MinidoracatAutoDrive_TrailerLost = "UI_MinidoracatAutoDrive_HUDStatusStop_trailer",
    -- 掛車只是同步中斷（tow lost alive=false、自動掛回沒成功；1011a）：tooltip 的完整原因句教玩家倒車回去掛
    UI_MinidoracatAutoDrive_TrailerSyncLost = "UI_MinidoracatAutoDrive_HUDStatusStop_trailerSync",
    UI_MinidoracatAutoDrive_EngineOff = "UI_MinidoracatAutoDrive_HUDStatusStop_engine",
    UI_MinidoracatAutoDrive_PluggedIn = "UI_MinidoracatAutoDrive_HUDStatusPluggedIn", -- 開著時有人插線：同啟動被拒的短標籤
    -- 1110c 自己的車低於地板／翻覆（Drive.physFault）
    UI_MinidoracatAutoDrive_VehicleSunk = "UI_MinidoracatAutoDrive_HUDStatusStop_sunk",
    UI_MinidoracatAutoDrive_VehicleOverturned = "UI_MinidoracatAutoDrive_HUDStatusStop_overturned",
    -- 煞車力讀數接近零（沒裝煞車、被其他 MOD 接管；Drive.KEY_BRAKE）
    UI_MinidoracatAutoDrive_BrakeFault = "UI_MinidoracatAutoDrive_HUDStatusStop_brake",
    UI_MinidoracatAutoDrive_NeedGPS = "UI_MinidoracatAutoDrive_HUDStatusStop_device",
    UI_MinidoracatAutoDrive_NeedGPSOrWatch = "UI_MinidoracatAutoDrive_HUDStatusStop_device",
    UI_MinidoracatAutoDrive_NeedModule = "UI_MinidoracatAutoDrive_HUDStatusStop_device",
}

-- 面板寬度取「最長狀態字串」；量測鍵表固定不變，留在載入期讓 applyLayout 不重建 table。
local STATUS_WIDTH_KEYS = {
    "UI_MinidoracatAutoDrive_HUDStatusArrive",
    "UI_MinidoracatAutoDrive_HUDStatusYield",
    "UI_MinidoracatAutoDrive_HUDStatusYieldResume",
    "UI_MinidoracatAutoDrive_HUDStatusUnstick",
    "UI_MinidoracatAutoDrive_HUDStatusSide",
    "UI_MinidoracatAutoDrive_HUDStatusRehitch",
    "UI_MinidoracatAutoDrive_HUDStatusRehitchWait",
    "UI_MinidoracatAutoDrive_HUDStatusRehitchFound",
    "UI_MinidoracatAutoDrive_HUDStatusRehitchBack",
    "UI_MinidoracatAutoDrive_HUDStatusUturn",
    "UI_MinidoracatAutoDrive_HUDStatusUturnSlow",
    "UI_MinidoracatAutoDrive_HUDStatusBlocked",
    "UI_MinidoracatAutoDrive_HUDStatusDodging",
    "UI_MinidoracatAutoDrive_HUDStatusBuild",
    "UI_MinidoracatAutoDrive_HUDStatusFollow",
    "UI_MinidoracatAutoDrive_HUDStatusLowFps",
    "UI_MinidoracatAutoDrive_HUDStatusAreaWait",
    "UI_MinidoracatAutoDrive_HUDStatusSlow_curve",
    "UI_MinidoracatAutoDrive_HUDStatusSlow_vis",
    "UI_MinidoracatAutoDrive_HUDStatusSlow_road",
    "UI_MinidoracatAutoDrive_HUDStatusSlow_dodge",
    "UI_MinidoracatAutoDrive_HUDStatusSlow_zombie",
    "UI_MinidoracatAutoDrive_HUDStatusSlow_animal",
    "UI_MinidoracatAutoDrive_HUDStatusSlow_player",
    "UI_MinidoracatAutoDrive_HUDStatusSlow_traffic",
    "UI_MinidoracatAutoDrive_HUDStatusSlow_return",
    "UI_MinidoracatAutoDrive_HUDStatusSlow_tow",
    "UI_MinidoracatAutoDrive_HUDStatusSlow_other",
    "UI_MinidoracatAutoDrive_HUDStatusSlow_plan",
    "UI_MinidoracatAutoDrive_HUDStatusReady",
    "UI_MinidoracatAutoDrive_HUDStatusEngineOff",
    "UI_MinidoracatAutoDrive_HUDStatusPluggedIn",
    "UI_MinidoracatAutoDrive_HUDStatusNoRoute",
    "UI_MinidoracatAutoDrive_HUDStatusNoGPS",
    "UI_MinidoracatAutoDrive_HUDStatusNoGPSOrWatch",
    "UI_MinidoracatAutoDrive_HUDStatusNoNav",
    "UI_MinidoracatAutoDrive_HUDStatusNotReady",
    "UI_MinidoracatAutoDrive_HUDStatusTripBusy",
    "UI_MinidoracatAutoDrive_HUDStatusTripState",
    "UI_MinidoracatAutoDrive_HUDStatusTripStale",
    "UI_MinidoracatAutoDrive_HUDStatusTripNotStopped",
    "UI_MinidoracatAutoDrive_HUDStatusTripRoadEnd",
    "UI_MinidoracatAutoDrive_HUDStatusTripLost",
    "UI_MinidoracatAutoDrive_HUDStatusTripWaiting",
    "UI_MinidoracatAutoDrive_HUDStatusTripDone",
    "UI_MinidoracatAutoDrive_HUDStatusContFailed",
    "UI_MinidoracatAutoDrive_HUDStatusTripSkipped",
    "UI_MinidoracatAutoDrive_HUDStatusTripUnavailable",
    "UI_MinidoracatAutoDrive_HUDStatusStop_stuck",
    "UI_MinidoracatAutoDrive_HUDStatusStop_end",
    "UI_MinidoracatAutoDrive_HUDStatusStop_player",
    "UI_MinidoracatAutoDrive_HUDStatusStop_animal",
    "UI_MinidoracatAutoDrive_HUDStatusStop_area",
    "UI_MinidoracatAutoDrive_HUDStatusStop_route",
    "UI_MinidoracatAutoDrive_HUDStatusStop_far",
    "UI_MinidoracatAutoDrive_HUDStatusStop_trailer",
    "UI_MinidoracatAutoDrive_HUDStatusStop_trailerSync",
    "UI_MinidoracatAutoDrive_HUDStatusStop_engine",
    "UI_MinidoracatAutoDrive_HUDStatusStop_sunk",
    "UI_MinidoracatAutoDrive_HUDStatusStop_overturned",
    "UI_MinidoracatAutoDrive_HUDStatusStop_brake",
    "UI_MinidoracatAutoDrive_HUDStatusStop_device",
    "UI_MinidoracatAutoDrive_HUDStatusStop_other",
}

-- 多停靠點行程（addon-api §6）：MiniMap navApiVersion >= 6 才存在。HUD 只讀公開的
-- getNavLeg／getNavItinerary，行程唯一寫入者是 MiniMap，自駕接續一律走
-- Drive.continueItinerary（玩家明確按鈕才啟動）；缺 API 時保留單站控制。
local TRIP_ACTION_KEYS = {
    draft = "UI_MinidoracatAutoDrive_HUDTripStart",
    paused = "UI_MinidoracatAutoDrive_HUDTripResume",
    waiting = "UI_MinidoracatAutoDrive_HUDTripContinue",
    -- approach 依契約不得自駕接管：只換文案與說明，不給啟動出口。
    approach = "UI_MinidoracatAutoDrive_HUDTripManual",
}
local TRIP_PHASE_KEYS = {
    draft = "UI_MinidoracatAutoDrive_HUDTripPhaseDraft",
    navigating = "UI_MinidoracatAutoDrive_HUDTripPhaseNavigating",
    approach = "UI_MinidoracatAutoDrive_HUDTripPhaseApproach",
    waiting = "UI_MinidoracatAutoDrive_HUDTripPhaseWaiting",
    paused = "UI_MinidoracatAutoDrive_HUDTripPhasePaused",
    completed = "UI_MinidoracatAutoDrive_HUDTripPhaseCompleted",
}
-- 主鈕被拒的原因必須看得到，但不能永久蓋掉行駛安全狀態：顯示 5 秒後退回 hudStartReason。
local TRIP_NOTICE_MS = 5000
local TRIP_ROAD_END_KEY = "UI_MinidoracatAutoDrive_TripRoadEnd"
-- 接續模式（navApiVersion 7／快照 schemaVersion 2）：值只有一份，住在 MiniMap 的
-- 目前行程裡（trip.autoContinue）。HUD 讀快照、寫一律走 API.setNavContinuation
-- （expectedRevision 過期就被拒），不另存 ModOptions 副本、不發車也不煞車。
-- 缺 v7／缺 setter／快照沒有這一欄＝整顆控制不出現（不得假亮）。
local NAV_CONT_VERSION = 7
local CONT_AUTO_KEY = "UI_MinidoracatAutoDrive_HUDContAuto"
local CONT_STEP_KEY = "UI_MinidoracatAutoDrive_HUDContStep"
-- 回家（navApiVersion 8，additive）：getNavHome 純讀取、goNavHome 把行程換成單站「家」並
-- 開始導航，兩者都不發車、也不顯示 MiniMap 訊息，提示由 HUD 自己給。缺版本／缺函式＝整顆
-- 不出現。拒絕 enum → 完整句（MiniMap 是必裝依賴，家相關句沿用它的四語鍵）；blocked 另帶
-- nav gate reasonKey（翻譯鍵），同主鈕 tooltip 的 getText(reason) 慣例；其餘一律 generic。
local NAV_HOME_VERSION = 8
local HOME_REASON_KEYS = {
    nohome = "UI_MinidoracatMiniMap_HomeNotSet",
    athome = "UI_MinidoracatMiniMap_AlreadyHome",
    busy = "UI_MinidoracatAutoDrive_HUDHomeBusy",
    notstopped = "UI_MinidoracatAutoDrive_TripNotStopped",
}

local THEME_KEYS = {
    "UI_MinidoracatAutoDrive_HUDThemeMetal",
    "UI_MinidoracatAutoDrive_HUDThemeMinimal",
    "UI_MinidoracatAutoDrive_HUDThemeFamily",
    "UI_MinidoracatAutoDrive_HUDThemeWings",
    "UI_MinidoracatAutoDrive_HUDThemeDashA",
    "UI_MinidoracatAutoDrive_HUDThemeDashB",
    "UI_MinidoracatAutoDrive_HUDThemeDashC",
    "UI_MinidoracatAutoDrive_HUDThemeDashD",
    "UI_MinidoracatAutoDrive_HUDThemeDashE",
    "UI_MinidoracatAutoDrive_HUDThemeDashR1",
    "UI_MinidoracatAutoDrive_HUDThemeDashR2",
}

-- 色票字面值留在 consumer：框架缺席時顏色仍完整（MiniMap_Skin.lua:27-42）。
local C = {
    glass = { r = 0.05, g = 0.065, b = 0.055, a = 0.88 },
    metalOuter = { r = 0.353, g = 0.353, b = 0.353, a = 1.0 }, -- #5A5A5A
    metalFace = { r = 0.204, g = 0.204, b = 0.204, a = 0.98 }, -- #343434
    border = { r = 0.353, g = 0.353, b = 0.353, a = 0.95 },
    highlight = { r = 0.42, g = 0.42, b = 0.42, a = 0.72 },
    shadow = { r = 0.025, g = 0.025, b = 0.025, a = 0.88 },
    screwEdge = { r = 0.08, g = 0.08, b = 0.08, a = 1.0 },
    text = { r = 0.93, g = 0.92, b = 0.87, a = 1.0 },
    muted = { r = 0.62, g = 0.64, b = 0.61, a = 1.0 },
    faint = { r = 0.38, g = 0.40, b = 0.38, a = 0.85 },
    green = { r = 0.47, g = 0.74, b = 0.45, a = 1.0 },
    amber = { r = 0.82, g = 0.66, b = 0.31, a = 1.0 },
    red = { r = 0.78, g = 0.40, b = 0.34, a = 1.0 },
    slowText = { r = 0.95, g = 0.55, b = 0.48, a = 1.0 }, -- 速度明細的減速項：深底文字對比 ≥4.5
    blue = { r = 0.43, g = 0.65, b = 0.70, a = 1.0 },
    button = { r = 0.02, g = 0.02, b = 0.02, a = 0.94 },
    buttonHover = { r = 0.16, g = 0.16, b = 0.16, a = 0.96 },
    selected = { r = 0.36, g = 0.27, b = 0.11, a = 0.92 },
    danger = { r = 0.30, g = 0.13, b = 0.12, a = 0.95 },
    start = { r = 0.12, g = 0.24, b = 0.13, a = 0.95 },
    -- 家族卡片（UIFor42 DARK token：surface 0/0/0/0.8、surfaceTitle 白 10%、
    -- accent 金 #FFD966；設計稿 C 把 surface 調到 rgba(20,20,20,0.92)）
    familySurface = { r = 0.08, g = 0.08, b = 0.08, a = 0.92 },
    familyTitle = { r = 1.0, g = 1.0, b = 1.0, a = 0.08 },
    familyBorder = { r = 0.4, g = 0.4, b = 0.4, a = 1.0 },
    familyAccent = { r = 1.0, g = 0.85, b = 0.4, a = 1.0 },
    familySelected = { r = 0.45, g = 0.36, b = 0.14, a = 0.95 },
    sliderTrack = { r = 0.22, g = 0.22, b = 0.22, a = 1.0 },
    sliderFill = { r = 0.75, g = 0.55, b = 0.20, a = 1.0 },
    sliderKnob = { r = 1.0, g = 1.0, b = 1.0, a = 1.0 },
}

local FW = nil
do
    local ui = MinidoracatUI and MinidoracatUI.v1
    if ui and ui.API_MAJOR == 1 and ui.API_REVISION >= 1 and ui.Skin then
        FW = ui.Skin
    end
    if ui and ui.API_MAJOR == 1 and type(ui.API_REVISION) == "number" and ui.API_REVISION >= 24
            and ui.CAPABILITIES and ui.CAPABILITIES.whatsNew and ui.WhatsNew then
        ui.WhatsNew.register({
            modId = "MinidoracatAutoDriveFor42",
            since = "0.44.0",
            name = "UI_MinidoracatAutoDrive_Options",
            text = "UI_MinidoracatAutoDrive_WhatsNew",
        })
    end
end

local modOptions = nil
local panels = {}

local function fill(element, x, y, w, h, color, shape)
    if FW then return FW.fill(element, x, y, w, h, color, shape) end
    element:drawRect(x, y, w, h, color.a or 1, color.r, color.g, color.b)
end

local function border(element, x, y, w, h, color, shape)
    if FW then return FW.border(element, x, y, w, h, color, shape) end
    element:drawRectBorder(x, y, w, h, color.a or 1, color.r, color.g, color.b)
end

local function dot(element, x, y, size, color)
    if FW then return FW.dot(element, x, y, size, color, C.screwEdge) end
    element:drawRectBorder(x - 1, y - 1, size + 2, size + 2,
        C.screwEdge.a, C.screwEdge.r, C.screwEdge.g, C.screwEdge.b)
    element:drawRect(x, y, size, size, color.a or 1, color.r, color.g, color.b)
end

local function roundPositive(v)
    if type(v) ~= "number" or v ~= v then return 0 end
    if v < 0 then v = -v end
    return math.floor(v + 0.5)
end

local function clampPercent(v, multiplier)
    if type(v) ~= "number" or v ~= v then return 0 end
    v = v * multiplier
    if v < 0 then v = 0 elseif v > 100 then v = 100 end
    return math.floor(v + 0.5)
end

-- 計時只在 refresh 格式化；超過欄寬上限明示 100h+，不捏造截短後的時間。
local function clockText(seconds)
    if type(seconds) ~= "number" or seconds * 0 ~= 0 or seconds < 0 then return nil end
    seconds = math.floor(seconds)
    if seconds > 359999 then return "100h+" end
    local hours = math.floor(seconds / 3600)
    if hours > 0 then
        return string.format("%d:%02d:%02d", hours,
            math.floor(seconds / 60) % 60, seconds % 60)
    end
    return string.format("%02d:%02d", math.floor(seconds / 60), seconds % 60)
end

-- 預計剩餘的顯示字（1005i）：四捨五入到分、不到 1 分另寫，一律用分鐘（1 小時以上的車程照樣寫「約 65 分」，顯示上限 999）。
-- prev＝目前顯示的分鐘數（0＝不到 1 分）：估計還在原值的區間外擴 10 秒內就不改字，分鐘邊界附近不來回跳。
-- 回 文字, 分鐘數；沒有估計回 nil。
function HUD.etaText(seconds, prev)
    if type(seconds) ~= "number" or seconds * 0 ~= 0 or seconds < 0 then return nil end
    local x = seconds / 60
    local m = nil
    if prev then
        local lo = prev == 0 and -1 or (prev == 1 and 1 or prev - 0.5)
        local hi = prev == 0 and 1 or prev + 0.5
        if x >= lo - 1 / 6 and x < hi + 1 / 6 then m = prev end
    end
    if not m then m = x < 1 and 0 or math.floor(x + 0.5) end
    if m == 0 then return getText("UI_MinidoracatAutoDrive_HUDEtaUnder"), 0 end
    return getText("UI_MinidoracatAutoDrive_HUDEtaMinutes", string.format("%d", m > 999 and 999 or m)), m
end

-- 沿路線還剩多遠的顯示值：回「數值字串, 單位序」（1 km、2 m、3 mi、4 ft）；沒有距離回 nil。
-- 公制四捨五入到 10 公尺、滿 1 公里一位小數；英制滿 0.1 英里一位小數、以下四捨五入到 50 英尺。
function HUD.distParts(meters, imperial)
    if type(meters) ~= "number" or meters * 0 ~= 0 or meters < 0 then return nil end
    if imperial then
        local mi = meters / 1609.344
        if mi >= 0.095 then return string.format("%.1f", mi), 3 end
        return string.format("%d", math.floor(meters * 3.28084 / 50 + 0.5) * 50), 4
    end
    local r = math.floor(meters / 10 + 0.5) * 10
    if r >= 1000 then return string.format("%.1f", meters / 1000), 1 end
    return string.format("%d", r), 2
end

HUD.DIST_KEYS = {
    "UI_MinidoracatAutoDrive_HUDEtaTipKm", "UI_MinidoracatAutoDrive_HUDEtaTipM",
    "UI_MinidoracatAutoDrive_HUDEtaTipMi", "UI_MinidoracatAutoDrive_HUDEtaTipFt",
}

-- 預計剩餘欄的滑鼠提示（1005j）：沿路線還剩多遠；沒有距離回 nil。
function HUD.etaTipText(meters, imperial)
    local text, unit = HUD.distParts(meters, imperial)
    if not text then return nil end
    return getText(HUD.DIST_KEYS[unit], text)
end

local function optionIndex(id, default, maximum)
    if not modOptions then return default end
    local option = modOptions:getOption(id)
    local value = option and option:getValue()
    if type(value) ~= "number" or value < 1 or value > maximum then return default end
    return math.floor(value)
end

local function optionBool(id, default)
    if not modOptions then return default end
    local option = modOptions:getOption(id)
    local value = option and option:getValue()
    if type(value) ~= "boolean" then return default end
    return value
end

-- 顯示單位（Units 選項：1 公制預設、2 英制）。只改顯示；Driver、telemetry、診斷行、沙盒一律 km/h。
-- 倍率與單位字存在面板自己的 _spK／_unitText（applyLayout 更新），不放模組共用變數。
HUD.MPH = 0.621371
-- 側掛放不下退回金屬時，每位玩家只出一則 Toast（layoutWings）；側翼排成功就清掉
HUD.wingsNoted = {}
-- 選擇視窗開著時先讀它的預覽值（MDAD_DashPicker 的 preview.units），套用才寫進 Units
function HUD.imperial()
    local pv = MDADDash and MDADDash.preview
    if pv and pv.units then return pv.units == 2 end
    return optionIndex("Units", 1, 2) == 2
end
function HUD.speedInt(kmh, k) return string.format("%d", math.floor(kmh * k + 0.5)) end
-- 給沒有面板的呼叫端（Driver 檔位提示）：「30 km/h」「19 mph」
function HUD.speedLabel(kmh)
    local imp = HUD.imperial()
    return HUD.speedInt(kmh, imp and HUD.MPH or 1) .. " "
        .. getText(imp and "UI_MinidoracatAutoDrive_HUDSpeedUnitMph" or "UI_MinidoracatAutoDrive_HUDSpeedUnit")
end
-- 現速欄的顯示值。prev、cap 只有英制傳：70 km/h＝43.496 mph 正好在取整邊界，離上一輪顯示值不到 0.8 就不換字；
-- 離巡航上限不到 0.6 就顯示成上限的讀數（不然取整到 44 會黏住，畫面變成「44 mph／上限 43」），已經顯示上限讀數時
-- 要離開 0.8 才換（帶邊也要遲滯：車速剛好在上限＋0.8 附近抖時，沒有遲滯會每次 refresh 換字）
function HUD.speedShown(v, prev, cap)
    local r = roundPositive(v)
    if r == 0 or not (prev or cap) then return r end
    local a = v < 0 and -v or v
    if cap then
        local e, c = a - cap, roundPositive(cap)
        local band = prev == c and 0.8 or 0.6
        if e < band and e > -band then return c end
    end
    if not prev then return r end
    local d = a - prev
    if d < 0.8 and d > -0.8 then return prev end
    return r
end

local function trajectoryVisible()
    return optionBool("ShowTrajectory", true)
end

local function trajectoryWidth()
    return optionIndex("TrajectoryWidth", TRAJECTORY_WIDTH_DEFAULT, 3)
end

-- 只設值、先不套用與存檔：一次改好幾項時前面幾項用它，最後一項用 setClientOption（ModOptions.ini 只寫一次）。
-- 不做成 setClientOption 的選填參數：Kahlua 不把少傳的參數補成 nil。掛在 HUD 表上，不開 chunk local。
function HUD.stageClientOption(id, value)
    if not modOptions then return false end
    local option = modOptions:getOption(id)
    if not option then return false end
    option:setValue(value)
    return true
end

local function setClientOption(id, value)
    if not HUD.stageClientOption(id, value) then return false end
    modOptions:apply()
    PZAPI.ModOptions:save()
    return true
end

local function setTrajectoryVisible(value)
    return setClientOption("ShowTrajectory", value == true)
end

local function setTrajectoryWidth(value)
    if type(value) ~= "number" or value ~= value then return false end
    value = math.floor(value)
    if value < 1 or value > 3 then return false end
    return setClientOption("TrajectoryWidth", value)
end

local function telemetryEnabled()
    return optionBool("ExportTelemetry", false)
end

local function telemetryRetentionDays()
    return RETENTION_DAYS[optionIndex("TelemetryRetentionDays", 3, 5)] or 7
end

local function setTelemetryEnabled(value)
    return setClientOption("ExportTelemetry", value == true)
end

-- 分享診斷給伺服器（2026-09-24）：只在伺服器沙盒 DiagnosticsUpload 開啟時有作用；
-- 預設參與，玩家可退出。MDAD_Upload 每秒重讀一次（1212a）：中途關掉，1 秒內清掉待送並停止收集，不補送這一趟。
local function shareDiagnostics()
    return optionBool("ShareDiagnostics", true)
end

local function setShareDiagnostics(value)
    local on = value == true
    local ok = setClientOption("ShareDiagnostics", on)
    if not on and type(MDADUpload) == "table" and type(MDADUpload.optOut) == "function" then
        MDADUpload.optOut()
    end
    return ok
end

local function setTelemetryRetentionDays(value)
    if type(value) ~= "number" or value ~= value then return false end
    value = math.floor(value)
    for i = 1, #RETENTION_DAYS do
        if RETENTION_DAYS[i] == value then
            return setClientOption("TelemetryRetentionDays", i)
        end
    end
    return false
end

local function setTelemetryRetentionIndex(value)
    if type(value) ~= "number" or value ~= value then return false end
    value = math.floor(value)
    if value < 1 or value > 5 then return false end
    return setClientOption("TelemetryRetentionDays", value)
end

local function voiceEnabled()
    return optionBool("VoiceEnabled", true)
end

-- 自動改道（2026-09-02）：預設關；HUD「改道」鈕不受此影響，永遠可手動按。
local function autoDetour()
    return optionBool("AutoDetour", true) -- 0928m 起預設開（使用者裁定「遇大量障礙可改道」）
end

local function setAutoDetour(value)
    return setClientOption("AutoDetour", value == true)
end

-- 側向脫困（1006 實驗；2026-10-06 使用者裁定：玩家選項、預設關）：前後皆堵時 Driver 讀 HUD.sideEscape
-- （Drive.sideEscapeStart）。主 chunk local 已貼上限：存取函式直接掛 HUD。
function HUD.sideEscape()
    return optionBool("SideEscape", false)
end

function HUD.setSideEscape(value)
    return setClientOption("SideEscape", value == true)
end

-- 閃避殭屍（2026-09-06 殭屍軟縫）：預設開；Driver 每輪掃描完成讀 HUD.zombieDodge。
local function zombieDodge()
    return optionBool("ZombieDodge", true)
end

local function setZombieDodge(value)
    return setClientOption("ZombieDodge", value == true)
end

-- 閃避動物：index 1＝關閉、2＝大型動物（預設）、3＝所有動物；Driver 每輪掃描完成讀 HUD.animalDodge。
-- 主 chunk local 已貼上限：選項鍵與存取函式直接掛 HUD。
HUD.ANIMAL_DODGE_KEYS = {
    "UI_MinidoracatAutoDrive_AnimalDodgeOff",
    "UI_MinidoracatAutoDrive_AnimalDodgeLarge",
    "UI_MinidoracatAutoDrive_AnimalDodgeAll",
}

function HUD.animalDodge()
    local index = optionIndex("AnimalDodge", 2, #HUD.ANIMAL_DODGE_KEYS)
    return MDADDynamics.finite(index) and index or 2
end

function HUD.setAnimalDodge(value)
    if not MDADDynamics.finite(value) or value ~= math.floor(value)
            or value < 1 or value > #HUD.ANIMAL_DODGE_KEYS then return false end
    return setClientOption("AnimalDodge", value)
end

local function perceptionIndex()
    local index = optionIndex("PerceptionDistance", PERCEPTION_DEFAULT, #PERCEPTION_DISTANCES)
    return MDADDynamics.finite(index) and index or PERCEPTION_DEFAULT
end

local function perceptionDistance()
    return PERCEPTION_DISTANCES[perceptionIndex()]
end

local function setPerceptionIndex(value)
    if not MDADDynamics.finite(value) or value ~= math.floor(value)
            or value < 1 or value > #PERCEPTION_DISTANCES then return false end
    return setClientOption("PerceptionDistance", value)
end

local function setPerceptionDistance(value)
    for i = 1, #PERCEPTION_DISTANCES do
        if PERCEPTION_DISTANCES[i] == value then return setPerceptionIndex(i) end
    end
    return false
end

-- 手動介入後（2026-09-06）：index 1＝不自動恢復（預設），2..＝放手後 N 秒恢復。
local function manualResumeIndex()
    return optionIndex("ManualResume", 1, #MANUAL_RESUME_MS)
end

local function manualResumeMs()
    return MANUAL_RESUME_MS[manualResumeIndex()] or 0
end

local function setManualResumeIndex(value)
    if type(value) ~= "number" or value ~= value then return false end
    value = math.floor(value)
    if value < 1 or value > #MANUAL_RESUME_MS then return false end
    return setClientOption("ManualResume", value)
end

local function pauseOnStuck()
    return optionBool("PauseOnStuck", true)
end

local function setPauseOnStuck(value)
    return setClientOption("PauseOnStuck", value == true)
end

local function pauseOnArrival()
    return optionBool("PauseOnArrival", true)
end

-- 速度明細框（0925n）：HUD 巡航上限點一下＝切這個選項；ESC／MiniMap 設定也能開。
local function speedDetails()
    return optionBool("SpeedDetails", false)
end

local function setSpeedDetails(value)
    return setClientOption("SpeedDetails", value == true)
end

-- 診斷行（1010，預設關）：HUD 上方一行「限速理由短碼 目標/實速 狀態 rev」，給玩家截圖回報用。
-- 主 chunk local 已貼上限：存取函式直接掛 HUD。
function HUD.diagLine()
    return optionBool("DiagLine", false)
end

function HUD.setDiagLine(value)
    return setClientOption("DiagLine", value == true)
end

local function setPauseOnArrival(value)
    return setClientOption("PauseOnArrival", value == true)
end

-- 調頭方式（2026-09-06）：index 1＝溫和（預設）、2＝快速。
local function uturnIndex()
    return optionIndex("UTurnMode", 1, #UTURN_MODES)
end

local function uturnMode()
    return UTURN_MODES[uturnIndex()] or "gentle"
end

local function setUTurnIndex(value)
    if type(value) ~= "number" or value ~= value then return false end
    value = math.floor(value)
    if value < 1 or value > #UTURN_MODES then return false end
    return setClientOption("UTurnMode", value)
end

-- 語音語言（2026-09-02）：combo index 1＝跟隨遊戲語言，2..＝MDAD.Voice.PACKS 順序的
-- 語音包（zh／en／ja）。包清單只有 Voice 一份；Voice 缺席時下拉只剩「跟隨」。
local VOICE_PACKS = (type(MDAD.Voice) == "table" and type(MDAD.Voice.PACKS) == "table")
    and MDAD.Voice.PACKS or {}
local VOICE_LANG_KEYS = { "UI_MinidoracatAutoDrive_VoiceLangAuto" }
for i = 1, #VOICE_PACKS do
    VOICE_LANG_KEYS[i + 1] = "UI_MinidoracatAutoDrive_VoiceLang_" .. VOICE_PACKS[i]
end

local function voiceLanguageIndex()
    return optionIndex("VoiceLanguage", 1, #VOICE_LANG_KEYS)
end

-- "auto" 或 pack 名；Voice.language() 以此為準。
local function voiceLanguage()
    return VOICE_PACKS[voiceLanguageIndex() - 1] or "auto"
end

local function setVoiceLanguageIndex(value)
    if type(value) ~= "number" or value ~= value then return false end
    value = math.floor(value)
    if value < 1 or value > #VOICE_LANG_KEYS then return false end
    return setClientOption("VoiceLanguage", value)
end

-- 語音聲音（2026-09-29）：combo index＝MDAD.Voice.ACTORS 順序（Stacy／Yui／經典），1 為預設。
-- 主 chunk 已貼 190 local 上限：不開 chunk 層 local，存取函式直接掛 HUD。
function HUD.voiceActorKeys()
    local keys = {}
    for i, actor in ipairs(MDAD.Voice.ACTORS) do
        keys[i] = "UI_MinidoracatAutoDrive_VoiceActor_" .. actor
    end
    return keys
end

function HUD.voiceActorIndex()
    return optionIndex("VoiceActor", 1, #MDAD.Voice.ACTORS)
end

function HUD.voiceActor()
    return MDAD.Voice.ACTORS[HUD.voiceActorIndex()]
end

function HUD.setVoiceActorIndex(value)
    if type(value) ~= "number" or value ~= value then return false end
    value = math.floor(value)
    if value < 1 or value > #MDAD.Voice.ACTORS then return false end
    return setClientOption("VoiceActor", value)
end

-- 0..100 整數；slider option 缺席／壞值退預設。
local function voiceVolume()
    if not modOptions then return VOICE_VOLUME_DEFAULT end
    local option = modOptions:getOption("VoiceVolume")
    local value = option and option:getValue()
    if type(value) ~= "number" or value ~= value then return VOICE_VOLUME_DEFAULT end
    if value < 0 then value = 0 elseif value > 100 then value = 100 end
    return math.floor(value + 0.5)
end

local function setVoiceEnabled(value)
    return setClientOption("VoiceEnabled", value == true)
end

-- persist=false＝拖曳中：只寫 option 值（語音模組每次播放都重讀），不 apply
-- （apply 會讓每個 panel 重算 layout）也不落盤；放開時才 persist。
local function setVoiceVolume(value, persist)
    if type(value) ~= "number" or value ~= value then return false end
    if value < 0 then value = 0 elseif value > 100 then value = 100 end
    value = math.floor(value + 0.5)
    if persist == false then
        if not modOptions then return false end
        local option = modOptions:getOption("VoiceVolume")
        if not option then return false end
        option:setValue(value)
        return true
    end
    return setClientOption("VoiceVolume", value)
end

-- 語音模組是獨立檔（MDAD_Voice.lua）；缺席／拋錯都不得影響 HUD。
local function playVoice(event, playerNum)
    local drive = MDAD.Drive
    if type(drive) == "table" and type(drive.isPausePending) == "function"
            and drive.isPausePending() then return end
    local voice = MDAD.Voice
    if voice then pcall(voice.play, event, playerNum) end
end

local function copyDiag(playerNum, method)
    local diag = MDADDiagnostics
    if diag and type(diag[method]) == "function" then
        diag[method](playerNum)
    end
end

local function optionScale()
    return SCALES[optionIndex("HUDScale", 2, 3)] or 1.0
end

-- FSD 卡片不透明度（1＝100%、2＝80%、3＝60%；換算表在 MDADFSD.OPACITY），MDAD_FSD refresh 讀
function HUD.fsdOpacityIndex()
    return optionIndex("FSDOpacity", 1, 3)
end

-- FSD 卡片位置（2026-12-09 issue #12）：1 儀表上方（預設）、2 左側、3 右側、4 自訂（可拖）；MDAD_FSD.lua F.reposition 讀
HUD.FSD_CARD_POS_KEYS = {
    "UI_MinidoracatAutoDrive_FSDCardPosAbove",
    "UI_MinidoracatAutoDrive_FSDCardPosLeft",
    "UI_MinidoracatAutoDrive_FSDCardPosRight",
    "UI_MinidoracatAutoDrive_FSDCardPosCustom",
}
function HUD.fsdCardPos()
    return optionIndex("FSDCardPos", 1, #HUD.FSD_CARD_POS_KEYS)
end

function HUD.setFsdCardPos(value)
    if type(value) ~= "number" or value ~= math.floor(value) or value < 1 or value > #HUD.FSD_CARD_POS_KEYS then
        return false
    end
    return setClientOption("FSDCardPos", value)
end

local function scaled(value, scale)
    return math.floor(value * scale + 0.5)
end

-- z＝側翼 Small 字的縮放倍率（面板的 _tz，只在側掛三列放不下時有值）；量 Small 字的版面一律傳 self._tz。
local function textWidth(font, text, z)
    local w = getTextManager():MeasureStringX(font, text or "")
    if z then return math.ceil(w * z) end
    return w
end

-- 側翼縮小字（1109b）：面板與它的按鈕、拉桿把 drawText 換成這支，Small 字照所屬面板的 _tz 縮放繪製。
-- 每個面板各自一份倍率（分割畫面兩位玩家一個坐原版車、一個坐 Tesla 時互不影響）。ISButton:render 用未縮放的
-- 寬高置中標題（ISButton.lua:196-240），這裡照縮後的寬高補回置中；isCollapsed 照原版 ISUIElement:drawText 不畫。
function HUD.zoomText(self, str, x, y, r, g, b, a, font)
    local owner = self.zoomOwner
    local z = owner and owner._tz
    if not z or (font and font ~= UIFont.Small) or self.javaObject == nil or self.isCollapsed then
        return ISUIElement.drawText(self, str, x, y, r, g, b, a, font)
    end
    if self.title == str and not self.titleLeft then
        local tm = getTextManager()
        x = x + tm:MeasureStringX(UIFont.Small, str) * (1 - z) / 2
        y = y + tm:MeasureStringY(UIFont.Small, str) * (1 - z) / 2
    end
    self.javaObject:DrawText(UIFont.Small, str, x, y, z, r, g, b, a)
end

local function maximum(a, b)
    if a > b then return a end
    return b
end

local function visibleVehicle(playerObj)
    if not playerObj or not playerObj:isLocalPlayer() or playerObj:isDead() then return nil end
    local vehicle = playerObj:getVehicle()
    if not vehicle or not vehicle:isDriver(playerObj) then return nil end
    if MDAD.sandbox("NeedItemForAutoDrive", true) == true
        and not MDAD.isAutoInstalled(vehicle) then return nil end
    return vehicle
end

-- 行程 API 守衛：每次用前重查（addon-api §2；主 MOD 與 addon 各自更新，版本一律用 >=）。
-- 只取讀取面——HUD 不寫行程，也不自造 legToken。
local function tripApi()
    local api = MinidoracatMiniMapAPI
    if type(api) ~= "table" then return nil end
    local version = api.navApiVersion
    if type(version) ~= "number" or version * 0 ~= 0 or version < 6 or version % 1 ~= 0 then return nil end
    if type(api.getNavLeg) ~= "function" or type(api.getNavItinerary) ~= "function" then
        return nil
    end
    return api
end

-- 接續模式控制（addon-api §6，navApiVersion 7）：讀取面之外還要 setter 才算有。
local function continuationApi()
    local api = tripApi()
    if not api or api.navApiVersion < NAV_CONT_VERSION then return nil end
    if type(api.setNavContinuation) ~= "function" then return nil end
    return api
end

-- 回家（navApiVersion 8）：版本與兩個函式都在才算有，每次用前重查（同上兩個守衛）。
local function homeApi()
    local api = MinidoracatMiniMapAPI
    if type(api) ~= "table" then return nil end
    local version = api.navApiVersion
    if type(version) ~= "number" or version * 0 ~= 0 or version < NAV_HOME_VERSION then return nil end
    if type(api.goNavHome) ~= "function" or type(api.getNavHome) ~= "function" then return nil end
    return api
end

-- 站名：label 優先，沒有就退座標；兩者都沒有回 nil（呼叫端再退 N/M）。
local function stopName(stop)
    if type(stop) ~= "table" then return nil end
    local label = stop.label
    if type(label) == "string" and label ~= "" then return label end
    if type(stop.x) == "number" and type(stop.y) == "number" then
        return getText("UI_MinidoracatAutoDrive_HUDTripAt",
            math.floor(stop.x), math.floor(stop.y))
    end
    return nil
end

-- ESC 不會改 ISUIHandler.allUIVisible；權威狀態是 in-game MainScreen root。
-- ToggleEscapeMenu 先 setVisible、再 deferred removeFromUIManager
-- （MainScreen.lua:1728-1777），isReallyVisible 因此開關即刻收斂。
local function escapeMenuVisible()
    local screen = MainScreen and MainScreen.instance
    return screen and screen.inGame == true and screen:isReallyVisible() or false
end

-- 新儀表把原版儀表藏起來（mdadHidden，MDAD_Dash.lua D.sync）：那時改看它還在不在 UIManager。
local function dashboardVisible(dashboard)
    if dashboard and dashboard.mdadHidden then return MDADDash.present(dashboard) end
    return dashboard and dashboard.vehicle ~= nil
        and (not dashboard.isReallyVisible or dashboard:isReallyVisible()) or false
end

-- 選配的車輛儀表 MOD（無 require=）會把原版儀表 setVisible(false)、改畫自己的儀表，並提供
-- MinidoracatTeslaAPI.hudRect(pn) → x, y, w, h, visible（絕對螢幕像素、左上原點；頂邊沒有透明列）。
-- 顯示中回矩形，否則 nil：API 不在、丟錯、回 visible ~= true 一律退回原版儀表。只讀快取欄位，可每幀呼叫。
function HUD.teslaRect(playerNum)
    local api = MinidoracatTeslaAPI
    if type(api) ~= "table" or type(api.hudRect) ~= "function" then return nil end
    local ok, x, y, w, h, visible = pcall(api.hudRect, playerNum)
    if not ok or visible ~= true or type(x) ~= "number" or type(y) ~= "number"
            or type(w) ~= "number" or type(h) ~= "number" or w <= 0 or h <= 0 then
        return nil
    end
    return x, y, w, h
end

-- 同一個選配 MOD 的充電卡（MinidoracatTeslaAPI.chargeCardRect(pn) → x, y, w, h, visible，座標系同 hudRect；
-- 舊版沒有這個函式）貼在它的儀表上方：開著就回卡片頂邊 y（再加 x, w, h，速度明細貼它側邊用），FSD 卡片改疊在
-- 它上面（MDAD_FSD.lua）。否則 nil。
function HUD.chargeCardTop(playerNum)
    local api = MinidoracatTeslaAPI
    if type(api) ~= "table" or type(api.chargeCardRect) ~= "function" then return nil end
    local ok, x, y, w, h, visible = pcall(api.chargeCardRect, playerNum)
    if not ok or visible ~= true or type(x) ~= "number" or type(y) ~= "number" or type(w) ~= "number"
            or type(h) ~= "number" or w <= 0 or h <= 0 then
        return nil
    end
    return y, x, w, h
end

local function effectivePolicy(name, playerNum, kind)
    local policy = MDAD.policy3(name, MDAD.POLICY_PLAYER)
    if policy == MDAD.POLICY_FORCE_ON then return true, policy end
    if policy == MDAD.POLICY_FORCE_OFF then return false, policy end
    return Drive.getSlowPref(playerNum, kind), policy
end

local function statusColor(token, reason)
    if reason then return C.red end
    if token == nil then return C.blue end
    if token == "blocked" then return C.red end
    if token == "dodging" or token == "unstick" or token == "side" or token == "lowfps" or token == "areawait"
            or token == "rehitch" or token == "rehitchwait" or token == "rehitchfound" or token == "rehitchback"
            or token == "uturn" or token == "uturnslow" then
        return C.amber
    end
    if token == "yield" or token == "build" then return C.blue end
    return C.green
end

local function setButtonRect(button, x, y, w, h)
    button:setX(x)
    button:setY(y)
    button:setWidth(w)
    button:setHeight(h)
end

-- ISButton:setEnable 會把建構時的顏色快照就地寫回自身 color table
-- （ISButton.lua:416-439）。先讓它完成，再逐欄複製 consumer 色票；絕不把
-- 共用 C.* table 指派給按鈕，否則 disabled 色會永久污染整份 HUD 色票。
local function copyRGBA(target, source)
    target.r, target.g, target.b, target.a = source.r, source.g, source.b, source.a
end

local function styleButton(button, background, text, enabled)
    button:setEnable(enabled ~= false)
    copyRGBA(button.backgroundColor, background)
    copyRGBA(button.backgroundColorMouseOver, C.buttonHover)
    copyRGBA(button.borderColor, C.border)
    copyRGBA(button.textColor, text)
    -- 圖示鈕：白色 RGBA 字形以 textureColor 染色（ISButton.lua:222-226），開關狀態
    -- 靠同一組文字色（綠＝開、灰＝關、琥珀＝改道），說明留給 hover tooltip。
    if button.textureColor then copyRGBA(button.textureColor, text) end
end

-- 圖示（2026-09-02 使用者裁定：控制鈕改圖示省空間，說明滑過看 tooltip）：
-- 32×32 純白 RGBA，`42/media/ui/MinidoracatAutoDrive/hud_<name>.png`（codex 生成
-- 圖示表切片，見 scripts/slice_hud_icons.py）。缺檔＝`getTexture` 回 null
-- （Texture.java:413-421 例外吞掉、:506 nullTextures 快取）→ 退回文字標題，
-- 版面同步退回文字寬。一次查一次，之後只讀快取。
local ICON_PATH = "media/ui/MinidoracatAutoDrive/hud_"
local ICON_PX = 16
local iconCache = {}
-- 框架共用圖示（UIFor42 rev 4 起的 art icon）：回家鈕用 house，與 MiniMap 地圖上的家同一張。
-- 框架缺席／舊版／缺圖一律回 nil，setGlyph 退回文字標題。
local function frameworkIcon(name)
    local ui = MinidoracatUI and MinidoracatUI.v1
    if not (ui and ui.API_MAJOR == 1 and type(ui.API_REVISION) == "number" and ui.API_REVISION >= 4
            and type(ui.Icons) == "table" and type(ui.Icons.get) == "function") then
        return nil
    end
    return ui.Icons.get(name)
end
local function icon(name)
    local cached = iconCache[name]
    if cached == nil then
        local ok, tex
        if name == "house" then
            ok, tex = pcall(frameworkIcon, name)
        else
            ok, tex = pcall(getTexture, ICON_PATH .. name .. ".png")
        end
        cached = ok and tex or false
        iconCache[name] = cached
    end
    return cached or nil
end

-- 整套圖示一起出貨；用調色盤當哨兵決定版面走圖示寬（方鈕）還是文字寬。
local function iconsOn()
    return icon("palette") ~= nil
end

-- 圖示有＝方鈕＋空標題；沒有＝文字標題（原本的 HUD 文案）。
local function setGlyph(button, name, title, scale)
    local tex = name and icon(name) or nil
    if tex then
        button:setImage(tex)
        local px = scaled(ICON_PX, scale or 1)
        button:forceImageSize(px, px)
        button:setTitle("")
    else
        button.image = nil
        button:setTitle(title)
    end
end

-- 減速藥丸：標題／精確策略提示／配色／可否點擊全由
-- 「此刻有沒有在減速」×「政策是否交給玩家」決定；有圖示時標題退成圖示，
-- 開關看染色（綠／灰），鎖定看 tooltip。
-- nameKey：tooltip 首行「名稱：開／關」（1212）；動物鈕的既有 tooltip 已是這個格式，不傳。
local function applyPolicyButton(button, labelKey, glyph, on, playerChoice, tooltip, scale, nameKey)
    local valueKey
    if playerChoice then
        valueKey = on and "UI_MinidoracatAutoDrive_HUDOn"
            or "UI_MinidoracatAutoDrive_HUDOff"
    else
        valueKey = on and "UI_MinidoracatAutoDrive_HUDForcedOn"
            or "UI_MinidoracatAutoDrive_HUDForcedOff"
    end
    setGlyph(button, glyph, getText(labelKey) .. " " .. getText(valueKey), scale)
    button.tooltip = nameKey
        and getText("UI_MinidoracatAutoDrive_HUDTipHead", getText(nameKey), getText(valueKey)) .. "\n" .. tooltip
        or tooltip
    styleButton(button, on and C.start or C.button, on and C.green or C.muted, playerChoice)
end

local function makeButton(parent, title, callback, class)
    local button = (class or ISButton):new(0, 0, 10, 10, title, parent, callback)
    button:initialise()
    button.font = UIFont.Small
    button.zoomOwner, button.drawText = parent, HUD.zoomText
    styleButton(button, C.button, C.text, true)
    parent:addChild(button)
    return button
end

-- 接續模式藥丸：MUI 沒有 route-chain 圖形，調色盤／chevron／改道三個圖示各有語意不挪用。
-- 「三節點串一線」的 glyph 以既有 drawRect 畫（每幀只有純量運算，零 table／closure 配置），
-- 值一律再配短字（自動／逐點）——狀態不能只靠顏色。底色／邊框／hover／命中仍由原版
-- ISButton 負責（prerender＝ISButton.lua:111-140、render＝:196-240）。
MDADHUDChainButton = ISButton:derive("MDADHUDChainButton")

-- 從按鈕開的選單（接續模式、FSD 位置）開著時收掉這顆鈕的提示：原版提示畫在游標下方 8px（ISButton.lua:336），
-- 正好蓋住從按鈕底開的選單第一項（1212b E2E fsd-pos-button.png）。掛在按鈕的 updateTooltip（原版 prerender
-- 與新儀表 D.zonePre 都呼叫 self:updateTooltip()）；選單收起後照原版。
function HUD.menuTip(self)
    local m = self._menu
    if m and m:getIsVisible() then
        local t = self.tooltipUI
        if t and t:getIsVisible() then
            t:setVisible(false)
            t:removeFromUIManager()
        end
        return
    end
    self._menu = nil
    ISButton.updateTooltip(self)
end

-- 狀態字的滑鼠提示區：不畫任何東西，只保留原版 prerender 裡的 updateTooltip（ISButton.lua:176、
-- 316-345）讓滑過時顯示 tooltip。只在「卡頓降速」時可見（placeDetourButton）。
MDADHUDTipZone = ISButton:derive("MDADHUDTipZone")

-- Driver 內部降速原因代碼 → 玩家看得懂的類別（翻譯鍵尾碼）。沒列到的一律 other。
local SLOW_CATEGORY = {
    ["curve-coast"] = "curve", align = "curve", arc = "curve", ["min-exec"] = "curve",
    visibility = "vis", perception = "vis",
    band = "road", obb = "road", sweep = "road", corridor = "road", stale = "road",
    sensor = "road", warm = "road", state = "road", progress = "road", ramp = "road",
    dodge = "dodge", ["dodge-defer"] = "dodge", ["dodge-next"] = "dodge", ["dodge-entry"] = "dodge",
    blocked = "dodge", launch = "dodge", contact = "dodge", soft = "dodge", ["uturn-hold"] = "dodge",
    ["tow-exit"] = "tow",
    ["start-near"] = "dodge", lag = "dodge", ["proof-tight"] = "dodge", cut = "dodge", ["blocked-approach"] = "dodge",
    arrive = "plan", ["summon-approach"] = "plan",
    curve = "curve",
    zombie = "zombie", ["zombie-lane"] = "zombie", corpse = "zombie", ["summon-zombie"] = "zombie",
    ["animal-stop"] = "animal", ["animal-crawl"] = "animal", ["animal-gentle"] = "animal", ["player-stop"] = "player",
    moving = "traffic", traffic = "traffic", ["traffic-yield"] = "traffic",
    ["return"] = "return", ["return-unsafe"] = "return", ["return-hold"] = "return",
    ["return-capacity"] = "return", recover = "return", ["gear-reset"] = "return",
    tow = "tow",
}
local SLOW_RATIO, SLOW_ON_MS, SLOW_OFF_MS = 0.7, 2000, 1000
function MDADHUDTipZone:prerender() self:updateTooltip() end
function MDADHUDTipZone:render() end

-- 巡航上限＝立體按鈕（滑過看降速明細、點一下切速度明細）：凸起的斜面（上左亮、下右暗），
-- 滑過提亮，明細開著時改凹下＋琥珀頂線。欄名與數值由按鈕自己畫（子元件畫在面板 prerender
-- 之上，底色會蓋住面板畫的字）；字串／座標／顏色都由 refresh 寫進欄位，這裡只讀。
MDADHUDCapZone = MDADHUDTipZone:derive("MDADHUDCapZone")
local CAP_FACE = { r = 0.27, g = 0.27, b = 0.26, a = 0.95 }
local CAP_FACE_HOVER = { r = 0.34, g = 0.34, b = 0.32, a = 0.97 }
local CAP_FACE_DOWN = { r = 0.10, g = 0.10, b = 0.10, a = 0.95 }
local CAP_LIGHT = { r = 0.55, g = 0.55, b = 0.52, a = 0.9 }
function MDADHUDCapZone:render()
    if self.fsd then return MDADFSD.drawCap(self) end -- FSD 卡片（MDAD_FSD.lua）：大字數值，不畫立體斜面
    local w, h, on = self.width, self.height, self.pinned
    local face = on and CAP_FACE_DOWN or self.mouseOver and CAP_FACE_HOVER or CAP_FACE
    local hi, lo = on and C.shadow or CAP_LIGHT, on and CAP_LIGHT or C.shadow
    self:drawRect(1, 1, w - 2, h - 2, face.a, face.r, face.g, face.b)
    self:drawRect(1, 0, w - 2, 1, hi.a, hi.r, hi.g, hi.b)          -- 上緣
    self:drawRect(0, 1, 1, h - 2, hi.a, hi.r, hi.g, hi.b)          -- 左緣
    self:drawRect(1, h - 1, w - 2, 1, lo.a, lo.r, lo.g, lo.b)      -- 下緣
    self:drawRect(w - 1, 1, 1, h - 2, lo.a, lo.r, lo.g, lo.b)      -- 右緣
    if not on then self:drawRect(2, h - 2, w - 4, 1, 0.35, 0, 0, 0) end -- 凸起的落影
    if on then
        local a = self.valueColor
        self:drawRect(2, 1, w - 4, 1, a.a, a.r, a.g, a.b)
    end
    local dy = on and 1 or 0 -- 按下去字也跟著沉 1px
    local lc = (on or self.mouseOver) and C.text or C.muted
    self:drawText(self.labelText, self.labelX, self.labelY + dy, lc.r, lc.g, lc.b, lc.a, UIFont.Small)
    local vc = self.valueColor
    self:drawText(self.valueText, self.valueX, self.valueY + dy, vc.r, vc.g, vc.b, vc.a, UIFont.Small)
end

function MDADHUDChainButton:render()
    ISButton.render(self)
    local color = self.textColor
    local node = self.nodePx or 3
    local gap = self.nodeGap or 4
    local x = self.glyphX or 6
    local top = math.floor((self.height - node) / 2)
    local lineY = top + math.floor(node / 2)
    for i = 1, 3 do
        if i > 1 then
            self:drawRect(x - gap, lineY, gap, 1, color.a, color.r, color.g, color.b)
        end
        self:drawRect(x, top, node, node, color.a, color.r, color.g, color.b)
        x = x + node + gap
    end
    local value = self.valueText
    if value then
        self:drawText(value, self.valueX or x, self.valueY or 0,
            color.r, color.g, color.b, color.a, UIFont.Small)
    end
end

-- =====================================================================
-- 音量拉桿：0..100、步進 5。拖曳／滾輪改值即時 apply（語音模組每次播放讀
-- option），放開才落盤並播一段短語音當回饋。拖曳 capture 慣例同
-- ISGameSoundVolumeControl.lua:10-35；ISUIElement.getMouseX 是相對座標。
-- =====================================================================
MDADHUDSlider = ISPanel:derive("MDADHUDSlider")

function MDADHUDSlider:new(target)
    local o = ISPanel.new(self, 0, 0, 80, 22)
    o.background = false
    o.moveWithMouse = false
    o.target = target
    o.value = VOICE_VOLUME_DEFAULT
    o.dragging = false
    o.valueW = 0
    return o
end

function MDADHUDSlider:trackWidth()
    local w = self.width - self.valueW - SLIDER_KNOB
    if w < SLIDER_KNOB then w = SLIDER_KNOB end
    return w
end

function MDADHUDSlider:valueAtX(x)
    local trackW = self:trackWidth()
    local ratio = (x - SLIDER_KNOB / 2) / trackW
    if ratio < 0 then ratio = 0 elseif ratio > 1 then ratio = 1 end
    local steps = math.floor(ratio * 100 / VOICE_VOLUME_STEP + 0.5)
    return steps * VOICE_VOLUME_STEP
end

function MDADHUDSlider:setValue(value, committed)
    if type(value) ~= "number" or value ~= value then return end
    if value < 0 then value = 0 elseif value > 100 then value = 100 end
    value = math.floor(value + 0.5)
    local changed = value ~= self.value
    self.value = value
    if (changed or committed) and self.target then
        self.target:onVolume(value, committed == true)
    end
end

function MDADHUDSlider:onMouseDown(x, y)
    self:setValue(self:valueAtX(self:getMouseX()), false)
    self.dragging = true
    self:setCapture(true)
    return true
end

function MDADHUDSlider:onMouseMove(dx, dy)
    if self.dragging then self:setValue(self:valueAtX(self:getMouseX()), false) end
end

function MDADHUDSlider:onMouseMoveOutside(dx, dy)
    if self.dragging then self:setValue(self:valueAtX(self:getMouseX()), false) end
end

function MDADHUDSlider:onMouseUp(x, y)
    if not self.dragging then return end
    self.dragging = false
    self:setCapture(false)
    self:setValue(self.value, true)
    return true
end

function MDADHUDSlider:onMouseUpOutside(x, y)
    self:onMouseUp(x, y)
end

-- 拉桿 tooltip（1212 M13）：借 ISButton 的 updateTooltip（同 MDADHUDTipZone），字由 refresh 寫；隱藏時收掉。
function MDADHUDSlider:setVisible(visible)
    if not visible and self.tooltipUI and self.tooltipUI:getIsVisible() then
        self.tooltipUI:setVisible(false)
        self.tooltipUI:removeFromUIManager()
    end
    ISPanel.setVisible(self, visible)
end

function MDADHUDSlider:onMouseWheel(del)
    local step = del > 0 and -VOICE_VOLUME_STEP or VOICE_VOLUME_STEP
    self:setValue(self.value + step, true)
    return true
end

function MDADHUDSlider:prerender()
    if MDADDash then MDADDash.sliderPre(self) else ISButton.updateTooltip(self) end
    local trackW = self:trackWidth()
    local ratio = self.value / 100
    local x = math.floor(SLIDER_KNOB / 2)
    local h = self.height
    if not (FW and type(FW.slider) == "function"
            and FW.slider(self, x, 0, trackW, h, ratio, C.sliderColors)) then
        local trackY = math.floor((h - 4) / 2)
        self:drawRect(x, trackY, trackW, 4,
            C.sliderTrack.a, C.sliderTrack.r, C.sliderTrack.g, C.sliderTrack.b)
        local fillW = math.floor(trackW * ratio + 0.5)
        if fillW > 0 then
            self:drawRect(x, trackY, fillW, 4,
                C.sliderFill.a, C.sliderFill.r, C.sliderFill.g, C.sliderFill.b)
        end
        dot(self, x + fillW - math.floor(SLIDER_KNOB / 2),
            math.floor((h - SLIDER_KNOB) / 2), SLIDER_KNOB, C.sliderKnob)
    end
    self:drawText(self.valueText or "", x + trackW + math.floor(SLIDER_KNOB / 2) + 2,
        self.valueTextY or 0, C.muted.r, C.muted.g, C.muted.b, C.muted.a, UIFont.Small)
end

C.sliderColors = { track = C.sliderTrack, fill = C.sliderFill, knob = C.sliderKnob, border = C.border }

-- =====================================================================
-- 面板
-- =====================================================================
MDADHUDPanel = ISPanel:derive("MDADHUDPanel")

function MDADHUDPanel:new(playerNum)
    local o = ISPanel.new(self, 0, 0, 510, 78)
    o.background = false
    o.moveWithMouse = false
    o.playerNum = playerNum
    o.vehicle = nil
    o._nextMs = 0
    o._forceRefresh = true
    o._collapsed = false
    o._collapseLoaded = false
    o._effectiveLayout = LAYOUT_FULL
    o._showStatusText = true
    o._style = STYLE_METAL
    o._layout = LAYOUT_FULL
    o._active = false
    o._gear = 3
    o._speedText = "0"
    o._capText = "--"
    o._energyText = ""
    o._statusText = ""
    o._clockText = "--:--"
    o._unitText = ""
    o._imperial, o._spK, o._gearShort = false, 1, GEAR_SHORT
    o._capLabel = ""
    o._timeLabel = ""
    o._gearLabel = ""
    o._unitX = 0
    o._unitY = 0
    o._capLabelY = 0
    o._capValueX = 0
    o._capValueY = 0
    o._timeLabelY = 0
    o._timeValueX = 0
    o._timeValueY = 0
    o._etaLabel = ""
    o._etaText = "--"
    o._etaMin = nil -- 目前顯示的分鐘數（HUD.etaText 的遲滯狀態；nil＝沒有估計）
    o._etaX = nil
    o._etaLabelY, o._etaValueX, o._etaValueY = 0, 0, 0
    o._headerH = 0
    o._blockX = nil
    o._dividerY = nil
    o._statusColor = C.blue
    o._stateText, o._stateColor, o._stateW = "", C.text, 0
    o._zombieOn = true
    o._corpseOn = true
    o._zombiePolicy = MDAD.POLICY_PLAYER
    o._corpsePolicy = MDAD.POLICY_PLAYER
    o._reason = nil
    o._voiceOn = true
    -- 行程狀態：_hasTrip 只在有無之間變動時重算版面；其餘字串只在 phase／revision／
    -- 目前站變更時重建，prerender 一律只畫快取。
    o._hasTrip = false
    o._tripPhase = nil
    o._tripRevision = nil
    o._tripStopId = nil
    o._tripCounter = nil
    o._tripFull = nil
    o._tripTip = nil
    o._tripText = nil
    o._tripTextX = 0
    o._tripTextY = 0
    o._tripDrawY = nil
    o._tripMaxW = 0
    o._tripColor = C.amber
    o._tripAction = false
    o._tripActionKey = nil
    o._tripNoticeKey = nil
    o._tripNoticeMs = 0
    -- 接續模式：_contAvail 與 _hasTrip 同樣只在「有無」變動時重算版面。
    o._contAvail = false
    o._tripAutoContinue = nil
    o._tripSnapRevision = nil
    o._tripRemaining = 0
    o._tripStatusKey = nil
    o._tripReasonKey = nil
    -- 回家鈕：_homeAvail 只在「有無」變動時重算版面；有沒有家與 tooltip 在 250ms refresh 更新。
    o._homeAvail = false
    o._homeSet = false
    o._homeLabel = nil
    o._prep = false
    return o
end

function MDADHUDPanel:createChildren()
    self.gearButtons = {}
    for i = 1, 4 do
        local button = makeButton(self, GEAR_SHORT[i], MDADHUDPanel.onGear)
        button.internal = i
        -- tooltip 帶單位參數，由 applyLayout 設（本函式結尾會呼叫）
        self.gearButtons[i] = button
    end
    self.cycleButton = makeButton(self, GEAR_SHORT[3], MDADHUDPanel.onCycleGear)
    self.zombieButton = makeButton(self, "", MDADHUDPanel.onZombie)
    self.corpseButton = makeButton(self, "", MDADHUDPanel.onCorpse)
    -- 自動改道藥丸（2026-09-02 使用者：ESC 選項也要出現在 HUD 上）：與減速藥丸同列同款，
    -- 讀寫同一個 ModOptions 選項（ESC／MiniMap 設定三處同源）；無 ModOptions＝不顯示。
    self.autoButton = makeButton(self, "", MDADHUDPanel.onAutoDetour)
    -- 閃避動物藥丸：兩態（關／上次開啟的等級），讀寫同一個 AnimalDodge 選項；無 ModOptions＝不顯示。
    self.animalButton = makeButton(self, "", MDADHUDPanel.onAnimalDodge)
    self.speedButton = makeButton(self, "", MDADHUDPanel.onSpeedPin)
    -- 接續模式藥丸（v7）：點一下開原版選單挑自動／逐點，寫入只在玩家挑了才發生。
    self.contButton = makeButton(self, "", MDADHUDPanel.onContinuation, MDADHUDChainButton)
    self.contButton:setVisible(false)
    self.contButton.updateTooltip = HUD.menuTip
    self.actionButton = makeButton(self, getText("UI_MinidoracatAutoDrive_Start"), MDADHUDPanel.onAction)
    -- 回家鈕（navApiVersion 8）：主鈕左側同列；缺 API 時不顯示也不佔位。
    self.homeButton = makeButton(self, getText("UI_MinidoracatMiniMap_GoHome"), MDADHUDPanel.onHome)
    self.homeButton:setVisible(false)
    self.themeButton = makeButton(self, getText("UI_MinidoracatAutoDrive_HUDStyleButton"), MDADHUDPanel.onTheme)
    self.collapseButton = makeButton(self, getText("UI_MinidoracatAutoDrive_HUDHideButton"), MDADHUDPanel.onCollapse)
    -- 側掛主題的左翼 chevron；其餘主題只有一顆（collapseButton＝右翼／整面板）。
    self.wingButton = makeButton(self, getText("UI_MinidoracatAutoDrive_HUDHideButton"), MDADHUDPanel.onWing)
    self.wingButton:setVisible(false)
    self.voiceButton = makeButton(self, "", MDADHUDPanel.onVoice)
    -- 改道鈕：只在「煞停等待」出現，接在狀態字後（statusW 已為最長狀態字保留寬度）。
    self.detourButton = makeButton(self, getText("UI_MinidoracatAutoDrive_HUDDetourButton"), MDADHUDPanel.onDetour)
    self.detourButton:setVisible(false)
    -- FSD 卡片的位置鈕（1212，點了開位置選單＝MDADFSD.onPos）：只在展開的卡片上出現，其他版面一律藏（applyLayout）。
    self.posButton = makeButton(self, "", MDADHUDPanel.onPos, nil)
    self.posButton:setVisible(false)
    self.posButton.updateTooltip = HUD.menuTip
    self.statusTip = makeButton(self, "", function() end, MDADHUDTipZone)
    self.statusTip:setVisible(false)
    self.capTip = makeButton(self, "", MDADHUDPanel.onSpeedPin, MDADHUDCapZone)
    self.capTip:setVisible(false)
    self.etaTip = makeButton(self, "", function() end, MDADHUDTipZone) -- 預計剩餘欄的滑鼠提示（1005j）
    self.etaTip:setVisible(false)
    self._capChip = false
    if self.pinBox then self.pinBox:setVisible(false) end
    self.volumeSlider = MDADHUDSlider:new(self)
    self.volumeSlider.zoomOwner, self.volumeSlider.drawText = self, HUD.zoomText
    self.zoomOwner, self.drawText = self, HUD.zoomText
    self.volumeSlider:initialise()
    self:addChild(self.volumeSlider)
    self:applyLayout()
end

function MDADHUDPanel:loadCollapsed(playerObj)
    if self._collapseLoaded then return end
    local md = playerObj and playerObj:getModData()
    HUD.prefsLoad(self.playerNum, md)
    self._collapsed = md and md[COLLAPSED_MD_KEY] == true or false
    self._wingL = md and md[WING_L_MD_KEY] == true or false
    self._wingR = md and md[WING_R_MD_KEY] == true or false
    self._collapseLoaded = true
    self:applyLayout()
end

-- 側掛：side 為 "left"／"right"，各自一格 modData。
function MDADHUDPanel:setWing(side, value)
    local folded = value == true
    if side == "left" then self._wingL = folded else self._wingR = folded end
    self._collapseLoaded = true
    local playerObj = getSpecificPlayer(self.playerNum)
    local md = playerObj and playerObj:getModData()
    HUD.prefsLoad(self.playerNum, md)
    if md then md[side == "left" and WING_L_MD_KEY or WING_R_MD_KEY] = folded end
    HUD.prefsSave(self.playerNum, md)
    self:applyLayout()
    self._forceRefresh = true
end

function MDADHUDPanel:setCollapsed(value)
    self._collapsed = value == true
    self._collapseLoaded = true
    local playerObj = getSpecificPlayer(self.playerNum)
    local md = playerObj and playerObj:getModData()
    HUD.prefsLoad(self.playerNum, md)
    if md then md[COLLAPSED_MD_KEY] = self._collapsed end
    HUD.prefsSave(self.playerNum, md)
    self:applyLayout()
    self._forceRefresh = true
end

function MDADHUDPanel:setControlsVisible(gearsOn, cycleOn, policiesOn, actionOn, sliderOn)
    for i = 1, 4 do self.gearButtons[i]:setVisible(gearsOn) end
    self.cycleButton:setVisible(cycleOn)
    self.zombieButton:setVisible(policiesOn)
    self.corpseButton:setVisible(policiesOn)
    self.autoButton:setVisible(policiesOn and modOptions ~= nil)
    self.animalButton:setVisible(policiesOn and modOptions ~= nil)
    self.speedButton:setVisible(policiesOn and modOptions ~= nil)
    -- 接續模式藥丸與策略藥丸同列同進退；沒有 v7 setter／沒有行程時整顆不存在。
    self.contButton:setVisible(policiesOn and self._contAvail == true)
    self.actionButton:setVisible(actionOn)
    self.homeButton:setVisible(actionOn and self._homeAvail == true)
    -- 樣式／語音只在展開態；隱藏鈕永遠在（收合徽章上它就是「展開」）。
    self.themeButton:setVisible(not self._collapsed and modOptions ~= nil)
    self.voiceButton:setVisible(not self._collapsed and modOptions ~= nil)
    self.collapseButton:setVisible(true)
    self.wingButton:setVisible(false) -- 左翼 chevron 只屬側掛主題
    self.volumeSlider:setVisible(sliderOn and modOptions ~= nil)
    self._detourAllowed = not self._collapsed and self._showStatusText
    self.detourButton:setVisible(self._detourAllowed and self._blocked == true)
    self.statusTip:setVisible(false) -- 版面變了；下一輪 refresh 依新位置重放
    self.capTip:setVisible(false)
    self.etaTip:setVisible(false)
    self._capChip = false
    if self.pinBox then self.pinBox:setVisible(false) end
end

-- 兩套版面（上掛 layoutStacked／側掛 layoutWings）共用的量測：字高、間距、
-- 控制鈕高、各鈕最小寬、狀態字最長寬。只在 layout 跑（冷路徑），回一張表；
-- 各版面自己再加邊距／地板。圖示可用時控制鈕與策略藥丸都收成方鈕（寬＝高）。
local function measure(self, scale)
    local tm = getTextManager()
    local m = {}
    -- 側翼縮小字時 fontH＝縮後字高（版面用）；_smallH 留原字高給獨立頂層框（明細、診斷行）
    local smallH = tm:getFontHeight(UIFont.Small)
    self._smallH = smallH
    m.fontH = self._tz and math.floor(smallH * self._tz + 0.5) or smallH
    self._fontH = m.fontH
    m.mediumH = tm:getFontHeight(UIFont.Medium)
    m.pad = maximum(6, scaled(8, scale))
    m.gap = maximum(3, scaled(4, scale))
    m.ctrlH = maximum(m.fontH + 6, scaled(22, scale))
    -- 金屬／玻璃完整版的雙行狀態欄（1212）：第 1 行狀態字用 Medium 縮到 fontH+4 高，寬另量 stateW；
    -- statusTextW（Small）照舊給精簡單行、家族與側翼，它們的門檻不動。
    m.stateZ = (m.fontH + 4) / m.mediumH
    local statusW, stateW = 0, 0
    for i = 1, #STATUS_WIDTH_KEYS do
        local s = getText(STATUS_WIDTH_KEYS[i], 10)
        statusW = maximum(statusW, textWidth(UIFont.Small, s, self._tz))
        stateW = maximum(stateW, textWidth(UIFont.Medium, s, m.stateZ))
    end
    m.statusTextW, m.stateW = statusW, stateW
    m.blockedW = textWidth(UIFont.Small, getText("UI_MinidoracatAutoDrive_HUDStatusBlocked"), self._tz)
    m.blockedStateW = textWidth(UIFont.Medium, getText("UI_MinidoracatAutoDrive_HUDStatusBlocked"), m.stateZ)
    m.detourW = maximum(scaled(40, scale),
        textWidth(UIFont.Small, getText("UI_MinidoracatAutoDrive_HUDDetourButton"), self._tz) + 12)
    m.speedValueW = textWidth(UIFont.Medium, "120")
    m.unitW = textWidth(UIFont.Small, self._unitText, self._tz)
    m.capLabelW = textWidth(UIFont.Small, self._capLabel, self._tz) + 6 -- 立體按鈕左右各 3px 內距
    m.capValueW = textWidth(UIFont.Small, "120", self._tz)
    m.actionW = maximum(scaled(58, scale), maximum(
        textWidth(UIFont.Small, getText("UI_MinidoracatAutoDrive_Start"), self._tz),
        maximum(textWidth(UIFont.Small, getText("UI_MinidoracatAutoDrive_Stop"), self._tz),
            textWidth(UIFont.Small, getText("UI_MinidoracatAutoDrive_HUDCancelPrep"), self._tz))) + 16)
    -- 行程計數欄固定以 "16/16" 保留寬度（addon-api §6.2 首版上限 16 站），站數變動不推幾何。
    -- 行程模式的四個主鈕文案（開始行程／繼續行程／繼續自駕／手動前往）也不得被裁；
    -- 沒有行程時不量這四個行程動作。
    m.tripCounterW = textWidth(UIFont.Small, "16/16", self._tz)
    -- 長句先退成目標名稱；約十二個全形字的預算跟隨遊戲字型。
    m.tripLineW = maximum(scaled(220, scale), m.fontH * 12)
    -- 雙行版面的主鈕一律照「含行程動作」量（actionAllW）：有沒有行程都不推動主鈕位置與大小。
    m.actionAllW = m.actionW
    for _, key in pairs(TRIP_ACTION_KEYS) do
        m.actionAllW = maximum(m.actionAllW, textWidth(UIFont.Small, getText(key), self._tz) + 16)
    end
    if self._hasTrip then m.actionW = m.actionAllW end
    -- 接續藥丸：glyph（三節點）＋短字，寬度自成一格——圖示模式把策略藥丸收成方鈕，
    -- 但這顆一定要帶字，不能跟著收成正方形。沒有 v7 setter 時寬度為 0（完全不佔位）。
    m.nodePx = maximum(2, scaled(3, scale))
    m.nodeGap = maximum(2, scaled(4, scale))
    m.contGlyphW = m.nodePx * 3 + m.nodeGap * 2
    -- contAllW＝這顆在的時候的寬；雙行版面第 2 列一律預留，接續藥丸出現／消失不改面板寬（主鈕不動）。
    m.contAllW = 6 + m.contGlyphW + m.nodeGap + maximum(
        textWidth(UIFont.Small, getText(CONT_AUTO_KEY), self._tz),
        textWidth(UIFont.Small, getText(CONT_STEP_KEY), self._tz)) + 6
    m.contW = self._contAvail and m.contAllW or 0
    m.contGap = m.contW > 0 and (m.contW + m.gap) or 0
    -- 回家鈕：有 house 圖示＝方鈕，沒有＝文字寬；沒有 v8 API 時寬度為 0（完全不佔位）。
    m.homeW = 0
    if self._homeAvail then
        m.homeW = icon("house") and m.ctrlH or maximum(scaled(44, scale),
            textWidth(UIFont.Small, getText("UI_MinidoracatMiniMap_GoHome"), self._tz) + 12)
    end
    m.homeGap = m.homeW > 0 and (m.homeW + m.gap) or 0
    m.gearW = maximum(scaled(34, scale), textWidth(UIFont.Small, "MAX", self._tz) + 12)
    m.gearLabelW = textWidth(UIFont.Small, self._gearLabel, self._tz) + m.gap
    local forcedText = getText("UI_MinidoracatAutoDrive_HUDForcedOff")
    m.policyW = maximum(scaled(70, scale), maximum(
        textWidth(UIFont.Small, getText("UI_MinidoracatAutoDrive_HUDZombie") .. " " .. forcedText, self._tz),
        maximum(textWidth(UIFont.Small, getText("UI_MinidoracatAutoDrive_HUDCorpse") .. " " .. forcedText, self._tz),
            maximum(textWidth(UIFont.Small, getText("UI_MinidoracatAutoDrive_HUDAuto") .. " " .. forcedText, self._tz),
                maximum(textWidth(UIFont.Small, getText("UI_MinidoracatAutoDrive_HUDAnimal") .. " " .. forcedText, self._tz),
                    textWidth(UIFont.Small, getText("UI_MinidoracatAutoDrive_HUDSpeed") .. " " .. forcedText, self._tz))))) + 14)
    m.energyW = textWidth(UIFont.Small, getText("UI_MinidoracatAutoDrive_HUDEnergy", 100, 100), self._tz)
    -- 行車時間欄（0908d）：欄名固定、數值另存一格，兩者分開量測。數值一律以
    -- "00:00:00" 保留最寬字串：跨過一小時、位數變動或 100h+ 都不推動任何幾何，
    -- 秒數每 250ms 變一次也只是重畫同一格。
    m.clockW = textWidth(UIFont.Small, "00:00:00", self._tz)
    m.timeLabelW = textWidth(UIFont.Small, self._timeLabel, self._tz)
    -- 預計剩餘欄（1005i）：欄名與數值分開量；數值以最寬的寫法保留（約 999 分／不到 1 分），估計值跳動不推動幾何。
    m.etaLabelW = textWidth(UIFont.Small, self._etaLabel, self._tz)
    m.etaValueW = maximum(
        textWidth(UIFont.Small, getText("UI_MinidoracatAutoDrive_HUDEtaMinutes", "999"), self._tz),
        textWidth(UIFont.Small, getText("UI_MinidoracatAutoDrive_HUDEtaUnder"), self._tz))
    -- 控制鈕寬：三顆同寬、取最長標題（樣式／隱藏／展開／語音 開／語音 關）
    local voiceLabel = getText("UI_MinidoracatAutoDrive_HUDVoice")
    m.ctrlW = maximum(scaled(44, scale), maximum(
        maximum(textWidth(UIFont.Small, getText("UI_MinidoracatAutoDrive_HUDStyleButton"), self._tz),
            maximum(textWidth(UIFont.Small, getText("UI_MinidoracatAutoDrive_HUDHideButton"), self._tz),
                textWidth(UIFont.Small, getText("UI_MinidoracatAutoDrive_HUDShowButton"), self._tz))),
        maximum(textWidth(UIFont.Small, voiceLabel .. " " .. getText("UI_MinidoracatAutoDrive_HUDOn"), self._tz),
            textWidth(UIFont.Small, voiceLabel .. " " .. getText("UI_MinidoracatAutoDrive_HUDOff"), self._tz))) + 12)
    if iconsOn() then m.ctrlW, m.policyW = m.ctrlH, m.ctrlH end
    m.valueW = textWidth(UIFont.Small, "100", self._tz) + 4
    m.sliderW = maximum(scaled(84, scale), SLIDER_KNOB * 3 + m.valueW)
    m.controlsOn = modOptions ~= nil
    m.policyN = m.controlsOn and 5 or 2 -- 殭屍／屍體＋自動改道／閃避動物／速度明細（無 ModOptions 時不顯示）
    local screenW = getPlayerScreenWidth(self.playerNum)
    m.maxW = type(screenW) == "number" and screenW - 16 or 1904
    return m
end

-- 側掛（2026-09-02 使用者裁定，設計稿 docs/design/hud-mockup-D1-wings-metal.png）：
-- 兩片與可見儀表板同高同材質的側翼貼在儀表板左右緣，儀表板上方的路面完全不遮。
-- 左右各有自己的 chevron、各自存 modData——「只留左翼常駐」是合法組合。
-- 面板是一整片橫跨儀表板的透明元件（中段不畫任何東西）。按下：ISPanel 在
-- moveWithMouse=false 時回 isWantMouseEvents()＝false，未命中子元件回 FALSE
-- （UIElement.java:1123、1132）。放開：ISPanel:onMouseUp 回 nil 時 Java 以
-- consumeMouseEvents（預設 true）吞掉（UIElement.java:1331-1341），而原版鑰匙／車燈等
-- ISImage 在 onMouseUp 才觸發（ISImage.lua:31-35）——讀檔時人在車上，HUD 會排到儀表板
-- 上層（onGameStart 重建晚於原版 setVehicle），側掛就蓋死整排圖示。故下方 onMouseUp 回 false。
-- FSD 卡片選「自訂」位置時，空白處按下開始拖（MDAD_FSD.lua F.dragBegin，回 true 吃掉，不點到世界）；其他主題與固定位置
-- 照舊交給 ISPanel（穿透）。放開只有這次是自己的拖動才回 true，其餘照上面回 false。
function MDADHUDPanel:onMouseDown(x, y)
    if self._fsd and MDADFSD.dragBegin(self) then return true end
    return ISPanel.onMouseDown(self, x, y)
end

-- 晶片上放開時子元件先收到，面板只收到 onMouseUpOutside（UIElement.java:1292-1330）
function MDADHUDPanel:onMouseUpOutside()
    if self._fDrag then MDADFSD.dragEnd(self, nil) end
end

function MDADHUDPanel:onMouseUp()
    if self._fDrag then
        MDADFSD.dragEnd(self, nil)
        return true
    end
    return false
end

function MDADHUDPanel:layoutWings(scale, m)
    local fontH, mediumH, pad, gap, ctrlH = m.fontH, m.mediumH, m.pad, m.gap, m.ctrlH
    local statusW = maximum(m.statusTextW, m.blockedW + gap + m.detourW)
    -- 有行程時狀態欄多留一格計數（側翼是單行版面，行程接在狀態字後面）。
    if self._hasTrip then
        statusW = maximum(statusW + m.tripCounterW + gap, 16 + m.tripLineW + gap)
    end
    local detourW, speedValueW = m.detourW, m.speedValueW
    local speedW = speedValueW + 3 + m.unitW
    local capLabelW = m.capLabelW
    -- 巡航上限／行車時間／預計剩餘三欄同款（欄名上、數值下）：欄寬取兩者較寬者。
    local capW = maximum(capLabelW, m.capValueW)
    local actionW, gearW, gearLabelW, policyW, energyW = m.actionW, m.gearW, m.gearLabelW, m.policyW, m.energyW
    local ctrlW, valueW, sliderW, controlsOn, policyN = m.ctrlW, m.valueW, m.sliderW, m.controlsOn, m.policyN
    local timeW, clockW = maximum(m.timeLabelW, m.clockW), m.clockW
    local etaW = maximum(m.etaLabelW, m.etaValueW)

    local dashW, dashH, dashX, dashY, dashInset = self:dashboardGeometry()
    local wingH = maximum(scaled(56, scale), dashH - dashInset)
    local maxW = m.maxW

    -- 展開／收合各自的寬度；空間不夠時先摺右翼再摺左翼（版面層強制，不動玩家的 modData）
    local leftOpenW = pad * 2 + maximum(16 + statusW + gap + speedW,
        capW + gap + timeW + gap + etaW + gap + ctrlW + gap + m.homeGap + actionW)
    local rightOpenW = pad * 2 + maximum(
        gearLabelW + gearW * 4 + gap * 3,
        maximum(policyW * policyN + gap * policyN + m.contGap + energyW,
            (controlsOn and (ctrlW * 3 + gap * 3 + sliderW) or ctrlW)))
    local leftFoldW = pad * 2 + 16 + speedValueW + gap + clockW + gap + ctrlW
    local rightFoldW = pad * 2 + textWidth(UIFont.Small, "MAX", self._tz) + gap + ctrlW
    -- 側翼的高度是硬約束（與可見儀表板同高），寬度也先被儀表板本體吃掉一大塊。
    -- 右翼三列排不進 wingH 就會把檔位列推到負 Y、底列掉出面板下緣（2026-09-12 以
    -- 中文 4x 字高實測：wingH=103、檔位 y=-19、底列 77+44>103）；左翼被寬度逼著
    -- 摺起則等於整個 HUD 沒有主鈕可按。兩者任一成立就退回上掛金屬版面——那邊的
    -- 精簡單行階梯本來就會逐階讓出次要欄位，主鈕與收合入口一定留著。
    local wingRows = controlsOn and 3 or 2
    -- 三列（列距＝gap）排不進可見儀表高時，側翼的 Small 字縮到剛好排得下的字高（列高＝字高＋6），
    -- 重新量一次再排（1109b 使用者選 A）。最小縮到 16px（遊戲最小的字體大小），再矮的儀表才退回。
    -- 42.21 原版儀表可見 114：33／38px 都縮成 29px。
    if not self._tz and ctrlH * wingRows + gap * (wingRows - 1) > wingH then
        local fitH = math.floor((wingH - gap * (wingRows - 1)) / wingRows) - 6
        if fitH >= 16 and fitH < fontH then
            self._tz = fitH / fontH
            return self:layoutWings(scale, measure(self, scale))
        end
    end
    -- 左右翼各貼儀表一側，兩側空間要各自夠：只比總寬時，1024 寬畫面的左翼被 reposition 夾在螢幕左緣、
    -- 主鈕壓進儀表底下點不到（1212a 實機 mdad-uiux-h2r2-wings）。儀表位置缺時照 reposition 置中算。
    local sl, sw = getPlayerScreenLeft(self.playerNum), getPlayerScreenWidth(self.playerNum)
    if type(sl) ~= "number" then sl = 0 end
    if type(sw) ~= "number" then sw = maxW + 16 end
    local ax = dashX or (sl + math.floor((sw - dashW) / 2))
    local spaceL, spaceR = ax - sl, sl + sw - ax - dashW
    self._wingsFallback = ctrlH * wingRows + gap * (wingRows - 1) > wingH
        or leftOpenW + dashW + rightFoldW > maxW
        or leftOpenW > spaceL or rightFoldW > spaceR
    if self._wingsFallback then
        -- 退回金屬的 Toast 留到 refresh（面板可見時）才跳（1212b O）：createChildren 還沒上車就 applyLayout，不能先鎖死 wingsNoted
        self._style = STYLE_METAL
        self._wingRBlocked, self._wingRNarrow, self._wingLNarrow = false, false, false
        if self._tz then
            self._tz = nil
            m = measure(self, scale)
        end
        return self:layoutStacked(scale, m)
    end
    HUD.wingsNoted[self.playerNum] = nil
    local foldL, foldR = self._wingL == true, self._wingR == true
    local function totalW()
        return (foldL and leftFoldW or leftOpenW) + dashW + (foldR and rightFoldW or rightOpenW)
    end
    if totalW() > maxW or rightOpenW > spaceR then foldR = true end
    if totalW() > maxW then foldL = true end
    -- 寬度強制摺起、玩家偏好卻是展開：箭頭改說明原因、點了不切換，否則按「展開」會把「收起」寫進偏好，
    -- 之後拉寬視窗也不會自動展開（1212b，Codex 審查）。
    self._wingRNarrow = foldR and self._wingR ~= true
    self._wingLNarrow = foldL and self._wingL ~= true
    -- 小地圖壓到展開右翼的範圍（例：原版小地圖在右下角）：右翼收起（版面層強制，不動 modData），
    -- chevron 改說明原因、點了不切換。只有原本會展開的右翼才算被擋：玩家自己收起或寬度不夠而摺起時，
    -- 移開小地圖也不會展開，說明會騙人。量測照樣每次做（miniMapOverWingR 順便記下矩形給 syncMiniMapAvoid）。
    -- 左翼不避：左翼收起就沒有主鈕可按。
    self._wingRBlocked = self:miniMapOverWingR(dashX, dashY, dashW, dashH, rightOpenW + gap, wingH, dashInset)
        and not foldR
    if self._wingRBlocked then foldR = true end
    self._wingLFolded, self._wingRFolded = foldL, foldR
    local leftW = foldL and leftFoldW or leftOpenW
    local rightW = foldR and rightFoldW or rightOpenW
    local rightX = leftW + dashW
    self._wingLeftW, self._wingRightW, self._wingRightX = leftW, rightW, rightX
    self._wingDashX, self._wingDashW = dashX, dashW

    self._effectiveLayout = LAYOUT_FULL
    self._showStatusText = not foldL
    self._headerH = 0
    self._blockX = nil
    self._dividerY = nil
    -- 側翼兩列都只有一行字高，行程一律走「狀態字之後」的單行版。
    self._tripDrawY = nil
    self._tripColor = C.amber
    for i = 1, 4 do self.gearButtons[i]:setVisible(not foldR) end
    self.cycleButton:setVisible(false)
    self.zombieButton:setVisible(not foldR)
    self.corpseButton:setVisible(not foldR)
    self.autoButton:setVisible(not foldR and controlsOn)
    self.animalButton:setVisible(not foldR and controlsOn)
    self.speedButton:setVisible(not foldR and controlsOn)
    self.contButton:setVisible(not foldR and self._contAvail == true)
    self.actionButton:setVisible(not foldL)
    self.homeButton:setVisible(not foldL and self._homeAvail == true)
    self.themeButton:setVisible(not foldR and controlsOn)
    self.voiceButton:setVisible(not foldR and controlsOn)
    self.volumeSlider:setVisible(not foldR and controlsOn)
    self.collapseButton:setVisible(true)
    self.wingButton:setVisible(true)
    self._detourAllowed = not foldL
    self.detourButton:setVisible(self._detourAllowed and self._blocked == true)
    self.statusTip:setVisible(false) -- 版面變了；下一輪 refresh 依新位置重放
    self.capTip:setVisible(false)
    self.etaTip:setVisible(false)
    self._capChip = false
    if self.pinBox then self.pinBox:setVisible(false) end

    -- 左翼：上列狀態＋現速，下列巡航上限／行車時間／預計剩餘三欄＋主鈕（摺起＝狀態燈＋現速＋裸時間＋chevron）
    if foldL then
        self._dotX, self._dotY = pad, math.floor((wingH - 8) / 2)
        self._speedX = pad + 16
        self._speedY = math.floor((wingH - mediumH) / 2)
        self._statusX, self._textY = pad + 16, math.floor((wingH - fontH) / 2)
        self._capX, self._capValueX = nil, nil
        -- 摺起的左翼＝徽章：省掉欄名只留裸時間（同收合徽章）。
        self._timeX, self._etaX = nil, nil
        self._timeValueX, self._timeValueY = pad + 16 + speedValueW + gap, self._textY
        setButtonRect(self.wingButton, leftW - pad - ctrlW,
            math.floor((wingH - ctrlH) / 2), ctrlW, ctrlH)
    else
        local rowH = math.floor((wingH - pad * 2 - gap) / 2)
        if rowH < ctrlH then rowH = ctrlH end
        local topY = math.floor((wingH - rowH * 2 - gap) / 2)
        local bottomY = topY + rowH + gap
        self._dotX, self._dotY = pad, topY + math.floor((rowH - 8) / 2)
        self._statusX = pad + 16
        self._textY = topY + math.floor((rowH - fontH) / 2)
        self._speedX = leftW - pad - speedW
        self._speedY = topY + math.floor((rowH - mediumH) / 2)
        self._capX = pad
        self._capLabelY = bottomY + math.floor((rowH - fontH * 2) / 2)
        self._capValueX, self._capValueY = pad, self._capLabelY + fontH
        self._timeX = pad + capW + gap
        self._timeLabelY = self._capLabelY
        self._timeValueX, self._timeValueY = self._timeX, self._capValueY
        self._etaX = self._timeX + timeW + gap
        self._etaLabelY, self._etaValueX, self._etaValueY = self._capLabelY, self._etaX, self._capValueY
        self._detourY = topY + math.floor((rowH - ctrlH) / 2)
        setButtonRect(self.actionButton, leftW - pad - actionW, bottomY, actionW, rowH)
        -- 回家鈕貼主鈕左側（同列、控制鈕高置中）；左翼 chevron 再往左讓出同一格。
        local homeX = leftW - pad - actionW - m.homeGap
        if m.homeW > 0 then
            setButtonRect(self.homeButton, homeX, bottomY + math.floor((rowH - ctrlH) / 2), m.homeW, ctrlH)
        end
        -- 左翼 chevron：下列巡航值與主鈕之間（改道鈕在上列狀態字後，兩者不撞）
        setButtonRect(self.wingButton, homeX - gap - ctrlW,
            bottomY + math.floor((rowH - ctrlH) / 2), ctrlW, ctrlH)
        self._wingLDividerY = topY + rowH + math.floor(gap / 2)
    end

    -- 右翼：三列（檔位／策略＋電油／樣式・隱藏・語音＋音量），收合＝檔位字＋chevron
    if foldR then
        self._gearBadgeX = rightX + pad
        self._gearBadgeY = math.floor((wingH - fontH) / 2)
        setButtonRect(self.collapseButton, rightX + rightW - pad - ctrlW,
            math.floor((wingH - ctrlH) / 2), ctrlW, ctrlH)
        self._labelX, self._energyX, self._wingRDividerY = nil, nil, nil
    else
        local rows = controlsOn and 3 or 2
        local rowH = ctrlH
        local blockH = rowH * rows + gap * (rows - 1)
        local rowY = math.floor((wingH - blockH) / 2)
        local x = rightX + pad + gearLabelW
        for i = 1, 4 do
            setButtonRect(self.gearButtons[i], x, rowY, gearW, rowH)
            x = x + gearW + gap
        end
        self._labelX = rightX + pad
        self._bottomTextY = rowY + math.floor((rowH - fontH) / 2)
        local row2 = rowY + rowH + gap
        setButtonRect(self.zombieButton, rightX + pad, row2, policyW, rowH)
        setButtonRect(self.corpseButton, rightX + pad + policyW + gap, row2, policyW, rowH)
        setButtonRect(self.autoButton, rightX + pad + (policyW + gap) * 2, row2, policyW, rowH)
        setButtonRect(self.animalButton, rightX + pad + (policyW + gap) * 3, row2, policyW, rowH)
        setButtonRect(self.speedButton, rightX + pad + (policyW + gap) * 4, row2, policyW, rowH)
        if m.contW > 0 then
            self:placeContButton(rightX + pad + (policyW + gap) * (controlsOn and 5 or 2),
                row2, m.contW, rowH, m)
        end
        self._energyX = rightX + rightW - pad - energyW
        self._energyY = row2 + math.floor((rowH - fontH) / 2)
        local row3 = row2 + rowH + gap
        if controlsOn then
            setButtonRect(self.themeButton, rightX + pad, row3, ctrlW, ctrlH)
            setButtonRect(self.voiceButton, rightX + pad + ctrlW + gap, row3, ctrlW, ctrlH)
            setButtonRect(self.collapseButton, rightX + pad + (ctrlW + gap) * 2, row3, ctrlW, ctrlH)
            setButtonRect(self.volumeSlider, rightX + rightW - pad - sliderW, row3, sliderW, ctrlH)
        else
            setButtonRect(self.collapseButton, rightX + rightW - pad - ctrlW, row3, ctrlW, ctrlH)
        end
        self._wingRDividerY = row2 - math.floor(gap / 2) - 1
    end

    self._detourW, self._detourH, self._detourGap = detourW, ctrlH, gap
    self.volumeSlider.valueW = valueW
    self.volumeSlider.valueTextY = math.floor((ctrlH - fontH) / 2)
    -- 左翼摺起＝往左展開（‹）、展開中＝往右收（›）；右翼相反。文字退路沿用隱藏／展開。
    setGlyph(self.wingButton, foldL and "chevron_left" or "chevron_right", getText(foldL
        and "UI_MinidoracatAutoDrive_HUDShowButton"
        or "UI_MinidoracatAutoDrive_HUDHideButton"), scale)
    setGlyph(self.collapseButton, foldR and "chevron_right" or "chevron_left", getText(foldR
        and "UI_MinidoracatAutoDrive_HUDShowButton"
        or "UI_MinidoracatAutoDrive_HUDHideButton"), scale)
    self._unitX = self._speedX + textWidth(UIFont.Medium, self._speedText) + 3
    self:setWidth(leftW + dashW + rightW)
    self:setHeight(wingH)
    self:reposition()
end

-- 儀表板幾何（寬／高／螢幕 x／螢幕 y／頂端透明列數）。貼著 Tesla 儀表時（_tsX，由 syncDashboardBeforeRefresh
-- 同步）用它的矩形、頂端 0 列透明；原版缺席時退 552×120、x／y nil（呼叫端自算置中）。
function MDADHUDPanel:dashboardGeometry()
    if self._tsX then return self._tsW, self._tsH, self._tsX, self._tsY, 0 end
    local dashboard = getPlayerVehicleDashboard(self.playerNum)
    local w, h, x, y = 552, 120, nil, nil
    if dashboard then
        if dashboard.backgroundTex then
            w = dashboard.backgroundTex:getWidth() or w
            h = dashboard.backgroundTex:getHeight() or h
        elseif dashboard.getHeight then h = dashboard:getHeight() or h end
        if dashboard.getWidth then w = dashboard:getWidth() or w end
        if dashboard.getX then x = dashboard:getX() end
        if dashboard.getY then y = dashboard:getY() end
    end
    return w, h, x, y, DASH_VISIBLE_TOP_INSET
end

-- 本玩家的小地圖看得到時回絕對矩形（x, y, w, h），否則 nil（同 MiniMap 的 toastAvoidRect）。
function MDADHUDPanel:miniMapRect()
    local mm = getPlayerMiniMap(self.playerNum)
    if mm == nil or not mm:isReallyVisible() then return nil end
    return mm:getAbsoluteX(), mm:getAbsoluteY(), mm:getWidth(), mm:getHeight()
end

-- 側翼列（y＝可見儀表板頂緣＝dashY＋inset、高 wingH，算法同 reposition）上，小地圖是否壓到展開右翼的
-- 範圍 [dashX＋dashW, dashX＋dashW＋openW]。順便記下這次量到的矩形，給 syncMiniMapAvoid 比對。
function MDADHUDPanel:miniMapOverWingR(dashX, dashY, dashW, dashH, openW, wingH, inset)
    local mx, my, mw, mh = self:miniMapRect()
    self._mmX, self._mmY, self._mmW, self._mmH = mx, my, mw, mh
    if mx == nil then return false end
    local pn = self.playerNum
    local top, height = getPlayerScreenTop(pn), getPlayerScreenHeight(pn)
    if dashX == nil then
        dashX = getPlayerScreenLeft(pn) + math.floor((getPlayerScreenWidth(pn) - dashW) / 2)
    end
    local wy = dashY and (dashY + inset)
        or (top + height - dashH + inset)
    if wy + wingH > top + height then wy = top + height - wingH end
    local x0 = dashX + dashW
    return my < wy + wingH and wy < my + mh and mx < x0 + openW and x0 < mx + mw
end

-- 側掛主題下，小地圖開關、拖動、縮放後即時重排：只比數字欄位（不配置 table），變了才 applyLayout。
function MDADHUDPanel:syncMiniMapAvoid()
    local mx, my, mw, mh = self:miniMapRect()
    if mx ~= self._mmX or my ~= self._mmY or mw ~= self._mmW or mh ~= self._mmH then
        self:applyLayout()
    end
end

function MDADHUDPanel:applyLayout()
    local saved = optionIndex("HUDTheme", STYLE_METAL, STYLE_COUNT)
    self._style = MDADDash and MDADDash.styleIndex(saved) or saved
    self._wingsFallback, self._tz, self._stateY = false, nil, nil -- _stateY：只有雙行狀態欄（layoutStacked）會設
    self._stopLines = nil
    self._layout = optionIndex("HUDLayout", LAYOUT_FULL, 2)
    local scale = optionScale()
    self._imperial = HUD.imperial()
    self._spK = self._imperial and HUD.MPH or 1
    self._speedN = nil
    self._unitText = getText(self._imperial and "UI_MinidoracatAutoDrive_HUDSpeedUnitMph"
        or "UI_MinidoracatAutoDrive_HUDSpeedUnit")
    self._gearShort = self._imperial and HUD.GEAR_MPH or GEAR_SHORT
    for i = 1, 4 do
        local g = self._gearShort
        self.gearButtons[i]:setTitle(g[i])
        self.gearButtons[i].tooltip = i < 4 and getText(GEAR_TOOLTIPS[i], g[i] .. " " .. self._unitText)
            or getText(GEAR_TOOLTIPS[i], g[1], g[2], g[3])
    end
    self._capLabel = getText("UI_MinidoracatAutoDrive_HUDCruiseCap")
    self._timeLabel = getText("UI_MinidoracatAutoDrive_HUDDriveTime")
    self._etaLabel = getText("UI_MinidoracatAutoDrive_HUDEta")
    self._gearLabel = getText("UI_MinidoracatAutoDrive_HUDGear")
    local m = measure(self, scale)
    self:measurePin()
    -- 貼著換掉原版儀表的選配 MOD（Tesla 儀表）：改畫 FSD 卡片（MDAD_FSD.lua），主題不適用。其他車照舊走下面四主題。
    self._fsd = false
    self.capTip.fsd = nil
    self.posButton:setVisible(false) -- 只屬 FSD 卡片（MDADFSD.layout 展開時才打開）
    if self._tsX and MDADFSD then
        if self._dash then MDADDash.leave(self) end
        self._style = STYLE_METAL
        return MDADFSD.layout(self, m) -- 拖動中重排（充電卡、提醒膠囊、行程）不取消：F.reposition 拖動中不拉回
    end
    if self._fDrag then MDADFSD.dragEnd(self, true) end -- 離開 FSD 版面：取消拖動、不存
    -- 充電卡逼 FSD 卡片收成晶片（_fForced，不寫 modData）時下車或換車：回到玩家原本的展開狀態
    if self._fForced then self._collapsed, self._fForced = false, nil end
    -- 新儀表（HUDTheme 5–11）：版面、繪製與原版儀表接管都在 MDAD_Dash.lua；用不了（規格或圖集缺）就退回金屬。
    if MDADDash and MDADDash.wants(self) then return MDADDash.layout(self, m) end
    if self._dash then MDADDash.leave(self) end
    if self._style > STYLE_WINGS then self._style = STYLE_METAL end
    -- 側掛的量測與擺位自成一套（無精簡單行／收合徽章分支），共用上面四個標籤字串；
    -- 儀表板讓出的框放不下側翼時，它自己退回下面這套上掛版面。
    if self._style == STYLE_WINGS then return self:layoutWings(scale, m) end
    return self:layoutStacked(scale, m)
end

-- 上掛三主題只差「四個控制放哪」與底色：
--   金屬＝第 2 列右端一排（電油字、語音、音量拉桿、樣式、收合），主鈕貼第 1 列右緣（1212 拆掉 2×2 方塊）；
--   玻璃＝第 1 列巡航後一排三顆，音量拉桿在第 2 列右端；
--   家族＝頂部標題條（狀態＋現速 ｜ 三顆＋拉桿），本體兩列（巡航＋主鈕／檔位列）。
-- 精簡單行與收合徽章三主題共用；精簡單行不放拉桿（音量走 ESC 選項）。
-- 側掛放不下時也退到這裡（_style 當場降級成金屬，背景／定位／繪製全部一致）。
function MDADHUDPanel:layoutStacked(scale, m)
    local fontH, mediumH, pad, gap, buttonH = m.fontH, m.mediumH, m.pad, m.gap, m.ctrlH
    local style = self._style
    -- 金屬／玻璃完整版的狀態欄固定兩行（1212）：第 1 行狀態字（Medium 縮到 fontH+4）、第 2 行原因／行程／站數晶片。
    -- 家族、精簡單行、收合徽章維持單行，幾何不動。
    local twoLine = style ~= STYLE_FAMILY
    local topH = maximum(mediumH + 4, maximum(buttonH, twoLine and (fontH + 4 + fontH + 2) or (fontH * 2 + 2)))
    -- 狀態欄要容得下「煞停等待 ＋ 改道鈕」（英文 Holding + Reroute 比中文寬）
    local detourW = m.detourW
    local statusW = maximum(maximum(scaled(126, scale), m.statusTextW + pad * 3),
        16 + m.blockedW + gap + detourW + gap + pad)
    -- 有行程時狀態欄整欄加寬一格計數：完整展開放在狀態字下面一行（topH 本來就有
    -- fontH*2+2 的地板，不撐高面板），精簡單行／家族標題條放在狀態字後面。
    if self._hasTrip then
        statusW = maximum(statusW + m.tripCounterW + gap, 16 + m.tripLineW + gap)
    end
    local speedValueW = m.speedValueW
    local speedW = maximum(scaled(62, scale), speedValueW + 3 + m.unitW + gap)
    local capLabelW, timeLabelW = m.capLabelW, m.timeLabelW
    -- 巡航上限／行車時間（與預計剩餘）同款，兩種欄寬都含右側間距：
    --   完整展開＝欄名上／數值下，欄寬取兩者較寬者；精簡單行＝欄名與數值同列相加。
    local capW = maximum(scaled(48, scale), maximum(capLabelW, m.capValueW) + gap)
    local capRowW = maximum(scaled(48, scale), capLabelW + gap + m.capValueW + gap)
    local actionW, gearW, gearLabelW, policyW = m.actionW, m.gearW, m.gearLabelW, m.policyW
    local energyW = m.energyW + gap
    local cycleW = maximum(scaled(44, scale), textWidth(UIFont.Small, "MAX", self._tz) + 14)
    local ctrlW, valueW, sliderW, controlsOn, policyN = m.ctrlW, m.valueW, m.sliderW, m.controlsOn, m.policyN
    -- 極窄分割畫面連狀態文字都省掉時，精簡單行的行車時間欄一併歸零，
    -- 保留巡航上限與必要操作控制。
    local timeW = maximum(timeLabelW, m.clockW) + gap
    local timeRowW = timeLabelW + gap + m.clockW + gap
    -- 預計剩餘欄（1005i）接在行車時間後面、同款兩欄式；精簡單行與行車時間同進退。
    local etaW = maximum(m.etaLabelW, m.etaValueW) + gap
    local etaRowW = m.etaLabelW + gap + m.etaValueW + gap
    local clockW = m.clockW
    local trioW = controlsOn and (ctrlW * 3 + gap * 2) or (ctrlW + gap)
    local maxW = m.maxW
    if maxW < 64 then maxW = 64 end
    local fullBase = scaled(510, scale)
    local compactBase = scaled(482, scale)
    if fullBase > maxW then fullBase = maxW end
    if compactBase > maxW then compactBase = maxW end

    -- 雙行完整版的狀態欄、主鈕與接續藥丸都照「所有狀態」保留寬（行程字在第 2 行逐項退讓），
    -- 行程／接續模式出現或消失都不改面板寬：六種狀態主鈕同位同大。
    local fullStatusW, fullActionW, fullContGap = statusW, actionW, m.contGap
    if twoLine then
        fullStatusW = maximum(maximum(scaled(126, scale), m.stateW + pad * 3),
            maximum(16 + m.blockedStateW + gap + detourW + gap + pad, 16 + m.tripLineW + gap))
        fullActionW, fullContGap = m.actionAllW, m.contAllW + gap
    end
    local bottomContentW = pad * 2 + gearLabelW + gearW * 4 + gap * (4 + policyN)
        + policyW * policyN + fullContGap + energyW
    -- 回家鈕（有 v8 API 才有寬度）永遠貼在主鈕左側，所以跟主鈕一起算進主鈕那一列。
    local topContentW = pad * 2 + fullStatusW + speedW + capW + timeW + etaW + gap + m.homeGap + fullActionW
    if style == STYLE_GLASS then
        topContentW = topContentW + trioW + gap
        bottomContentW = bottomContentW + sliderW + gap
    elseif style == STYLE_METAL then
        -- 第 2 列右端：語音、音量拉桿、樣式、收合（沒有 ModOptions 時只剩收合）
        bottomContentW = bottomContentW + (controlsOn and (ctrlW * 3 + sliderW + gap * 3) or ctrlW)
    else
        -- 家族：標題條＝狀態＋現速＋控制三顆＋拉桿；本體第 1 列＝巡航＋行車時間＋預計剩餘＋主鈕
        topContentW = maximum(pad * 2 + statusW + speedW + gap + trioW + gap + sliderW,
            pad * 2 + capW + timeW + etaW + gap + m.homeGap + actionW)
    end
    local fullContentW = maximum(topContentW, bottomContentW)
    local fullW = maximum(fullBase, fullContentW)
    -- 精簡單行的欄位由次要往主要逐階讓位；每一階只把該欄歸零，其餘算式不變。
    -- 主鈕（開始／停止／取消）與收合入口永不讓位：極窄時它們是唯一保證還在的操作。
    -- 讓掉的東西都另有入口——檔位與接續模式在行程頁、樣式與語音在 ESC 選項、
    -- 回家在 MiniMap 底部按鈕列與地圖右鍵、現速原版儀表板本來就有——所以寧可讓欄位消失，
    -- 也不把控制推出面板。預計剩餘（1005i）是唯一沒有別處入口卻排在第一階的：它是後加的一欄，
    -- 原本排得下的精簡單行一律維持舊樣子，有空位才多一欄。
    local showPolicies, showStatusText, showCap, showTrio, showSpeed, showCycle, showHome =
        true, true, true, true, true, true, true
    local showEta = true
    local function compactContentW()
        return pad * 2 + statusW
            + (showSpeed and speedW or 0)
            + (showCap and capRowW or 0)
            + timeRowW + (showEta and etaRowW or 0)
            + (showCycle and cycleW or 0)
            + (showPolicies and ((policyW + gap) * policyN + m.contGap) or 0)
            + (showTrio and trioW or (ctrlW + gap))
            + (showHome and m.homeGap or 0)
            + actionW + gap * 2
    end

    local effectiveLayout = self._layout
    if effectiveLayout == LAYOUT_FULL and fullW > maxW then
        effectiveLayout = LAYOUT_COMPACT
    end
    local compactW = compactBase
    -- 每次退讓後重量一次；還是塞不下才走下一階。
    local function tooWide()
        compactW = maximum(compactBase, compactContentW())
        return effectiveLayout == LAYOUT_COMPACT and compactW > maxW
    end
    if tooWide() then showEta = false end
    if tooWide() then showPolicies = false end
    if tooWide() then
        -- 極窄分割畫面：保留狀態燈，省掉狀態文字與行車時間欄。
        showStatusText = false
        statusW = scaled(24, scale)
        timeRowW = 0
    end
    if tooWide() then showCap = false end
    if tooWide() then showTrio = false end
    if tooWide() then showSpeed = false end
    if tooWide() then showCycle = false end
    if tooWide() then showHome = false end
    if tooWide() then
        -- 最後防線：字型×viewport 極端到連「狀態燈＋主鈕＋收合」都排不下時，
        -- 主鈕吃掉剩下的寬度（標題由原版 ISButton 自己處理），寧可窄也不出面板。
        compactW = maxW
        local room = compactW - pad * 2 - statusW
            - (showTrio and trioW or (ctrlW + gap)) - gap * 2
        if actionW > room then actionW = room > ctrlW and room or ctrlW end
    end
    self._effectiveLayout = effectiveLayout
    self._showStatusText = showStatusText
    self._headerH = 0
    self._blockX = nil
    self._dividerY = nil
    -- 行程行的預設：無第二行（單行版）；欄寬以最終 statusW 為準（極窄退化時 statusW
    -- 只剩狀態燈，_showStatusText=false 會讓行程行整條讓位給操作控制）。
    self._tripDrawY, self._stateY = nil, nil
    self._tripMaxW = statusW - 16 - gap
    self._tripColor = style == STYLE_FAMILY and C.familyAccent or C.amber
    self._unitY = nil

    local panelW
    local panelH
    local ctrlH = buttonH
    if self._collapsed then
        panelW = maximum(scaled(68, scale),
            pad + 16 + speedValueW + gap + clockW + gap + ctrlW + pad)
        if panelW > maxW then panelW = maxW end
        panelH = maximum(scaled(34, scale), maximum(fontH, ctrlH) + pad * 2)
        self:setControlsVisible(false, false, false, false, false)
        self._dotX = pad
        self._dotY = math.floor((panelH - 8) / 2)
        self._speedX = pad + 16
        self._speedY = math.floor((panelH - mediumH) / 2)
        self._timeX, self._etaX = nil, nil
        self._timeValueX = pad + 16 + speedValueW + gap
        self._timeValueY = math.floor((panelH - fontH) / 2)
        setButtonRect(self.collapseButton, panelW - pad - ctrlW,
            math.floor((panelH - ctrlH) / 2), ctrlW, ctrlH)
    elseif effectiveLayout == LAYOUT_COMPACT then
        panelW = compactW
        panelH = maximum(scaled(44, scale), buttonH + pad * 2)
        self:setControlsVisible(false, showCycle, showPolicies, true, false)
        if not showHome then self.homeButton:setVisible(false) end
        if not showTrio then
            self.themeButton:setVisible(false)
            self.voiceButton:setVisible(false)
        end
        local y = math.floor((panelH - buttonH) / 2)
        local x = pad + statusW + (showSpeed and speedW or 0)
            + (showCap and capRowW or 0) + timeRowW + (showEta and etaRowW or 0)
        if showCycle then
            setButtonRect(self.cycleButton, x, y, cycleW, buttonH)
            x = x + cycleW + gap
        end
        if showPolicies then
            setButtonRect(self.zombieButton, x, y, policyW, buttonH)
            x = x + policyW + gap
            setButtonRect(self.corpseButton, x, y, policyW, buttonH)
            x = x + policyW + gap
            if controlsOn then
                setButtonRect(self.autoButton, x, y, policyW, buttonH)
                x = x + policyW + gap
                setButtonRect(self.animalButton, x, y, policyW, buttonH)
                x = x + policyW + gap
                setButtonRect(self.speedButton, x, y, policyW, buttonH)
                x = x + policyW + gap
            end
            if m.contW > 0 then
                self:placeContButton(x, y, m.contW, buttonH, m)
                x = x + m.contW + gap
            end
        end
        self:placeControlTrio(x, y, ctrlW, ctrlH, gap, controlsOn and showTrio)
        setButtonRect(self.actionButton, panelW - pad - actionW, y, actionW, buttonH)
        if showHome and m.homeW > 0 then
            setButtonRect(self.homeButton, panelW - pad - actionW - m.homeGap, y, m.homeW, buttonH)
        end
        self._dotX = pad
        self._dotY = math.floor((panelH - 8) / 2)
        self._statusX = pad + 16
        self._textY = math.floor((panelH - fontH) / 2)
        if showSpeed then
            self._speedX = pad + statusW
            self._speedY = math.floor((panelH - mediumH) / 2)
        else
            self._speedX = nil
        end
        -- 讓掉的欄位不留殘座標：prerender 直接以 _speedX／_capX 是否存在決定畫不畫。
        if showCap then
            self._capX = pad + statusW + (showSpeed and speedW or 0)
            self._capLabelY = self._textY
            self._capValueX = self._capX + capLabelW + gap
            self._capValueY = self._textY
        else
            self._capX, self._capValueX = nil, nil
        end
        -- 精簡單行：三欄都是同列基線的「欄名＋數值」；極窄退化整欄消失，不留殘座標。
        -- 行車時間與預計剩餘以巡航欄為錨：退讓階梯先讓掉狀態文字＋這兩欄、再讓巡航，
        -- 所以走到這裡時 _capX 一定還在（順序反過來就會拿 nil 去算 x）。
        if showStatusText then
            self._timeX, self._timeLabelY = self._capX + capRowW, self._textY
            self._timeValueX = self._timeX + timeLabelW + gap
            self._timeValueY = self._textY
            if showEta then
                self._etaX, self._etaLabelY = self._timeX + timeRowW, self._textY
                self._etaValueX, self._etaValueY = self._etaX + m.etaLabelW + gap, self._textY
            else
                self._etaX = nil
            end
        else
            self._timeX, self._timeValueX, self._etaX = nil, nil, nil
        end
        self._detourY = math.floor((panelH - ctrlH) / 2)
    else
        panelW = fullW
        local headerH = 0
        if style == STYLE_FAMILY then headerH = ctrlH + gap * 2 end
        -- 只往上展開：面板底邊貼著儀表，所有控制的螢幕座標不變。舊框架沿用狀態提示。
        local extraH = 0
        if twoLine and self._expandedStop then
            local ui = MinidoracatUI and MinidoracatUI.v1
            if ui and ui.API_MAJOR == 1 and type(ui.API_REVISION) == "number" and ui.API_REVISION >= 16
                    and ui.CAPABILITIES and ui.CAPABILITIES.textWrap and ui.Text and type(ui.Text.wrap) == "function" then
                local ok, lines = pcall(ui.Text.wrap, self._expandedStop, panelW - pad * 2 - 16, UIFont.Small)
                if ok and type(lines) == "table" and #lines > 0 then
                    self._stopLines, self._stopY = lines, pad
                    extraH = #lines * fontH + gap
                end
            end
        end
        panelH = maximum(scaled(78, scale) + headerH,
            pad * 2 + headerH + topH + buttonH + gap * 2 + 1) + extraH
        self:setControlsVisible(true, false, true, true, true)
        local topY = pad + headerH + extraH
        local bottomY = panelH - pad - buttonH
        local rightEdge = panelW - pad
        local energyRight = rightEdge
        self._headerH = headerH
        if twoLine then
            -- 第 1 列有餘寬就給狀態欄（現速以右整排右移，主鈕仍貼右緣）
            statusW = fullStatusW + fullW - topContentW
            actionW = fullActionW
        end
        if style == STYLE_METAL then
            local x = panelW - pad - ctrlW
            setButtonRect(self.collapseButton, x, bottomY, ctrlW, ctrlH)
            if controlsOn then
                x = x - gap - ctrlW
                setButtonRect(self.themeButton, x, bottomY, ctrlW, ctrlH)
                x = x - gap - sliderW
                setButtonRect(self.volumeSlider, x, bottomY, sliderW, ctrlH)
                x = x - gap - ctrlW
                setButtonRect(self.voiceButton, x, bottomY, ctrlW, ctrlH)
            end
            energyRight = x
        elseif style == STYLE_GLASS then
            local trioX = pad + statusW + speedW + capW + timeW + etaW + gap
            self:placeControlTrio(trioX, topY + math.floor((topH - ctrlH) / 2),
                ctrlW, ctrlH, gap, controlsOn)
            setButtonRect(self.volumeSlider, panelW - pad - sliderW, bottomY, sliderW, ctrlH)
        else
            local headerY = math.floor((headerH - ctrlH) / 2)
            setButtonRect(self.volumeSlider, panelW - pad - sliderW, headerY, sliderW, ctrlH)
            self:placeControlTrio(panelW - pad - sliderW - gap - trioW, headerY,
                ctrlW, ctrlH, gap, controlsOn)
        end
        setButtonRect(self.actionButton, rightEdge - actionW, topY, actionW, topH)
        if m.homeW > 0 then
            setButtonRect(self.homeButton, rightEdge - actionW - m.homeGap,
                topY + math.floor((topH - ctrlH) / 2), m.homeW, ctrlH)
        end
        local x = pad + gearLabelW
        for i = 1, 4 do
            setButtonRect(self.gearButtons[i], x, bottomY, gearW, buttonH)
            x = x + gearW + gap
        end
        setButtonRect(self.zombieButton, x, bottomY, policyW, buttonH)
        x = x + policyW + gap
        setButtonRect(self.corpseButton, x, bottomY, policyW, buttonH)
        x = x + policyW + gap
        setButtonRect(self.autoButton, x, bottomY, policyW, buttonH)
        if m.controlsOn then x = x + policyW + gap end
        setButtonRect(self.animalButton, x, bottomY, policyW, buttonH)
        if m.controlsOn then x = x + policyW + gap end
        setButtonRect(self.speedButton, x, bottomY, policyW, buttonH)
        if m.controlsOn then x = x + policyW + gap end
        if m.contW > 0 then
            self:placeContButton(x, bottomY, m.contW, buttonH, m)
        end
        if style == STYLE_FAMILY then
            local headerTextY = math.floor((headerH - fontH) / 2)
            self._dotX = pad
            self._dotY = math.floor((headerH - 8) / 2)
            self._statusX = pad + 16
            self._textY = headerTextY
            self._speedX = pad + statusW
            self._speedY = math.floor((headerH - mediumH) / 2)
            self._capX = pad
            self._detourY = math.floor((headerH - ctrlH) / 2)
        else
            -- 雙行狀態欄：第 1 行（fontH+4 高）狀態燈＋縮放的 Medium 狀態字＋改道鈕，第 2 行 Small 的原因／行程／晶片，
            -- 與巡航／行車時間兩欄同基線。
            local line1H = fontH + 4
            self._dotX = pad
            self._dotY = topY + math.floor((line1H - 8) / 2)
            self._statusX = pad + 16
            self._textY = topY
            self._stateY, self._stateZoom = topY, m.stateZ
            self._tripDrawY = topY + line1H
            self._tripMaxW = statusW - 16 - gap
            self._speedX = pad + statusW
            self._speedY = topY + math.floor((topH - mediumH) / 2)
            -- km/h 單位跟的是現速的小字基線，不是狀態字：兩行狀態欄不得把單位拉到上排。
            self._unitY = topY + math.floor((topH - fontH) / 2)
            self._capX = pad + statusW + speedW
            -- 改道鈕只佔第 1 行高，不壓到第 2 行的原因／行程字
            self._detourY = topY
        end
        self._labelX = pad
        self._bottomTextY = bottomY + math.floor((buttonH - fontH) / 2)
        -- 巡航上限／行車時間／預計剩餘：四主題同款，欄名在上、數值在下貼齊欄左緣，三欄並排。
        -- topH 的地板本來就是 fontH*2+2（見上），兩行不會把面板撐高、也不壓到按鈕列。
        self._capLabelY, self._capValueX, self._capValueY = topY, self._capX, topY + fontH
        self._timeX = self._capX + capW
        self._timeLabelY, self._timeValueX, self._timeValueY = topY, self._timeX, topY + fontH
        self._etaX = self._timeX + timeW
        self._etaLabelY, self._etaValueX, self._etaValueY = topY, self._etaX, topY + fontH
        if style == STYLE_GLASS then energyRight = panelW - pad - sliderW - gap end
        self._energyX = energyRight - energyW
        self._dividerY = bottomY - gap - 1
    end
    -- 其餘版面狀態列只有一行，單位與狀態字同基線（原行為）。
    if not self._unitY then self._unitY = self._textY end

    -- 改道鈕幾何：x 隨狀態字寬在 refresh 決定；寬高與控制鈕同檔（雙行狀態欄改成第 1 行高）。
    self._detourW = detourW
    self._detourH = self._stateY and fontH + 4 or ctrlH
    self._detourGap = gap
    self.volumeSlider.valueW = valueW
    self.volumeSlider.valueTextY = math.floor((ctrlH - fontH) / 2)
    -- 上掛主題：收合＝往下（˅）、徽章展開＝往上（˄）
    setGlyph(self.collapseButton, self._collapsed and "chevron_up" or "chevron_down",
        getText(self._collapsed
            and "UI_MinidoracatAutoDrive_HUDShowButton"
            or "UI_MinidoracatAutoDrive_HUDHideButton"), scale)
    -- option/resolution apply 會先於下一次 250ms refresh；同步重算單位 x，
    -- 避免切 layout 後一幀仍沿用舊 speedX。
    if self._speedX then
        self._unitX = self._speedX + textWidth(UIFont.Medium, self._speedText) + 3
    end
    self:setWidth(panelW)
    self:setHeight(panelH)
    self:reposition()
end

-- 巡航上限的滑鼠提示＝降速明細；正常行駛被壓到巡航上限 SLOW_RATIO 以下持續 SLOW_ON_MS，
-- 狀態字改成「彎道減速」等短原因（琥珀），同一份明細也掛在狀態字上。只在 250ms refresh 算字串。
function MDADHUDPanel:refreshSpeedTip(token, cruise, now)
    self._speedTip = nil
    local vmax, sandMax, gearCap, target, reason, curveCap, visCap, factorCap, factorReason
    if type(Drive.speedInfo) == "function" then
        vmax, sandMax, gearCap, target, reason, curveCap, visCap, factorCap, factorReason =
            Drive.speedInfo(self.playerNum, self.vehicle)
        self._targetKmh = target -- FSD 卡片「減速到 N km/h」
    end
    self._speedPin = speedDetails()
    self._pinRows = nil
    local category = nil
    -- 判「被壓低」的基準＝實際上限：巡航上限（沙盒×檔位；30/50/70 檔不含車輛極速）與車輛極速（有伺服器速限時換算成
    -- 實際可達）取小。直路的車道包絡＝車輛極速，Driver 照記 curve-coast；拿巡航上限判，極速低於檔位的車貼著極速跑
    -- 也會被標成「彎道」（2026-10-19 玩家回報：極速 65 的廂型車選 70 檔）。
    local ceiling = cruise
    if type(sandMax) == "number" then
        local driving = type(target) == "number"
        -- 伺服器速限下的真實可達速度：引擎推力在「放大後車速」超過極速起遞減、極速+20 歸零；
        -- 取放大後＝極速+15 反解（本機實測極速 70／速限 70 停在 58–59）。二分只在 refresh 跑。
        local serverL = type(Drive.serverSpeedLimit) == "function" and Drive.serverSpeedLimit() or nil
        local realV = vmax
        if serverL and type(vmax) == "number" and vmax > 0 then
            local k, goal, lo, hi = 120 / serverL - 1, vmax + 15, 0, vmax + 15
            for _ = 1, 20 do
                local mid = (lo + hi) / 2
                if mid * (1 + k * (mid / serverL) ^ 2) < goal then lo = mid else hi = mid end
            end
            realV = math.min(vmax, lo)
        end
        if type(ceiling) == "number" and type(realV) == "number" and realV > 0 and realV < ceiling then
            ceiling = realV
        end
        local atVehicle = false
        if driving then
            category = reason and (SLOW_CATEGORY[reason] or "other") or nil
            -- 沒有任何限速在綁、目標仍低於實際上限：Follower 剖面在前方彎道／終點提前收油
            if not category and type(ceiling) == "number" and target < ceiling - 2 then category = "plan" end
            -- 目標已貼著實際上限：殘留的限速代碼沒在壓速度，不列為主因；上限是車輛極速時主因寫明
            if type(ceiling) == "number" and target >= ceiling * 0.95 then
                category, atVehicle = nil, ceiling ~= cruise
            end
        end
        local spK = self._spK
        local function n(v) return type(v) == "number" and v >= 0 and string.format("%d", math.floor(v * spK + 0.5)) or "--" end
        local why = getText(category and ("UI_MinidoracatAutoDrive_SlowWhy_" .. category)
            or atVehicle and "UI_MinidoracatAutoDrive_SlowWhy_vehicle"
            or (driving and "UI_MinidoracatAutoDrive_SlowWhy_none" or "UI_MinidoracatAutoDrive_SlowWhy_idle"))
        local vehText = n(vmax)
        if realV ~= vmax then vehText = getText("UI_MinidoracatAutoDrive_HUDSpeedVehicleReal", n(vmax), n(realV)) end
        local serverText = serverL and n(serverL) or getText("UI_MinidoracatAutoDrive_HUDSpeedServerNone")
        local unit = " " .. self._unitText
        self._speedTip = getText("UI_MinidoracatAutoDrive_HUDSpeedTip", vehText .. unit, n(sandMax), n(gearCap),
            n(cruise) .. unit, n(target) .. unit, why, n(curveCap), n(visCap), serverText)
            .. "\n" .. getText("UI_MinidoracatAutoDrive_HUDSpeedPinOn")
        if self._speedPin then self:buildPinRows(n, vmax, sandMax, gearCap, cruise, target, why, category, curveCap, visCap,
            vehText, realV, serverL, serverText, factorCap, factorReason, ceiling) end
    end
    local slowed = token == "follow" and category ~= nil and type(ceiling) == "number" and ceiling > 0
        and type(target) == "number"
        and target < ceiling * SLOW_RATIO
    if slowed then
        self._slowClear = nil
        self._slowSince = self._slowSince or now
        if now - self._slowSince >= SLOW_ON_MS then self._slowCategory = category end
    else
        self._slowSince = nil
        if self._slowCategory then
            self._slowClear = self._slowClear or now
            if now - self._slowClear >= SLOW_OFF_MS or token ~= "follow" then
                self._slowCategory, self._slowClear = nil, nil
            end
        end
    end
    if self._slowCategory and token == "follow" then
        self._statusText = getText("UI_MinidoracatAutoDrive_HUDStatusSlow_" .. self._slowCategory)
        self._statusColor = C.amber
    end
    self:refreshDiagLine(token, target, reason)
end

-- 診斷行（1010）：「限速理由短碼 目標/實速 狀態 rev」，例 `curve-coast 18/47 follow 1010a`。理由碼是 Driver 的
-- capReason（telemetry 樣本 `acr` 同值）、狀態是 Drive.hudState 的狀態鍵；不翻譯（截圖回報時與 telemetry 字典對得上）。
-- 字串與寬度只在 250ms refresh 算，prerender 只畫快取。選項關著＝沒有字串、框不出現。
function MDADHUDPanel:refreshDiagLine(token, target, reason)
    if not HUD.diagLine() then
        self._diagText = nil
        return
    end
    local function n(v) return type(v) == "number" and v * 0 == 0 and string.format("%d", math.floor(v + 0.5)) or "--" end
    self._diagText = (reason or "-") .. " " .. n(target) .. "/" .. n(self._kmh) .. " " .. (token or "idle")
        .. " " .. tostring(Drive.REV or "?")
    -- 診斷框與明細框是獨立頂層框，字照原尺寸畫：不跟側翼的縮小字（_tz、_fontH），用原字高 _smallH
    self._diagH = (self._smallH or 16) + 4
    self._diagW = textWidth(UIFont.Small, self._diagText) + 8
end

-- 速度明細（1212）的框寬與單／雙欄：換版面時用最長字串量一次（數值以 "120" 代），執行中不翻欄。
-- 雙欄寬 <= 字高x36（1x 684）且 <= 畫面寬-16 才雙欄；單位只寫在答案卡，數值欄不帶。
HUD.PIN_CATS = { "plan", "curve", "vis", "road", "dodge", "zombie", "animal", "player", "traffic", "return", "tow", "other" }
function MDADHUDPanel:measurePin()
    local P = "UI_MinidoracatAutoDrive_"
    local function tw(text) return textWidth(UIFont.Small, text, nil) end
    local ll = maximum(maximum(tw(getText(P .. "HUDSpeedRowVehicle")),
        tw(getText(P .. "HUDSpeedRowServer"))),
        maximum(tw(getText(P .. "HUDSpeedRowSandbox")),
            tw(getText(P .. "HUDSpeedRowGear"))))
    local lv = maximum(maximum(tw(getText(P .. "HUDSpeedVehicleReal", "120", "96")),
        tw(getText(P .. "HUDSpeedServerNone"))),
        maximum(tw(getText(P .. "HUDSpeedGearMax")), tw("120")))
    local rl = maximum(maximum(tw(getText(P .. "HUDSpeedRowCurve")),
        tw(getText(P .. "HUDSpeedRowVis"))), tw(getText(P .. "HUDSpeedRowFactor")))
    local rv = maximum(tw("120"), tw(getText(P .. "HUDSpeedServerNone")))
    for _, c in ipairs(HUD.PIN_CATS) do
        rv = maximum(rv, tw(getText(P .. "HUDSpeedFactorValue", "120", getText(P .. "HUDStatusSlow_" .. c))))
    end
    local left = maximum(14 + ll + 12 + lv, tw(getText(P .. "HUDSpeedColCaps")))
    local right = maximum(14 + rl + 12 + rv, tw(getText(P .. "HUDSpeedColLive")))
    -- 圖例、答案卡第 1 行與第 2 行三句無類別主因（沒有短句可退，卡片內再縮 4px → pad*2+8=24）都要放得下
    local whyW = tw(getText(P .. "HUDSpeedRowWhy") .. " ") + maximum(tw(getText(P .. "SlowWhy_none")),
        maximum(tw(getText(P .. "SlowWhy_vehicle")), tw(getText(P .. "SlowWhy_idle"))))
    local floor = maximum(tw(getText(P .. "HUDSpeedLegend")), maximum(
        tw(getText(P .. "HUDSpeedRowTarget") .. " 120 / " .. getText(P .. "HUDCruiseCap")
            .. " 120 " .. self._unitText) + 8,
        whyW + 8)) + 16
    local two = maximum(8 + left + 16 + right + 8, floor)
    self._pinTwo = two <= (self._smallH or 16) * 36 and two <= getPlayerScreenWidth(self.playerNum) - 16
    self._pinW = self._pinTwo and two or maximum(8 + maximum(left, right) + 8, floor)
    self._pinColW = left
end

-- 固定顯示的速度明細：答案卡（目前目標／巡航上限＋主因）在上，下面「上限來源」「即時限制」兩段（雙欄或上下）、末行圖例。
-- rows 索引固定：1-4 上限來源、5 巡航上限、6-8 即時限制、9 目前目標、10 主因。
-- 顏色的基準是實際上限 ceiling（巡航上限與車輛極速取小，見 refreshSpeedTip）：
-- 上限類數值高於它＝綠（有餘裕），壓在它以下＝紅（正在減速）；目標到它＝綠、被壓低＝琥珀。顏色之外，末列圖例與
-- 「主因」一列用文字說明，不靠顏色單獨表意。只在 250ms refresh 建表與量寬。
function MDADHUDPanel:buildPinRows(n, vmax, sandMax, gearCap, cruise, target, why, category, curveCap, visCap,
        vehText, realV, serverL, serverText, factorCap, factorReason, ceiling)
    local cr = type(ceiling) == "number" and ceiling or 0
    local function limit(v)
        if type(v) ~= "number" or v < 0 then return C.muted end
        return v < cr - 0.5 and C.slowText or C.green
    end
    local function capOf(v) -- 上限的組成：等於實際上限的那一項就是它在限
        if type(v) ~= "number" or v < 0 then return C.muted end
        return v <= cr + 0.5 and C.amber or C.green
    end
    local rows = {
        { "UI_MinidoracatAutoDrive_HUDSpeedRowVehicle", vehText, capOf(realV) },
        { "UI_MinidoracatAutoDrive_HUDSpeedRowServer", serverText,
            serverL and realV ~= vmax and C.amber or C.green },
        { "UI_MinidoracatAutoDrive_HUDSpeedRowSandbox", n(sandMax), capOf(sandMax) },
        { "UI_MinidoracatAutoDrive_HUDSpeedRowGear", gearCap and n(gearCap)
            or getText("UI_MinidoracatAutoDrive_HUDSpeedGearMax"), gearCap and capOf(gearCap) or C.green },
        { "UI_MinidoracatAutoDrive_HUDCruiseCap", n(cruise), C.text, true },
        { "UI_MinidoracatAutoDrive_HUDSpeedRowCurve", n(curveCap), limit(curveCap) },
        { "UI_MinidoracatAutoDrive_HUDSpeedRowVis", n(visCap), limit(visCap) },
        -- 障礙／殭屍／屍體／來車／拖車等因素的限速值＋類別（沒有＝無）
        { "UI_MinidoracatAutoDrive_HUDSpeedRowFactor", type(factorCap) == "number" and factorCap >= 0
            and getText("UI_MinidoracatAutoDrive_HUDSpeedFactorValue", n(factorCap),
                getText("UI_MinidoracatAutoDrive_HUDStatusSlow_" .. (SLOW_CATEGORY[factorReason] or "other")))
            or getText("UI_MinidoracatAutoDrive_HUDSpeedServerNone"),
            type(factorCap) == "number" and factorCap >= 0 and limit(factorCap) or C.green },
        { "UI_MinidoracatAutoDrive_HUDSpeedRowTarget", n(target), type(target) ~= "number" and C.muted
            or target < cr * 0.95 and C.amber or C.green, true },
        { "UI_MinidoracatAutoDrive_HUDSpeedRowWhy", why, category and C.slowText
            or type(target) == "number" and C.green or C.muted },
    }
    for i = 1, #rows do rows[i][1] = getText(rows[i][1]) end
    self._pinLegend = getText("UI_MinidoracatAutoDrive_HUDSpeedLegend")
    self._pinCaps = getText("UI_MinidoracatAutoDrive_HUDSpeedColCaps")
    self._pinLive = getText("UI_MinidoracatAutoDrive_HUDSpeedColLive")
    local lineH = (self._smallH or 16) + 1
    local pad = 8
    -- 答案卡第 1 行「目前目標 N / 巡航上限 N 單位」；第 2 行「主因 …」，框內放不下改短類別字（全文在巡航上限 tooltip）
    self._pinAnsL = rows[9][1] .. " "
    self._pinAnsVX = textWidth(UIFont.Small, self._pinAnsL, nil)
    self._pinAnsRX = self._pinAnsVX + textWidth(UIFont.Small, rows[9][2], nil)
    self._pinAnsR = " / " .. rows[5][1] .. " " .. rows[5][2] .. " " .. self._unitText
    self._pinWhyX = textWidth(UIFont.Small, rows[10][1] .. " ", nil)
    if category and self._pinWhyX + textWidth(UIFont.Small, why, nil) > self._pinW - pad * 2 - 8 then
        rows[10][2] = getText("UI_MinidoracatAutoDrive_HUDStatusSlow_" .. category)
    end
    self._pinRows, self._pinLineH = rows, lineH
    self._pinH = pad * 2 + lineH * 2 + 8 + 6 + lineH * (self._pinTwo and 5 or 9) + (self._pinTwo and 0 or 3) + 3 + lineH
    -- 預設停靠：對齊巡航上限欄、夾在面板寬內、貼面板上緣外（拖曳過就改用記住的位置；FSD 卡片改放側邊，見 placeSpeedPin）
    local anchor = self._dPinX or ((self._capX or 0) + textWidth(UIFont.Small, self._capLabel or "", self._tz) / 2)
    self._pinX = math.max(0, math.min(self.width - self._pinW, math.floor(anchor - self._pinW / 2)))
    self._pinY = -self._pinH - 4
end

-- 明細框是獨立的頂層元素：畫在 HUD 面板範圍外的東西實機不會出現（離線假 UI 照畫＝假綠，
-- 0925 實機截圖抓到）。位置／可見性只在 refresh 更新，prerender 只畫快取列。
-- 可拖曳（原版 ISPanel moveWithMouse，ISPanel.lua:25-95）；放開時記住位置。
MDADHUDPinBox = ISPanel:derive("MDADHUDPinBox")
function MDADHUDPinBox:prerender() self.owner:drawSpeedPin(self) end
function MDADHUDPinBox:render() end
function MDADHUDPinBox:onMouseUp(x, y)
    local moved = self.moving
    ISPanel.onMouseUp(self, x, y)
    if moved then self.owner:saveSpeedBox(self:getX(), self:getY()) end
end
function MDADHUDPinBox:onMouseUpOutside(x, y)
    local moved = self.moving
    ISPanel.onMouseUpOutside(self, x, y)
    if moved then self.owner:saveSpeedBox(self:getX(), self:getY()) end
end

-- 診斷行框（1010）：同明細框是獨立頂層元素（畫在面板範圍外實機不顯示），貼面板左上緣外側一行；
-- 面板外＝不壓任何 HUD 控制（四個主題同理）。明細框停靠點在它上面再讓一行，兩個框不疊。
MDADHUDDiagBox = ISPanel:derive("MDADHUDDiagBox")
function MDADHUDDiagBox:prerender() self.owner:drawDiagLine(self) end
function MDADHUDDiagBox:render() end

function MDADHUDPanel:placeDiagLine()
    local show = self._diagText ~= nil and self:isVisible()
    self._diagShown = show
    local box = self.diagBox
    if not show then
        if box then box:setVisible(false) end
        return
    end
    if not box then
        box = MDADHUDDiagBox:new(0, 0, 10, 10)
        box.owner = self
        box:initialise()
        box:addToUIManager()
        self.diagBox = box
    end
    local x, y = self:getAbsoluteX(), self:getAbsoluteY() - self._diagH - 2
    -- FSD 卡片在儀表左側（晶片又窄）時，從卡片左緣往右伸會蓋到儀表：改往左讓
    if self._fsd and y + self._diagH > self._tsY and x < self._tsX + self._tsW and self._tsX < x + self._diagW then
        x = math.min(x, self._tsX - 4 - self._diagW)
    end
    box:setX(x)
    box:setY(y)
    box:setWidth(self._diagW)
    box:setHeight(self._diagH)
    box:setVisible(true)
end

function MDADHUDPanel:drawDiagLine(target)
    local text = self._diagText
    if not text then return end
    local pal = self._dash and self._dPal -- 新儀表跟色調（MDAD_Dash.lua D.pinPalette）
    local surface = pal and pal.surface or self._style == STYLE_FAMILY and C.familySurface
        or self._style == STYLE_GLASS and C.glass or C.metalFace
    local tc = pal and pal.text or C.text
    fill(target, 0, 0, self._diagW, self._diagH, surface, "round")
    target:drawText(text, 4, 2, tc.r, tc.g, tc.b, tc.a, UIFont.Small)
end

-- 選項開著、HUD 顯示中（駕駛座、非 ESC）就顯示，自駕停著也看得到；收合不影響（獨立視窗）。
function MDADHUDPanel:placeSpeedPin()
    local show = self._pinRows ~= nil and self._speedPin and self:isVisible()
    local box = self.pinBox
    if not show then
        if box then box:setVisible(false) end
        return
    end
    if not box then
        box = MDADHUDPinBox:new(0, 0, 10, 10)
        box.owner = self
        box.moveWithMouse = true
        box:initialise()
        box:addToUIManager()
        self.pinBox = box
    end
    if not box.moving then
        local playerObj = getSpecificPlayer(self.playerNum)
        local md = playerObj and playerObj:getModData()
        local keys = SPEED_BOX_MD[self._fsd == true]
        local sx, sy = md and md[keys[1]], md and md[keys[2]]
        if type(sx) == "number" and type(sy) == "number" then
            -- 記住的位置夾回畫面內（換解析度／分割畫面後不跑出去）
            local core = getCore and getCore()
            local sw = core and core:getScreenWidth() or sx + self._pinW
            local sh = core and core:getScreenHeight() or sy + self._pinH
            box:setX(math.max(0, math.min(sw - self._pinW, sx)))
            box:setY(math.max(0, math.min(sh - self._pinH, sy)))
        else
            local pn = self.playerNum
            local left, top = getPlayerScreenLeft(pn), getPlayerScreenTop(pn)
            local right, bottom = left + getPlayerScreenWidth(pn), top + getPlayerScreenHeight(pn)
            local px, py = self:getAbsoluteX(), self:getAbsoluteY()
            local x, y = px + self._pinX, py + self._pinY - (self._diagShown and self._diagH + 2 or 0)
            if self._fsd then
                -- FSD 卡片已疊在儀表／充電卡上方，明細再往上疊會蓋到畫面中央的車：改放卡片側邊、底邊對齊，
                -- 右邊放不下放左側，兩側都放不下才退回上方。卡片收成晶片（充電卡開著）時晶片又矮又窄，改貼充電卡。
                local ax, ay, aw, ah = px, py, self.width, self.height
                if self._collapsed and self._ccY then
                    local cy, cx, cw, ch = HUD.chargeCardTop(pn)
                    if cy then ax, ay, aw, ah = cx, cy, cw, ch end
                end
                local sideY = ay + ah - self._pinH
                -- 側邊卡片（FSDCardPos 左／右）緊鄰儀表：明細不得蓋到儀表，那一側就不能用
                local tx, tw, pw = self._tsX, self._tsW, self._pinW
                local overTs = sideY < self._tsY + self._tsH and self._tsY < sideY + self._pinH
                if ax + aw + 4 + pw <= right and not (overTs and ax + aw + 4 < tx + tw and tx < ax + aw + 4 + pw) then
                    x, y = ax + aw + 4, sideY
                elseif ax - 4 - pw >= left and not (overTs and ax - 4 - pw < tx + tw and tx < ax - 4) then
                    x, y = ax - 4 - pw, sideY
                elseif x < tx + tw and tx < x + pw and y + self._pinH > (self._ccY or self._tsY) then
                    -- 兩側都不行、退回卡片上方，卻從窄晶片往右伸進儀表（窄畫面＋左側）：抬到儀表／充電卡上方
                    y = (self._ccY or self._tsY) - self._pinH - 4
                end
            end
            -- 預設位置也夾回這位玩家的畫面（上下分割畫面時上方那個不夠高）；放得下就不動
            box:setX(math.max(left, math.min(right - self._pinW, x)))
            box:setY(math.max(top, math.min(bottom - self._pinH, y)))
        end
    end
    box:setWidth(self._pinW)
    box:setHeight(self._pinH)
    box:setVisible(true)
end

function MDADHUDPanel:drawSpeedPin(target)
    local rows = self._pinRows
    if not rows then return end
    local x, y, w, h, lineH = 0, 0, self._pinW, self._pinH, self._pinLineH
    local pal = self._dash and self._dPal -- 新儀表跟色調（MDAD_Dash.lua D.pinPalette）；值的狀態色不換
    local surface = pal and pal.surface or self._style == STYLE_FAMILY and C.familySurface
        or self._style == STYLE_GLASS and C.glass or C.metalFace
    local edge = pal and pal.edge or self._style == STYLE_FAMILY and C.familyBorder or C.border
    local textC, mutedC = pal and pal.text or C.text, pal and pal.muted or C.muted
    fill(target, x, y, w, h, surface, "round")
    border(target, x, y, w, h, edge, "round")
    -- 答案卡
    local cardH = lineH * 2 + 8
    border(target, 8, 8, w - 16, cardH, edge, "round")
    local t, why = rows[9], rows[10]
    target:drawText(self._pinAnsL, 12, 12, mutedC.r, mutedC.g, mutedC.b, mutedC.a, UIFont.Small)
    target:drawText(t[2], 12 + self._pinAnsVX, 12, t[3].r, t[3].g, t[3].b, t[3].a, UIFont.Small)
    target:drawText(self._pinAnsR, 12 + self._pinAnsRX, 12, textC.r, textC.g, textC.b, textC.a, UIFont.Small)
    target:drawText(why[1], 12, 12 + lineH, mutedC.r, mutedC.g, mutedC.b, mutedC.a, UIFont.Small)
    target:drawText(why[2], 12 + self._pinWhyX, 12 + lineH, why[3].r, why[3].g, why[3].b, why[3].a, UIFont.Small)
    local ty = 8 + cardH + 6
    if self._pinTwo then
        local colW = self._pinColW
        self:drawPinCol(target, 1, 4, 8, 8 + colW, ty, self._pinCaps, textC, mutedC)
        self:drawPinCol(target, 6, 8, 8 + colW + 16, w - 8, ty, self._pinLive, textC, mutedC)
        target:drawRect(8 + colW + 8, ty + 2, 1, lineH * 5 - 4, C.faint.a, C.faint.r, C.faint.g, C.faint.b)
        ty = ty + lineH * 5
    else
        self:drawPinCol(target, 1, 4, 8, w - 8, ty, self._pinCaps, textC, mutedC)
        ty = ty + lineH * 5 + 3
        self:drawPinCol(target, 6, 8, 8, w - 8, ty, self._pinLive, textC, mutedC)
        ty = ty + lineH * 4
    end
    target:drawRect(6, ty + 1, w - 12, 1, C.faint.a, C.faint.r, C.faint.g, C.faint.b)
    target:drawText(self._pinLegend, 8, ty + 3, mutedC.r, mutedC.g, mutedC.b, mutedC.a, UIFont.Small)
end

-- 一段：小標題＋rows[from..to]（左側色條、欄名、右對齊數值）
function MDADHUDPanel:drawPinCol(target, from, to, x, right, ty, head, textC, mutedC)
    local rows, lineH = self._pinRows, self._pinLineH
    target:drawText(head, x, ty, textC.r, textC.g, textC.b, textC.a, UIFont.Small)
    for i = from, to do
        ty = ty + lineH
        local r = rows[i]
        local c = r[3]
        target:drawRect(x, ty + 3, 3, lineH - 6, c.a, c.r, c.g, c.b)
        target:drawText(r[1], x + 8, ty, mutedC.r, mutedC.g, mutedC.b, mutedC.a, UIFont.Small)
        target:drawTextRight(r[2], right, ty, c.r, c.g, c.b, c.a, UIFont.Small)
    end
end

-- 改道鈕接在狀態字後面；塞不進速度欄前就不顯示（極窄分割畫面）。
function MDADHUDPanel:placeDetourButton()
    local show = self._detourAllowed == true and self._blocked == true
    if show then
        local x = self._statusX + (self._stateY and self._stateW
            or textWidth(UIFont.Small, self._statusText, self._tz)) + self._detourGap
        if x + self._detourW + self._detourGap > self._speedX then show = false end
        if show then
            setButtonRect(self.detourButton, x, self._detourY, self._detourW, self._detourH)
        end
    end
    self.detourButton:setVisible(show)
    -- 「卡頓降速」滑過看原因：即時幀時／FPS／實際與設定感知距離＋固定門檻
    -- 雙行狀態欄另把啟動守門的完整原因掛在整個狀態欄（第 2 行可能放不下全文）；熱區不蓋到改道鈕。
    local statusTipText = self._lowFpsTip or self._stopTip or (self._slowCategory and self._speedTip)
        or (self._stateY and self._whyTip) or nil
    local tip = self._detourAllowed == true and statusTipText ~= nil
    if tip then
        if self._stateY then
            setButtonRect(self.statusTip, self._statusX, self._stateY,
                show and (self.detourButton.x - self._detourGap - self._statusX) or self._tripMaxW,
                self._fontH * 2 + 4)
        else
            setButtonRect(self.statusTip, self._statusX, self._textY,
                textWidth(UIFont.Small, self._statusText, self._tz), self._fontH or 16)
        end
        self.statusTip.tooltip = statusTipText
    end
    self.statusTip:setVisible(tip)
    -- 巡航上限（欄名＋數值）整塊滑過看降速明細
    local capTip = self._detourAllowed == true and self._speedTip ~= nil and self._capX ~= nil
    if capTip then
        local x0 = math.min(self._capX, self._capValueX)
        local x1 = math.max(self._capX + textWidth(UIFont.Small, self._capLabel, self._tz),
            self._capValueX + textWidth(UIFont.Small, self._capText, self._tz))
        local y0 = math.min(self._capLabelY, self._capValueY)
        local y1 = math.max(self._capLabelY, self._capValueY) + (self._fontH or 16)
        local padX, padY = 3, 1 -- capLabelW 已多留 CAP_PAD，右側不會壓到下一欄
        local chip = self.capTip
        chip.labelText, chip.valueText = self._capLabel, self._capText
        chip.labelX, chip.labelY = self._capX - x0 + padX, self._capLabelY - y0 + padY
        chip.valueX, chip.valueY = self._capValueX - x0 + padX, self._capValueY - y0 + padY
        chip.valueColor = self._style == STYLE_FAMILY and C.familyAccent or C.amber
        chip.pinned = self._speedPin
        setButtonRect(chip, x0 - padX, y0 - padY, x1 - x0 + padX * 2, y1 - y0 + padY * 2)
        chip.tooltip = self._speedTip
    end
    self.capTip:setVisible(capTip)
    self._capChip = capTip -- 按鈕自己畫欄名／數值，面板略過
    -- 預計剩餘欄（欄名＋數值）整塊滑過看還剩多遠；欄位讓掉（收合、摺左翼、精簡單行放不下）或沒有估計就不放
    local etaTip = self._etaX ~= nil and self._etaTip ~= nil
    if etaTip then
        local x1 = math.max(self._etaX + textWidth(UIFont.Small, self._etaLabel, self._tz),
            self._etaValueX + textWidth(UIFont.Small, self._etaText, self._tz))
        local y0 = math.min(self._etaLabelY, self._etaValueY)
        local y1 = math.max(self._etaLabelY, self._etaValueY) + (self._fontH or 16)
        setButtonRect(self.etaTip, self._etaX, y0, x1 - self._etaX, y1 - y0)
        self.etaTip.tooltip = self._etaTip
    end
    self.etaTip:setVisible(etaTip)
    self:placeDiagLine()
    self:placeSpeedPin()
end

-- 行程快照：只在 phase／revision／目前站 ID 變了才要 table（addon-api §6.4 明說快照是
-- 低頻讀取）。要顯示的字串在這裡一次建好，之後每輪 refresh 與每幀 prerender 都只用快取。
function MDADHUDPanel:readItinerary(api, phase)
    self._tripCounter, self._tripFull, self._tripShort, self._tripTip = nil, nil, nil, nil
    self._tripLabel, self._tripTotal = nil, nil
    self._tripAutoContinue, self._tripSnapRevision = nil, nil
    self._tripRemaining, self._tripStatusKey, self._tripReasonKey = 0, nil, nil
    if not (api and phase) then return end
    local trip = api.getNavItinerary(self.playerNum)
    if type(trip) ~= "table" then return end
    -- 快照 schemaVersion 2：整趟的接續模式＋每站的強制停靠旗標。舊快照沒有
    -- autoContinue＝讀不到布林，接續控制整顆不顯示（見 refreshTrip）。
    if type(trip.autoContinue) == "boolean" then self._tripAutoContinue = trip.autoContinue end
    if type(trip.revision) == "number" then self._tripSnapRevision = trip.revision end
    -- 快照的 trip.reason 是 Core 的固定 enum（manual／cancelled／unavailable／noroad／
    -- failed），不是翻譯鍵。manual／cancelled 是正常停止，不報錯——交給階段文案；
    -- 其餘是「上一次接續被擋下」的紀錄，必須壓過階段字，否則畫面會說「已停靠、可以
    -- 繼續」而玩家按了不動（契約 passiveArrival：gate 不允許就留 waiting，不假出發）。
    local snapReason = trip.reason
    if type(snapReason) == "string" then
        self._tripReasonKey = TRIP_REASON_KEYS[snapReason]
    end
    local stops = trip.stops
    local total = trip.count
    if type(total) ~= "number" then total = type(stops) == "table" and #stops or 0 end
    if total <= 0 then return end
    -- waiting 顯示剛完成的目前站，與「本站已完成」提示一致；按下繼續才切到後站。
    local index = nil
    if phase == "completed" then
        index = total
    elseif type(stops) == "table" then
        local currentId = trip.currentStopId
        local wantCurrent = currentId ~= nil
        for i = 1, total do
            local stop = stops[i]
            if type(stop) == "table" then
                if wantCurrent then
                    if stop.id == currentId then
                        index = i
                        break
                    end
                elseif stop.status == "pending" then
                    index = i
                    break
                end
            end
        end
    end
    if not index then return end
    local stop = type(stops) == "table" and stops[index] or nil
    -- 後續待辦站數（不含目前站）與「接著要去的那一站」分開算：waiting 的
    -- 「已停靠 A、接著去 B」兩個名字不能互換。
    local nextName, nextPause, remaining = nil, false, 0
    if type(stops) == "table" then
        for i = index + 1, total do
            local later = stops[i]
            if type(later) == "table" and later.status == "pending" then
                remaining = remaining + 1
                if not nextName then
                    nextName = stopName(later)
                    nextPause = later.pause == true
                end
            end
        end
    end
    self._tripRemaining = remaining
    local counter = tostring(index) .. "/" .. tostring(total)
    self._tripCounter = counter
    local label = stopName(stop) or counter
    self._tripLabel, self._tripTotal = stopName(stop), total -- FSD 卡片的目的地名稱與站數
    self._tripShort = phase == "waiting" and nextName
        and getText("UI_MinidoracatAutoDrive_HUDTripTargets", label, nextName) or label
    local message
    if phase == "completed" then
        -- 第 1 行已是「行程完成」：第 2 行寫停在哪裡，不再重複「行程已完成」（1212c）；終點沒名字也沒座標才退回
        local endName = stopName(stop)
        message = endName and getText("UI_MinidoracatAutoDrive_FsdArrived", endName)
            or getText("UI_MinidoracatAutoDrive_HUDTripPhaseCompleted")
        self._tripStatusKey = "UI_MinidoracatAutoDrive_HUDStatusTripDone"
    elseif phase == "waiting" then
        -- 人工略過與真正停靠分開；續行 gate 被擋時，本站仍已抵達。
        if type(stop) == "table" and stop.status == "skipped" then
            self._tripStatusKey = "UI_MinidoracatAutoDrive_HUDStatusTripSkipped"
            message = nextName
                and getText("UI_MinidoracatAutoDrive_HUDTripSkipped", label, nextName)
                or getText("UI_MinidoracatAutoDrive_HUDTripSkippedEnd", label)
        else
            self._tripStatusKey = "UI_MinidoracatAutoDrive_HUDStatusTripWaiting"
            message = nextName
                and getText("UI_MinidoracatAutoDrive_HUDTripStopover", label, nextName)
                or getText("UI_MinidoracatAutoDrive_HUDTripStopoverEnd", label)
        end
    elseif phase == "approach" then
        message = getText("UI_MinidoracatAutoDrive_HUDTripWalkTo", label)
    elseif phase == "navigating" then
        message = remaining > 0
            and getText("UI_MinidoracatAutoDrive_HUDTripDriving", label, remaining)
            or getText("UI_MinidoracatAutoDrive_HUDTripDrivingLast", label)
    else
        -- draft／paused：還沒上路
        message = getText("UI_MinidoracatAutoDrive_HUDTripPrep", label)
    end
    -- 自動接續下「這一點仍然強制等你」必須看得到：模式是自動，停靠旗標優先。
    if self._tripAutoContinue == true and phase ~= "completed" then
        local hold = false
        if phase == "waiting" then
            hold = nextPause
        elseif type(stop) == "table" then
            hold = stop.pause == true
        end
        if hold then
            message = message .. " " .. getText("UI_MinidoracatAutoDrive_HUDTripHold")
            self._tripShort = self._tripShort .. " " .. getText("UI_MinidoracatAutoDrive_HUDTripHoldShort")
        end
    end
    self._tripFull = message
    self._tripTip = getText("UI_MinidoracatAutoDrive_HUDTripTip", index, total, label)
        .. "\n" .. message
        .. "\n" .. getText(TRIP_PHASE_KEYS[phase] or TRIP_PHASE_KEYS.navigating)
end

-- 每輪（250ms）只呼叫零配置的 getNavLeg；有行程時它一定回 phase／revision，
-- 無行程／舊主 MOD／壞槽位都回 nil，收起行程資訊並保留單站控制。
function MDADHUDPanel:refreshTrip()
    local api = tripApi()
    local phase, revision, stopId = nil, nil, nil
    if api then
        local _, sid, _, _, legPhase, legRev = api.getNavLeg(self.playerNum)
        phase, revision, stopId = legPhase, legRev, sid
    end
    if phase ~= self._tripPhase or revision ~= self._tripRevision
            or stopId ~= self._tripStopId then
        self._tripPhase, self._tripRevision, self._tripStopId = phase, revision, stopId
        self:readItinerary(api, phase)
    end
    local hasTrip = phase ~= nil
    -- 接續控制存在的三個條件：v7、setter、快照真的給了 autoContinue 布林。
    local contAvail = hasTrip and continuationApi() ~= nil
        and type(self._tripAutoContinue) == "boolean"
    if hasTrip ~= self._hasTrip or contAvail ~= self._contAvail then
        -- 兩者都會改主鈕文案寬、狀態欄寬與藥丸列寬：只在出現／消失時重算版面（冷路徑）。
        self._hasTrip, self._contAvail = hasTrip, contAvail
        self:applyLayout()
    end
end

-- 回家鈕：能力有無只在變動時重算版面（冷路徑）；家座標每輪（250ms）讀一次純讀取的
-- getNavHome，prerender 不碰。tooltip 只在「有沒有家／名稱」變了才重建。
function MDADHUDPanel:refreshHome()
    local api = homeApi()
    if (api ~= nil) ~= self._homeAvail then
        self._homeAvail = api ~= nil
        self._homeLabel = nil
        self.homeButton.tooltip = nil
        self:applyLayout()
    end
    if not api then return end
    local x, _, label = api.getNavHome(self.playerNum)
    self._homeSet = type(x) == "number"
    label = self._homeSet and (type(label) == "string" and label or "") or nil
    if self.homeButton.tooltip and label == self._homeLabel then return end
    self._homeLabel = label
    self.homeButton.tooltip = getText("UI_MinidoracatMiniMap_BtnGoHome") .. "\n"
        .. (label or getText("UI_MinidoracatMiniMap_HomeNotSet"))
end

-- 主鈕被 Driver 拒絕時的短期原因；過期就交還給 hudStartReason，不永久蓋掉安全狀態。
function MDADHUDPanel:tripNotice(now)
    local key = self._tripNoticeKey
    if not key then return nil end
    if now >= self._tripNoticeMs then
        self._tripNoticeKey = nil
        return nil
    end
    return key
end

function MDADHUDPanel:setTripNotice(key, now)
    self._tripNoticeKey = type(key) == "string" and key or nil
    self._tripNoticeMs = now + TRIP_NOTICE_MS
end

-- 狀態下的行程文字先顯示完整句，再退成目標名稱，極窄時才用 N/M。
-- 完整內容永遠保留在主鈕 tooltip，不裁斷字串。
function MDADHUDPanel:placeTripText()
    self._tripText, self._whyText, self._chipX = nil, nil, nil
    local full = self._tripFull
    if self._collapsed or not self._showStatusText then return end
    if self._stateY then return self:placeStatusLine2(full) end
    if not full then return end
    local x = self._statusX + textWidth(UIFont.Small, self._statusText, self._tz) + self._detourGap
    if self.detourButton:isVisible() then
        x = self.detourButton.x + self.detourButton.width + self._detourGap
    end
    local avail = self._speedX - self._detourGap - x
    self._tripTextY = self._textY
    if avail <= 0 then return end
    local text = full
    if textWidth(UIFont.Small, text, self._tz) > avail then
        text = self._tripShort
        if not text or textWidth(UIFont.Small, text, self._tz) > avail then
            text = self._tripCounter
            if not text or textWidth(UIFont.Small, text, self._tz) > avail then return end
        end
    end
    self._tripText, self._tripTextX = text, x
end

-- 雙行狀態欄第 2 行（1212）：原因 → 行程字 → 「N/M」加框晶片，由左往右排在狀態欄寬內。放不下時逐項退讓：
-- 原因全文 → 短句（被迫停止＝「N 分鐘前停止」）→ 不顯示；行程全句 → 目標名稱 → 不顯示；晶片最後讓。
-- 被迫停止退成時間時，refresh 另把完整原因展開在面板頂端。prerender 只畫快取。
function MDADHUDPanel:placeStatusLine2(full)
    local gap, z = self._detourGap, self._tz
    local x, right = self._statusX, self._statusX + self._tripMaxW
    -- 1212b Q：同 FSD 卡片，總站數 > 1 才顯示「N/M」站數晶片
    local counter = self._tripTotal and self._tripTotal > 1 and self._tripCounter or nil
    local chipW = counter and textWidth(UIFont.Small, counter, z) + 8 or 0
    -- 1212b I：實際排版每段文字後前進 gap * 2，判斷空間須扣掉相同間隔，否則臨界寬度晶片消失
    local chipRoom = chipW > 0 and chipW + gap * 2 or 0
    self._tripTextY = self._tripDrawY
    local why = self._whyFull
    if why and textWidth(UIFont.Small, why, z) > right - x - chipRoom then
        why = self._whyShort
        if why and textWidth(UIFont.Small, why, z) > right - x - chipRoom then why = nil end
    end
    if why then
        self._whyText, self._whyX = why, x
        x = x + textWidth(UIFont.Small, why, z) + gap * 2
    end
    if full then
        local text = full
        if textWidth(UIFont.Small, text, z) > right - x - chipRoom then
            text = self._tripShort
            if text and textWidth(UIFont.Small, text, z) > right - x - chipRoom then text = nil end
        end
        if text then
            self._tripText, self._tripTextX = text, x
            x = x + textWidth(UIFont.Small, text, z) + gap * 2
        end
    end
    if counter and x + chipW <= right then self._chipX, self._chipW = x, chipW end
end

function MDADHUDPanel:drawTripText()
    local text = self._tripText
    if not text then return end
    local color = self._tripColor
    self:drawText(text, self._tripTextX, self._tripTextY,
        color.r, color.g, color.b, color.a, UIFont.Small)
end

-- 接續藥丸的內部幾何（glyph 與短字各自的 x／y）只在版面層算一次；render 只讀欄位。
function MDADHUDPanel:placeContButton(x, y, w, h, m)
    local button = self.contButton
    setButtonRect(button, x, y, w, h)
    button.nodePx, button.nodeGap = m.nodePx, m.nodeGap
    button.glyphX = 6
    button.valueX = 6 + m.contGlyphW + m.nodeGap
    button.valueY = math.floor((h - m.fontH) / 2)
end

-- 一排三顆（樣式／隱藏／語音）；PZAPI 缺席時只剩隱藏鈕（樣式與語音都靠 option）。
function MDADHUDPanel:placeControlTrio(x, y, w, h, gap, controlsOn)
    if controlsOn then
        setButtonRect(self.themeButton, x, y, w, h)
        x = x + w + gap
    end
    setButtonRect(self.collapseButton, x, y, w, h)
    x = x + w + gap
    if controlsOn then setButtonRect(self.voiceButton, x, y, w, h) end
end

-- _selfShown：最後一次是 HUD 自己打開的。新儀表模式下原版儀表本來就藏著，外部直接 setVisible(false)
-- （ISUIHandler.setVisibleAllUI(false) 只逐一藏、不改 allUIVisible）沒有別的訊號，refresh 靠它不自己打開。
function MDADHUDPanel:setHudVisible(visible)
    self._selfShown = visible
    self:setVisible(visible)
    if not visible and self._fDrag then MDADFSD.dragEnd(self, true) end
    if not visible and self.pinBox then self.pinBox:setVisible(false) end
    if not visible and self.diagBox then self.diagBox:setVisible(false) end
end

-- ESC 開啟時的唯一收斂動作；update 與 prerender 兩條 tick 路徑共用，
-- 回傳 true 代表本幀已隱藏、呼叫端直接 return。
function MDADHUDPanel:hideIfEscapeMenu()
    if not escapeMenuVisible() then return false end
    self:setHudVisible(false)
    self._forceRefresh = true
    return true
end

-- dashboard 的 UIManager membership／identity 不屬於 250ms 車況資料；
-- 每個 UI tick（約 100ms）先收斂，手把 inventory 或 split-screen 重建不殘影。
-- Tesla 儀表顯示中（原版此時隱藏）就貼它：矩形數字有變（上下車、提醒膠囊長高、解析度）或 FSD 卡片下面的
-- 充電卡開關／移動（_ccY）才重排；_tsX 兼作「目前貼 Tesla」的旗標，離開時連 identity 一起清，回到原版儀表一定重排。
function MDADHUDPanel:syncDashboardBeforeRefresh()
    local tx, ty, tw, th = HUD.teslaRect(self.playerNum)
    if tx then
        local cy = MDADFSD and HUD.chargeCardTop(self.playerNum) or nil
        if tx ~= self._tsX or ty ~= self._tsY or tw ~= self._tsW or th ~= self._tsH or cy ~= self._ccY then
            self._tsX, self._tsY, self._tsW, self._tsH, self._ccY = tx, ty, tw, th, cy
            self:applyLayout()
            self._forceRefresh = true
        end
        return true
    end
    -- Tesla 儀表不在了（多半是下車）：當場離開 FSD 版面、回到玩家的主題。等到原版儀表重新在場才重排的話，
    -- 走一段再上一般車時 _dash 還是舊的，上車事件就藏不了原版儀表（原版 addToUIManager 要下一幀才生效）
    if self._tsX then
        self._tsX, self._dashboard, self._ccY = nil, nil, nil
        self:applyLayout()
    end
    if MDADDash then MDADDash.sync(self) end
    local dashboard = getPlayerVehicleDashboard(self.playerNum)
    if not dashboardVisible(dashboard) then
        self:setHudVisible(false)
        self._forceRefresh = true
        return false
    end
    if self._dashboard ~= dashboard then
        self._dashboard = dashboard
        self:applyLayout()
        self._forceRefresh = true
    end
    return true
end

function MDADHUDPanel:dashboardAttachedAndVisible()
    if self._tsX then return HUD.teslaRect(self.playerNum) ~= nil end
    local dashboard = getPlayerVehicleDashboard(self.playerNum)
    return dashboardVisible(dashboard) and self._dashboard == dashboard
end

function MDADHUDPanel:reposition()
    if self._fsd then return MDADFSD.reposition(self) end
    local playerNum = self.playerNum
    local left = getPlayerScreenLeft(playerNum)
    local top = getPlayerScreenTop(playerNum)
    local width = getPlayerScreenWidth(playerNum)
    local height = getPlayerScreenHeight(playerNum)
    self._dashboard = getPlayerVehicleDashboard(playerNum)
    if self._dash then return MDADDash.reposition(self) end
    local _, dashboardH, _, dashboardY, inset = self:dashboardGeometry()
    -- 側掛：左翼右緣貼儀表板左緣、右翼左緣貼右緣，高度與可見儀表板同高。
    if self._style == STYLE_WINGS then
        local dashX = self._wingDashX
        if dashX == nil then dashX = left + math.floor((width - (self._wingDashW or 552)) / 2) end
        local wx = dashX - (self._wingLeftW or 0)
        if wx < left then wx = left end
        local wy = dashboardY and (dashboardY + inset)
            or (top + height - dashboardH + inset)
        if wy + self.height > top + height then wy = top + height - self.height end
        self:setX(wx)
        self:setY(wy)
        return
    end
    local x = left + math.floor((width - self.width) / 2)
    -- 原版 element row 0-6 是透明斜角（inset＝7）；HUD 向下 overlap inset，底邊正好碰到第一列
    -- 可見 dashboard 像素，而不是只貼到看不見的 element 邊界。Tesla 儀表頂邊不透明，inset＝0。
    local y = dashboardY and (dashboardY - self.height + inset)
        or (top + height - dashboardH - self.height)
    if y < top + 4 then y = top + 4 end
    self:setX(x)
    self:setY(y)
end

function MDADHUDPanel:refresh(now)
    self._nextMs = now + REFRESH_MS
    self._forceRefresh = false
    local playerObj = getSpecificPlayer(self.playerNum)
    local vehicle = visibleVehicle(playerObj)
    -- 沒有自駕 session（停止／手動接手後）但仍在導航：地面照畫導航路線（MDADOverlay.updatePassive）
    local passive = type(MDADOverlay) == "table" and type(MDADOverlay.updatePassive) == "function"
        and not Drive.isActive(self.playerNum)
    if passive then MDADOverlay.updatePassive(self.playerNum, playerObj, vehicle) end
    -- 新儀表：沒裝自駕模組的車也換掉原版儀表（只用收合版面、展開鈕停用；MDAD_Dash.lua D.bareVehicle）
    local bare = nil
    if not vehicle and self._dash then
        vehicle = MDADDash.bareVehicle(self, playerObj)
        bare = vehicle ~= nil or nil
    end
    if bare ~= self._dBare then
        self._dBare = bare
        self:applyLayout()
    end
    if not vehicle then
        self.vehicle = nil
        self:setHudVisible(false)
        -- 下車、換到乘客座：樣式選擇視窗等同取消
        if MDADDashPicker then MDADDashPicker.close(self.playerNum) end
        return
    end
    self:loadCollapsed(playerObj)
    self.vehicle = vehicle
    if not (self._tsX or dashboardVisible(getPlayerVehicleDashboard(self.playerNum)))
        or escapeMenuVisible()
        or (ISUIHandler and ISUIHandler.allUIVisible == false) then
        self:setHudVisible(false)
        self._forceRefresh = true
        return
    end
    -- 新儀表：自己打開過、現在卻不可見＝別人藏的（見 setHudVisible），等它設回可見
    if self._dash and self._selfShown and not self:isVisible() then return end
    self:setHudVisible(true)
    if self._wingsFallback and not HUD.wingsNoted[self.playerNum] then
        HUD.wingsNoted[self.playerNum] = true
        if MDADDiagnostics and MDADDiagnostics.toast then
            MDADDiagnostics.toast(getText("UI_MinidoracatAutoDrive_HUDWingsFallbackToast"))
        end
    end
    if self._style == STYLE_WINGS then self:syncMiniMapAvoid() end
    self:reposition()

    local token, gear, cap, zombieOn, corpseOn, resumeIn, elapsed, reason =
        Drive.hudState(self.playerNum)
    self._active = token ~= nil
    -- 行程狀態每輪讀一次（零配置 getNavLeg）；快照與版面只在真的變了才動。
    self:refreshTrip()
    self:refreshHome()
    -- 政策三態（藥丸鎖不鎖）與 session 無關，兩種狀態都要讀。啟用中「此刻要不要
    -- 減速」以 hudState 的 session 快取為準，停用態才顯示政策×偏好的合成值。
    local policyZombieOn, policyCorpseOn
    policyZombieOn, self._zombiePolicy = effectivePolicy(
        "ZombieAreaSlowdown", self.playerNum, "zombie")
    policyCorpseOn, self._corpsePolicy = effectivePolicy(
        "CorpseSlowdown", self.playerNum, "corpse")
    self._stopTip = nil
    local stopAgoMs, stopSentence
    if self._active then
        -- 讓位中已放手＝倒數（2026-09-06 回饋「不知道放開會變回自動駕駛」）；按著＝「手動操作中」。
        if reason then
            self._statusText = getText(REASON_KEYS[reason] or "UI_MinidoracatAutoDrive_HUDStatusNotReady")
        elseif token == "yield" and resumeIn then
            self._statusText = getText("UI_MinidoracatAutoDrive_HUDStatusYieldResume", resumeIn)
        elseif token == "rehitchwait" then
            self._statusText = getText(STATUS_KEYS.rehitchwait, resumeIn or 1)
        else
            self._statusText = getText(STATUS_KEYS[token] or STATUS_KEYS.follow)
        end
    else
        -- 玩家剛按下主鈕被拒的原因優先顯示（有時效）；接著是被迫停止的原因（Drive.hudStopReason：持續到下一趟真的
        -- 開始、只在停下的那台車），之後才回到常態啟動守門；快照自己帶的原因（例如 gate 不允許而留在 waiting）再接在
        -- 後面。階段字（已停靠／已略過／行程完成）只有在完全沒有原因時才出場，不會蓋掉任何守門。
        local startReason = Drive.hudStartReason(self.playerNum)
        -- 主鈕綠＝現在按得下去（啟動守門沒擋、行程不是已完成、waiting 有剩餘站；1212b F）；被迫停止後可以重開時也是綠
        self._canStart = startReason == nil and self._tripPhase ~= "completed"
            and not (self._tripPhase == "waiting" and (self._tripRemaining or 0) <= 0)
        reason = self:tripNotice(now)
        if not reason then reason, stopAgoMs = Drive.hudStopReason(self.playerNum, vehicle) end
        if stopAgoMs then
            local mins = math.floor(stopAgoMs / 60000)
            local ago = mins < 1 and getText("UI_MinidoracatAutoDrive_HUDStopJustNow")
                or getText("UI_MinidoracatAutoDrive_HUDStopAgo", string.format("%d", mins))
            self._statusText = getText(HUD.STOP_KEYS[reason] or "UI_MinidoracatAutoDrive_HUDStatusStop_other")
            stopSentence = getText(reason)
            self._stopTip = stopSentence .. "\n" .. ago
            self._whyFull, self._whyShort = stopSentence .. " " .. ago, ago
        else
            reason = reason or startReason or self._tripReasonKey
            -- M1（1212）：行程已完成時「行程狀態無法自動駕駛」不是原因（完成本來就沒有下一站），改顯示行程完成
            if reason == "UI_MinidoracatAutoDrive_TripState" and self._tripPhase == "completed" then reason = nil end
            self._statusText = getText(REASON_KEYS[reason]
                or (reason and "UI_MinidoracatAutoDrive_HUDStatusNotReady"
                    or self._tripStatusKey
                    or "UI_MinidoracatAutoDrive_HUDStatusReady"))
        end
        gear = Drive.getGear(self.playerNum)
        cap = Drive.effectiveCap(self.playerNum, vehicle)
        zombieOn = policyZombieOn
        corpseOn = policyCorpseOn
    end
    self._reason = reason
    self._gear = gear or Drive.getGear(self.playerNum)
    self._zombieOn = zombieOn == true
    self._corpseOn = corpseOn == true
    self._statusColor = statusColor(token, reason)
    -- 雙行狀態欄（1212）的語意：第 1 行 _stateText（減速類別取代前的狀態字）；第 2 行 _whyFull／_whyShort（原因），
    -- 尚無路線＝灰點＋短提示、行程完成＝綠點；其他原因（啟動守門、被迫停止）狀態字紅。
    -- 1212b G：RouteNotReady 只在 Drive.routeState 為 notarget（或測試未設時）才算「還沒設目的地」；
    -- building／extracting／idle 顯示準備路線（藍點），noroad／failed 等保持紅字與找不到路，不另請求路線。
    local routePending = not self._active and not stopAgoMs and reason == "UI_MinidoracatAutoDrive_RouteNotReady"
    local routeState = routePending and type(Drive.routeState) == "table" and Drive.routeState[self.playerNum] or nil
    local routeBuilding = routePending and (routeState == "building" or routeState == "extracting" or routeState == "idle")
    self._noRoute = routePending and (routeState == nil or routeState == "notarget")
    if routeBuilding then
        self._statusText = getText("UI_MinidoracatAutoDrive_HUDStatusBuild")
    end
    self._stateText, self._stateColor, self._whyColor = self._statusText, reason and C.red or C.text, C.text
    self._whyTip = nil
    if self._noRoute then
        self._statusColor, self._stateColor = C.muted, C.text
        self._whyFull, self._whyShort = getText("UI_MinidoracatAutoDrive_HUDHintNoRoute"), nil
        self._whyTip = getText(reason)
    elseif routeBuilding then
        self._statusColor, self._stateColor = C.blue, C.text
        self._whyFull, self._whyShort = nil, nil
    elseif routePending then
        self._statusColor, self._stateColor = C.red, C.red
        self._whyFull, self._whyShort = getText("UI_MinidoracatAutoDrive_SummonCode_NO_ROUTE"), nil
        self._whyTip = self._whyFull
    elseif reason and not stopAgoMs then
        self._whyFull, self._whyShort = getText(reason), nil
        self._whyTip = self._whyFull
        -- 車還在滑（玩家剛按停止）只是等它停穩，不是錯誤：灰點、白字，同主鈕的中性色（1212d）
        if reason == "UI_MinidoracatAutoDrive_TripNotStopped" then
            self._statusColor, self._stateColor = C.muted, C.text
        end
    elseif not stopAgoMs then
        self._whyFull, self._whyShort = nil, nil
        if not self._active and self._tripPhase == "completed" then self._statusColor = C.green end
    end
    if self._active then self._canStart = nil end
    self._kmh = vehicle:getCurrentSpeedKmHour() -- 診斷行要帶號實速（倒車為負），現速欄取絕對值
    -- 貼上限只在自駕中：手動駕駛時現速照實顯示
    self._speedN = HUD.speedShown(self._kmh * self._spK, self._imperial and self._speedN or nil,
        self._imperial and self._active and cap and cap * self._spK or nil)
    self._speedText = tostring(self._speedN)
    -- 極窄精簡單行會把現速欄整欄讓給主鈕；沒有座標就沒有單位要對齊。
    if self._speedX then
        self._unitX = self._speedX + textWidth(UIFont.Medium, self._speedText) + 3
    end
    self._capText = cap and tostring(roundPositive(cap * self._spK)) or "--"
    local battery = clampPercent(vehicle:getBatteryCharge(), 100)
    local fuel = clampPercent(vehicle:getRemainingFuelPercentage(), 1)
    self._energyText = getText("UI_MinidoracatAutoDrive_HUDEnergy", battery, fuel)
    -- 只格式化數值；欄名是版面層的固定標籤，停用後照樣是「行車時間」、值停在最後一趟。
    -- 無紀錄與無效值共用缺值顯示。
    self._clockText = clockText(elapsed) or "--:--"
    -- 預計剩餘（1005i）：只在自駕中有估計；HUD.etaText 帶上一輪顯示的分鐘數做遲滯；滑鼠提示是沿路線還剩多遠（1005j）。
    -- 第 3／4 值＝這筆 ETA 樣本所屬目標與 Driver 目前目標（1212b D，供 E 款航線進度條比對）。
    local etaSec, etaDist, etaSampleGoal, etaCurGoal = nil, nil, nil, nil
    if self._active then etaSec, etaDist, etaSampleGoal, etaCurGoal = Drive.etaSeconds(self.playerNum) end
    local etaText, etaMin = HUD.etaText(etaSec, self._etaMin)
    self._etaText, self._etaMin, self._etaDist = etaText or "--", etaMin, etaDist
    self._etaSampleGoal, self._etaCurGoal = etaSampleGoal, etaCurGoal
    self._etaTip = etaText and HUD.etaTipText(etaDist, self._imperial) or nil
    self._blocked = token == "blocked"
    self:refreshSpeedTip(token, cap, now)
    -- 雙行：減速類別不蓋第 1 行，改當第 2 行的原因（琥珀）
    if self._slowCategory and token == "follow" then
        self._whyFull, self._whyShort, self._whyColor = self._statusText, nil, C.amber
    end
    self._stateW = self._stateY and textWidth(UIFont.Medium, self._stateText, self._stateZoom) or 0
    self._lowFpsTip = nil
    if token == "lowfps" and type(Drive.lowFpsInfo) == "function" then
        local fe, eff, req, limit = Drive.lowFpsInfo(self.playerNum)
        if fe then
            self._lowFpsTip = getText("UI_MinidoracatAutoDrive_HUDLowFpsTip",
                string.format("%d", math.floor(fe + 0.5)), string.format("%d", math.floor(1000 / fe + 0.5)),
                string.format("%d", math.floor(eff)), string.format("%d", math.floor(req)),
                string.format("%d", limit), string.format("%d", math.floor(1000 / limit)))
        end
    end
    -- 準備期（備路線／剖面）語意是「取消」而不是「停止行駛」。
    self._prep = token == "build"
    self:placeDetourButton()
    self:placeTripText()
    local expanded = self._stateY and self._whyText ~= self._whyFull and stopSentence or nil
    if expanded ~= self._expandedStop then
        self._expandedStop = expanded
        if self._stateY then
            -- 只改高度，保留英制車速的遲滯基準，依新基線重放提示熱區與行程。
            local speed = self._speedN
            self:applyLayout()
            self._speedN = speed
            self:placeDetourButton()
            self:placeTripText()
        end
    end
    self._voiceOn = voiceEnabled()
    if not self.volumeSlider.dragging then
        self.volumeSlider.value = voiceVolume()
    end
    self.volumeSlider.valueText = tostring(self.volumeSlider.value)
    self.volumeSlider.tooltip = getText("UI_MinidoracatAutoDrive_HUDTipHead", getText("UI_MinidoracatAutoDrive_VoiceVolume"),
        self.volumeSlider.valueText .. "%") .. "\n" .. getText("UI_MinidoracatAutoDrive_VoiceVolume_tooltip")
    self:updateButtons()
    if self._fsd then MDADFSD.refresh(self, token, now) end
    if self._dash then MDADDash.refresh(self, token, now, cap) end
end

function MDADHUDPanel:updateButtons()
    local selectedBg = self._style == STYLE_FAMILY and C.familySelected or C.selected
    local selectedText = self._style == STYLE_FAMILY and C.familyAccent or C.amber
    for i = 1, 4 do
        styleButton(self.gearButtons[i], i == self._gear and selectedBg or C.button,
            i == self._gear and selectedText or C.text, true)
    end
    self.cycleButton:setTitle(self._gearShort[self._gear] or "--")
    self.cycleButton.tooltip = self.gearButtons[self._gear].tooltip
    styleButton(self.cycleButton, selectedBg, selectedText, true)

    local nearM, aheadM, bandM, zombieCap1, zombieCap4, zombieCap8, corpseCap =
        Drive.slowdownInfo(self.playerNum)
    aheadM = string.format("%d", math.floor(aheadM))
    local playerChoiceZombie = self._zombiePolicy == MDAD.POLICY_PLAYER
    local playerChoiceCorpse = self._corpsePolicy == MDAD.POLICY_PLAYER
    -- 殭屍／屍體鈕只管減速；閃避是另一個選項（ZombieDodge），第 2 行寫明它目前的值（1212，回答玩家疑問）
    local dodgeNote = getText("UI_MinidoracatAutoDrive_HUDSlowOnlyNote", getText("UI_MinidoracatAutoDrive_ZombieDodge"),
        getText(zombieDodge() and "UI_MinidoracatAutoDrive_HUDOn" or "UI_MinidoracatAutoDrive_HUDOff"))
    local zombieTip = dodgeNote .. "\n" .. getText(self._zombieOn
            and "UI_MinidoracatAutoDrive_HUDZombieTipOn"
            or "UI_MinidoracatAutoDrive_HUDZombieTipOff",
        nearM, aheadM, bandM, zombieCap1, zombieCap4, zombieCap8)
        .. "\n" .. getText(playerChoiceZombie
            and "UI_MinidoracatAutoDrive_HUDPolicyToggle"
            or (self._zombieOn and "UI_MinidoracatAutoDrive_HUDPolicyLockedOn"
                or "UI_MinidoracatAutoDrive_HUDPolicyLockedOff"))
    local corpseTip = dodgeNote .. "\n" .. getText(self._corpseOn
            and "UI_MinidoracatAutoDrive_HUDCorpseTipOn"
            or "UI_MinidoracatAutoDrive_HUDCorpseTipOff",
        nearM, aheadM, bandM, corpseCap)
        .. "\n" .. getText(playerChoiceCorpse
            and "UI_MinidoracatAutoDrive_HUDPolicyToggle"
            or (self._corpseOn and "UI_MinidoracatAutoDrive_HUDPolicyLockedOn"
                or "UI_MinidoracatAutoDrive_HUDPolicyLockedOff"))
    applyPolicyButton(self.zombieButton, "UI_MinidoracatAutoDrive_HUDZombie", "zombie",
        self._zombieOn, playerChoiceZombie, zombieTip, optionScale(), "UI_MinidoracatAutoDrive_HUDZombieName")
    applyPolicyButton(self.corpseButton, "UI_MinidoracatAutoDrive_HUDCorpse", "corpse",
        self._corpseOn, playerChoiceCorpse, corpseTip, optionScale(), "UI_MinidoracatAutoDrive_HUDCorpseName")
    applyPolicyButton(self.autoButton, "UI_MinidoracatAutoDrive_HUDAuto", "detour",
        autoDetour(), true,
        getText("UI_MinidoracatAutoDrive_HUDAutoTip") .. "\n"
            .. getText("UI_MinidoracatAutoDrive_HUDPolicyToggle"),
        optionScale(), "UI_MinidoracatAutoDrive_HUDAuto")
    -- 閃避動物：開＝綠（大型或所有）、關＝灰；等級寫在 tooltip，ESC／MiniMap 改了下一輪 refresh 就反映。
    local animalLevel = HUD.animalDodge()
    applyPolicyButton(self.animalButton, "UI_MinidoracatAutoDrive_HUDAnimal", "animal",
        animalLevel ~= 1, true,
        getText("UI_MinidoracatAutoDrive_HUDAnimalTip", getText(HUD.ANIMAL_DODGE_KEYS[animalLevel])),
        optionScale(), nil)
    applyPolicyButton(self.speedButton, "UI_MinidoracatAutoDrive_HUDSpeed", "gauge",
        speedDetails(), true, getText("UI_MinidoracatAutoDrive_SpeedDetails_tooltip"), optionScale(),
        "UI_MinidoracatAutoDrive_HUDSpeed")
    -- 接續模式藥丸：值＝目前行程的 autoContinue。沒有 v7 setter／沒有行程時整顆不顯示，
    -- 這裡也不留上一份值（避免收合又展開時閃到舊字）。
    if self._contAvail then
        local auto = self._tripAutoContinue == true
        self.contButton.valueText = getText(auto and CONT_AUTO_KEY or CONT_STEP_KEY)
        self.contButton.tooltip = getText("UI_MinidoracatAutoDrive_HUDContTip")
        local notice = self:tripNotice(getTimestampMs())
        if notice == "UI_MinidoracatAutoDrive_HUDContFailed" then
            self.contButton.tooltip = getText(notice) .. "\n" .. self.contButton.tooltip
        end
        styleButton(self.contButton, auto and C.start or C.button,
            auto and C.green or C.blue, true)
    else
        self.contButton.valueText = nil
    end

    -- 主鈕：停用態且有行程時換成行程動作（開始行程／繼續行程／繼續自駕）；approach 依契約
    -- 沒有自駕出口，只顯示「手動前往」並在按下時報原因。啟用中是停止自駕，準備期
    -- 語意改成取消。舊 Driver（無 continueItinerary）或無行程一律維持原本的啟動／停止。
    local tripKey = nil
    if not self._active and self._tripPhase and type(Drive.continueItinerary) == "function" then
        tripKey = TRIP_ACTION_KEYS[self._tripPhase]
        -- 沒有待辦站的 waiting 不得假裝可以出發：退回單站的啟動／停止資格。
        if tripKey and self._tripPhase == "waiting" and self._tripRemaining <= 0 then
            tripKey = nil
        end
    end
    self._tripActionKey = tripKey
    self._tripAction = tripKey ~= nil and self._tripPhase ~= "approach"
    local fullAction = getText(tripKey or (self._active
        and (self._prep and "UI_MinidoracatAutoDrive_HUDCancelPrep"
            or "UI_MinidoracatAutoDrive_Stop")
        or "UI_MinidoracatAutoDrive_Start"))
    local actionTitle = fullAction
    self._actionFull = fullAction -- 新儀表的主鈕照完整字畫；現代款放不下由版面決定，復古鍵改用 _actionShort
    local shortKey = "UI_MinidoracatAutoDrive_HUDActionStart"
    if self._active then
        shortKey = self._prep and "UI_MinidoracatAutoDrive_HUDActionCancel"
            or "UI_MinidoracatAutoDrive_HUDActionStop"
    elseif tripKey and self._tripPhase == "approach" then
        shortKey = "UI_MinidoracatAutoDrive_HUDActionWalk"
    elseif tripKey and self._tripPhase ~= "draft" then
        shortKey = "UI_MinidoracatAutoDrive_HUDActionContinue"
    end
    self._actionShort = getText(shortKey)
    if textWidth(UIFont.Small, fullAction, self._tz) > self.actionButton.width - 12 then
        actionTitle = self._actionShort
    end
    self.actionButton:setTitle(actionTitle)
    -- tooltip＝完整可讀的行程提示（第 N/M 站、站名、階段）＋當下的拒絕／停用原因。
    local actionTip = self._tripTip
    local reasonText = self._stopTip or (self._reason and getText(self._reason)) or nil
    if actionTip and reasonText then actionTip = actionTip .. "\n" .. reasonText end
    actionTip = actionTip or reasonText
    if actionTitle ~= fullAction then
        actionTip = fullAction .. (actionTip and "\n" .. actionTip or "")
    end
    self.actionButton.tooltip = actionTip
    -- 主鈕（1212）：自駕中紅；按不下去（啟動守門擋著、行程已完成、手動前往）中性；現在按得下去才綠。
    local actionBg, actionText = C.start, C.green
    if self._active then
        actionBg, actionText = C.danger, C.red
    elseif (tripKey and not self._tripAction) or not self._canStart then
        actionBg, actionText = C.button, C.muted
    end
    styleButton(self.actionButton, actionBg, actionText, true)
    -- 側掛：兩顆 chevron 各自報自己那片的方向（左翼／右翼），其餘主題沿用整面板文案；
    -- 右翼被小地圖擋住而收起時改說明原因（點了也不切換，見 onCollapse）。
    local wings = self._style == STYLE_WINGS
    self.collapseButton.tooltip = getText((wings and self._wingRBlocked)
        and "UI_MinidoracatAutoDrive_HUDWingRBlocked"
        or (wings and self._wingRNarrow) and "UI_MinidoracatAutoDrive_HUDWingNarrow"
        or (wings and self._wingR or self._collapsed)
        and (wings and "UI_MinidoracatAutoDrive_HUDWingRShow"
            or "UI_MinidoracatAutoDrive_HUDExpand")
        or (wings and "UI_MinidoracatAutoDrive_HUDWingRHide"
            or "UI_MinidoracatAutoDrive_HUDCollapse"))
    styleButton(self.collapseButton, C.button, C.muted, true)
    if wings then
        self.wingButton.tooltip = getText(self._wingLNarrow and "UI_MinidoracatAutoDrive_HUDWingNarrow"
            or self._wingL and "UI_MinidoracatAutoDrive_HUDWingLShow"
            or "UI_MinidoracatAutoDrive_HUDWingLHide")
        styleButton(self.wingButton, C.button, C.muted, true)
    end
    if self._homeAvail then
        -- 未設家照樣可按（按下說明怎麼設），只以較暗的字／圖示表示尚未設定。
        setGlyph(self.homeButton, "house", getText("UI_MinidoracatMiniMap_GoHome"), optionScale())
        styleButton(self.homeButton, C.button, self._homeSet and C.text or C.muted, true)
    end
    self.detourButton.tooltip = getText("UI_MinidoracatAutoDrive_HUDDetourTip")
    setGlyph(self.detourButton, "detour", getText("UI_MinidoracatAutoDrive_HUDDetourButton"), optionScale())
    styleButton(self.detourButton, C.selected, C.amber, true)
    if modOptions then
        -- 選了側掛卻因放不下退回金屬：說明原因與怎麼換回來（_wingsFallback 由 layoutWings 寫、applyLayout 清）
        self.themeButton.tooltip = getText("UI_MinidoracatAutoDrive_HUDTheme")
            .. ": " .. getText(THEME_KEYS[self._style] or THEME_KEYS[1])
            .. (self._wingsFallback and ("\n" .. getText("UI_MinidoracatAutoDrive_HUDWingsFallback")) or "")
        setGlyph(self.themeButton, "palette", getText("UI_MinidoracatAutoDrive_HUDStyleButton"), optionScale())
        styleButton(self.themeButton, C.button, C.muted, true)
        setGlyph(self.voiceButton, self._voiceOn and "speaker_on" or "speaker_off",
            getText("UI_MinidoracatAutoDrive_HUDVoice") .. " "
                .. getText(self._voiceOn and "UI_MinidoracatAutoDrive_HUDOn"
                    or "UI_MinidoracatAutoDrive_HUDOff"), optionScale())
        self.voiceButton.tooltip = getText("UI_MinidoracatAutoDrive_HUDTipHead", getText("UI_MinidoracatAutoDrive_HUDVoice"),
            getText(self._voiceOn and "UI_MinidoracatAutoDrive_HUDOn" or "UI_MinidoracatAutoDrive_HUDOff"))
            .. "\n" .. getText("UI_MinidoracatAutoDrive_HUDVoiceTip")
        styleButton(self.voiceButton, self._voiceOn and C.start or C.button,
            self._voiceOn and C.green or C.muted, true)
    end
end

function MDADHUDPanel:update()
    -- ESC options 需比 250ms 資料 refresh 更快消失；UIElement.update 本身約 10Hz。
    if self:hideIfEscapeMenu() then return end
    if not self:syncDashboardBeforeRefresh() then return end
    local now = getTimestampMs()
    -- FSD 卡片的場景快照 0.1 秒一份（2026-10-24 裁定的 10 Hz；MDAD_Scene.lua），不受下面 250ms 閘門限制。
    if self._fsd and self.vehicle and self:isVisible() then MDADFSD.update(self, now) end
    if self._dash and self.vehicle and self:isVisible() then MDADDash.update(self, now) end
    if not self._forceRefresh and now < self._nextMs then return end
    self:refresh(now)
end

function MDADHUDPanel:drawBackground()
    local w, h = self.width, self.height
    if self._style == STYLE_GLASS then
        fill(self, 0, 0, w, h, C.glass, "round")
        border(self, 0, 0, w, h, C.border, "round")
        return
    end
    if self._style == STYLE_FAMILY then
        fill(self, 0, 0, w, h, C.familySurface, "round")
        if self._headerH > 0 then
            fill(self, 0, 0, w, self._headerH, C.familyTitle, "roundTop")
            self:drawRect(0, self._headerH, w, 1,
                C.familyBorder.a, C.familyBorder.r, C.familyBorder.g, C.familyBorder.b)
        end
        border(self, 0, 0, w, h, C.familyBorder, "round")
        return
    end
    -- 原版 dashboard 是 #343434 平面＋#5A5A5A 斜角，不是亮面圓角金屬。
    -- 三段矩形做 6px chamfer；外框本身就是 bevel，不再疊螺絲／圓角九宮格。
    if self._style == STYLE_WINGS then
        -- 兩片各自畫框，中段（儀表板所在）一個像素都不畫。
        self:drawMetalFrame(0, 0, self._wingLeftW or 0, h)
        self:drawMetalFrame(self._wingRightX or 0, 0, self._wingRightW or 0, h)
        return
    end
    self:drawMetalFrame(0, 0, w, h)
    if self._blockX then
        self:drawRect(self._blockX, 6, 1, h - 12,
            C.metalOuter.a, C.metalOuter.r, C.metalOuter.g, C.metalOuter.b)
    end
end

-- 六段只差 x/y；顏色先拆成純量（每幀欄位查表 48 → 10 次），幾何也一眼可讀。
function MDADHUDPanel:drawMetalFrame(x, y, w, h)
    if w <= 16 or h <= 16 then return end
    local edge, face = C.metalOuter, C.metalFace
    local ea, er, eg, eb = edge.a, edge.r, edge.g, edge.b
    local fa, fr, fg, fb = face.a, face.r, face.g, face.b
    self:drawRect(x + 6, y, w - 12, h, ea, er, eg, eb)
    self:drawRect(x + 3, y + 3, w - 6, h - 6, ea, er, eg, eb)
    self:drawRect(x, y + 6, w, h - 12, ea, er, eg, eb)
    self:drawRect(x + 8, y + 2, w - 16, h - 4, fa, fr, fg, fb)
    self:drawRect(x + 5, y + 5, w - 10, h - 10, fa, fr, fg, fb)
    self:drawRect(x + 2, y + 8, w - 4, h - 16, fa, fr, fg, fb)
    self:drawRect(x + 8, y + 2, w - 16, 1,
        C.highlight.a, C.highlight.r, C.highlight.g, C.highlight.b)
    self:drawRect(x + 8, y + h - 4, w - 16, 2,
        C.shadow.a, C.shadow.r, C.shadow.g, C.shadow.b)
end

-- 側掛的文字：左翼（狀態燈／狀態字／現速／巡航上限／行車時間）與右翼（檔位標籤／電油）
-- 各自依自己的收合狀態畫；摺起來的那一片只剩徽章字。
function MDADHUDPanel:renderWings()
    dot(self, self._dotX, self._dotY, 8, self._statusColor)
    self:drawText(self._speedText, self._speedX, self._speedY,
        C.text.r, C.text.g, C.text.b, C.text.a, UIFont.Medium)
    -- 行車時間：數值兩態都畫（摺起的左翼徽章就是裸時間），欄名只在展開態。
    self:drawText(self._clockText, self._timeValueX, self._timeValueY,
        C.muted.r, C.muted.g, C.muted.b, C.muted.a, UIFont.Small)
    if not self._wingLFolded then
        self:drawText(self._statusText, self._statusX, self._textY,
            C.text.r, C.text.g, C.text.b, C.text.a, UIFont.Small)
        self:drawTripText()
        self:drawText(self._unitText, self._unitX, self._speedY,
            C.muted.r, C.muted.g, C.muted.b, C.muted.a, UIFont.Small)
        if not self._capChip then
            self:drawText(self._capLabel, self._capX, self._capLabelY,
                C.muted.r, C.muted.g, C.muted.b, C.muted.a, UIFont.Small)
            self:drawText(self._capText, self._capValueX, self._capValueY,
                C.amber.r, C.amber.g, C.amber.b, C.amber.a, UIFont.Small)
        end
        self:drawText(self._timeLabel, self._timeX, self._timeLabelY,
            C.muted.r, C.muted.g, C.muted.b, C.muted.a, UIFont.Small)
        if self._etaX then
            self:drawText(self._etaLabel, self._etaX, self._etaLabelY,
                C.muted.r, C.muted.g, C.muted.b, C.muted.a, UIFont.Small)
            self:drawText(self._etaText, self._etaValueX, self._etaValueY,
                C.text.r, C.text.g, C.text.b, C.text.a, UIFont.Small)
        end
        if self._wingLDividerY then
            self:drawRect(4, self._wingLDividerY, (self._wingLeftW or 8) - 8, 1,
                C.faint.a, C.faint.r, C.faint.g, C.faint.b)
        end
    end
    if self._wingRFolded then
        self:drawText(self._gearShort[self._gear] or "--", self._gearBadgeX, self._gearBadgeY,
            C.amber.r, C.amber.g, C.amber.b, C.amber.a, UIFont.Small)
        return
    end
    self:drawText(self._gearLabel, self._labelX, self._bottomTextY,
        C.muted.r, C.muted.g, C.muted.b, C.muted.a, UIFont.Small)
    self:drawText(self._energyText, self._energyX, self._energyY,
        C.muted.r, C.muted.g, C.muted.b, C.muted.a, UIFont.Small)
    if self._wingRDividerY then
        self:drawRect((self._wingRightX or 0) + 4, self._wingRDividerY,
            (self._wingRightW or 8) - 8, 1,
            C.faint.a, C.faint.r, C.faint.g, C.faint.b)
    end
end

function MDADHUDPanel:prerender()
    if self:hideIfEscapeMenu() then return end
    if not self:dashboardAttachedAndVisible() then
        self:setHudVisible(false)
        self._forceRefresh = true
        return
    end
    if not self.vehicle or (ISUIHandler and ISUIHandler.allUIVisible == false) then
        self:setHudVisible(false)
        self._forceRefresh = true
        return
    end
    if self._fsd then return MDADFSD.draw(self) end
    if self._dash then return MDADDash.draw(self) end
    self:drawBackground()
    if self._style == STYLE_WINGS then return self:renderWings() end
    dot(self, self._dotX, self._dotY, 8, self._statusColor)
    if self._collapsed then
        self:drawText(self._speedText, self._speedX, self._speedY,
            C.text.r, C.text.g, C.text.b, C.text.a, UIFont.Medium)
        self:drawText(self._clockText, self._timeValueX, self._timeValueY,
            C.muted.r, C.muted.g, C.muted.b, C.muted.a, UIFont.Small)
        return
    end
    -- 行車時間與狀態文字同進退：極窄分割畫面兩者都省，只留狀態燈與控制。
    if self._showStatusText then
        if self._stateY then
            -- 雙行狀態欄：第 1 行 Medium 照 _stateZoom 縮到 fontH+4 高（UIElement.DrawText 的 zoom 版本）
            if self._stopLines then
                local color = self._whyColor
                for i = 1, #self._stopLines do
                    self:drawText(self._stopLines[i], self._statusX, self._stopY + (i - 1) * self._fontH,
                        color.r, color.g, color.b, color.a, UIFont.Small)
                end
            end
            local c = self._stateColor
            self.javaObject:DrawText(UIFont.Medium, self._stateText, self._statusX, self._stateY, self._stateZoom,
                c.r, c.g, c.b, c.a)
            if self._whyText then
                c = self._whyColor
                self:drawText(self._whyText, self._whyX, self._tripTextY, c.r, c.g, c.b, c.a, UIFont.Small)
            end
            if self._chipX then
                c = C.muted
                self:drawRectBorder(self._chipX, self._tripTextY - 1, self._chipW, self._fontH + 2, c.a, c.r, c.g, c.b)
                self:drawText(self._tripCounter, self._chipX + 4, self._tripTextY, c.r, c.g, c.b, c.a, UIFont.Small)
            end
        else
            self:drawText(self._statusText, self._statusX, self._textY,
                C.text.r, C.text.g, C.text.b, C.text.a, UIFont.Small)
        end
        self:drawText(self._timeLabel, self._timeX, self._timeLabelY,
            C.muted.r, C.muted.g, C.muted.b, C.muted.a, UIFont.Small)
        self:drawText(self._clockText, self._timeValueX, self._timeValueY,
            C.muted.r, C.muted.g, C.muted.b, C.muted.a, UIFont.Small)
        if self._etaX then
            self:drawText(self._etaLabel, self._etaX, self._etaLabelY,
                C.muted.r, C.muted.g, C.muted.b, C.muted.a, UIFont.Small)
            self:drawText(self._etaText, self._etaValueX, self._etaValueY,
                C.text.r, C.text.g, C.text.b, C.text.a, UIFont.Small)
        end
        self:drawTripText()
    end
    -- 讓位掉的欄位沒有座標，一律不畫（極窄精簡單行：現速／巡航讓給主鈕）。
    if self._speedX then
        self:drawText(self._speedText, self._speedX, self._speedY,
            C.text.r, C.text.g, C.text.b, C.text.a, UIFont.Medium)
        self:drawText(self._unitText, self._unitX, self._unitY,
            C.muted.r, C.muted.g, C.muted.b, C.muted.a, UIFont.Small)
    end
    if self._capX and not self._capChip then
        self:drawText(self._capLabel, self._capX, self._capLabelY,
            C.muted.r, C.muted.g, C.muted.b, C.muted.a, UIFont.Small)
        local capColor = self._style == STYLE_FAMILY and C.familyAccent or C.amber
        self:drawText(self._capText, self._capValueX, self._capValueY,
            capColor.r, capColor.g, capColor.b, capColor.a, UIFont.Small)
    end
    if self._effectiveLayout == LAYOUT_FULL then
        self:drawRect(4, self._dividerY, self.width - 8, 1,
            C.faint.a, C.faint.r, C.faint.g, C.faint.b)
        self:drawText(self._gearLabel,
            self._labelX, self._bottomTextY,
            C.muted.r, C.muted.g, C.muted.b, C.muted.a, UIFont.Small)
        self:drawText(self._energyText, self._energyX, self._bottomTextY,
            C.muted.r, C.muted.g, C.muted.b, C.muted.a, UIFont.Small)
    end
end

-- 子元件之後（UIElement.java:1615-1635）：FSD 卡片的選中底線要蓋在按鈕上。
function MDADHUDPanel:render()
    if self._fsd then MDADFSD.overlay(self) end
    if self._dash then MDADDash.overlay(self) end
end

function MDADHUDPanel:onGear(button)
    Drive.setGear(self.playerNum, button.internal)
    self._forceRefresh = true
    self:refresh(getTimestampMs())
end

function MDADHUDPanel:onCycleGear()
    Drive.cycleGear(self.playerNum)
    self._forceRefresh = true
    self:refresh(getTimestampMs())
end

function MDADHUDPanel:onZombie()
    if self._zombiePolicy ~= MDAD.POLICY_PLAYER then return end
    Drive.setSlowPref(self.playerNum, "zombie", not self._zombieOn)
    self._forceRefresh = true
    self:refresh(getTimestampMs())
end

function MDADHUDPanel:onCorpse()
    if self._corpsePolicy ~= MDAD.POLICY_PLAYER then return end
    Drive.setSlowPref(self.playerNum, "corpse", not self._corpseOn)
    self._forceRefresh = true
    self:refresh(getTimestampMs())
end

function MDADHUDPanel:onAutoDetour()
    setAutoDetour(not autoDetour())
    self._forceRefresh = true
    self:refresh(getTimestampMs())
end

-- 閃避動物藥丸：關→恢復上次開啟的等級（玩家 modData，預設大型動物）；開→先記下目前等級再關。
-- 大型／所有之間的選擇只在 ESC 與 MiniMap 設定（tooltip 有寫），HUD 只管開關。
function MDADHUDPanel:onAnimalDodge()
    local playerObj = getSpecificPlayer(self.playerNum)
    local md = playerObj and playerObj:getModData()
    local level = HUD.animalDodge()
    if level == 1 then
        local last = md and md.MDADHudAnimalLast
        HUD.setAnimalDodge((last == 2 or last == 3) and last or 2)
    else
        if md then md.MDADHudAnimalLast = level end
        HUD.setAnimalDodge(1)
    end
    self._forceRefresh = true
    self:refresh(getTimestampMs())
end

-- 接續模式：點一下開原版右鍵選單挑兩個模式之一（ISContextMenu.get 用例
-- ISMiniMap.lua:284-287；option.onSelect(target, param1…)＝ISContextMenu.lua:70）。
-- 切換只改 MiniMap 目前行程的那一份設定，不發車、不煞車、不換目標。
function MDADHUDPanel:onContinuation()
    if not self._contAvail then return end
    if not (ISContextMenu and type(ISContextMenu.get) == "function") then return end
    local button = self.contButton
    local menu = ISContextMenu.get(self.playerNum,
        self:getAbsoluteX() + button.x,
        self:getAbsoluteY() + button.y + button.height)
    if not menu then return end
    local revision = self._tripSnapRevision or self._tripRevision
    local auto = menu:addOption(getText("UI_MinidoracatAutoDrive_HUDContMenuAuto"),
        self, MDADHUDPanel.onContinuationPick, true, revision)
    local step = menu:addOption(getText("UI_MinidoracatAutoDrive_HUDContMenuStep"),
        self, MDADHUDPanel.onContinuationPick, false, revision)
    -- 目前那一項不可再選：isDisabled（ISContextMenu.lua:66 擋下點擊、:435 灰字）＋勾（:540，同原版聊天字型選單
    -- ISChat.lua:267）。不用 notAvailable：原版畫成紅字（:441），像錯誤（1212b E2E）。
    -- Tutorial 模式的 addOption 可能回 nil（:874-878），所以兩邊各自判斷，不用 and/or 串接。
    local cur = step
    if self._tripAutoContinue == true then cur = auto end
    if cur then cur.isDisabled, cur.checkMark = true, true end
    button._menu = menu
end

-- FSD 卡片的位置鈕：選單與寫入都在 MDAD_FSD.lua（F.onPos）
function MDADHUDPanel:onPos()
    if self._fsd then MDADFSD.onPos(self) end
end

function MDADHUDPanel:onContinuationPick(enabled, expectedRevision)
    local api = continuationApi()
    if not api then return end
    local now = getTimestampMs()
    -- 使用開選單當下的 revision，不借用之後刷新過的快照。
    -- 被拒的 reason 是 API 的 enum（不是翻譯鍵），玩家要看的是一句能行動的話，
    -- 所以一律顯示同一句「沒有改成功，請再試一次」，不靜默也不假裝改掉了。
    local ok = api.setNavContinuation(self.playerNum, expectedRevision, enabled == true)
    if ok then
        self._tripNoticeKey = nil
        -- 成功後重讀權威值；同值 no-op 不一定會換 revision。
        self._tripRevision = nil
    else
        self:setTripNotice("UI_MinidoracatAutoDrive_HUDContFailed", now)
    end
    self._forceRefresh = true
    self:refresh(now)
end

function MDADHUDPanel:onAction()
    -- FSD 卡片「已抵達」的「完成」：收掉抵達紀錄，不發車。面板跨車沿用、一般版面不跑 F.refresh 清旗標，
    -- 所以只在卡片模式攔（1212b，Codex：Tesla 抵達沒按完成就換一般車，主鈕會一直跑「完成」）
    if self._fsd and self._fsdDone then return MDADFSD.done(self) end
    local now = getTimestampMs()
    if self._tripAction then
        -- 行程接續只在玩家明確按下時發生：Driver 自己 start→備路線／剖面→claim→控制。
        -- 失敗一律有原因（Driver 的 reasonKey），顯示在狀態列與主鈕 tooltip，不靜默。
        local ok, why = Drive.continueItinerary(self.playerNum)
        if ok then
            self._tripNoticeKey = nil
        else
            self:setTripNotice(why or "UI_MinidoracatAutoDrive_TripState", now)
        end
    elseif self._tripActionKey then
        -- approach（道路終點到不了站點）：契約禁止自駕再次接管，按下只回報原因。
        self:setTripNotice(TRIP_ROAD_END_KEY, now)
    else
        local playerObj = getSpecificPlayer(self.playerNum)
        if playerObj then Drive.toggle(playerObj) end
    end
    self._forceRefresh = true
    self:refresh(now)
end

-- 回家：一鍵把行程換成家（要不要確認由 MiniMap 決定）。HUD 絕不發車——自駕中的單站行程
-- 由 Driver 沿用同一 claim 自然改往新座標；停著時只提示玩家可以按主鈕出發。
function MDADHUDPanel:onHome()
    local api = homeApi()
    if not api then return end
    local pn = self.playerNum
    local ok, reason, detailKey = api.goNavHome(pn)
    local playerObj = getSpecificPlayer(pn)
    if not playerObj then return end
    -- 提示同 Driver（頭上字＋右上 Toast）；自駕中狀態列留給行駛安全狀態，不借主鈕拒絕通知。
    -- prompted：MiniMap 已開確認窗，結果之後反映在行程狀態，這裡不重複提示。
    if ok then
        if reason ~= "prompted" then
            Drive.haloGood(playerObj, Drive.hudState(pn) ~= nil
                and "UI_MinidoracatAutoDrive_HUDHomeDriving" or "UI_MinidoracatAutoDrive_HUDHomeReady")
        end
    else
        local key = HOME_REASON_KEYS[reason]
        if not key and reason == "blocked" and type(detailKey) == "string" and detailKey ~= "" then
            key = detailKey
        end
        Drive.haloBad(playerObj, key or "UI_MinidoracatAutoDrive_HUDHomeFailed")
    end
    self._forceRefresh = true
    self:refresh(getTimestampMs())
end

-- 側掛時 collapseButton＝右翼 chevron，wingButton＝左翼；其餘主題只有整面板收合。
function MDADHUDPanel:onSpeedPin()
    setSpeedDetails(not speedDetails())
    self._forceRefresh = true
end

-- 拖曳放開後記住明細框的螢幕位置（每名角色各自一組，同側翼收合存法；MP 另存本機檔）
function MDADHUDPanel:saveSpeedBox(x, y)
    local playerObj = getSpecificPlayer(self.playerNum)
    local md = playerObj and playerObj:getModData()
    HUD.prefsLoad(self.playerNum, md)
    if md then
        local keys = SPEED_BOX_MD[self._fsd == true]
        md[keys[1]], md[keys[2]] = x, y
    end
    HUD.prefsSave(self.playerNum, md)
end

function MDADHUDPanel:onCollapse()
    if self._dBare then return end -- 沒裝自駕模組：新儀表只有收合版面
    if self._style == STYLE_WINGS then
        if self._wingRBlocked or self._wingRNarrow then return end
        return self:setWing("right", not self._wingR)
    end
    self:setCollapsed(not self._collapsed)
end

function MDADHUDPanel:onWing()
    if self._style == STYLE_WINGS and self._wingLNarrow then return end
    self:setWing("left", not self._wingL)
end

function MDADHUDPanel:onTheme()
    if not modOptions then return end
    -- 樣式有 11 款：有 UI 框架時開選擇視窗（MDAD_DashPicker.lua），沒有才照舊按一下換下一款
    if MDADDashPicker and MDADDashPicker.available() then return MDADDashPicker.open(self) end
    local nextStyle = optionIndex("HUDTheme", STYLE_METAL, STYLE_COUNT) + 1
    if nextStyle > STYLE_COUNT then nextStyle = 1 end
    setClientOption("HUDTheme", nextStyle)
    self._forceRefresh = true
    self:refresh(getTimestampMs())
end

function MDADHUDPanel:onDetour()
    if type(Drive.requestDetour) ~= "function" then return end
    local ok, why = Drive.requestDetour(self.playerNum)
    if getDebug() and not ok then
        print("[" .. MDAD.MOD_ID .. "] HUD detour rejected: " .. tostring(why))
    end
    self._forceRefresh = true
    self:refresh(getTimestampMs())
end

function MDADHUDPanel:onVoice()
    if not modOptions then return end
    setVoiceEnabled(not self._voiceOn)
    self._forceRefresh = true
    self:refresh(getTimestampMs())
    if self._voiceOn then playVoice("start", self.playerNum) end
end

-- 拉桿回呼：拖曳中只 apply（不落盤）；放開／滾輪＝committed：落盤＋播短句回饋。
function MDADHUDPanel:onVolume(value, committed)
    if not modOptions then return end
    setVoiceVolume(value, committed)
    self.volumeSlider.valueText = tostring(value)
    if committed then
        self._forceRefresh = true
        if self._voiceOn then playVoice("arrive", self.playerNum) end
    end
end

local function ensurePanel(playerNum)
    local panel = panels[playerNum]
    if panel then return panel end
    panel = MDADHUDPanel:new(playerNum)
    panel:initialise()
    panel:instantiate()
    panel:setVisible(false)
    -- 與原版 ISVehicleDashboard 同屬一般 UIManager 層；禁止 always-on-top，否則沙盒
    -- 選項／管理視窗會被 HUD 蓋住。後開的 modal 自然在 HUD 上方。
    panel:addToUIManager()
    panels[playerNum] = panel
    return panel
end

local function destroyPanel(playerNum)
    local panel = panels[playerNum]
    if not panel then return end
    panel:setHudVisible(false)
    if panel._dash then MDADDash.leave(panel) end
    panel._dashboard = nil
    panel:removeFromUIManager()
    if panel.pinBox then panel.pinBox:removeFromUIManager() end
    if panel.diagBox then panel.diagBox:removeFromUIManager() end
    panels[playerNum] = nil
    HUD.wingsNoted[playerNum] = nil
    -- 預覽跟著清掉（等同取消）；面板先拿掉，取消時的 relayout 才不會重排正在拆的面板
    if MDADDashPicker then MDADDashPicker.close(playerNum) end
end

local function destroyAll()
    for playerNum = 0, 3 do destroyPanel(playerNum) end
end

local function refreshCharacter(character)
    if not (character and instanceof(character, "IsoPlayer") and character:isLocalPlayer()) then return end
    local panel = ensurePanel(character:getPlayerNum())
    -- 從 Tesla 換到一般車：當場離開 FSD 版面、接上新儀表（不等下一個 UI tick），原版儀表不閃一下
    if panel._tsX and not HUD.teslaRect(panel.playerNum) then panel:syncDashboardBeforeRefresh() end
    panel._forceRefresh = true
    panel:refresh(getTimestampMs())
    -- 原版的上下車處理器（setVehicle）先跑、會把原版儀表設回可見：新儀表模式下當場再藏起來
    if MDADDash then MDADDash.sync(panel) end
end

local function applyAllOptions()
    for playerNum = 0, 3 do
        local panel = panels[playerNum]
        if panel then
            panel:applyLayout()
            panel._forceRefresh = true
        end
    end
    if type(MDADOverlay) == "table" then
        if type(MDADOverlay.setTrajectoryWidth) == "function" then
            MDADOverlay.setTrajectoryWidth(trajectoryWidth())
        end
        if not trajectoryVisible() and type(MDADOverlay.clearTrail) == "function" then
            MDADOverlay.clearTrail()
        end
    end
    if not shareDiagnostics() and type(MDADUpload) == "table" and type(MDADUpload.optOut) == "function" then
        MDADUpload.optOut()
    end
end

-- client 偏好必須在 MainOptions:create 前於頂層註冊；MainOptions.lua:2796 load、
-- :3760-3766 apply+save。combobox load 只驗 tonumber，讀取端 optionIndex 另做值域防禦。
if PZAPI and PZAPI.ModOptions then
    modOptions = PZAPI.ModOptions:create(OPTION_ID, "UI_MinidoracatAutoDrive_Options")
    modOptions:addDescription("UI_MinidoracatAutoDrive_OptionsDescription")
    -- 1212 H4：和 MiniMap 齒輪視窗同樣分四組（駕駛／語音與暫停／顯示與外觀／診斷與回報），組前小標題、組間分隔線
    -- （PZAPI/ModOptions.lua:28、:36）。id 不變，ModOptions.ini 照 id 存取，重排不影響已存的值。
    -- 小標題用和齒輪分類同一組帶「自駕：」的 Section* 鍵：原版 Mods 分頁把所有 MOD 的選項排成同一長串，MOD 名稱只在
    -- 開頭那條分隔線上（MainOptions.lua:2800-2804），捲到中段只看得到小標題（1212b 去掉前綴，實機 esc-ch-2..4 看不出是誰的；1212e 改回）。
    if type(modOptions.addTitle) == "function" then modOptions:addTitle("UI_MinidoracatAutoDrive_SectionDrive") end
    modOptions:addTickBox("AutoDetour", "UI_MinidoracatAutoDrive_AutoDetour", true,
        "UI_MinidoracatAutoDrive_AutoDetour_tooltip")
    modOptions:addTickBox("SideEscape", "UI_MinidoracatAutoDrive_SideEscape", false,
        "UI_MinidoracatAutoDrive_SideEscape_tooltip")
    modOptions:addTickBox("ZombieDodge", "UI_MinidoracatAutoDrive_ZombieDodge", true,
        "UI_MinidoracatAutoDrive_ZombieDodge_tooltip")
    -- 主 chunk local 槽已滿（區塊 local 與 for 也佔槽）：經 getOption 取回同一個 combo 加項目。
    modOptions:addComboBox("AnimalDodge",
        "UI_MinidoracatAutoDrive_AnimalDodge", "UI_MinidoracatAutoDrive_AnimalDodge_tooltip")
    modOptions:getOption("AnimalDodge"):addItem(HUD.ANIMAL_DODGE_KEYS[1], false)
    modOptions:getOption("AnimalDodge"):addItem(HUD.ANIMAL_DODGE_KEYS[2], true)
    modOptions:getOption("AnimalDodge"):addItem(HUD.ANIMAL_DODGE_KEYS[3], false)
    local perceptionOption = modOptions:addComboBox("PerceptionDistance",
        "UI_MinidoracatAutoDrive_PerceptionDistance", "UI_MinidoracatAutoDrive_PerceptionDistance_tooltip")
    for i = 1, #PERCEPTION_KEYS do
        perceptionOption:addItem(PERCEPTION_KEYS[i], i == PERCEPTION_DEFAULT)
    end
    local manualResumeOption = modOptions:addComboBox("ManualResume",
        "UI_MinidoracatAutoDrive_ManualResume", "UI_MinidoracatAutoDrive_ManualResume_tooltip")
    for i = 1, #MANUAL_RESUME_KEYS do
        manualResumeOption:addItem(MANUAL_RESUME_KEYS[i], i == 1)
    end
    local uturnOption = modOptions:addComboBox("UTurnMode",
        "UI_MinidoracatAutoDrive_UTurnMode", "UI_MinidoracatAutoDrive_UTurnMode_tooltip")
    for i = 1, #UTURN_KEYS do
        uturnOption:addItem(UTURN_KEYS[i], i == 1)
    end

    if type(modOptions.addSeparator) == "function" then modOptions:addSeparator() end
    if type(modOptions.addTitle) == "function" then modOptions:addTitle("UI_MinidoracatAutoDrive_SectionVoice") end
    modOptions:addTickBox("VoiceEnabled", "UI_MinidoracatAutoDrive_VoiceEnabled", true,
        "UI_MinidoracatAutoDrive_VoiceEnabled_tooltip")
    modOptions:addSlider("VoiceVolume", "UI_MinidoracatAutoDrive_VoiceVolume",
        0, 100, VOICE_VOLUME_STEP, VOICE_VOLUME_DEFAULT,
        "UI_MinidoracatAutoDrive_VoiceVolume_tooltip")
    local voiceLanguageOption = modOptions:addComboBox("VoiceLanguage",
        "UI_MinidoracatAutoDrive_VoiceLanguage", "UI_MinidoracatAutoDrive_VoiceLanguage_tooltip")
    for i = 1, #VOICE_LANG_KEYS do
        voiceLanguageOption:addItem(VOICE_LANG_KEYS[i], i == 1)
    end
    local voiceActorOption = modOptions:addComboBox("VoiceActor",
        "UI_MinidoracatAutoDrive_VoiceActor", "UI_MinidoracatAutoDrive_VoiceActor_tooltip")
    for i, key in ipairs(HUD.voiceActorKeys()) do
        voiceActorOption:addItem(key, i == 1)
    end
    modOptions:addTickBox("PauseOnStuck", "UI_MinidoracatAutoDrive_PauseOnStuck", true,
        "UI_MinidoracatAutoDrive_PauseOnStuck_tooltip")
    modOptions:addTickBox("PauseOnArrival", "UI_MinidoracatAutoDrive_PauseOnArrival", true,
        "UI_MinidoracatAutoDrive_PauseOnArrival_tooltip")

    if type(modOptions.addSeparator) == "function" then modOptions:addSeparator() end
    if type(modOptions.addTitle) == "function" then modOptions:addTitle("UI_MinidoracatAutoDrive_SectionDisplay") end
    local theme = modOptions:addComboBox("HUDTheme", "UI_MinidoracatAutoDrive_HUDTheme")
    for i = 1, #THEME_KEYS do theme:addItem(THEME_KEYS[i], i == 1) end
    -- 新儀表各款的色調（DashToneA..R2；P2 選擇視窗也寫這裡），緊接在 HUD 主題後面。掛在 HUD 表上呼叫，不開區塊 local。
    function HUD.addDashToneOptions()
        for i = 1, #MDADDash.IDS do
            local id = MDADDash.IDS[i]
            local names = MDADDash.TONE_NAMES[MDADDash.family(id)]
            local combo = modOptions:addComboBox("DashTone" .. id, "UI_MinidoracatAutoDrive_DashTone" .. id)
            for j = 1, #names do combo:addItem("UI_MinidoracatAutoDrive_DashTone_" .. names[j], j == 1) end
        end
    end
    if MDADDash then HUD.addDashToneOptions() end
    local layout = modOptions:addComboBox("HUDLayout", "UI_MinidoracatAutoDrive_HUDLayout")
    layout:addItem("UI_MinidoracatAutoDrive_HUDLayoutFull", true)
    layout:addItem("UI_MinidoracatAutoDrive_HUDLayoutCompact", false)
    local scale = modOptions:addComboBox("HUDScale", "UI_MinidoracatAutoDrive_HUDScale", "UI_MinidoracatAutoDrive_HUDScale_tooltip")
    scale:addItem("UI_MinidoracatAutoDrive_HUDScale75", false)
    scale:addItem("UI_MinidoracatAutoDrive_HUDScale100", true)
    scale:addItem("UI_MinidoracatAutoDrive_HUDScale125", false)
    -- 不開區塊 local（主 chunk 槽數，見下方 protectOptionsBackup 的註解）
    modOptions:addComboBox("FSDOpacity", "UI_MinidoracatAutoDrive_FSDOpacity", "UI_MinidoracatAutoDrive_FSDOpacity_tooltip")
    modOptions:getOption("FSDOpacity"):addItem("UI_MinidoracatAutoDrive_FSDOpacity100", true)
    modOptions:getOption("FSDOpacity"):addItem("UI_MinidoracatAutoDrive_FSDOpacity80", false)
    modOptions:getOption("FSDOpacity"):addItem("UI_MinidoracatAutoDrive_FSDOpacity60", false)
    modOptions:addComboBox("FSDCardPos", "UI_MinidoracatAutoDrive_FSDCardPos", "UI_MinidoracatAutoDrive_FSDCardPos_tooltip")
    modOptions:getOption("FSDCardPos"):addItem(HUD.FSD_CARD_POS_KEYS[1], true)
    modOptions:getOption("FSDCardPos"):addItem(HUD.FSD_CARD_POS_KEYS[2], false)
    modOptions:getOption("FSDCardPos"):addItem(HUD.FSD_CARD_POS_KEYS[3], false)
    modOptions:getOption("FSDCardPos"):addItem(HUD.FSD_CARD_POS_KEYS[4], false)
    modOptions:addComboBox("Units", "UI_MinidoracatAutoDrive_Units", "UI_MinidoracatAutoDrive_Units_tooltip")
    modOptions:getOption("Units"):addItem("UI_MinidoracatAutoDrive_UnitsMetric", true)
    modOptions:getOption("Units"):addItem("UI_MinidoracatAutoDrive_UnitsImperial", false)
    modOptions:addTickBox("ShowTrajectory", "UI_MinidoracatAutoDrive_ShowTrajectory", true,
        "UI_MinidoracatAutoDrive_ShowTrajectory_tooltip")
    local trajectoryWidthOption = modOptions:addComboBox("TrajectoryWidth",
        "UI_MinidoracatAutoDrive_TrajectoryWidth")
    trajectoryWidthOption:addItem("UI_MinidoracatAutoDrive_TrajectoryWidthThin", false)
    trajectoryWidthOption:addItem("UI_MinidoracatAutoDrive_TrajectoryWidthStandard", true)
    trajectoryWidthOption:addItem("UI_MinidoracatAutoDrive_TrajectoryWidthThick", false)
    modOptions:addTickBox("SpeedDetails", "UI_MinidoracatAutoDrive_SpeedDetails", false,
        "UI_MinidoracatAutoDrive_SpeedDetails_tooltip")

    if type(modOptions.addSeparator) == "function" then modOptions:addSeparator() end
    if type(modOptions.addTitle) == "function" then modOptions:addTitle("UI_MinidoracatAutoDrive_SectionDiag") end
    -- 匯出診斷（1010，client/MDAD_DiagExport.lua）：環境資訊＋最近幾趟紀錄合成一個 .txt，紀錄關著也匯出環境。
    -- 回報先用它，所以排在這組第一個。
    if type(modOptions.addButton) == "function" then
        modOptions:addButton("ExportDiag", "UI_MinidoracatAutoDrive_ExportDiag",
            "UI_MinidoracatAutoDrive_ExportDiag_tooltip",
            function() if MDADDiagExport then MDADDiagExport.start(0) end end)
    end
    -- 回報導航問題：按鈕複製 GitHub 表單網址（PZAPI addButton＝ModOptions.lua:230；
    -- MainOptions.lua:2978-2980 以 setOnClick(onclick, args) 接線，onclick(target, button)）。
    -- ESC 選項是本機主玩家的，固定 playerNum 0。
    if type(modOptions.addButton) == "function" then
        modOptions:addButton("ReportIssue", "UI_MinidoracatAutoDrive_ReportIssue",
            "UI_MinidoracatAutoDrive_ReportIssue_tooltip",
            function() copyDiag(0, "copyReportLink") end)
    end
    modOptions:addTickBox("ExportTelemetry", "UI_MinidoracatAutoDrive_ExportTelemetry", false,
        "UI_MinidoracatAutoDrive_ExportTelemetry_tooltip")
    local telemetryRetention = modOptions:addComboBox("TelemetryRetentionDays",
        "UI_MinidoracatAutoDrive_TelemetryRetentionDays")
    telemetryRetention:addItem("UI_MinidoracatAutoDrive_TelemetryRetention1", false)
    telemetryRetention:addItem("UI_MinidoracatAutoDrive_TelemetryRetention3", false)
    telemetryRetention:addItem("UI_MinidoracatAutoDrive_TelemetryRetention7", true)
    telemetryRetention:addItem("UI_MinidoracatAutoDrive_TelemetryRetention14", false)
    telemetryRetention:addItem("UI_MinidoracatAutoDrive_TelemetryRetention30", false)
    modOptions:addTickBox("DiagLine", "UI_MinidoracatAutoDrive_DiagLine", false,
        "UI_MinidoracatAutoDrive_DiagLine_tooltip")
    modOptions:addTickBox("ShareDiagnostics", "UI_MinidoracatAutoDrive_ShareDiagnostics", true,
        "UI_MinidoracatAutoDrive_ShareDiagnostics_tooltip")
    function modOptions:apply()
        applyAllOptions()
    end
    -- 原版缺陷：主選單沒有 MOD 建選項時按套用，Lua/ModOptions.ini 會被清成 0 byte，進遊戲設定全回預設。
    -- UI 框架 rev 23 從自己的備份（Lua/MinidoracatUI/ModOptions_MinidoracatAutoDrive.ini）補回本 MOD 的值；
    -- 必須在選項全部加完之後、MainOptions:create 的 load 之前跑（本段在檔案載入時執行，早於它）。
    -- 掛在 HUD 表上呼叫而非區塊 local：主 chunk local 槽只剩 5（區塊 local 也佔槽）。
    function HUD.protectOptionsBackup()
        local UI = MinidoracatUI and MinidoracatUI.v1
        if UI and UI.API_MAJOR == 1 and type(UI.API_REVISION) == "number" and UI.API_REVISION >= 23
                and UI.CAPABILITIES and UI.CAPABILITIES.modOptionsBackup and UI.ModOptionsBackup then
            local restored = UI.ModOptionsBackup.protect(modOptions)
            if type(restored) == "number" and restored > 0 then
                print("[" .. MDAD.MOD_ID .. "] restored " .. restored
                    .. " settings from the backup (ModOptions.ini was wiped)")
            end
        end
    end
    HUD.protectOptionsBackup()
end

local function onGameStart()
    if isServer() then return end
    destroyAll()
    local count = getNumActivePlayers()
    for playerNum = 0, count - 1 do
        local playerObj = getSpecificPlayer(playerNum)
        if playerObj then refreshCharacter(playerObj) end
    end
end

local function onCreatePlayer()
    -- vanilla createPlayerData 會對所有 active slot 重建 dashboard，且 split-screen
    -- 同時改每人 viewport；所有既有 panel 都要重算 layout。
    local now = getTimestampMs()
    for playerNum = 0, 3 do
        local playerObj = getSpecificPlayer(playerNum)
        if playerObj then
            local panel = ensurePanel(playerNum)
            panel:applyLayout()
            panel._forceRefresh = true
            panel:refresh(now)
        end
    end
end

local function onPlayerDeath(playerObj)
    if playerObj and playerObj:isLocalPlayer() then destroyPanel(playerObj:getPlayerNum()) end
end

HUD.Panel = MDADHUDPanel
HUD.setGlyph = setGlyph -- FSD 卡片（MDAD_FSD.lua）沿用同一套圖示退文字規則
HUD.ensure = ensurePanel
HUD.trajectoryVisible = trajectoryVisible
HUD.trajectoryWidth = trajectoryWidth
HUD.setTrajectoryVisible = setTrajectoryVisible
HUD.setTrajectoryWidth = setTrajectoryWidth
HUD.telemetryEnabled = telemetryEnabled
HUD.telemetryRetentionDays = telemetryRetentionDays
HUD.setTelemetryEnabled = setTelemetryEnabled
HUD.setTelemetryRetentionDays = setTelemetryRetentionDays
HUD.shareDiagnostics = shareDiagnostics
HUD.setShareDiagnostics = setShareDiagnostics
HUD.voiceEnabled = voiceEnabled
HUD.voiceVolume = voiceVolume
HUD.setVoiceEnabled = setVoiceEnabled
HUD.setVoiceVolume = setVoiceVolume
HUD.voiceLanguage = voiceLanguage
HUD.voiceLanguageIndex = voiceLanguageIndex
HUD.setVoiceLanguageIndex = setVoiceLanguageIndex
HUD.autoDetour = autoDetour
HUD.setAutoDetour = setAutoDetour
HUD.zombieDodge = zombieDodge
HUD.setZombieDodge = setZombieDodge
HUD.perceptionDistance = perceptionDistance
HUD.setPerceptionDistance = setPerceptionDistance
HUD.manualResumeMs = manualResumeMs
HUD.manualResumeIndex = manualResumeIndex
HUD.setManualResumeIndex = setManualResumeIndex
HUD.pauseOnStuck = pauseOnStuck
HUD.pauseOnArrival = pauseOnArrival
HUD.uturnMode = uturnMode
HUD.uturnIndex = uturnIndex
HUD.setUTurnIndex = setUTurnIndex
HUD.optionIndex = optionIndex -- 新儀表（MDAD_Dash.lua）讀色調、P2 選擇視窗寫款式與色調
HUD.relayout = applyAllOptions -- P2 選擇視窗預覽：重排所有面板、不寫選項
HUD.THEME_KEYS = THEME_KEYS -- P2 選擇視窗的款名（HUDTheme 1..11）
HUD.setClientOption = setClientOption
function HUD.hasModOptions() return modOptions ~= nil end
MDAD.HUD = HUD

-- MiniMap 齒輪視窗的 addon section：值與 ESC MOD Options 共用同一 option 物件，
-- MiniMap 只當第二個 UI 入口，不複製設定、不碰伺服器。icon／group／order 是 v5 欄位，
-- 舊主 MOD 忽略未知欄位；tick 一律帶 default（v5 的「重設此分類」跳過沒 default 的 tick）。
local miniMapSettingsApi = 0
local function registerMiniMapSettings()
    local api = MinidoracatMiniMapAPI
    if not (api and type(api.settingsApiVersion) == "number"
            and api.settingsApiVersion >= 1
            and type(api.registerSettingsSection) == "function") then return end
    if miniMapSettingsApi >= api.settingsApiVersion then return end
    -- HUD 外觀四個 combo：set 走 setClientOption（apply＋save），與 ESC 套用、HUD 主題鈕同一路徑。
    local function hudCombo(id, items, default, tooltip, block)
        local n = #items
        return { label = "UI_MinidoracatAutoDrive_" .. id, items = items, default = default, tooltip = tooltip, block = block,
            get = function() return optionIndex(id, default, n) end,
            set = function(value)
                if type(value) ~= "number" or value ~= math.floor(value)
                        or value < 1 or value > n then return false end
                return setClientOption(id, value)
            end }
    end
    -- 1212 H4：四個分類（家族 order 15～15.3、圖標見主 MOD addon-api.md 3.13），id 與 ESC 共用不變。
    -- 分類內畫的順序由主 MOD 固定為 ticks → combos → sliders → actions；v6 的 blocks 再把各項分到小標題下
    -- （小標題只在齒輪視窗；ESC 頁維持四組標題）。v5 以下忽略 blocks／block，不守衛版本：
    -- 守衛反而會讓 v6 以前的主 MOD 整個分類消失；型別或範圍錯了 v6 整筆拒收，由 test_hud (mm-blocks) 擋。
    local drive = {
        label = "UI_MinidoracatAutoDrive_SectionDrive", icon = "gauge", group = "addon", order = 15,
        blocks = { "UI_MinidoracatAutoDrive_BlockDodge", "UI_MinidoracatAutoDrive_BlockTakeover" },
        ticks = {
            { label = "UI_MinidoracatAutoDrive_AutoDetour", block = 1,
                tooltip = "UI_MinidoracatAutoDrive_AutoDetour_tooltip",
                default = true, get = autoDetour, set = setAutoDetour },
            { label = "UI_MinidoracatAutoDrive_SideEscape", block = 1,
                tooltip = "UI_MinidoracatAutoDrive_SideEscape_tooltip",
                default = false, get = HUD.sideEscape, set = HUD.setSideEscape },
            { label = "UI_MinidoracatAutoDrive_ZombieDodge", block = 1,
                tooltip = "UI_MinidoracatAutoDrive_ZombieDodge_tooltip",
                default = true, get = zombieDodge, set = setZombieDodge },
        },
        combos = {
            { label = "UI_MinidoracatAutoDrive_AnimalDodge", block = 1,
                tooltip = "UI_MinidoracatAutoDrive_AnimalDodge_tooltip",
                items = HUD.ANIMAL_DODGE_KEYS,
                default = 2,
                get = HUD.animalDodge, set = HUD.setAnimalDodge },
            { label = "UI_MinidoracatAutoDrive_PerceptionDistance", block = 1,
                tooltip = "UI_MinidoracatAutoDrive_PerceptionDistance_tooltip",
                items = PERCEPTION_KEYS,
                default = PERCEPTION_DEFAULT,
                get = perceptionIndex, set = setPerceptionIndex },
            { label = "UI_MinidoracatAutoDrive_UTurnMode", block = 2,
                tooltip = "UI_MinidoracatAutoDrive_UTurnMode_tooltip",
                items = UTURN_KEYS,
                default = 1,
                get = uturnIndex, set = setUTurnIndex },
            { label = "UI_MinidoracatAutoDrive_ManualResume", block = 2,
                tooltip = "UI_MinidoracatAutoDrive_ManualResume_tooltip",
                items = MANUAL_RESUME_KEYS,
                default = 1,
                get = manualResumeIndex, set = setManualResumeIndex },
        },
    }
    local voice = {
        label = "UI_MinidoracatAutoDrive_SectionVoice", icon = "bell", group = "addon", order = 15.1,
        blocks = { "UI_MinidoracatAutoDrive_BlockVoice", "UI_MinidoracatAutoDrive_BlockPause" },
        ticks = {
            { label = "UI_MinidoracatAutoDrive_VoiceEnabled", block = 1,
                tooltip = "UI_MinidoracatAutoDrive_VoiceEnabled_tooltip",
                default = true, get = voiceEnabled, set = setVoiceEnabled },
            { label = "UI_MinidoracatAutoDrive_PauseOnStuck", block = 2,
                tooltip = "UI_MinidoracatAutoDrive_PauseOnStuck_tooltip",
                default = true, get = pauseOnStuck, set = setPauseOnStuck },
            { label = "UI_MinidoracatAutoDrive_PauseOnArrival", block = 2,
                tooltip = "UI_MinidoracatAutoDrive_PauseOnArrival_tooltip",
                default = true, get = pauseOnArrival, set = setPauseOnArrival },
        },
        combos = {
            { label = "UI_MinidoracatAutoDrive_VoiceLanguage", block = 1,
                tooltip = "UI_MinidoracatAutoDrive_VoiceLanguage_tooltip",
                items = VOICE_LANG_KEYS,
                default = 1,
                get = voiceLanguageIndex, set = setVoiceLanguageIndex },
            { label = "UI_MinidoracatAutoDrive_VoiceActor", block = 1,
                tooltip = "UI_MinidoracatAutoDrive_VoiceActor_tooltip",
                items = HUD.voiceActorKeys(),
                default = 1,
                get = HUD.voiceActorIndex, set = HUD.setVoiceActorIndex },
        },
    }
    -- 顯示與外觀：HUD 主題後面緊接新儀表各款色調（和 ESC 頁同序；儀表檔沒載入就沒有）
    local displayCombos = { hudCombo("HUDTheme", THEME_KEYS, STYLE_METAL, nil, 1) }
    if MDADDash then
        for i = 1, #MDADDash.IDS do
            local id, items = MDADDash.IDS[i], {}
            for j, name in ipairs(MDADDash.TONE_NAMES[MDADDash.family(id)]) do
                items[j] = "UI_MinidoracatAutoDrive_DashTone_" .. name
            end
            displayCombos[#displayCombos + 1] = hudCombo("DashTone" .. id, items, 1, nil, 1)
        end
    end
    for _, combo in ipairs({
        hudCombo("HUDLayout", {
            "UI_MinidoracatAutoDrive_HUDLayoutFull",
            "UI_MinidoracatAutoDrive_HUDLayoutCompact",
        }, LAYOUT_FULL, nil, 1),
        hudCombo("HUDScale", {
            "UI_MinidoracatAutoDrive_HUDScale75",
            "UI_MinidoracatAutoDrive_HUDScale100",
            "UI_MinidoracatAutoDrive_HUDScale125",
        }, 2, "UI_MinidoracatAutoDrive_HUDScale_tooltip", 1),
        hudCombo("FSDOpacity", {
            "UI_MinidoracatAutoDrive_FSDOpacity100",
            "UI_MinidoracatAutoDrive_FSDOpacity80",
            "UI_MinidoracatAutoDrive_FSDOpacity60",
        }, 1, "UI_MinidoracatAutoDrive_FSDOpacity_tooltip", 2),
        hudCombo("FSDCardPos", HUD.FSD_CARD_POS_KEYS, 1, "UI_MinidoracatAutoDrive_FSDCardPos_tooltip", 2),
        hudCombo("Units", {
            "UI_MinidoracatAutoDrive_UnitsMetric",
            "UI_MinidoracatAutoDrive_UnitsImperial",
        }, 1, "UI_MinidoracatAutoDrive_Units_tooltip", 3),
        { label = "UI_MinidoracatAutoDrive_TrajectoryWidth", block = 3,
            tooltip = "UI_MinidoracatAutoDrive_TrajectoryWidth_tooltip",
            items = {
                "UI_MinidoracatAutoDrive_TrajectoryWidthThin",
                "UI_MinidoracatAutoDrive_TrajectoryWidthStandard",
                "UI_MinidoracatAutoDrive_TrajectoryWidthThick",
            },
            default = TRAJECTORY_WIDTH_DEFAULT,
            get = trajectoryWidth, set = setTrajectoryWidth },
    }) do
        displayCombos[#displayCombos + 1] = combo
    end
    local display = {
        label = "UI_MinidoracatAutoDrive_SectionDisplay", icon = "sidebar", group = "addon", order = 15.2,
        blocks = { "UI_MinidoracatAutoDrive_BlockLook", "UI_MinidoracatAutoDrive_BlockFSD",
            "UI_MinidoracatAutoDrive_BlockContent" },
        ticks = {
            { label = "UI_MinidoracatAutoDrive_ShowTrajectory", block = 3,
                tooltip = "UI_MinidoracatAutoDrive_ShowTrajectory_tooltip",
                default = true, get = trajectoryVisible, set = setTrajectoryVisible },
            { label = "UI_MinidoracatAutoDrive_SpeedDetails", block = 3,
                tooltip = "UI_MinidoracatAutoDrive_SpeedDetails_tooltip",
                default = false, get = speedDetails, set = setSpeedDetails },
        },
        combos = displayCombos,
    }
    local diag = {
        label = "UI_MinidoracatAutoDrive_SectionDiag", icon = "document", group = "addon", order = 15.3,
        blocks = { "UI_MinidoracatAutoDrive_BlockReport", "UI_MinidoracatAutoDrive_BlockLogs" },
        ticks = {
            { label = "UI_MinidoracatAutoDrive_ExportTelemetry", block = 2,
                tooltip = "UI_MinidoracatAutoDrive_ExportTelemetry_tooltip",
                default = false, get = telemetryEnabled, set = setTelemetryEnabled },
            { label = "UI_MinidoracatAutoDrive_DiagLine", block = 2,
                tooltip = "UI_MinidoracatAutoDrive_DiagLine_tooltip",
                default = false, get = HUD.diagLine, set = HUD.setDiagLine },
            { label = "UI_MinidoracatAutoDrive_ShareDiagnostics", block = 2,
                tooltip = "UI_MinidoracatAutoDrive_ShareDiagnostics_tooltip",
                default = true, get = shareDiagnostics, set = setShareDiagnostics },
        },
        combos = {
            { label = "UI_MinidoracatAutoDrive_TelemetryRetentionDays", block = 2,
                tooltip = "UI_MinidoracatAutoDrive_TelemetryRetentionDays_tooltip",
                items = {
                    "UI_MinidoracatAutoDrive_TelemetryRetention1",
                    "UI_MinidoracatAutoDrive_TelemetryRetention3",
                    "UI_MinidoracatAutoDrive_TelemetryRetention7",
                    "UI_MinidoracatAutoDrive_TelemetryRetention14",
                    "UI_MinidoracatAutoDrive_TelemetryRetention30",
                },
                default = 3,
                get = function()
                    return optionIndex("TelemetryRetentionDays", 3, 5)
                end,
                set = setTelemetryRetentionIndex },
        },
    }
    if api.settingsApiVersion >= 2 then
        -- 匯出診斷（單一檔案）排第一：要更早的紀錄才壓縮該趟所有分段。v6 起「回報問題」小標題排在
        -- 「診斷紀錄」之前，齒輪視窗裡它也真的畫在第一個（v5 以下照 ticks → actions，畫在勾選之後）
        diag.actions = {
            { label = "UI_MinidoracatAutoDrive_ExportDiag", block = 1,
                tooltip = "UI_MinidoracatAutoDrive_ExportDiag_tooltip",
                run = function(pn) if MDADDiagExport then MDADDiagExport.start(pn) end end },
            { label = "UI_MinidoracatAutoDrive_ReportIssue", block = 1,
                tooltip = "UI_MinidoracatAutoDrive_ReportIssue_tooltip",
                run = function(pn) copyDiag(pn, "copyReportLink") end },
            { label = "UI_MinidoracatAutoDrive_CopyLatestTelemetry", block = 2,
                tooltip = "UI_MinidoracatAutoDrive_CopyLatestTelemetry_tooltip",
                run = function(pn) copyDiag(pn, "copyLatestPath") end },
            { label = "UI_MinidoracatAutoDrive_CopyTelemetryFolder", block = 2,
                tooltip = "UI_MinidoracatAutoDrive_CopyTelemetryFolder_tooltip",
                run = function(pn) copyDiag(pn, "copyFolderPath") end },
        }
    end
    -- v3 以下忽略 sliders：音量仍可從 ESC 與 HUD 拉桿改，不另做 combo 退路。
    if api.settingsApiVersion >= 4 then
        voice.sliders = {
            { label = "UI_MinidoracatAutoDrive_VoiceVolume", block = 1,
                tooltip = "UI_MinidoracatAutoDrive_VoiceVolume_tooltip",
                min = 0, max = 100, step = VOICE_VOLUME_STEP, default = VOICE_VOLUME_DEFAULT,
                fmt = "%d%%", get = voiceVolume, set = setVoiceVolume },
        }
    end
    -- 四個都註冊（同 owner 重註冊＝熱更新）；任一失敗就不記版本，下次 OnGameBoot 整組再試
    local ok = api.registerSettingsSection(MDAD.MOD_ID, drive) == true
    ok = api.registerSettingsSection(MDAD.MOD_ID .. ".voice", voice) == true and ok
    ok = api.registerSettingsSection(MDAD.MOD_ID .. ".display", display) == true and ok
    ok = api.registerSettingsSection(MDAD.MOD_ID .. ".diag", diag) == true and ok
    if ok then
        miniMapSettingsApi = api.settingsApiVersion
    end
end

registerMiniMapSettings()
Events.OnGameBoot.Add(registerMiniMapSettings)

-- Events 簽章與載入存檔已在車內的補救：ISVehicleDashboard.lua:601-633、717-720；
-- OnCreatePlayer(playerIndex, playerObj)：LuaManager.java:3955／AddCoopPlayer.java:162。
Events.OnEnterVehicle.Add(refreshCharacter)
Events.OnExitVehicle.Add(refreshCharacter)
Events.OnSwitchVehicleSeat.Add(refreshCharacter)
Events.OnCreatePlayer.Add(onCreatePlayer)
Events.OnPlayerDeath.Add(onPlayerDeath)
Events.OnResolutionChange.Add(applyAllOptions)
Events.OnGameStart.Add(onGameStart)
Events.OnMainMenuEnter.Add(destroyAll)
