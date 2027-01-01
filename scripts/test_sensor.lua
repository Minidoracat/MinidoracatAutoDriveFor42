--[[
MDADSensor 走廊掃描的離線測試：載入**真正的** production Lua，用最小假世界跑完整輪掃描。

    lua scripts/test_sensor.lua        （repo 根目錄或 scripts/ 執行皆可；標準 Lua 5.x）

為什麼需要（smoke_harness 與 test_corridor 都蓋不到這一層）：
- smoke_harness 從 Driver 整合面進場，掃描結果馬上被規劃層吃掉；「這一輪到底掃到幾
  公尺、花了幾次世界查詢」在那裡看不見。改壞了的表徵是實機偶發的「看不遠／早停」，
  肉眼分不出是請求被夾小、幀率能力算反、還是未載入前緣把範圍永久棘輪住
- test_corridor 只吃 (s, l) 點集，點集**怎麼來**（屍體長軸兩端、殭屍與屍體共用的
  64 點上限、未載入截短）正是本檔的責任
- 感知距離是玩家可調偏好：請求、幀率能力、硬上限三者互相夾限。任何一條寫反都會
  安靜地變成「宣稱淨空但其實沒掃到那裡」——這是唯一會直接撞車的錯誤類別
- 每幀查詢額度隨平均幀時放大（0929o）：60 FPS 以上 56 格；更慢按幀時比例放大、最多 3 倍（168 格），
  感知占每幀時間的比例固定在 60 FPS 的水準，20–60 FPS 都掃得到 60 FPS 的距離，更慢才縮**範圍**。
  3 倍上限是正回饋的保險：寫成不設上限，極卡的幀會把單幀負擔一路推高

本檔載入的 production（真檔，無任何 source-text 斷言）：
    shared/MDAD_Dynamics.lua
    shared/MDAD_Follower.lua（只用來建圓角剖面）
    client/MDAD_Sensor.lua

假 PZ 面只補 MDADSensor.step 真的會碰的那幾個：cell:getGridSquare、square 的六個
getter、instanceof、IsoFlagType／IsoObjectType（延後綁定用）。除了 scenarioSolidThumpable，假格子裡**沒有任何
IsoObject**——sprite 分類不在本檔範圍，也讓「屍體不進 hard」的斷言不被別的來源污染。

假路線是沿世界 +X 的直線（heading 0 → 法向 +Y），起點格心 (1000.5, 2000.5)：
橫向 14 條取樣（格心 ±0.5 … ±6.5）落在 14 個相異的 y 格、每個縱向步落在相異的 x 格，
所以「查了幾格」＝「掃了幾個取樣點」，去重不會把證據吃掉。

限制（必須誠實面對）：
- 只驗公開可觀察輸出（state 的完成輪欄位、世界查詢次數），不斷言 production 的
  原始碼字串，也不讀 w 前綴的 working 欄位
- 期望值全部由測試按檔頭契約手算（±0.65 長軸、±3 減速帶、±4.5 軟縫帶、64 點上限、
  每幀 56 格（>16.7ms 按比例、最多 3 倍）、硬上限 240、下限 24、名目輪時 375ms），刻意不重用 production 常數推導
- sprite 分類、probeNear／probeRear／probeAround 冷路徑不在本檔（各自另有 smoke_harness 情境）；車輛精確輪廓
  只驗傾斜／直立兩種投影（scenarioTiltedOutline），點雲怎麼被規劃吃掉在 smoke_harness
- 這是標準 Lua 不是 Kahlua：本檔在 42/media 之外，可自由用標準函式庫
]]

-- 家族佈局固定，直接填死最省事
local MEDIA = "MOD/MinidoracatAutoDriveFor42/Contents/mods/MinidoracatAutoDriveFor42/42/media/lua"
local ROOTS = { "", "../" }

-- loadfile 對「檔案不存在」和「語法錯誤」都回 nil；先用 io.open 確認檔案在，
-- 再讓 loadfile 的錯誤訊息原樣浮上來（否則語法錯會被誤報成「找不到」）
local function loadProduction(rel)
    for _, root in ipairs(ROOTS) do
        local path = root .. MEDIA .. "/" .. rel
        local fh = io.open(path, "r")
        if fh then
            fh:close()
            local chunk, err = loadfile(path)
            if not chunk then error("載入失敗（語法錯誤？）：" .. tostring(err)) end
            chunk()
            return path
        end
    end
    error("找不到 " .. rel .. "（請從 repo 根目錄或 scripts/ 執行）")
end

-- =====================================================================
-- 假 PZ 全域（只補 step 真的會碰的；多一個都不加）
-- =====================================================================

-- rawget＝仿真 Kahlua 的 instanceof 語意：Java 端 isInstance 不走 Lua 索引路徑
-- _isa：繼承鏈（IsoAnimal extends IsoPlayer，IsoAnimal.java:123）——真引擎 instanceof(animal, "IsoPlayer") 為真
function instanceof(obj, cls)
    if type(obj) ~= "table" then return false end
    if rawget(obj, "_class") == cls then return true end
    local isa = rawget(obj, "_isa")
    return isa ~= nil and isa[cls] == true
end

-- 預設單人遊戲（玩家位置讀 getX）；多人的情境自己換掉
function isClient() return false end

-- bindFlags 在第一輪掃描開始時讀這兩顆一次；值只被拿去當 props:has 的鍵比較
IsoFlagType = {
    water = "water", solidfloor = "solidfloor", doorN = "doorN", doorW = "doorW",
    solidtrans = "solidtrans", WallN = "WallN", WallW = "WallW", WallNW = "WallNW",
    DoorWallN = "DoorWallN", DoorWallW = "DoorWallW", open = "open", -- closedDoor 的格級屬性（hardSpriteNear 門格）
    -- 1109 細柱分類（scenarioThinPosts）：替身值不等於名稱字串（sensor.md〈已知坑〉），字串 has("collideN") 與旗標分得開
    solid = "FLAG:solid", collideN = "FLAG:collideN", collideW = "FLAG:collideW",
}
IsoObjectType = { isMoveAbleObject = "isMoveAbleObject" }
-- getClimateManager 故意不定義：契約說天氣 API 缺席時 rain 留 nil（下游視為濕）

loadProduction("shared/MDAD_Dynamics.lua")
loadProduction("shared/MDAD_Follower.lua") -- scenarioArcCoverage 用它建真圓角剖面
loadProduction("client/MDAD_Trailer.lua") -- 同上：拖車改寫弧
loadProduction("client/MDAD_Sensor.lua")

-- =====================================================================
-- 測試工具（與 scripts/test_corridor.lua 同一套形狀）
-- =====================================================================

local failures, assertions, scenarios = 0, 0, 0
local scenarioBase, scenarioAsserts, scenarioTitle = 0, 0, nil

local function show(v)
    if type(v) == "string" then return '"' .. v .. '"' end
    if type(v) == "number" and v == v and v - v == 0 and v % 1 ~= 0 then
        return string.format("%.6f", v)
    end
    return tostring(v)
end

local function check(ok, label)
    assertions = assertions + 1
    if not ok then
        failures = failures + 1
        print("  FAIL  " .. label)
    end
    return ok
end

local function checkTrue(v, label)
    return check(v == true, label .. "（實得 " .. show(v) .. "）")
end

local function checkFalse(v, label)
    return check(v == false, label .. "（實得 " .. show(v) .. "）")
end

local function checkNil(v, label)
    return check(v == nil, label .. "（實得 " .. show(v) .. "）")
end

local function checkEq(actual, expected, label)
    return check(actual == expected,
        label .. "（期望 " .. show(expected) .. "、實得 " .. show(actual) .. "）")
end

local function checkNear(actual, expected, eps, label)
    local ok = type(actual) == "number" and actual == actual
        and math.abs(actual - expected) <= eps
    return check(ok, label .. "（期望 ~" .. show(expected) .. "、實得 " .. show(actual) .. "）")
end

local function closeScenario()
    if not scenarioTitle then return end
    if failures - scenarioBase == 0 then
        print("  ok（" .. (assertions - scenarioAsserts) .. " 項斷言全過）")
    end
end

local function scenario(title)
    closeScenario()
    scenarios = scenarios + 1
    scenarioTitle = title
    scenarioBase = failures
    scenarioAsserts = assertions
    print("情境" .. scenarios .. "：" .. title)
end

-- =====================================================================
-- 假世界
-- =====================================================================

local KEY_MUL = 100000
local function key(gx, gy) return gx * KEY_MUL + gy end

-- Java 集合的最小面：Lua 端只用 size／get（0 起算）
local function newList()
    local l = { _v = {} }
    function l:size() return #self._v end
    function l:get(i) return self._v[i + 1] end
    function l:add(v) self._v[#self._v + 1] = v end
    return l
end

local function newSquare()
    -- _spec＝IsoGridSquare.specialObjects（AddSpecialObject 才進；擋整格的建造物看這裡，issue #10）
    local sq = { _objs = newList(), _spec = newList(), _mov = newList(), _smov = newList(), _floor = nil }
    function sq:getObjects() return self._objs end
    function sq:getSpecialObjects() return self._spec end
    function sq:getMovingObjects() return self._mov end
    function sq:getStaticMovingObjects() return self._smov end
    function sq:getVehicleContainer() return nil end
    function sq:getFloor() return self._floor end
    return sq
end

-- loadedMaxX：x 大於它的格＝chunk 未載入（getGridSquare 回 nil）。queries／floorHits
-- 由 stepOnce 每幀歸零，是「每幀世界查詢額度」唯一的證據來源。
local W = { sq = {}, loadedMaxX = nil, queries = 0, floorHits = 0, vehKey = 0 }
W.empty = newSquare()
W.vehSquare = newSquare()
W.vehSquare._floor = { getSpriteName = function() return "blends_street_01_1" end }

W.cell = {}
function W.cell:getGridSquare(gx, gy, _)
    W.queries = W.queries + 1
    if gx * KEY_MUL + gy == W.vehKey then W.floorHits = W.floorHits + 1 end
    if W.loadedMaxX ~= nil and gx > W.loadedMaxX then return nil end
    return W.sq[gx * KEY_MUL + gy] or W.empty
end

-- 路線：沿 +X 的直線，起點格心。segH 0 → 法向 (0, 1)，橫向 l 正號＝世界 +Y。
local X0, Y0 = 1000.5, 2000.5
local ROUTE_LEN = 300
local PROFILE = {
    n = 2,
    x = { X0, X0 + ROUTE_LEN }, y = { Y0, Y0 },
    s = { 0, ROUTE_LEN }, segLen = { ROUTE_LEN, 0 }, segH = { 0, 0 },
    length = ROUTE_LEN,
}

-- 執行脈絡（幀時／弧長／查詢統計）。放一顆 table：主 chunk 的 local 槽要留給情境。
local R = { now = 5000000, sNow = 0, frameMs = 4,
    peak = 0, peakScan = 0, floorTotal = 0, cells = 0 }

local VEH = {}
function VEH:getX() return X0 + R.sNow end
function VEH:getY() return Y0 end
function VEH:getZ() return 0 end

local function resetWorld()
    W.sq = {}
    W.loadedMaxX = nil
end

-- 車身腳下那一格永遠在掃描帶起點（sNow + 2m）之前，不會被走廊掃描碰到——
-- floorHits 因此就是「輪首地板查詢」的乾淨計數。
local function newSensor(aheadM, frameMs, sNow)
    R.frameMs = frameMs
    R.sNow = sNow or 0
    W.vehKey = key(math.floor(X0 + R.sNow), math.floor(Y0))
    W.sq[W.vehKey] = W.vehSquare
    local st = MDADSensor.newState()
    st.aheadM = aheadM
    return st
end

local function squareAt(wx, wy)
    local k = key(math.floor(wx), math.floor(wy))
    local sq = W.sq[k]
    if sq == nil then
        sq = newSquare()
        W.sq[k] = sq
    end
    return sq
end

local function putZombie(wx, wy)
    squareAt(wx, wy)._mov:add({ _class = "IsoZombie",
        getX = function() return wx end, getY = function() return wy end })
end

local function putCorpse(wx, wy, angle)
    squareAt(wx, wy)._smov:add({ _class = "IsoDeadBody",
        getX = function() return wx end, getY = function() return wy end,
        getAngle = function() return angle end })
end

local function resetCounters()
    R.peak, R.peakScan, R.floorTotal, R.cells = 0, 0, 0, 0
end

-- production 由 Driver 每幀寫入 frameMs（MDAD_Driver.lua 的 s.sensor.frameMs = s.frameMs）
local function stepOnce(st)
    st.frameMs = R.frameMs
    W.queries, W.floorHits = 0, 0
    local done = MDADSensor.step(st, PROFILE, R.sNow, VEH, R.now, W.cell)
    R.now = R.now + R.frameMs
    local scanQ = W.queries - W.floorHits
    if W.queries > R.peak then R.peak = W.queries end
    if scanQ > R.peakScan then R.peakScan = scanQ end
    R.floorTotal = R.floorTotal + W.floorHits
    R.cells = R.cells + scanQ
    return done
end

-- 一路 step 到「本輪剛完成」（含輪距節流的空轉幀，那些幀查詢數為 0，不污染統計）
local function pumpRound(st)
    for _ = 1, 4000 do
        if stepOnce(st) then return true end
    end
    return false
end

local function runRound(st)
    resetCounters()
    return pumpRound(st)
end

-- 端點對的中點與跨距（順序無關：呼叫端只在乎屍體佔了哪一段）
local function pairSpan(st, i, j)
    local s1, l1 = st.zomS[i], st.zomL[i]
    local s2, l2 = st.zomS[j], st.zomL[j]
    return (s1 + s2) * 0.5, (l1 + l2) * 0.5, math.abs(s1 - s2), math.abs(l1 - l2)
end

-- 軟縫點雲是一整包給 Corridor.softZombieLane 掃的，順序不是契約：查存在性即可
local function hasPoint(st, s, l)
    for i = 1, st.zomN do
        if math.abs(st.zomS[i] - s) <= 1e-6 and math.abs(st.zomL[i] - l) <= 1e-6 then
            return true
        end
    end
    return false
end

local EPS = 1e-6
local LAT_ROWS = 14      -- 走廊 ±6.5 的格心取樣條數（契約：±7 走廊、1m 步距）
local BUDGET = 56        -- 60 FPS 以上的每幀世界查詢額度（契約）
-- 本幀額度（契約手算）：幀時 ≤ 1000/60 ms 為 56；更慢乘 幀時÷(1000/60)，最多 3 倍，取整
local function budgetFor(frameMs)
    local k = frameMs / (1000 / 60)
    if k < 1 then k = 1 elseif k > 3 then k = 3 end
    return math.floor(56 * k + 1e-9)
end
-- 可負擔視距（契約手算）：2 ＋ (額度 ÷ 14) × 375 ÷ 幀時
local function affordableFor(frameMs)
    return 2 + budgetFor(frameMs) / 14 * 375 / frameMs
end

-- =====================================================================
-- 情境一：屍體長軸兩端（純屍體，不摻殭屍）
--
-- BaseVehicle.testCollisionWithCorpse 以 getAngle() 的中心 ±0.65m 長軸測輪胎：
-- 只收中心點會漏掉橫躺屍體的頭／腳，軟縫規劃就會從「其實壓得到」的縫穿過去。
-- 端點必須是**真的旋轉**（不是只在橫向鋪開，也不是只在縱向鋪開）。
-- =====================================================================
local function scenarioCorpseAxis()
    scenario("屍體軟避讓：中心 ±0.65 長軸兩端依 getAngle 旋轉入點雲，不進 hard、不算殭屍")

    -- 屍體擺在中心線上 s=10 的格心：兩端點中點必須回到屍體本身
    local function runCorpse(wx, wy, angle)
        resetWorld()
        putCorpse(wx, wy, angle)
        local st = newSensor(48, 4, 0)
        checkTrue(runRound(st), "完成一輪掃描")
        return st
    end

    local PI = math.pi
    local st = runCorpse(X0 + 10, Y0, 0)                 -- 沿路線橫躺
    checkEq(st.zomN, 2, "沿路線橫躺：長軸兩端各一點")
    local ms, ml, ss, sl = pairSpan(st, 1, 2)
    checkNear(ms, 10, EPS, "兩端中點回到屍體弧長")
    checkNear(ml, 0, EPS, "兩端中點回到屍體橫向位置")
    checkNear(ss, 1.3, EPS, "縱向跨距＝2×0.65")
    checkNear(sl, 0, EPS, "橫向跨距 0（長軸沿路線）")
    checkEq(st.corpseN, 1, "屍體計數")
    checkEq(st.zombieN, 0, "屍體不污染殭屍計數")
    checkEq(st.hardN, 0, "屍體不進 hard")
    checkEq(st.softN, 0, "屍體不算軟障礙格")
    checkEq(st.vehN, 0, "屍體不算車輛命中格（推撞閘門不受污染）")
    checkFalse(st.zomOverflow, "兩點遠不到上限")

    st = runCorpse(X0 + 10, Y0, PI * 0.5)                -- 橫躺跨越路線
    checkEq(st.zomN, 2, "跨越路線橫躺：長軸兩端各一點")
    ms, ml, ss, sl = pairSpan(st, 1, 2)
    checkNear(ss, 0, EPS, "縱向跨距 0")
    checkNear(sl, 1.3, EPS, "橫向跨距＝2×0.65（頭腳佔滿 1.3m 寬）")

    st = runCorpse(X0 + 10, Y0, PI * 0.25)               -- 斜躺：兩軸都不是 0
    checkEq(st.zomN, 2, "斜躺：長軸兩端各一點")
    ms, ml, ss, sl = pairSpan(st, 1, 2)
    checkNear(ss, 1.3 * math.cos(PI * 0.25), EPS, "縱向跨距＝1.3·cos45（真的在旋轉）")
    checkNear(sl, 1.3 * math.sin(PI * 0.25), EPS, "橫向跨距＝1.3·sin45")

    -- 端點用屍體實座標，不是取樣格心：軟縫要的是次格級精度
    st = runCorpse(X0 + 10.3, Y0 - 0.3, 0)
    ms, ml = pairSpan(st, 1, 2)
    checkNear(ms, 10.3, EPS, "格內偏移的屍體：弧長不被量化到取樣步")
    checkNear(ml, -0.3, EPS, "格內偏移的屍體：橫向不被量化到取樣格心")
end

-- =====================================================================
-- 情境二：帶語意與 64 點共用上限
--
-- corpseN 是**減速**訊號（只收行駛線 ±3 的路面帶），軟縫點雲是**幾何**訊號
-- （收到 ±4.5）。兩者混用會讓路肩外的屍體壓速度、或帶內的屍體規劃不到縫。
-- 上限是殭屍與屍體共用的 64 點：屍體要嘛兩端都進、要嘛整具不進——只推一端
-- 等於憑空生出一個「半具屍體」的假縫。
-- =====================================================================
local function scenarioCorpseBands()
    scenario("帶語意與共用上限：corpseN 只數 ±3 中帶、點雲收到 ±4.5、屍體不半推")

    -- (a) 中帶外、軟縫帶內（取樣 l=3.5）：不壓速度，但幾何仍要看得到
    resetWorld()
    putCorpse(X0 + 10, Y0 + 4, 0)
    local st = newSensor(48, 4, 0)
    checkTrue(runRound(st), "(a) 完成一輪")
    checkEq(st.corpseN, 0, "(a) 路肩屍體不進減速計數")
    checkEq(st.zomN, 2, "(a) 但長軸兩端仍進軟縫點雲")
    local _, ml = pairSpan(st, 1, 2)
    checkNear(ml, 4, EPS, "(a) 點雲用屍體實際橫向位置")

    -- (b) 軟縫帶外（取樣 l=5.5）：整具不收
    resetWorld()
    putCorpse(X0 + 10, Y0 + 6, 0)
    st = newSensor(48, 4, 0)
    checkTrue(runRound(st), "(b) 完成一輪")
    checkEq(st.corpseN, 0, "(b) 帶外屍體不計數")
    checkEq(st.zomN, 0, "(b) 帶外屍體不進點雲")

    -- (c) 同格殭屍＋屍體：三點共用同一份點雲，計數各走各的
    resetWorld()
    putZombie(X0 + 10.25, Y0 - 0.25)
    putCorpse(X0 + 10, Y0, math.pi * 0.5)
    st = newSensor(48, 4, 0)
    checkTrue(runRound(st), "(c) 完成一輪")
    checkEq(st.zombieN, 1, "(c) 殭屍計數只算殭屍")
    checkEq(st.corpseN, 1, "(c) 屍體計數只算屍體")
    checkEq(st.zomN, 3, "(c) 點雲＝殭屍 1 點＋屍體 2 點")
    checkTrue(hasPoint(st, 10.25, -0.25), "(c) 殭屍點在")
    checkTrue(hasPoint(st, 10, -0.65), "(c) 屍體端點一在")
    checkTrue(hasPoint(st, 10, 0.65), "(c) 屍體端點二在")

    -- (d) 屍堆 33 具：32 具剛好填滿 64 點，第 33 具溢出且不留半具
    resetWorld()
    for _ = 1, 33 do putCorpse(X0 + 10, Y0, 0) end
    st = newSensor(48, 4, 0)
    checkTrue(runRound(st), "(d) 完成一輪")
    checkEq(st.zomN, 64, "(d) 點雲停在 64 點上限")
    checkTrue(st.zomOverflow, "(d) 溢出旗標升起（軟縫應棄權）")
    checkEq(st.corpseN, 33, "(d) 計數不受點雲上限影響")
    checkTrue(st.ready, "(d) 溢出的輪照樣是完整快照")

    -- (e) 63 隻殭屍後只剩 1 格：屍體需要 2 格 → 整具不進，不生出半具屍體
    resetWorld()
    for i = 1, 63 do putZombie(X0 + 10 + i * 0.001, Y0) end
    putCorpse(X0 + 10, Y0, 0)
    st = newSensor(48, 4, 0)
    checkTrue(runRound(st), "(e) 完成一輪")
    checkEq(st.zombieN, 63, "(e) 殭屍全數計數")
    checkEq(st.zomN, 63, "(e) 屍體整具被拒（不是補一端湊 64）")
    checkTrue(st.zomOverflow, "(e) 溢出旗標升起")
    checkEq(st.corpseN, 1, "(e) 屍體仍計數（減速訊號不因點雲滿而消失）")
end

-- =====================================================================
-- 情境三：全載入、快幀、請求超過硬上限
--
-- 「掃到 240」必須是**真的掃完 240m 的每一條橫向**，不是端點欄位寫得漂亮。
-- 同時鎖每幀查詢額度：56 格＋輪首 1 格地板，地板是每輪一次不是每幀一次。
-- =====================================================================
local function scenarioFullRange()
    scenario("全載入快幀：請求 999 夾到硬上限 240、整帶掃滿、每幀 ≤56 格＋輪首 1 格地板")

    resetWorld()
    local st = newSensor(999, 4, 0)
    checkTrue(runRound(st), "完成一輪")
    checkNear(st.effectiveAheadM, 240, 1e-9, "有效範圍＝硬上限 240")
    checkNear(st.scanEndS, 240, 1e-9, "掃描終點弧長＝sNow+240")
    checkNear(st.scanS, 2, 1e-9, "掃描起點＝車前 2m")
    checkEq(st.aheadM, 999, "硬上限只夾有效範圍，不改寫呼叫端的請求欄位")
    checkFalse(st.unloaded, "全載入：沒有未知前緣")
    checkTrue(st.ready, "快照可用")
    checkEq(R.cells, LAT_ROWS * 239, "整帶掃滿：14 條橫向 × 239 個縱向步")
    checkTrue(R.peakScan <= BUDGET, "單幀掃描查詢 ≤ 56（實得 " .. R.peakScan .. "）")
    checkTrue(R.peak <= BUDGET + 1, "單幀總查詢 ≤ 56+1（實得 " .. R.peak .. "）")
    checkEq(R.floorTotal, 1, "地板查詢每輪一次，不是每幀一次")
    checkEq(st.actualSurfaceId, MDADSensor.SURFACE_PAVED, "那一次地板查詢真的用上了")

    -- 對照組：同樣快幀、請求 200 → 完整達成。證明 240 是硬上限而非幀能力上限
    resetWorld()
    st = newSensor(200, 4, 0)
    checkTrue(runRound(st), "對照組完成一輪")
    checkNear(st.effectiveAheadM, 200, 1e-9, "快幀下 200 請求完整達成（240 不是被幀率限住）")
    checkEq(R.cells, LAT_ROWS * 199, "對照組同樣整帶掃滿")
end

-- =====================================================================
-- 情境四：幀率適應
--
-- 契約：每幀額度隨平均幀時放大、最多 3 倍（感知占幀時的比例固定），20–60 FPS 都掃得到 60 FPS
-- 的距離；更慢才縮**有效範圍**。請求（玩家偏好）不因此改小，幀率回來就要看得回去。下限 24m：
-- 再怎麼卡也不能縮成 0 而回報「前方淨空」。名目輪時目標 375ms；低 FPS 的 24m 保底不等於輪時保證。
-- =====================================================================
local function scenarioFrameAdaptation()
    scenario("幀率適應：20–60 FPS 額度放大看得一樣遠、更慢才縮視界、不縮請求、額度有上限；卡頓仍保底 24m")

    -- 20ms/幀（50fps）：額度 floor(56×1.2)＝67 → 2 + 67/14×375/20 ≈ 91.7m（60 FPS 是 92m）
    resetWorld()
    local st = newSensor(200, 20, 0)
    checkTrue(runRound(st), "50fps 完成一輪")
    checkNear(st.effectiveAheadM, affordableFor(20), 1e-9, "50fps 有效範圍≈60 FPS 的 92m（實得 " .. st.effectiveAheadM .. "）")
    checkEq(R.cells, LAT_ROWS * (math.floor(affordableFor(20)) - 1), "有效範圍內整帶掃滿")

    -- 30fps（1000/30ms）：額度放大 2 倍＝112 格 → 2 + 8×375/(1000/30) = 92m，與 60 FPS 同距離
    resetWorld()
    st = newSensor(200, 1000 / 30, 0)
    checkTrue(runRound(st), "30fps 完成一輪")
    checkNear(st.effectiveAheadM, 92, 1e-9, "30fps 有效範圍 92m（舊制固定 56 格只有 47m）")
    checkTrue(R.peakScan > BUDGET and R.peakScan <= budgetFor(1000 / 30),
        "30fps 每幀額度放大到 112 格（實得 " .. R.peakScan .. "）")

    -- 100ms/幀（10fps）：額度到上限 168 格 → 2 + 12×375/100 = 47m
    resetWorld()
    st = newSensor(200, 100, 0)
    checkTrue(runRound(st), "10fps 完成一輪")
    checkNear(st.effectiveAheadM, 47, 1e-9, "10fps 額度到上限後才縮到 47m")
    checkNear(st.requestedAheadM, 200, 1e-9, "請求仍是 200")
    checkEq(R.cells, LAT_ROWS * 46, "47m 帶整帶掃滿")
    checkTrue(R.peakScan <= 3 * BUDGET, "極慢幀單幀額度不超過 3 倍上限（實得 " .. R.peakScan .. "）")

    -- 5 秒的卡頓幀（EWMA 上限 250ms）：2 + 12×375/250 = 20 → 仍是 24m，不是 0、不是負值
    resetWorld()
    st = newSensor(200, 5000, 0)
    checkTrue(runRound(st), "卡頓幀完成一輪")
    checkNear(st.effectiveAheadM, 24, 1e-9, "卡頓幀保底 24m（絕不歸零）")
    checkTrue(st.scanEndS > st.scanS, "終點永遠在起點之前方")

    -- 幀率回來（新 session／新 state）：同一個請求看得回 200
    resetWorld()
    st = newSensor(200, 4, 0)
    checkTrue(runRound(st), "幀率回復後完成一輪")
    checkNear(st.effectiveAheadM, 200, 1e-9, "幀率回來就看得回完整請求")
end

-- 幀時突然變長：可負擔視距每輪最多回縮 4m（2026-09-27 正式服 33 段 eff-regress：一輪縮 9–33m，
-- 前緣瞬間拉近、硬煞帳跟著崩）。仍守每幀額度上限，最後收斂到新的可負擔值。
local function scenarioAffordableShrink()
    scenario("可負擔視距回縮限速：幀時跳高時每輪最多縮 4m、每幀額度不超過上限、最後收斂")
    resetWorld()
    local st = newSensor(200, 20, 0)
    checkTrue(runRound(st), "50fps 完成一輪")
    checkNear(st.effectiveAheadM, affordableFor(20), 1e-9, "起點 ≈91.7m")
    R.frameMs = 60
    st.frameEwmaMs = 60 -- 幀時 EWMA 一口氣跳到 60ms（額度 168 格、可負擔 77m）
    local prev, maxDrop, peak = st.effectiveAheadM, 0, 0
    for _ = 1, 20 do
        checkTrue(runRound(st), "慢幀照樣完成輪")
        local drop = prev - st.effectiveAheadM
        if drop > maxDrop then maxDrop = drop end
        if R.peakScan > peak then peak = R.peakScan end
        prev = st.effectiveAheadM
    end
    checkTrue(maxDrop <= 4 + 1e-9, "每輪最多縮 4m（實得 " .. maxDrop .. "）")
    checkNear(st.effectiveAheadM, 77, 1e-9, "最後收斂到新的可負擔 77m")
    checkTrue(peak <= budgetFor(60), "回縮期間每幀額度不超過上限（實得 " .. peak .. "）")
end

-- =====================================================================
-- 情境五：未載入前緣
--
-- 未載入不是淨空、是不知道：本輪掃到未知前緣就截短（前緣之外沒有安全證明），
-- 但 unloaded／unloadedS 必須跟著完成輪一起交出去。關鍵是**不得棘輪**——
-- 截短只屬於這一輪，chunk 載入後同一個請求要能重新掃遠。
-- =====================================================================
local function scenarioUnloadedFrontier()
    scenario("未載入前緣：截短本輪但保留 unloaded/unloadedS、請求不被棘輪、載入後掃得回去")

    resetWorld()
    W.loadedMaxX = 1021              -- 車前 22m（含）以後未載入
    local st = newSensor(120, 8, 0)
    for round = 1, 2 do
        checkTrue(runRound(st), "第 " .. round .. " 輪完成")
        checkTrue(st.unloaded, "第 " .. round .. " 輪：走廊內有未載入 chunk")
        checkNear(st.unloadedS, 22, 1e-9, "第 " .. round .. " 輪：最近未知前緣弧長")
        checkNear(st.scanEndS, 22, 1e-9, "第 " .. round .. " 輪：本輪截短到未知前緣")
        checkNear(st.effectiveAheadM, 22, 1e-9, "第 " .. round .. " 輪：實掃範圍只到前緣")
        checkNear(st.requestedAheadM, 120, 1e-9, "第 " .. round .. " 輪：請求不被棘輪改小")
        checkEq(st.hardN, 0, "第 " .. round .. " 輪：未載入不當障礙")
        checkEq(R.cells, LAT_ROWS * 21, "第 " .. round .. " 輪：截短的那一列仍整列掃完")
    end

    W.loadedMaxX = nil               -- chunk 載入
    checkTrue(runRound(st), "載入後第 3 輪完成")
    checkFalse(st.unloaded, "載入後不再有未知前緣")
    checkNil(st.unloadedS, "unloadedS 隨之清掉")
    checkNear(st.effectiveAheadM, 120, 1e-9, "同一個請求重新掃到 120m（沒有永久棘輪）")
    checkEq(R.cells, LAT_ROWS * 119, "整帶重新掃滿")
end

-- =====================================================================
-- 情境六：輪內改請求
--
-- 感知距離可以在行進中被改（ESC 選項、速度域前伸）。進行中的那一輪已經用舊範圍
-- 掃了一半：中途改 endS 會生出「一半密一半疏」的快照，而 scanEndS 宣稱的範圍
-- 根本沒被走過。契約是輪首鎖定、下一輪才採用。
-- 同時鎖 scanS/scanEndS 是**絕對弧長**（sNow=30 起跑）。
-- =====================================================================
local function scenarioMidRoundRequest()
    scenario("輪內改感知距離：進行中的輪維持輪首鎖定範圍，下一輪才採用新請求")

    resetWorld()
    local st = newSensor(48, 4, 30)
    resetCounters()
    local done = false
    for _ = 1, 3 do                        -- 3 幀＝12 步，離 47 步還很遠
        if stepOnce(st) then done = true end
    end
    checkFalse(done, "3 幀還沒掃完 47 步的輪")

    st.aheadM = 200                        -- 輪中改請求
    checkTrue(pumpRound(st), "本輪照樣完成")
    checkNear(st.scanEndS, 78, 1e-9, "進行中的輪維持輪首範圍（30+48）")
    checkNear(st.effectiveAheadM, 48, 1e-9, "有效範圍不被輪中改動放大")
    checkNear(st.requestedAheadM, 48, 1e-9, "requestedAheadM 是輪首快照")
    checkNear(st.scanS, 32, 1e-9, "掃描起點是絕對弧長 sNow+2")
    checkEq(R.cells, LAT_ROWS * 47, "沒有因為改請求而多掃或少掃")

    checkTrue(runRound(st), "下一輪完成")
    checkNear(st.requestedAheadM, 200, 1e-9, "下一輪採用新請求")
    checkNear(st.scanEndS, 230, 1e-9, "下一輪終點＝30+200")
    checkEq(R.cells, LAT_ROWS * 199, "新範圍整帶掃滿")
end

-- =====================================================================
-- 情境七：遠處屍堆
--
-- 軟縫點雲只收軟窗（max(40m, 3s 行程)）內的點：遠處成堆的屍體既不能吃掉近端
-- 殭屍的 64 點額度、也不能把 zomOverflow 升起讓近端避讓整個棄權。
-- 減速用的 corpseN／corpseNearS 是另一條訊號，仍看得見整條掃描帶。
-- =====================================================================
local function scenarioDistantCorpses()
    scenario("遠處屍堆不占近端軟避讓額度，減速距離仍可觀察")
    resetWorld()
    putZombie(X0 + 10, Y0)
    for i = 1, 40 do putCorpse(X0 + 100 + i, Y0, 0) end
    local st = newSensor(200, 4, 0)
    checkTrue(runRound(st), "完成長帶掃描")
    checkEq(st.corpseN, 40, "仍看見遠處屍堆")
    checkEq(st.zomN, 1, "只收近端選縫真正會用到的殭屍")
    checkFalse(st.zomOverflow, "遠處屍堆不關掉近端避讓")
    checkTrue(st.corpseNearS > 90 and st.zombieNearS < 20, "遠近兩類保有各自的接近距離")
end

-- =====================================================================
-- 情境八：行進中車輛（會車／跟車）
--
-- 2026-09-24 雙客戶端 E2E：舊制只記「帶內有行進車＋最近弧長」，分不出對向車在自己車道
-- （該照速通過）還是壓到我方車道（該靠右錯開）。契約：每台行進車一筆，(s,l) 區間＝真 OBB
-- 四角在路線局部框的外包；沿路線速度＝兩輪位移／時差（對向負、同向正、首輪 false）；
-- 兩輪沒動（<0.3m）＝靜止＝硬障礙，不進 trf。
-- =====================================================================
local function scenarioTraffic()
    scenario("行進中車輛：OBB (s,l) 區間、沿路線速度正負、首輪無速度、靜止車不進 trf")
    resetWorld()
    -- 最小池向量（Sensor 只用 allocVector3f／releaseVector3f 與 x()/y()）
    BaseVehicle = {
        allocVector3f = function()
            local v = { _x = 0, _y = 0 }
            function v:set(x, y) self._x, self._y = x, y return self end
            function v:x() return self._x end
            function v:y() return self._y end
            return v
        end,
        releaseVector3f = function() end,
    }
    local vehSq = {}
    local function newCar(id, cx, cy, heading)
        local W, L = 1.8, 4.6
        local car = { _class = "BaseVehicle", _x = cx, _y = cy, _h = heading }
        local ext = { x = function() return W end, z = function() return L end, y = function() return 1.5 end }
        local com = { x = function() return 0 end, z = function() return 0 end, y = function() return 0.6 end }
        local script = { getExtents = function() return ext end,
            getCenterOfMassOffset = function() return com end }
        function car:getId() return id end
        function car:getX() return self._x end
        function car:getY() return self._y end
        function car:isStopped() return false end
        function car:getScript() return script end
        function car:getWorldPos(lx, _, lz, out)
            local fx, fy = math.cos(self._h), math.sin(self._h)
            return out:set(self._x + fx * lz - fy * lx, self._y + fy * lz + fx * lx)
        end
        return car
    end
    -- 車身蓋到的格登記 getVehicleContainer（粗判：格心落在 OBB 外擴半格內）
    local function place(car)
        for k, v in pairs(vehSq) do
            if v == car then W.sq[k]._veh, vehSq[k] = nil, nil end
        end
        for gx = math.floor(car._x - 4), math.floor(car._x + 4) do
            for gy = math.floor(car._y - 3), math.floor(car._y + 3) do
                local dx, dy = gx + 0.5 - car._x, gy + 0.5 - car._y
                local fx, fy = math.cos(car._h), math.sin(car._h)
                if math.abs(dx * fx + dy * fy) <= 2.8 and math.abs(-dx * fy + dy * fx) <= 1.4 then
                    local sq = squareAt(gx + 0.5, gy + 0.5)
                    sq._veh = car
                    function sq:getVehicleContainer() return self._veh end
                    vehSq[key(gx, gy)] = car
                end
            end
        end
    end
    -- 對向車（朝 −X）在右車道外側 l=−2、s=30；同向車（朝 +X）在 l=+2、s=20；靜止車 l=0、s=45
    local on = newCar(1, X0 + 30, Y0 - 2, math.pi)
    local lead = newCar(2, X0 + 20, Y0 + 2, 0)
    local parked = newCar(3, X0 + 45, Y0, 0)
    place(on); place(lead); place(parked)
    local st = newSensor(80, 4, 0)
    checkTrue(runRound(st), "第一輪完成")
    checkEq(st.trfN, 3, "三台首次看到都先當行進中（還沒有位移可判靜止）")
    -- 1013a 他車首見佇列：每台第一次掃到排一筆（車心距離、停著與否），之後的輪、reset 後都不再排。
    -- 違規證明：用 vehFirstMs 的「每段連續目擊」當首見＝(once) 紅；距離改用弧長＝(dist) 紅。
    checkEq(st.fsN, 3, "1013a (first) 三台各排一筆首見")
    local d45 = nil
    for k = 1, st.fsN do if math.abs(st.fsD[k] - 45) < 1e-6 then d45 = k end end
    checkTrue(d45 ~= nil and st.fsP[d45] == false, "1013a (dist) 停著那台首見距離＝車心直線 45m、首輪判行進")
    local d30 = false
    for k = 1, st.fsN do if math.abs(st.fsD[k] - math.sqrt(30 * 30 + 2 * 2)) < 1e-6 then d30 = true end end
    checkTrue(d30, "1013a (dist) 對向車首見距離＝車心直線（含橫向 2m）")
    st.fsN = 0 -- Driver collectPhys 取走
    local function entry(sMid)
        for i = 1, st.trfN do
            if math.abs((st.trfS0[i] + st.trfS1[i]) * 0.5 - sMid) < 1 then return i end
        end
    end
    local i = entry(30)
    checkTrue(i ~= nil and st.trfVs[i] == false, "首輪沒有速度（false，不是 0）")
    if i then
        checkNear(st.trfS0[i], 30 - 2.3, 1e-6, "對向車 s 區間＝車心 ± 半車長")
        checkNear(st.trfS1[i], 30 + 2.3, 1e-6, "對向車 s 區間上界")
        checkNear(st.trfL0[i], -2.9, 1e-6, "對向車 l 區間＝車心 ± 半車寬")
        checkNear(st.trfL1[i], -1.1, 1e-6, "對向車 l 區間上界")
    end
    -- 下一輪：對向車往 −X 走 3m、同向車往 +X 走 2m、停著的不動
    on._x, lead._x = on._x - 3, lead._x + 2
    place(on); place(lead)
    checkTrue(runRound(st), "第二輪完成")
    checkEq(st.trfN, 2, "靜止車（兩輪位移 <0.3m）改走硬障礙，不再是 trf")
    checkEq(st.fsN, 0, "1013a (once) 第二輪同三台不再排首見")
    local io, il = entry(27), entry(22)
    checkTrue(io ~= nil and st.trfVs[io] < -5 and st.trfVs[io] > -20,
        "對向車沿路線速度為負（實得 " .. show(io and st.trfVs[io]) .. "）")
    checkTrue(io ~= nil and math.abs(st.trfVl[io]) < 1e-6, "對向車沒有橫向速度")
    checkTrue(il ~= nil and st.trfVs[il] > 3 and st.trfVs[il] < 15,
        "同向車沿路線速度為正（實得 " .. show(il and st.trfVs[il]) .. "）")
    checkTrue(st.hardN > 0, "靜止車進入硬障礙點雲")
    MDADSensor.reset(st)
    on._x = on._x - 3
    place(on)
    checkTrue(runRound(st), "1013a reset 後再一輪完成")
    checkEq(st.fsN, 0, "1013a (once) reset（換路線）後同一台也不再算首見")
    BaseVehicle = nil
end

-- 2026-10-01 E2E 會車量測：位移估速要等第二輪（首見 62–71m、有速度已 53–68m），MP 遠端插值初期
-- 還高估 50–180%。改用車自己的線速度：首輪就有、而且是真值；線速度≈0（剛進同步範圍）照舊退回位移估速。
-- 違規證明：拿掉線速度＝首輪 false 紅；門檻改 0＝剛同步（0 速）也被當成已知 0 紅。
local function scenarioTrafficVelocity()
    scenario("行進中車輛：首輪就用車自己的線速度（對向負、同向正）；線速度≈0 仍當未知")
    resetWorld()
    BaseVehicle = {
        allocVector3f = function()
            local v = { _x = 0, _y = 0, _z = 0 }
            function v:set(x, y) self._x, self._y = x, y return self end
            function v:x() return self._x end
            function v:y() return self._y end
            function v:z() return self._z end
            return v
        end,
        releaseVector3f = function() end,
    }
    local function newCar(id, cx, cy, heading, vx, vy)
        local W, L = 1.8, 4.6
        local car = { _x = cx, _y = cy, _h = heading, _vx = vx, _vy = vy }
        local ext = { x = function() return W end, z = function() return L end, y = function() return 1.5 end }
        local com = { x = function() return 0 end, z = function() return 0 end, y = function() return 0.6 end }
        local script = { getExtents = function() return ext end,
            getCenterOfMassOffset = function() return com end }
        function car:getId() return id end
        function car:getX() return self._x end
        function car:getY() return self._y end
        function car:isStopped() return self._stopped == true end
        function car:getDriver() return self._driver end
        function car:getScript() return script end
        function car:getWorldPos(lx, _, lz, out)
            local fx, fy = math.cos(self._h), math.sin(self._h)
            return out:set(self._x + fx * lz - fy * lx, self._y + fy * lz + fx * lx)
        end
        -- Bullet 的 y 是上軸：世界平面速度在 x／z（同 Driver sampleVelocity）
        function car:getLinearVelocity(out) out._x, out._y, out._z = self._vx, 0, self._vy end
        return car
    end
    -- 14＝有人駕駛、剛進同步範圍（速度讀 0、isStopped）；15＝路邊停的車（沒人、isStopped）
    local driven = newCar(14, X0 + 50, Y0, math.pi, 0, 0)
    driven._stopped, driven._driver = true, {}
    local parked = newCar(15, X0 + 60, Y0 + 3, 0, 0, 0)
    parked._stopped = true
    -- 17＝別人拖著的掛車（1001i E2E 雙拖車會車）：遠端車的 getCurrentSpeedKmHour 只在駕駛是遠端玩家時回真值，
    -- 掛車沒有駕駛＝恆讀 0＝isStopped 恆真（BaseVehicle.java:4303-4316），但線速度已同步。違規證明：isStopped
    -- 不看線速度就把行進中的掛車當成停車（首見那輪就繞它、承諾線佔住車道，會車只能貼著過）即紅。
    local trailer = newCar(17, X0 + 76, Y0 - 2, math.pi, -11, 0)
    trailer._stopped = true
    -- 16＝剛同步那一幀線速度跳位（1001f：E2E 讀到 832 km/h＝231 m/s）
    for _, car in ipairs({ newCar(11, X0 + 30, Y0 - 2, math.pi, -12, 0.5), newCar(12, X0 + 20, Y0 + 2, 0, 9, 0),
            newCar(13, X0 + 40, Y0 + 2, math.pi, -0.3, 0), driven, parked,
            newCar(16, X0 + 70, Y0 - 2, math.pi, -231, 0), trailer }) do
        for gx = math.floor(car._x - 3), math.floor(car._x + 3) do
            for gy = math.floor(car._y - 1), math.floor(car._y + 1) do
                local sq = squareAt(gx + 0.5, gy + 0.5)
                sq._veh = car
                function sq:getVehicleContainer() return self._veh end
            end
        end
    end
    local st = newSensor(80, 4, 0)
    checkTrue(runRound(st), "第一輪完成")
    local function entry(sMid)
        for i = 1, st.trfN do
            if math.abs((st.trfS0[i] + st.trfS1[i]) * 0.5 - sMid) < 1 then return i end
        end
    end
    local io, il, iz = entry(30), entry(20), entry(40)
    checkTrue(io ~= nil and st.trfVs[io] == -12, "對向車首輪就有沿路線速度（實得 " .. show(io and st.trfVs[io]) .. "）")
    checkTrue(io ~= nil and st.trfVl[io] == 0.5, "對向車首輪就有橫向速度")
    checkTrue(il ~= nil and st.trfVs[il] == 9, "同向車首輪就有沿路線速度（實得 " .. show(il and st.trfVs[il]) .. "）")
    checkTrue(iz ~= nil and st.trfVs[iz] == false, "線速度≈0（剛進同步範圍）仍當未知，不當成停著的 0")
    local ig = entry(70)
    checkTrue(ig ~= nil and st.trfVs[ig] == false,
        "線速度 231 m/s（剛同步那一幀的跳位）：當速度未知、照樣進 trf（實得 " .. show(ig and st.trfVs[ig]) .. "）")
    local id = entry(50)
    checkTrue(id ~= nil and st.trfVs[id] == false,
        "有人駕駛、速度還讀 0 的車：當行進中（速度未知），不當停在路中間的車去繞")
    checkEq(entry(60), nil, "沒人駕駛的停車照舊是硬障礙，不進 trf")
    local it = entry(76)
    checkTrue(it ~= nil and st.trfVs[it] == -11,
        "別人拖著的掛車（isStopped 恆真、線速度已同步）：當行進車（實得 " .. show(it and st.trfVs[it]) .. "）")
    local function hardNear(wx)
        for i = 1, st.hardN do
            if math.abs(st.hardX[i] - wx) < 3 then return true end
        end
        return false
    end
    checkFalse(hardNear(X0 + 50), "有人駕駛的車暖機窗內不進硬障礙點雲")
    checkTrue(hardNear(X0 + 60), "路邊停車進硬障礙點雲")
    checkFalse(hardNear(X0 + 76), "行進中的遠端掛車不進硬障礙點雲")
    -- 首見 1.5 秒後還是 0 速、沒動：真的停著（等紅燈），照舊當硬障礙
    R.now = R.now + 2000
    checkTrue(runRound(st), "暖機窗過後再掃一輪")
    checkEq(entry(50), nil, "暖機窗過後仍沒動的有人駕駛車：不再當行進車")
    checkTrue(hardNear(X0 + 50), "暖機窗過後仍沒動的有人駕駛車：進硬障礙點雲")
    BaseVehicle = nil
end

-- =====================================================================
-- 情境九：斜向路線每輪都看得到每隻殭屍（0925 E2E zombie-sp turn：彎心殭屍每隔一兩輪消失，
-- 軟縫在閃／不閃間來回跳）。1m×1m 取樣點陣一旋轉就會漏格，漏哪格隨起點相位變；非軸對齊步
-- 改 0.5m 細取樣後，任何相位都要一隻不漏。違規證明：細取樣關掉（恆用 1m）即紅。
-- =====================================================================
local function scenarioDiagonalCoverage()
    scenario("斜向 45° 路線：各起點相位下帶內殭屍每輪都收得到")
    local h = math.pi / 4
    local c, sn = math.cos(h), math.sin(h)
    local keep = { x = PROFILE.x, y = PROFILE.y, segH = PROFILE.segH }
    PROFILE.x = { X0, X0 + ROUTE_LEN * c }
    PROFILE.y = { Y0, Y0 + ROUTE_LEN * sn }
    PROFILE.segH = { h, h }
    local N, missedRounds = 0, 0
    for _, phase in ipairs({ 0, 0.13, 0.29, 0.41, 0.57, 0.73, 0.88 }) do
        resetWorld()
        local st = newSensor(120, 4, phase)
        N = 0
        for i = 1, 24 do
            -- 固定的偽隨機 (s, l)：s 6..36、l −4..4（右側為正，法向 (−sin h, cos h)）
            local sAt = 6 + (i * 7.31) % 30
            local lAt = -4 + (i * 3.17) % 8
            putZombie(X0 + sAt * c - lAt * sn, Y0 + sAt * sn + lAt * c)
            N = N + 1
        end
        runRound(st)
        if st.zomN ~= N then missedRounds = missedRounds + 1 end
    end
    checkEq(missedRounds, 0, "七個起點相位都收到全部 24 隻（漏收的輪數）")
    PROFILE.x, PROFILE.y, PROFILE.segH = keep.x, keep.y, keep.segH
    resetWorld()
end

-- =====================================================================
-- 彎道外側覆蓋（1222a，正式服 0.43.0 事故路口：6 m 路 90° 左彎彎外的路障，車每前進 0.3 m 就有一輪掃不到，
-- 承諾與加長的線都在掃不到的那一輪通過）：站距以路線中心量，彎外兩站之間的實際距離是 1＋|l|/R 倍，固定步長
-- 會漏格，漏哪格隨輪首起點的小數位變。這裡用真圓角剖面、真 Sensor 跑 100 個起點相位：掃描帶核心（帶緣內縮
-- 1.2 m）裡的每一格每一輪都要查到；**從沒查到的格也算漏**（只比「時有時無」會漏掉整格掃不到的情況）。
-- 違規證明：弧段步長拿掉＝全部紅；只看本段不看下一段＝(entry) 紅；帶心不算進外緣＝(left) 紅。
-- =====================================================================

local function scenarioArcCoverage()
    scenario("1222a 彎道外側：任何起點相位，掃描帶裡的每一格每一輪都查得到")
    local keep, oldGet = PROFILE, W.cell.getGridSquare
    local vp = { valid = true, geometryValid = true, halfW = 0.815, halfL = 2.06, rMin = 2.8,
        wheelbase = 2.6, delta0Safe = 0.72, deltaVSafe = 0.24, maxSpeed = 120 }
    local function build(pts, w)
        local ws, ss = {}, {}
        for i = 1, #pts / 2 - 1 do ws[i], ss[i] = w, "paved" end
        local p = assert(MDADFollower.begin({ pts = pts, segWidth = ws, segSurface = ss }, 120, 4, vp))
        while not MDADFollower.stepBuild(p, 100000) do end
        return p
    end
    local function arcRange(p)
        local a, b
        for i = 1, p.n - 1 do
            if p.segKind[i] == MDADDynamics.SEG_ARC then a = a or i; b = i + 1 elseif a then break end
        end
        return a, b
    end
    -- 回傳核心帶裡漏過的格數與最差那格的命中率；at＝固定的輪首弧長（nil＝100 個相位）
    local function gaps(p, bias, level, at)
        local ia, ib = arcRange(p)
        assert(ia, "剖面沒有圓角弧")
        local sa, sb = p.s[ia], p.s[ib]
        local half = level == 2 and 19.5 or (level == 1 and 13.5 or 6.5)
        local eff = level > 0 and 0 or bias
        local hits, gen = {}, 0
        function W.cell:getGridSquare(gx, gy, z)
            local h = hits[gx * KEY_MUL + gy]
            if h == nil then h = { n = 0, g = 0 }; hits[gx * KEY_MUL + gy] = h end
            if h.g ~= gen then h.g, h.n = gen, h.n + 1 end
            return oldGet(self, gx, gy, z)
        end
        PROFILE = p
        local rounds = at and 1 or 100
        for k = 1, rounds do
            gen = k
            resetWorld()
            local st = newSensor(120, 4, at or sa - 30 - (k - 1) * 0.01)
            st.scanBias = bias
            if level > 0 then st.wideReq, st.wideLevelReq = "stop", level end
            assert(runRound(st) and st.scanEndS > sb + 15, "這一輪沒掃過弧後 15 m")
        end
        W.cell.getGridSquare = oldGet
        PROFILE = keep
        local bad, worst = 0, 1
        local cx, cy = math.floor(p.x[ia]), math.floor(p.y[ia])
        for gx = cx - 40, cx + 40 do for gy = cy - 40, cy + 40 do
            local px, py = gx + 0.5, gy + 0.5
            local bd, bl, bs, bi, bu = 1e18, 0, 0, 0, 0
            for i = 1, p.n - 1 do
                local ax, ay, dx, dy = p.x[i], p.y[i], p.x[i + 1] - p.x[i], p.y[i + 1] - p.y[i]
                local l2 = dx * dx + dy * dy
                local u = l2 > 0 and math.max(0, math.min(1, ((px - ax) * dx + (py - ay) * dy) / l2)) or 0
                local ex, ey = px - ax - dx * u, py - ay - dy * u
                local d2 = ex * ex + ey * ey
                if d2 < bd then
                    bd, bl, bs, bi, bu = d2, -ex * math.sin(p.segH[i]) + ey * math.cos(p.segH[i]), p.s[i] + u * p.segLen[i], i, u
                end
            end
            -- 最近點落在弧的頂點上＝彎外的楔形區，也算核心帶；弧以外的折點不算
            local wedge = (bu == 0 or bu == 1) and bi >= ia and bi < ib
            if wedge then bl = bl < 0 and -math.sqrt(bd) or math.sqrt(bd) end
            if bs > sa - 15 and bs < sb + 12 and math.abs(bl - eff) <= half - 1.2
                    and (wedge or math.abs(math.abs(bl) - math.sqrt(bd)) < 1e-6) then
                local h = hits[gx * KEY_MUL + gy]
                local r = (h and h.n or 0) / rounds
                if r < 1 then
                    bad = bad + 1
                    if r < worst then worst = r end
                end
            end
        end end
        return bad, worst, hits
    end
    local left = build({ 13480, 1552, 13400, 1552, 13361, 1552, 13361, 1601, 13280, 1601 }, 6)
    local right = build({ 13480, 1552, 13400, 1552, 13361, 1552, 13361, 1503, 13280, 1503 }, 6)
    local tight = build({ 13480, 1552, 13400, 1552, 13361, 1552, 13361, 1601, 13280, 1601 }, 4.4)
    local broad = build({ 13480, 1552, 13400, 1552, 13361, 1552, 13361, 1601, 13280, 1601 }, 12)
    local cases = {
        { "(left) 6 m 路左彎、靠右 1.5", left, 1.5, 0 }, { "(left-0) 6 m 路左彎、置中", left, 0, 0 },
        { "(right) 6 m 路右彎、偏左 1.5", right, -1.5, 0 }, { "(tight) 4.4 m 路小圓角", tight, 1, 0 },
        { "(broad) 12 m 路大圓角", broad, 2, 0 }, { "(stay) 停留繞行、帶心偏外 6 m", left, 6, 0 },
        { "(wide1) 寬帶一級", left, 0, 1 }, { "(wide2) 寬帶二級、小圓角", tight, 0, 2 },
    }
    -- 拖車改寫弧（0.5 m 一點、弧長不整除時夾著短直段）：真的 bendPlan → shape → Follower
    local tow = { L2 = 2.13, hitchToRear = 3.2, halfW = 0.68, trailLen = 5.1 }
    local pts, w8, ss = { 100, 100, 180, 100, 180, 180 }, { 8, 8 }, { "paved", "paved" }
    for R = 4, 10, 2 do
        local plan = assert(MDADTrailer.bendPlan(MDADTrailer.cornerOf(100, 100, 180, 100, 180, 180, 8, 8), tow, 0.79, 4, R))
        local bent = assert(MDADTrailer.shape({ pts = pts, segWidth = w8, segSurface = ss }, tow, 0.79, 4, nil, { [2] = R }))
        local p = assert(MDADFollower.begin(bent, 120, 4, vp))
        while not MDADFollower.stepBuild(p, 100000) do end
        for level = 0, 2 do
            cases[#cases + 1] = { "(tow) 拖車改寫弧 R" .. plan.R .. " 帶寬 " .. level .. " 級", p, 0, level }
        end
    end
    local crash
    for i, c in ipairs(cases) do
        local bad, worst, hits = gaps(c[2], c[3], c[4])
        if i == 1 then crash = hits[13366 * KEY_MUL + 1548] end
        checkEq(bad, 0, c[1] .. "：漏過的格數（最差命中率 " .. string.format("%.2f", worst) .. "）")
    end
    checkEq(crash and crash.n, 100, "(crash) 事故路障那一格：100 個相位都查得到")
    -- (entry) 剛好有一站踩在弧起點：弧前那一站就要縮短步長（下一段是弧，比較含等號）
    local bend = build({ 13480, 1552, 13400, 1552, 13361, 1552, 13319, 1594 }, 4.4)
    checkEq((gaps(bend, 0, 2, bend.s[arcRange(bend)] - 30)), 0, "(entry) 取樣站剛好踩在弧起點")
end

-- =====================================================================
-- 動物與車外的其他玩家（1005 soft）：IsoAnimal 先於 IsoPlayer 判（繼承關係）、體重分大小、
-- 死亡／被抱著／在車上不收、讀不到體重當大型；玩家排除死亡與在車上（含自己這台的駕駛）。
-- 不得列舉 cell 的全域動物清單（getAnimals 每次掃整個 objectList 並新建 LinkedList）。
-- =====================================================================
local function scenarioAnimalsPlayers()
    scenario("動物／玩家軟避讓：種類、大小門檻、排除條件、帶內計數與最近弧長、槽重用")
    resetWorld()
    local cellAnimals = W.cell.getAnimals
    W.cell.getAnimals = function() error("不得列舉全域動物清單") end
    W.cell.getObjectList = function() error("不得列舉全域物件清單") end
    local function putAnimal(sAt, lAt, opt)
        local wx, wy = X0 + sAt, Y0 + lAt
        local a = { _class = "IsoAnimal", _isa = { IsoPlayer = true, IsoGameCharacter = true },
            getX = function() return wx end, getY = function() return wy end,
            isDead = function() return opt.dead == true end,
            getVehicle = function() return opt.veh end,
            isHeld = function() return opt.held == true end }
        if opt.kg ~= nil then
            a.getData = function() return { getWeight = function() return opt.kg end } end
        end
        squareAt(wx, wy)._mov:add(a)
    end
    local function putPlayer(sAt, lAt, opt)
        local p = { _class = "IsoPlayer", _isa = { IsoGameCharacter = true }, x = X0 + sAt, y = Y0 + lAt }
        function p:getX() return self.x end
        function p:getY() return self.y end
        function p:isDead() return opt.dead == true end
        function p:getVehicle() return opt.veh end
        squareAt(p.x, p.y)._mov:add(p)
        return p
    end
    local big = MDADSensor.ANIMAL_BIG_KG
    putAnimal(10.5, 0.4, { kg = big + 280 })           -- 牛／羊級：大型
    putAnimal(14.5, -1.2, { kg = big - 17 })           -- 雞／兔級：小型
    putAnimal(16.5, 1.6, { kg = big })                 -- 剛好門檻：大型（< 門檻才算小）
    putAnimal(18.5, 0.2, { kg = 300, dead = true })    -- 死亡：不收（屍體另走 IsoDeadBody）
    putAnimal(19.5, -0.4, { kg = 3, held = true })     -- 被抱著：不收
    putAnimal(20.5, 0.6, { kg = 300, veh = {} })       -- 在車上（拖車）：不收
    putAnimal(21.5, -2.4, {})                          -- 讀不到體重（無 getData）：當大型
    local walker = putPlayer(22.5, 1.0, {})            -- 步行玩家：收
    putPlayer(24.5, -1.0, { veh = {} })                -- 別台車上的玩家：不收
    putPlayer(26.5, 0.0, { veh = VEH })                -- 自己這台的駕駛：不收
    putPlayer(28.5, 0.5, { dead = true })              -- 死亡玩家：不收
    putZombie(X0 + 30.5, Y0 + 0.3)
    putCorpse(X0 + 32.5, Y0 - 0.5, 0)
    local st = newSensor(60, 4, 0)
    checkTrue(runRound(st), "完成一輪")
    -- 大 2（10.5、16.5）＋無資料 1（21.5）、小 1、玩家 1、殭屍 1、屍體兩端 2
    checkEq(st.zomN, 8, "軟避讓點數＝3 大型＋1 小型＋1 玩家＋1 殭屍＋屍體 2 端")
    local kinds = {}
    for i = 1, st.zomN do kinds[st.zomKind[i]] = (kinds[st.zomKind[i]] or 0) + 1 end
    checkEq(kinds.animal, 3, "大型動物槽數（含讀不到體重）")
    checkEq(kinds.small, 1, "小型動物槽數")
    checkEq(kinds.player, 1, "步行玩家槽數（排除在車上／自己／死亡）")
    checkEq(kinds.zombie, 1, "殭屍仍標 zombie（動物判斷不影響殭屍）")
    checkEq(kinds.corpse, 2, "屍體兩端標 corpse")
    for i = 1, st.zomN do
        local k = st.zomKind[i]
        if k == "corpse" then
            checkTrue(st.zomIsCorpse[i] == true, "屍體槽 zomIsCorpse=true")
        else
            checkTrue(st.zomIsCorpse[i] == false, k .. " 槽 zomIsCorpse=false")
        end
        if math.abs(st.zomS[i] - 14.5) < 1e-6 then checkEq(k, "small", "s=14.5 的輕動物＝small") end
        if math.abs(st.zomS[i] - 10.5) < 1e-6 then checkEq(k, "animal", "s=10.5 的重動物＝animal（不是 player）") end
        if math.abs(st.zomS[i] - 22.5) < 1e-6 then checkEq(k, "player", "s=22.5＝player") end
    end
    -- 帶內（±3）計數與最近弧長：21.5／−2.4 也在帶內
    checkEq(st.animalN, 3, "帶內大型動物數")
    checkEq(st.smallN, 1, "帶內小型動物數")
    checkEq(st.playerN, 1, "帶內玩家數")
    checkEq(st.zombieN, 1, "zombieN 不含動物與玩家")
    checkNear(st.animalNearS, 10.5, 0.51, "大型動物最近弧長（取樣步弧長）")
    checkNear(st.smallNearS, 14.5, 0.51, "小型動物最近弧長")
    checkNear(st.playerNearS, 22.5, 0.51, "玩家最近弧長")
    -- 玩家走動：第二輪有橫向速度（同物件為鍵，與殭屍同一套）
    walker.y = walker.y - 0.5
    R.now = R.now + 500
    runRound(st)
    local vlP = nil
    for i = 1, st.zomN do if st.zomKind[i] == "player" then vlP = st.zomVl[i] end end
    checkTrue(vlP ~= nil and vlP < -0.2, "走動的玩家有橫向速度（往 −l 走）：" .. tostring(vlP))
    -- 槽重用：只剩一隻殭屍時，第一槽種類必須被覆寫，各類計數歸零
    resetWorld()
    putZombie(X0 + 10.5, Y0 + 0.4)
    runRound(st)
    checkEq(st.zomN, 1, "只剩殭屍：一點")
    checkEq(st.zomKind[1], "zombie", "重用槽的種類被覆寫成 zombie")
    checkEq(st.animalN, 0, "動物計數歸零")
    checkEq(st.playerN, 0, "玩家計數歸零")
    checkNil(st.animalNearS, "動物最近弧長歸 nil")
    checkNil(st.playerNearS, "玩家最近弧長歸 nil")
    -- reset 也清
    resetWorld()
    putPlayer(12.5, 0.0, {})
    runRound(st)
    checkEq(st.playerN, 1, "reset 前：有玩家")
    MDADSensor.reset(st)
    checkEq(st.playerN, 0, "reset 清玩家數")
    checkNil(st.playerNearS, "reset 清玩家最近弧長")
    checkEq(st.stopN, 0, "reset 清停等目標筆數")
    -- 停等目標另存：殭屍佔滿 64 點陣（zomOverflow）後再遇到的玩家，仍留座標
    resetWorld()
    for k = 1, 70 do putZombie(X0 + 8.5 + k * 0.001, Y0 - 1.2) end
    putPlayer(20.5, 0.3, {})
    runRound(st)
    checkTrue(st.zomOverflow == true, "殭屍佔滿軟避讓點陣")
    checkEq(st.stopN, 1, "停等目標另存：溢出後的玩家仍收")
    checkEq(st.stopKind[1], "player", "停等目標種類＝player")
    checkNear(st.stopS[1], 20.5, 1e-6, "停等目標弧長")
    checkNear(st.stopL[1], 0.3, 1e-6, "停等目標橫向")
    checkFalse(st.stopOverflow, "停等目標沒溢出")
    -- 停等目標上限：STOP_MAX 隻小動物後的大型動物與玩家收不下 → stopOverflow、第一個收不下的弧長、最重要的種類
    resetWorld()
    for k = 1, MDADSensor.STOP_MAX do putAnimal(9.5 + k * 0.001, 0.5, { kg = 3 }) end
    putAnimal(20.5, -0.5, { kg = 300 })
    putPlayer(25.5, 0.2, {})
    runRound(st)
    checkEq(st.stopN, MDADSensor.STOP_MAX, "停等目標收滿上限")
    checkTrue(st.stopOverflow == true, "停等目標收不下＝stopOverflow")
    checkNear(st.stopOverS, 20.5, 0.51, "stopOverS＝第一個收不下的弧長（取樣步）")
    checkEq(st.stopOverKind, "player", "stopOverKind＝收不下的之中最重要的種類（玩家 > 大型 > 小型）")
    -- 下一輪沒有目標：溢出旗標與筆數換手歸零（雙緩衝）
    resetWorld()
    runRound(st)
    checkEq(st.stopN, 0, "下一輪沒有目標：stopN 歸零")
    checkFalse(st.stopOverflow, "下一輪沒有目標：stopOverflow 歸 false")
    checkNil(st.stopOverS, "下一輪沒有目標：stopOverS 歸 nil")
    -- reset 清溢出
    for k = 1, MDADSensor.STOP_MAX + 1 do putAnimal(9.5 + k * 0.001, 0.5, { kg = 300 }) end
    runRound(st)
    checkTrue(st.stopOverflow == true, "reset 前：停等目標溢出")
    MDADSensor.reset(st)
    checkTrue(st.stopOverflow == false and st.stopN == 0 and st.stopOverS == nil, "reset 清停等目標溢出")
    W.cell.getAnimals, W.cell.getObjectList = cellAnimals, nil
    resetWorld()
end

-- issue #17：玩家往車道走。別的電腦上的玩家讀最新封包（getPlayerInfo，Java Float 物件），看他往哪邊走；看人的範圍放寬到整條掃描帶。
-- 違規證明（temp/vp_issue17.py）：不轉數字＝(float) 紅；門檻改 2 公分＝(first) 紅；看外推位置的前後差＝(away) 紅；看面向＝當掉；
-- 不記住＝(keep) 紅；離開再回來沿用舊位置＝(gap) 紅；單人遊戲或本機玩家也讀封包＝當掉；範圍不放寬、帶外也收動物殭屍＝(band) 紅；帶外的人進點陣＝(band-only) 紅；
-- 帶外不限名額＝(crowd) 紅；帶內帶外共用名額＝(mix) 紅；reset 不清＝(reset) 紅；離開的人留著＝(gone) 紅；傳送的位移當速度＝(jump) 紅；
-- 斷線時外推停住還算走＝(frozen) 紅；方向存成對路線的投影＝(curve) 紅；下車後的第一個封包算走＝(exit) 紅；本機玩家也套下車判斷＝(local) 紅；沒收過封包也照讀＝(npc) 紅。
local function scenarioPlayerWalk()
    scenario("issue #17 玩家往車道走：封包讀法、走向、記住 1 秒、看人範圍、名額")
    resetWorld()
    local oldClient, oldInfo = isClient, getPlayerInfo
    local function float(v) return setmetatable({}, { __tostring = function() return tostring(v) end }) end
    -- x,l＝畫面上的位置；rl/tl＝封包、外推的橫向；tx＝外推的縱向。座標量自路線起點、右為正
    local function ped(x, l)
        local p = { _class = "IsoPlayer", x = x, l = l, rl = l, tl = l, rx = x, tx = x }
        function p:getX() return X0 + self.x end
        function p:getY() return Y0 + self.l end
        function p:isDead() return false end
        function p:getVehicle() return nil end
        function p:isRemote() return self.here ~= true end
        function p:getForwardDirectionX() error("(face) 不能看角色面向") end
        p.getForwardDirectionY, p.isPlayerMoving = p.getForwardDirectionX, p.getForwardDirectionX
        return p
    end
    isClient = function() return true end
    getPlayerInfo = function(p)
        return { X = float(X0 + p.x), Y = float(Y0 + p.l), RealX = float(X0 + p.rx), RealY = float(Y0 + p.rl),
            TargetX = float(X0 + p.tx), TargetY = float(Y0 + p.tl) }
    end
    local st = newSensor(60, 4, 0)
    local now = 1000000
    local function go(p, dt)
        now = now + (dt or 16)
        return (MDADSensor.playerGo(st, p, 0, 1, now))
    end
    local function packet(p, rl, tl) p.rl, p.tl = rl, tl or rl end

    local p = ped(20, -4.5)
    local x, y = MDADSensor.playerNow(p)
    checkTrue(type(x) == "number" and type(y) == "number", "(float) 封包的 Java Float 轉成 Lua 數字")
    checkEq(go(p), 0, "(stand) 剛看到、站著")
    checkEq(go(p, 5000), 0, "(stand) 一直站著")
    go(p)
    packet(p, -4.485)
    checkTrue(go(p) > 0.9, "(first) 起走的第一個封包只動 1.5 公分也算往右走")
    checkTrue(go(p, 900) > 0.9, "(keep) 停下 0.9 秒內還算在走")
    checkEq(go(p, 110), 0, "(keep) 滿 1 秒沒有新動作：不算在走")
    packet(p, -4.2, -3.6)
    checkTrue(go(p) > 0.9, "(extra) 有外推：往外推的方向走")
    -- 往外走：外推位置在封包外側；新封包一到，外推往回修正 6 公分
    packet(p, -4.4, -5.0)
    checkTrue(go(p) < -0.9, "(away) 換方向往外走，馬上改判")
    packet(p, -4.6, -4.94)
    checkTrue(go(p) < -0.9, "(away) 外推位置往回修正，不能看成走進來")
    -- 沿路走、斜著走、傳送
    p = ped(30, 4.5)
    go(p)
    p.rx, p.tx = 30.5, 31.3
    checkEq(go(p), 0, "(along) 沿著路走")
    p.rx, p.tx, p.tl = 30.8, 31.4, 4.3
    checkEq(go(p), 0, "(along) 沿著路走、偏 18 度以內")
    p = ped(30, 4.5)
    go(p)
    packet(p, 0.5)
    checkEq(go(p), 0, "(jump) 一次移 4 公尺是傳送，不算走")
    packet(p, 0.45)
    checkTrue(go(p) < -0.9, "(jump) 傳送後照新位置繼續看")
    -- 斷線：外推停在半路，與封包位置一直差同一段
    p = ped(30, -4.5)
    go(p)
    packet(p, -4.3, -2.6)
    checkTrue(go(p) > 0.9 and go(p, 900) > 0.9, "(frozen) 外推停住 1 秒內還算在走")
    checkEq(go(p, 110), 0, "(frozen) 外推停住滿 1 秒：不算在走")
    -- 彎道：剛在弧段看到他沿著出彎方向走，到了直路上他就是沿路走
    p = ped(30, -4.5)
    MDADSensor.playerGo(st, p, -0.7071, 0.7071, now)
    p.rx, p.tx = 29.5, 28.7
    checkTrue(MDADSensor.playerGo(st, p, -0.7071, 0.7071, now + 16) > 0.7, "(curve) 前置：弧段上看起來往旁邊")
    checkEq(MDADSensor.playerGo(st, p, 0, 1, now + 32), 0, "(curve) 同一段位移，直路上是沿路走")
    -- 下車：封包停在車的中心，第一個走路封包跳到他站著的車門旁；走路的人畫面還沒跟上，跳同樣距離就是走
    p = ped(30, -4.5)
    packet(p, -5.7)
    go(p)
    packet(p, -4.5)
    checkEq(go(p), 0, "(exit) 下車站在車門旁：不算走")
    p = ped(30, -5.7)
    go(p)
    packet(p, -4.5)
    checkTrue(go(p) > 0.9, "(exit) 走了同樣距離：算走")
    -- 離開掃描帶一陣子、換個位置回來站著
    p = ped(30, -6.4)
    go(p)
    packet(p, -4.5)
    checkEq(go(p, 3000), 0, "(gap) 3 秒沒看到、回來站在別處：不算在走")
    -- 自己這台電腦的玩家（分割畫面）與單人遊戲：沒有封包，看實際位移
    local info = getPlayerInfo
    getPlayerInfo = function() error("(solo) 不讀封包") end
    p = ped(30, -4.5)
    p.here = true
    go(p)
    p.l = -4.47
    checkTrue(go(p) > 0.9, "(local) 自己這台電腦的玩家：看實際位移")
    p = ped(30, -4.5)
    p.here = true
    go(p)
    p.l = -3.9
    checkTrue(go(p, 300) > 0.9, "(local) 兩次之間走了 0.6 公尺也算走")
    isClient = function() return false end
    p = ped(30, -4.5)
    p.isRemote = nil
    go(p)
    for _ = 1, 3 do p.l = p.l + 0.002 go(p) end
    checkTrue(go(p) > 0.9, "(solo) 單人遊戲：每幀只動 2 公釐，累積起來照樣看得出來")
    isClient = function() return true end
    getPlayerInfo = function() return { X = float(0), Y = float(0), RealX = float(0), RealY = float(0), TargetX = float(0), TargetY = float(0) } end
    x, y = MDADSensor.playerNow(ped(30, -4.5))
    checkTrue(x == X0 + 30 and y == Y0 - 4.5, "(npc) 從沒收過封包：用畫面上的位置")
    getPlayerInfo = function() return { X = float(0), Y = float(7), RealX = float(0), RealY = float(7), TargetX = float(0), TargetY = float(9) } end
    x, y = MDADSensor.playerNow(ped(30, -4.5))
    checkTrue(x == 0 and y == 9, "(npc) 站在世界座標 X＝0 的人照樣讀封包")
    getPlayerInfo = info

    -- 整輪掃描：車道偏右 1.1 公尺，左側路肩的人離路線 5.2 公尺
    local function place(q) squareAt(q:getX(), q:getY())._mov:add(q) return q end
    local far = place(ped(20.5, -5.2))
    far.tl = -5.0
    putZombie(X0 + 24.5, Y0 - 5.2)
    local cow = place(ped(28.5, -5.2))
    cow._class = "IsoAnimal"
    st = newSensor(60, 4, 0)
    st.scanBias = 1.1
    checkTrue(runRound(st), "完成一輪")
    checkEq(st.stopN, 1, "(band) 左側路肩的玩家看得到")
    checkEq(st.stopMo[1], far, "(band) 收的是那個玩家")
    checkEq(st.stopKind[1], "player", "(band) 種類")
    checkNear(st.stopS[1], 20.5, 1e-6, "(band) 弧長照畫面上的位置")
    checkNear(st.stopTl[1], -5.0, 1e-6, "(band) 橫向照最新封包")
    checkTrue(st.stopGo[1] > 0.9, "(band) 正往車道走")
    checkEq(st.stopNx[1] * 10 + st.stopNy[1], 1, "(band) 那一步的路線法向")
    checkEq(st.zomN, 0, "(band-only) 帶外的殭屍、動物、玩家都不進軟避讓點陣")
    checkEq(st.playerN, 0, "(band-only) 不算進減速帶人數")
    -- 帶內的動物沒有走向；同一個槽上一輪是玩家也要清掉
    resetWorld()
    squareAt(X0 + 20.5, Y0 + 0.5)._mov:add({ _class = "IsoAnimal", getX = function() return X0 + 20.5 end,
        getY = function() return Y0 + 0.5 end, isDead = function() return false end, getVehicle = function() return nil end })
    for _ = 1, 2 do runRound(st) end
    checkEq(st.stopKind[1], "animal", "(animal) 動物照收")
    checkNil(st.stopMo[1], "(animal) 動物不看走向")
    -- 一群人站在路旁：不把車道上的人擠掉，也不算「收不下」
    resetWorld()
    for k = 1, 30 do place(ped(8.5 + k * 0.01, 5.5)) end
    local mid = place(ped(30.5, 0.4))
    st = newSensor(60, 4, 0)
    runRound(st)
    checkFalse(st.stopOverflow, "(crowd) 路旁 30 個人不算收不下")
    checkEq(st.stopN, MDADSensor.STOP_MAX / 2 + 1, "(crowd) 帶外最多佔一半名額")
    checkEq(st.stopMo[st.stopN], mid, "(crowd) 車道上的人照收")
    -- 帶內動物與帶外的人各算各的名額，誰先到都一樣
    local function cows(n, x)
        for k = 1, n do
            local c = place(ped(x + k * 0.01, 0.5))
            c._class = "IsoAnimal"
        end
    end
    resetWorld()
    cows(MDADSensor.STOP_MAX / 2, 8.5)
    local late = place(ped(30.5, 5.5))
    st = newSensor(60, 4, 0)
    runRound(st)
    checkEq(st.stopMo[st.stopN], late, "(mix) 前面有 8 隻動物：後面路旁的人照收")
    resetWorld()
    place(ped(8.5, 5.5))
    cows(MDADSensor.STOP_MAX, 20.5)
    st = newSensor(60, 4, 0)
    runRound(st)
    checkEq(st.stopN, MDADSensor.STOP_MAX + 1, "(mix) 路旁先有一個人：16 隻動物照樣全收")
    checkFalse(st.stopOverflow, "(mix) 也不算收不下")
    cows(1, 21.5)
    runRound(st)
    checkTrue(st.stopOverflow, "(mix) 第 17 隻才收不下")
    -- 傳送到車道旁站著：位移不能當成走路的速度
    resetWorld()
    local hop = place(ped(20.5, -4.4))
    st = newSensor(60, 4, 0)
    runRound(st)
    resetWorld()
    hop.l, hop.rl, hop.tl = -0.9, -0.9, -0.9
    place(hop)
    runRound(st)
    checkEq(st.stopVl[1], 0, "(jump) 傳送 3.5 公尺：沒有往旁邊的速度")
    checkEq(st.stopGo[1], 0, "(jump) 也不算在走")
    resetWorld()
    for _ = 1, 8 do runRound(st) end
    checkNil(next(st.ped), "(gone) 離開掃描帶的人不留著")
    place(hop)
    runRound(st)
    MDADSensor.reset(st)
    checkNil(next(st.ped), "(reset) 換路線清掉看過的人")
    isClient, getPlayerInfo = oldClient, oldInfo
    resetWorld()
end

-- issue #14：隊友在自己這台 KK 移動基地 ANCHOR 的車廂裡走（getVehicle()＝nil、座標在車廂地板上）不是行人；車外的人照停。
-- 車廂地板量自車輛原點：前後各 4 公尺、左右各 1.5 公尺；車頭在 5.8、車尾 −4.2。「在車廂裡」＝AnchorRuntime.active 是自己這台、
-- 多人時伺服器 1.5 秒內的名單也有他、座標在地板上，缺一不可。
-- 違規證明（temp/vp_issue14.py）：只看 active＝(stale-*)／(edge-*-out) 紅；只看位置＝(no-rider)(other-anchor) 紅；用世界座標差
-- 不用車身框＝(turned) 紅；坡度不換算＝(tilt-out) 紅；不看回傳值＝(java-err) 紅；丟錯當成車廂裡＝(err) 紅；多人不看名單＝(mp-*) 紅；名單不過期＝(mp-stale) 紅；
-- 斷過就馬上採信＝(mp-resume) 紅；過期就退回舊編號＝(mp-rollback) 紅；改用系統時鐘＝(mp-wallclock) 紅；不看 session＝(mp-session) 紅；
-- scanCell 不傳車＝(scan-cabin) 紅；駛出車道查詢不傳車＝(driveway-cabin) 紅；不還池向量＝(pool) 紅；沒裝也查＝(no-mod) 紅。
local function scenarioOwnCabin()
    scenario("issue #14 自己車廂裡走動的隊友不停車；車頭前、保險桿、車側、剛下車、別台車、讀不到都照停")
    resetWorld()
    local oldBaseVehicle = BaseVehicle
    local live, borrows = 0, 0
    BaseVehicle = {
        allocVector3f = function()
            live, borrows = live + 1, borrows + 1
            local v = {}
            function v:set(x, y, z) self._x, self._y, self._z = x, y, z return self end
            function v:x() return self._x end
            function v:y() return self._y end
            function v:z() return self._z end
            return v
        end,
        releaseVector3f = function() live = live - 1 end,
    }
    -- 本地 z＝車頭方向、x＝橫向（BaseVehicle.java:1886-1897）；pitch＝車頭仰角、roll＝繞車長軸側傾（先側傾再仰）
    local function anchorBody(veh, h, pitch, roll)
        local fx, fy, p, r = math.cos(h), math.sin(h), pitch or 0, roll or 0
        function veh:getWorldPos(lx, _, lz, out)
            local s, l = lz * math.cos(p) + lx * math.sin(r) * math.sin(p), lx * math.cos(r)
            return out:set(self:getX() + s * fx + l * fy, self:getY() + s * fy - l * fx, 0)
        end
        return veh
    end
    anchorBody(VEH, 0)
    local other = anchorBody({ getX = function() return X0 end, getY = function() return Y0 end }, 0)
    local on = nil -- ANCHOR 說這個人在哪台車上
    AnchorRuntime = { active = function() return on end }
    local soloClient = isClient
    isClient = function() return false end -- 先測單機；多人在下面
    local mate = { _class = "IsoPlayer", x = 0, y = 0 }
    function mate:getX() return self.x end
    function mate:getY() return self.y end
    function mate:isDead() return false end
    function mate:getVehicle() return nil end
    -- s＝車頭方向、l＝橫向，量自車輛原點
    local function at(s, l) mate.x, mate.y = X0 + s, Y0 + l return mate end
    local function kind(s, l) return MDADSensor.softKindOf(at(s, l), VEH) end

    newSensor(60, 4, 0)
    on = VEH
    checkNil(kind(0, 0), "(cabin) 車廂中間")
    checkNil(kind(3.82, 1.32), "(cabin) 車廂最前面靠右")
    checkNil(kind(-3.82, -1.32), "(cabin) 車廂最後面靠左")
    checkNil(kind(3.99, 0), "(edge-front-in) 車廂前緣內 1 公分")
    checkEq(kind(4.01, 0), "player", "(edge-front-out) 車廂前緣外 1 公分照停")
    checkNil(kind(-3.99, 0), "(edge-rear-in) 車廂後緣內 1 公分")
    checkEq(kind(-4.01, 0), "player", "(edge-rear-out) 車廂後緣外 1 公分照停")
    checkNil(kind(3, 1.49), "(edge-side-in) 車側內 1 公分")
    checkEq(kind(3, 1.51), "player", "(edge-side-out) 右側外 1 公分照停")
    checkEq(kind(3, -1.51), "player", "(edge-side-out) 左側外 1 公分照停")
    -- 下車後 ANCHOR 的狀態還沒清掉：人在車外就照停
    checkEq(kind(8, 0), "player", "(stale-front) 剛下車、站在車頭正前方")
    checkEq(kind(6.1, 0.5), "player", "(stale-bumper) 剛下車、貼著保險桿")
    checkEq(kind(3, 2), "player", "(stale-side) 剛下車、沿車側往前走")
    checkEq(kind(-6.48, 0), "player", "(stale-steps) 剛下車、站在車尾樓梯外")
    -- 座標在車身內，但 ANCHOR 沒說他在這台車上
    on = nil
    checkEq(kind(3, 0), "player", "(no-rider) ANCHOR 說他不在車上")
    on = other
    checkEq(kind(3, 0), "player", "(other-anchor) 在別台 ANCHOR 的車廂裡")
    on = VEH
    checkEq(MDADSensor.softKindOf(at(3, 0)), "player", "(no-vehicle) 沒給自己的車")
    -- 斜著開：車身框跟著車頭轉（車頭朝 +X 轉 60 度）
    local turned = anchorBody({ getX = function() return X0 end, getY = function() return Y0 end }, math.pi / 3)
    on = turned
    checkNil(MDADSensor.softKindOf(at(1.75, 3.03), turned), "(turned) 沿車頭方向 3.5 公尺＝車廂內")
    checkEq(MDADSensor.softKindOf(at(3.5, 0), turned), "player", "(turned) 世界 +X 3.5 公尺＝車側外照停")
    -- 讀不到就照停，池向量不外漏
    on = VEH
    AnchorRuntime.active = function() error("anchor-fail") end
    checkEq(kind(3, 0), "player", "(err) ANCHOR 讀取丟錯照停")
    AnchorRuntime.active = function() return on end
    -- 上下坡 20 度：地板前緣的水平距離是 4×cos20°＝3.759 公尺。getLocalPos 在這裡會差到幾十公分（引擎把高度當 0）
    for _, pitch in ipairs({ 20, -20 }) do
        anchorBody(VEH, 0, math.rad(pitch))
        checkNil(kind(3.75, 1.3), "(tilt-in) 坡度 " .. pitch .. "、地板前緣內 1 公分")
        checkNil(kind(-3.75, 1.3), "(tilt-in) 坡度 " .. pitch .. "、地板後緣內 1 公分")
        checkEq(kind(3.77, 0), "player", "(tilt-out) 坡度 " .. pitch .. "、地板前緣外 1 公分照停")
        checkEq(kind(-3.77, 0), "player", "(tilt-out) 坡度 " .. pitch .. "、地板後緣外 1 公分照停")
    end
    -- 側傾 20 度：地板側緣的水平距離是 1.5×cos20°＝1.410 公尺；再加仰角時兩軸不垂直，用地板上的點直接算
    anchorBody(VEH, 0, 0, math.rad(20))
    checkNil(kind(3, 1.40), "(roll-in) 側傾 20 度、地板側緣內 1 公分")
    checkEq(kind(3, 1.42), "player", "(roll-out) 側傾 20 度、地板側緣外 1 公分照停")
    anchorBody(VEH, 0, math.rad(20), math.rad(20))
    for _, c in ipairs({ { 1.49, 3.99, true }, { -1.49, 3.99, true }, { 1.51, 3.9, false }, { 1.4, 4.01, false }, { -1.4, 4.01, false } }) do
        local p = VEH:getWorldPos(c[1], 0, c[2], BaseVehicle.allocVector3f())
        BaseVehicle.releaseVector3f(p)
        checkEq(kind(p:x() - X0, p:y() - Y0), not c[3] and "player" or nil, "(roll-pitch) 地板座標 " .. c[1] .. "," .. c[2] .. (c[3] and "＝車廂內" or "＝車外照停"))
    end
    anchorBody(VEH, 0, math.pi / 2)
    checkEq(kind(0, 0), "player", "(upright) 車身翻直、看不出前後照停")
    for bad = 1, 3 do -- 三次座標換算各壞一次：引擎裡丟錯＝沒回傳，向量可能是任何值（最糟：剛好是對的，人也真的在地板的位置）
        anchorBody(VEH, 0)
        local good, n = VEH.getWorldPos, 0
        VEH.getWorldPos = function(self, x, y, z, out)
            n = n + 1
            good(self, x, y, z, out)
            if n ~= bad then return out end
        end
        checkEq(kind(3, 0), "player", "(java-err) 第 " .. bad .. " 次座標換算在引擎裡丟錯照停")
    end
    anchorBody(VEH, 0)
    checkEq(live, 0, "(pool) 池向量全部歸還")

    -- 多人：這台電腦記的狀態可能是舊的，要伺服器最近的車廂名單也有他
    local oldClient, oldClock, oldGameTime = isClient, getTimestampMs, GameTime
    local now, wall = 100000, 100000 -- now＝引擎的 nanoTime 時鐘；wall＝系統時鐘，會被校時
    isClient, getTimestampMs = function() return true end, function() return wall end
    GameTime = { getServerTimeMills = function() return now end }
    Anchor = { MOD_ID = "KK HeavyIndustryMobileBase", session = "S" }
    local FRESH = MDADSensor.CABIN_FRESH_MS
    VEH.getId, other.getId, mate.getOnlineID = function() return 7 end, function() return 8 end, function() return 3 end
    local sync = 40
    local function snapshot(riders, module, number)
        sync = number or sync + 1
        MDADSensor.onServerCommand(module or Anchor.MOD_ID, "snapshot", { session = Anchor.session, sync = sync, riders = riders })
    end
    local aboard, left = { { player = 2, vehicle = 8 }, { player = 3, vehicle = 7 } }, { { player = 2, vehicle = 7 } }
    -- 每 100 ms 一份，連續收 ms 毫秒（最後一份剛收到）
    local function stream(riders, ms)
        for _ = 100, ms, 100 do now, wall = now + 100, wall + 100 snapshot(riders) end
    end
    checkEq(kind(3, 0), "player", "(mp-none) 還沒收過名單照停")
    snapshot(aboard, "SomeOtherMod")
    now = now + FRESH
    snapshot(aboard, "SomeOtherMod")
    checkEq(kind(3, 0), "player", "(mp-module) 別的 MOD 的同名指令不算")
    snapshot(aboard)
    checkEq(kind(3, 0), "player", "(mp-first) 第一份剛到，還沒連續收 1.5 秒照停")
    now = now + FRESH - 1
    snapshot(aboard)
    checkEq(kind(3, 0), "player", "(mp-first) 連續收到差 1 毫秒滿 1.5 秒照停")
    now = now + 1
    checkEq(kind(3, 0), "player", "(mp-first) 過了 1.5 秒但最後一份還差 1 毫秒，照停")
    snapshot(aboard)
    checkNil(kind(3, 0), "(mp-listed) 連續收滿 1.5 秒，名單上有他、在自己這台")
    now = now + FRESH
    checkNil(kind(3, 0), "(mp-listed) 名單剛好 1.5 秒還算數")
    now = now + 1
    checkEq(kind(3, 0), "player", "(mp-stale) 名單超過 1.5 秒沒更新照停")
    -- 斷過再恢復：先到的是積壓的舊名單（編號比手上的新，但他已經下車），1.5 秒內真正的名單會到
    snapshot(aboard)
    checkEq(kind(3, 0), "player", "(mp-resume) 斷過之後第一份名單還有他，先照停")
    now = now + 400
    snapshot(aboard)
    checkEq(kind(3, 0), "player", "(mp-resume) 恢復 0.4 秒照停")
    now = now + FRESH - 400
    checkEq(kind(3, 0), "player", "(mp-lone) 只零星收到兩份舊的、之後沒消息，滿 1.5 秒也照停")
    now = now + 400
    checkEq(kind(3, 0), "player", "(mp-lone) 到第二份過期為止都照停")
    now = now + FRESH
    snapshot(aboard)
    now = now + 800
    snapshot(left)
    now = now + FRESH - 800
    checkEq(kind(3, 0), "player", "(mp-resume) 積壓的收完、名單上沒有他照停")
    stream(aboard, FRESH)
    checkNil(kind(3, 0), "(mp-resume) 他真的還在車上：連續收滿 1.5 秒就照常行駛")
    snapshot(left)
    checkEq(kind(3, 0), "player", "(mp-left) 名單上沒有他照停（座標還被寫在車廂裡）")
    local newest = sync
    snapshot(aboard, nil, newest - 1)
    checkEq(kind(3, 0), "player", "(mp-late) 晚到的舊名單不蓋掉新的")
    snapshot(aboard, nil, newest)
    checkEq(kind(3, 0), "player", "(mp-late) 同編號的也不蓋")
    -- 過期以後，同一個 session 的舊編號一樣不收：一份份遞增、連續送 3 秒也不算數
    now = now + FRESH + 1
    for i = 30, 1, -1 do now = now + 100 snapshot(aboard, nil, newest - i) end
    checkEq(kind(3, 0), "player", "(mp-rollback) 過期後同一個 session 的舊編號不收")
    -- ANCHOR 自己斷線（session 清掉）時狀態是舊的；同一個 session 恢復就照常
    sync = newest
    stream(aboard, 2 * FRESH)
    checkNil(kind(3, 0), "(mp-session) 名單恢復連續")
    Anchor.session = nil
    checkEq(kind(3, 0), "player", "(mp-session) ANCHOR 斷線中照停")
    Anchor.session = "T"
    checkEq(kind(3, 0), "player", "(mp-session) 換了 session，上一個 session 的名單不算")
    sync = 0
    stream(aboard, 2 * FRESH)
    checkNil(kind(3, 0), "(mp-restart) 伺服器重開、編號從頭算，照收")
    -- 名單斷 6 秒，系統時鐘同時往回校 5 秒、中間沒人查詢：看引擎時鐘，照停
    now, wall = now + 6000, wall + 1000
    checkEq(kind(3, 0), "player", "(mp-wallclock) 系統時間往回校不延長名單")
    stream(aboard, 2 * FRESH)
    snapshot({ { player = 3, vehicle = 8 } })
    checkEq(kind(3, 0), "player", "(mp-moved) 名單說他在別台照停")
    snapshot(nil)
    checkEq(kind(3, 0), "player", "(mp-bad) 名單格式不對照停")
    snapshot(aboard)
    checkNil(kind(3, 0), "(mp-bad) 下一份正常的就恢復")
    -- 還沒跟伺服器對時：引擎時鐘一直是 0
    now, Anchor.session = 0, "U"
    snapshot(aboard)
    snapshot(aboard)
    checkEq(kind(3, 0), "player", "(mp-unsynced) 還沒對時照停")
    isClient, getTimestampMs, GameTime, Anchor = oldClient, oldClock, oldGameTime, nil
    MDADSensor.onServerCommand("KK HeavyIndustryMobileBase", "snapshot", {}) -- 沒裝 ANCHOR 時收到也不出錯

    -- 整輪掃描：車廂裡的隊友在路線前方 3.5 公尺，不進停等目標；同一時間車頭前真的有人照收
    squareAt(X0 + 3.5, Y0 + 0.5)._mov:add(at(3.5, 0.5))
    local st = newSensor(60, 4, 0)
    checkTrue(runRound(st), "完成一輪")
    checkEq(st.playerN, 0, "(scan-cabin) 帶內玩家數")
    checkEq(st.stopN, 0, "(scan-cabin) 停等目標數")
    checkEq(st.zomN, 0, "(scan-cabin) 軟避讓點數")
    local walker = { _class = "IsoPlayer", getX = function() return X0 + 9.5 end, getY = function() return Y0 + 0.5 end,
        isDead = function() return false end, getVehicle = function() return nil end }
    AnchorRuntime.active = function(p) if p == mate then return on end return nil end
    squareAt(X0 + 9.5, Y0 + 0.5)._mov:add(walker)
    runRound(st)
    checkEq(st.stopN, 1, "(scan-both) 車廂裡有隊友時，車前的行人照收")
    checkNear(st.stopS[1], 9.5, 1e-6, "(scan-both) 停等目標是車前那個人")
    -- 同一格、同一個人下車：下一輪就照停
    on = nil
    runRound(st)
    checkEq(st.stopN, 2, "(scan-left) ANCHOR 說他下車了，下一輪就照收")

    -- 沒裝 ANCHOR：一律照舊，連車身都不查
    AnchorRuntime = nil
    local before = borrows
    checkEq(kind(3, 0), "player", "(no-mod) 沒裝 ANCHOR 照舊停")
    checkEq(borrows, before, "(no-mod) 不借池向量、不查車身")
    checkEq(live, 0, "(pool) 整個情境借多少還多少")
    isClient = soloClient
    VEH.getWorldPos, VEH.getId = nil, nil
    BaseVehicle = oldBaseVehicle
    resetWorld()
end

-- 1010 命中物身分（MDADSensor.hardSpriteNear；Driver contact 事件、Diagnostics impact 事件用）：(wx,wy) 周圍 r 格內引擎
-- 會擋車的 sprite（方塊／樹幹…）裡格心最近的一個，回名、分類、距離；樹叢／可推家具不算；getter 丟錯回 nil 不外漏。
-- 本情境自帶最小假格子（不經走廊掃描）。違規證明：分類表收 soft＝(soft) 紅；不取最近＝(nearest) 紅；拿掉 pcall＝(err) 紅；
-- 門類 sprite 不看格級開關（closedDoor）＝(door-open)(door-near) 紅。
local function scenarioHardSprite()
    scenario("1010 命中物身分：hardSpriteNear 取最近的擋車 sprite、樹叢與家具不算、getter 錯誤回 nil")
    local cells = {}
    local function put(x, y, name, opts)
        opts = opts or {}
        local sprite = {
            getProperties = function()
                return { has = function(_, k) return opts.door ~= nil and k == "doorN" end, get = function() return nil end }
            end,
            shouldHaveCollision = function() return opts.hard == true end,
        }
        local key = x * 100000 + y
        local sq = cells[key]
        if not sq then
            sq = { objs = {}, flags = {} }
            sq.getObjects = function()
                return { size = function() return #sq.objs end, get = function(_, i) return sq.objs[i + 1] end }
            end
            sq.getSpecialObjects = function() return { size = function() return 0 end } end
            -- 格級聚合屬性（closedDoor 讀這裡）：門格＝doorN＋DoorWallN，開著再加 open
            sq.getProperties = function() return { has = function(_, k) return sq.flags[k] == true end } end
            cells[key] = sq
        end
        if opts.door ~= nil then
            sq.flags.doorN, sq.flags.DoorWallN, sq.flags.open = true, true, opts.door == "open"
        end
        sq.objs[#sq.objs + 1] = { _class = opts.class, getSpriteName = function() return name end,
            getSprite = function() return sprite end, getType = function() return opts.type end }
    end
    local cell = { getGridSquare = function(_, x, y) return cells[x * 100000 + y] end }
    put(10, 10, "street_pole_hard", { hard = true })
    put(12, 10, "tree_trunk", { class = "IsoTree" })
    put(20, 10, "f_bushes_1_3")
    put(21, 10, "furniture_soft", { type = IsoObjectType.isMoveAbleObject })
    local nm, cls, d = MDADSensor.hardSpriteNear(nil, cell, 10.5, 10.5, 0, 1)
    check(nm == "street_pole_hard" and cls == "hard" and d == 0,
        "(hard) 命中點所在格的擋車 sprite（got " .. tostring(nm) .. "/" .. tostring(cls) .. "/" .. tostring(d) .. "）")
    nm, cls, d = MDADSensor.hardSpriteNear(nil, cell, 11.9, 10.5, 0, 2)
    check(nm == "tree_trunk" and cls == "tree" and math.abs(d - 0.6) < 1e-9,
        "(nearest) 兩個都在範圍內取格心最近的（樹幹 0.6m、方塊 1.4m；got " .. tostring(nm) .. "/" .. tostring(d) .. "）")
    nm = MDADSensor.hardSpriteNear(nil, cell, 20.5, 10.5, 0, 1)
    checkNil(nm, "(soft) 樹叢與可推家具不擋車：不回")
    checkNil((MDADSensor.hardSpriteNear(nil, cell, 50.5, 50.5, 0, 1)), "範圍內沒有物件：回 nil")
    local bad = { getGridSquare = function() error("chunk gone") end }
    local okCall, res = pcall(MDADSensor.hardSpriteNear, nil, bad, 10.5, 10.5, 0, 1)
    check(okCall and res == nil, "(err) getter 丟錯：回 nil、不外漏錯誤（ok=" .. tostring(okCall) .. "）")
    checkNil((MDADSensor.hardSpriteNear(nil, cell, 0 / 0, 10.5, 0, 1)), "座標無效：回 nil")
    -- (door-open) 同一個門 sprite：格級屬性關著＝擋車（door）、開著＝不算
    put(30, 10, "harness_gate_n", { door = "closed" })
    nm, cls = MDADSensor.hardSpriteNear(nil, cell, 30.5, 10.5, 0, 1)
    check(nm == "harness_gate_n" and cls == "door", "(door-closed) 關著的門算擋車（got " .. tostring(nm) .. "/" .. tostring(cls) .. "）")
    cells[30 * 100000 + 10].flags.open = true
    checkNil((MDADSensor.hardSpriteNear(nil, cell, 30.5, 10.5, 0, 1)), "(door-open) 同一個門 sprite 開著：不算擋車")
    -- (door-near) 開著的門比真硬物近：回報硬物，不是門
    put(40, 10, "harness_gate_n", { door = "open" })
    put(42, 10, "street_pole_far", { hard = true })
    nm, cls, d = MDADSensor.hardSpriteNear(nil, cell, 40.5, 10.5, 0, 2)
    check(nm == "street_pole_far" and cls == "hard" and d == 2,
        "(door-near) 開著的門較近、真硬物較遠：回報硬物（got " .. tostring(nm) .. "/" .. tostring(cls) .. "/" .. tostring(d) .. "）")
end

-- 1109 細柱子（B 站「小电线杆」）：通用 HitByCar 分支以 MinimumCarSpeedDmg ≥ MDADSensor.THIN_STOP_KMH 收成細桿（引擎
-- IsoObject.Collision 在車速 ≤ 該值時把車擋停），籬笆分支認名稱任何位置的 fencing_（門類 sprite 除外）。fixture 照真 tile
-- 屬性（newtiledefinitions.tiles.txt／本機 MOD .tiles，2026-11-09）：旗標是載入後的 IsoFlagType（WallN／WallNTrans→collideN），
-- 字串屬性另放；tile IsMoveAble 不模擬成 object type，只有 StopCar 給 isMoveAbleObject（IsoWorld.java:1045-1048）。
-- 違規證明（temp/vp_thin/vp_thin.py）：門檻改 151＝(stop-*) 紅；改 5＝(smash-*) 紅；>= 改 >＝(edge-20) 紅；籬笆比對改回
-- 開頭＝(mod-fence-wall) 紅；拿掉門類排除＝(mod-gate-*) 紅。
local function scenarioThinPosts()
    scenario("1109 細柱子：擋停門檻高的 HitByCar 物件收成細桿、MOD 籬笆走旗標判定、撞得飛的小物照舊")
    local SHC = { solid = true, solidtrans = true, collideN = true, collideW = true } -- IsoSprite.shouldHaveCollision
    local function classOf(name, flags, props, door)
        local fset, coll = {}, false
        for _, f in ipairs(flags) do
            fset[IsoFlagType[f]] = true
            if SHC[f] then coll = true end
        end
        local P = { has = function(_, k) return fset[k] == true or (type(k) == "string" and props[k] ~= nil) end,
            get = function(_, k) return props[k] end }
        local sprite = { getProperties = function() return P end, shouldHaveCollision = function() return coll end }
        local typ = props.StopCar ~= nil and IsoObjectType.isMoveAbleObject or nil
        local obj = { getSpriteName = function() return name end, getSprite = function() return sprite end,
            getType = function() return typ end }
        local sqf = {}
        if door ~= nil then sqf[IsoFlagType.doorW], sqf[IsoFlagType.DoorWallW], sqf[IsoFlagType.open] = true, true, door == "open" end
        local sq = { getObjects = function() return { size = function() return 1 end, get = function() return obj end } end,
            getSpecialObjects = function() return { size = function() return 0 end } end,
            getProperties = function() return { has = function(_, k) return sqf[k] == true end } end }
        local _, cls = MDADSensor.hardSpriteNear(nil, { getGridSquare = function() return sq end }, 10.5, 10.5, 0, 0)
        return cls
    end
    local function want(tag, got, exp) check(got == exp, tag .. "（got " .. tostring(got) .. "，want " .. tostring(exp) .. "）") end
    -- 擋停門檻 ≥ THIN_STOP_KMH（缺省 150）＝細桿
    want("(stop-recycle) 資源回收桶 trashcontainers_01_16（缺省 150）＝細桿",
        classOf("trashcontainers_01_16", {}, { HitByCar = "", IsMoveAble = "", CustomName = "Recycle Bin" }), "thin")
    want("(stop-carpentry) 玩家木牆角柱 carpentry_02_43＝細桿", classOf("carpentry_02_43", {}, { HitByCar = "", WallSE = "" }), "thin")
    want("(stop-crafted) crafted_04_119＝細桿", classOf("crafted_04_119", {}, { HitByCar = "" }), "thin")
    want("(stop-mod-post) MOD 柱子 melos_tiles_fencing_02_34 Post＝細桿",
        classOf("melos_tiles_fencing_02_34", {}, { HitByCar = "", CustomName = "Post" }), "thin")
    want("(stop-50) MinimumCarSpeedDmg 50（trelai_tiles_museum_32）＝細桿",
        classOf("trelai_tiles_museum_32", {}, { HitByCar = "", MinimumCarSpeedDmg = "50" }), "thin")
    want("(edge-20) 門檻邊界：MinimumCarSpeedDmg＝THIN_STOP_KMH＝細桿",
        classOf("harness_post", {}, { HitByCar = "", MinimumCarSpeedDmg = tostring(MDADSensor.THIN_STOP_KMH) }), "thin")
    -- 門檻以下：開車就撞飛，照舊不進點雲
    want("(smash-cone) 交通錐（5）不是硬點",
        classOf("street_decoration_01_26", {}, { HitByCar = "", IsMoveAble = "", MinimumCarSpeedDmg = "5" }), nil)
    want("(smash-box) 紙箱（15）不是硬點",
        classOf("street_decoration_01_18", {}, { HitByCar = "", IsMoveAble = "", MinimumCarSpeedDmg = "15" }), nil)
    want("(smash-bin) 小垃圾桶（10）不是硬點",
        classOf("trashcontainers_01_0", {}, { HitByCar = "", IsMoveAble = "", MinimumCarSpeedDmg = "10" }), nil)
    want("(smash-mod-bin) MOD 垃圾桶（10，非豁免前綴＝SOFT）不是硬點",
        classOf("Oujinjin's_Tiles_Trash_01_0", {}, { HitByCar = "", IsMoveAble = "", MinimumCarSpeedDmg = "10" }), nil)
    want("(edge-19) 門檻下一格不是硬點",
        classOf("harness_post", {}, { HitByCar = "", MinimumCarSpeedDmg = tostring(MDADSensor.THIN_STOP_KMH - 1) }), nil)
    -- 不變：路燈、停車標誌（StopCar）、原版籬笆
    want("(keep-lamp) 路燈 lighting_outdoor_01_16（StopCar）＝方塊",
        classOf("lighting_outdoor_01_16", {}, { HitByCar = "", PhysicsShape = "Tree", StopCar = "" }), "hard")
    want("(keep-stop) 停車標誌（StopCar、20）＝方塊",
        classOf("street_decoration_01_0", {}, { HitByCar = "", IsMoveAble = "", MinimumCarSpeedDmg = "20", StopCar = "" }), "hard")
    want("(keep-fence-post) 原版籬笆樁 fencing_01_0＝細桿", classOf("fencing_01_0", {}, { HitByCar = "" }), "thin")
    want("(keep-fence-wall) 原版籬笆 fencing_01_8（WallN→collideN）＝薄牆",
        classOf("fencing_01_8", { "collideN" }, { HitByCar = "", WallN = "" }), "wall")
    want("(keep-debris) 原版地上碎片 fencing_damaged_01_168（無旗標、無 HitByCar）不是硬點",
        classOf("fencing_damaged_01_168", {}, {}), nil)
    -- MOD 籬笆（fencing_ 不在開頭）走同一套旗標判定；柵門留給門類
    want("(mod-fence-wall) MOD 籬笆 melos_tiles_fencing_01_0（WallNTrans→collideN）＝薄牆，不是整格方塊",
        classOf("melos_tiles_fencing_01_0", { "collideN" }, { HitByCar = "", WallNTrans = "", CustomName = "Fence" }), "wall")
    want("(mod-gate-closed) MOD 柵門 melos_tiles_fencing_04_8（doorW＋HitByCar）關著＝門",
        classOf("melos_tiles_fencing_04_8", { "doorW" }, { HitByCar = "", IsMoveAble = "" }, "closed"), "door")
    want("(mod-gate-open) 同一扇柵門開著不是硬點",
        classOf("melos_tiles_fencing_04_8", { "doorW" }, { HitByCar = "", IsMoveAble = "" }, "open"), nil)
end

-- issue #10 擋整格的建造物（MDAD_Sensor 的 solidThumpable）：引擎只看 specialObjects 裡 IsoThumpable＋isBlockAllTheSquare
-- 建整格方塊（IsoChunk.java:2019-2062），不看 sprite。建造工坊的死鹿 fears_dead_animals_10 只帶 BlocksPlacement：同一張圖
-- 普通擺放不擋、擋整格的 thumpable 擋、撞壞改 false 就不擋——是物件級活狀態，sprite 快取不得記住任何一種。
-- 違規證明（temp/vp_issue10.py）：拿掉 instanceof＝(non-thump) 紅；拿掉 isBlockAllTheSquare＝(off)(live) 紅；改讀 getObjects＝
-- (tile-only) 紅；刪 scanCell／probeSquareHard／hardSpriteNear 那段＝(scan-box)／(probe)(probe-rear)／(near)(near-state) 紅；
-- 命中寫進 sprite 快取＝(plain) 紅，再刪 scanCell 那段＝(order) 紅；box 改 thin＝(scan-box) 紅；同距離覆蓋條件寫錯＝
-- (near-hard)／(near-over-thin) 紅。
local function scenarioSolidThumpable()
    scenario("issue #10 擋整格的建造物：specialObjects 裡 blockAll 的 IsoThumpable＝整格方塊，同圖普通物件不擋、快取不記")
    local NAME = "fears_dead_animals_10"
    local function spriteOf(props, coll)
        local P = { has = function(_, k) return props[k] ~= nil end, get = function(_, k) return props[k] end }
        return { getProperties = function() return P end, shouldHaveCollision = function() return coll == true end }
    end
    local deer = spriteOf({ BlocksPlacement = "" })
    -- cls：nil＝普通 IsoObject；block：isBlockAllTheSquare（只有 IsoThumpable 有這個方法，IsoThumpable.java:199）；special：進 specialObjects
    local function put(x, cls, block, special, name, sprite)
        local sq = squareAt(x + 0.5, Y0)
        local o = { _class = cls, _block = block, getSpriteName = function() return name or NAME end,
            getSprite = function() return sprite or deer end, getType = function() return nil end }
        if cls == "IsoThumpable" then function o:isBlockAllTheSquare() return self._block end end
        sq._objs:add(o)
        if special then sq._spec:add(o) end
        return o
    end
    local function hardAt(st, x)
        for i = 1, st.hardN do
            if st.hardX[i] == x + 0.5 and st.hardY[i] == Y0 then return i end
        end
    end

    resetWorld()
    local thump = put(1020, "IsoThumpable", true, true)
    put(1024, nil, nil, false)
    put(1028, "IsoThumpable", false, true)
    put(1032, "IsoThumpable", true, false)
    local st = newSensor(60, 4, 0)
    checkTrue(runRound(st), "第一輪完成")
    checkEq(st.hardN, 1, "(scan-box) 只有 specialObjects 裡 blockAll 的那一格是硬障礙")
    local i = hardAt(st, 1020)
    checkTrue(i ~= nil, "(scan-box) 硬點在死鹿那一格的格心")
    if i then
        checkEq(st.hardR[i], 0.7, "(scan-box) 規劃半徑＝整格方塊外接圓")
        checkEq(st.hardB[i], 0.5, "(scan-box) 掃掠以 1m 整格方塊算（不是 0 半徑細桿）")
        checkFalse(st.hardV[i], "(scan-box) 不是車輛輪廓點")
    end
    checkNil(hardAt(st, 1024), "(plain) 同一張圖的普通擺放不擋（前一格的命中不得寫進 sprite 快取）")
    checkNil(hardAt(st, 1028), "(off) blockAll＝false 的 thumpable 不擋")
    checkNil(hardAt(st, 1032), "(tile-only) 只在 objects、不在 specialObjects（AddTileObject）不擋")

    local nm, cls, d = MDADSensor.hardSpriteNear(nil, W.cell, 1020.5, Y0, 0, 1)
    check(nm == NAME and cls == "thumpable" and d == 0,
        "(near) 命中物身分報 thumpable（got " .. tostring(nm) .. "/" .. tostring(cls) .. "/" .. tostring(d) .. "）")
    checkNil((MDADSensor.hardSpriteNear(nil, W.cell, 1024.5, Y0, 0, 1)), "(near-plain) 普通擺放不報")
    checkNil((MDADSensor.hardSpriteNear(nil, W.cell, 1032.5, Y0, 0, 1)), "(near-tile-only) 不在 specialObjects 不報")
    nm, cls = MDADSensor.hardSpriteNear(st, W.cell, 1020.5, Y0, 0, 1)
    check(nm == NAME and cls == "thumpable",
        "(near-state) 帶 state（走 sprite 快取）照報 thumpable（got " .. tostring(nm) .. "/" .. tostring(cls) .. "）")
    checkNil((MDADSensor.hardSpriteNear(st, W.cell, 1024.5, Y0, 0, 1)), "(near-state) 帶 state：普通擺放不報")

    thump._block = false -- 撞壞換圖：引擎改回 false（IsoObject.java:1697）
    checkTrue(runRound(st), "撞壞後再掃一輪")
    checkEq(st.hardN, 0, "(live) blockAll 改 false 的下一輪就不擋")
    thump._block = true
    checkTrue(runRound(st), "改回 true 再掃一輪")
    checkEq(st.hardN, 1, "(live) 改回 true 的下一輪又擋")

    -- (order) 同一張圖普通擺放在前（先被分類、進快取），擋整格的在後：兩輪都只擋後者
    resetWorld()
    put(1020, nil, nil, false)
    put(1024, "IsoThumpable", true, true)
    st = newSensor(60, 4, 0)
    for round = 1, 2 do
        checkTrue(runRound(st), "(order) 第 " .. round .. " 輪完成")
        check(st.hardN == 1 and hardAt(st, 1024) ~= nil,
            "(order) 第 " .. round .. " 輪：只有後面那隻擋整格的是硬障礙（hardN " .. tostring(st.hardN) .. "）")
    end

    -- (non-thump) specialObjects 裡的別種物件（IsoDoor 等沒有 isBlockAllTheSquare）：不擋、不丟錯
    resetWorld()
    put(1020, "IsoDoor", nil, true)
    st = newSensor(60, 4, 0)
    local okRun, done = pcall(runRound, st)
    check(okRun and done == true, "(non-thump) 不是 IsoThumpable 的 special 物件不呼叫 isBlockAllTheSquare（" .. tostring(done) .. "）")
    checkEq(st.hardN, 0, "(non-thump) 不擋")

    -- (probe) 原地轉／倒車探測（probeSquareHard）同一套判定
    resetWorld()
    put(1100, "IsoThumpable", true, true)
    put(1110, nil, nil, false)
    st = newSensor(60, 4, 0)
    local hit, hx, hy = MDADSensor.probeAround(st, VEH, W.cell, 1, 1100.5, Y0)
    check(hit == true and hx == 1100.5 and hy == Y0,
        "(probe) 探測看得到擋整格的建造物（got " .. tostring(hit) .. " " .. tostring(hx) .. "," .. tostring(hy) .. "）")
    checkFalse(MDADSensor.probeAround(st, VEH, W.cell, 1, 1110.5, Y0), "(probe-plain) 同一張圖的普通擺放：探測淨空")
    -- (probe-rear) 倒車探測走 probeRear 的定向 SAT 路徑（召喚的停車點、直線探測也走 probeNear／probeRear）
    local pcell = { getGridSquare = function(_, gx, gy, z) return W.cell:getGridSquare(gx, gy, z) end,
        getVehicles = function() return { iterator = function() return { hasNext = function() return false end } end } end }
    -- 車身中心 x 1105、朝 +x、半長 2：車尾 1103 往後 4m 的條帶蓋到 1100 那格（擋整格）
    local rs, rx, ry, rk = MDADSensor.probeRear(st, VEH, pcell, 1105, Y0, 1, 0, 0, 1, 0.9, 2, 4)
    check(rs == "hard" and rx == 1100.5 and ry == Y0 and rk == "hard",
        "(probe-rear) 車尾後方擋整格的建造物＝hard（got " .. tostring(rs) .. " " .. tostring(rx) .. "," .. tostring(ry)
        .. " " .. tostring(rk) .. "）")
    -- 車身中心 x 1115：條帶 1109–1113 只蓋到 1110 那格（同圖普通擺放）
    checkEq((MDADSensor.probeRear(st, VEH, pcell, 1115, Y0, 1, 0, 0, 1, 0.9, 2, 4)), "clear",
        "(probe-rear) 同圖普通擺放：倒車探測淨空")

    -- 同一格另有被 sprite 分類命中的物件：本身就是 solid 的報 hard，被分成細桿的改報 thumpable（車撞的是整格方塊）
    resetWorld()
    put(1040, "IsoThumpable", true, true, "harness_thump_solid", spriteOf({}, true))
    put(1044, "IsoThumpable", true, true, "harness_thump_thin", spriteOf({ HitByCar = "" }))
    nm, cls = MDADSensor.hardSpriteNear(nil, W.cell, 1040.5, Y0, 0, 1)
    check(nm == "harness_thump_solid" and cls == "hard", "(near-hard) sprite 本身 solid：照報 hard（got " .. tostring(cls) .. "）")
    nm, cls = MDADSensor.hardSpriteNear(nil, W.cell, 1044.5, Y0, 0, 1)
    check(nm == "harness_thump_thin" and cls == "thumpable",
        "(near-over-thin) sprite 分類是細桿、但擋整格：報 thumpable（got " .. tostring(cls) .. "）")
    resetWorld()
end

-- 卡 #880 車庫捲門（COST_GARAGE）：關著的門片帶 GarageDoor＋同一邊的 door／collide 旗標（WallN／WallW 載入時設 collide，
-- IsoWorld.java），開了換成沒有 collide 的門片。Knox Pass 說會替這台車開、在中央帶內、路線跨過門線才照會開的大門處理；其餘
-- （不會開、nil、出錯、沒裝、帶外、平行、掛著拖車、同格另有擋車物）一律整格硬物，和沒有 GarageDoor 屬性的同形牆逐欄相同。
-- 違規證明：temp/card880/fix/vp_garage.py（鏡像裡逐條改壞 Sensor，全部要紅）。
local function scenarioGarageDoor()
    scenario("卡 #880 車庫捲門：會開才照大門處理，其餘一律整格；牆片、一般門、拖車、探測照舊")
    local oldKnox = KnoxPassAPI
    local DX = 1040 -- 捲門那一排（門線＝x=1040，沿 y 橫過整條走廊）
    local function spriteOf(props)
        local coll = props[IsoFlagType.solid] or props[IsoFlagType.collideN] or props[IsoFlagType.collideW]
        local P = { has = function(_, k) return props[k] ~= nil end, get = function(_, k) return props[k] end }
        return { getProperties = function() return P end, shouldHaveCollision = function() return coll ~= nil end }
    end
    local SHUT_W = { GarageDoor = "2", [IsoFlagType.doorW] = "", [IsoFlagType.collideW] = "" }
    local SHUT_N = { GarageDoor = "2", [IsoFlagType.doorN] = "", [IsoFlagType.collideN] = "" }
    local OPEN_W = { GarageDoor = "5", [IsoFlagType.doorW] = "" }
    local towing = nil -- 車子現在拖著的（VEH:getVehicleTowing；"throw"＝讀不到）
    VEH.getVehicleTowing = function() if towing == "throw" then error("tow-fail") end return towing end
    local WALL_W = { [IsoFlagType.collideW] = "" } -- 同形的牆＝修前捲門的分類結果（整格）
    local function put(x, y, name, props)
        local sq = squareAt(x + 0.5, y + 0.5)
        sq._flags = sq._flags or {}
        function sq:getProperties() return { has = function(_, k) return self._flags[k] == true end } end
        local sprite = spriteOf(props)
        local o = { getSpriteName = function() return name end, getSprite = function() return sprite end, getType = function() return nil end }
        sq._objs:add(o)
        for k in pairs(props) do if k == IsoFlagType.doorN or k == IsoFlagType.doorW then sq._flags[k] = true end end
        return o, sq
    end
    local asked
    local function api(answer, why)
        asked = {}
        KnoxPassAPI = { VERSION = 4, willOpenFor = function(v, obj)
            asked[#asked + 1] = obj
            assert(v == VEH, "vehicle")
            if answer == "throw" then error("knox-fail") end
            return answer, why
        end }
    end
    local function rowOf(name, props)
        resetWorld()
        for y = 1993, 2007 do put(DX, y, name, props) end
    end
    local function scan(near, tow)
        local st = newSensor(60, 4, 0)
        st.gateNearM, st.selfTrailer = near or 10, tow
        checkTrue(runRound(st), "掃描完成")
        return st
    end
    -- 帶內門格的硬點數（格心方塊與格緣薄牆都算；薄牆的點在四分之一格，帶外最近的一點離中線 2.75m）
    local function inBand(st)
        local n = 0
        for i = 1, st.hardN do
            if st.hardX[i] >= DX and st.hardX[i] < DX + 1 and math.abs(st.hardY[i] - Y0) < 2.6 then n = n + 1 end
        end
        return n
    end
    local function same(st, ref, tag)
        local diff = nil
        for _, k in ipairs({ "hardN", "softN", "sig", "scanEndS", "gateX", "gateHard", "slowX", "slowY", "rampN", "rampFirstS", "rampLastS" }) do
            if st[k] ~= ref[k] then diff = k .. "=" .. show(st[k]) .. "／" .. show(ref[k]) end
        end
        for _, a in ipairs({ "hardX", "hardY", "hardR", "hardB", "hardS", "hardL", "hardLc", "hardW" }) do
            for i = 1, ref.hardN do
                if st[a][i] ~= ref[a][i] then diff = a .. "[" .. i .. "]" end
            end
        end
        check(diff == nil, tag .. "：和同形的牆逐欄相同（不同：" .. tostring(diff) .. "）")
    end

    KnoxPassAPI = nil
    rowOf("harness_wall_w", WALL_W)
    local ref = scan()
    check(inBand(ref) > 0 and ref.gateX == nil and ref.scanEndS > 50, "對照：同形的牆＝帶內整格硬物、不截前緣")

    -- (yes-far) 會開、還遠：帶內不當硬物、前緣截在門前一步；帶外仍是硬物
    api(true)
    rowOf("walls_garage_01_1", SHUT_W)
    local st = scan()
    check(inBand(st) == 0 and st.gateX == DX + 0.5 and st.gateHard == false and st.scanEndS < DX - X0,
        "(yes-far) 帶內放行、前緣截在門前（帶內硬點 " .. inBand(st) .. " gate " .. show(st.gateX) .. "/" .. show(st.gateHard)
        .. " end " .. show(st.scanEndS) .. "）")
    check(st.hardN > 0 and #asked > 0, "(yes-far) 帶外的門片照舊是硬物（" .. st.hardN .. " 點）")
    -- (yes-near) 會開、已接近：退回整格硬物；門閂住後拉遠也不變回遠處
    st = scan(60)
    check(inBand(st) > 0 and st.gateHard == "near" and st.hardB[1] == 0.5,
        "(yes-near) 接近時整格硬物（帶內硬點 " .. inBand(st) .. " gateHard " .. show(st.gateHard) .. "）")
    st.gateNearM = 10
    checkTrue(runRound(st), "再掃一輪")
    check(inBand(st) > 0 and st.gateHard == "latch", "(yes-latch) 退回過的門不再放行（" .. show(st.gateHard) .. "）")

    -- (no-*) 不會開、nil、非 true、出錯、沒裝、API 不是函式：逐欄同牆
    for _, c in ipairs({ { "no", false }, { "nil", nil }, { "one", 1 }, { "throw", "throw" } }) do
        api(c[2])
        rowOf("walls_garage_01_1", SHUT_W)
        st = scan()
        same(st, ref, "(no-" .. c[1] .. ")")
        check(#asked > 0 and st.gateNoX == nil, "(no-" .. c[1] .. ") 問過、沒有原因就不提示")
    end
    KnoxPassAPI = nil
    rowOf("walls_garage_01_1", SHUT_W)
    same(scan(), ref, "(no-absent)")
    KnoxPassAPI = { VERSION = 4 }
    same(scan(), ref, "(no-badapi)")
    -- (no-why) 不會開並帶原因：照舊整格，另記原因給 Driver 提示
    api(false, "NotRegistered")
    rowOf("walls_garage_01_1", SHUT_W)
    st = scan()
    same(st, ref, "(no-why)")
    check(st.gateNoWhy == "NotRegistered" and st.gateNoX == DX + 0.5, "(no-why) 記下原因（" .. show(st.gateNoWhy) .. "）")

    -- (tow) 掛著拖車：完全照舊，連問都不問
    api(true)
    rowOf("walls_garage_01_1", SHUT_W)
    st = scan(10, { _class = "BaseVehicle" })
    same(st, ref, "(tow)")
    checkEq(#asked, 0, "(tow) 掛著拖車不問 Knox Pass")
    api(false, "NotRegistered")
    checkNil(scan(10, { _class = "BaseVehicle" }).gateNoX, "(tow) 也不提示")
    -- (tow-late) 啟動自駕時還沒接上（selfTrailer nil）、車子現在拖著：照舊；讀不到有沒有拖車也照舊
    for _, t in ipairs({ { _class = "BaseVehicle" }, "throw" }) do
        api(true)
        rowOf("walls_garage_01_1", SHUT_W)
        towing = t
        same(scan(), ref, "(tow-late) " .. type(t))
        checkEq(#asked, 0, "(tow-late) 不問 Knox Pass（" .. type(t) .. "）")
        towing = nil
    end

    -- (cell) 同一格還有別的擋車物：照擋、不記成會開的門（放在門片前或後都一樣）
    api(true)
    for _, first in ipairs({ true, false }) do
        resetWorld()
        for y = 1993, 2007 do
            if first then put(DX, y, "harness_box", { [IsoFlagType.solid] = "" }) end
            put(DX, y, "walls_garage_01_1", SHUT_W)
            if not first then put(DX, y, "harness_box", { [IsoFlagType.solid] = "" }) end
        end
        same(scan(), ref, "(cell) 同格另有硬物、" .. (first and "在前" or "在後"))
    end
    resetWorld()
    for y = 1993, 2007 do
        local _, sq = put(DX, y, "walls_garage_01_1", SHUT_W)
        sq._spec:add({ _class = "IsoThumpable", isBlockAllTheSquare = function() return true end, getSpriteName = function() return "x" end })
    end
    same(scan(), ref, "(cell) 同格另有擋整格的建造物")
    for _, wFirst in ipairs({ true, false }) do
        resetWorld()
        for y = 1993, 2007 do
            if wFirst then put(DX, y, "walls_garage_01_1", SHUT_W) end
            put(DX, y, "walls_garage_01_4", SHUT_N)
            if not wFirst then put(DX, y, "walls_garage_01_1", SHUT_W) end
        end
        same(scan(), ref, "(cell) 同格兩片不同向的捲門、" .. (wFirst and "西緣" or "北緣") .. "在前")
    end
    -- (cell-after) 不放行時照舊當場停看：排在門片後面的慢格、坡面不多記（舊制是硬物就停）
    for _, extra in ipairs({ { "harness_slow", { CarSlowFactor = "10" } }, { "harness_ramp",
            { [IsoFlagType.solidfloor] = "", PhysicsMesh = "", SlopedSurfaceDirection = "" } } }) do
        local function row(name, props)
            resetWorld()
            for y = 1993, 2007 do put(DX, y, name, props) put(DX, y, extra[1], extra[2]) end
            return scan()
        end
        KnoxPassAPI = nil
        local cref = row("harness_wall_w", WALL_W)
        same(row("walls_garage_01_1", SHUT_W), cref, "(cell-after) " .. extra[1] .. "、沒裝")
        api(false)
        same(row("walls_garage_01_1", SHUT_W), cref, "(cell-after) " .. extra[1] .. "、不會開")
    end
    -- 同格的樹幹不會因為門會開就消失
    api(true)
    resetWorld()
    for y = 1993, 2007 do put(DX, y, "walls_garage_01_1", SHUT_W) put(DX, y, "lighting_outdoor_01_16", { StopCar = "" }) end
    st = scan()
    local boxes = 0
    for i = 1, st.hardN do if math.abs(st.hardY[i] - Y0) < 2.6 and st.hardB[i] == 0.5 then boxes = boxes + 1 end end
    check(inBand(st) > 0 and boxes == 0 and st.gateX == DX + 0.5,
        "(cell) 門放行、帶內同格的燈柱照擋（帶內硬點 " .. inBand(st) .. "、整格 " .. boxes .. "）")
    -- (mix) 每片各問各的：只有回 true 的那片放行
    resetWorld()
    local yes = {}
    for y = 1993, 2007 do yes[y] = put(DX, y, "walls_garage_01_1", SHUT_W) end
    KnoxPassAPI = { VERSION = 4, willOpenFor = function(_, obj) return obj == yes[2000] end }
    st = scan()
    local open0, shut1 = true, false
    for i = 1, st.hardN do
        if st.hardX[i] == DX + 0.5 and st.hardY[i] == 2000.5 then open0 = false end
        if st.hardX[i] == DX + 0.5 and st.hardY[i] == 1999.5 then shut1 = true end
    end
    check(open0 and shut1, "(mix) 會開的那片放行、旁邊那片照擋（" .. show(open0) .. "/" .. show(shut1) .. "）")

    -- (side) 門線和路線平行（車庫就在路邊）：沒跨過，照舊整格、不截前緣
    local function sideRow(name, props)
        resetWorld()
        for x = 1010, 1050 do put(x, 2002, name, props) end
        return scan()
    end
    KnoxPassAPI = nil
    local sref = sideRow("harness_wall_n", { [IsoFlagType.collideN] = "" })
    api(true)
    st = sideRow("walls_garage_01_4", SHUT_N)
    check(#asked == 0 and st.hardN > 0, "(side) 沒跨過門線就不問、仍有硬點")
    same(st, sref, "(side)")

    -- (open) 開著的門片（沒有 collide）不擋
    api(true)
    rowOf("walls_garage_01_9", OPEN_W)
    checkEq(scan().hardN, 0, "(open) 開著的捲門不擋")
    -- (toggle) 同一份快取連掃：關（沒裝 Knox Pass 照擋）→開→又關
    KnoxPassAPI = nil
    st = newSensor(60, 4, 0)
    st.gateNearM = 10
    for i, c in ipairs({ { "walls_garage_01_1", SHUT_W }, { "walls_garage_01_9", OPEN_W }, { "walls_garage_01_1", SHUT_W } }) do
        rowOf(c[1], c[2])
        checkTrue(runRound(st), "掃描完成")
        check((st.hardN > 0) == (i ~= 2), "(toggle) 第 " .. i .. " 輪（硬點 " .. st.hardN .. "）")
    end
    -- (walls) 三種牆與不成對的旗標：不問、照舊整格
    api(true)
    for _, c in ipairs({ { "walls_commercial_01_16", WALL_W }, { "walls_exterior_house_01_16", WALL_W },
            { "walls_interior_house_03_16", WALL_W }, { "walls_garage_01_24", WALL_W },
            { "walls_exterior_wooden_01_24", WALL_W }, { "walls_exterior_house_02_16", WALL_W },
            -- 有門又有碰撞、但不是車庫捲門（矮柵門：HoppableW 載入時也設 collideW，IsoWorld.java:887-888）
            { "fixtures_doors_fences_01_0", { [IsoFlagType.doorW] = "", HoppableW = "", [IsoFlagType.collideW] = "" } },
            { "harness_mismatch_n", { GarageDoor = "6", [IsoFlagType.doorN] = "", [IsoFlagType.collideW] = "" } },
            { "harness_mismatch_w", { GarageDoor = "6", [IsoFlagType.doorW] = "", [IsoFlagType.collideN] = "" } } }) do
        rowOf(c[1], c[2])
        same(scan(), ref, "(walls) " .. c[1])
    end
    checkEq(#asked, 0, "(walls) 牆不問 Knox Pass")
    -- (gate) 一般門 fixtures_doors_fences_01_32（DoorWallW＋doorW、沒有 collide）照舊：關著＝格緣薄牆、會開＝放行
    local function gateRow()
        rowOf("fixtures_doors_fences_01_32", { [IsoFlagType.doorW] = "" })
        for y = 1993, 2007 do W.sq[key(DX, y)]._flags[IsoFlagType.DoorWallW] = true end
        return scan()
    end
    KnoxPassAPI = nil
    st = gateRow()
    check(inBand(st) > 0 and st.hardX[1] < DX + 0.2 and st.gateX == nil, "(gate) 一般門關著＝格緣薄牆（x " .. show(st.hardX[1]) .. "）")
    api(true)
    check(inBand(gateRow()) == 0 and #asked > 0, "(gate) 一般門會開＝照舊放行")

    -- (probe) 倒車、原地轉、起步探測與命中物身分：關著的捲門一律硬物，不問 Knox Pass
    api(true)
    rowOf("walls_garage_01_1", SHUT_W)
    st = newSensor(60, 4, 0)
    checkTrue((MDADSensor.probeAround(st, VEH, W.cell, 1, DX + 0.5, Y0)), "(probe) 原地轉探測＝硬物")
    local nm, cls = MDADSensor.hardSpriteNear(st, W.cell, DX + 0.5, Y0, 0, 0)
    check(nm == "walls_garage_01_1" and cls == "hard", "(probe) 命中物報得出名字（" .. show(nm) .. "/" .. show(cls) .. "）")
    checkEq(#asked, 0, "(probe) 探測不問 Knox Pass")
    -- (closed-at) 倒車前再看一次門：關著＝真、開著的門片＝假（Drive.gateShutRetry 靠它提示「沒有打開」）
    checkTrue(MDADSensor.gateClosedAt(st, VEH, W.cell, DX + 0.5, Y0), "(closed-at) 關著的捲門")
    rowOf("walls_garage_01_9", OPEN_W)
    checkFalse(MDADSensor.gateClosedAt(st, VEH, W.cell, DX + 0.5, Y0), "(closed-at) 開著的捲門")
    KnoxPassAPI, VEH.getVehicleTowing = oldKnox, nil
    resetWorld()
end

-- =====================================================================
-- 1026i E6：傾斜／翻覆車的俯視輪廓（MDADSensor.vehFootprint）。正式服 Riverside 一台車頭朝下立著的 SemiTrailerVan
-- （objdump：up=(0.389,−0.921,0)、fwd=(0,0,−1)、ext 2.20×2.28×9.58、com.y 2.28）：舊四角只取局部 y＝0，看到的是
-- 路線左側 l +2.4…+3.3 一條；物理箱投地伸到 l −0.71（車道中央），4 人 40–67 km/h 撞停。
-- 違規證明（temp/vp_1026i.py）：拿掉傾斜分支（vehFootprint 一律回四角）＝(tilt-*) 紅；門檻 VEH_TILT_SLACK 放寬到 0＝
-- (upright-pitch) 紅；凸包不含 y＝0 四角＝(tilt-super) 紅；凸包沿用直立步距＝(tilt-max) 紅；SAT 只取兩條邊＝(tilt-sat-hex) 紅。
-- =====================================================================
local function scenarioTiltedOutline()
    scenario("1026i 傾斜車輪廓：立起來的拖車伸進車道要看到；直立車（含 2° 俯仰）輪廓逐點同修前")
    resetWorld()
    BaseVehicle = {
        allocVector3f = function()
            local v = { _x = 0, _y = 0, _z = 0 }
            function v:set(x, y, z) self._x, self._y, self._z = x, y, z or 0 return self end
            function v:x() return self._x end
            function v:y() return self._y end
            function v:z() return self._z end
            return v
        end,
        releaseVector3f = function() end,
    }
    -- 剛體：世界 = 原點 + lx·A + ly·U + lz·F（三軸皆為世界 (x, y, 高度)）
    local function newBody(id, ox, oy, A, U, F, ew, eh, el, comY, comZ)
        local ext = { x = function() return ew end, y = function() return eh end, z = function() return el end }
        local com = { x = function() return 0 end, y = function() return comY end, z = function() return comZ end }
        local script = { getExtents = function() return ext end, getCenterOfMassOffset = function() return com end }
        local car = { _x = ox, _y = oy, _stopped = true }
        function car:getId() return id end
        function car:getX() return self._x end
        function car:getY() return self._y end
        function car:isStopped() return self._stopped end
        function car:getScript() return script end
        function car:getWorldPos(lx, ly, lz, out)
            return out:set(self._x + lx * A[1] + ly * U[1] + lz * F[1], self._y + lx * A[2] + ly * U[2] + lz * F[2],
                lx * A[3] + ly * U[3] + lz * F[3])
        end
        return car
    end
    -- 平放：航向 h、俯仰 p（車頭往上抬 p rad，繞車寬軸）
    local function flat(id, ox, oy, h, p)
        local c, s, cp, sp = math.cos(h), math.sin(h), math.cos(p), math.sin(p)
        return newBody(id, ox, oy, { -s, c, 0 }, { -c * sp, -s * sp, cp }, { c * cp, s * cp, sp }, 1.8, 1.5, 4.6, 0.6, 0)
    end
    -- 修前演算法（手抄 1026i 前的 pushVehicleOutline：y＝0 四角、周長步距、每邊 floor(len/step) 點、中心）
    local function oldOutline(car)
        local o = BaseVehicle.allocVector3f()
        local hw, hl = 0.9, 2.3
        local cz = car:getScript():getCenterOfMassOffset():z()
        local P = {}
        for _, c in ipairs({ { -1, 1 }, { 1, 1 }, { 1, -1 }, { -1, -1 } }) do
            car:getWorldPos(c[1] * hw, 0, cz + c[2] * hl, o)
            P[#P + 1] = { o:x(), o:y() }
        end
        local function d(a, b) return math.sqrt((b[1] - a[1]) ^ 2 + (b[2] - a[2]) ^ 2) end
        local e = { d(P[1], P[2]), d(P[2], P[3]), d(P[3], P[4]), d(P[4], P[1]) }
        local perim = e[1] + e[2] + e[3] + e[4]
        local step = 0.3
        if perim / step > 63 then step = perim / 63 end
        local pts = {}
        for i = 1, 4 do
            local a, b = P[i], P[i % 4 + 1]
            local n = math.floor(e[i] / step)
            if n < 1 then n = 1 end
            for k = 0, n - 1 do
                local t = k / n
                pts[#pts + 1] = { a[1] + (b[1] - a[1]) * t, a[2] + (b[2] - a[2]) * t }
            end
        end
        pts[#pts + 1] = { (P[1][1] + P[3][1]) * 0.5, (P[1][2] + P[3][2]) * 0.5 }
        return pts
    end
    local function vehPts(st, cx, cy, r)
        local pts = {}
        for i = 1, st.hardN do
            if st.hardV[i] and math.abs(st.hardX[i] - cx) <= r and math.abs(st.hardY[i] - cy) <= r then
                pts[#pts + 1] = { st.hardX[i], st.hardY[i], st.hardL[i] }
            end
        end
        return pts
    end
    local function sameSet(a, b)
        if #a ~= #b then return false end
        local function lt(p, q) return p[1] < q[1] or (p[1] == q[1] and p[2] < q[2]) end
        table.sort(a, lt)
        table.sort(b, lt)
        for i = 1, #a do
            if a[i][1] ~= b[i][1] or a[i][2] ~= b[i][2] then return false end
        end
        return true
    end
    local function register(car, x0, x1, y0, y1)
        for gx = math.floor(x0), math.floor(x1) do
            for gy = math.floor(y0), math.floor(y1) do
                local sq = squareAt(gx + 0.5, gy + 0.5)
                sq._veh = car
                function sq:getVehicleContainer() return self._veh end
            end
        end
    end
    -- 任意姿態：寬 A=(1,0,0)、高 U=(0,0,1)、長 F=(0,1,0) 依序繞 F 滾、繞 A 俯仰、繞高度軸偏航
    local function rot(yaw, pitch, roll)
        local function apply(x, y, h)
            local c, s = math.cos(roll), math.sin(roll)
            x, h = x * c - h * s, x * s + h * c
            c, s = math.cos(pitch), math.sin(pitch)
            y, h = y * c - h * s, y * s + h * c
            c, s = math.cos(yaw), math.sin(yaw)
            return { x * c - y * s, x * s + y * c, h }
        end
        return apply(1, 0, 0), apply(0, 0, 1), apply(0, 1, 0)
    end
    -- 立著的拖車（objdump 原值）：車頭朝下、車頂朝世界 −y 偏 +x，再繞車寬軸偏 0.004 rad（fwd 水平分量 0.004＝
    -- 凸包多兩條 4cm 短邊）；只在 y＝0 那條登記格（引擎多邊形也只蓋到那裡）
    local a, b = math.asin(0.389), 0.004
    local TX, TY = X0 + 30.3, Y0 + 2.87
    local trailer = newBody(41, TX, TY, { -math.cos(a), -math.sin(a), 0 },
        { math.sin(a) * math.cos(b), -math.cos(a) * math.cos(b), -math.sin(b) },
        { -math.sin(a) * math.sin(b), math.cos(a) * math.sin(b), -math.cos(b) }, 2.20, 2.28, 9.58, 2.28, 2.62)
    trailer._stopped = false -- 第一輪當行進車（pushTraffic），第二輪位置沒動＝停車輪廓（pushVehicleOutline）
    register(trailer, TX - 1.2, TX + 1.2, TY - 0.6, TY + 0.6)
    -- 直立車：完全平放、俯仰 2°（坡道／懸吊：超出量 0.044m < 輪廓圓 0.15）
    local up0 = flat(42, X0 + 45, Y0 + 3, 0.3, 0)
    local up2 = flat(43, X0 + 55, Y0 - 3, -0.2, math.rad(2))
    register(up0, X0 + 43, X0 + 47, Y0 + 2, Y0 + 4)
    register(up2, X0 + 53, X0 + 57, Y0 - 4, Y0 - 2)
    -- 16m 長車側翻 88°：凸包六角、兩條 9cm 短邊；舊步距（周長／63）會推到 65 點＝超出整台預留的 64
    local bA, bU, bF = rot(3.2530129044868, -0.04473084474774, -1.5382502785044)
    local bus = newBody(44, X0 + 70, Y0, bA, bU, bF, 3.0, 3.2, 16, 1.5, 0)
    register(bus, X0 + 68, X0 + 72, Y0 - 1, Y0 + 1)
    local st = newSensor(80, 4, 0)
    checkTrue(runRound(st), "第一輪完成")
    local ti
    for i = 1, st.trfN do if st.trfId[i] == 41 then ti = i end end
    checkTrue(ti ~= nil and st.trfL0[ti] < -0.65 and st.trfL0[ti] > -0.75,
        "(tilt-trf) 行進車 l 區間下緣＝物理箱投地 −0.71（舊四角 +2.44）（實得 " .. show(ti and st.trfL0[ti]) .. "）")
    checkTrue(runRound(st), "第二輪完成")
    local tp = vehPts(st, TX, Y0, 6)
    local lo, hi, inLane = math.huge, -math.huge, false
    for _, p in ipairs(tp) do
        if p[3] < lo then lo = p[3] end
        if p[3] > hi then hi = p[3] end
        if math.abs(p[3]) <= 0.3 then inLane = true end
    end
    checkTrue(#tp > 0 and lo < -0.65 and lo > -0.75,
        "(tilt-outline) 拖車輪廓伸到 l −0.71（車道中央在 l 0；舊四角最低 +2.44）（實得 " .. show(lo) .. "）")
    checkTrue(inLane, "(tilt-outline) 路線上（|l|≤0.3）有拖車輪廓點")
    checkTrue(hi > 3.25, "(tilt-super) 凸包含 y＝0 四角（舊輪廓 l 最高 +3.30 仍在）（實得 " .. show(hi) .. "）")
    local bp = vehPts(st, X0 + 70, Y0, 9)
    checkTrue(#bp > 0 and #bp <= 64, "(tilt-max) 側翻長車整台輪廓點 ≤ VEH_OUTLINE_MAX 64（實得 " .. #bp .. "）")
    checkEq(st.vehTiltN, 2, "(tilt-tele) 快照記兩台傾斜輪廓（拖車、側翻長車）")
    checkNear(st.vehTiltM, 3.42, 1e-3, "(tilt-tele) 最大超出量＝拖車 up 水平分量 ~1×箱頂離 y＝0 的 3.42m")
    -- 直立兩台：hardV 點與修前演算法逐點相同（世界座標 ==）
    checkTrue(sameSet(vehPts(st, X0 + 45, Y0 + 3, 4), oldOutline(up0)), "(upright-flat) 平放車輪廓逐點同修前")
    checkTrue(sameSet(vehPts(st, X0 + 55, Y0 - 3, 4), oldOutline(up2)), "(upright-pitch) 俯仰 2° 的車輪廓逐點同修前")
    -- 側帶 SAT：路線上 4.6×1.8 的長方形（l 0）碰得到立著的拖車；舊四角在 l +2.44 以上＝分離
    local o = BaseVehicle.allocVector3f()
    checkTrue(MDADSensor.stripHitsVehicle(trailer, o, TX, Y0, 1, 0, 0, 1, 2.3, 0.9),
        "(tilt-sat) 車道上的長方形與立著的拖車相交")
    checkFalse(MDADSensor.stripHitsVehicle(trailer, o, TX, Y0 - 1.75, 1, 0, 0, 1, 2.3, 0.9),
        "(tilt-sat) 拖車投地最低 −0.71 之外（長方形上緣 −0.85）＝分離")
    checkFalse(MDADSensor.stripHitsVehicle(up0, o, X0 + 45, Y0, 1, 0, 0, 1, 2.3, 0.9),
        "(upright-sat) 平放車在 l +3 附近、路線上的長方形分離")
    -- 六角凸包要用全部邊的軸：切角外 1×1 的方塊只在第三條邊的軸上分離（只用兩條邊＝誤判相交）
    local rA, rU, rF = rot(0.3, 0.5, 0.7)
    local rolled = newBody(45, X0 + 200, Y0 + 50, rA, rU, rF, 1.8, 1.5, 4.6, 0.6, 0)
    checkFalse(MDADSensor.stripHitsVehicle(rolled, o, X0 + 200 - 2.4, Y0 + 50 - 3.0, 1, 0, 0, 1, 0.5, 0.5),
        "(tilt-sat-hex) 六角凸包切角外的方塊＝分離")
    checkTrue(MDADSensor.stripHitsVehicle(rolled, o, X0 + 200, Y0 + 50, 1, 0, 0, 1, 0.5, 0.5),
        "(tilt-sat-hex) 凸包中心的方塊＝相交")
    BaseVehicle = nil
end

-- =====================================================================
-- GH#9：driveway 專用的 probeSide 精準直行帶與硬物／鋪面診斷 detail
-- =====================================================================
local function scenarioDrivewayProbe()
    scenario("GH#9 driveway probeSide：中門三格淨空、牆與開門同格、各類硬物與鋪面 detail、非 driveway 不變")
    resetWorld()
    local oldBaseVehicle, oldIsClient, oldSafeHouse = BaseVehicle, isClient, SafeHouse
    BaseVehicle = {
        allocVector3f = function()
            local v = { _x = 0, _y = 0, _z = 0 }
            function v:set(x, y, z) self._x, self._y, self._z = x, y, z or 0 return self end
            function v:x() return self._x end
            function v:y() return self._y end
            function v:z() return self._z end
            return v
        end,
        releaseVector3f = function() end,
    }
    local clientMode, allowSafe = false, true
    isClient = function() return clientMode end
    SafeHouse = { isSafehouseAllowTrepass = function() return allowSafe end }

    local function propsOf(flags)
        return {
            has = function(_, k) return flags[k] ~= nil end,
            get = function(_, k) return flags[k] end,
        }
    end
    local function spriteOf(flags, solid)
        local pr = propsOf(flags)
        return {
            shouldHaveCollision = function() return solid == true end,
            getProperties = function() return pr end,
        }
    end
    local function floorObj(name, water)
        local fl = { [IsoFlagType.solidfloor] = true }
        if water then
            fl[IsoFlagType.water] = true
            fl[IsoFlagType.solidtrans] = true
        end
        local sp = spriteOf(fl, water == true)
        return {
            getSpriteName = function() return name end,
            getSprite = function() return sp end,
            getProperties = function() return sp:getProperties() end,
            getType = function() return nil end,
        }
    end
    local function mkTile(gx, gy, floorName, outside, room, water)
        local sq = newSquare()
        sq._flags = {}
        sq._outside = outside ~= false
        sq._room = room
        sq.isOutside = function(self) return self._outside end
        sq.getRoom = function(self) return self._room end
        sq.getProperties = function(self) return propsOf(self._flags) end
        if floorName then
            local f = floorObj(floorName, water)
            sq._floor = f
            sq._objs:add(f)
        end
        W.sq[key(gx, gy)] = sq
        return sq
    end
    local function addDoor(sq, north, open, name)
        local dFlag = north and IsoFlagType.doorN or IsoFlagType.doorW
        local dwFlag = north and IsoFlagType.DoorWallN or IsoFlagType.DoorWallW
        sq._flags[dFlag] = true
        sq._flags[dwFlag] = true
        sq._flags[IsoFlagType.open] = open and true or nil
        local sp = spriteOf({ [dFlag] = true }, false)
        sq._objs:add({
            _class = "IsoDoor",
            getSpriteName = function() return name or (open and "fixtures_doors_fences_01_39" or "fixtures_doors_fences_01_34") end,
            getSprite = function() return sp end,
            getProperties = function() return sp:getProperties() end,
            getType = function() return nil end,
        })
    end
    local function addWall(sq, name, wallFlag)
        local fl = { [wallFlag or IsoFlagType.WallW] = true, [IsoFlagType.collideW] = true }
        local sp = spriteOf(fl, true)
        sq._objs:add({
            getSpriteName = function() return name or "walls_exterior_house_01_16" end,
            getSprite = function() return sp end,
            getProperties = function() return sp:getProperties() end,
            getType = function() return nil end,
        })
    end

    local pcell = {
        _vehs = {},
        getGridSquare = function(_, gx, gy, _)
            return W.sq[key(gx, gy)]
        end,
        getVehicles = function(self)
            local i, list = 0, self._vehs
            return {
                iterator = function()
                    return {
                        hasNext = function() return i < #list end,
                        next = function() i = i + 1 return list[i] end,
                    }
                end,
            }
        end,
    }
    local player = { _class = "IsoPlayer" }
    local st = MDADSensor.newState()

    -- (midgate) 重建 Riverside Motel 中門：6218/6223 草地，6219 柏油＋開門（排前）＋西磚柱東面牆，6220..6222 三格淨空柏油（6222 帶開門）
    for gx = 6218, 6223 do
        for gy = 5260, 5280 do
            local fl = (gx >= 6219 and gx <= 6222) and "blends_street_01_96" or "blends_natural_01_21"
            mkTile(gx, gy, fl, true, nil, false)
        end
    end
    local sqWallDoor = W.sq[key(6219, 5274)]
    addDoor(sqWallDoor, false, true, "fixtures_doors_fences_01_39") -- 開門故意排在牆前面
    addWall(sqWallDoor, "walls_exterior_house_01_16", IsoFlagType.WallW)
    addDoor(W.sq[key(6219, 5275)], false, true, "fixtures_doors_fences_01_38")
    addDoor(W.sq[key(6222, 5274)], false, true, "fixtures_doors_fences_01_47")
    addDoor(W.sq[key(6222, 5275)], false, true, "fixtures_doors_fences_01_46")

    -- 舊寬帶 halfN=1.75 走 x=6221.5：撞到 6219 牆，且 detail 報 wall（開門不得蓋過牆）
    local s1, hx1, hy1, k1, d1 = MDADSensor.probeSide(st, VEH, pcell, 6221.5, 5270, 0, -1, 1, 0, 8, 1.75, player)
    check(s1 == "hard" and hx1 == 6219.5 and hy1 == 5274.5 and k1 == "hard" and d1 == "wall",
        "(midgate-1.75) 舊寬帶 1.75m 命中 (6219,5274) 牆（got "
        .. tostring(s1) .. "," .. tostring(hx1) .. "," .. tostring(hy1) .. "," .. tostring(k1) .. "," .. tostring(d1) .. "）")
    -- 窄帶 halfN=1.46 (CarNormal squeeze+0.55) 與 halfN=1.45 (1.80m squeeze+0.45)：精準通過 6220..6222
    local s2 = MDADSensor.probeSide(st, VEH, pcell, 6221.5, 5270, 0, -1, 1, 0, 8, 1.46, player)
    checkEq(s2, "clear", "(midgate-1.46) CarNormal 窄帶 1.46m 精準通過 3 格門洞不碰 6219/6223")
    local s3 = MDADSensor.probeSide(st, VEH, pcell, 6221.5, 5270, 0, -1, 1, 0, 8, 1.45, player)
    checkEq(s3, "clear", "(midgate-1.45) 1.80m 緊窄帶 1.45m 精準通過 3 格門洞")
    -- 寬車邊界相切 halfN=1.50：必命中 6219（不可把相切判 clear）
    local s4, hx4, hy4, k4, d4 = MDADSensor.probeSide(st, VEH, pcell, 6221.5, 5270, 0, -1, 1, 0, 8, 1.50, player)
    check(s4 == "hard" and hx4 == 6219.5 and hy4 == 5274.5 and k4 == "hard" and d4 == "wall",
        "(midgate-1.50-tangent) 邊界相切 1.50m 必命中硬格牆（got " .. tostring(s4) .. "/" .. tostring(d4) .. "）")

    -- (closed-door) 單格關門：報 hard / door
    addDoor(W.sq[key(6221, 5274)], true, false, "fixtures_doors_fences_01_34")
    local sd, hxd, hyd, kd, dd = MDADSensor.probeSide(st, VEH, pcell, 6221.5, 5270, 0, -1, 1, 0, 8, 1.45, player)
    check(sd == "hard" and hxd == 6221.5 and hyd == 5274.5 and kd == "hard" and dd == "door",
        "(closed-door) 關門命中回 hard/door（got " .. tostring(sd) .. "/" .. tostring(kd) .. "/" .. tostring(dd) .. "）")

    -- (non-driveway) 非 driveway 呼叫（最後參數 nil）：行為與修前逐位元相同，detail 為 nil，且草地不判 hard
    local ns, nhx, nhy, nk, nd = MDADSensor.probeSide(st, VEH, pcell, 6219.5, 5274.5, 0, -1, 1, 0, 0.2, 0.2, nil)
    check(ns == "hard" and nhx == 6219.5 and nhy == 5274.5 and nk == "hard" and nd == nil,
        "(non-driveway-hard) 非 driveway 呼叫 detail 保持 nil（got " .. tostring(ns) .. "/" .. tostring(nk) .. "/" .. tostring(nd) .. "）")
    local ng, _, _, _, ngd = MDADSensor.probeSide(st, VEH, pcell, 6218.5, 5270.5, 0, -1, 1, 0, 0.2, 0.2, nil)
    check(ng == "clear" and ngd == nil, "(non-driveway-grass) 非 driveway 呼叫不擋草地")

    -- (details) 逐一驗證硬物／水／鋪面／室內／未載入／安全屋／步行玩家／他車的 detail
    local function probeOne(gx, gy)
        return MDADSensor.probeSide(st, VEH, pcell, gx + 0.5, gy + 0.5, 1, 0, 0, 1, 0.2, 0.2, player)
    end
    local gx0, gy0 = 7000, 7000
    -- thumpable
    local sqT = mkTile(gx0 + 1, gy0, "blends_street_01_16", true, nil, false)
    local thSp = spriteOf({ BlocksPlacement = "" }, false)
    local thObj = { _class = "IsoThumpable", getSpriteName = function() return "carpentry_wall_01" end,
        getSprite = function() return thSp end, getProperties = function() return thSp:getProperties() end,
        getType = function() return nil end, isBlockAllTheSquare = function() return true end }
    sqT._objs:add(thObj); sqT._spec:add(thObj)
    local a, _, _, b, c = probeOne(gx0 + 1, gy0)
    check(a == "hard" and b == "hard" and c == "thumpable", "(detail-thumpable) got " .. tostring(a) .. "/" .. tostring(b) .. "/" .. tostring(c))
    -- tree
    local sqTr = mkTile(gx0 + 2, gy0, "blends_street_01_16", true, nil, false)
    local trSp = spriteOf({}, false)
    sqTr._objs:add({ _class = "IsoTree", getSpriteName = function() return "e_americanholly_1_1" end,
        getSprite = function() return trSp end, getProperties = function() return trSp:getProperties() end, getType = function() return nil end })
    a, _, _, b, c = probeOne(gx0 + 2, gy0)
    check(a == "hard" and b == "hardThin" and c == "tree", "(detail-tree) got " .. tostring(a) .. "/" .. tostring(b) .. "/" .. tostring(c))
    -- thin post
    local sqP = mkTile(gx0 + 3, gy0, "blends_street_01_16", true, nil, false)
    local pSp = spriteOf({ HitByCar = "" }, false)
    sqP._objs:add({ getSpriteName = function() return "fencing_01_19" end,
        getSprite = function() return pSp end, getProperties = function() return pSp:getProperties() end, getType = function() return nil end })
    a, _, _, b, c = probeOne(gx0 + 3, gy0)
    check(a == "hard" and b == "hardThin" and c == "thin", "(detail-thin) got " .. tostring(a) .. "/" .. tostring(b) .. "/" .. tostring(c))
    -- plain solid
    local sqS = mkTile(gx0 + 4, gy0, "blends_street_01_16", true, nil, false)
    local sSp = spriteOf({ [IsoFlagType.solid] = true }, true)
    sqS._objs:add({ getSpriteName = function() return "industry_01_0" end,
        getSprite = function() return sSp end, getProperties = function() return sSp:getProperties() end, getType = function() return nil end })
    a, _, _, b, c = probeOne(gx0 + 4, gy0)
    check(a == "hard" and b == "hard" and c == "solid", "(detail-solid) got " .. tostring(a) .. "/" .. tostring(b) .. "/" .. tostring(c))
    -- water
    mkTile(gx0 + 5, gy0, "blends_natural_02_1", true, nil, true)
    a, _, _, b, c = probeOne(gx0 + 5, gy0)
    check(a == "hard" and b == "water" and c == "water", "(detail-water) got " .. tostring(a) .. "/" .. tostring(b) .. "/" .. tostring(c))
    -- grass / gravel / sidewalk / nil floor
    mkTile(gx0 + 6, gy0, "blends_natural_01_21", true, nil, false)
    a, _, _, b, c = probeOne(gx0 + 6, gy0)
    check(a == "hard" and b == "surface" and c == "blends_natural_01_21", "(detail-grass) got " .. tostring(b) .. "/" .. tostring(c))
    mkTile(gx0 + 7, gy0, "blends_street_01_48", true, nil, false)
    a, _, _, b, c = probeOne(gx0 + 7, gy0)
    check(a == "hard" and b == "surface" and c == "blends_street_01_48", "(detail-gravel) got " .. tostring(b) .. "/" .. tostring(c))
    mkTile(gx0 + 8, gy0, "floors_exterior_tilesandstone_01_0", true, nil, false)
    a, _, _, b, c = probeOne(gx0 + 8, gy0)
    check(a == "hard" and b == "surface" and c == "floors_exterior_tilesandstone_01_0", "(detail-sidewalk) got " .. tostring(b) .. "/" .. tostring(c))
    mkTile(gx0 + 9, gy0, nil, true, nil, false)
    a, _, _, b, c = probeOne(gx0 + 9, gy0)
    check(a == "hard" and b == "surface" and c == "none", "(detail-nil-floor) got " .. tostring(b) .. "/" .. tostring(c))
    -- indoor & room
    mkTile(gx0 + 10, gy0, "blends_street_01_16", false, nil, false)
    a, _, _, b, c = probeOne(gx0 + 10, gy0)
    check(a == "hard" and b == "indoor" and c == "indoor", "(detail-indoor) got " .. tostring(b) .. "/" .. tostring(c))
    mkTile(gx0 + 11, gy0, "blends_street_01_16", true, {}, false)
    a, _, _, b, c = probeOne(gx0 + 11, gy0)
    check(a == "hard" and b == "indoor" and c == "room", "(detail-room) got " .. tostring(b) .. "/" .. tostring(c))
    -- unloaded
    a, _, _, b, c = probeOne(gx0 + 12, gy0)
    check(a == "unloaded" and b == "gridSquare" and c == "unloaded", "(detail-unloaded) got " .. tostring(a) .. "/" .. tostring(b) .. "/" .. tostring(c))
    -- safehouse
    mkTile(gx0 + 13, gy0, "blends_street_01_16", true, nil, false)
    clientMode, allowSafe = true, false
    a, _, _, b, c = probeOne(gx0 + 13, gy0)
    check(a == "hard" and b == "safehouse" and c == "safehouse", "(detail-safehouse) got " .. tostring(b) .. "/" .. tostring(c))
    clientMode, allowSafe = false, true
    -- walking player
    local sqPl = mkTile(gx0 + 14, gy0, "blends_street_01_16", true, nil, false)
    sqPl._mov:add({ _class = "IsoPlayer", isDead = function() return false end, getVehicle = function() return nil end })
    a, _, _, b, c = probeOne(gx0 + 14, gy0)
    check(a == "hard" and b == "player" and c == "player", "(detail-player) got " .. tostring(b) .. "/" .. tostring(c))
    -- issue #14：同一格換成自己車廂裡的隊友就不擋（車廂判斷本身見 scenarioOwnCabin）
    sqPl._mov:get(0).getX, sqPl._mov:get(0).getY = function() return 0 end, function() return 0 end
    VEH.getWorldPos = function(_, x, _, z, o) return o:set(z, x, 0) end
    AnchorRuntime = { active = function() return VEH end }
    a = probeOne(gx0 + 14, gy0)
    checkEq(a, "clear", "(driveway-cabin) 自己車廂裡的隊友不擋駛出車道的查詢")
    AnchorRuntime, VEH.getWorldPos = nil, nil

    BaseVehicle, isClient, SafeHouse = oldBaseVehicle, oldIsClient, oldSafeHouse
    resetWorld()
end

-- =====================================================================
scenarioCorpseAxis()
scenarioCorpseBands()
scenarioFullRange()

scenarioFrameAdaptation()
scenarioAffordableShrink()
scenarioUnloadedFrontier()
scenarioMidRoundRequest()
scenarioDistantCorpses()
scenarioTraffic()
scenarioTrafficVelocity()
scenarioDiagonalCoverage()
scenarioAnimalsPlayers()
scenarioOwnCabin()
scenarioPlayerWalk()
scenarioHardSprite()
scenarioThinPosts()
scenarioSolidThumpable()
scenarioGarageDoor()
scenario("極端限速物只作單格留邊提示，不變成牆或一般軟障礙")
do
    resetWorld()
    local st = newSensor(80, 4, 0)
    local function slow(dx, factor, dy)
        local p = { has = function(_, k) return k == "CarSlowFactor" end,
            get = function(_, k) if k == "CarSlowFactor" then return factor end end }
        local sp = { getProperties = function() return p end, shouldHaveCollision = function() return false end }
        squareAt(X0 + dx, Y0 + (dy or 3))._objs:add({ getSpriteName = function() return "floor_" .. factor end,
            getSprite = function() return sp end, getType = function() return false end })
    end
    slow(10, "10", -2)
    slow(12, "10", 5)
    slow(24, "9")
    slow(25, "10")
    slow(63, "10") -- 同一輪內還有另一個相距 38 m 的極慢格，不算連續地板
    check(runRound(st) and st.slowX == X0 + 25 and st.slowY == Y0 + 3 and st.hardN == 0 and st.softN == 0,
        "(slow-one) 只留 10 的格心，不擋路")
    slow(26, "10")
    check(runRound(st) and st.slowX == nil and st.slowY == nil and st.hardN == 0,
        "(slow-row) 成排不動方向，不殘留上輪提示")
    resetWorld()
    slow(16, "10")
    check(runRound(st) and st.slowX == X0 + 16, "(slow-new) 換場景後重算")
    MDADSensor.reset(st)
    check(st.slowX == nil and st.slowY == nil, "(slow-reset) 路線失效同步清除")
end
scenario("斜台只降速：認有物理網格的坡面地板，普通橋面、側邊斜台不影響行車")
do
    resetWorld()
    local st = newSensor(80, 4, 0)
    local function tile(dx, dy, name, flags)
        local p = { has = function(_, k) return flags[k] == true end }
        local sp = { getProperties = function() return p end, shouldHaveCollision = function() return false end }
        squareAt(X0 + dx, Y0 + dy)._objs:add({ getSpriteName = function() return name end,
            getSprite = function() return sp end, getType = function() return nil end })
    end
    local ramp = { solidfloor = true, PhysicsMesh = true, SlopedSurfaceDirection = true }
    tile(12, 0, "mesh", { solidfloor = true, PhysicsMesh = true })
    tile(14, 0, "paint", { solidfloor = true, SlopedSurfaceDirection = true })
    tile(16, 0, "object", { PhysicsMesh = true, SlopedSurfaceDirection = true })
    tile(18, 5, "custom_ramp", ramp)
    local function near() return MDADSensor.updateRamp(st, 1.1, 0) end
    tile(19, 3, "custom_ramp", ramp)
    check(runRound(st) and near() == nil, "(ramp-clear) 無車道內實體斜面")
    st.rampCorridor = 1.1
    check(runRound(st) and near() == nil and st.hardN > 0,
        "(ramp-shoulder) 鄰道斜面不能拿來側移，但不限制直行速度")
    tile(21, 1, "custom_ramp", ramp)
    check(runRound(st) and near() == 21, "(ramp-edge) 車身壓到格緣仍減速")
    resetWorld()
    tile(30, 0, "custom_ramp", ramp)
    tile(40, 0, "custom_ramp", ramp)
    check(runRound(st) and near() == 30 and st.hardN == 0 and st.softN == 0,
        "(ramp-first) 只對最近一段坡面減速，不進障礙物點雲")
    st.rampBarrier = true
    check(runRound(st) and near() == 30 and st.hardN > 0 and st.rampFirstS == 30 and st.rampLastS == 40,
        "(ramp-barrier) 長掛車不接受跨坡候選")
    resetWorld()
    tile(22, 5, "custom_ramp", ramp)
    check(runRound(st) and st.rampFirstS == 22 and st.rampLastS == 22 and not near(),
        "(ramp-outer) 遠側坡面阻擋長車側繞，不觸發中央帶限速")
    MDADSensor.reset(st)
    check(not st.rampFirstS and not st.rampLastS, "(ramp-shift-reset) 換線後不沿用斜台範圍")
    st.rampBarrier = false
    resetWorld()
    check(runRound(st) and near() == nil, "(ramp-pass) 過坡後解除")
    tile(25, 0, "custom_ramp", ramp)
    check(runRound(st) and near() == 25, "(ramp-next) 下一座斜台重算")
    MDADSensor.reset(st)
    check(near() == nil, "(ramp-reset) 路線失效清除")
    -- 半輪換帶，前一張快照必須沿用自己的帶心。寬帶完成後不再排除側坡。
    for _, sign in ipairs({ -1, 1 }) do
        resetWorld()
        st = newSensor(80, 4, 0)
        st.scanBias = 0.5 * sign
        tile(20, sign * 2, "custom_ramp", ramp)
        check(runRound(st) and MDADSensor.updateRamp(st, 0.75, 0.5 * sign) == nil
            and MDADSensor.updateRamp(st, 0.75, 0.75 * sign) == 20, "(ramp-bias) 相對完成帶心偏離，邊界也保護")
        st.wideReq = "stop"
        R.now = R.now + 500
        check(not stepOnce(st) and st.scanning and MDADSensor.updateRamp(st, 0.75, 0.5 * sign) == nil,
            "(ramp-working) 掃描中的寬帶不影響上輪")
        check(runRound(st) and MDADSensor.updateRamp(st, 0.75, 0) == 20, "(ramp-wide) 完成的寬帶保護中央帶全部坡格")
    end
    -- 微斜路線向一整排坡板靠攏，遠端第九格以後才進安全帶。
    resetWorld()
    st = newSensor(80, 4, 0)
    local h, saved = 0.05, PROFILE
    PROFILE = { n = 2, x = { X0, X0 + 100 * math.cos(h) }, y = { Y0, Y0 + 100 * math.sin(h) },
        s = { 0, 100 }, segLen = { 100, 0 }, segH = { h, h }, length = 100 }
    for i = 4, 34 do tile(i, 3, "custom_ramp", ramp) end
    check(runRound(st), "(ramp-slant) 完成斜向掃描")
    local near = MDADSensor.updateRamp(st, 1.2, 0)
    check(near and near > 4 and near <= 27, "(ramp-overflow) 密集斜坡不漏掉遠處才碰到車身的坡格")
    PROFILE = saved
end
scenarioTiltedOutline()
scenarioDrivewayProbe()
scenarioArcCoverage()

closeScenario()
print()
print("情境 " .. scenarios .. " 個、斷言 " .. assertions .. " 項")
if failures > 0 then
    print(failures .. " 項失敗")
    if os and os.exit then os.exit(1) end
    error(failures .. " 項失敗")
end
print("全部通過")
