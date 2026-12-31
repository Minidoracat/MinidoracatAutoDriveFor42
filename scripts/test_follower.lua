--[[
路線跟隨核心的離線模擬測試：載入**真正的** shared/MDAD_Follower.lua，跑數值情境並斷言。

    lua scripts/test_follower.lua        （repo 根目錄或 scripts/ 執行皆可；標準 Lua 5.x）

為什麼需要（控制律的錯誤 luac -p 與 smoke_harness 都抓不到）：
- 控制律寫錯在遊戲裡的表徵是「車撞牆／原地繞圈／終點不停」。那種回歸只能靠肉眼，
  而肉眼看不出「積分項飽和」或「投影倒退 1 段」這種問題出在哪一條式子
- 速度規劃是連鎖遞推（曲率 → 反向制動 → 前向加速），任一項係數打錯都會安靜地
  生出一份「看起來很合理」的表；只有把數字跟解析式對起來才驗得出來
- 熱路徑不變式（每幀不建 table、不改 profile、budget 硬上限）沒有計數器就無法證明

本檔載入的 production（真檔，無任何 source-text 斷言）：
    shared/MDAD_Follower.lua

不需要任何假 PZ 全域——follower 是純數學模組，這正是它獨立成一檔的理由。
唯一的環境差異：math.atan2 在遊戲的 Kahlua 裡存在（原版用例
client/Foraging/ISBaseIcon.lua:210），標準 Lua 5.3 起改成 math.atan(y, x) 兩參數形式。
production 自己寫成 `math.atan2 or math.atan`，因此兩邊都不用打 shim。

每個情境都包在 do ... end 裡：Lua 單一函式（含主 chunk）的 local 上限是 200 個，
情境用的暫時變數若全放檔案層級會頂到上限，之後新增一條斷言就編譯不過。

限制（必須誠實面對）：
- 閉環情境用的是「簡化自行車模型」（轉向對應曲率、速度直接吃 targetSpeed），
  不是 PZ 的車輛物理。它能證明控制律會收斂、不發散、不卡死，**不能**證明實機手感；
  輪胎抓地、質量、impulse 施力點只能實機測（M3 的施力部分在 client 的 MDAD.Drive）
- 已知超出本模組職責的情境（刻意不斷言）：route 折返 180° 走同一條線（路網節點順序
  造成）時，前視＋只准前進的投影會讓車在折點附近繞圈。M3 的契約是「跟線」，
  折返路線的脫困屬於後續里程碑
- 座標一律當「1 tile ＝ 1 公尺」的平面，與 nav 回傳的 route.pts 同一空間
- 這是標準 Lua 不是 Kahlua：next/xpcall/table.sort 的誤用由 scripts/verify_mod.py
  的靜態掃描負責（本檔在 42/media 之外，可自由用標準函式庫）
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

loadProduction("shared/MDAD_Dynamics.lua")
loadProduction("shared/MDAD_Follower.lua")

local F = MDADFollower

-- =====================================================================
-- 測試工具（與 scripts/smoke_harness.lua 同一套形狀）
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
-- 幾何小工具（測試自己算參考值，刻意不重用 production 的實作）
-- =====================================================================

local DT = 1 / 30      -- 遊戲傳的是真秒數（60fps 約 0.0167）；這裡取 30fps 當基準
local KMH = 3.6
local MAXV = 60        -- 情境共用的巡航上限（km/h）

local function mkRoute(pts)
    return { pts = pts }
end

-- n 個點、每段 step 公尺的東向直線
local function straight(n, step)
    local pts = {}
    for i = 0, n - 1 do
        pts[#pts + 1] = i * step
        pts[#pts + 1] = 0
    end
    return pts
end

-- 建到 ready，回 (profile, stepBuild 呼叫次數, route)
local function buildRoute(pts, maxSpeed, budget)
    local route = mkRoute(pts)
    local p, why = F.begin(route, maxSpeed)
    if not p then error("begin 意外失敗：" .. tostring(why)) end
    local calls = 0
    while not p.ready and calls < 100000 do
        F.stepBuild(p, budget or 4096)
        calls = calls + 1
    end
    if not p.ready then error("stepBuild 沒有收斂（疑似相位卡住）") end
    return p, calls, route
end

-- 沿折線走到弧長 sWant 的座標與該段朝向
local function pointAt(p, sWant)
    local n = p.n
    if sWant <= 0 then return p.x[1], p.y[1], p.segH[1] end
    if sWant >= p.length then return p.x[n], p.y[n], p.segH[n - 1] end
    local i = 1
    while i < n - 1 and p.s[i + 1] < sWant do i = i + 1 end
    local l = p.segLen[i]
    local t = (l > 0) and ((sWant - p.s[i]) / l) or 0
    return p.x[i] + (p.x[i + 1] - p.x[i]) * t,
        p.y[i] + (p.y[i + 1] - p.y[i]) * t,
        p.segH[i]
end

-- 全域最近距離（測試用，O(n)；production 刻意只在窗口內找，理由見其註解）
local function distToPath(p, x, y)
    local best
    for i = 1, p.n - 1 do
        local ax, ay = p.x[i], p.y[i]
        local ex, ey = p.x[i + 1] - ax, p.y[i + 1] - ay
        local l2 = ex * ex + ey * ey
        local t = 0
        if l2 > 0 then
            t = ((x - ax) * ex + (y - ay) * ey) / l2
            if t < 0 then t = 0 elseif t > 1 then t = 1 end
        end
        local dx, dy = x - (ax + ex * t), y - (ay + ey * t)
        local d2 = dx * dx + dy * dy
        if best == nil or d2 < best then best = d2 end
    end
    return math.sqrt(best or 0)
end

-- 相鄰兩點的最大減速需求：證明「前向加速 pass 沒有破壞反向制動的可行性」
local function maxDecelDemand(p)
    local worst = 0
    for i = 1, p.n - 1 do
        local l = p.segLen[i]
        if l > 0 then
            local need = (p.v[i] * p.v[i] - p.v[i + 1] * p.v[i + 1]) / (2 * l)
            if need > worst then worst = need end
        end
    end
    return worst
end

-- 跨情境共用的兩條路線（在各自情境內建好）
local pLine   -- 21 點、每段 10m、全長 200m 的東向直線
local pSine   -- 41 點的 S 彎

local function exactOffset(state, a, b, c, d, l)
    local ox, oy = {}, {}
    local n, s0, reason, s1 = F.buildOffsetLine(
        pLine, 0, a, b, c, d, l, 0, ox, oy)
    if reason ~= "ok" then return false end
    return F.setOffset(state, a, b, c, d, l, ox, oy, n, s0, s1)
end

-- =====================================================================
-- 情境一：begin — route 形狀／有限值／退化路徑／maxSpeed 夾限
-- =====================================================================
scenario("begin：route 形狀、座標有限值、退化路徑、maxSpeed 夾限")
do
    local function badRoute(route, label)
        local p, why = F.begin(route, 50)
        checkNil(p, label .. "：不回 profile")
        checkEq(why, "badroute", label .. "：理由是 badroute")
    end

    badRoute(nil, "route 為 nil")
    badRoute("nope", "route 是字串")
    badRoute(42, "route 是數字")
    badRoute({}, "route 沒有 pts")
    badRoute({ pts = "nope" }, "pts 不是 table")
    badRoute({ pts = {} }, "pts 是空表")
    badRoute({ pts = { 0, 0 } }, "只有一個點（nav 的 A* 真的會回 1 點）")
    badRoute({ pts = { 0, 0, 10 } }, "pts 長度是奇數")
    badRoute({ pts = { 0, 0, 10, 0 / 0 } }, "座標含 NaN")
    badRoute({ pts = { 0, 0, 1 / 0, 5 } }, "座標含 +Inf")
    badRoute({ pts = { 0, 0, -1 / 0, 5 } }, "座標含 -Inf")
    badRoute({ pts = { 0, 0, "10", 0 } }, "座標是字串")
    badRoute({ pts = { 5, 5, 5, 5, 5, 5 } }, "所有點重合（路徑長 0，投影／曲率全無意義）")

    local okRoute = mkRoute({ 0, 0, 10, 0 })
    local p = F.begin(okRoute, 50)
    checkEq(type(p), "table", "合法路線回 profile")
    checkFalse(p.ready, "begin 不做任何運算：ready 為 false")
    checkEq(p.phase, "geometry", "起始相位是 geometry")
    checkEq(p.cursor, 1, "起始 cursor")
    checkEq(p.n, 2, "點數＝#pts/2")
    checkEq(p.maxSpeed, 50, "maxSpeed 照收（km/h）")
    checkNear(p.maxSpeedMs, 50 / KMH, 1e-12, "maxSpeedMs＝maxSpeed/3.6")

    checkEq(F.begin(okRoute, nil).maxSpeed, F.MIN_SPEED_KMH, "maxSpeed 為 nil：夾到下限 12")
    checkEq(F.begin(okRoute, 0 / 0).maxSpeed, F.MIN_SPEED_KMH, "maxSpeed 為 NaN：夾到下限")
    -- 非有限值一律當「不可信」處理 → 夾到下限（不是上限）：沙盒值壞掉時寧可慢
    checkEq(F.begin(okRoute, 1 / 0).maxSpeed, F.MIN_SPEED_KMH, "maxSpeed 為 +Inf：夾到下限")
    checkEq(F.begin(okRoute, "60").maxSpeed, F.MIN_SPEED_KMH, "maxSpeed 是字串：夾到下限")
    checkEq(F.begin(okRoute, 3).maxSpeed, F.MIN_SPEED_KMH,
        "maxSpeed 低於曲率下限：抬到 12（否則曲率夾限上下顛倒）")
    checkEq(F.begin(okRoute, 9999).maxSpeed, 160, "maxSpeed 過大：夾到 160")
    checkEq(F.begin(okRoute, -50).maxSpeed, F.MIN_SPEED_KMH, "maxSpeed 為負：抬到下限")
end

-- =====================================================================
-- 情境二：stepBuild — 相位推進、每 call 上限、BUDGET_MAX 硬上限、route 唯讀
-- =====================================================================
scenario("stepBuild：相位單向推進、每 call 最多 budget 個點運算、BUDGET_MAX 硬上限")
do
    -- Geometry/speed passes cost 5n-3; range tree costs 2*pow2ceil(n-1)-1.
    local p200, calls200 = buildRoute(straight(200, 10), MAXV, 8)
    checkTrue(p200.ready and p200.rangeReady, "增量建表與 range minima 最終 ready")
    checkEq(calls200, 126, "budget=8：1005 個 bounded build ops 需要 126 次呼叫")
    checkTrue(F.stepBuild(p200, 8), "已 ready 再呼叫：直接回 true")
    checkEq(p200.cursor, p200.n, "已 ready 不再推進 cursor")

    -- budget=1：每次呼叫剛好一個點運算；相位切換不算運算，但相位單向不回頭
    local pPhase = F.begin(mkRoute(straight(5, 10)), MAXV)
    local seen = { pPhase.phase }
    local oneByOne = 0
    while not pPhase.ready and oneByOne < 200 do
        F.stepBuild(pPhase, 1)
        if seen[#seen] ~= pPhase.phase then seen[#seen + 1] = pPhase.phase end
        oneByOne = oneByOne + 1
    end
    checkEq(table.concat(seen, ">"),
        "geometry>coast>brake>merge>accel>ready",
        "相位單向推進；空 block-tree transitions 不另耗 call")
    checkEq(oneByOne, 23, "budget=1、5 點：22 個 build ops＋1 次收尾")

    -- BUDGET_MAX still bounds each call with speed passes and the range tree.
    local pBig = F.begin(mkRoute(straight(5000, 2)), MAXV)
    checkEq(F.BUDGET_MAX, 4096, "BUDGET_MAX 常數")
    checkFalse(F.stepBuild(pBig, 1e9), "budget 給 10 億：仍被 BUDGET_MAX 夾住，一次做不完")
    checkEq(pBig.cursor, 4096 + 1, "第一次呼叫恰好做了 4096 個點運算")
    checkEq(pBig.phase, "geometry", "第一次呼叫還停在 geometry 相位")
    local bigCalls = 1
    while not pBig.ready and bigCalls < 100 do
        F.stepBuild(pBig, 1e9)
        bigCalls = bigCalls + 1
    end
    checkTrue(pBig.ready, "續呼叫可以做完")
    checkEq(bigCalls, 7, "speed passes＋354 block-tree ops remain within 7 bounded calls")

    -- 爛 budget 一律夾成「至少推進一格」，不得空轉（空轉＝自駕永遠啟動不了）
    local function budgetProbe(budget, expectCursor, label)
        local p = F.begin(mkRoute(straight(300, 5)), MAXV)
        F.stepBuild(p, budget)
        checkEq(p.cursor, expectCursor, label)
    end
    budgetProbe(nil, 65, "budget 非數字：退回預設 64")
    budgetProbe(0 / 0, 65, "budget 為 NaN：退回預設 64")
    budgetProbe("8", 65, "budget 是字串：退回預設 64")
    budgetProbe(0, 2, "budget=0：至少做一個點運算")
    budgetProbe(-50, 2, "budget 為負：同樣夾成 1")
    budgetProbe(7.9, 8, "budget 是小數：floor 成 7")

    checkFalse(F.stepBuild(nil, 8), "profile 為 nil：回 false 不炸")
    checkFalse(F.stepBuild("nope", 8), "profile 不是 table：回 false")

    -- route 全程唯讀
    local snapPts = straight(50, 6)
    local snapCopy = {}
    for i = 1, #snapPts do snapCopy[i] = snapPts[i] end
    local _, _, snapRoute = buildRoute(snapPts, MAXV, 16)
    local drift = 0
    for i = 1, #snapPts do
        if snapPts[i] ~= snapCopy[i] then drift = drift + 1 end
    end
    checkEq(drift, 0, "建表全程不改動 route.pts（route 視為唯讀）")
    checkEq(#snapPts, 100, "也沒有往 pts 追加東西")
    checkEq(snapRoute.pts, snapPts, "route.pts 仍是原本那顆 table")
end

-- =====================================================================
-- 情境三：速度規劃 — 直線／末端制動／90° 彎／180° 假彎／重合點
-- =====================================================================
scenario("速度規劃：直線吃滿上限、末端反向制動、90° 彎限速、180° 假彎撞 12km/h 下限")
do
    pLine = buildRoute(straight(21, 10), MAXV)
    checkNear(pLine.length, 200, 1e-9, "累積弧長＝全長 200m")
    checkNear(pLine.s[11], 100, 1e-9, "第 11 點的累積弧長")
    checkNear(pLine.segLen[1], 10, 1e-9, "段長")
    checkNear(pLine.segH[1], 0, 1e-12, "東向直線的段朝向＝0")

    checkNear(pLine.v[1] * KMH, MAXV, 1e-9, "直線起點吃滿 maxSpeed")
    checkNear(pLine.v[15] * KMH, MAXV, 1e-9, "距終點 60m 仍是 maxSpeed")
    checkNear(pLine.v[21], 0, 1e-12, "終點速度 0（必須停下）")
    -- 終點用滑行包絡（0924a）：舊的 BRAKE=8 終點包絡只能靠可視上限越線的一秒鎖輪兌現（47 趟抵達 29 趟）。
    -- 停點在到站圈內 1m（COAST_STOP_M）：v = sqrt(2·COAST·(距終點 − COAST_STOP_M))，停點以內為 0。
    -- 1002i 起終點同樣是「斷油＋中線減速輔助」：Driver 不鎖輪的輔助一路補到停；1002l 起終點段的輔助是
    -- STOP_ASSIST（彎前仍是 coastAssist），制動包絡（BRAKE）不比它更早綁。
    local COAST, STOP = F.STYLES.brisk.coast + F.STOP_ASSIST, F.COAST_STOP_M
    checkNear(pLine.v[20], math.sqrt(2 * COAST * (10 - STOP)), 1e-9, "終點前 10m＝斷油＋終點輔助包絡量到停點，不是 BRAKE=8")
    checkNear(pLine.v[19], math.min(MAXV / KMH, math.sqrt(2 * COAST * (20 - STOP))), 1e-9,
        "終點前 20m＝斷油＋終點輔助包絡與 maxSpeed 取低")
    checkNear(pLine.v[16] * KMH, MAXV, 1e-9, "終點前 50m 仍是 maxSpeed（終點包絡約 20m 前才收油）")
    checkTrue(pLine.v[20] * KMH < MAXV, "第 20 點在收油段內")
    local over = 0
    for i = 1, pLine.n do
        if pLine.v[i] * KMH > MAXV + 1e-9 then over = over + 1 end
    end
    checkEq(over, 0, "沒有任何一點超過 maxSpeed")
    checkTrue(maxDecelDemand(pLine) <= COAST + 1e-6, "直線：減速需求不超過終點包絡（斷油＋STOP_ASSIST）")

    -- 8m 段的直角彎：三點 circumcircle kappa=2|cross|/(|AB||BC||AC|)。彎後留 40m 尾段，
    -- 讓彎後一點不落在終點滑行包絡的最末段（下方前向天花板斷言才有意義）。
    local pCorner = buildRoute({ 0, 0, 8, 0, 16, 0, 24, 0, 24, 8, 24, 16, 24, 24, 24, 32, 24, 40, 24, 48 }, MAXV)
    local k90 = 2 * 64 / (8 * 8 * math.sqrt(8 * 8 + 8 * 8))
    local expect90 = math.sqrt(9.0 / k90) -- LAT_ACCEL 9.0（2026-09-02 二次激進化）
    checkNear(pCorner.v[4], expect90, 1e-9, "直角彎頂點速度＝sqrt(a_lat/kappa_circumcircle)")
    checkTrue(pCorner.v[4] * KMH > F.MIN_SPEED_KMH, "直角彎沒有撞到 12 km/h 下限（約 18.6）")
    checkTrue(pCorner.v[4] * KMH < MAXV * 0.5, "直角彎確實遠慢於 maxSpeed")
    checkTrue(pCorner.v[3] > pCorner.v[4], "彎前一點比彎頂快（反向制動生效）")
    -- 0928m：brisk 彎前收油包絡＝滑行＋中線減速輔助（STYLES.coastAssist，Driver 以 visAssistForce 補）；
    --   1002i 起終點停車包絡同樣加（上方終點前 10／20m）。違規證明：build 不加 assist＝這行紅。
    checkNear(pCorner.v[3],
        math.sqrt(pCorner.v[4] * pCorner.v[4] + 2 * (F.STYLES.brisk.coast + F.STYLES.brisk.coastAssist) * 8), 1e-9,
        "彎前收油包絡＝brisk 滑行 " .. F.STYLES.brisk.coast .. "＋輔助 " .. F.STYLES.brisk.coastAssist .. "，不動用 active brake")
    checkNear(pCorner.coastAssistAt[3], F.STYLES.brisk.coastAssist, 1e-12, "彎前段記下輔助量（control 夾限要加回）")
    -- 輔助量 0（舒適檔）：不加輔助，彎前回到純滑行包絡
    local pNoAssist = F.begin(mkRoute({ 0, 0, 8, 0, 16, 0, 24, 0, 24, 8, 24, 16, 24, 24, 24, 32, 24, 40, 24, 48 }), MAXV)
    pNoAssist.coastAssist = 0
    while not pNoAssist.ready do F.stepBuild(pNoAssist, 4096) end
    checkNear(pNoAssist.v[3],
        math.sqrt(pNoAssist.v[4] * pNoAssist.v[4] + 2 * F.STYLES.brisk.coast * 8), 1e-9,
        "輔助量 0：彎前回到純滑行包絡")
    -- control：線上學到的純斷油夾限要加回該段輔助（否則輔助被夾掉）。車停在彎前第 2 段中點。
    local stA = F.newState()
    F.setRuntimeLimits(stA, 3, 6, 7, 0.6)
    local _, tgtA = F.control(pCorner, stA, 12, 0, 0, 20, DT)
    local stB = F.newState()
    F.setRuntimeLimits(stB, 3, 6, 7, 0.6)
    pCorner.coastAssistAt[2] = 0
    local _, tgtB = F.control(pCorner, stB, 12, 0, 0, 20, DT)
    pCorner.coastAssistAt[2] = F.STYLES.brisk.coastAssist
    checkTrue(tgtA > tgtB + 1, string.format("線上滑行 0.6 夾限加回輔助：目標 %.1f > 不加 %.1f km/h", tgtA, tgtB))
    checkNear(F.STYLES.brisk.coast, 3.0, 1e-12,
        "brisk coast 天花板 3.0（0907e：真值由 VehicleProfile 質量制動預算取 min）")
    -- 1013g：彎前收油輔助 3.5→4.5；1017h：4.5→5.5。兩檔同值（1001i 起舒適檔彎前收油「同最高檔」，2026-10-01 使用者放寬舒適檔）。
    --   違規證明（temp/s1017-l5plus/vp_l5plus.py）：brisk 留 4.5＝第一條紅；只抬 brisk＝第二條紅。
    checkNear(F.STYLES.brisk.coastAssist, 5.5, 1e-12, "brisk 彎前收油輔助 5.5（1017h）")
    checkNear(F.STYLES.comfort.coastAssist, F.STYLES.brisk.coastAssist, 1e-12,
        "舒適檔彎前收油輔助同最高檔（1001i／2026-10-01 裁定）")
    -- 彎後不再有前向加速包絡（2026-09-01 拆除 forward pass）：v[5] 直接由
    -- 「距終點 40m 的滑行包絡」決定，出彎即可全力——加速能力交還引擎。
    checkNear(pCorner.v[5], math.min(MAXV / KMH, math.sqrt(2 * COAST * (40 - STOP))), 1e-9,
        "彎後一點＝終點滑行包絡（或 maxSpeed），不再被 ACCEL 壓住")
    checkTrue(pCorner.v[5] > math.sqrt(pCorner.v[4] * pCorner.v[4] + 2 * 2.5 * 8) + 1e-9,
        "彎後速度高於舊 ACCEL=2.5 包絡（前向天花板確實拆除；植入違規驗證）")
    checkTrue(maxDecelDemand(pCorner) <= F.STYLES.brisk.coast + F.STOP_ASSIST + 1e-6,
        "直角彎路線：反向制動的可行性不受拆除影響（最陡是終點包絡）")

    -- 180° 假彎（路網節點順序會生出這種折返）：
    -- sqrt(3.5*8/pi)=2.985 m/s=10.7 km/h < 12，被下限抬起來，否則車會停在路口出不來
    local hairPts = { 0, 0, 8, 0, 16, 0, 8, 0, 0, 0 }
    local pHair = buildRoute(hairPts, MAXV)
    checkNear(pHair.segH[3], math.pi, 1e-12, "折返段朝向＝180°")
    checkNear(pHair.v[3] * KMH, F.MIN_SPEED_KMH, 1e-9, "180° 假彎撞到 12 km/h 下限")
    local pHairSlow = buildRoute(hairPts, 8)
    checkEq(pHairSlow.maxSpeed, F.MIN_SPEED_KMH, "maxSpeed 低於下限時被抬到 12")
    checkNear(pHairSlow.v[3] * KMH, F.MIN_SPEED_KMH, 1e-9, "上下限相等時曲率限速仍是 12")

    -- 重合點（nav 的節點量化後可能與前一點相同）：不得偽造急彎。
    -- 北向直線＋一個重合點：若段朝向退回 atan2(0,0)=0（假的「朝東」），
    -- 這裡會生出一個假 90° 彎、把整條直路砍到 12 km/h
    local dupPts = { 0, 0, 0, 10, 0, 10 }
    for k = 2, 20 do
        dupPts[#dupPts + 1] = 0
        dupPts[#dupPts + 1] = k * 10
    end
    local pDup = buildRoute(dupPts, MAXV)
    checkEq(pDup.n, #dupPts / 2 - 1, "連續重合點在 owned profile canonicalize")
    checkNear(pDup.segLen[2], 10, 1e-12, "canonical profile 不保留零長 segment")
    checkNear(pDup.segH[1], math.pi / 2, 1e-12, "北向段朝向＝90°")
    checkNear(pDup.v[2] * KMH, MAXV, 1e-9, "重合點沒有被偽造的急彎拖慢")
    checkNear(pDup.v[3] * KMH, MAXV, 1e-9, "canonical 下一點同樣不受影響")

    -- 兩點路線（最短的合法路線）
    local pTwo = buildRoute({ 0, 0, 30, 0 }, MAXV)
    checkNear(pTwo.length, 30, 1e-9, "兩點路線的長度")
    checkNear(pTwo.v[2], 0, 1e-12, "兩點路線的終點也要停")
    -- 起點離終點 30m：終點滑行＋輔助包絡與 maxSpeed 取低
    checkNear(pTwo.v[1], math.min(MAXV / KMH, math.sqrt(2 * COAST * (30 - STOP))), 1e-9, "兩點路線的起點速度由終點包絡決定")

    -- 折點角度限速下限：路網 polyline 在交叉口的點距常常很大（20-30m），
    -- kappa=Δθ/ds 被長段稀釋，曲率公式對急彎算出高速「限速」——2026-08-28 實機
    -- 61.5 km/h 過路口直接甩出路面。角度本身另設上限，點距再大也稀釋不掉。
    local pWide90 = buildRoute({ 0, 0, 30, 0, 60, 0, 60, 30, 60, 60 }, MAXV)
    -- 0907f 折點幾何限速（F350 fallback 頂點 50 km/h 撞路口牆定罪）：無圓角頂點由 pure pursuit
    -- 以前視弦切過，R(v)=(6+0.432v)/(2 sin(θ/2))，v²=aLat·R(v) 正根；rMin（v3 路線預設 3.0）圓為下限。
    -- 舊契約「曲率裁決 49.7／角度上限 50」是圓角之前的角度式常數，90° 折點 50 km/h 沒有車做得到。
    local function vertexGeomMs(aLat, deg, rMin)
        local inv2s = 1 / (2 * math.sin(math.rad(deg) * 0.5))
        local b = aLat * 0.12 * 3.6 * inv2s
        local c = aLat * 6 * inv2s
        local v = (b + math.sqrt(b * b + 4 * c)) * 0.5
        local rm = math.sqrt(aLat * (rMin or 3.0))
        return v > rm and v or rm
    end
    checkNear(pWide90.v[3], vertexGeomMs(9.0, 90), 1e-9,
        "大點距 90° 折點：LAT 9 前視弦幾何 ≈27.7 km/h（角度上限 50／曲率稀釋值都不再作數）")
    checkTrue(pWide90.v[3] * KMH < 30, "90° 折點不再放行 49.7")
    -- 25° 折點：SOFT 門檻恰為 25°——角度式不壓；幾何式 R(v)=30.5m 在 LAT 9 下 59.5 ≈ 全速（60）
    local a25 = 25 * math.pi / 180
    local x3, y3 = 60 + 30 * math.cos(a25), 30 * math.sin(a25)
    local x4, y4 = x3 + 30 * math.cos(a25), y3 + 30 * math.sin(a25)
    local p25 = buildRoute({ 0, 0, 30, 0, 60, 0, x3, y3, x4, y4 }, MAXV)
    checkNear(p25.v[3], vertexGeomMs(9.0, 25), 1e-9,
        "25° 折點＝幾何式 59.5（比全速 60 只低 0.5，SOFT 角度門檻不壓）")
    checkTrue(p25.v[3] * KMH > 59, "25° 折點接近全速")
    -- 小折角（< 20°）不受角度 hard cap；仍使用三點 circumcircle 曲率。
    -- 路線尾巴多留 56m，避免終點反向滑行鏈（COAST 3.0 需 46m 才回到 60 km/h）蓋過曲率值。
    local a10 = 10 * math.pi / 180
    local q3, q4 = 16 + 8 * math.cos(a10), 8 * math.sin(a10)
    local c10, s10 = math.cos(a10), math.sin(a10)
    local tail10 = { 0, 0, 8, 0, 16, 0, q3, q4 }
    for k = 1, 7 do
        tail10[#tail10 + 1] = q3 + 8 * k * c10
        tail10[#tail10 + 1] = q4 + 8 * k * s10
    end
    local p10 = buildRoute(tail10, MAXV)
    local chord10 = math.sqrt((q3 - 8) * (q3 - 8) + q4 * q4)
    local k10 = 2 * (8 * q4) / (8 * 8 * chord10)
    checkNear(p10.v[3], MAXV / KMH, 1e-9,
        "10° 小折角：circumcircle 曲率生效，角度上限不介入")
end

-- =====================================================================
-- 情境四：control — 直線零轉向、左右偏差正負對稱、投影窗口與防倒退
-- =====================================================================
scenario("control：直線零轉向、左右偏差對稱、單幀最多倒退 1 段")
do
    local st = F.newState()
    checkEq(st.idx, 1, "newState 的初始段")
    checkEq(st.iTerm, 0, "newState 的初始積分項")
    checkFalse(st.rotating, "newState 不在調頭模式")

    local steer, tspd, rem, reached, err, latSq = F.control(pLine, st, 0, 0, 0, 0, DT)
    checkNear(steer, 0, 1e-12, "完全在直線上、車頭對齊：轉向恰好 0")
    checkNear(err, 0, 1e-12, "朝向誤差 0")
    checkNear(rem, 200, 1e-9, "剩餘距離＝全長")
    checkNear(latSq, 0, 1e-12, "壓線：橫偏平方 0")
    checkFalse(reached, "起點不算抵達")
    checkNear(tspd, MAXV, 1e-9, "起點目標速度＝maxSpeed")
    checkEq(st.iTerm, 0, "零誤差不累積積分項")
    checkEq(st.idx, 1, "還在第 1 段")

    -- 左右偏差：路徑沿 +x，車在 y=-2（南側）時要往 +heading 方向修正
    local stL = F.newState()
    local steerL, _, remL, _, errL, latL = F.control(pLine, stL, 100, -2, 0, 30, DT)
    local stR = F.newState()
    local steerR, _, _, _, errR, latR = F.control(pLine, stR, 100, 2, 0, 30, DT)
    checkNear(latL, 4, 1e-9, "偏 2m：lateralSq = 4（平方、無符號）")
    checkNear(latR, 4, 1e-9, "另一側同距：lateralSq 同值")
    checkTrue(steerL > 0, "車在路徑南側（y=-2）、車頭朝東：steer > 0（往 heading 變大的方向轉）")
    checkTrue(steerR < 0, "車在路徑北側（y=+2）：steer < 0")
    checkNear(steerL, -steerR, 1e-12, "左右同幅度偏差：轉向量對稱")
    checkNear(errL, -errR, 1e-12, "朝向誤差對稱")
    checkNear(remL, 100, 1e-9, "橫向偏差不影響沿路徑的剩餘距離")
    checkEq(stL.idx, 10,
        "x=100 是第 10、11 段的共同端點：取先找到的第 10 段（strict < 的平手規則）")
    -- 前視點在 100 + 6 + 30*0.12 = 109.6 處，橫向偏差 2m
    checkNear(errL, math.atan(2 / 9.6), 1e-12, "誤差＝atan2(橫向偏差, 前視距離)")
    checkNear(steerL, 2.2 * errL + 0.15 * errL * DT, 1e-12,
        "重設後第一幀 steer = P + I（errPrev 留空 → D 貢獻 0）")

    -- 空 table 當 state：與 newState 完全同結果，且欄位就地補齊
    local bare = {}
    checkNear(F.control(pLine, bare, 100, -2, 0, 30, DT), steerL, 1e-12,
        "空 table 當 state：結果與 newState 一致")
    checkEq(bare.idx, 10, "control 就地補寫 state 欄位")
    checkEq(bare.rotating, false, "調頭旗標也補寫")

    -- state 欄位被寫壞（舊 session 殘留／外部亂改）：一律回退預設，不得傳染出 NaN
    local junk = { idx = "nope", iTerm = 0 / 0, errPrev = "x", dFilt = 1 / 0, rotating = "yes" }
    local sJunk, tJunk, rJunk, _, eJunk = F.control(pLine, junk, 100, -2, 0, 30, DT)
    checkNear(sJunk, steerL, 1e-12, "壞掉的 state 欄位一律回退預設")
    checkTrue(tJunk == tJunk and rJunk == rJunk and eJunk == eJunk,
        "壞掉的 state 不會讓回傳值變成 NaN")
    checkEq(junk.idx, 10, "壞掉的 idx 被就地修正")

    -- 防倒退：單幀最多退 1 段
    local stBack = F.newState()
    F.control(pLine, stBack, 100, 0, 0, 0, DT)
    checkEq(stBack.idx, 10, "先推進到第 10 段")
    F.control(pLine, stBack, 0, 0, 0, 0, DT)
    checkEq(stBack.idx, 9, "車被撞回起點：單幀只退 1 段")
    F.control(pLine, stBack, 0, 0, 0, 0, DT)
    checkEq(stBack.idx, 8, "下一幀再退 1 段（逐幀收斂，不瞬移）")

    -- 前視距離：clamp(6 + |speed| * 0.12, 6, 18)（直路 κ≈0；急彎另有 min(look,0.75/κ)、
    -- 下限 4.5 的收縮，實機 s017/s021/s026 三輪定量驗證，離線不重建彎中反推）。
    -- 用「誤差＝atan2(橫向, 前視)」反推
    local function lookaheadOf(speed)
        local s = F.newState()
        local _, _, _, _, e = F.control(pLine, s, 100, -2, 0, speed, DT)
        return 2 / math.tan(e)
    end
    checkNear(lookaheadOf(0), 6, 1e-9, "速度 0：前視 6m（下限）")
    checkNear(lookaheadOf(-40), 6 + 40 * 0.12, 1e-9, "倒車 -40 km/h：取絕對值")
    checkNear(lookaheadOf(50), 6 + 50 * 0.12, 1e-9, "50 km/h：前視 12m")
    checkNear(lookaheadOf(200), 18, 1e-9, "200 km/h：夾在上限 18m")
end

-- =====================================================================
-- 情境五：control 防呆 — profile 未 ready／nil、爛座標、爛 dt
-- =====================================================================
scenario("control 防呆：profile 未建完／nil、座標非有限、dt 異常都不炸且不亂轉")
do
    local pRaw = F.begin(mkRoute(straight(10, 10)), MAXV)
    local stRaw = F.newState()
    local s, t, r, c, e = F.control(pRaw, stRaw, 0, 0, 0, 0, DT)
    checkEq(s, 0, "profile 還沒建完：不轉向")
    checkEq(t, 0, "profile 還沒建完：不給速度")
    checkEq(r, 0, "profile 還沒建完：剩餘距離 0")
    checkFalse(c, "profile 還沒建完：不算抵達")
    checkEq(e, 0, "profile 還沒建完：誤差 0")
    checkEq(stRaw.idx, 1, "profile 還沒建完：不動 state")

    checkEq(select("#", F.control(nil, stRaw, 0, 0, 0, 0, DT)), 7, "profile 為 nil 也回七個值")
    -- 帶號橫偏（第 7 值）：正＝行進方向右側（PZ 世界 CCW 法向），與 laneBias 同座標
    do
        local st7 = F.newState()
        local _, _, _, _, _, sq7, lt7 = F.control(pLine, st7, 60, 2, 0, 10, DT)
        checkNear(lt7, 2, 1e-9, "車在線右側 2m：latSigned = +2")
        checkNear(sq7, 4, 1e-9, "無號 lateralSq 仍是距離平方（向後相容）")
        local _, _, _, _, _, _, lt7b = F.control(pLine, st7, 60, -1.5, 0, 10, DT)
        checkNear(lt7b, -1.5, 1e-9, "車在線左側 1.5m：latSigned = -1.5")
    end
    checkEq((F.control(nil, stRaw, 0, 0, 0, 0, DT)), 0, "profile 為 nil：steer 0")
    checkEq((F.control("nope", stRaw, 0, 0, 0, 0, DT)), 0, "profile 不是 table：steer 0")
    checkEq((F.control(pLine, nil, 0, 0, 0, 0, DT)), 0, "state 為 nil：steer 0")
    checkEq((F.control(pLine, "nope", 0, 0, 0, 0, DT)), 0, "state 不是 table：steer 0")

    local stNaN = F.newState()
    local sN, tN, rN, cN, eN = F.control(pLine, stNaN, 0 / 0, 0, 0, 30, DT)
    checkEq(sN, 0, "座標 NaN：不轉向")
    checkEq(tN, 0, "座標 NaN：不給速度")
    checkNear(rN, pLine.length, 1e-9, "座標 NaN：剩餘距離照實回報全長")
    checkFalse(cN, "座標 NaN：不算抵達")
    checkEq(eN, 0, "座標 NaN：誤差 0")
    checkEq((F.control(pLine, stNaN, 0, 1 / 0, 0, 30, DT)), 0, "y 為 Inf：不轉向")
    checkEq((F.control(pLine, stNaN, 0, 0, 0 / 0, 30, DT)), 0, "heading 為 NaN：不轉向")

    -- dt 的爛值：夾限而非傳染。重設後第一幀 D 貢獻 0，所以方向與幅度都該正常
    local function dtProbe(dtv, label)
        local s2 = F.newState()
        local sv, tv, rv, _, ev = F.control(pLine, s2, 100, -2, 0, 30, dtv)
        checkTrue(sv == sv and tv == tv and rv == rv and ev == ev, label .. "：回傳都是有限數")
        checkTrue(sv > 0 and sv <= F.STEER_MAX, label .. "：轉向方向正確且在限幅內")
    end
    dtProbe(0, "dt=0")
    dtProbe(-5, "dt 為負")
    dtProbe(0 / 0, "dt 為 NaN")
    dtProbe(1 / 0, "dt 為 +Inf")
    dtProbe(1e9, "dt 超大")
    dtProbe(nil, "dt 為 nil")
    dtProbe("x", "dt 是字串")

    local stSpd = F.newState()
    local _, tSpd = F.control(pLine, stSpd, 0, 0, 0, 0 / 0, DT)
    checkNear(tSpd, MAXV, 1e-9, "speed 為 NaN：當 0 處理，仍給得出目標速度")
end

-- =====================================================================
-- 情境六：S 彎 — 沿路徑前進時投影單調（帶橫向偏差也不例外）
-- =====================================================================
scenario("S 彎：remaining 單調不增、idx 單調不減、回傳值全程有限")
do
    local pts = {}
    for k = 0, 40 do
        pts[#pts + 1] = k * 5
        pts[#pts + 1] = 8 * math.sin(k * 0.3)
    end
    pSine = buildRoute(pts, MAXV, 32)
    checkTrue(pSine.length > 200, "S 彎路徑長度合理（實得 " .. show(pSine.length) .. "m）")
    checkTrue(maxDecelDemand(pSine) <= F.STYLES.brisk.coast + F.STOP_ASSIST + 1e-6, "S 彎：沒有路段的減速需求超過終點包絡")
    local vMin = pSine.v[1]
    for i = 1, pSine.n do
        if pSine.v[i] < vMin then vMin = pSine.v[i] end
    end
    checkTrue(vMin >= 0, "沒有負速度")

    for _, offset in ipairs({ 0, 1.2, -1.2 }) do
        local st = F.newState()
        local prevRem, prevIdx = pSine.length + 1, 0
        local badRem, badIdx, badFinite, frames = 0, 0, 0, 0
        local reachedRem
        local sPos = 0
        while sPos <= pSine.length and frames < 5000 do
            local cx, cy, ch = pointAt(pSine, sPos)
            local nx, ny = -math.sin(ch), math.cos(ch)
            local steer, tspd, rem, reached, err =
                F.control(pSine, st, cx + nx * offset, cy + ny * offset, ch, 30, DT)
            if rem > prevRem + 1e-9 then badRem = badRem + 1 end
            if st.idx < prevIdx then badIdx = badIdx + 1 end
            if not (steer == steer and tspd == tspd and rem == rem and err == err) then
                badFinite = badFinite + 1
            end
            if reached and not reachedRem then reachedRem = rem end
            prevRem, prevIdx = rem, st.idx
            sPos = sPos + 1
            frames = frames + 1
        end
        local tag = "（橫向偏移 " .. show(offset) .. "m）"
        checkEq(badRem, 0, "沿路徑前進時 remaining 從不增加" .. tag)
        checkEq(badIdx, 0, "idx 從不倒退" .. tag)
        checkEq(badFinite, 0, "全程回傳值都是有限數" .. tag)
        checkTrue(reachedRem ~= nil and reachedRem <= F.ARRIVE_M, "走到終點會回報 reached" .. tag)
        -- 走訪步長 1m，所以最後一幀落在終點前 1m 內（不是恰好 0）
        checkTrue(prevRem < 2,
            "終點 remaining 收斂到 2m 以內" .. tag .. "（實得 " .. show(prevRem) .. "）")
    end
end

-- =====================================================================
-- 情境七：末端 — 降速、reached 的兩個條件（沿線＋歐氏）、越過終點不出負數
-- =====================================================================
scenario("末端：接近終點降速、reached 同時要求沿線剩餘與離終點直線距離、越過終點夾在 0")
do
    local st = F.newState()
    local function driveTo(sPos, spd)
        local cx, cy, ch = pointAt(pLine, sPos)
        return F.control(pLine, st, cx, cy, ch, spd or 0, DT)
    end

    driveTo(100, 40)
    local _, tsFar, remFar = driveTo(160, 40)
    checkNear(remFar, 40, 1e-9, "剩 40m")
    -- 終點斷油＋輔助包絡（0924a／1002i／1002l）：停點在到站圈內 1m；剩 40m 時包絡高於沙盒 60＝還不收油
    local COAST, STOP = F.STYLES.brisk.coast + F.STOP_ASSIST, F.COAST_STOP_M
    checkNear(tsFar, math.min(60, math.sqrt(2 * COAST * (40 - STOP)) * KMH), 1e-9, "剩 40m 的目標速度＝終點包絡與沙盒 60 取低")
    local _, tsNear, remNear = driveTo(194, 40)
    checkNear(remNear, 6, 1e-9, "剩 6m")
    checkNear(tsNear, math.sqrt(2 * COAST * (6 - STOP)) * KMH, 1e-9,
        "剩 6m：段內滑行包絡量到停點，進圈只剩步行速度")
    checkTrue(tsNear < tsFar, "越接近終點目標速度越低（末端收油）")
    -- 到站圈邊界外一點點：不能把目標收到 0（繞行爬行等意圖不吃 Driver 的最低執行速度，
    -- 0924a PZ 實測停點正在邊界時 F350 以 0.1 km/h 蹭了 4 秒才進圈）
    local _, tsEdge, remEdge0, reachedEdge0 = driveTo(194.8, 10)
    checkNear(remEdge0, 5.2, 1e-9, "剩 5.2m")
    checkFalse(reachedEdge0, "剩 5.2m：尚未抵達")
    checkTrue(tsEdge > 6, "到站圈邊界外 0.2m 仍有進圈速度（實得 " .. show(tsEdge) .. "）")

    local _, _, remHit, reachedHit = driveTo(195, 40)
    checkNear(remHit, 5, 1e-9, "剩正好 5m")
    checkTrue(reachedHit, "沿線剩 5m 且車就在終點 5m 內：回報 reached")
    checkEq(F.ARRIVE_M, 5, "ARRIVE_M 常數（沿線剩餘距離與終點直線距離共用同一個半徑）")

    local _, tsAt, remAt, reachedAt = driveTo(200, 10)
    checkNear(remAt, 0, 1e-9, "走到終點 remaining=0")
    checkTrue(reachedAt, "終點回報 reached")
    checkNear(tsAt, 0, 1e-9, "終點目標速度 0")

    -- 越過終點 60m：投影點釘在終點讓 remaining 歸零，但車根本不在終點——只看
    -- remaining 的呼叫端會在 60m 外煞停並宣告到站
    local _, tsOver, remOver, reachedOver = F.control(pLine, st, 260, 0, 0, 10, DT)
    checkNear(remOver, 0, 1e-9, "越過終點 remaining 夾在 0（不出負數）")
    checkFalse(reachedOver, "越過終點 60m：remaining=0 也不算抵達（車不在終點附近）")
    -- 制動剖面在終點是 0 m/s。若原樣送出去，車就停在 60m 外等一個永遠不會成立的
    -- reached；末段脫困地板把它抬到爬行速度，車才有動力調頭開回終點
    checkNear(tsOver, 12, 1e-9, "越過終點但未抵達：目標速度抬到爬行 12 km/h（不是 0）")

    -- 小幅越過但還在判定半徑內：這才是真的到了
    local _, _, remNudge, reachedNudge = F.control(pLine, st, 203, 1, 0, 10, DT)
    checkNear(remNudge, 0, 1e-9, "小幅越過終點 remaining 仍是 0")
    checkTrue(reachedNudge, "越過終點 3.2m（在 ARRIVE_M 半徑內）：算抵達")

    -- 段內物理包絡回歸（2026-08-28 實機）：163 號公路長直路的 nav 末段是一條
    -- ~233m 的單一線段（路網節點在路口），舊的段內「線性插值」把整段畫成
    -- v[n-1]→0 的長斜坡——車在 233m 外就以 target≈0.087×remaining 龜速爬完全程
    -- （遙測 target 20.1→4.3 與 remaining 嚴格成正比）。包絡修正後：長段內
    -- 距終點 50m 照滑行曲線（量到停點），中段夾 maxSpeed（加速側無包絡）。
    do
        local pLong = buildRoute({ 0, 0, 233, 0 }, 120)
        local stLong = F.newState()
        local _, tsMid, remMid = F.control(pLong, stLong, 116.5, 0, 0, 60, DT)
        checkNear(remMid, 116.5, 1e-9, "長段中點：remaining=116.5")
        checkTrue(tsMid > 60, "長段中點距終點 116m：巡航不減速（實得 " .. show(tsMid) .. "）")
        local _, ts50 = F.control(pLong, stLong, 183, 0, 0, 60, DT)
        checkNear(ts50, math.sqrt(2 * COAST * (50 - STOP)) * KMH, 1e-9,
            "長段內距終點 50m：滑行＋輔助包絡 sqrt(2·COAST·46)，不是線性攤薄的 4.3")
        local _, tsEnd = F.control(pLong, stLong, 231, 0, 0, 20, DT)
        checkNear(tsEnd, 0, 1e-9, "長段內距終點 2m（已過停點）：目標 0")
    end

    -- 末段投影落在終點前 5m、但車橫向偏離 20m（被撞開／擦身而過）：沿線條件成立、
    -- 歐氏條件不成立。這是「假抵達」最貼近實機的形狀
    local _, tsSide, remSide, reachedSide = F.control(pLine, st, 195, 20, 0, 10, DT)
    checkNear(remSide, 5, 1e-9, "橫向偏 20m：沿線剩餘距離照樣回報 5m（診斷／控速仍要用）")
    checkFalse(reachedSide, "橫向偏離終點 20m：沿線 remaining<=5 也不算抵達")
    checkTrue(tsSide >= 12 - 1e-9,
        "橫向偏 20m：未抵達時末段不低於脫困地板爬行 12（航向減速不壓低；實得 " .. show(tsSide) .. "）")

    -- 距終點正好 ARRIVE_M（3-4-5 直角三角形）：兩個條件都是 <=，邊界算抵達
    local _, _, remEdge, reachedEdge = F.control(pLine, st, 197, 4, 0, 10, DT)
    checkNear(remEdge, 3, 1e-9, "沿線剩 3m")
    checkTrue(reachedEdge, "離終點正好 5m：邊界算抵達")

    -- 反例（M3 的實機卡死形狀）：投影點正好壓在終點、車橫向偏 20m。remaining=0 讓
    -- 制動剖面給 0 速，reached 又因歐氏條件不成立而永遠是 false——沒有地板的話
    -- 呼叫端每幀都設定速 0，車停在路邊不動，session 永遠結束不了
    local _, tsStuck, remStuck, reachedStuck = F.control(pLine, st, 200, 20, 0, 10, DT)
    checkNear(remStuck, 0, 1e-9, "正橫向偏離終點 20m：沿線 remaining 已經是 0")
    checkFalse(reachedStuck, "正橫向偏離終點 20m：不算抵達")
    checkNear(tsStuck, 12, 1e-9,
        "remaining=0 但未抵達：目標速度抬到爬行 12 km/h，車才收斂得回終點")

    -- 同一個位置收進判定半徑內：reached 成立，地板不得介入（抵達要的就是 0 速）
    local _, tsIn, remIn, reachedIn = F.control(pLine, st, 200, 2, 0, 10, DT)
    checkNear(remIn, 0, 1e-9, "收進半徑內 remaining 仍是 0")
    checkTrue(reachedIn, "離終點 2m：算抵達")
    checkNear(tsIn, 0, 1e-9, "抵達後目標速度維持 0（脫困地板只在未抵達時作用）")

    -- 前視點與車身重合時（終點）改用路段朝向；若退回 atan2(0,0) 會回假的「零誤差」
    local stTip = F.newState()
    stTip.idx = pLine.n - 1
    local _, _, _, _, errTip = F.control(pLine, stTip, 200, 0, math.pi / 6, 0, DT)
    checkNear(errTip, -math.pi / 6, 1e-12,
        "前視點壓在車身上：改用路段朝向算誤差（不是 atan2(0,0)=0 的假零誤差）")
end

-- =====================================================================
-- 情境八：PID — 限幅 ±5、飽和不累積積分、積分夾 ±0.5 可回落、微分低通
-- =====================================================================
scenario("PID：限幅 ±5、飽和 antiwindup、積分夾 ±0.5 可回落、微分先低通")
do
    checkEq(F.STEER_MAX, 5, "STEER_MAX 常數（呼叫端要用 steer/STEER_MAX 正規化）")

    -- 132° 誤差：P = 2.2 * 2.304 = 5.07 → 飽和，但還沒到 135° 的調頭門檻
    local hSat = -132 * math.pi / 180
    local stSat = F.newState()
    local satSteer, _, _, _, satErr = F.control(pLine, stSat, 100, 0, hSat, 0, DT)
    checkNear(satErr, -hSat, 1e-12, "車在路徑上時 headingError = -heading")
    checkFalse(stSat.rotating, "132° 未達 135° 進入門檻：不是調頭模式")
    checkEq(satSteer, F.STEER_MAX, "P 項超過限幅：steer 恰好夾在 +5")
    for _ = 1, 300 do F.control(pLine, stSat, 100, 0, hSat, 0, DT) end
    checkEq(stSat.iTerm, 0, "飽和且誤差同向：積分項一次都沒累積（條件積分 antiwindup）")
    checkEq((F.control(pLine, stSat, 100, 0, hSat, 0, DT)), F.STEER_MAX, "300 幀後仍夾在 +5")

    local stSatN = F.newState()
    checkEq((F.control(pLine, stSatN, 100, 0, -hSat, 0, DT)), -F.STEER_MAX, "反向大誤差夾在 -5")
    for _ = 1, 300 do F.control(pLine, stSatN, 100, 0, -hSat, 0, DT) end
    checkEq(stSatN.iTerm, 0, "反向飽和同樣不累積")

    -- 小而持續的誤差（0.2 rad）：積分項慢慢長大、停在 +0.5
    local stI = F.newState()
    local lastSteer
    for _ = 1, 3000 do
        lastSteer = F.control(pLine, stI, 100, 0, -0.2, 0, DT)
    end
    checkNear(stI.iTerm, 0.5, 1e-9, "持續誤差把積分項推到飽和值 +0.5（不會超過）")
    checkNear(lastSteer, 2.2 * 0.2 + 0.5, 1e-9, "穩態 steer = P + I（D 已衰減到 0）")
    checkTrue(lastSteer < F.STEER_MAX, "穩態沒有飽和（所以積分才有機會累積）")
    for _ = 1, 200 do F.control(pLine, stI, 100, 0, 0.2, 0, DT) end
    checkTrue(stI.iTerm < 0.5 - 1e-9, "誤差反向後積分項開始回落（不會黏在飽和值）")
    checkTrue(stI.iTerm >= -0.5, "回落不會衝破另一側飽和")

    -- 微分低通：誤差階躍時 D 吃的是 D_ALPHA * Δerr/dt，不是 raw Δerr/dt
    local stD = F.newState()
    F.control(pLine, stD, 100, 0, 0, 0, DT)             -- 先把 errPrev 建立成 0
    local stepSteer = F.control(pLine, stD, 100, 0, -0.1, 0, DT)
    local rawD = 0.35 * (0.1 / DT)
    checkNear(stepSteer, 2.2 * 0.1 + 0.15 * 0.1 * DT + 0.35 * 0.3 * (0.1 / DT), 1e-9,
        "階躍後 steer = P + I + KD*(D_ALPHA*Δerr/dt)")
    checkTrue(stepSteer < rawD, "D 有低通（沒有低通會是 " .. show(rawD) .. "）")
    local stFlip = F.newState()
    stFlip.iTerm, stFlip.errPrev, stFlip.dFilt = 0.5, -0.1, 0
    local flipSteer = F.control(pLine, stFlip, 100, 0, 0.1, 0, DT)
    checkTrue(flipSteer < 0 and stFlip.iTerm < 0,
        "誤差換側時立即清掉反向積分，不再抵消回線轉向")
end

-- =====================================================================
-- 情境九：原地調頭 — 135° 進入／100° 離開的遲滯、飽和轉向、爬行速度、凍結 I/D
-- =====================================================================
scenario("原地調頭：135°/100° 遲滯、飽和轉向、爬行速度、期間凍結 I/D")
do
    -- 車在路徑上時 err = -heading，所以用「想要的誤差角度」反推 heading
    local function headOf(deg) return -deg * math.pi / 180 end

    local st = F.newState()
    local s130, ts130 = F.control(pLine, st, 100, 0, headOf(130), 0, DT)
    checkFalse(st.rotating, "130° < 135°：不進入調頭模式")
    checkNear(ts130, 12, 1e-9,
        "非調頭但誤差 130° 遠超 ERR_SLOW_END：航向誤差減速仍壓到爬行（不必等進調頭）")
    checkTrue(s130 > 4.9 and s130 <= F.STEER_MAX,
        "130° 的 P 項幾乎撐滿限幅，但走的是 PID 分支（實得 " .. show(s130) .. "）")

    local s170, ts170 = F.control(pLine, st, 100, 0, headOf(170), 0, DT)
    checkTrue(st.rotating, "170° > 135°：進入調頭模式")
    checkEq(s170, F.STEER_MAX, "調頭：飽和轉向")
    checkNear(ts170, 12, 1e-9, "調頭：速度壓到爬行 12 km/h")

    local _, ts120 = F.control(pLine, st, 100, 0, headOf(120), 0, DT)
    checkTrue(st.rotating, "120° 未低於 100° 離開門檻：維持調頭（遲滯）")
    checkNear(ts120, 12, 1e-9, "維持調頭：仍是爬行速度")

    local s95, ts95 = F.control(pLine, st, 100, 0, headOf(95), 0, DT)
    checkFalse(st.rotating, "95° < 100°：離開調頭模式")
    checkNear(ts95, 12, 1e-9,
        "離開調頭但誤差仍 95°：換航向誤差減速接手壓爬行——速度要回 profile 得等誤差收斂")
    checkTrue(s95 > 0 and s95 < F.STEER_MAX, "離開調頭後由 PID 接手（未飽和、方向仍正確）")

    checkEq((F.control(pLine, st, 100, 0, headOf(140), 0, DT)), F.STEER_MAX,
        "140° 再次跨過進入門檻：又是飽和轉向")
    checkTrue(st.rotating, "重新進入調頭模式")

    local stN = F.newState()
    checkEq((F.control(pLine, stN, 100, 0, headOf(-170), 0, DT)), -F.STEER_MAX,
        "反向 170°：轉向 -5")
    checkTrue(stN.rotating, "反向 170° 同樣進入調頭")

    local st180 = F.newState()
    local s180 = F.control(pLine, st180, 100, 0, math.pi, 0, DT)
    checkTrue(st180.rotating, "正好 180°：進入調頭")
    checkEq(math.abs(s180), F.STEER_MAX, "180° 仍給飽和轉向（不會在 0 附近抖）")

    local stFreeze = F.newState()
    for _ = 1, 500 do F.control(pLine, stFreeze, 100, 0, headOf(170), 0, DT) end
    checkEq(stFreeze.iTerm, 0, "調頭期間不累積積分項")
    checkEq(stFreeze.dFilt, 0, "調頭期間不更新微分項")
    checkNear(stFreeze.errPrev, 170 * math.pi / 180, 1e-12,
        "調頭期間仍更新誤差歷史（離開調頭時 D 才不會吃到過期的 errPrev）")

    -- 1012 起步先原地轉：Driver 起步段把門檻換成 state.rotEnter／rotExit（Drive.startRotateGate）；nil＝135°／100°。
    -- 違規證明：control 不讀 rotEnter／rotExit＝70° 不進、45° 已出紅。
    local stS = F.newState()
    stS.rotEnter, stS.rotExit = 60 * math.pi / 180, 30 * math.pi / 180
    F.control(pLine, stS, 100, 0, headOf(70), 0, DT)
    checkTrue(stS.rotating, "起步門檻 60°：70° 進入調頭")
    F.control(pLine, stS, 100, 0, headOf(45), 0, DT)
    checkTrue(stS.rotating, "起步出場 30°：45° 仍在調頭（不邊走邊轉）")
    F.control(pLine, stS, 100, 0, headOf(25), 0, DT)
    checkFalse(stS.rotating, "起步出場 30°：25° 離開調頭")
    stS.rotEnter, stS.rotExit = nil, nil
    F.control(pLine, stS, 100, 0, headOf(117), 0, DT)
    checkFalse(stS.rotating, "門檻清回 nil（行進中）：117° 照 135° 不進")
end

-- =====================================================================
-- 情境（新）：航向誤差減速 — 誤差大就收油，斷開「誤差越大車越快」的正反饋
-- =====================================================================
scenario("航向誤差減速：10° 內不收油、30° 半收、50° 起壓到爬行、制動段只壓不抬")
do
    -- 車在 pLine 的 (50, 0) 恰好壓線：前視點正東，err = -heading（同情境九慣例）。
    -- 直線中段的剖面速度＝MAXV（60），收油與否全由誤差決定，參考值乾淨。
    local st = F.newState()
    local function tgtAt(errDeg, spd)
        F.resetState(st)
        local _, tgt = F.control(pLine, st, 50, 0, -errDeg * math.pi / 180, spd or 30, DT)
        return tgt
    end
    checkNear(tgtAt(0), 60, 1e-9, "誤差 0°：直線目標速不變")
    checkNear(tgtAt(5), 60, 1e-9, "誤差 5°（< START 25°）：不收油")
    checkNear(tgtAt(-5), 60, 1e-9, "誤差 -5°：對稱不收油")
    -- ERR_SLOW 25°/90°（2026-09-01 激進化）：t=(END-err)/RANGE
    checkNear(tgtAt(30), 12 + (60 - 12) * (90 - 30) / 65, 1e-6,
        "誤差 30°：線性過渡（t≈0.923）")
    checkNear(tgtAt(-30), 12 + (60 - 12) * (90 - 30) / 65, 1e-6, "誤差 -30°：左右對稱")
    checkNear(tgtAt(50), 12 + (60 - 12) * (90 - 50) / 65, 1e-6,
        "誤差 50°：仍在過渡帶（t≈0.615）")
    checkNear(tgtAt(90), 12, 1e-6, "誤差 90°（＝END）：壓到爬行速度（與調頭同一檔）")
    checkNear(tgtAt(95), 12, 1e-6, "誤差 95°：t 夾在 0，仍是爬行速度、不會更低")
    -- 制動段（終點前 8m，剖面原值 ≈22 km/h > 爬行）大誤差：壓到爬行、不因 t=0 而歸零；
    -- cap = 爬行 + (target - 爬行) * t 在 target ≤ 爬行時恆 ≥ target，數學上只壓不抬，
    -- 低於爬行的終點制動速度不會被這條規則抬回去（脫困地板是另一條、有自己的窗口）。
    F.resetState(st)
    st.idx = 19
    local _, tgtBrake, remBrake = F.control(pLine, st, 192, 0, -70 * math.pi / 180, 10, DT)
    checkTrue(remBrake > F.ARRIVE_M, "取樣點在抵達窗之外（排除脫困地板干擾）")
    checkTrue(tgtBrake >= 12 - 1e-6 and tgtBrake <= 22,
        "制動段誤差 70°：壓向爬行帶、絕不低於 12（實得 " .. tostring(tgtBrake) .. "）")
end

-- =====================================================================
-- 情境（新）：側偏疊加 — setOffset 只動前視點，進度語意不變
-- =====================================================================
scenario("側偏疊加：參數驗證、三段剖面插值、只動前視點不動 remaining、清除即歸零")
do
    -- setOffset 參數驗證：非法一律 false 且不動 state
    local st = F.newState()
    checkFalse(F.setOffset(nil, 1, 2, 3, 4, 2), "state 非 table：拒絕")
    checkFalse(F.setOffset(st, 2, 2, 3, 4, 2), "a==b：拒絕（進入段長 0 會除零）")
    checkFalse(F.setOffset(st, 1, 2, 3, 3, 2), "c==d：拒絕（回歸段長 0 會除零）")
    checkFalse(F.setOffset(st, 1, 3, 2, 4, 2), "b>c：拒絕")
    checkFalse(F.setOffset(st, 0 / 0, 2, 3, 4, 2), "NaN 斷點：拒絕")
    checkEq(st.offL, nil, "全部拒絕後 state 未被污染（無剖面＝offL 為 nil）")
    checkTrue(exactOffset(st, 1, 2, 3, 4, 0), "l==0（借中心線）：合法剖面")
    checkTrue(exactOffset(st, 1, 2, 3, 4, 2), "合法剖面：接受")
    checkTrue(exactOffset(st, 1, 2, 2, 4, 2), "b==c（保持段長 0）：接受")

    -- 幾何：車在 pLine (50,0) 壓線、heading=0、speed=30 → look=9.6、前視點弧長 59.6。
    -- 測試自算參考值：err = atan2(偏移量, 9.6)。
    local look = 9.6
    local function errWith(a, b, c, d, l)
        local st2 = F.newState()
        if a then
            if not exactOffset(st2, a, b, c, d, l) then error("setOffset 意外失敗") end
        end
        local _, _, rem, _, err = F.control(pLine, st2, 50, 0, 0, 30, DT)
        return err, rem
    end
    local errBase, remBase = errWith(nil)
    checkNear(errBase, 0, 1e-12, "無側偏：壓線零誤差")

    local errHold, remHold = errWith(50, 58, 70, 78, 2)
    checkNear(errHold, math.atan2 and math.atan2(2, look) or math.atan(2 / look), 1e-9,
        "保持段（t=1）：前視點左偏滿 2m，誤差＝atan2(2, 前視距)")
    checkTrue(errHold > 0, "左偏（l>0）→ 誤差為正（要求左轉）")
    checkNear(remHold, remBase, 1e-9, "側偏不改 remaining（進度仍以中心線為準）")

    local tRaw = (59.6 - 55) / 10
    local tSm = tRaw * tRaw * (3 - 2 * tRaw)
    local errEntry = errWith(55, 65, 70, 80, 2)
    checkNear(errEntry, math.atan2 and math.atan2(2 * tSm, look) or math.atan(2 * tSm / look), 2e-4,
        "進入段：smoothstep 插值（t=0.46 → 偏移 " .. string.format("%.3f", 2 * tSm) .. "m）")
    checkTrue(errEntry > 0 and errEntry < errHold, "進入段偏移小於峰值")

    local errMirror = errWith(50, 58, 70, 78, -2)
    checkNear(errMirror, -errHold, 1e-12, "右偏（l<0）：誤差鏡像反號")

    local errOutside = errWith(70, 75, 80, 85, 2)
    checkNear(errOutside, 0, 1e-12, "前視點在剖面範圍外：不偏")

    -- 借中線（codex 對抗審 BLOCKING 回歸）：常駐右偏 bias=2 時，offL=0 的剖面
    -- 必須把前視點壓回中心線——0 若被當 inactive 哨兵，車只會停不會繞。
    local stZero = F.newState()
    F.setLaneBias(stZero, 2)
    local _, _, _, _, errBias = F.control(pLine, stZero, 50, 0, 0, 30, DT)
    checkNear(errBias, math.atan2 and math.atan2(2, look) or math.atan(2 / look), 1e-9,
        "bias=2 基準：前視點偏離中心線 2m")
    checkTrue(exactOffset(stZero, 50, 58, 70, 78, 0), "offL=0 剖面：接受")
    local _, _, _, _, errZero = F.control(pLine, stZero, 50, 0, 0, 30, DT)
    checkNear(errZero, 0, 1e-9, "保持段：bias 被壓回中心線（offL=0 生效、非 inactive）")

    local st3 = F.newState()
    checkTrue(exactOffset(st3, 50, 58, 70, 78, 2), "先掛上側偏")
    F.clearOffset(st3)
    local _, _, _, _, errCleared = F.control(pLine, st3, 50, 0, 0, 30, DT)
    checkNear(errCleared, 0, 1e-12, "clearOffset 後回到壓線零誤差")
    checkEq(st3.offL, nil, "clearOffset 後 offL 為 nil（數值哨兵退場）")

    local stReset = F.newState()
    checkTrue(exactOffset(stReset, 50, 58, 70, 78, 2), "resetState 前掛上側偏")
    F.resetState(stReset)
    checkEq(stReset.offL, nil, "resetState 一併清側偏（換路線不得帶舊剖面）")
end

-- =====================================================================
-- 情境（新）：車道偏置 — 常駐靠右、與繞行剖面混合、reset 不清
-- =====================================================================
-- 符號慣例：l 的數學正向（CCW 法向）在 PZ 世界（Y 向南）是行進方向的**右側**，
-- 所以「靠右行駛」＝正 bias（driver 傳沙盒正值）。2026-08-28 曾因把數學正向
-- 標成「左」而給負號，實機整路靠左開。
scenario("車道偏置：常駐靠右（數學正）、繞行段從偏置過渡到絕對車道再回來、reset 保留設定")
do
    local look = 9.6 -- speed 30 → 6 + 30*0.12
    local st = F.newState()
    checkTrue(F.setLaneBias(st, 1.5), "設定靠右 1.5（數學正＝PZ 實際右側，driver 同款用法）")
    local _, _, remB, _, errB = F.control(pLine, st, 50, 0, 0, 30, DT)
    checkNear(errB, math.atan2 and math.atan2(1.5, look) or math.atan(1.5 / look), 1e-9,
        "常駐偏置：壓線車看到的前視點在數學正側 1.5m（誤差為正）")
    checkNear(remB, 150, 1e-9, "偏置不改 remaining（進度仍以中心線為準）")

    -- 繞行剖面作用時：保持段的橫向位置＝offL（絕對車道），不是 bias + offL
    checkTrue(exactOffset(st, 50, 58, 70, 78, -2), "掛上繞行剖面（offL=-2，反側）")
    local _, _, _, _, errMix = F.control(pLine, st, 50, 0, 0, 30, DT)
    checkNear(errMix, math.atan2 and math.atan2(-2, look) or math.atan(-2 / look), 1e-9,
        "保持段（t=1）：lane ＝ offL 絕對值 -2（Corridor 已以中心線為基準算好，不疊 bias）")

    -- 剖面範圍外：回到常駐偏置
    F.clearOffset(st)
    local _, _, _, _, errBack = F.control(pLine, st, 50, 0, 0, 30, DT)
    checkNear(errBack, math.atan2 and math.atan2(1.5, look) or math.atan(1.5 / look), 1e-9,
        "clearOffset 後回到右車道（不是回中心線）")

    -- reset 語意：bias 是「設定」不是「狀態」——resetState / resetControl 都保留
    F.resetState(st)
    checkNear(st.laneBias, 1.5, 1e-12, "resetState 保留車道偏置（換路線照樣靠右）")
    F.resetControl(st)
    checkNear(st.laneBias, 1.5, 1e-12, "resetControl 保留車道偏置（脫困後照樣靠右）")

    -- 防呆：非有限值當 0（關閉）
    checkTrue(F.setLaneBias(st, 0 / 0), "NaN 偏置：接受但視為 0")
    local _, _, _, _, errOff = F.control(pLine, st, 50, 0, 0, 30, DT)
    checkNear(errOff, 0, 1e-12, "NaN 偏置＝關閉：回壓線零誤差")
    checkFalse(F.setLaneBias(nil, 1), "state 非 table：拒絕")
end

-- =====================================================================
-- 情境十：閉環 — 從偏離狀態出發能收斂並開到終點（簡化自行車模型）
-- =====================================================================

scenario("閉環模擬：偏離 6m 出發能收斂並抵達終點、車頭反向能靠調頭救回")
do
    -- 車輛模型：轉向對應**曲率**（yaw 速率 ＝ v * kappa），這是真車的行為——
    -- 同一個方向盤角度在任何速度下畫出同一個半徑。
    -- 刻意**不用**「yaw 速率 ∝ 轉向」的更簡模型：那等於「高速時半徑變大」，
    -- 會讓任何前視型控制器在高速彎道系統性地切內線，量出來的偏差是模型假象
    -- 而不是控制律的問題（實測差距：同一條 S 彎，假模型 7.0m、自行車模型 2.8m）。
    local KAPPA_MAX = 1 / 6   -- 轉向飽和時的曲率＝最小轉彎半徑 6m（一般小客車量級）

    -- 回 (是否抵達, 幀數, 熱機後最大橫向偏差, 是否用過調頭模式)
    local function simulate(x0, y0, h0, warmup)
        local st = F.newState()
        local x, y, h, spd = x0, y0, h0, 0
        local dev, steps, arrived, rotated = 0, 0, false, false
        while steps < 20000 and not arrived do
            local steer, tspd, _, reached = F.control(pSine, st, x, y, h, spd, DT)
            if st.rotating then rotated = true end
            if reached then
                arrived = true
            else
                spd = tspd
                local ms = spd / KMH
                h = h + ms * (steer / F.STEER_MAX) * KAPPA_MAX * DT
                x = x + math.cos(h) * ms * DT
                y = y + math.sin(h) * ms * DT
                steps = steps + 1
                if steps > warmup then
                    local d = distToPath(pSine, x, y)
                    if d > dev then dev = d end
                end
            end
        end
        return arrived, steps, dev, rotated
    end

    local arrived, steps, dev = simulate(0, 6, 0, 90)
    checkTrue(arrived, "從偏離 6m 出發能開到終點（用了 " .. steps .. " 幀）")
    checkTrue(steps > 60, "不是一開始就誤判抵達")
    -- 這條 S 彎振幅 8m、波長約 105m，比真實路網彎得多；前視 12～18m 必然切一點內線，
    -- 穩態偏差約 2.9m。門檻放 4.5m＝「有餘裕但抓得到發散」
    checkTrue(dev < 4.5, "收斂後橫向偏差有界（實得 " .. show(dev) .. "m）")

    -- 車頭朝西、偏北：必須先靠調頭模式把車頭甩回來
    local revArrived, revSteps, _, revRotated = simulate(20, 4, math.pi, 1e9)
    checkTrue(revRotated, "車頭完全反向時真的進入過調頭模式")
    checkTrue(revArrived, "調頭後仍能開到終點（用了 " .. revSteps .. " 幀）")
end

-- =====================================================================
-- 情境十一：熱路徑守則 — control 不改 profile、不配置 table
-- =====================================================================
scenario("熱路徑守則：control 全程不改動 profile、每幀零 table 配置")
do
    local function checksum(p)
        local acc = p.length * 1.000001 + p.n + p.maxSpeedMs * 3
        for i = 1, p.n do
            acc = acc + p.x[i] * 3 + p.y[i] * 5 + p.s[i] * 7 + p.v[i] * 11
        end
        for i = 1, p.n - 1 do
            acc = acc + p.segLen[i] * 13 + p.segH[i] * 17
        end
        return acc
    end

    local before = checksum(pSine)
    local stRO = F.newState()
    for k = 1, 2000 do
        F.control(pSine, stRO, k % 200, (k % 17) - 8, (k % 31) * 0.2 - 3, (k % 90) - 20, DT)
    end
    checkEq(checksum(pSine), before, "control 跑 2000 幀完全不改動 profile（唯讀）")
    checkEq(pSine.phase, "ready", "phase 沒被動到")
    checkEq(pSine.cursor, pSine.n, "cursor 沒被動到")
    checkEq(pSine.ready, true, "ready 沒被動到")

    -- 零配置：關掉 GC 讓堆增量純粹反映配置量。
    -- 每幀若建一個 table（Lua 5.4 空表約 56 bytes），2 萬幀會多出 1MB 以上。
    local stGC = F.newState()
    local acc = 0
    collectgarbage("collect")
    collectgarbage("stop")
    local kb0 = collectgarbage("count")
    for k = 1, 20000 do
        local sv = F.control(pSine, stGC, k % 200, (k % 13) - 6, (k % 29) * 0.21 - 3,
            (k % 70) - 10, DT)
        acc = acc + sv
    end
    local kb1 = collectgarbage("count")
    collectgarbage("restart")
    checkTrue(acc == acc, "累加值是有限數（迴圈真的跑完了）")
    checkTrue(kb1 - kb0 < 16, "20000 次 control 的堆增量 < 16KB（實得 "
        .. string.format("%.1f", kb1 - kb0) .. "KB；每幀建一個 table 會是 1MB 以上）")
end

-- =====================================================================
-- 情境十二：輔助函式 — headingFromForward 慣例、resetState 就地重設
-- =====================================================================
scenario("輔助函式：headingFromForward 與 control 共用同一份慣例、resetState 就地重設")
do
    checkNear(F.headingFromForward(1, 0), 0, 1e-12, "前向 +x → heading 0")
    checkNear(F.headingFromForward(0, 1), math.pi / 2, 1e-12, "前向 +y → heading +90°")
    checkNear(F.headingFromForward(-1, 0), math.pi, 1e-12, "前向 -x → heading 180°")
    checkNear(F.headingFromForward(0, -1), -math.pi / 2, 1e-12, "前向 -y → heading -90°")
    checkEq(F.headingFromForward(0, 0), 0, "零向量回 0（不呼叫 atan2(0,0)）")
    checkEq(F.headingFromForward(0 / 0, 1), 0, "非有限輸入回 0")
    checkEq(F.headingFromForward("1", 1), 0, "非數字輸入回 0")

    local stConv = F.newState()
    local _, _, _, _, errConv =
        F.control(pLine, stConv, 100, 0, F.headingFromForward(1, 0), 0, DT)
    checkNear(errConv, 0, 1e-12, "headingFromForward 的輸出餵進 control：直線上誤差 0")

    local reused = F.newState()
    F.control(pLine, reused, 100, -3, 0.4, 40, DT)
    checkEq(F.resetState(reused), reused, "resetState 回同一顆 table（就地重設、不配置）")
    checkEq(reused.idx, 1, "idx 歸零")
    checkEq(reused.iTerm, 0, "積分項歸零")
    checkEq(reused.dFilt, 0, "微分項歸零")
    checkNil(reused.errPrev, "誤差歷史清空（重設後第一幀不吃 (err-0)/dt 的假微分尖刺）")
    checkFalse(reused.rotating, "調頭旗標歸零")
    checkNil(F.resetState(nil), "resetState(nil) 不炸")

    -- 模組表面：該有的都在，且沒有任何 PZ 相依
    checkEq(type(F.begin), "function", "begin 存在")
    checkEq(type(F.stepBuild), "function", "stepBuild 存在")
    checkEq(type(F.control), "function", "control 存在")
    checkEq(type(F.newState), "function", "newState 存在")
    checkEq(type(F.resetState), "function", "resetState 存在")
    checkEq(type(F.headingFromForward), "function", "headingFromForward 存在")
    checkEq(F.MIN_SPEED_KMH, 12, "MIN_SPEED_KMH 常數")
end

-- =====================================================================
-- M6 世界 offset 折線：折點連續性（codex 架構裁決的驗收條件）
-- =====================================================================
scenario("buildOffsetLine：折點法向混合＝相鄰點無跳變；直路與舊求值等價")
do
    -- 90° L 折點路線：直行 40m 後右轉 40m（相鄰點距 4m）
    local pts = {}
    for i = 0, 10 do pts[#pts + 1] = i * 4; pts[#pts + 1] = 0 end
    for i = 1, 10 do pts[#pts + 1] = 40; pts[#pts + 1] = i * 4 end
    local pL = buildRoute(pts)
    local ox, oy = {}, {}
    -- 剖面跨折點（折點 s=40）：a=30 b=36 c=44 d=50、offL=−4.25（彎外側）——舊「逐段
    -- 法向」在折點的 offset 點跳 2·4.25·sin(45°)≈6m；混合後彎外側每 1m 路線被拉長成
    -- 1＋lane·κ≈2.6m（法向在 ±OV_BLEND 內轉 90°），相鄰取樣點仍必須 < 3m（連續）
    local n, s0 = F.buildOffsetLine(pL, 25, 30, 36, 44, 50, -4.25, 0, ox, oy)
    checkTrue(n >= 20, "折線點數合理（實得 " .. tostring(n) .. "）")
    checkEq(s0, 25, "s0＝呼叫端指定的掃掠起點")
    local maxStep = 0
    for k = 2, n do
        local dx = ox[k] - ox[k - 1]
        local dy = oy[k] - oy[k - 1]
        local dd = math.sqrt(dx * dx + dy * dy)
        if dd > maxStep then maxStep = dd end
    end
    checkTrue(maxStep < 3.0,
        "折點處相鄰取樣點無跳變（最大步距 " .. string.format("%.2f", maxStep) .. " < 3）")
    -- 0929d 彎內側：法向在折點 ±OV_BLEND 內轉 90°，內側 lane 超過混合半徑時線在彎心原地來回
    -- （E2E rc23 0016 同型：線步長只剩幾公分、相鄰轉角 150°+，繞行中誤進原地調頭）→ 不建。
    -- 1.25m 內側照建，且逐步都往前（線位移投影到路線方向 > 0）。
    local nFold, _, whyFold = F.buildOffsetLine(pL, 25, 30, 36, 44, 50, 4.25, 0, ox, oy)
    checkEq(whyFold, "fold", "彎內側 4.25m（超過折點混合半徑）：回 fold")
    checkEq(nFold, 0, "fold 不輸出點")
    checkEq(select(3, F.buildOffsetLine(pL, 25, 30, 36, 44, 50, 2.0, 0, ox, oy)), "fold",
        "彎內側 2m：前進比例 <0.25 同樣不建")
    local nIn, s0In, whyIn = F.buildOffsetLine(pL, 25, 30, 36, 44, 50, 1.25, 0, ox, oy)
    checkEq(whyIn, "ok", "彎內側 1.25m 照建")
    local minAdv = 9
    for k = 2, nIn do
        local sk = s0In + (k - 1)
        local tx, ty = 1, 0
        if sk > 40 then tx, ty = 0, 1 end
        local adv = (ox[k] - ox[k - 1]) * tx + (oy[k] - oy[k - 1]) * ty
        if adv < minAdv then minAdv = adv end
    end
    checkTrue(minAdv > 0, "內側 1.25m 的線逐步前進（最小前進 " .. string.format("%.2f", minAdv) .. "）")
    -- 圓角弧同理（rc23 0016 路線 (7003,8154) 的 12m 路口 jog，兩個 R≈5.4 圓角；承諾參數照 telemetry
    -- 平移）：繞行 −5.25 在第二個彎內側＝摺疊；−3 照建（第二彎前進比例 ≈0.44）。
    local jog = { pts = { 7003, 8000, 7003, 8154, 6991, 8154, 6991, 8260 }, segWidth = { 8, 8, 6 },
        segSurface = { "paved", "paved", "paved" } }
    local vp = { valid = true, geometryValid = true, halfW = 0.82, halfL = 2.3, rMin = 3.03,
        wheelbase = 2.6, delta0Safe = 0.7, deltaVSafe = 0.24, maxSpeed = 90 }
    local pJ = F.begin(jog, 90, 8, vp, "brisk")
    while not pJ.ready do F.stepBuild(pJ, 4096) end
    checkEq(pJ.filletN, 2, "jog 兩個彎都建了圓角")
    local function jogWhy(off)
        return select(3, F.buildOffsetLine(pJ, 128, 129, 152.1, 172.3, 178.5, off, 1.76, ox, oy,
            nil, nil, nil, 0.88))
    end
    checkEq(jogWhy(-5.25), "fold", "0016 承諾線（−5.25，第二彎內側）：回 fold")
    checkEq(jogWhy(-3), "ok", "同一縫改 −3：照建")
    checkEq(jogWhy(5.25), "fold", "+5.25 在第一彎內側：同樣摺疊")
    -- 直路等價：無折點時折線點＝路線點＋法向×lane（與舊求值一致）
    local pS = buildRoute({ 0, 0, 40, 0, 80, 0 })
    local n2 = F.buildOffsetLine(pS, 5, 10, 16, 24, 30, -1.75, 0.3, ox, oy)
    local okEq = true
    for k = 1, n2 do
        local sk = 5 + (k - 1)
        local lane = 0.3
        if sk > 10 and sk < 30 then
            local t
            if sk < 16 then t = (sk - 10) / 6
            elseif sk > 24 then t = (30 - sk) / 6
            else t = 1 end
            t = t * t * (3 - 2 * t)
            lane = 0.3 + (-1.75 - 0.3) * t
        end
        -- 直路 heading 0：offset 點 = (sk, lane)（n̂=(0,1)、y=+lane…慣例
        -- x - sin(0)*lane = sk、y + cos(0)*lane = lane）
        local ex, ey = sk, lane
        if math.abs(ox[k] - ex) > 0.01 or math.abs(oy[k] - ey) > 0.01 then okEq = false end
    end
    checkTrue(okEq, "直路折線＝舊逐段法向求值（向後等價）")
    -- 引數防呆
    local n3 = F.buildOffsetLine(nil, 0, 1, 2, 3, 4, 1, 0, ox, oy)
    checkEq(n3, 0, "無 profile 回 0")
    local st = F.newState()
    checkTrue(F.setOffset(st, 10, 16, 24, 30, -1.75, ox, oy, n2, 5, 31),
        "validated dodge line commit accepted")
    checkTrue(st.ovX == ox and st.ovY == oy,
        "dodge sweep and control borrow the identical arrays")
    F.clearOffset(st)
    local fracX, fracY = {}, {}
    local fracN, fracS0, fracWhy, fracS1 = F.buildOffsetLine(
        pS, 5, 10, 16, 24, 30.4, -1.75, 0.3, fracX, fracY)
    checkEq(fracWhy, "ok", "fractional endpoint line builds")
    checkNear(fracS1, 31.4, 1e-12, "returned ovEndS is the sampled endpoint arclength")
    checkNear(fracX[fracN], fracS1, 1e-12,
        "fractional final point uses the same arclength parameter")
    checkTrue(F.setOffset(st, 10, 16, 24, 30.4, -1.75,
        fracX, fracY, fracN, fracS0, fracS1), "fractional exact line commit accepted")
    checkNear(st.ovEndS, fracS1, 1e-12, "control state retains exact fractional ovEndS")
    F.clearOffset(st)
    -- coverEnd 契約（2026-09-02 console 定罪：d 允許超 route 終點後，折線只建
    -- 到終點——覆蓋檢查仍要求 d+1 ＝ commit 每輪門口被拒的死循環）
    checkFalse(F.setOffset(st, 10, 16, 24, 40, -1.75,
        fracX, fracY, fracN, fracS0, fracS1),
        "d 超 route 終點且未傳 coverEnd：原契約拒收（線只到 31.4 < 41）")
    checkTrue(F.setOffset(st, 10, 16, 24, 40, -1.75,
        fracX, fracY, fracN, fracS0, fracS1, fracS1),
        "coverEnd＝route 終點：近目標帶偏抵達的截斷線合法 commit")
    checkNear(st.offD, 40, 1e-12, "offD 保留原 d（回線 smoothstep 幾何參數）")
    F.clearOffset(st)
    checkFalse(F.setOffset(st, 10, 16, 24, 28, -1.75,
        fracX, fracY, fracN, fracS0, 28.0, 60),
        "coverEnd 不得放寬超過 d+1（上鉗 29 > 實線 28 仍拒）")
    F.clearOffset(st)
    checkTrue(st.ovX == st.ownOvX and st.ovY == st.ownOvY,
        "dodge release restores owned buffers")
end

-- =====================================================================
-- nav API v4 metadata：嚴格對齊；真正 v2/v3 一律 unknown
-- =====================================================================
scenario("nav v4 metadata strict-copy；v2/v3 ignore similarly named fields")
do
    local route = {
        pts = { 0, 0, 10, 0, 20, 0 },
        segSurface = { "paved", "dirt" },
        segWidth = { 6, 4.5 },
    }
    local p4 = F.begin(route, MAXV, 4)
    checkEq(type(p4), "table", "aligned v4 accepted")
    checkEq(p4.navVersion, 4, "nav version copied")
    checkEq(p4.segSurface[1], F.SURFACE_PAVED, "paved string mapped to numeric id")
    checkEq(p4.segSurface[2], F.SURFACE_DIRT, "dirt string mapped to numeric id")
    checkNear(p4.segWidth[1], 6, 1e-12, "width copied")
    route.segSurface[1], route.segWidth[1] = "gravel", 99
    checkEq(p4.segSurface[1], F.SURFACE_PAVED, "Follower owns metadata copy")
    checkNear(p4.segWidth[1], 6, 1e-12, "width copy is immutable from route mutation")

    local function reject(surface, width, label)
        local p = F.begin({
            pts = { 0, 0, 10, 0, 20, 0 },
            segSurface = surface,
            segWidth = width,
        }, MAXV, 4)
        checkNil(p, label)
    end
    reject(nil, { 6, 6 }, "v4 missing segSurface fail-stop")
    reject({ "paved" }, { 6, 6 }, "v4 wrong surface length fail-stop")
    reject({ "paved", "mud" }, { 6, 6 }, "v4 invalid surface enum fail-stop")
    reject({ "paved", "dirt" }, { 6 }, "v4 wrong width length fail-stop")
    reject({ "paved", "dirt" }, { 6, 0 }, "v4 nonpositive width fail-stop")
    reject({ "paved", "dirt" }, { 6, 0 / 0 }, "v4 nonfinite width fail-stop")
    reject({ "paved", "dirt" }, { 6, 0.5 }, "v4 width below 1m fail-stop")
    reject({ "paved", "dirt" }, { 6, 65 }, "v4 width above 64m fail-stop")
    reject({ "paved", "dirt" }, { 6, 1e308 }, "v4 extreme finite width fail-stop")
    local boundary = F.begin({
        pts = { 0, 0, 10, 0, 20, 0 },
        segSurface = { "paved", "dirt" },
        segWidth = { 1, 64 },
    }, MAXV, 4)
    checkEq(type(boundary), "table", "v4 width boundaries 1/64 accepted")

    for version = 2, 3 do
        local legacy = F.begin({
            pts = { 0, 0, 10, 0, 20, 0 },
            segSurface = { "paved" },
            segWidth = { -1 },
        }, MAXV, version)
        checkEq(type(legacy), "table", "v" .. version .. " basic following accepted")
        checkEq(legacy.segSurface[1], F.SURFACE_UNKNOWN,
            "v" .. version .. " segment 1 explicitly unknown")
        checkEq(legacy.segSurface[2], F.SURFACE_UNKNOWN,
            "v" .. version .. " segment 2 explicitly unknown")
        checkEq(legacy.segWidth[1], 0, "v" .. version .. " width unknown sentinel")
    end
    local trustRoute = { pts = { 0, 0, 10, 0 } }
    checkNil(F.begin(trustRoute, MAXV, 0 / 0), "explicit NaN nav version is malformed")
    checkNil(F.begin(trustRoute, MAXV, 2.5), "fractional nav version is malformed")
    checkNil(F.begin(trustRoute, MAXV, 1), "explicit version below 2 is malformed")
    checkEq(type(F.begin(trustRoute, MAXV, nil)), "table",
        "only nil direct legacy version defaults to v2")
end

-- =====================================================================
-- Adaptive lookScale + RETURN exact world line
-- =====================================================================
scenario("adaptive lookScale changes pursuit; RETURN smoothstep line is borrowed by identity")
do
    local p = buildRoute(straight(20, 5), MAXV)
    local normal, scaled = F.newState(), F.newState()
    p.lookScale = 1
    local steerNormal = F.control(p, normal, 20, 4, 0, 30, DT)
    p.lookScale = 1.5
    local steerScaled = F.control(p, scaled, 20, 4, 0, 30, DT)
    checkTrue(math.abs(steerScaled) < math.abs(steerNormal),
        "longer adaptive lookahead reduces same-offset steering demand")

    local rx, ry = {}, {}
    local n, s0, _, s1 = F.buildReturnLine(p, 10, 30, 4, 1, rx, ry)
    checkTrue(n >= 20, "RETURN line covers the requested longitudinal span")
    checkEq(s0, 10, "RETURN line keeps exact s0")
    checkNear(ry[1], 4, 1e-9, "smoothstep starts at measured lane")
    checkNear(ry[n], 1, 1e-9, "tail reaches target lane")
    local monotonic = true
    for i = 2, n do
        if ry[i] > ry[i - 1] + 1e-9 then monotonic = false end
    end
    checkTrue(monotonic, "laneStart->laneTarget is monotonic")
    local st = F.newState()
    checkTrue(F.setExactLine(st, rx, ry, n, s0, s1), "exact line commit accepted")
    checkTrue(st.ovX == rx and st.ovY == ry,
        "Follower borrows the exact arrays swept by Driver; no second trajectory")
    checkTrue(st.exactLine, "exact-line mode recorded")
    F.clearOffset(st)
    checkFalse(st.exactLine, "clear releases exact-line mode")
    checkTrue(st.ovX == st.ownOvX and st.ovY == st.ownOvY,
        "clear restores preallocated owned dodge buffers")
    local tailProfile = buildRoute(straight(40, 5), 120)
    local tailN, tailS0 = F.buildReturnLine(
        tailProfile, 10, 18, 4, 1, rx, ry, 32)
    checkTrue(tailN >= 40 and tailS0 + tailN - 1 >= 50,
        "short RETURN retains max-lookahead/body tail on the exact line")
    checkNear(ry[tailN], 1, 1e-9, "RETURN tail stays on target lane")
    local longProfile = buildRoute(straight(60, 5), MAXV)
    local tooLong, _, tooLongReason =
        F.buildReturnLine(longProfile, 0, F.OV_MAX + 1, 50, 0, rx, ry)
    checkEq(tooLong, 0,
        "RETURN required samples beyond fixed capacity fail unsafe instead of truncating")
    checkEq(tooLongReason, "capacity", "capacity overflow has deterministic reason")
end

-- =====================================================================
-- Full-route adaptive caps：遠端 braking/curve 都吃 safe lower bound，0 可 fail-safe
-- =====================================================================
scenario("full-route dynamics cap propagates across segments and accepts zero fail-safe")
do
    local pts = straight(11, 10)
    local base = buildRoute(pts, 60)
    local capped = F.begin(mkRoute(pts), 60, 2)
    checkTrue(F.capSegmentLimits(capped, 0.5, 1.0, 0.8, 0.3),
        "material safe limits cap every preallocated segment")
    while not F.stepBuild(capped, 4096) do end
    local allCapped = true
    for i = 1, capped.n - 1 do
        if capped.segAccel[i] > 0.5 or capped.segBrake[i] > 1
                or capped.segLat[i] > 0.8 then allCapped = false end
    end
    checkTrue(allCapped, "all route segments retain the safe caps")
    -- 1002l／t：終點包絡＝斷油＋STOP_ASSIST，合計不超過車輛煞車（segStopBrake，capSegmentLimits 同樣收緊）×STOP_BRAKE_RATIO；
    -- 學到的低煞車（1.0）與低斷油（0.3）都沿線傳進終點包絡。
    checkTrue(capped.v[capped.n - 1] < base.v[base.n - 1],
        "low safe limits propagate into the terminal envelope")
    checkNear(capped.v[capped.n - 1], math.sqrt(2 * 1.0 * F.STOP_BRAKE_RATIO
        * (capped.length - capped.s[capped.n - 1] - F.COAST_STOP_M)), 1e-9,
        "terminal envelope capped at learned vehicle brake × STOP_BRAKE_RATIO")

    local zero = F.begin(mkRoute(pts), 60, 2)
    checkTrue(F.capSegmentLimits(zero, 0, 0, 0, 0), "zero segment limits accepted")
    while not F.stepBuild(zero, 4096) do end
    checkNear(zero.v[1], 0, 1e-12, "zero brake fail-safe propagates stop across route")
    local st = F.newState()
    checkTrue(F.setRuntimeLimits(st, 0, 0, 0, 0), "zero runtime limits accepted")
    checkEq(st.accelSafe, 0, "zero runtime accel retained")
    checkEq(st.brakeSafe, 0, "zero runtime brake retained")
    checkEq(st.latSafe, 0, "zero runtime lateral retained")
end

-- =====================================================================
-- Phase F：v4 adaptive C1 fillet、road-band、metadata 與 proof line
-- =====================================================================
scenario("0907f：adaptive fallback 頂點（≤90°）前視目標同髮夾鉗到切點才放行")
do
    -- session-020 t=13-16：F350 倒車復位後 12-16 km/h 仍在折點前 6-8m 朝另一臂切內撞住。
    -- 4m 路 90° 折點、rMin 4.32：切點距 rMin·tan(45°)＝4.32m，放行再扣轉向支點 KINK_PIVOT_WB×軸距（1006）＝3.37m；
    -- 折點前 8m 目標＝頂點（誤差 0），折點前 3m 放行到另一臂（誤差 >30°）。RaceCar 同路口圓角成功＝弧段，不走這條。
    local vp = { valid = true, geometryValid = true, halfW = 0.9, halfL = 2.9, rMin = 4.32,
        wheelbase = 3.79, delta0Safe = 0.72, deltaVSafe = 0.24, maxSpeed = 100 }
    local route = { pts = { 0, 0, 60, 0, 60, 60, 60, 120 }, segSurface = { "paved", "paved", "paved" },
        segWidth = { 4, 4, 4 } }
    local p = F.begin(route, 70, 4, vp)
    while not F.stepBuild(p, 4096) do end
    checkEq(p.filletFallbackN, 1, "F350 4m 路 90°：fallback 頂點")
    local function segAt(sq)
        local qi = 1
        while qi < p.n - 1 and p.s[qi + 1] < sq do qi = qi + 1 end
        return qi
    end
    -- 40 km/h 前視 10.8m：折點前 8m 的目標本來會落到另一臂（無鉗制＝誤差 >0）
    local st = F.newState()
    st.idx = segAt(52)
    local _, _, _, _, e8 = F.control(p, st, 52, 0, 0, 40, DT)
    checkNear(e8, 0, 1e-9, "折點前 8m（前視 10.8m 越過折點）：目標鉗在頂點、誤差 0")
    st = F.newState()
    st.idx = segAt(57)
    local _, _, _, _, e3 = F.control(p, st, 57, 0, 0, 12, DT)
    checkTrue(math.abs(e3) > math.rad(30), string.format("折點前 3m（< 放行距 3.37）：放行到另一臂，誤差 %.0f°", math.deg(math.abs(e3))))
    -- 放行那幀＝誤差定義切換（Codex lane 2026-09-07 真 Follower 重現：lookScale 1.5、12 km/h 跨 4.32m
    -- 切點，err 0→58° 一幀、dFilt 0→18、steer 0→5 飽和三幀）：同一份 state 連續走過放行點，D 項要清。
    p.lookScale = 1.5
    st = F.newState()
    local relK = 4.32 - F.KINK_PIVOT_WB * 3.79
    local x, dtF = 60 - relK - 0.28, 1 / 60
    local steerRel, dFiltRel, seenHeld = nil, nil, false
    for _ = 1, 8 do
        local steer = F.control(p, st, x, 0, 0, 12, dtF)
        if st.kinkHeld then seenHeld = true
        elseif seenHeld and steerRel == nil then steerRel, dFiltRel = steer, st.dFilt end
        x = x + 12 / 3.6 * dtF
    end
    checkTrue(seenHeld and steerRel ~= nil, "持續 state 從鉗制走到放行")
    checkTrue(steerRel ~= nil and math.abs(steerRel) < 3,
        string.format("放行那幀只剩 P 項（steer %.2f，舊制 D-kick 飽和 5）", steerRel or 0))
    checkNear(dFiltRel or 99, 0, 1e-9, "放行那幀 dFilt 已清")
    p.lookScale = 1
    -- 相鄰兩個 fallback 角 A(60,0)→B(60,6)：A 放行那幀直接鉗 B（Codex lane 靜態推導：boolean 記法
    -- held true→true 不清 D、steer 飽和 5）——記頂點弧長才分得出切換
    local r2 = { pts = { 0, 0, 60, 0, 60, 6, 120, 6 }, segSurface = { "paved", "paved", "paved" },
        segWidth = { 4, 4, 4 } }
    local p2 = F.begin(r2, 70, 4, vp)
    while not F.stepBuild(p2, 4096) do end
    checkEq(p2.filletFallbackN, 2, "兩個 fallback 角")
    p2.lookScale = 1.5
    local st2 = F.newState()
    local x2, steerAB, dAB = 60 - relK - 0.03, nil, nil
    for _ = 1, 3 do
        local steer, _, _, _, errAB = F.control(p2, st2, x2, 0, 0, 12, 1 / 60)
        if math.abs(errAB) > math.rad(40) and steerAB == nil then steerAB, dAB = steer, st2.dFilt end
        x2 = x2 + 12 / 3.6 / 60
    end
    checkTrue(steerAB ~= nil and math.abs(steerAB) < 3,
        string.format("A 放行同幀鉗到 B：仍清 D（steer %.2f）", steerAB or 0))
    checkNear(dAB or 99, 0, 1e-9, "A→B 切換幀 dFilt 已清")
end

scenario("0907f：adaptive fallback 頂點（rMin 塞不進 band）速度＝sqrt(aLat·rMin)，不再吃角度帽 50")
do
    -- 2026-09-07 F350（halfW 0.9、rMin 4.32）在 4m 路 90° 折點：圓角塞不進 band → fallback 頂點
    -- 舊制只吃 TURN_HARD_MS 50 → 50.8 km/h 直衝路口牆（session-020 t=7）。RaceCar 同路口圓角成功走弧段。
    local f350 = { valid = true, geometryValid = true, halfW = 0.9, halfL = 2.9, rMin = 4.32,
        wheelbase = 3.79, delta0Safe = 0.72, deltaVSafe = 0.24, maxSpeed = 100 }
    local race = { valid = true, geometryValid = true, halfW = 0.66, halfL = 1.62, rMin = 2.26,
        wheelbase = 1.98, delta0Safe = 0.72, deltaVSafe = 0.24, maxSpeed = 120 }
    local function build(vp, w)
        local route = { pts = { 0, 0, 60, 0, 60, 60, 60, 120 }, segSurface = { "paved", "paved", "paved" },
            segWidth = { w, w, w } }
        local p = F.begin(route, 70, 4, vp)
        while not F.stepBuild(p, 4096) do end
        local minV, minI = 99, 0
        for i = 1, p.n - 1 do if p.curveV[i] < minV then minV, minI = p.curveV[i], i end end
        return p, minV, minI
    end
    local pf, vf, vi = build(f350, 4)
    checkEq(pf.filletFallbackN, 1, "F350 4m 路 90°：圓角塞不進 band → fallback 頂點")
    checkEq(pf.segKind[vi], MDADDynamics.SEG_FALLBACK, "最低速在 fallback 頂點段")
    checkNear(vf, math.sqrt(9.0 * 4.32), 1e-9, "fallback 頂點速度＝sqrt(LAT 9 × rMin 4.32)＝22.4 km/h（舊制 50）")
    local pr, vr = build(race, 4)
    checkEq(pr.filletN, 1, "RaceCar 同路口圓角成功")
    checkTrue(vr > math.sqrt(9.0 * 2.26), "圓角成功時走弧段 κ（高於 sqrt(aLat·rMin)）")
    local pw, vw = build(f350, 8)
    checkEq(pw.filletN, 1, "8m 路：F350 圓角成功")
    checkTrue(vw * KMH > 30, "8m 路弧段 R≈8.9 → 32 km/h，不受 fallback 規則影響")
end

scenario("1209d：超寬車（> OVERSIZE_W_M）的 fallback 頂點壓到 MIN_SPEED，3.5 m 以內的車不變")
do
    -- 卡 #233：RKC Abrams（halfW 1.86、rMin 5.22）8 m 路右轉進 5 m 路，圓角塞不進 band → fallback 頂點；
    -- 舊規則 sqrt(aLat·rMin) 讓 8 m 長車 22–26 km/h 進角橫滑撞轉角物。
    local function vp(halfW)
        return { valid = true, geometryValid = true, halfW = halfW, halfL = 4.0, rMin = 5.22,
            wheelbase = 4.575, delta0Safe = 0.72, deltaVSafe = 0.48, maxSpeed = 55 }
    end
    local function build(halfW)
        local route = { pts = { 0, 0, 60, 0, 60, 60 }, segSurface = { "paved", "paved" }, segWidth = { 8, 5 } }
        local p = F.begin(route, 70, 4, vp(halfW))
        while not F.stepBuild(p, 4096) do end
        local minV, minI = 99, 0
        for i = 1, p.n - 1 do if p.curveV[i] < minV then minV, minI = p.curveV[i], i end end
        return p, minV, minI
    end
    local tank, vt, it = build(1.86)
    checkEq(tank.filletFallbackN, 1, "Abrams 8→5 m 路 90°：fallback 頂點")
    checkEq(tank.segKind[it], MDADDynamics.SEG_FALLBACK, "最低速在 fallback 頂點段")
    checkTrue(tank.oversize == true, "3.72 m 車寬標 oversize")
    checkNear(vt * KMH, 12, 1e-9, "超寬車 fallback 頂點＝MIN_SPEED 12 km/h")
    local edge, ve, ie = build(1.75)
    checkEq(edge.filletFallbackN, 1, "3.5 m 車寬同路口也是 fallback 頂點")
    checkTrue(edge.oversize == nil, "剛好 3.5 m 不算超寬")
    checkEq(edge.segKind[ie], MDADDynamics.SEG_FALLBACK, "3.5 m：最低速在 fallback 頂點段")
    checkNear(ve, math.sqrt(9.0 * 5.22), 1e-9, "3.5 m 車寬照舊 sqrt(aLat·rMin)")
    -- 1209e：實機 1209d 頂點已 12、放行點的前看帽仍 sqrt(look·rMin)≈22 km/h，3/3 輪照撞。超寬車在放行點前
    -- OVERSIZE_HOLD_M 就要到 MIN_SPEED；3.5 m 車同一點照舊（不受影響）。
    local relK = 5.22 - F.KINK_PIVOT_WB * 4.575
    local function targetAt(p, x)
        local st = F.newState()
        F.setRuntimeLimits(st, 3, 6, 9, 3)
        local qi = 1
        while qi < p.n - 1 and p.s[qi + 1] < x do qi = qi + 1 end
        st.idx = qi
        local _, tgt = F.control(p, st, x, 0, 0, 25, DT)
        return tgt, st.profileWhy
    end
    local xHold = 60 - relK - F.OVERSIZE_HOLD_M
    local tTank, why = targetAt(tank, xHold)
    checkNear(tTank, 12, 1e-6, "超寬車放行點前 OVERSIZE_HOLD_M：目標已是 MIN_SPEED（" .. tostring(why) .. "）")
    local tEdge = targetAt(edge, xHold)
    checkTrue(tEdge > 18, string.format("3.5 m 車同一點照舊 sqrt(look·rMin) 包絡（%.1f km/h）", tEdge))
    local tFar = targetAt(tank, 60 - relK - F.OVERSIZE_HOLD_M - 10)
    checkTrue(tFar > 20, string.format("超寬車再往前 10 m 照常收油、不提早爬（%.1f km/h）", tFar))
end

scenario("1226g：特長車（90° 要的起彎距離超過 6 m）急折先慢下來、提早起彎、一路打滿；其他車與其他折角照舊")
do
    -- issue #16：ANCHOR 10×3 m（軸距 7.55、rMin 8.61）8 m 路轉進 5 m 路，9950X3D 改前每趟撞彎外側。(4) 的車位取自
    -- 只做「慢＋提早起彎」那版的遙測（t1/session-001，撞前 1.0 秒），當時誤差只有 26°、方向盤鬆回去。
    -- 違規證明：不壓速＝(2) 紅；放行距照舊夾 6 m＝(3) 紅；拿掉打滿＝(4) 紅；門檻改成一律套用＝(5) 紅；拿掉折角上下限＝(6)(7) 紅；
    -- 後面的折點照看＝(8) 紅；只認緊接的頂點＝(9) 紅；不留容差＝(10) 紅；起步也套＝(11) 紅；不看承諾線＝(12) 紅；不看入彎臂長度＝(13)(17) 紅；不看沒轉完的彎＝(18) 紅；彎口起步也打滿、3 m 內還先往前＝(20) 紅。
    local function build(wb, dx, dy, w, cap)
        local route = { pts = { 0, 0, 60, 0, 60 + dx, dy }, segSurface = { "paved", "paved" }, segWidth = { w or 8, 5 } }
        local p = F.begin(route, cap or 70, 4, { valid = true, geometryValid = true, halfW = 1.5, halfL = 5, rMin = wb * 1.1401626,
            wheelbase = wb, delta0Safe = 0.72, deltaVSafe = 0.152, maxSpeed = 70 })
        while not F.stepBuild(p, 4096) do end
        p.lookScale = 1.5 -- ANCHOR 實車值（VehicleProfile）
        local v = 99
        for i = 1, p.n - 1 do v = math.min(v, p.curveV[i]) end
        return p, v * KMH
    end
    local function at(p, x, y, deg, kmh, prev) -- prev＝上一幀已在瞄的出彎方向（從 8.6 m 一路轉過來）
        local st = F.newState()
        st.kinkLongPrev = prev
        F.setRuntimeLimits(st, 3, 6, 9, 3)
        local _, tgt, _, _, err = F.control(p, st, x, y, math.rad(deg), kmh, DT)
        return tgt, math.deg(err), st
    end
    local p, v = build(7.55, 0, 60)
    checkEq(p.filletFallbackN, 1, "ANCHOR 8→5 m 路 90°：fallback 頂點")
    checkTrue(p.oversize == nil, "3 m 寬不是超寬車，走的是特長車那條")
    checkNear(p.longTurnR, 7.8875, 1e-9, "(1) ESC 的轉彎半徑＝6 m＋支點")
    checkNear(v, 12, 1e-9, "(2) 頂點 12 km/h")
    checkNear((at(p, 60 - p.rMin - 2, 0, 0, 25)), 12, 1e-6, "(2) 放行點前 2 m 就到 12 km/h")
    local _, before = at(p, 60 - p.rMin - 0.2, 0, 0, 12)
    local _, after = at(p, 60 - p.rMin + 0.2, 0, 0, 12)
    checkTrue(math.abs(before) < 1 and after > 85, string.format("(3) 離折點 8.6 m 起彎（前 %.1f°、後 %.1f°）", before, after))
    local _, mid, st = at(p, 55.7, 2.5, 18, 11, math.pi / 2)
    checkTrue(math.abs(mid - 72) < 1 and st.kinkTurnR == p.longTurnR,
        string.format("(4) 轉到一半仍瞄出彎方向、方向盤打滿（誤差 %.1f°）", mid))
    -- 交接圓跟放行距同一個半徑：離折點 7.4 m、車頭已轉 75° 就換到出彎臂（夾 6 m 會多釘在入彎臂上一段）
    local _, _, so = at(p, 52, 0, 0, 11) -- 同一顆 state 跨過放行→交接：第一幀的重新定位不走交接
    F.control(p, so, 54.5, 5, math.rad(75), 11, DT)
    checkTrue(so.idx == 2 and so.kinkLongH == nil, "(4) 離折點 7.4 m、轉過 75° 就交接到出彎臂，打滿跟著結束")
    -- 低速檔的前看距離很短，提早結束的界線也要跟著放大
    checkNear((at(build(7.55, 0, 60, nil, 13), 60 - 10.5, 0, 0, 13)), 12, 1e-6, "(2) 13 km/h 檔：放行點前 1.9 m 也已壓到 12")
    local q, vq = build(6.7, 0, 60)
    local _, eq = at(q, 60 - 6.2, 0, 0, 12)
    checkTrue(q.longTurnR == nil and vq > 25 and math.abs(eq) < 1,
        string.format("(5) 軸距 6.7 m（要 5.96 m）照舊：%.1f km/h、離折點 6.2 m 還沒起彎（%.1f°）", vq, eq))
    -- 5→5 m 路：圓角塞不進去才是 fallback 折點；照舊規則 50° 離折點 2.1 m 才起彎
    local soft, vs = build(7.55, 60 * math.cos(math.rad(50)), 60 * math.sin(math.rad(50)), 5)
    local _, es = at(soft, 60 - 3, 0, 0, 12)
    checkTrue(soft.filletFallbackN == 1 and vs > 25 and math.abs(es) < 1,
        string.format("(6) 50° 折點照舊：%.1f km/h、離折點 3 m 還沒起彎（%.1f°）", vs, es))
    local mild = build(7.55, 60 * math.cos(math.rad(80)), 60 * math.sin(math.rad(80)))
    local t80 = at(mild, 60 - 7.5, 0, 0, 25)
    local _, e80 = at(mild, 60 - 5.6, 0, 0, 12)
    checkTrue(mild.filletFallbackN == 1 and t80 > 15 and math.abs(e80) < 1,
        string.format("(6) 80°（原放行距 5.3 m，沒被截短）照舊：離折點 5.6 m 還沒起彎（%.1f°）、7.5 m 處目標 %.1f km/h", e80, t80))
    local hair = build(7.55, 60 * math.cos(math.rad(100)), 60 * math.sin(math.rad(100)))
    local _, eh = at(hair, 60 - 7, 0, 0, 12)
    checkTrue(math.abs(eh) < 1, string.format("(7) 100° 照舊夾 6 m：離折點 7 m 還沒起彎（%.1f°）", eh))
    local _, _, sh = at(hair, 60 - 5.5, 0, 0, 12)
    checkTrue(sh.kinkExitS ~= nil and sh.kinkLongH == nil and sh.kinkTurnR == nil, "(7) 100° 放行後也不打滿、不帶轉彎半徑")
    local vh = at(hair, 60 - 7, 0, 0, 25)
    hair.longTurnR = nil
    local vh0 = at(hair, 60 - 7, 0, 0, 25)
    checkTrue(vh == vh0 and vh > 15, string.format("(7) 100° 的前看車速也照舊（%.1f／%.1f km/h）", vh, vh0))

    -- 以下是審查（gpt-6.3-astra）推出的反例，1226g 初版都錯：
    local function path(pts, ws, fold, x, y, deg, kmh, prev)
        local srf = {}
        for i = 1, #ws do srf[i] = "paved" end
        local r = F.begin({ pts = pts, segSurface = srf, segWidth = ws }, 70, 4, { valid = true, geometryValid = true,
            halfW = 1.5, halfL = 5, rMin = 8.608, wheelbase = 7.55, delta0Safe = 0.72, deltaVSafe = 0.152, maxSpeed = 70 })
        while not F.stepBuild(r, 4096) do end
        r.lookScale = 1.5
        local s1 = F.newState()
        F.setRuntimeLimits(s1, 3, 6, 9, 3)
        s1.foldTangent, s1.kinkLongPrev = fold, prev
        local _, _, _, _, e = F.control(r, s1, x, y, math.rad(deg), kmh, DT)
        return math.deg(e), r, s1
    end
    local eS = path({ 0, 0, 60, 0, 60, 6, 120, 6 }, { 8, 5, 5 }, nil, 57.5, 2.3, 40, 11, math.pi / 2)
    checkTrue(math.abs(eS - 50) < 1, string.format("(8) S 彎：第一個彎轉完前不被第二個折點蓋掉（%.1f°，初版反打 −3°）", eS))
    local eH, _, sH = path({ 0, 0, 60, 0, 60, 3, 120, 3 }, { 8, 5, 5 }, nil, 57.5, 1.4, 40, 11, math.pi / 2)
    checkTrue(math.abs(eH - 50) < 1 and sH.kinkExitS == 60 and sH.kinkTurnR == p.longTurnR,
        string.format("(8) 中間只有 3 m：方向與轉彎半徑都還是第一個彎的（%.1f°、折點 %s）", eH, tostring(sH.kinkExitS)))
    local eC = path({ 0, 0, 58, 0, 60, 0, 60, 60 }, { 8, 8, 5 }, nil, 55.7, 2.5, 18, 11, math.pi / 2)
    checkTrue(math.abs(eC - 72) < 1, string.format("(9) 折點前 2 m 有共線點，照樣打滿（%.1f°，初版 26°）", eC))
    local hx, hy = math.cos(math.atan(-10, 40)), math.sin(math.atan(-10, 40))
    local eU, pU = path({ 0, 10, 40, 0, 50, 40 }, { 8, 5 }, nil, 40 - 8 * hx, -8 * hy, math.deg(math.atan(-10, 40)), 11)
    checkTrue(F.longKink(pU, F.newState(), 1, math.pi / 2 + 4e-16, 8) and eU > 85,
        string.format("(10) 斜向的直角（atan2 相減多一個末位）照樣套（%.1f°）", eU))
    checkFalse(F.longKink(pU, F.newState(), 1, math.rad(91), 8), "(10) 真的超過 90° 不套")
    local e0, _, s0 = path({ 0, 0, 60, 0, 60, 60 }, { 8, 5 }, false, 52, 0, 0, 0)
    checkTrue(math.abs(e0) < 30, string.format("(11) 起步先原地轉的階段不瞄出彎方向（%.1f°，初版 90° 會原地調頭）", e0))
    checkTrue(s0.kinkExitS == nil and s0.kinkTurnR == nil, "(11) 也不提早放行：只提早轉、不打滿就是實機 0/5 到站的那種半套")
    checkTrue(F.longKink(p, { idx = 1, ovN = 5, offL = 2, offA = 75 }, 1, math.pi / 2, 8), "(12) 側移還沒開始的承諾線：照套")
    checkFalse(F.longKink(p, { idx = 1, ovN = 5, offL = 2, offA = 50 }, 1, math.pi / 2, 8), "(12) 折點在側移裡：照承諾線、不套")
    -- 第二輪審查（gpt-6.3-astra、gemini-4-neon）的反例，1226h 都錯：
    local eM, pM, sM = path({ 24, 98, 60, 50, 65, 50, 65, 0 }, { 5, 5, 5 }, nil, 58.8, 51.6, -53.13, 11)
    checkTrue(pM.filletFallbackN == 2 and eM > 0 and sM.kinkLongH == nil,
        string.format("(13) 53° 彎後 5 m 接反向直角：還沒進第一個彎就不瞄第二個（%.1f°，1226h 反打 −37°）", eM))
    F.control(pM, sM, 62.5, 50.2, math.rad(-5), 11, DT)
    checkTrue(sM.idx == 2 and sM.kinkLongH == nil and pM.curveV[3] * KMH > 20,
        string.format("(13) 中間那段比起彎距離短：第二個彎整套照舊，頂點也不壓慢（%.1f km/h）", pM.curveV[3] * KMH))
    local e1, pS, s2 = path({ 0, 0, 60, 0, 60, 9, 120, 9 }, { 8, 5, 5 }, nil, 57.6, 2.3, 40, 11, math.pi / 2)
    local steer, _, _, _, e2 = F.control(pS, s2, 57.68, 2.365, math.rad(40), 11, DT)
    checkTrue(e1 > 49 and math.deg(e2) < -39 and s2.dFilt == 0 and math.abs(steer) < 3,
        string.format("(14) S 彎交接換瞄下一臂（%.0f°→%.0f°）：清 D，方向盤不暴衝（%.2f，1226h −5）", e1, math.deg(e2), steer))
    local e3, pD, s3 = path({ 0, 0, 60, 0, 60, 9, 120, 9 }, { 8, 5, 5 }, nil, 56.85, 3.1, 30, 11, math.pi / 2)
    local _, _, _, _, e4 = F.control(pD, s3, 56.94, 3.15, math.rad(30), 11, DT)
    checkTrue(e3 > 59 and math.deg(e4) < -29,
        string.format("(14) 換臂那一幀第二個折點直接跳進 6 m 內，照樣瞄（%.0f°→%.0f°，1226n +6°）", e3, math.deg(e4)))
    -- 停留線：Driver 的 sweepStay 從車位起就換道、setOffset 只要求蓋到 d
    local ox, oy = {}, {}
    local n, s0, okL, s9 = F.buildOffsetLine(p, 52, 60.5, 70.5, 76, 79, -0.5, 0, ox, oy, 0, -0.5, 70.5, nil, 0)
    local sT = F.newState()
    checkTrue(okL == "ok" and F.setOffset(sT, 60.5, 70.5, 76, 80, -0.5, ox, oy, n, s0, s9, 80, true), "(15) 停留線掛入")
    F.setRuntimeLimits(sT, 3, 6, 9, 3)
    sT.trackTangent = true
    local _, _, _, _, eT = F.control(p, sT, 52, 0, 0, 11, DT)
    checkTrue(sT.kinkLongH == nil and math.abs(math.deg(eT)) < 30,
        string.format("(15) 名義起點在折點後、其實已在換道的停留線：照線走（%.1f°，1226h 瞄 90°）", math.deg(eT)))
    -- 一般繞行的回線超過路線終點時，覆蓋一樣截在終點：不是停留線，照套
    local short = build(7.55, 0, 25)
    n, s0, okL, s9 = F.buildOffsetLine(short, 52, 60.5, 70.5, 76, 86, -0.5, 0, ox, oy, nil, nil, nil, 0)
    local sN = F.newState()
    checkTrue(okL == "ok" and F.setOffset(sN, 60.5, 70.5, 76, 86, -0.5, ox, oy, n, s0, s9, short.length, false), "(16) 終點前的一般繞行掛入")
    F.setRuntimeLimits(sN, 3, 6, 9, 3)
    sN.trackTangent = true
    F.control(short, sN, 52, 0, 0, 11, DT)
    checkNear(sN.kinkLongH, math.pi / 2, 1e-6, "(16) 終點前的一般繞行、折點在側移之前：照樣瞄出彎方向（1226i 退回舊規則）")
    -- 卡在彎裡後重新接線：車在路中央右邊 4.2 m，先一段橫向短段、再 90° 轉進路的方向（9950X3D j1/session-006 22.0 秒的車位）
    local eA, pA, sA = path({ 55.22, 48.52, 51, 48.52, 51, 37, 14.5, 37 }, { 8, 8, 8 }, nil, 55.22, 48.52, -130, 3)
    checkTrue(pA.filletFallbackN == 2 and eA < -20 and sA.kinkLongH == nil,
        string.format("(17) 4.2 m 接線段的 90°：往左回路中央（%.1f°，1226j 是 +40° 貼著邊直走、頂到圍籬 3/3）", eA))
    eA, pA, sA = path({ 55.22, 48.52, 51, 48.52, 51, 37, 14.5, 37 }, { 8, 8, 8 }, nil, 51, 45.2, -90, 11)
    checkTrue(sA.kinkLongH ~= nil and math.abs(eA) > 85, string.format("(17) 接著的 11.5 m 段夠長：下一個彎照套（%.1f°）", eA))
    -- 第四輪審查（gpt-6.3-astra）的反例：入彎臂夠長，但前一個彎還沒轉完，1226k 都錯
    local eJ, _, sJ = path({ 0, 70, 60, 50, 62, 50.5, 66, 50.5, 66, 0.5 }, { 5, 5, 5, 5 }, nil, 59.25, 50.25, math.deg(math.atan(-20, 60)), 11)
    checkTrue(sJ.kinkLongH == nil and eJ > 0, string.format("(18) 左右交替的短折（跟末段比都不到 20°）沒轉完：不瞄後面的直角（%.1f°，1226k −72°）", eJ))
    local e8, p8, s8 = path({ 0, 44, 60, 50, 51, 50, 51, 110 }, { 5, 5, 5 }, true, 59.5, 49.95, 5.71, 8)
    checkTrue(s8.rotating == true and math.abs(e8) > 150, string.format("(18) 反折前先調頭（%.0f°）", e8))
    local _, _, _, _, e9 = F.control(p8, s8, 59.57, 49.957, math.rad(5.71), 8, DT)
    checkTrue(s8.rotating == true and s8.kinkLongH == nil and math.abs(math.deg(e9)) > 150,
        string.format("(18) 調頭中放行距多 1.5 m：9 m 中臂後的直角不搶（%.0f°，1226k 84° 會被當成調頭完成）", math.deg(e9)))
    -- 最後確認（gpt-6.3-astra）：索引被寫壞時，交接要先補正再讀（1226l 這裡直接出錯）
    local function broken(i)
        local sB = { idx = i, kinkLongPrev = math.pi / 2 } -- 不用 newState：它第一幀先重新定位、不走交接
        F.setRuntimeLimits(sB, 3, 6, 9, 3)
        local steerB = F.control(p, sB, 59, 0, math.rad(80), 11, DT)
        return steerB, sB.idx
    end
    local st1, i1 = broken(1)
    local st0, i0 = broken(0)
    checkTrue(i1 == i0 and st1 == st0, "(19) 特長車在直角彎交接時索引是 0：結果和 1 一樣")
    -- 倒車後在折點前 4 m、車頭已轉 48° 起步（9950X3D l1/session-006 12.8 秒的車位；同位置改前 1225q 誤差 −2～−6°）
    local bend = { 57, 71, 51, 59, 51, 37, 14.5, 37 }
    local eR = path(bend, { 8, 8, 8 }, nil, 50.1, 41, -137.8, 1)
    checkTrue(math.abs(eR) < 15, string.format("(20) 離折點 4 m 才起步：先往前、不打滿（%.1f°，1226m −42° 切到彎內側的路牌 6/6）", eR))
    eR = path(bend, { 8, 8, 8 }, nil, 52.2, 39.8, -148, 1)
    checkTrue(eR < -25, string.format("(20) 離折點不到 3 m 才起步：直接打滿（%.1f°，1226n 往外打、2/2 頂到燈柱）", eR))
    local eT2, pR, sR = path(bend, { 8, 8, 8 }, nil, 51, 44.5, -90, 11)
    checkTrue(math.abs(eT2) > 85 and sR.kinkLongPrev ~= nil, "(20) 從 8.6 m 開進來的照樣打滿")
    local _, _, _, _, eC = F.control(pR, sR, 50.1, 41, math.rad(-137.8), 11, DT)
    checkTrue(math.abs(math.deg(eC)) > 40, string.format("(20) 已經在打滿就轉到底（%.1f°）", math.deg(eC)))
    F.resetControl(sR)
    F.setRuntimeLimits(sR, 3, 6, 9, 3)
    _, _, _, _, eC = F.control(pR, sR, 50.1, 41, math.rad(-137.8), 1, DT)
    checkTrue(math.abs(math.deg(eC)) < 15, string.format("(20) 倒車重設後重新判斷（%.1f°）", math.deg(eC)))
    -- 第六輪審查（gpt-6.3-astra）的反例：還差 5.8 m、索引留著 1，交接不能當成已在 3 m 內而跳過第一個彎
    -- 後兩組＝折點前還有 3 m 短樁（轉 5°；或共線、車已退到短樁後面而索引還在短樁上）
    for _, c in ipairs({
        { pts = { 0, 0, 60, 0, 60, 9, 0, 9 }, w = { 8, 5, 5 }, x = 54.25, y = 2, h = 75, i = 1 },
        { pts = { 0, 0, 57, 5, 60, 5, 60, 14, 0, 14 }, w = { 8, 8, 5, 5 }, x = 53.9, y = 7, h = 75, i = 1 },
        { pts = { 0, 0, 57, 0, 60, 0, 60, 9, 0, 9 }, w = { 8, 8, 5, 5 }, x = 54.25, y = 2, h = 95, i = 2 },
    }) do
        local _, pU = path(c.pts, c.w, true, 20, 0, 0, 11)
        local sU = { idx = c.i }
        F.setRuntimeLimits(sU, 3, 6, 9, 3)
        local _, _, _, _, eU = F.control(pU, sU, c.x, c.y, math.rad(c.h), 1, DT)
        checkTrue(sU.idx <= c.i and eU < 0, string.format("(20) 迴轉的第一個彎還沒過就起步：不先瞄第二個彎（%.0f°，1226q +105°）", math.deg(eU)))
    end
end

scenario("adaptive v4 fillet is C1/band-safe with aligned metadata and explicit fallback")
do
    local vp = {
        valid = true, geometryValid = true, halfW = 1, rMin = 3,
        wheelbase = 2.5, delta0Safe = 0.7, deltaVSafe = 0.25, maxSpeed = 120,
    }
    local sourcePts = { 0, 0, 30, 0, 30, 30 }
    local sourceCopy = {}
    for i = 1, #sourcePts do sourceCopy[i] = sourcePts[i] end
    local route = {
        pts = sourcePts,
        segSurface = { "paved", "gravel" },
        segWidth = { 12, 10 },
    }
    local p = F.begin(route, 120, 4, vp)
    checkTrue(p ~= nil, "profile builds for fillet route")
    while not F.stepBuild(p, 4096) do end
    checkEq(p.filletN, 1, "20-90° feasible corner becomes one fillet")
    checkEq(p.filletFallbackN, 0, "feasible fillet has no fallback")
    checkTrue(p.n > #sourcePts / 2, "arc samples expand the owned profile only")
    checkEq(#p.segSurface, p.n - 1, "fillet segSurface aligned")
    checkEq(#p.segWidth, p.n - 1, "fillet segWidth aligned")
    checkEq(#p.segKind, p.n - 1, "fillet kind aligned")
    checkEq(route.pts, sourcePts, "route.pts identity remains immutable")
    local sourceDrift = false
    for i = 1, #sourcePts do if sourcePts[i] ~= sourceCopy[i] then sourceDrift = true end end
    checkFalse(sourceDrift, "fillet never mutates source coordinates")

    local firstArc, maxK = nil, 0
    for i = 1, p.n - 1 do
        if (p.kappa[i] or 0) > maxK then maxK = p.kappa[i] end
        if p.segKind[i] == 1 then
            firstArc = firstArc or i
            local mx = (p.x[i] + p.x[i + 1]) * 0.5
            local my = (p.y[i] + p.y[i + 1]) * 0.5
            local d1 = MDADDynamics.distanceToSegmentSq(mx, my, 0, 0, 30, 0)
            local d2 = MDADDynamics.distanceToSegmentSq(mx, my, 30, 0, 30, 30)
            local b1, b2 = 12 / 2 - vp.halfW - 0.4, 10 / 2 - vp.halfW - 0.4
            checkTrue(d1 <= b1 * b1 + 1e-8 or d2 <= b2 * b2 + 1e-8,
                "arc segment remains in adjacent source road-band union #" .. i)
        end
    end
    checkTrue(firstArc ~= nil and firstArc > 1, "arc has a source-line predecessor")
    checkTrue(maxK <= 1 / vp.rMin + 1e-3, "profile kappa <= 1/rMin")
    local lineState = F.newState()
    lineState.idx = 1
    F.setRuntimeLimits(lineState, 3, 6, 3.5, 0.6)
    F.control(p, lineState, (p.x[1] + p.x[2]) * 0.5,
        (p.y[1] + p.y[2]) * 0.5, p.segH[1], 10, DT)
    checkFalse(lineState.curveHardActive,
        "straight segment never arms the current-arc hard brake")
    checkNear(lineState.curveKappa, 0, 1e-12,
        "future arc curvature is not published as current hard curvature")
    local arcState = F.newState()
    arcState.idx = firstArc
    F.setRuntimeLimits(arcState, 3, 6, 3.5, 0.6)
    F.control(p, arcState, (p.x[firstArc] + p.x[firstArc + 1]) * 0.5,
        (p.y[firstArc] + p.y[firstArc + 1]) * 0.5,
        p.segH[firstArc], 10, DT)
    local highArcCap = arcState.curveCapKmh
    checkTrue(arcState.curveHardActive and arcState.curveKappa > 0,
        "current SEG_ARC arms the hard curvature envelope")
    -- 0906i：行駛線往彎內側偏 lt 時硬曲率帽＝κ/(1−lt·κ)（半徑 R−lt），外側不放寬。
    -- 用繞行承諾線驗（保持段沿路平移 offL）：commit／守護的繞行 κ 從此只量兩段過渡，
    -- 弧內側的保持段就靠這一道（review lane 抓到的反例）。違規證明：拿掉修正即紅。
    do
        local mx = (p.x[firstArc] + p.x[firstArc + 1]) * 0.5
        local my = (p.y[firstArc] + p.y[firstArc + 1]) * 0.5
        local hA = p.segH[firstArc]
        local sArc = (p.s[firstArc] + p.s[firstArc + 1]) * 0.5
        local a, b, c, d = sArc - 25, sArc - 18, sArc + 18, sArc + 25
        local function kappaOnLine(offL, latSafe)
            local ox, oy = {}, {}
            local n, s0, reason, s1 = F.buildOffsetLine(p, a - 2, a, b, c, d, offL, 0, ox, oy)
            checkEq(reason, "ok", "偏移 " .. offL .. " 的承諾線可建")
            local st = F.newState()
            st.idx = firstArc
            F.setRuntimeLimits(st, 3, 6, latSafe or 3.5, 0.6)
            checkTrue(F.setOffset(st, a, b, c, d, offL, ox, oy, n, s0, s1), "承諾線 setOffset")
            local _, _, _, _, _, _, _, ll = F.control(p, st,
                mx - math.sin(hA) * offL, my + math.cos(hA) * offL, hA, 10, DT)
            checkTrue(st.curveHardActive, "偏移 " .. offL .. "：車在弧段（硬帽啟用）")
            checkNear(ll, offL, 0.02, "偏移 " .. offL .. "：承諾線在投影點的橫向≈offL（實得 " .. tostring(ll) .. "）")
            return st.curveKappa, st.idx, ll, st.curveCapKmh
        end
        local kIn, iIn, llIn, capIn = kappaOnLine(1.5)   -- 東→南＝右轉（y 向南的世界 dθ>0），內側＝+lane
        local kOut, iOut = kappaOnLine(-1.5)
        local kC = math.max(p.kappa[iOut] or 0, p.kappa[iOut + 1] or 0)
        checkEq(iIn, iOut, "內外側投影到同一弧段")
        checkNear(kOut, kC, 1e-12, "外側偏移：硬曲率帽維持中心線 κ（不放寬）")
        checkNear(kIn, kC / (1 - llIn * kC), 1e-12,
            "內側偏移 1.5：κ/(1−lt·κ)、lt＝承諾線實際橫向（R " .. string.format("%.2f", 1 / kC)
            .. " → " .. string.format("%.2f", 1 / kIn) .. "）")
        checkTrue(kIn > kOut, "內側帽比外側嚴")
        -- 轉向可行性（curveSpeedCapKmh 的另一半，review lane）：硬帽＝min(橫向加速度帽, 轉向帽)，
        -- 轉向帽以修正後 κ 算、地板 12。這台車 δV 0.25 對 κ 0.083 不綁（帽＝橫向）；把剖面的轉向
        -- 參數改成 F350 級（δ0 .25／δV .05）＋橫向 30 讓轉向綁住，帽必須跟著轉向帽走。
        local D = MDADDynamics
        checkNear(capIn, 3.6 * math.sqrt(3.5 / kIn), 1e-9, "內側帽＝橫向加速度帽（轉向未綁）")
        local d0, dv = p.delta0Safe, p.deltaVSafe
        p.delta0Safe, p.deltaVSafe = 0.25, 0.05
        local steerCap = D.steeringSpeedCapKmh(kIn, p.wheelbase, 0.25, 0.05, p.vehicleMaxSpeed)
        checkTrue(steerCap > 12 and steerCap < 3.6 * math.sqrt(30 / kIn),
            "fixture：轉向帽 " .. string.format("%.1f", steerCap) .. " 介於地板與橫向帽（latSafe 30）之間")
        local _, _, _, capSteer = kappaOnLine(1.5, 30)
        checkNear(capSteer, steerCap, 1e-9, "轉向綁住：硬帽＝steeringSpeedCapKmh(修正後 κ)")
        local _, _, _, capOut = kappaOnLine(-1.5, 30)
        checkTrue(capOut > steerCap + 1, "外側偏移（中心線 κ）轉向帽較寬鬆（實得 " .. string.format("%.1f", capOut) .. "）")
        p.delta0Safe, p.deltaVSafe = 0.2, 0.05 -- δ0 < 需求角 0.205 → 轉向帽 0 → 地板 12，不煞停在弧裡
        local _, _, _, capFloor = kappaOnLine(1.5, 30)
        checkNear(capFloor, 12, 1e-9, "轉向轉不出來（帽 0）：壓到曲率地板 12，不否決")
        p.delta0Safe, p.deltaVSafe = d0, dv
    end
    local retainedSegLat = p.segLat[firstArc]
    F.setRuntimeLimits(arcState, 3, 6, 0.2, 0.6)
    F.control(p, arcState, (p.x[firstArc] + p.x[firstArc + 1]) * 0.5,
        (p.y[firstArc] + p.y[firstArc + 1]) * 0.5,
        p.segH[firstArc], 10, DT)
    checkTrue(arcState.curveCapKmh < highArcCap,
        "runtime safeLat drop tightens the active arc before profile rebuild")
    -- 0907：即時弧帽與建表頂點帽同一下限 12（latSafe 0.2 對 κ 0.074 解析出 5.9 km/h；實機 T 字
    -- 路口 9.1 爬 20m 就是這條沒地板）。違規證明：拿掉 MIN_SPEED 夾即紅
    checkNear(arcState.curveCapKmh, 12, 1e-9,
        "即時弧帽不低於曲率地板 12（實得 " .. tostring(arcState.curveCapKmh) .. "）")
    checkEq(arcState.profileWhy, "arc", "1013a pw：當下弧段即時帽綁住＝arc")
    checkNear(p.segLat[firstArc], retainedSegLat, 1e-12,
        "immediate runtime tightening does not mutate the still-high profile")
    checkTrue(arcState.curveValid, "successful control explicitly publishes valid curve state")
    F.control(p, arcState, 0 / 0, 0, 0, 10, DT)
    checkFalse(arcState.curveValid, "invalid-coordinate return clears curve validity first")
    checkFalse(arcState.curveHardActive,
        "invalid-coordinate return cannot retain stale current-arc hard state")
    checkNear(arcState.curveKappa, 0, 1e-12, "invalid-coordinate return clears stale kappa")
    checkNear(arcState.curveCapKmh, 0, 1e-12, "invalid-coordinate return clears stale cap")
    local coastPts = { 0, 0, 10, 0, 20, 0, 30, 0, 40, 0, 50, 0, 60, 0, 60, 30 }
    local coastRoute = { pts = coastPts, segSurface = {}, segWidth = {} }
    for i = 1, #coastPts / 2 - 1 do
        coastRoute.segSurface[i], coastRoute.segWidth[i] = "paved", 12
    end
    local highCoastProfile = F.begin(coastRoute, 120, 4, vp)
    local lowCoastProfile = F.begin(coastRoute, 120, 4, vp)
    checkTrue(F.capSegmentLimits(lowCoastProfile, 3, 6, 3.5, 0.05),
        "lower learned coast limit is accepted before rebuild")
    while not F.stepBuild(highCoastProfile, 4096) do end
    while not F.stepBuild(lowCoastProfile, 4096) do end
    local coastArc = 1
    while coastArc < highCoastProfile.n - 1
            and highCoastProfile.segKind[coastArc] ~= MDADDynamics.SEG_ARC do
        coastArc = coastArc + 1
    end
    local coastLeadSegments = 0
    for i = 1, coastArc - 1 do
        if lowCoastProfile.coastV[i] < highCoastProfile.coastV[i] - 1e-9 then
            coastLeadSegments = coastLeadSegments + 1
        end
    end
    checkTrue(coastLeadSegments > 1,
        "safeCoast decline propagates earlier coast across multiple approach segments")
    local ix, iy = p.x[firstArc] - p.x[firstArc - 1], p.y[firstArc] - p.y[firstArc - 1]
    local ax, ay = p.x[firstArc + 1] - p.x[firstArc], p.y[firstArc + 1] - p.y[firstArc]
    local tangentCross = math.abs(ix * ay - iy * ax)
        / math.sqrt((ix * ix + iy * iy) * (ax * ax + ay * ay))
    checkTrue(tangentCross < 0.08, "line-to-arc tangent is C1 at <=1m sampling")

    local lx, ly, lseg = {}, {}, {}
    local lineEnd = p.length
    if lineEnd > 50 then lineEnd = 50 end
    local ln, ls0, lreason, lastIdx = F.buildLaneLine(p, 0, lineEnd, 1, lx, ly, 1, lseg)
    checkTrue(ln >= 2 and ls0 == 0 and lreason == "ok", "preallocated lane proof line builds")
    checkTrue(lastIdx >= 1 and lastIdx < p.n, "proof line reports verified segment index")
    -- 沿線取樣 ≤1m；段界的 lane 台階（clampLane 逐段夾）是既有設計（無 ramp），只扣掉它
    local spacingOk = true
    for i = 2, ln do
        local dx, dy = lx[i] - lx[i - 1], ly[i] - ly[i - 1]
        local dl = F.laneBiasAt(p, 1, lseg[i]) - F.laneBiasAt(p, 1, lseg[i - 1])
        if math.sqrt(dx * dx + dy * dy) > math.sqrt(1 + dl * dl) + 0.01 then spacingOk = false end
    end
    checkTrue(spacingOk, "lane proof line spacing <=1m")

    local narrow = F.begin({
        pts = { 0, 0, 30, 0, 30, 30 },
        segSurface = { "paved", "paved" }, segWidth = { 3, 3 },
    }, 120, 4, vp)
    while not F.stepBuild(narrow, 4096) do end
    checkEq(narrow.filletN, 0, "insufficient road-band preserves source corner")
    checkTrue(narrow.filletFallbackN >= 1, "insufficient road-band is explicit fallback")
    checkEq(narrow.n, 3, "fallback keeps original point count")
    local fallbackKind = false
    for i = 1, narrow.n - 1 do
        if narrow.segKind[i] == MDADDynamics.SEG_FALLBACK then fallbackKind = true end
    end
    checkTrue(fallbackKind, "Follower localizes raw fallback in per-segment kind")

    local capX, capY = {}, {}
    local capN, _, capReason = F.buildOffsetLine(
        buildRoute(straight(100, 5), MAXV), 0, 1, 10, F.OV_MAX, F.OV_MAX + 20, 2, 0, capX, capY)
    checkEq(capN, 0, "long dodge line never truncates to OV_MAX")
    checkEq(capReason, "capacity", "long dodge capacity rejection is named")

    local minP = F.begin(mkRoute(straight(6, 10)), 60, 2)
    minP.segBrake[3], minP.segLat[4], minP.segCoast[2] = 1.25, 0.75, 0.2
    while not F.stepBuild(minP, 4096) do end
    local minBrake, minLat, minCoast = F.minDynamics(minP, 5, 45, 1)
    checkNear(minBrake, 1.25, 1e-12, "future horizon takes minimum segment brake")
    checkNear(minLat, 0.75, 1e-12, "future horizon takes minimum segment lateral")
    local tinyPts = {}
    for i = 0, 4096 do
        tinyPts[#tinyPts + 1] = i * 0.01
        tinyPts[#tinyPts + 1] = 0
    end
    local tiny = F.begin(mkRoute(tinyPts), 60, 2)
    tiny.segBrake[2500], tiny.segLat[2600], tiny.segCoast[2700] = 0.7, 0.6, 0.1
    while not F.stepBuild(tiny, 4096) do end
    local rawS, sReads = tiny.s, 0
    tiny.s = setmetatable({}, {
        __index = function(_, k) sReads = sReads + 1; return rawS[k] end,
    })
    local tb, tl, tc = F.minDynamics(tiny, 20, 30, 2000)
    checkNear(tb, 0.7, 1e-12, "tiny-segment RMQ returns brake minimum")
    checkNear(tl, 0.6, 1e-12, "tiny-segment RMQ returns lateral minimum")
    checkNear(tc, 0.1, 1e-12, "tiny-segment RMQ returns coast minimum")
    checkTrue(sReads < 80, "tiny-segment query is O(log n), profile.s reads=" .. sReads)
    checkNear(minCoast, 0.2, 1e-12, "future horizon takes minimum segment coast")
    local tinyX, tinyY, tinySeg = {}, {}, {}
    sReads = 0
    local tinyN, _, tinyReason = F.buildLaneLine(
        tiny, 20, 30, 0, tinyX, tinyY, 2000, tinySeg)
    checkTrue(tinyN >= 2 and tinyReason == "ok",
        "tiny-segment proof line builds with bounded binary seeks")
    checkTrue(sReads < 200,
        "proof sampling is O(samples*log n), profile.s reads=" .. sReads)
    local highP = buildRoute(straight(11, 10), 60)
    local highState, lowState = F.newState(), F.newState()
    F.setRuntimeLimits(highState, 3, 6, 3.5, 0.6)
    F.setRuntimeLimits(lowState, 3, 0.2, 3.5, 0.05)
    local _, highTarget = F.control(highP, highState, 85, 0, 0, 30, DT)
    local _, lowTarget = F.control(highP, lowState, 85, 0, 0, 30, DT)
    checkTrue(lowTarget < highTarget,
        "runtime safeBrake/coast drop tightens command while profile remains high")
    checkTrue(highP.segBrake[lowState.idx] > 0.2
            and highP.segCoast[lowState.idx] > 0.05,
        "safe drop regression leaves stored segment minima deliberately stale/high")

    local legacy = F.begin({
        pts = { 0, 0, 30, 0, 30, 30 },
        segSurface = { "paved", "paved" }, segWidth = { 12, 12 },
    }, 120, 3, vp)
    checkEq(legacy.filletN, 0, "v2/v3 never trusts similarly named widths for fillet")

    -- 容量退化保留近處弧與遠端目標；整條 band 證明仍成立。
    local hugeRoute = { pts = {}, segSurface = {}, segWidth = {} }
    local hugeN = MDADDynamics.FILLET_SOURCE_MAX + 1
    for i = 1, hugeN do
        hugeRoute.pts[i * 2 - 1] = i * 10
        hugeRoute.pts[i * 2] = (i % 2 == 0) and 10 or 0
        if i < hugeN then
            hugeRoute.segSurface[i], hugeRoute.segWidth[i] = "paved", 12
        end
    end
    local huge = F.begin(hugeRoute, 120, 4, vp)
    while not F.stepBuild(huge, 4096) do end
    checkTrue(huge.filletN > 0, "source 超限：近處仍建可行圓角")
    checkEq(huge.filletReason, "capacity", "source 超限：reason=capacity")
    checkTrue(huge.filletBandValid, "source 超限：band 證明仍有效")
    checkTrue(huge.filletFallbackN > 0, "source 超限：預算外折點保守退化")
    checkEq(huge.x[huge.n], hugeRoute.pts[#hugeRoute.pts - 1], "source 超限：遠端目標未截斷")

    local zigRoute = { pts = { 0, 0 }, segSurface = {}, segWidth = {} }
    for k = 1, 8 do
        local x, y = zigRoute.pts[#zigRoute.pts - 1], zigRoute.pts[#zigRoute.pts]
        if k % 2 == 1 then x = x + 40 else y = y + 40 end
        zigRoute.pts[#zigRoute.pts + 1], zigRoute.pts[#zigRoute.pts + 2] = x, y
    end
    zigRoute.pts[#zigRoute.pts + 1] = zigRoute.pts[#zigRoute.pts - 1] + 40
    zigRoute.pts[#zigRoute.pts + 1] = zigRoute.pts[#zigRoute.pts - 1]
    for i = 1, #zigRoute.pts / 2 - 1 do
        zigRoute.segSurface[i], zigRoute.segWidth[i] = "paved", 12
    end
    local savedOut = MDADDynamics.FILLET_OUTPUT_MAX
    MDADDynamics.FILLET_OUTPUT_MAX = 200
    local partial = F.begin(zigRoute, 120, 4, vp)
    MDADDynamics.FILLET_OUTPUT_MAX = savedOut
    while not F.stepBuild(partial, 4096) do end
    checkTrue(partial.filletN >= 3, "輸出超限：前段仍有弧")
    checkTrue(partial.filletFallbackN >= 3, "輸出超限：後段降 fallback")
    checkNil(partial.filletReason, "輸出超限：不是 capacity 失敗")
    checkTrue(partial.filletBandValid, "輸出超限：band 證明仍有效")
    checkTrue(partial.n <= 200, "輸出超限：profile 點數不超過上限")
end

-- 1108c 長路線圓角滑動窗（begin 的 window，Driver 的 Drive.filletSlide）：新剖面從錨點起建、s[1]＝錨點在舊剖面的弧長，
-- 重疊段座標與弧長逐位元相同（換窗只平移索引）。違規證明：geometryStep 的 s[1] 不吃 s0＝(win-s)／(win-same) 紅；
-- fitEndIdx 沒帶出＝(win-end) 紅。
scenario("1108c 滑動窗：begin 的 window——s[1]＝s0、窗尾索引、重疊段與舊剖面逐位元相同、不合法回 window")
do
    local vp = { valid = true, geometryValid = true, halfW = 1, rMin = 3,
        wheelbase = 2.5, delta0Safe = 0.7, deltaVSafe = 0.25, maxSpeed = 120 }
    -- 鋸齒路（同 test_dynamics 1108c）：2m 取樣、第 10、20…400 點折 30°、路寬 12，共 406 點
    local route = { pts = { 0, 0 }, segSurface = {}, segWidth = {} }
    local h, n = 15 * math.pi / 180, MDADDynamics.FILLET_SOURCE_MAX + 150
    for k = 1, n - 1 do
        if k % 10 == 0 then h = -h end
        route.pts[k * 2 + 1] = route.pts[k * 2 - 1] + 2 * math.cos(h)
        route.pts[k * 2 + 2] = route.pts[k * 2] + 2 * math.sin(h)
        route.segSurface[k], route.segWidth[k] = "paved", 12
    end
    local function idxOf(p, raw)  -- 照原樣輸出的 source 點在剖面裡的索引
        for i = 1, p.n do
            if p.x[i] == route.pts[raw * 2 - 1] and p.y[i] == route.pts[raw * 2] then return i end
        end
    end
    local old = F.begin(route, 120, 4, vp)
    while not F.stepBuild(old, 4096) do end
    checkEq(old.filletReason .. "/" .. old.fitFrom .. "/" .. old.s[1], "capacity/1/0", "(win) 不帶 window：舊制 capacity、fitFrom 1、s[1] 0")
    checkEq(old.fitEndIdx, idxOf(old, MDADDynamics.FILLET_SOURCE_MAX), "(win-end) fitEndIdx 指窗尾頂點（第 256 點）")
    local j = idxOf(old, 125)
    local new = F.begin(route, 120, 4, vp, nil, { from = 125, s0 = old.s[j] })
    while not F.stepBuild(new, 4096) do end
    checkEq(new.s[1], old.s[j], "(win-s) s[1]＝錨點在舊剖面的弧長")
    checkEq(new.fitFrom, 125, "(win) fitFrom＝窗首 source 索引")
    checkEq(new.segSourceA[1], 125, "(win) 剖面第一段的 source 段＝第 125 段（band 證明找得到路寬）")
    checkEq(new.fitEndIdx, idxOf(new, 125 + MDADDynamics.FILLET_SOURCE_MAX - 1), "(win-end) 窗尾＝第 380 點")
    checkEq(new.x[new.n] .. "," .. new.y[new.n], route.pts[n * 2 - 1] .. "," .. route.pts[n * 2], "(win) 終點不截斷")
    checkTrue(new.filletFallbackN == 3 and old.filletFallbackN == 15,
        "(win) 窗往前滑，舊窗外 15 個 fallback 角剩 3 個（" .. old.filletFallbackN .. "→" .. new.filletFallbackN .. "）")
    -- 從錨點到舊窗尾前最後一個角之前的直段中點（第 245 點）：座標與弧長逐位元相同
    local stop, diff = idxOf(old, 245), nil
    for m = 1, stop - j + 1 do
        local f = j + m - 1
        if new.x[m] ~= old.x[f] or new.y[m] ~= old.y[f] or new.s[m] ~= old.s[f] then diff = diff or m end
    end
    checkNil(diff, "(win-same) 重疊段座標與弧長逐位元相同")
    for _, w in ipairs({ { from = 0, s0 = 0 }, { from = n, s0 = 0 }, { from = 1.5, s0 = 0 }, { from = 125 },
            { from = 125, s0 = 0 / 0 }, "x" }) do
        local p, why = F.begin(route, 120, 4, vp, nil, w)
        checkEq(tostring(p) .. "/" .. tostring(why), "nil/window", "(win-bad) 不合法 window 回 nil, window")
    end
    local p2, why2 = F.begin(route, 120, 4, nil, nil, { from = 125, s0 = 10 })
    checkEq(tostring(p2) .. "/" .. tostring(why2), "nil/window", "(win-bad) 非 adaptive 剖面不收 window")
end

-- =====================================================================
-- 彎內側車道偏置餘裕（2026-09-02 s013：F350 右轉切進路口內側圍籬）
-- =====================================================================
scenario("車道偏置過路面餘裕：直段夾路寬、弧段內側夾圓角吃剩、外側保留、無路寬不夾")
do
    -- 玩家 s013 幾何：北行 w=6 → 東行 w=5 的 90.9° 右轉，F350（halfW 0.9、rMin 4.32）
    local vp = {
        valid = true, geometryValid = true, halfW = 0.9, rMin = 4.32,
        wheelbase = 3.79, delta0Safe = 0.72, deltaVSafe = 0.24, maxSpeed = 85,
    }
    local function corner(rightTurn)
        local ex = rightTurn and 108 or -108
        return {
            pts = { 0, 60, 0, 0, ex, 1.78 },  -- 出口向南偏 0.94°：折角 90.94°（玩家路線原樣）
            segSurface = { "paved", "paved" },
            segWidth = { 6, 5 },
        }
    end
    local p = F.begin(corner(true), 85, 4, vp)
    while not F.stepBuild(p, 4096) do end
    checkEq(p.filletN, 1, "90.9° 路口（量化噪音）建弧而非保留折點")
    checkEq(p.filletFallbackN, 0, "90.9° 路口無 fallback")
    checkTrue(p.laneRoomR ~= nil and #p.laneRoomR == p.n - 1, "laneRoom 表逐段對齊")
    local arcI, lastLine
    for i = 1, p.n - 1 do
        if p.segKind[i] == MDADDynamics.SEG_ARC then arcI = arcI or i else lastLine = i end
    end
    checkTrue(arcI ~= nil, "有弧段")
    local bandIn = 6 / 2 - vp.halfW - MDADDynamics.ROAD_EDGE_MARGIN   -- 1.7
    local bandOut = 5 / 2 - vp.halfW - MDADDynamics.ROAD_EDGE_MARGIN  -- 1.2
    checkNear(p.laneRoomR[1], bandIn, 1e-9, "直段右餘裕＝路寬半－halfW－邊界")
    checkNear(p.laneRoomL[1], bandIn, 1e-9, "直段左餘裕同值")
    checkNear(p.laneRoomR[lastLine], bandOut, 1e-9, "出口直段（w=5）餘裕 1.2")
    local r = p.filletRadius[arcI]
    checkTrue(r >= vp.rMin, "弧半徑不小於 rMin")
    local arcE = arcI
    while p.segKind[arcE + 1] == MDADDynamics.SEG_ARC do arcE = arcE + 1 end
    local theta = math.abs(p.segH[arcE + 1] - p.segH[arcI - 1])
    checkTrue(theta > math.rad(90.5) and theta < math.rad(91.5),
        "弧總轉角 ≈ 90.94°（實得 " .. tostring(math.deg(theta)) .. "）")
    local c = math.cos(theta * 0.5)
    local sag = r * (1 - c)
    checkTrue(p.laneRoomR[arcI] < 0.5 and p.laneRoomR[arcI] >= 0,
        "右轉弧段內側餘裕＝圓角吃剩（實得 " .. tostring(p.laneRoomR[arcI]) .. "）")
    -- 2026-09-04：再扣弦矢高（≤1m 弦 L²/8r）＋1cm——弧貼滿 band 時弦中點才不出帶
    local chordSag = MDADDynamics.FILLET_SAMPLE_MAX_M ^ 2 / (8 * r) + 0.01
    checkNear(sag + chordSag + p.laneRoomR[arcI] * c, bandIn, 1e-6,
        "弧心線矢高＋弦矢高＋內側偏置·cos(θ/2) 恰等於寬臂 band")
    checkNear(p.laneRoomL[arcI], bandOut, 1e-9, "右轉弧段外側餘裕＝兩臂較窄帶")
    -- 2026-09-06 session-055：常駐 lane 落點＝room − LANE_BIAS_KEEP（夾 0）；laneRoom 表仍是物理餘裕
    local keep = F.LANE_BIAS_KEEP
    checkTrue(keep > 0.5 and keep < 1, "LANE_BIAS_KEEP 在 0.5..1（實得 " .. tostring(keep) .. "）")
    checkNear(F.laneBiasAt(p, 1.5, 1), bandIn - keep, 1e-9, "w=6 直段 +1.5 夾到 1.7−keep")
    checkNear(F.laneBiasAt(p, 0.5, 1), 0.5, 1e-9, "w=6 直段 +0.5 在 keep 內不夾")
    checkNear(F.laneBiasAt(p, 1.5, lastLine), bandOut - keep, 1e-9, "w=5 直段 +1.5 夾到 1.2−keep")
    checkNear(F.laneBiasAt(p, 1.5, arcI), 0, 1e-9,
        "弧段 +1.5：內側餘裕 " .. tostring(p.laneRoomR[arcI]) .. " < keep → 夾到 0")
    checkNear(F.laneBiasAt(p, -1.0, arcI), -(bandOut - keep), 1e-9, "弧段外側 -1.0 夾到 −(1.2−keep)")
    checkNear(F.laneBiasAt(p, 1.5, nil), 1.5, 1e-9, "無段索引回原值")
    -- 1001b 會車貼路緣：keep 可覆寫（Driver 在為對向車側移時設 state.laneKeep＝TRAFFIC_EDGE_KEEP_M），
    -- 期望線（laneBiasAt）、control 前視點、證明線三者同一個值。違規證明：control 不讀 state.laneKeep 即紅。
    checkNear(F.laneBiasAt(p, 1.5, lastLine, nil, 0.1), bandOut - 0.1, 1e-9, "w=5 直段 +1.5、keep 0.1＝1.2−0.1")
    checkNear(F.laneBiasAt(p, 1.5, lastLine), bandOut - keep, 1e-9, "不傳 keep 仍是 LANE_BIAS_KEEP")
    do
        local sk = F.newState()
        F.setLaneBias(sk, 1.5)
        F.setRuntimeLimits(sk, 3, 6, 3.5, 0.6)
        local sL = p.s[lastLine] + 0.5 * (p.s[lastLine + 1] - p.s[lastLine])
        local hx = p.x[lastLine + 1] - p.x[lastLine]
        local hy = p.y[lastLine + 1] - p.y[lastLine]
        local hl = math.sqrt(hx * hx + hy * hy)
        local fx, fy = hx / hl, hy / hl
        local cx = p.x[lastLine] + fx * (sL - p.s[lastLine])
        local cy = p.y[lastLine] + fy * (sL - p.s[lastLine])
        local function errOf(state)
            -- 車就在中心線上、朝路線方向：前視點橫向越靠右，對它的航向誤差越大（同一前視距）
            state.idx = lastLine
            local _, _, _, _, err = F.control(p, state, cx, cy, math.atan2(fy, fx), 20, 1 / 30)
            return err
        end
        local e0 = errOf(sk)
        local sk2 = F.newState()
        F.setLaneBias(sk2, 1.5)
        F.setRuntimeLimits(sk2, 3, 6, 3.5, 0.6)
        sk2.laneKeep = 0.1
        local e1 = errOf(sk2)
        checkTrue(type(e0) == "number" and type(e1) == "number" and math.abs(e1) > math.abs(e0) + 0.03,
            string.format("control 認 state.laneKeep：貼路緣的前視點更靠右（誤差 %s → %s）", tostring(e0), tostring(e1)))
    end

    -- 同一張表驅動前視點：laneBias 1.5，前視點落在弧上時偏置不得超過餘裕
    local st = F.newState()
    F.setLaneBias(st, 1.5)
    st.idx = arcI
    F.setRuntimeLimits(st, 3, 6, 3.5, 0.6)
    local lineX, lineY = {}, {}
    local cnt = F.buildLaneLine(p, p.s[arcI], p.s[arcI] + 3, 1.5, lineX, lineY, arcI)
    checkTrue(cnt >= 2, "弧段 lane 線可建")
    local worst = 0
    for k = 1, cnt do
        local best = 1 / 0
        for i = arcI, p.n - 1 do
            local d = MDADDynamics.distanceToSegmentSq(lineX[k], lineY[k],
                p.x[i], p.y[i], p.x[i + 1], p.y[i + 1])
            if d < best then best = d end
        end
        best = math.sqrt(best)
        if best > worst then worst = best end
    end
    checkTrue(worst <= p.laneRoomR[arcI] + 0.05,
        "弧段 lane 線離弧心線 ≤ 內側餘裕（實得 " .. tostring(worst) .. "）")

    -- 鏡像左轉：內側換到左邊
    local q = F.begin(corner(false), 85, 4, vp)
    while not F.stepBuild(q, 4096) do end
    checkEq(q.filletN, 1, "左轉 90.9° 同樣建弧")
    local arcJ
    for i = 1, q.n - 1 do
        if q.segKind[i] == MDADDynamics.SEG_ARC then arcJ = arcJ or i end
    end
    checkNear(q.laneRoomR[arcJ], bandOut, 1e-9, "左轉弧段右（外側）餘裕＝較窄帶")
    checkTrue(q.laneRoomL[arcJ] < 0.5, "左轉弧段左（內側）餘裕＝圓角吃剩")
    checkNear(F.laneBiasAt(q, 1.5, arcJ), bandOut - keep, 1e-9, "左轉弧段 +1.5 夾到外側餘裕 1.2−keep")

    -- v3（無路寬）路線不建表、不夾
    local v3 = F.begin({ pts = { 0, 60, 0, 0, 108, 1.78 } }, 85, 3, vp)
    while not F.stepBuild(v3, 4096) do end
    checkTrue(v3.laneRoomR == nil, "v3 路線無 laneRoom 表")
    checkNear(F.laneBiasAt(v3, 1.5, 1), 1.5, 1e-9, "v3 路線偏置原值")

    -- 違規證明：120° 仍保留折點（FILLET_MAX_RAD 只放過量化噪音）
    local sharp = F.begin({
        pts = { 0, 0, 40, 0, 20, 34.64 },
        segSurface = { "paved", "paved" }, segWidth = { 20, 20 },
    }, 85, 4, { valid = true, geometryValid = true, halfW = 1, rMin = 2,
        wheelbase = 2.5, delta0Safe = 0.7, deltaVSafe = 0.25, maxSpeed = 120 })
    while not F.stepBuild(sharp, 4096) do end
    checkEq(sharp.filletN, 0, "120° 急折仍保留折點")
end

-- =====================================================================
-- 前視窗曲率收縮（2026-09-03 s015：弧建好了仍在弧前 10m 提前右打切內）
-- =====================================================================
scenario("前視窗內有急彎就縮前視：直路接近段不提前切內、前右角遠離路口內側圍籬")
do
    local vp = {
        valid = true, geometryValid = true, halfW = 0.9, rMin = 4.32,
        wheelbase = 3.79, delta0Safe = 0.72, deltaVSafe = 0.24, maxSpeed = 85,
    }
    local p = F.begin({
        pts = { 0, 60, 0, 0, 108, 1.78 },
        segSurface = { "paved", "paved" }, segWidth = { 6, 5 },
    }, 85, 4, vp)
    while not F.stepBuild(p, 4096) do end
    checkEq(p.filletFallbackN, 0, "fixture 的路口有弧")
    p.lookScale = 1.5  -- F350 的 lookScale（玩家 header）
    -- 自行車模型（同情境十）：轉向對應曲率；rMin 取 4.0
    local KAPPA_MAX = 1 / 4.0
    local st = F.newState()
    F.setLaneBias(st, 1.5)
    F.setRuntimeLimits(st, 3, 8, 9, 0.6)
    local x, y, h, spd = 1.5, 55, -math.pi / 2, 20
    local arcStartY = 4.9  -- 弧入口 tangent 點（r 4.83 × tan(45.5°)）
    local maxXApproach, minCorner, steps = -1e9, 1e9, 0
    while steps < 3000 do
        local steer, tspd, _, reached = F.control(p, st, x, y, h, spd, DT)
        if reached or x > 30 then break end
        spd = tspd
        local ms = spd / KMH
        h = h + ms * (steer / F.STEER_MAX) * KAPPA_MAX * DT
        x = x + math.cos(h) * ms * DT
        y = y + math.sin(h) * ms * DT
        steps = steps + 1
        if y > arcStartY and x > maxXApproach then maxXApproach = x end
        -- 前右角到路口內側圍籬角（實機 (10645.5,10072.5) 相對路口＝(4.5, 4.0)）
        local fx, fy = x + 2.9 * math.cos(h), y + 2.9 * math.sin(h)
        local cx, cy = fx - 0.9 * math.sin(h), fy + 0.9 * math.cos(h)
        local dc = math.sqrt((cx - 4.5) ^ 2 + (cy - 4.0) ^ 2)
        if dc < minCorner then minCorner = dc end
    end
    checkTrue(steps > 200 and x > 20, "模擬跑過路口（步數 " .. steps .. "）")
    checkTrue(maxXApproach <= 1.55,
        "直路接近段不提前切內：橫向 ≤ 車道 1.5（實得 " .. string.format("%.2f", maxXApproach) .. "）")
    checkTrue(minCorner >= 2.0,
        "前右角離路口內側圍籬角 ≥ 2m（實得 " .. string.format("%.2f", minCorner) .. "）")
end

scenario("貼縫切線追蹤（trackTangent）：誤差對承諾線切線而非前視點、閉環落後與出口切內較現制小")
do
    -- 2026-09-04 s006/s018/s021/s030：cap 5-10 的貼縫承諾，進入段 4-6m、側移 1.5-4m，
    -- pure pursuit 的前視點（≥6m）比進入段長：車頭一超過「到前視點的弦角」PID 就喊轉回，
    -- 與 cross-track 抵消，落後 0.25-1.3m 撞障礙。trackTangent＝誤差改對線在車前
    -- TANGENT_PREVIEW_M 的切線（Stanley 型），只在 ov 線覆蓋範圍內生效。
    local a, b, c, d, dl = 12, 18, 30, 36, -4
    local st = F.newState()
    checkTrue(exactOffset(st, a, b, c, d, dl), "承諾線建好")
    -- (1) 開環：車在 a 前 1m、車頭沿路——前視點看到 6m 外的側偏，切線 1.5m 處只是入口斜率
    local _, _, _, _, errPP = F.control(pLine, st, a - 1, 0, 0, 10, DT)
    st.trackTangent = true
    local _, _, _, _, errTan = F.control(pLine, st, a - 1, 0, 0, 10, DT)
    -- 前視點：7.2m 外、側偏 −4 → atan(4/7.2)≈−0.51
    checkNear(errPP, -math.atan(4 / 7.2), 0.05, "現制：誤差＝到前視點的弦角（實得 " .. string.format("%.3f", errPP) .. "）")
    checkTrue(errTan < 0 and errTan > errPP,
        "切線：誤差朝線的方向、比到前視點的弦角小（實得 " .. string.format("%.3f", errTan) .. "）")
    -- 線外（ov 範圍前）不生效：與現制同值
    st.trackTangent = false
    local _, _, _, _, e0 = F.control(pLine, st, 2, 0, 0, 10, DT)
    st.trackTangent = true
    local _, _, _, _, e1 = F.control(pLine, st, 2, 0, 0, 10, DT)
    checkNear(e1, e0, 1e-9, "ov 線範圍外照舊走前視點")
    -- (2) 閉環：自行車＋一階 yaw 延遲、Driver 同式 cross-track ×3；量進入段峰值／到 b 的落後／出口前切內
    local D = MDADDynamics
    local KPS, KMAX, TAU = 0.16, 1 / 2.92, 0.35 -- s018 實測 steer 0.44 → κ≈0.07
    local function laneAt(sx)
        if sx <= a then return 0 elseif sx >= b then return dl end
        local t = (sx - a) / (b - a); t = t * t * (3 - 2 * t); return dl * t
    end
    local function run(tangent, speed, gain)
        speed, gain = speed or 10, gain or D.CROSS_TRACK_DODGE_GAIN
        local s2 = F.newState()
        assert(exactOffset(s2, a, b, c, d, dl))
        s2.trackTangent = tangent
        local car = { x = 0, y = 0, h = 0, w = 0 }
        local prevLat, peak, atB, exitIn = nil, 0, nil, 0
        local steps = 0
        while car.x < d and steps < 5000 do
            steps = steps + 1
            local steer, _, _, _, _, _, _, lineLat = F.control(pLine, s2, car.x, car.y, car.h, speed, DT)
            local latDev = car.y - (lineLat or laneAt(car.x))
            local dLat = prevLat and (latDev - prevLat) / DT or nil
            prevLat = latDev
            local u = steer - D.crossTrackSteer(latDev, speed, dLat, gain,
                gain == 1 and 0.77 or D.CROSS_TRACK_DODGE_MAX)
            if u > F.STEER_MAX then u = F.STEER_MAX elseif u < -F.STEER_MAX then u = -F.STEER_MAX end
            local k = u * KPS
            if k > KMAX then k = KMAX elseif k < -KMAX then k = -KMAX end
            local v = speed / KMH
            car.w = car.w + (k * v - car.w) * (DT / TAU)
            car.h = car.h + car.w * DT
            car.x = car.x + math.cos(car.h) * v * DT
            car.y = car.y + math.sin(car.h) * v * DT
            local lag = math.abs(latDev)
            if car.x >= a and car.x <= b and lag > peak then peak = lag end
            if atB == nil and car.x >= b then atB = lag end
            if car.x >= c - 3 and car.x <= c and latDev * dl < 0 and lag > exitIn then exitIn = lag end
        end
        return peak, atB or 99, exitIn
    end
    -- (3) 第 8 回傳 lineLat＝ov 線在投影點的橫向：停留式線（returnLane 模式，換道從 s0 就開始）
    --     與 a..b smoothstep 的期望線不同——Driver 的 cross-track 要跟線本身
    do
        local s3 = F.newState()
        local ox, oy = {}, {}
        local n3, s03, why3, s13 = F.buildOffsetLine(pLine, 0, a, b, c, d, dl, 0, ox, oy, 0, dl, b)
        checkEq(why3, "ok", "停留式線建好")
        checkTrue(F.setOffset(s3, a, b, c, d, dl, ox, oy, n3, s03, s13), "停留式線 setOffset")
        local _, _, _, _, _, _, _, ll = F.control(pLine, s3, 9, 0, 0, 10, DT)
        local t2 = 9 / b; t2 = t2 * t2 * (3 - 2 * t2)
        checkNear(ll, dl * t2, 0.05, "lineLat：s=9（a 之前）已隨 s0→b 的換道走到 " .. string.format("%.2f", dl * t2))
        local _, _, _, _, _, _, _, ll2 = F.control(pLine, st, 9, 0, 0, 10, DT)
        checkNear(ll2, 0, 1e-6, "一般繞行線：a 之前 lineLat＝bias 0")
        local _, _, _, _, _, _, _, ll3 = F.control(pLine, st, c - 1, dl, 0, 10, DT)
        checkNear(ll3, dl, 0.02, "一般繞行線：並行段 lineLat＝offL")
        local s4 = F.newState()
        local _, _, _, _, _, _, _, ll4 = F.control(pLine, s4, 9, 0, 0, 10, DT)
        checkNil(ll4, "無承諾線：lineLat 為 nil")
    end
    -- (4) 路口內側偏的 ov 線在彎頂有折點：前視窗內路線轉角 >15° 交回前視點（誤差與不追切線同值）。
    --     左轉（數學 CCW）的內側＝+l；外側線改由沿線追蹤（ovOuterBend，見情境「外側承諾線繞髮夾」）。
    do
        local pC = buildRoute({ 0, 0, 30, 0, 30, 30, 30, 60 }, MAXV)
        local sc = F.newState()
        local ox, oy = {}, {}
        local nC, s0C, whyC, s1C = F.buildOffsetLine(pC, 0, 10, 20, 40, 48, 1.2, 0, ox, oy)
        checkEq(whyC, "ok", "轉角承諾線建好")
        checkTrue(F.setOffset(sc, 10, 20, 40, 48, 1.2, ox, oy, nC, s0C, s1C), "轉角線 setOffset")
        local _, _, _, _, ePP = F.control(pC, sc, 26, 0.6, 0, 10, DT)
        sc.trackTangent = true
        local _, _, _, _, eGate = F.control(pC, sc, 26, 0.6, 0, 10, DT)
        checkNear(eGate, ePP, 1e-9, "彎前 4m（前視窗含 90° 折點）：不追切線，誤差＝前視點")
        checkFalse(sc.tangentOn, "彎前 tangentOn=false")
        local _, _, _, _, eStr = F.control(pC, sc, 12, -0.3, 0, 10, DT)
        checkTrue(sc.tangentOn == true, "直段（彎在前視窗外）：追切線")
    end
    local pkA, bA, exA = run(false)
    local pkT, bT, exT = run(true)
    checkTrue(pkT < pkA * 0.75,
        string.format("進入段峰值落後較現制少 25%%+（%.2f → %.2f）", pkA, pkT))
    checkTrue(bT < bA * 0.75,
        string.format("到 b 的落後較現制少 25%%+（%.2f → %.2f）", bA, bT))
    checkTrue(exT < exA * 0.5 and exT < 0.25,
        string.format("出口前切內（前視點提前看到回線）較現制少一半且 <0.25（%.2f → %.2f）", exA, exT))
    checkTrue(pkT < 0.8 and bT < 0.6,
        string.format("6m 塞 4m 側移／10 km/h：峰值 <0.8、到 b <0.6（%.2f／%.2f）", pkT, bT))
    -- (5) 陡進入段（E2E dixie9160：13m 側移塞 11.5m、線斜 59°、7→10 km/h）：投影到線本身、沿線預視（1004e）。
    --     舊制以路線弧長同 s 點取切線，車一落後切線就攤平、提早回正，進入段尾端落在障礙側 0.52m＞承諾餘裕 0.35m；
    --     預視太短（線長 1.5）落後變小但進保持段甩到線外 0.54m。
    do
        local ox, oy = {}, {}
        local sa, sb = 2, 13.5
        local n5, s05, why5, s15 = F.buildOffsetLine(pLine, 0, sa, sb, sb + 5.8, sb + 63, -10, 3, ox, oy,
            nil, nil, nil, 3)
        checkEq(why5, "ok", "陡進入段承諾線建好")
        local s5 = F.newState()
        F.setLaneBias(s5, 3)
        checkTrue(F.setOffset(s5, sa, sb, sb + 5.8, sb + 63, -10, ox, oy, n5, s05, s15), "陡進入段 setOffset")
        s5.trackTangent = true
        local car, prevLat, lagMax, overMax = { x = 0, y = 3, h = 0, w = 0 }, nil, -99, 0
        local function lineY(sx)
            if sx <= sa then return 3 elseif sx >= sb then return -10 end
            local t = (sx - sa) / (sb - sa); t = t * t * (3 - 2 * t); return 3 - 13 * t
        end
        for _ = 1, 3000 do
            if car.x > sb + 5.8 then break end
            local speed = car.x < sb and 7 or 10
            local steer, _, _, _, _, _, latS, lineLat = F.control(pLine, s5, car.x, car.y, car.h, speed, DT)
            local latDev = latS - lineLat
            local dLat = prevLat and (latDev - prevLat) / DT or nil
            prevLat = latDev
            local u = steer - D.crossTrackSteer(latDev, speed, dLat, D.CROSS_TRACK_DODGE_GAIN, D.CROSS_TRACK_DODGE_MAX)
            if u > F.STEER_MAX then u = F.STEER_MAX elseif u < -F.STEER_MAX then u = -F.STEER_MAX end
            local k = u * KPS
            if k > KMAX then k = KMAX elseif k < -KMAX then k = -KMAX end
            local v = speed / KMH
            car.w = car.w + (k * v - car.w) * (DT / TAU)
            car.h = car.h + car.w * DT
            car.x = car.x + math.cos(car.h) * v * DT
            car.y = car.y + math.sin(car.h) * v * DT
            if car.x >= sb - 3 and car.x <= sb + 4 and car.y - lineY(car.x) > lagMax then lagMax = car.y - lineY(car.x) end
            if car.x >= sb and lineY(car.x) - car.y > overMax then overMax = lineY(car.x) - car.y end
        end
        checkTrue(lagMax < 0.25,
            string.format("陡進入段尾端落在障礙側 <0.25m（舊制 0.52；實得 %.2f）", lagMax))
        checkTrue(overMax < 0.45,
            string.format("陡進入段進保持段不甩出線外 0.45m 以上（預視線長 1.5 時 0.54；實得 %.2f）", overMax))
    end
    -- (6) 陡進入段落在弧上（1004f；E2E e1004e dixie9050w 改道線：R≈17 弧上原地承諾 3.3m 側移塞 3.8m，落後 1.3m）：
    --     弧上同樣投影到線本身、沿線預視。舊制（投影只在直路段）弧上取路線弧長同 s 點的切線，同 (5) 的正回授。
    --     垂距對承諾線折線本身量。違規證明：lineQ 閘只放直路段（arcK == nil）＝紅。
    do
        local VPa = { valid = true, geometryValid = true, halfW = 0.81, rMin = 3.03, wheelbase = 2.66,
            delta0Safe = 0.72, deltaVSafe = 0.24, maxSpeed = 120, lookScale = 1.0 }
        local R, ang = 17, math.pi / 2
        local w = 2 * (R * (1 - math.cos(ang / 2)) + VPa.halfW + 0.6)
        local pA = F.begin({ pts = { 0, 0, 120, 0, 120, 150 }, segSurface = { "paved", "paved" }, segWidth = { w, w } },
            120, 4, VPa)
        while not pA.ready do F.stepBuild(pA, 4096) end
        local arcA
        for i = 1, pA.n - 1 do if pA.segKind[i] == D.SEG_ARC then arcA = arcA or pA.s[i] end end
        checkTrue(arcA ~= nil, "弧上陡進入段：路線建出圓角")
        local sa = arcA + 4
        local sb = sa + 3.8
        local ox, oy = {}, {}
        local n6, s06, why6, s16 = F.buildOffsetLine(pA, 60, sa, sb, sb + 6, sb + 40, -3, 0.33, ox, oy,
            nil, nil, nil, 0.33)
        checkEq(why6, "ok", "弧上陡進入段承諾線建好")
        local s6 = F.newState()
        F.setLaneBias(s6, 0.33)
        checkTrue(F.setOffset(s6, sa, sb, sb + 6, sb + 40, -3, ox, oy, n6, s06, s16), "弧上陡進入段 setOffset")
        s6.trackTangent = true
        local function devTo(x, y) -- 車對承諾線折線的帶號垂距（右正）
            local best, dev = 1e30, 0
            for k = 1, s6.ovN - 1 do
                local ex, ey = s6.ovX[k + 1] - s6.ovX[k], s6.ovY[k + 1] - s6.ovY[k]
                local L2 = ex * ex + ey * ey
                if L2 > 1e-9 then
                    local rx, ry = x - s6.ovX[k], y - s6.ovY[k]
                    local t = (rx * ex + ry * ey) / L2
                    if t < 0 then t = 0 elseif t > 1 then t = 1 end
                    local dx, dy = rx - ex * t, ry - ey * t
                    if dx * dx + dy * dy < best then best, dev = dx * dx + dy * dy, (ex * ry - ey * rx) / math.sqrt(L2) end
                end
            end
            return dev
        end
        local car, prevLat, lagMax, overMax = { x = 60, y = 0.33, h = 0, w = 0 }, nil, -99, 0
        local kMax = 1 / VPa.rMin
        for _ = 1, 3000 do
            local steer, _, rem, _, _, _, latS, lineLat = F.control(pA, s6, car.x, car.y, car.h, 10, DT)
            local sNow = pA.length - rem
            if sNow > sb + 6 then break end
            local latDev = latS - lineLat
            local dLat = prevLat and (latDev - prevLat) / DT or nil
            prevLat = latDev
            local u = steer - D.crossTrackSteer(latDev, 10, dLat, D.CROSS_TRACK_DODGE_GAIN, D.CROSS_TRACK_DODGE_MAX)
            if u > F.STEER_MAX then u = F.STEER_MAX elseif u < -F.STEER_MAX then u = -F.STEER_MAX end
            s6.appliedSteer = u
            local k = u * 0.16
            if k > kMax then k = kMax elseif k < -kMax then k = -kMax end
            local v = 10 / KMH
            car.w = car.w + (k * v - car.w) * (DT / 0.35)
            car.h = car.h + car.w * DT
            car.x = car.x + math.cos(car.h) * v * DT
            car.y = car.y + math.sin(car.h) * v * DT
            local lag = devTo(car.x, car.y) -- 起點在 +0.33、線往 −3 走：障礙側＝正
            if sNow >= sb - 3 and sNow <= sb + 4 and lag > lagMax then lagMax = lag end
            if sNow >= sb and -lag > overMax then overMax = -lag end
        end
        checkTrue(lagMax < 0.65,
            string.format("弧上陡進入段尾端落在障礙側 <0.65m（只在直路段投影時 0.90；實得 %.2f）", lagMax))
        checkTrue(overMax < 0.45,
            string.format("弧上陡進入段進保持段不甩出線外 0.45m 以上（實得 %.2f）", overMax))
    end
    -- 長前視已超出線尾，但切線預視點仍在保持段：不能提前朝常駐線轉回。
    local oldLook = pLine.lookScale
    pLine.lookScale = 1.5
    local tailState = F.newState()
    assert(exactOffset(tailState, a, b, c, d, dl))
    tailState.trackTangent = true
    local _, _, _, _, tailErr = F.control(pLine, tailState, c - 3, dl, 0, 20, DT)
    checkNear(tailErr, 0, 1e-9, "長前視超出線尾，車仍沿保持段切線直行")
    -- 0909a 救護車旁：普通繞行沒開切線，長車在縫口落後1.46m；不靠加大位置環。
    a, b, c, d, dl = 1, 14.55, 26.55, 32.55, -3.16
    KPS, KMAX = 0.10, 1 / 4.3212
    local _, normalB, normalExit = run(false, 20, 1)
    local _, tangentB, tangentExit = run(true, 20, 1)
    checkTrue(tangentB < 0.5 and tangentB < normalB * 0.6,
        string.format("普通長車換道到縫口落後低於0.5m（%.2f→%.2f）", normalB, tangentB))
    checkTrue(tangentExit < 0.2 and tangentExit < normalExit * 0.5,
        string.format("普通長車不提前切回障礙側（%.2f→%.2f）", normalExit, tangentExit))
    pLine.lookScale = oldLook
end

-- =====================================================================
-- 情境二十四：行車風格（0906c）——省略＝brisk 逐位元不變；comfort 全線 ≤ brisk；
-- 90° 彎頂＝sqrt(2.5/κ)、≥55° 折點帽 30 km/h、彎前 coast 0.45 包絡、計畫制動 3.0
-- =====================================================================
scenario("行車風格：brisk 省略等價、comfort 全線不快於 brisk、彎頂／折點／滑行／制動各自換檔")
do
    local function buildStyle(pts, style)
        local p = F.begin(mkRoute(pts), MAXV, nil, nil, style)
        while not p.ready do F.stepBuild(p, 4096) end
        return p
    end
    local corner = { 0, 0, 8, 0, 16, 0, 24, 0, 24, 8, 24, 16, 24, 24 }
    local pB0 = buildStyle(corner, nil)
    local pB1 = buildStyle(corner, F.STYLES.brisk)
    local pC = buildStyle(corner, F.STYLES.comfort)
    local same = true
    for i = 1, pB0.n do
        if pB0.v[i] ~= pB1.v[i] or pB0.curveV[i] ~= pB1.curveV[i] then same = false end
    end
    checkTrue(same, "style 省略＝STYLES.brisk 逐位元相同")
    checkEq(pB0.styleName, "brisk", "省略時 styleName=brisk")
    checkEq(pC.styleName, "comfort", "comfort profile 記 styleName")
    local notFaster = true
    for i = 1, pC.n do
        if pC.v[i] > pB1.v[i] + 1e-9 then notFaster = false end
    end
    checkTrue(notFaster, "comfort 每一點目標速度 ≤ brisk")
    local k90 = 2 * 64 / (8 * 8 * math.sqrt(8 * 8 + 8 * 8))
    -- 直角彎頂＝min(三點外接圓 sqrt(lat/κ), 前視弦幾何式)（0907f）：comfort 6.0 外接圓 5.83 < 幾何式 6.04；
    -- brisk 9：外接圓 7.135 < 幾何式 7.71
    local latC, coastC = F.STYLES.comfort.lat, F.STYLES.comfort.coast + F.STYLES.comfort.coastAssist
    local inv2s90 = 1 / (2 * math.sin(math.rad(45)))
    local bC, cC = latC * 0.432 * inv2s90, latC * 6 * inv2s90
    checkNear(pC.v[4], math.min((bC + math.sqrt(bC * bC + 4 * cC)) * 0.5, math.sqrt(latC / k90)), 1e-9,
        "comfort 直角彎頂＝外接圓與前視弦幾何較低者")
    checkNear(pB1.v[4], math.sqrt(9.0 / k90), 1e-9, "brisk 直角彎頂仍＝sqrt(9/κ)（幾何式 7.71 較高不綁）")
    checkTrue(pC.v[4] < pB1.v[4], "comfort 彎頂仍低於 brisk")
    checkNear(pC.v[3], math.sqrt(pC.v[4] * pC.v[4] + 2 * coastC * 8), 1e-9, "comfort 彎前用風格滑行＋輔助包絡")
    checkTrue(pC.v[3] > math.sqrt(pC.v[4] * pC.v[4] + 2 * F.STYLES.comfort.coast * 8) + 0.1,
        "comfort 彎前晚收油：比純斷油滑行包絡快（1001i 起舒適檔也加中線減速輔助）")
    -- 1002l／t：終點段用斷油＋STOP_ASSIST，合計不超過車輛煞車（segStopBrake，不套風格）×STOP_BRAKE_RATIO：兩檔一樣；
    -- 制動包絡不比它更早綁（舊制舒適計畫制動 3.0、停點在終點：70 km/h 從 63m 外就開始減；1002l 舒適上限 3.0×1.5＝4.5）
    local stopC = math.min(F.STYLES.comfort.coast + F.STOP_ASSIST, pC.segStopBrake[5] * F.STOP_BRAKE_RATIO)
    checkTrue(stopC > F.STYLES.comfort.brake * F.STOP_BRAKE_RATIO + 1,
        "comfort 終點包絡不再卡在計畫制動×1.5（" .. stopC .. "）")
    checkNear(pC.v[6], math.sqrt(2 * stopC * (8 - F.COAST_STOP_M)), 1e-9,
        "comfort 終點前 8m＝終點包絡（車輛煞車×1.5 為上限）")
    checkNear(pB1.v[6], math.sqrt(2 * (F.STYLES.brisk.coast + F.STOP_ASSIST) * (8 - F.COAST_STOP_M)), 1e-9,
        "brisk 終點前 8m＝斷油 3.0＋終點輔助包絡量到停點")
    checkTrue(maxDecelDemand(pC) <= math.max(stopC, coastC) + 1e-6, "comfort 全線減速需求 ≤ 終點包絡與彎前包絡")
    -- 60° 折點（≥ comfort turnHard 50°、≥ brisk turnHard 55°）：兩檔各自的折點帽
    local sharp = { 0, 0, 20, 0, 40, 0, 60, 0, 60 + 20 * math.cos(math.rad(60)), 20 * math.sin(math.rad(60)),
        60 + 40 * math.cos(math.rad(60)), 40 * math.sin(math.rad(60)), 60 + 60 * math.cos(math.rad(60)), 60 * math.sin(math.rad(60)) }
    local pSB = buildStyle(sharp, F.STYLES.brisk)
    local pSC = buildStyle(sharp, F.STYLES.comfort)
    checkTrue(pSB.curveV[4] * KMH <= 50 + 1e-9 and pSB.curveV[4] * KMH > 30 + 1e-9,
        string.format("brisk 60° 折點：幾何式 34.4 在角度帽 50 之下（實得 %.1f）", pSB.curveV[4] * KMH))
    checkTrue(pSC.curveV[4] * KMH <= 30 + 1e-9,
        string.format("comfort 60° 折點帽 30 km/h（實得 %.1f）", pSC.curveV[4] * KMH))
    -- 終點停車包絡（2026-09-24 使用者「到終點前不要過早減速」）：configureFollower 把車輛真實
    -- 斷油能力填進 segStopCoast（不套風格天花板）。從終點倒推、還沒被彎道接手的段用它，
    -- 彎前收油仍是風格的滑行值；control 段內插值用同一個 coastRate。
    for i = 1, pC.n - 1 do pC.segStopCoast[i] = 2.5 end
    F.invalidateDynamics(pC)
    while not pC.ready do F.stepBuild(pC, 4096) end
    checkNear(pC.v[6], math.sqrt(2 * math.min(2.5 + F.STOP_ASSIST, pC.segStopBrake[5] * F.STOP_BRAKE_RATIO)
        * (8 - F.COAST_STOP_M)), 1e-9,
        "comfort 終點前 8m＝車輛斷油 2.5 起算的終點包絡（不再用舒適 0.45 提早 170m 收油）")
    checkNear(pC.v[3], math.sqrt(pC.v[4] * pC.v[4] + 2 * coastC * 8), 1e-9,
        "彎前收油仍是風格滑行＋輔助（終點用的減速度不外溢到彎道）")
    do
        local st = F.newState()
        -- 車在終點前 5m（最後一段中點外）：段內插值與建表同一個減速度
        local sq = pC.length - 5
        local x, y = pointAt(pC, sq)
        local _, target = F.control(pC, st, x, y, math.rad(90), 20, 1 / 60)
        local stopD = math.min(2.5 + F.STOP_ASSIST, pC.segStopBrake[5] * F.STOP_BRAKE_RATIO)
        checkNear(target, math.sqrt(2 * stopD * (5 - F.COAST_STOP_M)) * KMH, 0.5,
            "control 終點前 5m 目標＝同一條終點包絡（實得 " .. string.format("%.2f", target) .. " km/h）")
    end
    -- 1002l：終點前 20m（長末段內）制動包絡（舒適計畫制動 3.0、停點在終點）不比收油包絡（停點圈內 1m）早綁：
    -- 建表（v）與 control 段內插值都是收油包絡。違規證明：建表／control 不抬 brake＝sqrt(2·3·20)＝39.4 km/h。
    do
        local pL = buildStyle({ 0, 0, 100, 0, 120, 0, 160, 0 }, F.STYLES.comfort)
        local stopL = math.min(F.STYLES.comfort.coast + F.STOP_ASSIST, pL.segStopBrake[3] * F.STOP_BRAKE_RATIO)
        checkNear(pL.v[3], math.min(pL.maxSpeedMs, math.sqrt(2 * stopL * (40 - F.COAST_STOP_M))), 1e-9,
            "comfort 長末段：終點前 40m 的頂點＝收油包絡，制動包絡不先綁")
        local stL = F.newState()
        local _, tL = F.control(pL, stL, 140, 0, 0, 20, 1 / 60)
        checkNear(tL, math.min(pL.maxSpeedMs * KMH, math.sqrt(2 * stopL * (20 - F.COAST_STOP_M)) * KMH), 0.5,
            "control 終點前 20m 目標＝收油包絡（實得 " .. string.format("%.2f", tL) .. " km/h）")
    end
end

-- =====================================================================
-- 寬帶急入段的轉入半段（F3）：線比 rMin 追得上的還陡時，轉入半段不把領先往回拉
-- =====================================================================
scenario("寬帶急入段（F3 Raven 第二道門 1114k）：轉入半段讓出 cross-track、錄到的幾何不碰燈柱")
do
    -- 錄到的承諾（1114k car-a，RavenCutStep5 重播）：路線沿 +x、起步 s 123.62 l −0.03 靜止，a 124.6 b 131.1 c b+32
    -- d b+60.6、offL −12.25（6.5m 塞 12.25m）；燈柱 lighting_outdoor_01_16 在 s 128.38 l −2.01，Corridor 當整格方塊
    -- ＋FOOTPRINT_PAD 0.15 量（currentFootprintHit）。實機 t1.04–1.64 cross-track ×3 抵掉 0.6–1.06 的左轉（t1.34 st
    -- 反打 +0.43），yaw 停在 1.06–1.14、前角 ac −0.04 → StopStuck。
    -- plant：自行車＋一階 yaw 延遲；PZ 爬行有側推、實機起步 0.57m 轉 0.40 rad（κ≈0.7），曲率上限取 1.3 不夾 1/rMin
    -- （夾 1/rMin 的純自行車在這條線上怎麼開都撞，不是這裡要鎖的機制）。速度 0.75 秒後 0→5 km/h、≥3 km/h 才進位置環
    -- （同 Driver）。違規證明：拿掉讓出（或 steepTurnIn 恆回 0）＝car 擦柱、改善量 0＝紅。
    local D = MDADDynamics
    local VPS = {
        car = { valid = true, geometryValid = true, halfW = 0.81, halfL = 2.37, rMin = 3.0328, wheelbase = 2.66,
            delta0Safe = 0.72, deltaVSafe = 0.24, maxSpeed = 90, lookScale = 1.4037 },
        van = { valid = true, geometryValid = true, halfW = 0.85, halfL = 2.12, rMin = 2.9188, wheelbase = 2.56,
            delta0Safe = 0.72, deltaVSafe = 0.24, maxSpeed = 70, lookScale = 1.3771 } }
    local a, b, offL, S0, L0, PS, PL = 124.6, 131.1, -12.25, 123.62, -0.03, 128.38, -2.01
    local function clearance(vp, x, y, h) -- 整格方塊燈柱對車身 OBB 的淨距（同 currentFootprintHit 的外框＋pad）
        local cv, sv = math.cos(h), math.sin(h)
        local dx, dy = PS - x, PL - y
        local u, v = dx * cv + dy * sv, -dx * sv + dy * cv
        local ext = 0.5 * (math.abs(cv) + math.abs(sv))
        local du, dv = math.max(math.abs(u) - vp.halfL - ext, 0), math.max(math.abs(v) - vp.halfW - ext, 0)
        return math.sqrt(du * du + dv * dv) - 0.15
    end
    local function run(vp, yield)
        local KPS, KMAX, TAU = 0.5, 1.3, 0.3
        local p = F.begin({ pts = { 0, 0, 100, 0, 200, 0, 300, 0 }, segSurface = { "paved", "paved", "paved" },
            segWidth = { 15, 15, 15 } }, vp.maxSpeed, 4, vp)
        while not p.ready do F.stepBuild(p, 4096) end
        local ox, oy = {}, {}
        local n, s0, why, s1 = F.buildOffsetLine(p, S0, a, b, b + 32, b + 60.6, offL, 0, ox, oy, nil, nil, nil, 0)
        assert(why == "ok", why)
        local st = F.newState()
        F.setLaneBias(st, 0)
        F.setRuntimeLimits(st, 3, 6, 3.5, 1.2)
        assert(F.setOffset(st, a, b, b + 32, b + 60.6, offL, ox, oy, n, s0, s1))
        st.trackTangent = true
        local car, kmh, t, prev, minC = { x = S0, y = L0, h = 0, w = 0 }, 0, 0, nil, 1e9
        while t < 8 and car.x < b + 25 do
            local steer, _, _, _, _, _, latS, lineLat = F.control(p, st, car.x, car.y, car.h, kmh, DT)
            local latDev = lineLat and (latS - lineLat) or 0
            local xt = 0
            if kmh >= 3 then
                local dLat = prev and (latDev - prev) / DT or nil
                if dLat and (dLat > 5 or dLat < -5) then dLat = nil end
                prev = latDev
                xt = D.crossTrackSteer(latDev, kmh, dLat, D.CROSS_TRACK_DODGE_GAIN, D.CROSS_TRACK_DODGE_MAX)
                if yield and xt * F.steepTurnIn(st, car.x, L0, vp.rMin) > 0 then xt = 0 end
            else
                prev = nil
            end
            local u = steer - xt
            if u > F.STEER_MAX then u = F.STEER_MAX elseif u < -F.STEER_MAX then u = -F.STEER_MAX end
            local k = u * KPS
            if k > KMAX then k = KMAX elseif k < -KMAX then k = -KMAX end
            local v = kmh / KMH
            car.w = car.w + (k * v - car.w) * (DT / TAU)
            car.h = car.h + car.w * DT
            car.x = car.x + math.cos(car.h) * v * DT
            car.y = car.y + math.sin(car.h) * v * DT
            if t > 0.75 and kmh < 5 then kmh = math.min(5, kmh + 20 * DT) end
            t = t + DT
            local cc = clearance(vp, car.x, car.y, car.h)
            if cc < minC then minC = cc end
        end
        return minC
    end
    local cOld, cNew = run(VPS.car, false), run(VPS.car, true)
    checkTrue(cOld < 0, string.format("反例重現：不讓出時 car 前角掃進燈柱方塊（淨距 %.3f）", cOld))
    checkTrue(cNew > 0.05 and cNew > cOld + 0.1,
        string.format("轉入半段讓出：car 不碰燈柱、淨距多 0.1m 以上（%.3f → %.3f）", cOld, cNew))
    local vOld, vNew = run(VPS.van, false), run(VPS.van, true)
    checkTrue(vNew > 0.05 and vNew > vOld + 0.1,
        string.format("同一條線 van：淨距多 0.1m 以上（%.3f → %.3f）", vOld, vNew))
    -- 窗與條件：a−TANGENT_PREVIEW_M 起、反曲點 (a+b)/2 前、線比 rMin 陡；號＝offL 側
    local st = F.newState()
    checkEq(F.steepTurnIn(st, 125, 0, 3), 0, "無繞行線：0")
    checkTrue(exactOffset(st, 20, 26.5, 40, 60, -12), "陡線建好")
    checkEq(F.steepTurnIn(st, 20 - F.TANGENT_PREVIEW_M - 0.01, 0, 3), 0, "a−預視之前：0")
    checkEq(F.steepTurnIn(st, 20 - F.TANGENT_PREVIEW_M, 0, 3), -1, "a−預視起：offL 側（−1）")
    checkEq(F.steepTurnIn(st, 23.2, 0, 3), -1, "反曲點前：−1")
    checkEq(F.steepTurnIn(st, 23.25, 0, 3), 0, "反曲點起照常修正：0")
    checkEq(F.steepTurnIn(st, 22, -24, 3), 1, "起點在 offL 外側（往 +l 換 12m）：號跟 offL−startL")
    checkEq(F.steepTurnIn(st, 22, 0, 0 / 0), 0, "rMin 非有限：0")
    local sg = F.newState()
    checkTrue(exactOffset(sg, 20, 36, 50, 70, -12), "緩線建好")
    checkEq(F.steepTurnIn(sg, 22, 0, 3), 0, "進入段 16m（16² ≥ 6·12·3）：rMin 追得上，不讓")
    -- 陡進入段情境（dixie9160，13m 塞 11.5m，也在窗內）同 plant 加上讓出：尾端落後與甩出線外仍在原門檻內
    do
        local ox, oy = {}, {}
        local sa, sb = 2, 13.5
        local KPS, KMAX, TAU = 0.16, 1 / 2.92, 0.35
        local n5, s05, why5, s15 = F.buildOffsetLine(pLine, 0, sa, sb, sb + 5.8, sb + 63, -10, 3, ox, oy,
            nil, nil, nil, 3)
        checkEq(why5, "ok", "dixie 陡進入段承諾線建好")
        local s5 = F.newState()
        F.setLaneBias(s5, 3)
        checkTrue(F.setOffset(s5, sa, sb, sb + 5.8, sb + 63, -10, ox, oy, n5, s05, s15), "dixie 陡進入段 setOffset")
        s5.trackTangent = true
        local car, prevLat, lagMax, overMax, yN = { x = 0, y = 3, h = 0, w = 0 }, nil, -99, 0, 0
        local function lineY(sx)
            if sx <= sa then return 3 elseif sx >= sb then return -10 end
            local t = (sx - sa) / (sb - sa); t = t * t * (3 - 2 * t); return 3 - 13 * t
        end
        for _ = 1, 3000 do
            if car.x > sb + 5.8 then break end
            local speed = car.x < sb and 7 or 10
            local steer, _, _, _, _, _, latS, lineLat = F.control(pLine, s5, car.x, car.y, car.h, speed, DT)
            local latDev = latS - lineLat
            local dLat = prevLat and (latDev - prevLat) / DT or nil
            prevLat = latDev
            local xt = D.crossTrackSteer(latDev, speed, dLat, D.CROSS_TRACK_DODGE_GAIN, D.CROSS_TRACK_DODGE_MAX)
            if xt * F.steepTurnIn(s5, car.x, 3, 2.92) > 0 then xt, yN = 0, yN + 1 end
            local u = steer - xt
            if u > F.STEER_MAX then u = F.STEER_MAX elseif u < -F.STEER_MAX then u = -F.STEER_MAX end
            local k = u * KPS
            if k > KMAX then k = KMAX elseif k < -KMAX then k = -KMAX end
            local v = speed / KMH
            car.w = car.w + (k * v - car.w) * (DT / TAU)
            car.h = car.h + car.w * DT
            car.x = car.x + math.cos(car.h) * v * DT
            car.y = car.y + math.sin(car.h) * v * DT
            if car.x >= sb - 3 and car.x <= sb + 4 and car.y - lineY(car.x) > lagMax then lagMax = car.y - lineY(car.x) end
            if car.x >= sb and lineY(car.x) - car.y > overMax then overMax = lineY(car.x) - car.y end
        end
        checkTrue(yN > 0 and lagMax < 0.25 and overMax < 0.45,
            string.format("dixie 陡進入段加讓出：尾端落後 <0.25、甩出 <0.45（讓出 %d 幀；%.2f／%.2f）", yN, lagMax, overMax))
    end
end

-- =====================================================================
-- 情境二十五：弧段切線追蹤（0907b）——v4 圓角上誤差對「剖面在車前 1.5m 的切線」、
-- 直路遠離弧照舊前視點、弧前 1.5m 外不提前轉入；閉環切內（含 Driver 同式弧段 ×2 位置環）
-- =====================================================================
scenario("弧段切線追蹤＋自適應前饋：SEG_ARC 上 tangentOn、直路不動、弧前不提前轉入、閉環切內／切外")
do
    -- 2026-09-07 session-058 t=14.6-17.8：R≈12 左彎、12-26 km/h，pure pursuit 對弧上前視點的弦角
    -- 一路切內 lat +1.1 → −1.7 撞路燈。離線閉環（temp/exp_arc_tracking.lua，plant 由 session-058
    -- 反推 KPS 0.4／TAU 0.35）：0907a 切內 1.66m → 追切線 0.63 → 再加弧段 cross-track ×2 0.46。
    local D = MDADDynamics
    local R = 12
    local w = 2 * (R * (1 - math.cos(math.pi / 4)) + 0.656 + 0.4) -- band 剛好塞 R
    local route = { pts = { 0, -40, 0, 0, 40, 0 }, segSurface = { "paved", "paved" }, segWidth = { w, w } }
    local vp = { valid = true, geometryValid = true, halfW = 0.656, rMin = 2.26, wheelbase = 1.985,
        delta0Safe = 0.72, deltaVSafe = 0.24, maxSpeed = 120 }
    local p = F.begin(route, 120, 4, vp)
    while not p.ready do F.stepBuild(p, 4096) end
    local arcI, arcE
    for i = 1, p.n - 1 do if p.segKind[i] == D.SEG_ARC then arcI = arcI or i; arcE = i end end
    checkTrue(arcI ~= nil, "有弧段")
    checkTrue(p.filletRadius[arcI] > 10 and p.filletRadius[arcI] < 13,
        string.format("圓角半徑 ≈ 12（實得 %.1f）", p.filletRadius[arcI]))
    local function wrap(a)
        while a > math.pi do a = a - 2 * math.pi end
        while a < -math.pi do a = a + 2 * math.pi end
        return a
    end
    local function segAt(sq)
        local qi = 1
        while qi < p.n - 1 and p.s[qi + 1] < sq do qi = qi + 1 end
        return qi
    end
    -- (1) 弧中：車在弧段中點、車頭＝該段朝向；誤差＝車前 1.5m 那段的切線與車頭夾角
    local mid = math.floor((arcI + arcE) / 2)
    local st = F.newState()
    st.idx = mid
    local mx, my = (p.x[mid] + p.x[mid + 1]) * 0.5, (p.y[mid] + p.y[mid + 1]) * 0.5
    local _, _, rem, _, eArc = F.control(p, st, mx, my, p.segH[mid], 20, DT)
    checkTrue(st.tangentOn == true, "弧段上 tangentOn=true")
    local sMid = p.length - rem
    local qi = segAt(sMid + F.TANGENT_PREVIEW_M)
    checkTrue(p.segKind[qi] == D.SEG_ARC, "預視點仍在弧上")
    checkNear(eArc, wrap(p.segH[qi] - p.segH[mid]), 1e-6, "弧上誤差＝車前 1.5m 切線與車頭夾角")
    checkTrue(eArc ~= 0, "切線角非零（弧上每段有轉角）")
    -- (2) 直路遠離弧（前視窗 7.2m 碰不到弧）：tangentOn=false、誤差＝前視點（車頭略偏時非零）
    local sFar = p.s[arcI] - 12
    local st2 = F.newState()
    st2.idx = segAt(sFar)
    local _, _, _, _, eFar = F.control(p, st2, 0, -40 + sFar, math.pi / 2 + 0.05, 10, DT)
    checkFalse(st2.tangentOn, "直路遠離弧：不追切線")
    checkNear(eFar, -0.05, 1e-6, "直路：誤差＝前視點（車頭偏 0.05 → −0.05）")
    -- (3) 弧前 5m（前視窗已伸進弧、車前 1.5m 仍是直路）：追切線且誤差＝0，不提前轉入；
    --     舊制前視點在弧上 → 誤差 >0 ＝直路上就開始切內（s015／s058 同根）
    local sNear = p.s[arcI] - 5
    local st3 = F.newState()
    st3.idx = segAt(sNear)
    local _, _, _, _, eNear = F.control(p, st3, 0, -40 + sNear, math.pi / 2, 10, DT)
    checkTrue(st3.tangentOn == true, "弧前 5m（前視段在弧上）：追切線")
    checkNear(eNear, 0, 1e-9, "弧前 5m：誤差 0（車前 1.5m 仍是直路，不提前轉入）")
    -- (4) 弧段前饋（0908a）：弧上 ffSteer 與轉向同號、直路 0、弧前 LEAD 秒外 0
    do
        local st4 = F.newState()
        st4.idx = mid
        F.control(p, st4, mx, my, p.segH[mid], 20, DT)
        local dthArc = wrap(p.segH[mid + 1] - p.segH[mid])
        checkTrue((st4.ffSteer or 0) * dthArc > 0, string.format("弧上前饋與轉向同號（ff %.2f、dθ %.3f）", st4.ffSteer or 0, dthArc))
        checkTrue(math.abs(st4.ffSteer) > 0.05, "弧上前饋非零")
        local weak = F.newState()
        weak.idx, weak.yawGain = mid, 0.2
        F.control(p, weak, mx, my, p.segH[mid], 30, DT)
        checkTrue(math.abs(weak.ffSteer) <= 0.8 + 1e-9,
            "低 yaw 反應不可把前饋放大成整車橫推")
        local slow = F.newState()
        slow.idx, slow.yawGain = mid, 3
        F.control(p, slow, mx, my, p.segH[mid], 2, DT)
        checkTrue(slow.ffSteer * dthArc >= 0,
            "低速弧段的前饋不可因扣除切線項而反打")
        checkNear(st2.ffSteer or 0, 0, 1e-9, "直路遠離弧：前饋 0")
        local st5 = F.newState()
        st5.idx = segAt(p.s[arcI] - 5)
        F.control(p, st5, 0, -40 + p.s[arcI] - 5, math.pi / 2, 10, DT)
        checkNear(st5.ffSteer or 0, 0, 1e-9, "弧前 5m、10 km/h（LEAD 0.35s＝1m）：前饋尚未爬升")
        -- 弧前 2m、25 km/h（LEAD 2.4m 內）：已爬升且 κ 用弧真半徑（kap[firstArc] 是直臂＋第一 chord 的
        -- 三點曲率，只有 1/R 的百分之一；Codex lane 2026-09-08 抓的）
        local st6 = F.newState()
        st6.idx = segAt(p.s[arcI] - 2)
        F.control(p, st6, 0, -40 + p.s[arcI] - 2, math.pi / 2, 25, DT)
        checkTrue(math.abs(st6.ffSteer or 0) > 0.03, string.format("弧前 2m、25 km/h：前饋已爬升（實得 %.3f）", st6.ffSteer or 0))
        -- Codex lane 反例：近共線右彎出口（最後 chord 對出口切線殘差 −0.006 反號）——整條弧每個 chord 的前饋同號
        local pts2 = { 0, 0, 40, 0, 40, 1, 40.1, 10, 40.2, 20, 40.3, 40 }
        local r2 = { pts = pts2, segSurface = {}, segWidth = {} }
        for i = 1, 5 do r2.segSurface[i], r2.segWidth[i] = "paved", 9.14 end
        local p2 = F.begin(r2, 120, 4, vp)
        while not p2.ready do F.stepBuild(p2, 4096) end
        local sign, allSame, arcN = nil, true, 0
        for i = 1, p2.n - 1 do
            if p2.segKind[i] == D.SEG_ARC then
                arcN = arcN + 1
                local st7 = F.newState()
                st7.idx = i
                F.control(p2, st7, (p2.x[i] + p2.x[i + 1]) * 0.5, (p2.y[i] + p2.y[i + 1]) * 0.5, p2.segH[i], 20, DT)
                local f = st7.ffSteer or 0
                if sign == nil then sign = f > 0 and 1 or -1 end
                if f * sign <= 0.01 then allSame = false end
            end
        end
        checkTrue(arcN > 10 and allSame, "近共線出口右彎：弧上每個 chord（含最後一個）前饋同號")
        -- Codex lane 反例二：入臂由 20 段 ≤2° 微彎組成（fillet 視為共線臂吞點，入弧前的線段殘留 1.4 rad 折角），
        -- 第一個 chord 的 prev 轉角 −1.40 反號、next +0.035——「取量級較大者」會在第一個 chord 反打；
        -- 方向權威＝同一弧內相鄰 chord（k−1 是弧用 prev，否則用 next）
        local pts3 = {}
        local segs = {}
        for i = 0, 19 do segs[#segs + 1] = math.rad(i * 1.9) end
        local bx, by = 40, 0
        local back = {}
        for i = 1, 20 do
            bx = bx - math.cos(segs[i]); by = by - math.sin(segs[i])
            back[#back + 1] = { bx, by }
        end
        bx = bx - 20 * math.cos(segs[20]); by = by - 20 * math.sin(segs[20])
        pts3[#pts3 + 1] = bx; pts3[#pts3 + 1] = by
        for i = 20, 1, -1 do pts3[#pts3 + 1] = back[i][1]; pts3[#pts3 + 1] = back[i][2] end
        pts3[#pts3 + 1] = 40; pts3[#pts3 + 1] = 0
        pts3[#pts3 + 1] = 40; pts3[#pts3 + 1] = 40
        local r3 = { pts = pts3, segSurface = {}, segWidth = {} }
        for i = 1, #pts3 / 2 - 1 do r3.segSurface[i], r3.segWidth[i] = "paved", w end
        local p3 = F.begin(r3, 120, 4, vp)
        while not p3.ready do F.stepBuild(p3, 4096) end
        local sign3, same3, arcN3, firstArc3 = nil, true, 0, nil
        for i = 1, p3.n - 1 do
            if p3.segKind[i] == D.SEG_ARC then
                arcN3 = arcN3 + 1
                firstArc3 = firstArc3 or i
                local st8 = F.newState()
                st8.idx = i
                F.control(p3, st8, (p3.x[i] + p3.x[i + 1]) * 0.5, (p3.y[i] + p3.y[i + 1]) * 0.5, p3.segH[i], 20, DT)
                local f = st8.ffSteer or 0
                if sign3 == nil then sign3 = f > 0 and 1 or -1 end
                if f * sign3 <= 0.01 then same3 = false end
            end
        end
        checkTrue(firstArc3 ~= nil and math.abs(wrap(p3.segH[firstArc3] - p3.segH[firstArc3 - 1])) > 0.5,
            "微彎入臂：第一個 chord 的 prev 轉角是吞點殘留的大折角（fixture 前提）")
        checkTrue(arcN3 > 10 and same3, "微彎入臂：弧上每個 chord（含第一個）前饋同號")
    end
    -- (5) 閉環：自行車＋一階 yaw 延遲、Driver 同式 cross-track（curveHardActive 時 ×CROSS_TRACK_ARC_GAIN）、
    --     Driver 轉向死區 0.02 與 dLat 台階守門（Codex lane 2026-09-07：切線降低 steer 量級，死區這道非線性要進 plant）。
    --     plant 增益 KPS（κ／單位 steer）由 2026-09-08 十三場 telemetry 反推：RaceCar／救護車 24 km/h 0.16-0.21、
    --     F350 0.10-0.12（舊 0.4 是 session-058 低速反推，比實車高兩三倍——那個 plant 下切線預視的隱含前饋
    --     就夠，實車上只有需求 yaw 率的 30-60%＝四台車同一個彎全撞外側）。
    --     25 km/h 過 R≈12 左彎：K0.18（RaceCar）切內／切外都 <0.3；K0.10（F350）切外 <0.6（無前饋 1.57）。
    local function closedLoop(KPS, ffOn)
        local KMAX, TAU = 1 / 2.5, 0.35
        local dt = 1 / 30
        local kmh = 25
        local sc = F.newState()
        F.setLaneBias(sc, 1.0)
        F.setRuntimeLimits(sc, 3, 6, 3.5, 1.2)
        local car = { x = -1.0, y = -40, h = math.pi / 2, w = 0 }
        local v = kmh / KMH
        local prevLat, cutIn, cutOut = nil, 0, 0
        local sExit = p.s[arcE + 1]
        local steps = 0
        while steps < 3000 do
            steps = steps + 1
            local steer, _, rem2, reached, _, _, latSigned = F.control(p, sc, car.x, car.y, car.h, kmh, dt)
            if not ffOn then steer = steer - (sc.ffSteer or 0) end
            local sNow = p.length - rem2
            local latDev = latSigned - F.laneBiasAt(p, 1.0, sc.idx)
            local dLat = prevLat and (latDev - prevLat) / dt or nil
            prevLat = latDev
            if dLat and (dLat > 5 or dLat < -5) then dLat = nil end -- Driver TUNE.CROSS_TRACK_DLAT_MAX（期望線台階不進 D 項）
            local xg, xm = nil, nil
            if sc.curveHardActive then xg, xm = D.CROSS_TRACK_ARC_GAIN, D.CROSS_TRACK_ARC_MAX end
            local u = steer - D.crossTrackSteer(latDev, kmh, dLat, xg, xm)
            if u > 5 then u = 5 elseif u < -5 then u = -5 end
            if u < 0.02 and u > -0.02 then u = 0 end -- Driver STEER_DEADZONE：低於 0.02 不施力（0907e）
            sc.appliedSteer = u -- Driver applySteering 回寫（yaw 增益估計的分母）
            local k = u * KPS
            if k > KMAX then k = KMAX elseif k < -KMAX then k = -KMAX end
            car.w = car.w + (k * v - car.w) * (dt / TAU)
            car.h = car.h + car.w * dt
            car.x = car.x + math.cos(car.h) * v * dt
            car.y = car.y + math.sin(car.h) * v * dt
            if sNow >= p.s[arcI] - 2 and sNow <= sExit + 4 then
                -- 這條彎的內側是負 lane（右正）：latDev 負＝切內；出弧後 4m 內也算（帶 yaw 率衝進直路）
                if -latDev > cutIn then cutIn = -latDev end
                if latDev > cutOut then cutOut = latDev end
            end
            if reached or sNow > p.length - 3 then break end
        end
        return cutIn, cutOut, sc.yawGain
    end
    local inR, outR, gainR = closedLoop(0.18, true)
    checkTrue(inR < 0.3, string.format("K0.18 25 km/h 過 R≈12 弧：最大切內 <0.3m（實得 %.2f）", inR))
    checkTrue(outR < 0.3, string.format("K0.18 弧段切外 <0.3m（實得 %.2f）", outR))
    checkTrue(math.abs(gainR - 0.18 * 25 / KMH) < 0.35,
        string.format("yaw 增益估計收斂到 plant（K·v＝%.2f，實得 %.2f）", 0.18 * 25 / KMH, gainR))
    local inH, outH = closedLoop(0.10, true)
    local _, outH0 = closedLoop(0.10, false)
    checkTrue(outH < 0.6, string.format("K0.10（重車）弧段切外 <0.6m（實得 %.2f；無前饋 %.2f）", outH, outH0))
    checkTrue(outH < outH0 * 0.5, string.format("前饋把重車切外至少砍半（%.2f → %.2f）", outH0, outH))
    checkTrue(inH < 0.3, string.format("K0.10 切內 <0.3m（實得 %.2f）", inH))
end

-- =====================================================================
-- 情境二十六：髮夾折點（0907c）——90°<θ<150° 非弧頂點前視目標鉗在折點、車距折點 < rMin·tan(θ/2)（理想圓角切點距）才放行；
-- 閉環過 121° 折點不在折點前切內；餘裕表不動
-- =====================================================================
scenario("髮夾折點：前視目標不越過折點、閉環 121° 折點前不切內")
do
    -- 2026-09-07 session-060：4m 路東行 → 121° 右轉進 8m 路，路緣圍籬柱在折點前 4.5m／內側 2.5m；
    -- 前視 4.5m 在折點前就朝另一臂轉＝內側切 1.6m 撞柱（lat −0.6 → +1.6）、倒車兩次 StopStuck。
    local D = MDADDynamics
    local ang = math.rad(121)
    local ax, ay = 60, 0
    local route = { pts = { 0, 0, ax, ay, ax + 30 * math.cos(ang), ay + 30 * math.sin(ang) },
        segSurface = { "paved", "paved" }, segWidth = { 4, 8 } }
    local vp = { valid = true, geometryValid = true, halfW = 0.656, rMin = 2.26, wheelbase = 1.985,
        delta0Safe = 0.72, deltaVSafe = 0.24, maxSpeed = 120 }
    local p = F.begin(route, 120, 4, vp)
    while not p.ready do F.stepBuild(p, 4096) end
    checkEq(p.filletFallbackN, 1, "121° 折點不做圓角＝fallback 保留頂點")
    -- 折點頂點索引
    local kink = nil
    for i = 2, p.n - 1 do
        local d = math.abs(p.segH[i] - p.segH[i - 1])
        if d > math.pi then d = 2 * math.pi - d end
        if d > math.rad(100) then kink = i end
    end
    checkTrue(kink ~= nil, "找到 121° 折點頂點")
    local sK = p.s[kink]
    checkNear(sK, 60, 1e-6, "折點弧長＝60")
    -- (1) 餘裕表不動：折點鄰域的偏置不歸零（逐段表會把整條 60m 直臂的靠右吃掉；內側路緣物交給繞行）
    local function segAt(sq)
        local qi = 1
        while qi < p.n - 1 and p.s[qi + 1] < sq do qi = qi + 1 end
        return qi
    end
    checkTrue(p.laneRoomR[segAt(sK - 3)] > 0.9, "折點前 3m：4m 路餘裕照舊（實得 "
        .. tostring(p.laneRoomR[segAt(sK - 3)]) .. "）")
    -- (2) 折點前 5m、車頭沿臂：前視目標鉗在頂點 → 誤差 0（舊制目標已在另一臂＝誤差 >30°）
    local st = F.newState()
    st.idx = segAt(sK - 5)
    local _, _, _, _, e5 = F.control(p, st, ax - 5, 0, 0, 12, DT)
    checkNear(e5, 0, 1e-9, "折點前 5m：目標＝頂點、誤差 0")
    -- (3) 折點前 3m（< 放行距 rMin·tan(60.5°)＝4.0m）：目標放行到另一臂 → 誤差 >20°；
    --     折點前 0.5m → 誤差 >90°
    local st2 = F.newState()
    st2.idx = segAt(sK - 3)
    local _, _, _, _, e3 = F.control(p, st2, ax - 3, 0, 0, 12, DT)
    checkTrue(math.abs(e3) > math.rad(20), string.format("折點前 3m（切點距 4.0m 內）：目標已在另一臂、誤差 %.0f° > 20°", math.deg(math.abs(e3))))
    local st3 = F.newState()
    st3.idx = segAt(sK - 0.5)
    local _, _, _, _, e05 = F.control(p, st3, ax - 0.5, 0, 0, 12, DT)
    checkTrue(math.abs(e05) > math.rad(90), string.format("折點前 0.5m：誤差 %.0f° > 90°", math.deg(math.abs(e05))))
    -- (4) 閉環：自行車＋一階 yaw 延遲（plant 最小半徑 2.5）、12 km/h 定速、Driver 死區；
    --     折點前最後 6m 的內側偏離 <1.0m（舊制 4.5m 前視切 1.8m）、出彎臂外甩 <2.0m（鉗到 1m 會甩 4m）、
    --     離折點前 4.5m／內側 2.5m 的路緣柱（r 0.7）淨距 >0.8（舊制 0.2＝撞）、過折點後 15m 回 leg 2 ±1m
    local KPS, KMAX, TAU = 0.4, 1 / 2.5, 0.35
    local dt = 1 / 30
    local kmh = 12
    local sc = F.newState()
    local car = { x = ax - 20, y = 0, h = 0, w = 0 }
    local v = kmh / KMH
    local cutPre, steps, done, endLat = 0, 0, false, nil
    local swingOut, postClr = 0, 99
    local ux, uy = math.cos(ang), math.sin(ang)
    while steps < 4000 do
        steps = steps + 1
        local steer, _, rem, reached = F.control(p, sc, car.x, car.y, car.h, kmh, dt)
        if steer > 5 then steer = 5 elseif steer < -5 then steer = -5 end
        if steer < 0.02 and steer > -0.02 then steer = 0 end -- Driver STEER_DEADZONE（0907e）
        local k = steer * KPS
        if k > KMAX then k = KMAX elseif k < -KMAX then k = -KMAX end
        car.w = car.w + (k * v - car.w) * (dt / TAU)
        car.h = car.h + car.w * dt
        car.x = car.x + math.cos(car.h) * v * dt
        car.y = car.y + math.sin(car.h) * v * dt
        local sNow = p.length - rem
        local dPost = math.sqrt((car.x - (ax - 4.5)) ^ 2 + (car.y - 2.5) ^ 2) - 0.7 - 0.656
        if dPost < postClr then postClr = dPost end
        if sNow < sK and car.x >= ax - 6 and car.x <= ax then
            -- 左彎（+121°）內側＝+y
            if car.y > cutPre then cutPre = car.y end
        end
        if sNow >= sK then
            -- 對 leg 2 的橫向：leg 2 起點 (ax,ay)、方向 (ux,uy)，右法向 = (uy, -ux)＝左彎外側
            local rx, ry = car.x - ax, car.y - ay
            local latOut = rx * uy - ry * ux
            if latOut > swingOut then swingOut = latOut end
            if sNow >= sK + 15 then
                endLat = latOut
                done = true
                break
            end
        end
    end
    checkTrue(done, "閉環在 4000 幀內走過折點 15m（實得 done=" .. tostring(done) .. "）")
    checkTrue(cutPre < 1.0, string.format("折點前 6m 內側偏離 <1.0m（實得 %.2f）", cutPre))
    checkTrue(swingOut < 2.0, string.format("出彎臂外甩 <2.0m（實得 %.2f）", swingOut))
    checkTrue(postClr > 0.8, string.format("離折點前路緣柱淨距 >0.8m（實得 %.2f）", postClr))
    checkTrue(endLat ~= nil and math.abs(endLat) < 1.0,
        string.format("過折點 15m 已回 leg 2 中線 ±1m（實得 %s）", tostring(endLat)))
end

-- =====================================================================
-- 情境二十七：lane 落點沿弧長連續（0907c）——弧內側餘裕 0 與直段 1.0 之間 12m smoothstep，
-- proof 線（buildLaneLine）無折點；不傳 sAt 仍是逐段台階（舊語意）
-- =====================================================================
scenario("lane 落點連續：弧前 12m 收到 0、弧後放回、proof 線無折點、逐段語意不變")
do
    -- 2026-09-07 session-064 t=33-36：R 9.5 彎（curveCap 24.9）出弧前 laneCurveEnvelope 24.9→…→0、
    -- mef=curve-coast、車煞到 8 km/h——proof 線在弧邊界 1m 內橫跳 1m（bias 1 → 弧內側 0）＝折點 κ→∞。
    local D = MDADDynamics
    local R = 12
    local w = 2 * (R * (1 - math.cos(math.pi / 4)) + 0.656 + 0.4)
    local route = { pts = { 0, -40, 0, 0, 40, 0 }, segSurface = { "paved", "paved" }, segWidth = { w, w } }
    local vp = { valid = true, geometryValid = true, halfW = 0.656, rMin = 2.26, wheelbase = 1.985,
        delta0Safe = 0.72, deltaVSafe = 0.24, maxSpeed = 120 }
    local p = F.begin(route, 120, 4, vp)
    while not p.ready do F.stepBuild(p, 4096) end
    local arcI, arcE
    for i = 1, p.n - 1 do if p.segKind[i] == D.SEG_ARC then arcI = arcI or i; arcE = i end end
    local sA, sE = p.s[arcI], p.s[arcE + 1]
    -- 這條左彎（−40→0→+40，y-down 世界）內側＝負 lane：用內側 bias 才吃到餘裕 0
    local inside = (p.laneRoomL[arcI] < p.laneRoomR[arcI]) and -1 or 1
    local bias = inside * 1.0
    checkTrue(math.abs(F.laneBiasAt(p, bias, arcI + 2, sA + 2)) < 1e-9, "弧內側落點 0")
    checkNear(F.laneBiasAt(p, bias, 1, sA - 20), bias, 1e-9, "弧前 20m 落點＝bias")
    checkNear(F.laneBiasAt(p, bias, F.segIndexAt(p, sA - 6), sA - 6), bias * 0.5, 0.02, "弧前 6m（ramp 中點）＝bias/2")
    checkTrue(math.abs(F.laneBiasAt(p, bias, F.segIndexAt(p, sA - 0.5), sA - 0.5)) < 0.02, "弧前 0.5m 已收到 ≈0")
    checkNear(F.laneBiasAt(p, bias, F.segIndexAt(p, sE + 6), sE + 6), bias * 0.5, 0.02, "弧後 6m 放回 bias/2")
    -- 連續：每 0.5m 落點變化 ≤ 0.12（1m/12m smoothstep 峰值斜率 0.125）
    local maxStep, prev = 0, nil
    for sq = sA - 20, sE + 20, 0.5 do
        local v = F.laneBiasAt(p, bias, F.segIndexAt(p, sq), sq)
        if prev then local d = math.abs(v - prev); if d > maxStep then maxStep = d end end
        prev = v
    end
    checkTrue(maxStep < 0.08, string.format("落點每 0.5m 變化 <0.08（實得 %.3f）", maxStep))
    -- (dl2) 0928c：混合長＝12m×max(1, dl)——常駐靠右 8m 路＝2m，固定 12m 的 ramp 峰值 κ≈0.083、彎後加速追不上
    --   （E2E rc1 十五趟 25 次 alignment 帽）。2m 的 ramp 全長 24m、中點在弧前 12m；逐 0.5m 變化 ≤ 1.5·dl/L·0.5。
    --   違規證明：混合長固定 12m＝弧前 12m 已回到 bias 紅。
    do
        local bias2 = inside * 2.0
        checkTrue(math.abs(F.laneBiasAt(p, bias2, arcI + 2, sA + 2)) < 1e-9, "(dl2) 弧內側落點 0")
        checkNear(F.laneBiasAt(p, bias2, F.segIndexAt(p, sA - 12), sA - 12), bias2 * 0.5, 0.03,
            "(dl2) 2m 橫移：弧前 12m＝24m ramp 中點＝bias/2")
        checkNear(F.laneBiasAt(p, bias2, 1, sA - 30), bias2, 1e-9, "(dl2) 弧前 30m 落點＝bias")
        local mx, pv = 0, nil
        for sq = sA - 30, sE + 30, 0.5 do
            local vv = F.laneBiasAt(p, bias2, F.segIndexAt(p, sq), sq)
            if pv then local dd = math.abs(vv - pv); if dd > mx then mx = dd end end
            pv = vv
        end
        checkTrue(mx < 0.07, string.format("(dl2) 2m ramp 每 0.5m 變化 <0.07（實得 %.3f）", mx))
    end
    -- Codex lane 反例：階梯餘裕 1.6/1.1/0.6（bias 1、keep 0.6 → 夾值 1.0/0.5/0），s=20 段界兩側
    -- 必須同值（第一版「min 各段以本段值為基底的 ramp」在這裡 0.5 → 0.25 跳變）；全線每 0.25m 變化有界
    do
        local fake = { ready = true, n = 4, s = { 0, 20, 26, 50 }, segKind = { 0, 0, 0 },
            laneRoomR = { 1.6, 1.1, 0.6 }, laneRoomL = { 1.6, 1.1, 0.6 } }
        local lm = F.laneBiasAt(fake, 1, 1, 20 - 1e-6)
        local lp = F.laneBiasAt(fake, 1, 2, 20 + 1e-6)
        checkNear(lp, lm, 1e-4, string.format("階梯餘裕段界 s=20 兩側同值（%.4f / %.4f）", lm, lp))
        local lm2 = F.laneBiasAt(fake, 1, 2, 26 - 1e-6)
        local lp2 = F.laneBiasAt(fake, 1, 3, 26 + 1e-6)
        checkNear(lp2, lm2, 1e-4, string.format("階梯餘裕段界 s=26 兩側同值（%.4f / %.4f）", lm2, lp2))
        checkNear(F.laneBiasAt(fake, 1, 1, 2), 1, 1e-9, "遠離段界＝本段夾值 1.0")
        checkNear(F.laneBiasAt(fake, 1, 3, 40), 0, 1e-9, "餘裕 0 的段＝0")
        local mx, pv = 0, nil
        for sq = 0, 50, 0.25 do
            local vv = F.laneBiasAt(fake, 1, F.segIndexAt(fake, sq), sq)
            if pv then local dd = math.abs(vv - pv); if dd > mx then mx = dd end end
            pv = vv
        end
        checkTrue(mx < 0.05, string.format("階梯餘裕全線每 0.25m 變化 <0.05（實得 %.3f）", mx))
    end
    -- Codex lane 反例 2：0.25m 碎段（36 點直路、最後一段餘裕縮小）——逐段走訪會在 12m 窗內被上限截斷，
    -- 較緊的 run 隨車位「突然進窗」＝段界跳變；改逐 run 走訪後全線連續
    do
        local pts, ws = {}, {}
        for i = 1, 36 do pts[#pts + 1] = (i - 1) * 0.25; pts[#pts + 1] = 0 end
        for i = 1, 35 do ws[i] = 5.2 end -- band 5.2/2−0.656−0.4 = 1.544 → 夾 0.944（bias 1、keep 0.6 → 0.944）
        ws[35] = 3.2                      -- 最後一段 band 0.544 → 夾 0（keep 吃光）
        local surf = {}
        for i = 1, 35 do surf[i] = "paved" end
        local pf = F.begin({ pts = pts, segSurface = surf, segWidth = ws }, 120, 4, vp)
        while not pf.ready do F.stepBuild(pf, 4096) end
        checkTrue(pf.laneRunEnd ~= nil and pf.laneRunEnd[1] == 34 and pf.laneRunStart[35] == 35,
            "碎段 run 端點表：前 34 段同一 run、最後一段自己一 run")
        local mx2, pv2 = 0, nil
        for sq = 0, 8.75, 0.05 do
            local vv = F.laneBiasAt(pf, 1, F.segIndexAt(pf, sq), sq)
            if pv2 then local dd = math.abs(vv - pv2); if dd > mx2 then mx2 = dd end end
            pv2 = vv
        end
        checkTrue(mx2 < 0.02, string.format("0.25m 碎段全線每 0.05m 變化 <0.02（實得 %.4f）", mx2))
        checkTrue(math.abs(F.laneBiasAt(pf, 1, 35, 8.6)) < 1e-9, "碎段末段夾 0")
    end
    -- 不傳 sAt＝逐段台階（舊語意；Driver 逐段用途仍靠它）
    local stepOld = math.abs(F.laneBiasAt(p, bias, arcI - 1) - F.laneBiasAt(p, bias, arcI))
    checkTrue(stepOld > 0.9, string.format("不傳 sAt：弧邊界仍是 %.2f 的台階（舊語意）", stepOld))
    -- proof 線：buildLaneLine 逐點折角最大 < 8°（舊制弧邊界 1m 橫跳 1m ≈ 45°）
    local lx, ly = {}, {}
    local cnt, s0 = F.buildLaneLine(p, sA - 20, sE + 20, bias, lx, ly, 1)
    checkTrue(cnt > 40, "proof 線建好（點數 " .. tostring(cnt) .. "）")
    local maxTurn = 0
    for k = 2, cnt - 1 do
        local a1 = math.atan(ly[k] - ly[k - 1], lx[k] - lx[k - 1])
        local a2 = math.atan(ly[k + 1] - ly[k], lx[k + 1] - lx[k])
        local d = math.abs(a2 - a1)
        if d > math.pi then d = 2 * math.pi - d end
        if d > maxTurn then maxTurn = d end
    end
    checkTrue(maxTurn < math.rad(8), string.format("proof 線逐點折角 <8°（實得 %.1f°）", math.deg(maxTurn)))
end

scenario("急折點出彎：先收正姿態與橫偏，再解除爬行帽")
do
    local vp = { valid = true, geometryValid = true, halfW = 0.9, rMin = 4.32,
        wheelbase = 3.79, delta0Safe = 0.72, deltaVSafe = 0.24, maxSpeed = 120 }
    for _, dir in ipairs({ 1, -1 }) do
        local p = F.begin({ pts = { 0, 0, 60, 0, 60, dir * 80 },
            segSurface = { "paved", "paved" }, segWidth = { 4, 4 } }, 70, 4, vp)
        p.lookScale = 1.5
        while not p.ready do F.stepBuild(p, 4096) end
        local st = F.newState()
        F.setRuntimeLimits(st, 2.5, 6, 7, 2.25)
        F.control(p, st, 57, 0, 0, 28, DT) -- 頂點前 3m：已過放行點（rMin·tan45 − 支點＝3.37）
        local _, atExit = F.control(p, st, 60.3, dir * 2,
            dir * (math.pi / 2 - 0.3), 28, DT)
        checkTrue(atExit <= 12, "前視點已近對準但車身仍偏 17°：不能恢復巡航")
        local straight = F.newState()
        F.setRuntimeLimits(straight, 2.5, 6, 7, 2.25)
        local _, noPoseCap = F.control(p, straight, 60.3, dir * 2, dir * math.pi / 2, 28, DT)
        checkNear(st.profileSpeedKmh, noPoseCap, 1e-9,
            "幾何設計包絡與同位置收正後一致，不吃當下姿態的12帽")
        local _, offLane = F.control(p, st, 61.2, dir * 3, dir * math.pi / 2, 12, DT)
        checkTrue(offLane <= 12, "姿態已正但仍有1.2m橫偏：維持出彎保護")
        local _, settling = F.control(p, st, 60.8, dir * 6,
            dir * (math.pi / 2 - math.rad(10)), 12, DT)
        checkTrue(settling > 12, "出彎只剩10°與0.8m修正：交回連續姿態限速，不再固定爬行")
        local _, aligned = F.control(p, st, 60, dir * 8, dir * math.pi / 2, 12, DT)
        checkTrue(aligned > 12, "同一次出彎回到行駛線：解除爬行，正常加速")
        local comfort = F.begin({ pts = {0, 0, 60, 0, 60, dir * 80},
            segSurface = {"paved", "paved"}, segWidth = {4, 4} }, 70, 4, vp, F.STYLES.comfort)
        while not comfort.ready do F.stepBuild(comfort, 4096) end
        local cs = F.newState()
        F.setRuntimeLimits(cs, 2.5, 6, 7, 2.25)
        F.control(comfort, cs, 57, 0, 0, 28, DT)
        local _, comfortExit = F.control(comfort, cs, 60.8, dir * 6,
            dir * (math.pi / 2 - math.rad(10)), 12, DT)
        checkTrue(comfortExit <= 12, "舒適風格仍等到原來的收正門檻")

        local exact = F.newState()
        F.setRuntimeLimits(exact, 2.5, 6, 7, 2.25)
        F.control(p, exact, 57, 0, 0, 28, DT)
        local lx, ly = {}, {}
        for i = 1, 60 do lx[i], ly[i] = 60.6, dir * (i - 1) end
        assert(F.setExactLine(exact, lx, ly, 60, 60, 119))
        F.control(p, exact, 60.6, dir * 10, dir * math.pi / 2, 12, DT)
        F.clearOffset(exact)
        local _, afterExact = F.control(p, exact, 60.6, dir * 10, dir * math.pi / 2, 12, DT)
        checkTrue(afterExact > 12,
            "承諾線接手並越過急折點後：回到跟線不再受舊出彎帽限制")

        local pending = F.newState()
        local px, py = {}, {}
        local pn, p0, why, p1 = F.buildOffsetLine(p, 56, 100, 108, 120, 132, -1.25,
            0, px, py, nil, nil, nil, 0.8)
        assert(pn > 0, why)
        assert(F.setOffset(pending, 100, 108, 120, 132, -1.25, px, py, pn, p0, p1))
        F.setRuntimeLimits(pending, 2.5, 6, 7, 2.25)
        F.control(p, pending, 57, 0.8, 0, 28, DT)
        local _, preA = F.control(p, pending, 60 - dir * 1.6, dir * 3,
            dir * (math.pi / 2 - 0.3), 28, DT)
        checkTrue(preA <= 12, "遠處繞行尚未進入a：不能取消近處急折點的出彎收正")
        local _, entered = F.control(p, pending, 60 - dir * 1.6, dir * 41,
            dir * math.pi / 2, 12, DT)
        checkTrue(entered > 12, "真正進入繞行段後：交給承諾線，不復活原始折點帽")
        F.resetState(pending)
        assert(F.setOffset(pending, 100, 108, 120, 132, -1.25, px, py, pn, p0, p1))
        F.control(p, pending, 57, 0.8, 0, 28, DT)
        local _, lineAligned = F.control(p, pending, 60 - dir * 0.8, dir * 10,
            dir * math.pi / 2, 12, DT)
        checkTrue(lineAligned > 12, "pre-a已收正到真正承諾線：不強迫回另一條常駐線才放行")
    end
end

scenario("快取長路線：首次從實際車位定位，不從首段追趕游標")
do
    local p = buildRoute(straight(400, 4), 60)
    local st = F.newState()
    local _, _, remaining, arrived, err = F.control(p, st, 1200, 4, 0, 20, DT)
    checkNear(remaining, 396, 1e-9, "第一次控制就使用車位對應的剩餘路長")
    checkTrue(not arrived and math.abs(err) < math.pi / 2, "向前路線不得被誤判成掉頭")
    local loop = {}
    for i = 0, 40 do loop[#loop + 1], loop[#loop + 2] = i * 4, 0 end
    loop[#loop + 1], loop[#loop + 2] = 160, 3
    for i = 39, 0, -1 do loop[#loop + 1], loop[#loop + 2] = i * 4, 3 end
    p = buildRoute(loop, 60)
    st = F.newState()
    local _, _, remainLoop, _, errLoop = F.control(p, st, 20, 1.6, 0, 20, DT)
    checkTrue(st.idx < 13 and remainLoop > 200 and math.abs(errLoop) < math.pi / 2,
        "首段仍合理近：右側車道不得因後方反向臂近0.2m就跳過整個迴圈")
end

scenario("CONTACT_CAPACITY_KINK：2×容量＋1 點保留近處弧、容量尾段與窄路折點維持保守")
do
    local vp = { valid = true, geometryValid = true, halfW = 0.9, rMin = 4.32,
        wheelbase = 3.79, delta0Safe = 0.72, deltaVSafe = 0.24, maxSpeed = 100 }
    -- 尾端轉角在第 2×容量−1 點（容量 128 時＝原本寫死的 257 點路線），遠在圓角容量外（1009 容量改 256 後跟著放大）
    local last = 2 * MDADDynamics.FILLET_SOURCE_MAX - 1
    local tailY = (last - 2) * 60
    local function build(w)
        local r = { pts = { 0, 0, 60, 0, 60, 60 }, segSurface = {}, segWidth = {} }
        for i = 4, last do r.pts[#r.pts + 1], r.pts[#r.pts + 2] = 60, (i - 2) * 60 end
        r.pts[#r.pts + 1], r.pts[#r.pts + 2] = 120, tailY
        r.pts[#r.pts + 1], r.pts[#r.pts + 2] = 180, tailY
        for i = 1, last + 1 do r.segSurface[i], r.segWidth[i] = "paved", w end
        local p = F.begin(r, 70, 4, vp)
        while not F.stepBuild(p, 4096) do end
        return p, r
    end
    local p, r = build(8)
    checkTrue(p.filletN >= 1 and p.segKind[2] == MDADDynamics.SEG_ARC, "2×容量＋1 點近處 90° 彎仍建 ARC")
    checkTrue(p.filletBandValid, "容量降階不破壞 band 證明")
    checkEq(p.x[p.n], 180, "容量降階保留完整遠端 x")
    checkEq(p.y[p.n], tailY, "容量降階保留完整遠端 y")
    local tail = p.n - 2
    checkNear(p.curveV[tail], math.sqrt(9 * vp.rMin), 1e-9, "capacity 尾端直角仍吃 sqrt(aLat*rMin)")
    local st = F.newState()
    st.idx = tail - 1
    local _, _, _, _, err = F.control(p, st, 60, tailY - 6, math.pi / 2, 12, DT)
    checkTrue(math.abs(err) < 0.01 and st.kinkHeld ~= nil, "capacity 尾端切點前仍鉗制前視，不切內")
    local bandOK = true
    for i = 1, p.n - 1 do
        local a, b = p.segSourceA[i], p.segSourceB[i]
        for _, v in ipairs({ i, i + 1 }) do
            local da = MDADDynamics.distanceToSegmentSq(p.x[v], p.y[v],
                r.pts[2*a-1], r.pts[2*a], r.pts[2*a+1], r.pts[2*a+2])
            local db = MDADDynamics.distanceToSegmentSq(p.x[v], p.y[v],
                r.pts[2*b-1], r.pts[2*b], r.pts[2*b+1], r.pts[2*b+2])
            if math.min(da, db) > (4 - vp.halfW - MDADDynamics.ROAD_EDGE_MARGIN)^2 + 1e-8 then bandOK = false end
        end
    end
    checkTrue(bandOK, "source-map 仍覆蓋每段兩端，不借錯另一條臂")
    local narrow = build(3)
    checkEq(narrow.filletN, 0, "3m 路長車不能因容量修正假裝可建弧")
    checkNear(narrow.curveV[2], math.sqrt(9 * vp.rMin), 1e-9, "3m 路長車近處仍是低速 fallback")
    r = { pts = { 0, 0, 60, 0 }, segSurface = {}, segWidth = {} }
    for i = 3, 257 do r.pts[#r.pts + 1], r.pts[#r.pts + 2] = 60 + (i - 2) * 60, (i - 2) * 60 end
    for i = 1, 256 do r.segSurface[i], r.segWidth[i] = "paved", 3 end
    narrow = F.begin(r, 70, 4, vp)
    while not F.stepBuild(narrow, 4096) do end
    checkEq(narrow.filletN, 0, "257 點 3m 路的 45° 彎長車仍無可行圓角")
    checkNear(narrow.curveV[2], math.sqrt(9 * vp.rMin), 1e-9, "45° 長車 fallback 不放寬成高速")
end

scenario("HAIRPIN_PROJECTION_FORWARD_JUMP：投影交接須可達，短段高速／真正反向目標不受阻")
do
    local p = buildRoute({ 2014.25, 14735.25, 2004.75, 14744.75, 2002, 14700, 2002, 14600 }, 70)
    local st = F.newState()
    F.setLaneBias(st, 2.01)
    local rows = {
        { 2006.8359375, 14739.8203125, 2.356728365698421, 12.88 },
        { 2006.59375, 14740.078125, 2.309739500056473, 11.95 },
        { 2006.4140625, 14740.34375, 2.160421211100277, 11.36 },
    }
    -- 三幀是舊制往彎外打方向留下的軌跡（舊制在這三幀 err −39°）；1002t 起彎內側量車道折點、提早轉，這組位姿
    -- 閉環到不了——「不誤進 ROTATE」改由「髮夾彎內側以車道折點為基準」的閉環情境鎖。這裡只留投影連續與臂歸屬。
    local prev, continuous, correctArm = nil, true, true
    for _, r in ipairs(rows) do
        local _, _, rem = F.control(p, st, r[1], r[2], r[3], r[4], 0.1)
        local s = p.length - rem
        if prev and s - prev > 1 then continuous = false end
        if st.idx ~= 1 then correctArm = false end
        prev = s
    end
    checkTrue(continuous, "正式服三幀：不再一幀前跳 8.9m")
    checkTrue(correctArm, "正式服三幀：切線仍是進彎臂，不只鉗 remaining")
    -- 長車的切點區可包到兩臂較近處；車頭仍朝頂點、不朝出臂，不算真正交接。
    p.rMin = 6
    local largeTurn = F.newState()
    for _, r in ipairs(rows) do F.control(p, largeTurn, r[1], r[2], r[3], r[4], 0.1) end
    checkEq(largeTurn.idx, 1, "在大 rMin 交接區內但車頭仍朝入臂：仍不可跳臂")
    p.rMin = 3
    -- 靜止／低速的 1cm 出臂方向抖動不是轉彎完成；方向閘必須認車頭，不認這次位移。
    F.control(p, largeTurn, rows[3][1] + math.cos(p.segH[2]) * 0.01,
        rows[3][2] + math.sin(p.segH[2]) * 0.01, rows[3][3], 0, 0.1)
    checkEq(largeTurn.idx, 1, "頂點附近沿出臂抖動 1cm 不能跳臂")
    checkFalse(largeTurn.rotating, "頂點附近 1cm 抖動不能觸發 ROTATE")
    for i = 1, 18 do
        F.control(p, st, 2006.4140625 + (2004.75 - 2006.4140625) * i / 18,
            14740.34375 + (14744.75 - 14740.34375) * i / 18, 2.2, 10, 0.1)
    end
    F.control(p, st, 2004.72, 14744.25, -1.63, 10, 0.1)
    checkEq(st.idx, 2, "真正到達頂點後可交接出彎臂")
    p = buildRoute(straight(2001, 0.1), 100)
    st = F.newState()
    F.control(p, st, 0, 0, 0, 90, 0.1)
    local _, _, rem = F.control(p, st, 5, 0, 0, 90, 0.2)
    checkNear(p.length - rem, 5, 1e-9, "高速一幀走 50 個短段不被段數窗卡住")
    local arc = {}
    for i = 0, 1000 do
        local a = i * 0.0025
        arc[#arc + 1], arc[#arc + 2] = 40 * math.sin(a), 40 * (1 - math.cos(a))
    end
    p = buildRoute(arc, 100)
    st = F.newState()
    F.control(p, st, 0, 0, 0, 90, 0.1)
    _, _, rem = F.control(p, st, p.x[51], p.y[51], 0.125, 90, 0.2)
    checkNear(p.length - rem, p.s[51], 1e-9, "正常圓弧高速跨 50 個短段仍精確定位")
    p = buildRoute({ 0, 0, -100, 0 }, 70)
    F.resetState(st)
    F.control(p, st, 0, 0, 0, 10, 0.1)
    checkTrue(st.rotating, "換成真正反向目標仍可調頭")
    -- 真正的急髮夾會繞過 raw 頂點；不能把可達性做成「必須壓過頂點」而永遠卡入臂。
    for _, degrees in ipairs({ 140, 170 }) do
        local a = math.rad(degrees)
        p = F.begin({ pts = { 0, 0, 60, 0, 60 + 30 * math.cos(a), 30 * math.sin(a) },
            segSurface = { "paved", "paved" }, segWidth = { 4, 8 } }, 120, 4,
            { valid = true, geometryValid = true, halfW = 0.656, rMin = 2.26, wheelbase = 1.985,
                delta0Safe = 0.72, deltaVSafe = 0.24, maxSpeed = 120 })
        while not F.stepBuild(p, 4096) do end
        st = F.newState()
        local x, y, h, yaw, passed = 40, 0, 0, 0, false
        for _ = 1, 4000 do
            local steer, _, remaining = F.control(p, st, x, y, h, 12, 1 / 30)
            if p.length - remaining >= 75 then passed = true; break end
            local k = math.max(-0.4, math.min(0.4, steer * 0.4))
            yaw = yaw + (k * 12 / KMH - yaw) / 30 / 0.35
            h = h + yaw / 30
            x, y = x + math.cos(h) * 12 / KMH / 30, y + math.sin(h) * 12 / KMH / 30
        end
        checkTrue(passed, degrees .. "° 真髮夾閉環：可交接到出彎臂並前進 15m")
    end
    -- 讓位／倒車脫困期間 control 沒跑：玩家沿折返路線開到隔 5m 的另一臂，恢復時 resetControl
    -- 必須清掉可達歷史，否則真實新段被判不可達、黏在舊段（2026-09-27 review）。
    -- 違規證明：resetControl 不清 projS 即紅。
    p = buildRoute({ 0, 0, 60, 0, 60, 5, 0, 5 }, 70)
    st = F.newState()
    F.control(p, st, 10, 0, 0, 20, 0.1)
    local _, _, remStay = F.control(p, st, 10, 5, math.pi, 20, 0.1)
    checkTrue(p.length - remStay < 20, "同一幀跳到隔 5m 的另一臂：可達上界仍擋住（s="
        .. string.format("%.1f", p.length - remStay) .. "）")
    F.resetControl(st)
    local _, _, remBack = F.control(p, st, 10, 5, math.pi, 20, 0.1)
    checkNear(p.length - remBack, 115, 0.5, "讓位恢復後 resetControl 重新錨定：定位到玩家開到的另一臂")
    -- 2026-09-27 E2E replay（SemiBox 北行 Quiet St→Toadhop 路口）：18° 小折角＋3.1m 短段，車帶 1.8m 側偏越過段尾時，
    -- 投影夾在短段終點、車沿下一段已前進約 1m——可達上界卻只從夾住的 projS 起算（2×每幀位移＋0.5），
    -- 下一段候選永遠「太遠」，投影釘死、側偏越長越大，最後誤進 ROTATE。車已越過本段終點時，
    -- 上界要加上車沿下一段方向的前進量。違規證明：拿掉段尾延伸即 s 釘在短段終點。
    p = buildRoute({ 7888.72, 11400, 7888.96, 11381.95, 7888, 11379, 7888, 11300 }, 70)
    st = F.newState()
    local s0, sEnd = nil, nil
    for k = 0, 240 do
        local yy = 11384 - k * 0.05
        local xx = 7890.4 - k * 0.004
        local _, _, rem = F.control(p, st, xx, yy, -math.pi / 2, 18, 0.01)
        if k == 0 then s0 = p.length - rem end
        sEnd = p.length - rem
    end
    checkTrue(sEnd - s0 > 10, string.format("側偏越過短段段尾：投影繼續前進（前進 %.2f m，車走 12 m）", sEnd - s0))
end

scenario("0928l：地圖資料微反折（接點錯位 0.7m）刪頂點；真調頭不動；清過後投影跨得過去、不原地調頭")
do
    -- 2026-09-28 正式服 clip-19（東行）：…→(5161.5,11135.5)→(5180.5,11145.5)→(5180,11145)→(5231.5,11170.5)→…
    -- 中間那段 0.7m 往回走（兩次 ~161° 折返）。0927 的投影可達防護不跨車頭背向的相鄰段＝投影釘死在
    -- 反折點、車開過頭前視點落到車後＝原地調頭；調回來又跨不過＝繞圈 16～204 次（五趟、兩名玩家）。
    local spikePts = { 5104.14, 11102.27, 5161.5, 11135.5, 5180.5, 11145.5, 5180, 11145, 5231.5, 11170.5, 5253.5, 11181.5 }
    local spiky = { pts = spikePts, segWidth = { 8, 8, 5, 8, 8 },
        segSurface = { "paved", "paved", "unknown", "paved", "paved" } }
    local clean = F.despikeRoute(spiky)
    checkTrue(clean ~= spiky, "有反折點：回淺拷貝，不改原 route")
    checkEq(clean.despiked, 1, "刪掉 1 個頂點（第二個折返在刪完後已不是反折）")
    checkEq(#clean.pts, #spikePts - 2, "點數少一個")
    checkEq(#clean.segWidth, #clean.pts / 2 - 1, "段寬數量對齊點數")
    checkEq(#clean.segSurface, #clean.segWidth, "路面數量對齊段數")
    checkEq(#spiky.pts, 12, "原 route 不動（cutover 仍比對原 identity）")
    local function maxTurnOf(pts)
        local m = 0
        for k = 3, #pts - 3, 2 do
            local ax, ay = pts[k] - pts[k - 2], pts[k + 1] - pts[k - 1]
            local bx, by = pts[k + 2] - pts[k], pts[k + 3] - pts[k + 1]
            local t = math.abs(math.atan(ax * by - ay * bx, ax * bx + ay * by))
            if t > m then m = t end
        end
        return m
    end
    checkTrue(maxTurnOf(clean.pts) < math.rad(20),
        string.format("清完沒有折返（最大相鄰折角 %.1f°）", math.deg(maxTurnOf(clean.pts))))
    checkEq(clean.segSurface[2], "paved", "合併段的屬性取較長那臂（19m 的 paved，不是 0.7m 的 unknown）")

    -- 沒有反折：回原表（Trailer.shape 以 identity 快取）
    local plain = { pts = { 0, 0, 40, 0, 40, 40 }, segWidth = { 8, 8 }, segSurface = { "paved", "paved" } }
    checkTrue(F.despikeRoute(plain) == plain, "沒有反折點：回原表")
    -- 真調頭（兩臂都長，死路盡頭折返）不動
    local uturn = { pts = { 0, 0, 40, 0, 0, 4 }, segWidth = { 8, 8 }, segSurface = { "paved", "paved" } }
    checkTrue(F.despikeRoute(uturn) == uturn, "兩臂都長的真調頭不動")
    -- 連續鋸齒（0.13.1 拖車改寫線在路口 jog 的撤點殘留：退 1.1m、進 0.5m）：一次清乾淨
    local zig = { pts = { 0, 0, 10, 0, 9, 0.05, 9.5, 0.1, 9.1, 0.15, 25, 0.3 },
        segWidth = { 8, 8, 8, 8, 8 }, segSurface = { "paved", "paved", "paved", "paved", "paved" } }
    local zc = F.despikeRoute(zig)
    checkTrue((zc.despiked or 0) >= 2 and maxTurnOf(zc.pts) < math.rad(150),
        string.format("連續鋸齒清到沒有反折（刪 %d 點、最大折角 %.0f°）", zc.despiked or 0,
            math.deg(maxTurnOf(zc.pts))))
    -- 無 segWidth／segSurface（nav v2/v3）也能清
    local bare = F.despikeRoute({ pts = spikePts })
    checkTrue(bare.despiked == 1 and bare.segWidth == nil, "沒有段屬性的路線照樣清點")

    -- 閉環：車沿 ENE 路線以 12 km/h、靠右 1.5m 開過反折點。原路線＝投影釘死在反折點、ROTATE；清過＝投影一路前進。
    -- 違規證明：despikeRoute 直接回原表＝第二組也釘死紅。
    local function drivePast(route)
        local p = F.begin(route, 70, 4, nil)
        while not p.ready do F.stepBuild(p, 4096) end
        local st = F.newState()
        local hx, hy = 5231.5 - 5161.5, 11170.5 - 11135.5
        local hl = math.sqrt(hx * hx + hy * hy)
        hx, hy = hx / hl, hy / hl
        local h = math.atan(hy, hx)
        local rotated, sEnd = false, 0
        for k = 0, 500 do
            local d = k * 0.05 -- 25m：反折點前 5m 起開到後 20m；靠右 1.5m（實機常駐靠右，貼中線反而會在頂點平手跨過去）
            local x, y = 5171.6 + hx * d - hy * 1.5, 11140.8 + hy * d + hx * 1.5
            local _, _, rem = F.control(p, st, x, y, h, 12, 0.05)
            if st.rotating then rotated = true end
            sEnd = p.length - rem
        end
        return rotated, sEnd
    end
    local rotRaw, sRaw = drivePast(spiky)
    local rotClean, sClean = drivePast(clean)
    checkTrue(rotRaw and sRaw < 88.5, "原路線（證明缺陷存在）：投影釘在反折點 s≈87.8、開過頭就判原地調頭（s="
        .. string.format("%.1f", sRaw) .. " rotated=" .. tostring(rotRaw) .. "）")
    checkFalse(rotClean, "清過的路線：開過反折點不判原地調頭")
    checkTrue(sClean > 100, string.format("清過的路線：投影跟著車前進到反折點後 12m 以上（s=%.1f，車開到反折點後 15m）", sClean))
end

scenario("0928m：高速弧段前饋補足——弧上學高速增益後 FRAC 補到 0.9，緩彎外漂減半、增益被低估的車不切內、低速不變")
do
    -- 正式服 rc12 0200 KST 72 km/h R≈65 外漂 0.34→0.96、弧後殘差 1.8m 帶進反向彎；rc10 0135 StepVan 左彎外漂
    -- 0.66m 直路不修、右彎擦物。Plant：yaw 率一階追 YG·steer（遊戲側推的 yaw 增益與車速近似無關：0135 0.55-0.68、
    -- 0200 ≈1.0），τ 0.35；Driver 同式 cross-track（弧段 ×ARC）。違規證明：拿掉補足（FRAC 恆 0.7）＝兩個高速案紅。
    local D = MDADDynamics
    local VP = { valid = true, geometryValid = true, halfW = 0.81, rMin = 2.75, wheelbase = 2.41,
        delta0Safe = 0.72, deltaVSafe = 0.24, maxSpeed = 120, lookScale = 1.336 }
    local function sim(route, bias, car, kmh, tmax, observe, plantGain, seed)
        local dt = 1 / 30
        local p = F.begin(route, 120, 4, VP)
        while not p.ready do F.stepBuild(p, 4096) end
        local st = F.newState()
        F.setLaneBias(st, bias)
        F.setRuntimeLimits(st, 3, 6, 7, 1.2)
        st.yawGain = seed and seed.yg or 0.6
        if seed and seed.hi then st.yawGainHi, st.hiLearnT = seed.hi, 1 end
        local prevLat, t = nil, 0
        while t < tmax do
            local steer, _, rem, reached, _, _, latSigned = F.control(p, st, car.x, car.y, car.h, kmh, dt)
            local sNow = p.length - rem
            local latDev = latSigned - F.laneBiasAt(p, bias, st.idx, sNow)
            local dLat = prevLat and (latDev - prevLat) / dt or nil
            if dLat and (dLat > 5 or dLat < -5) then dLat = nil end
            prevLat = latDev
            local xg, xm = nil, nil
            if st.curveHardActive then xg, xm = D.CROSS_TRACK_ARC_GAIN, D.CROSS_TRACK_ARC_MAX end
            local u = steer - D.crossTrackSteer(latDev, kmh, dLat, xg, xm)
            if u > 5 then u = 5 elseif u < -5 then u = -5 end
            if u < 0.02 and u > -0.02 then u = 0 end
            st.appliedSteer = u
            local v = kmh / 3.6
            local wT = (plantGain or 0.6) * u
            local wMax = v / VP.rMin
            if wT > wMax then wT = wMax elseif wT < -wMax then wT = -wMax end
            car.w = car.w + (wT - car.w) * (dt / 0.35)
            car.h = car.h + car.w * dt
            car.x = car.x + math.cos(car.h) * v * dt
            car.y = car.y + math.sin(car.h) * v * dt
            observe(sNow, latDev)
            if reached or sNow > p.length - 3 then break end
            t = t + dt
        end
    end
    -- S 彎：直 120 → 左折 35°（圓角 R）→ 直 gap → 右折回 → 直，路寬讓帶子放得下 R
    local function sCurve(kmh, R, gap, plantGain, seed, stateOut)
        local ang = math.rad(35)
        local w = 2 * (R * (1 - math.cos(ang / 2)) + VP.halfW + 0.45)
        if w < 7 then w = 7 end
        local tl = R * math.tan(ang / 2)
        local seg = gap + 2 * tl
        local x2, y2 = 120 + seg * math.cos(-ang), seg * math.sin(-ang)
        local route = { pts = { 0, 0, 120, 0, x2, y2, x2 + 120, y2 }, segSurface = { "paved", "paved", "paved" },
            segWidth = { w, w, w } }
        local out, cut = 0, 0
        sim(route, 0.5, { x = 30, y = 0.5, h = 0, w = 0 }, kmh, 40, function(sNow, latDev)
            if sNow > 110 and sNow < 120 + tl + 5 then -- 左彎外側＝右＝+
                if latDev > out then out = latDev end
                if -latDev > cut then cut = -latDev end
            end
            if sNow > 120 + seg - tl - 5 and sNow < 120 + seg + tl + 5 then
                if -latDev > out then out = -latDev end
                if latDev > cut then cut = latDev end
            end
        end, plantGain, seed)
        return out, cut
    end
    -- (a) 高速增益已學到（=plant 0.6）：補足到 0.9。違規證明：補足拿掉＝兩行紅。
    local o72 = sCurve(72, 65, 20, 0.6, { yg = 0.6, hi = 0.6 })
    local o45 = sCurve(45, 30, 10, 0.6, { yg = 0.6, hi = 0.6 })
    checkTrue(o72 < 0.95, string.format("72 km/h R65：弧段外漂 %.2fm < 0.95（FRAC 0.7 時 1.24）", o72))
    checkTrue(o45 < 0.65, string.format("45 km/h R30：弧段外漂 %.2fm < 0.65（FRAC 0.7 時 0.98）", o45))
    -- (b) 高速增益被低估的車（E2E rc13 RaceCar34：低速估 0.75、79 km/h 實 ≈1.15）：沒學到前照舊 0.7，
    --   第一個弧上學到後才補足——拿低速增益直接補足（舊 ramp）＝切內 1.2m 級。違規證明：補足改用低速增益＝紅。
    local _, cutFast = sCurve(79, 81, 20, 1.15, { yg = 0.75 })
    checkTrue(cutFast < 0.6, string.format("79 km/h R81 增益被低估：切內 %.2fm < 0.6", cutFast))
    -- (c) 學到的高速增益接近 plant（弧上 yaw／steer 各自 EWMA 相除）
    do
        local ang = math.rad(35)
        local R2 = 81
        local tl = R2 * math.tan(ang / 2)
        local x2, y2 = 120 + (20 + 2 * tl) * math.cos(-ang), (20 + 2 * tl) * math.sin(-ang)
        local w2 = 2 * (R2 * (1 - math.cos(ang / 2)) + VP.halfW + 0.45)
        local dt, st = 1 / 30, F.newState()
        local p2 = F.begin({ pts = { 0, 0, 120, 0, x2, y2, x2 + 120, y2 }, segSurface = { "paved", "paved", "paved" },
            segWidth = { w2, w2, w2 } }, 120, 4, VP)
        while not p2.ready do F.stepBuild(p2, 4096) end
        F.setLaneBias(st, 0.5)
        F.setRuntimeLimits(st, 3, 6, 7, 1.2)
        st.yawGain = 0.75
        local car = { x = 30, y = 0.5, h = 0, w = 0 }
        for _ = 1, 30 * 12 do
            local u = F.control(p2, st, car.x, car.y, car.h, 79, dt)
            st.appliedSteer = u
            local v = 79 / 3.6
            car.w = car.w + (1.15 * u - car.w) * (dt / 0.35)
            car.h = car.h + car.w * dt
            car.x, car.y = car.x + math.cos(car.h) * v * dt, car.y + math.sin(car.h) * v * dt
        end
        checkTrue(st.yawGainHi and st.yawGainHi > 0.95 and st.yawGainHi < 1.35 and (st.hiLearnT or 0) >= 0.5,
            string.format("高速弧段學到的增益 %.2f 接近 plant 1.15（學 %.1fs）", st.yawGainHi or -1, st.hiLearnT or 0))
        -- 側滑（Driver ESC 收掉 steer、yaw 超過物理上限）的幀不進高速學習：0928o E2E rc20 1017 58 km/h 側滑
        -- 一幀 1.06→3.00、之後前饋縮到門檻下再也學不回來。違規證明：拿掉 escLimited 門檻＝紅。
        local st3, car3 = F.newState(), { x = 30, y = 0.5, h = 0, w = 0 }
        F.setLaneBias(st3, 0.5)
        F.setRuntimeLimits(st3, 3, 6, 7, 1.2)
        st3.yawGain = 0.75
        local g0, slid = nil, 0
        for _ = 1, 30 * 12 do
            local u = F.control(p2, st3, car3.x, car3.y, car3.h, 79, dt)
            local v = 79 / 3.6
            local slide = g0 ~= nil and slid < 8
            if not slide and g0 == nil and (st3.hiLearnT or 0) >= 0.8 and (st3.ffSteer or 0) >= 0.1 then
                g0, slide = st3.yawGainHi, true
            end
            if slide then
                slid = slid + 1
                st3.appliedSteer, st3.escLimited = 0, true
                car3.w = 1.05
            else
                st3.appliedSteer, st3.escLimited = u, false
                car3.w = car3.w + (1.15 * u - car3.w) * (dt / 0.35)
            end
            car3.h = car3.h + car3.w * dt
            car3.x, car3.y = car3.x + math.cos(car3.h) * v * dt, car3.y + math.sin(car3.h) * v * dt
            if slid == 8 then break end
        end
        F.control(p2, st3, car3.x, car3.y, car3.h, 79, dt)
        checkTrue(g0 ~= nil and slid == 8 and math.abs((st3.yawGainHi or 0) - g0) < 0.05,
            string.format("弧上側滑 8 幀（ESC 收掉 steer、yaw 1.05 rad/s）：高速增益不動 %.2f → %.2f",
                g0 or -1, st3.yawGainHi or -1))
    end
    -- 低速 R≈11 90°（車道 1.0 在彎外側）：30 km/h 以下不走高速補足。0929a 前饋改照 R+l 時 FRAC 0.7 外漂 0.63
    -- 超界，FRAC 提到 0.75 後回到界內（見 CURVE_FF_FRAC 註解）。
    local R = 11
    local w = 2 * (R * (1 - math.cos(math.pi / 4)) + VP.halfW + 0.4)
    local cutIn, cutOut = 0, 0
    sim({ pts = { 0, -40, 0, 0, 40, 0 }, segSurface = { "paved", "paved" }, segWidth = { w, w } }, 1.0,
        { x = -1, y = -40, h = math.pi / 2, w = 0 }, 25, 25, function(sNow, latDev)
            if sNow > 30 and sNow < 55 then
                if -latDev > cutIn then cutIn = -latDev end
                if latDev > cutOut then cutOut = latDev end
            end
        end)
    checkTrue(cutIn < 0.3 and cutOut < 0.5,
        string.format("25 km/h R11 外側車道：切內 %.2f < 0.3、外漂 %.2f < 0.5（0928p 0.19／0.39）", cutIn, cutOut))
end

scenario("0928n：路口 1m 橫移（左右各 90° 的 Z 字）收成中點；真轉角與夠長的橫移不動；清過後照直線開、不原地調頭")
do
    -- E2E rc16 0015（5th St 東行）：…→(12157,1655)→(12300,1655)→(12300,1655.5)→(12300,1656)→(12393,1656)→…
    -- 兩段長路之間夾 1m 的南北短段，剖面當兩個直角：車 14-17 km/h 開過頭、判原地調頭、繞圈 4 次交還。
    local jogPts = { 12157, 1589, 12157, 1655, 12300, 1655, 12300, 1655.5, 12300, 1656, 12393, 1656, 12506, 1656 }
    local jog = { pts = jogPts, segWidth = { 10, 10, 6, 6, 10, 10 },
        segSurface = { "paved", "paved", "gravel", "gravel", "paved", "paved" } }
    local c = F.despikeRoute(jog)
    checkTrue(c ~= jog and (c.despiked or 0) == 2, "Z 字橫移收成一點（刪 " .. tostring(c.despiked) .. " 點）")
    -- 1002t：中點兩側各在臂上 4×橫移處加錨點（斜線只在錨點與中點之間）：刪 2 點、加 2 錨點
    checkEq(#c.pts, #jogPts, "點數＝刪兩個、加兩個錨點")
    checkEq(#c.segWidth, #c.pts / 2 - 1, "段寬數量對齊")
    checkEq(#c.segSurface, #c.segWidth, "路面數量對齊")
    checkNear(c.pts[5], 12296, 1e-9, "錨點在進入臂上、離橫移 4×1m")
    checkNear(c.pts[7], 12300, 1e-9, "中點 x")
    checkNear(c.pts[8], 1655.5, 1e-9, "中點 y＝橫移中間")
    checkNear(c.pts[9], 12304, 1e-9, "錨點在離開臂上、離橫移 4×1m")
    checkEq(c.segSurface[2], "paved", "進入段屬性不變")
    checkEq(c.segSurface[4], "paved", "離開段屬性取原離開段（不是短段的 gravel）")
    checkEq(c.segWidth[2], 10, "錨點外的進入臂照原寬")
    checkEq(c.segWidth[3], 9, "斜線段寬扣掉橫移量（10−1）")
    checkEq(c.segWidth[4], 9, "斜線段寬扣掉橫移量（離開側）")
    checkEq(c.segWidth[5], 10, "錨點外的離開臂照原寬")
    local maxT = 0
    for k = 5, #c.pts - 3, 2 do
        local ax, ay = c.pts[k] - c.pts[k - 2], c.pts[k + 1] - c.pts[k - 1]
        local bx, by = c.pts[k + 2] - c.pts[k], c.pts[k + 3] - c.pts[k + 1]
        local t = math.abs(math.atan(ax * by - ay * bx, ax * bx + ay * by))
        if t > maxT then maxT = t end
    end
    checkTrue(maxT < math.rad(8), string.format("橫移之後沒有直角（最大折角 %.2f°，錨點設計 ≤7.1°）", math.deg(maxT)))
    -- 真轉角：進出方向差 90°、中間短段也不收（北行接一小段再東行）
    local corner = { pts = { 0, 0, 0, 40, 0.5, 40.5, 1, 41, 40, 41 }, segWidth = { 8, 8, 8, 8 },
        segSurface = { "paved", "paved", "paved", "paved" } }
    checkTrue(F.despikeRoute(corner) == corner, "真轉角（進出方向差 90°）不動")
    -- 0929a 放寬：橫移上限看兩臂路寬（lat ≤ 寬 − 2.4）與 JOG_MAX_M（4m），兩臂至少 4×lat 長。
    -- 42.21 Flaherty Road：(8106,11275)→(8106,11204.5)→(8104,11204.5)→(8104,11139.5)，中間 2.0m 經 15m 寬橫街
    -- ＝舊門檻「合計 <2m」剛好收不到，E2E rc23 2004 在該點投影卡住、原地調頭 4 次交還。違規證明：上限退回 2m＝紅。
    local fl = { pts = { 8106, 11275, 8106, 11204.5, 8104, 11204.5, 8104, 11139.5, 8100, 11118 },
        segWidth = { 8, 15, 8, 8 }, segSurface = { "paved", "paved", "paved", "paved" } }
    local flc = F.despikeRoute(fl)
    checkTrue(flc ~= fl and flc.despiked == 1 and math.abs(flc.pts[5] - 8105) < 1e-9,
        "Flaherty 2m 橫移（兩臂 8m、接點經 15m 橫街）收成中點 x=8105")
    checkEq(flc.segWidth[3], 6, "中點之後的斜線段取原離開段路寬扣橫移（8−2，不是橫街的 15m）")
    checkEq(flc.segWidth[4], 8, "離開側錨點之外照原離開段路寬")
    local wide = { pts = { 0, 0, 40, 0, 40, 3, 80, 3 }, segWidth = { 8, 8, 8 }, segSurface = { "paved", "paved", "paved" } }
    checkTrue(F.despikeRoute(wide) ~= wide, "8m 路上 3m 橫移收（中點離兩臂中心 1.5m，路寬容得下）")
    local narrow = { pts = { 0, 0, 40, 0, 40, 3, 80, 3 }, segWidth = { 4, 4, 4 }, segSurface = { "paved", "paved", "paved" } }
    checkTrue(F.despikeRoute(narrow) == narrow, "4m 路上 3m 橫移不收（路寬容不下中點線）")
    local big = { pts = { 0, 0, 40, 0, 40, 5, 80, 5 }, segWidth = { 12, 12, 12 }, segSurface = { "paved", "paved", "paved" } }
    checkTrue(F.despikeRoute(big) == big, "5m 橫移不收（超過 JOG_MAX_M）")
    -- rc53 0002（2nd St→Oak St，8m 路口）：整 4.0m 的錯位＝上界本身；舊上界 4 以 `l² ≥ 4²` 當臂、兩個 90° fallback 頂點留著
    -- （1002m）。違規證明：JOG_MAX_M 退回 4＝紅。
    local four = { pts = { 12106, 7183, 12106, 6900, 12110, 6900, 12110, 6836 }, segWidth = { 8, 8, 8 },
        segSurface = { "paved", "paved", "paved" } }
    local fc = F.despikeRoute(four)
    checkTrue(fc ~= four and fc.despiked == 1 and math.abs(fc.pts[5] - 12108) < 1e-9, "8m 路上整 4m 橫移收成中點 x=12108")
    -- 1002t：靠右 2m（8m 路×1.0）開過收直的 4m 錯位，車身不出兩臂路緣（斜線段寬 8−4＝4 讓 laneRoom 把靠右收到 0.5）。
    --   違規證明：斜線段寬不扣橫移＝車心在中點離進入臂中心 4m、車身出路緣 0.9m 紅。
    do
        local VPk = { valid = true, geometryValid = true, halfW = 0.9, rMin = 4.3, wheelbase = 3.0,
            delta0Safe = 0.6, deltaVSafe = 0.2, maxSpeed = 120, lookScale = 1.4 }
        local pk = F.begin(fc, 60, 4, VPk)
        while not pk.ready do F.stepBuild(pk, 4096) end
        local worst = -99
        for sq = 1, pk.length - 1, 0.25 do
            local idx = F.segIndexAt(pk, sq)
            local lane = F.laneBiasAt(pk, 2.0, idx, sq)
            local x, y = pointAt(pk, sq)
            local h = pk.segH[idx]
            local cx = x - math.sin(h) * lane
            local cy = y + math.cos(h) * lane
            local over
            if cy >= 6900 then over = math.abs(cx - 12106) + VPk.halfW - 4
            else over = math.abs(cx - 12110) + VPk.halfW - 4 end
            if over > worst then worst = over end
        end
        checkTrue(worst <= 0.05, string.format("靠右 2m 開過收直的 4m 錯位：車身不出路緣（最多超出 %.2fm）", worst))
    end
    local four6 = { pts = { 12106, 7183, 12106, 6900, 12110, 6900, 12110, 6836 }, segWidth = { 6, 6, 6 },
        segSurface = { "paved", "paved", "paved" } }
    checkTrue(F.despikeRoute(four6) == four6, "6m 路上的 4m 橫移仍由路寬閘擋下（4 > 6−2.4）")
    local shortArm = { pts = { 0, 0, 6, 0, 6, 2, 12, 2 }, segWidth = { 8, 8, 8 }, segSurface = { "paved", "paved", "paved" } }
    checkTrue(F.despikeRoute(shortArm) == shortArm, "臂只有 6m 的 2m 橫移不收（臂要 ≥ 4×橫移）")
    -- 共線的短段（只是多一個點）不是橫移
    local colinear = { pts = { 0, 0, 40, 0, 40.5, 0, 41, 0, 80, 0 }, segWidth = { 8, 8, 8, 8 },
        segSurface = { "paved", "paved", "paved", "paved" } }
    checkTrue(F.despikeRoute(colinear) == colinear, "共線短段不動")
    -- 1002t：街道接點的小錯位（Salt River Road 西口 (12877.5,6900.5)→(12878.5,6900)：1.1m 偏 26.6°、橫移 0.5m）也收；
    -- 舊制「短段偏離 >30°」放過它＝兩個 26.6° 折點塞不下圓角變 fallback，整條路線最慢 17.9 km/h 在這裡。
    -- 違規證明：偏離門檻退回 30°＝紅。偏 <10°（近共線）仍不動。
    local small = { pts = { 12791.5, 6900.5, 12877.5, 6900.5, 12878.5, 6900, 12900, 6900, 13167, 6900 },
        segWidth = { 5, 5, 6, 6 }, segSurface = { "gravel", "gravel", "gravel", "gravel" } }
    local cs = F.despikeRoute(small)
    checkTrue(cs ~= small and (cs.despiked or 0) >= 1, "接點 1.1m 偏 26.6° 的 0.5m 錯位收成中點")
    do
        local ps = F.begin(cs, 90, 4)
        while not ps.ready do F.stepBuild(ps, 4096) end
        local vmin = math.huge
        for i = 1, ps.n do
            if ps.s[i] < ps.length - 10 and ps.v[i] < vmin then vmin = ps.v[i] end
        end
        checkTrue(ps.filletFallbackN == 0 and vmin * 3.6 > 60,
            string.format("收直後沒有 fallback 折點、全線最低 %.1f km/h（>60）", vmin * 3.6))
    end
    local near = { pts = { 0, 0, 40, 0, 44, 0.5, 84, 0.5 }, segWidth = { 8, 8, 8 },
        segSurface = { "paved", "paved", "paved" } }
    checkTrue(F.despikeRoute(near) == near, "4m 偏 7°（近共線）不動")
    -- 閉環：14-17 km/h 沿清過的線開過橫移點，不進原地調頭
    local p = F.begin(c, 60, 4)
    while not p.ready do F.stepBuild(p, 4096) end
    local st = F.newState()
    F.setRuntimeLimits(st, 3, 6, 7, 1.2)
    local car = { x = 12250, y = 1655, h = 0 }
    local rot, dt = false, 1 / 30
    for _ = 1, 30 * 20 do
        local steer = F.control(p, st, car.x, car.y, car.h, 15, dt)
        if st.rotating then rot = true end
        car.h = car.h + (steer or 0) * 0.12 * dt
        local v = 15 / 3.6
        car.x, car.y = car.x + math.cos(car.h) * v * dt, car.y + math.sin(car.h) * v * dt
    end
    checkTrue(not rot and car.x > 12300 + 20, string.format("開過橫移點不原地調頭（x=%.1f）", car.x))
    -- 閉環：25 km/h 沿清過的 Flaherty 線南行開過橫移點，不進原地調頭
    local pf = F.begin(flc, 60, 4)
    while not pf.ready do F.stepBuild(pf, 4096) end
    local sf = F.newState()
    F.setRuntimeLimits(sf, 3, 6, 7, 1.2)
    local cf = { x = 8106, y = 11265, h = -math.pi / 2 }
    local rotF = false
    for _ = 1, 30 * 14 do
        local steer = F.control(pf, sf, cf.x, cf.y, cf.h, 25, dt)
        if sf.rotating then rotF = true end
        cf.h = cf.h + (steer or 0) * 0.12 * dt
        local v = 25 / 3.6
        cf.x, cf.y = cf.x + math.cos(cf.h) * v * dt, cf.y + math.sin(cf.h) * v * dt
    end
    checkTrue(not rotF and cf.y < 11175, string.format("Flaherty 橫移點 25 km/h 開過去不原地調頭（y=%.1f）", cf.y))
end

scenario("0928o：弧長短於前視的彎——窗內有弧就追切線（不用弦角提前轉入）、切線含常駐車道斜率、前饋出弧前收尾")
do
    -- E2E rc16–rc18（0928n）中速彎 25–55 km/h 切內 0.7–1.8m。三個來源（真 Follower＋離線 yaw 滯後 plant 逐一分離）：
    -- ① 弧長（30° 彎 ~11m）短於前視（15–17m）時前視點越過整段弧，車所在段與前視點所在段都不是弧 → 切線追蹤
    --    關閉、pure pursuit 弦角朝彎後的點提前轉入（rc18 2005 51 km/h：弧前 2m err 0.14–0.22、steer 0.8–1.2，
    --    切內 1.57m、對線帽壓到 23；rc16 0118 切內 1.5m 後 blocked 急停）。
    -- ② 切線只取中心線方向：彎前常駐車道收窄（期望線 2.21→1.57）時車頭不動，只剩 0.77/v 的 cross-track。
    -- ③ 前饋進弧有 lead 爬升、出弧一刀歸零：yaw 滯後讓車頭出口後多轉 0.1 rad、切進彎內 0.5m。
    -- 圓角半徑由彎後 10–12m 的下一個頂點限制（真實路網折線常見），弧長 8.7–10.6m < 前視。
    -- plant：yaw 率一階追 G·u；0928o telemetry 擬合 G 0.5–1.1、τ 0.25–0.48（中位 0.85／0.33）。
    local D = MDADDynamics
    local VP = { valid = true, geometryValid = true, halfW = 0.81, rMin = 2.75, wheelbase = 2.41,
        delta0Safe = 0.72, deltaVSafe = 0.24, maxSpeed = 120, lookScale = 1.336 }
    -- 1235 起 6° 的收尾折角會補小弧（剛出彎）；kink 給 3.9＝半徑一樣受這個頂點限制、但不補
    local function run(kmh, angDeg, arm, turn, bias, G, TAU, width, kink)
        width = width or 10
        local a1 = math.rad(angDeg) * turn
        local a2 = a1 + math.rad(kink or 6) * turn
        local x1, y1 = 120 + arm * math.cos(a1), arm * math.sin(a1)
        local x2, y2 = x1 + 90 * math.cos(a2), y1 + 90 * math.sin(a2)
        local p = F.begin({ pts = { 0, 0, 120, 0, x1, y1, x2, y2 }, segSurface = { "paved", "paved", "paved" },
            segWidth = { width, width, width } }, 120, 4, VP)
        while not p.ready do F.stepBuild(p, 4096) end
        local a0, a9
        for i = 1, p.n - 1 do
            if p.segKind[i] == D.SEG_ARC then
                a0 = a0 or p.s[i]
                if a9 == nil or p.s[i] <= a9 + 0.01 then a9 = p.s[i + 1] end
            end
        end
        local st = F.newState()
        F.setLaneBias(st, bias)
        F.setRuntimeLimits(st, 3, 6, 7, 3.0)
        st.yawGain = G
        local look = F.lookaheadM(kmh, VP.lookScale)
        local car = { x = 40, y = F.laneBiasAt(p, bias, 1, 40), h = 0, w = 0 }
        local dt, t, prevLat = 1 / 30, 0, nil
        local r = { pp = 0, inMax = 0, outMax = 0, entryIn = 0, postIn = 0, ffMid = 0, ffEnd = 0 }
        while t < 30 do
            local steer, _, rem, _, _, _, latSigned = F.control(p, st, car.x, car.y, car.h, kmh, dt)
            local sNow = p.length - rem
            -- ① 弧在車與前視點之間（前視點已越過弧尾、車還沒進弧）的每一幀都必須追切線
            if sNow > a9 - look + 0.5 and sNow < a0 - 0.1 and st.tangentOn ~= true then r.pp = r.pp + 1 end
            local latDev = latSigned - F.laneBiasAt(p, bias, st.idx, sNow)
            local dLat = prevLat and (latDev - prevLat) / dt or nil
            if dLat and (dLat > 5 or dLat < -5) then dLat = nil end
            prevLat = latDev
            local xg, xm
            if st.curveHardActive then xg, xm = D.CROSS_TRACK_ARC_GAIN, D.CROSS_TRACK_ARC_MAX end
            local u = steer - D.crossTrackSteer(latDev, kmh, dLat, xg, xm)
            if u > 5 then u = 5 elseif u < -5 then u = -5 end
            if u < 0.02 and u > -0.02 then u = 0 end
            st.appliedSteer = u
            local v = kmh / 3.6
            local wT = G * u
            local wMax = v / VP.rMin
            if wT > wMax then wT = wMax elseif wT < -wMax then wT = -wMax end
            car.w = car.w + (wT - car.w) * (dt / TAU)
            car.h = car.h + car.w * dt
            car.x = car.x + math.cos(car.h) * v * dt
            car.y = car.y + math.sin(car.h) * v * dt
            local inward = turn * latDev -- 右轉（turn>0）的彎內＝l 正向
            if sNow > a0 - 25 and sNow < a9 + 12 then
                if inward > r.inMax then r.inMax = inward end
                if -inward > r.outMax then r.outMax = -inward end
            end
            if sNow > a0 - 15 and sNow <= a0 and inward > r.entryIn then r.entryIn = inward end
            if sNow > a9 and sNow < a9 + 12 and inward > r.postIn then r.postIn = inward end
            local af = math.abs(st.ffSteer or 0)
            if sNow > (a0 + a9) * 0.5 - 1 and sNow < (a0 + a9) * 0.5 + 1 and af > r.ffMid then r.ffMid = af end
            if sNow > a9 - 0.8 and sNow < a9 and af > r.ffEnd then r.ffEnd = af end
            if sNow > a9 + 15 then break end
            t = t + dt
        end
        return r
    end
    local cases = { { 50, 30, 12, 1, 0 }, { 50, 30, 12, -1, 0 }, { 45, 28, 12, 1, 1.5 }, { 45, 28, 12, -1, 1.5 },
        { 40, 35, 10, 1, 2 }, { 40, 35, 10, -1, 2 } }
    local ppMax, inTyp, outTyp, postStrong, entryInner, endRatio = 0, 0, 0, 0, 0, 0
    for _, c in ipairs(cases) do
        local typ = run(c[1], c[2], c[3], c[4], c[5], 0.85, 0.33)
        local strong = run(c[1], c[2], c[3], c[4], c[5], 1.0, 0.25)
        if typ.pp > ppMax then ppMax = typ.pp end
        if typ.inMax > inTyp then inTyp = typ.inMax end
        if typ.outMax > outTyp then outTyp = typ.outMax end
        if strong.postIn > postStrong then postStrong = strong.postIn end
        local lone = run(c[1], c[2], c[3], c[4], c[5], 0.85, 0.33, nil, 3.9) -- 後面沒有弧：前饋收到底
        if lone.ffMid > 0 and lone.ffEnd / lone.ffMid > endRatio then endRatio = lone.ffEnd / lone.ffMid end
    end
    checkEq(ppMax, 0, "① 弧在車與前視點之間：每一幀都追切線（舊制 2–5 幀弦角提前轉入）")
    checkTrue(inTyp < 0.3, string.format("典型 plant（G 0.85／τ 0.33）六種彎：切內 %.2fm < 0.3（舊制 0.73）", inTyp))
    checkTrue(outTyp < 0.7, string.format("典型 plant 外漂 %.2fm < 0.7（舊制 0.33；切線追常駐車道後外漂略增）", outTyp))
    -- ② 7m 窄路內側車道：彎前常駐車道 1.5→1.0（bias 2.0：1.7→0.9）收窄，車頭要跟著轉（舊制 0.17–0.35）
    for _, c in ipairs({ { 35, 45, 10, 1.5 }, { 40, 35, 10, 2.0 }, { 45, 30, 12, 1.5 } }) do
        local strong = run(c[1], c[2], c[3], 1, c[4], 1.0, 0.25, 7)
        if strong.entryIn > entryInner then entryInner = strong.entryIn end
    end
    checkTrue(entryInner < 0.2, string.format("② 7m 窄路內側車道右彎：進弧時切內 %.2fm < 0.2（不轉斜率 0.17–0.35）", entryInner))
    -- ②′ 斜率取在車前 0.2 s（yaw 滯後）：6m 路 50 km/h 30° 內側車道，車道 ramp 不讓車多轉進彎內（當下斜率 0.35）。
    --   0928p 時這條鎖的是 7m 路慢 plant 的出彎外漂；0929a 前饋加車道 ramp 曲率後外漂已由前饋處理，差別改在切內。
    local lag = run(50, 30, 12, 1, 1.5, 1.0, 0.25, 6)
    checkTrue(lag.inMax < 0.3, string.format("②′ 6m 路內側車道 50 km/h：車道 ramp 段切內 %.2fm < 0.3（當下斜率 0.35）",
        lag.inMax))
    checkTrue(endRatio < 0.35, string.format("③ 前饋出弧前收尾：弧尾 0.8m 內 ≤ 弧中 35%%（實得 %.0f%%）", endRatio * 100))
    checkTrue(postStrong < 0.25, string.format("③ 反應快的 plant（G 1.0／τ 0.25）出弧後切內 %.2fm < 0.25（舊制 0.54）", postStrong))

    scenario("0929a：弧段前饋照實際行駛線的曲率——車道偏移讓弧半徑變 R∓l、彎前後車道收窄的 ramp 也有曲率")
    -- 只給中心線 1/R 時（0928p）：6m 路內側車道（右轉靠右）彎前車道往中線收、出彎放回，ramp 的 l'' 峰值
    -- 6·dl/L² 與 R20 弧同量級；前饋照中心弧轉＝彎中留在內側、出彎車道放回時少轉＝外漂，慢 plant
    -- （G 0.7／τ 0.35）45 km/h 35° 出彎外漂 0.78m（FRAC 0.75）。外側車道（左轉靠右）走的是 R+l 的弧，照 1/R
    -- 前饋＝轉過頭切內 0.34m。違規證明：車道 ramp 曲率不進前饋＝①紅；弧曲率不換成 R∓l＝②紅（情境 37 也紅）。
    local laneOut = 0
    for _, c in ipairs({ { 45, 35, 10 }, { 50, 30, 12 } }) do
        local r = run(c[1], c[2], c[3], 1, 1.5, 0.7, 0.35, 6)
        if r.outMax > laneOut then laneOut = r.outMax end
    end
    checkTrue(laneOut < 0.68, string.format(
        "① 6m 路內側車道、慢 plant：車道 ramp 曲率進前饋後出彎外漂 %.2fm < 0.68（只給 1/R 0.78）", laneOut))
    local outer = run(50, 30, 12, -1, 1.5, 1.0, 0.25, 6)
    checkTrue(outer.inMax < 0.26, string.format(
        "② 6m 路外側車道（左轉靠右）：前饋照 R+l 後切內 %.2fm < 0.26（照 1/R 0.34）", outer.inMax))
end

-- 1235（卡 #771）：剛出彎的小折角補了小弧之後，前一個彎的弧尾前饋。路線是第一根路燈的真實測點（21.6° 左 R 47，直 11 m 後 5.2° 左，再
-- 24.6 m 燈在右側），plant 取實機片段擬合的 GTR（G 0.85、yaw 幾乎不延遲）。不補＝車頭還落後就出彎、一路往燈那邊飄。
-- 急彎那一側由 0928o「典型 plant 六種彎切內 < 0.3」守（30–35° R 20 後面接 6°）。
-- 違規證明（temp/card771/fix/vp）：小弧內側餘裕照寬的那臂＝(room) 紅；FF_HI.tinyLead 0（弧尾照舊收到底）＝(lamp) 紅；併段推滿（拿掉 tinyArc 分支）＝0928o 切內紅。
scenario("1235：剛出彎的小弧——前一個彎的弧尾先轉掉一部分，路燈旁外飄變少")
do
    local D = MDADDynamics
    local VP = { valid = true, geometryValid = true, halfW = 0.8, rMin = 2.64, wheelbase = 2.6,
        delta0Safe = 0.72, deltaVSafe = 0.24, maxSpeed = 120, lookScale = 1.3 }
    local LX, LY = 5284.5, 8147.5
    local function lampGap(tinyOn) -- 車身中心離路燈最近幾公尺；第二個回傳＝剖面有沒有小弧
        local was = D.FILLET_TINY_RAD
        if not tinyOn then D.FILLET_TINY_RAD = D.FILLET_SMALL_RAD end
        local p = F.begin({ pts = { 5141, 8163, 5142.5, 8163, 5242.5, 8163, 5261.0554486871215, 8155.642300663653,
            5287.444310858901, 8142.302875829566, 5292, 8140, 5320, 8111 },
            segSurface = { "paved", "paved", "paved", "paved", "paved", "paved" }, segWidth = { 6, 6, 6, 6, 6, 6 } }, 120, 4, VP)
        while not p.ready do F.stepBuild(p, 4096) end
        D.FILLET_TINY_RAD = was
        local tiny = false
        for i = 1, p.n - 1 do if F.tinyArc(p, i) then tiny = true end end
        local st = F.newState()
        F.setLaneBias(st, 1.2)
        F.setRuntimeLimits(st, 3, 6, 9, 3)
        local car, dt, prev, best = { x = 5201, y = 8164.2, h = 0, w = 0 }, 1 / 60, nil, 99
        for _ = 1, 60 * 12 do
            local kmh = 64 + 16 * math.max(0, math.min(1, (car.x - 5251) / 19)) -- 片段的車速：彎裡 64、出彎 20 m 加到 80 km/h
            st.yawGain, st.yawGainHi, st.hiLearnT, st.hiSteerF, st.hiYawF = 0.96, 1.06, 1, 0.5, 0.53
            local steer, _, rem, _, _, _, lat = F.control(p, st, car.x, car.y, car.h, kmh, dt)
            local dev = lat - F.laneBiasAt(p, 1.2, st.idx, p.length - rem)
            local dLat = prev and (dev - prev) / dt or nil
            if dLat and (dLat > 5 or dLat < -5) then dLat = nil end
            prev = dev
            local xg, xm = D.crossTrackGains(false, false, st.curveHardActive, st.kinkExitS ~= nil, false, dev, st)
            local u = math.max(-5, math.min(5, steer - D.crossTrackSteer(dev, kmh, dLat, xg, xm)))
            st.appliedSteer = u
            car.w = car.w + (0.85 * u - car.w) * math.min(1, dt / 0.05)
            car.h = car.h + car.w * dt
            car.x, car.y = car.x + math.cos(car.h) * kmh / 3.6 * dt, car.y + math.sin(car.h) * kmh / 3.6 * dt
            local d = math.sqrt((car.x - LX) ^ 2 + (car.y - LY) ^ 2)
            if d < best then best = d end
            if car.x > LX + 4 then break end
        end
        return best, tiny
    end
    local off, t0 = lampGap(false)
    local on, t1 = lampGap(true)
    checkTrue(t1 and not t0, "夾具：補＝剖面有小弧、不補＝沒有")
    -- tinyArc 只認 <10° 的小弧：剛好 10° 的一般弧（弦長總和比弧長短一點）不算
    local function tinyAt(deg, first)
        local h1, h2 = math.rad(first), math.rad(first + deg)
        local x1, y1 = 60 + 30 * math.cos(h1), 30 * math.sin(h1)
        local p = F.begin({ pts = { 0, 0, 60, 0, x1, y1, x1 + 60 * math.cos(h2), y1 + 60 * math.sin(h2) },
            segSurface = { "paved", "paved", "paved" }, segWidth = { 8, 8, 8 } }, 120, 4, VP)
        while not p.ready do F.stepBuild(p, 4096) end
        local t, arcN
        for i = 1, p.n - 1 do
            if p.segKind[i] == D.SEG_ARC then arcN = (arcN or 0) + 1 end
            t = t or F.tinyArc(p, i)
        end
        return t, arcN
    end
    local e1, n1 = tinyAt(10.00001, 0)
    checkTrue(e1 == nil and n1 ~= nil, "(edge) 單獨 10.00001° 的一般弧不是小弧")
    local e2 = tinyAt(9.9999, 20)
    checkNear(e2 or 0, math.rad(9.9999), 1e-9, "(edge) 剛出彎 9.9999°：是小弧、轉角量得準")
    -- (room) 認弧自己的轉角，不認前後接線的航向差（前一個彎吞掉微折點時兩者差零點幾度，1235 審查）：9.99° 用窄臂、10.5° 的一般弧照舊
    local function innerRoom(legs)
        local pts, h, x, y = { 0, 0 }, 0, 0, 0
        for _, g in ipairs(legs) do
            x, y = x + g[1] * math.cos(h), y + g[1] * math.sin(h)
            pts[#pts + 1], pts[#pts + 2] = x, y
            h = h + math.rad(g[2] or 0)
        end
        local p = F.begin({ pts = pts, segSurface = { "paved", "paved", "paved", "paved" }, segWidth = { 11, 11, 11, 4 } }, 120, 4, VP)
        while not p.ready do F.stepBuild(p, 4096) end
        local room
        for i = 1, p.n - 1 do if p.segKind[i] == D.SEG_ARC then room = p.laneRoomR[i] end end
        return room or -1
    end
    local r1, r2 = innerRoom({ { 60, 35 }, { 1, -0.02 }, { 20, 9.99 }, { 60 } }), innerRoom({ { 60, 35 }, { 1, 0.2 }, { 20, 10.5 }, { 60 } })
    checkTrue(r1 > 0 and r1 < 0.81 and r2 > 3, string.format("(room) 9.99° 小弧內側餘裕 %.2f 照窄臂、10.5° 一般弧 %.2f 照舊", r1, r2))
    -- (room) 小弧兩臂不同寬（4 m 接 11 m，兩個方向）：靠右車道夾過之後，每一段都要在路面帶裡（Driver 驗線同一條判準；出帶＝obb 18 km/h）
    for _, c in ipairs({ { 4, 4, 11 }, { 11, 11, 4 } }) do
        for _, sg in ipairs({ 1, -1 }) do
            local h1, h2 = math.rad(21 * sg), math.rad(27 * sg)
            local x1, y1 = 60 + 30 * math.cos(h1), 30 * math.sin(h1)
            local pts = { 0, 0, 60, 0, x1, y1, x1 + 60 * math.cos(h2), y1 + 60 * math.sin(h2) }
            local p = F.begin({ pts = pts, segSurface = { "paved", "paved", "paved" }, segWidth = c }, 120, 4, VP)
            while not p.ready do F.stepBuild(p, 4096) end
            local out, arcN = 0, 0
            for i = 1, p.n - 1 do
                if F.tinyArc(p, i) then
                    arcN = arcN + 1
                    for _, lane in ipairs({ 1.8, -1.8 }) do
                        local l, h = F.laneBiasAt(p, lane, i), p.segH[i]
                        local nx, ny = -math.sin(h) * l, math.cos(h) * l
                        if not D.chordCoveredByBand(pts, c, p.segSourceA[i], p.segSourceB[i], VP.halfW, p.x[i] + nx, p.y[i] + ny,
                                p.x[i + 1] + nx, p.y[i + 1] + ny) then out = out + 1 end
                    end
                end
            end
            checkTrue(arcN > 5 and out == 0, string.format("(room) 路寬 %d 接 %d、往%s：小弧 %d 段，靠右靠左都在路面帶裡（出帶 %d）",
                c[2], c[3], sg > 0 and "右" or "左", arcN, out))
        end
    end
    checkTrue(on - off > 0.06, string.format("(lamp) 補小弧後車身中心離路燈多 %.3f m（不補 %.2f → 補 %.2f）", on - off, off, on))
end

scenario("0929j：yaw 增益估計下限 0.08——低增益車學得到自己的增益，不被夾在舊下限 0.2")
do
    -- 玩家 session-012 KI5 Oshkosh：實測 yaw／steer 0.15–0.19，舊下限 0.2 把觀測夾住，估計卡在 0.2，Driver 的回授
    -- 正規化（REF/yawGain）只放大 2.5 倍、弧段前饋也少給。Plant：yaw 率一階追 G·u（τ 0.35），G＝0.12；右轉 60°
    -- 讓轉向持續超過學習門檻 0.3。違規證明：下限改回 0.2 即紅。
    local VP = { valid = true, geometryValid = true, halfW = 1.24, rMin = 4.4, wheelbase = 4.3,
        delta0Safe = 0.6, deltaVSafe = 0.2, maxSpeed = 90, lookScale = 1.3 }
    local ang = -math.rad(60)
    local route = { pts = { 0, 0, 60, 0, 60 + 60 * math.cos(ang), 60 * math.sin(ang) },
        segSurface = { "paved", "paved" }, segWidth = { 10, 10 } }
    local p = F.begin(route, 90, 4, VP)
    while not p.ready do F.stepBuild(p, 4096) end
    local st = F.newState()
    F.setLaneBias(st, 0)
    F.setRuntimeLimits(st, 3, 6, 7, 1.2)
    local car = { x = 0, y = 0, h = 0, w = 0 }
    local dt, kmh, G = 1 / 30, 20, 0.12
    local learned = 0
    for _ = 1, 30 * 20 do
        local steer, _, rem, reached = F.control(p, st, car.x, car.y, car.h, kmh, dt)
        local u = steer
        if u > 5 then u = 5 elseif u < -5 then u = -5 end
        st.appliedSteer = u
        if u >= 0.3 or u <= -0.3 then learned = learned + 1 end
        local v = kmh / 3.6
        car.w = car.w + (G * u - car.w) * (dt / 0.35)
        car.h = car.h + car.w * dt
        car.x = car.x + math.cos(car.h) * v * dt
        car.y = car.y + math.sin(car.h) * v * dt
        if reached or rem < 3 then break end
    end
    checkTrue(learned > 30, "有足夠的學習幀（|steer| ≥ 0.3，實得 " .. learned .. "）")
    checkTrue(st.yawGain > 0.08 and st.yawGain < 0.16, string.format(
        "G 0.12 的車：估計收斂到自己的增益、低於舊下限 0.2（實得 %.3f）", st.yawGain))
end

scenario("1001h：回授用 yaw 增益在 heading 噪聲下不偏高（yaw、steer 各自平均再相除）")
do
    -- 車隊實測：SemiTruckBox 真實增益 0.16、舊估計 0.33–0.40；SemiTruckBox_mil 0.11–0.16、舊估計 0.44–0.53——逐幀比值
    -- 夾 [0.08, 3] 再平均，heading 逐幀噪聲讓夾限不對稱，低增益車被往上拉，Driver 的回授正規化形同沒作用。
    -- 同上一情境（G 0.12、60° 右彎、20 km/h），230 FPS、heading 加 ±1e-3 rad 零均值噪聲。
    -- 違規證明：yawGainFb 改成逐幀比值夾限後平均＝0.2 以上紅。
    local VP = { valid = true, geometryValid = true, halfW = 1.24, rMin = 4.4, wheelbase = 4.3,
        delta0Safe = 0.6, deltaVSafe = 0.2, maxSpeed = 90, lookScale = 1.3 }
    local ang = -math.rad(60)
    local route = { pts = { 0, 0, 60, 0, 60 + 60 * math.cos(ang), 60 * math.sin(ang) },
        segSurface = { "paved", "paved" }, segWidth = { 10, 10 } }
    local p = F.begin(route, 90, 4, VP)
    while not p.ready do F.stepBuild(p, 4096) end
    local st = F.newState()
    F.setLaneBias(st, 0)
    F.setRuntimeLimits(st, 3, 6, 7, 1.2)
    local car = { x = 0, y = 0, h = 0, w = 0 }
    local dt, kmh, G = 1 / 230, 20, 0.12
    local seed = 12345
    for _ = 1, 230 * 20 do
        seed = (seed * 1103515245 + 12345) % 2147483648
        local noise = (seed / 2147483648 - 0.5) * 2 * 1e-3 * 1.732
        local steer, _, rem, reached = F.control(p, st, car.x, car.y, car.h + noise, kmh, dt)
        local u = steer
        if u > 5 then u = 5 elseif u < -5 then u = -5 end
        st.appliedSteer = u
        local v = kmh / 3.6
        car.w = car.w + (G * u - car.w) * (dt / 0.35)
        car.h = car.h + car.w * dt
        car.x = car.x + math.cos(car.h) * v * dt
        car.y = car.y + math.sin(car.h) * v * dt
        if reached or rem < 3 then break end
    end
    checkTrue(st.yawGainFb ~= nil and st.yawGainFb > 0.09 and st.yawGainFb < 0.15, string.format(
        "G 0.12、230 FPS、heading 噪聲：回授用增益 %.3f 落在 0.09–0.15（舊估計 %.3f）",
        st.yawGainFb or -1, st.yawGain or -1))
end

scenario("1002c：前方弧段的即時帽提前以滑行包絡反推（內側偏移／runtime latSafe），不在弧口一步掉下來")
do
    -- E2E SemiTruckLite R≈7：建表包絡約 20、弧口即時帽 15.3 → 入弧 16.5–19.4（兩版皆有）。
    -- 違規證明：拿掉前看＝弧前目標與「即時帽寬鬆」對照組相同（第一條紅）；前看不讀承諾線＝承諾線內側與
    -- 常駐 0 相同（第五條紅）。常駐 lane 在弧口已被 laneRoom 夾回（圓角吃滿 band，內側餘裕≈0），內外側同值。
    local vp = { valid = true, geometryValid = true, halfW = 1, rMin = 3,
        wheelbase = 2.5, delta0Safe = 0.7, deltaVSafe = 0.25, maxSpeed = 120 }
    local route = { pts = { 0, 0, 120, 0, 120, 60 }, segSurface = { "paved", "paved" }, segWidth = { 12, 12 } }
    local p = F.begin(route, 120, 4, vp)
    while not F.stepBuild(p, 4096) do end
    local ai = nil
    for i = 1, p.n - 1 do if p.segKind[i] == MDADDynamics.SEG_ARC then ai = i break end end
    checkTrue(ai ~= nil and ai > 1 and p.s[ai] > 40, "fixture：長直路接 90° 右轉建出弧段")
    local sCar = p.s[ai] - 20
    local function pvAt(bias, latSafe, offL)
        local st = F.newState()
        st.idx = 1
        F.setLaneBias(st, bias)
        F.setRuntimeLimits(st, 3, 6, latSafe, 1.0)
        local y = bias
        if offL then
            local ox, oy = {}, {}
            local a, b, c, d = sCar - 12, sCar - 4, p.s[ai] + 15, p.s[ai] + 25
            local n, s0, reason, s1 = F.buildOffsetLine(p, a - 2, a, b, c, d, offL, bias, ox, oy)
            checkEq(reason, "ok", "承諾線 " .. offL .. " 可建")
            checkTrue(F.setOffset(st, a, b, c, d, offL, ox, oy, n, s0, s1), "承諾線 setOffset")
            y = offL
        end
        F.control(p, st, sCar, y, 0, 40, DT)
        return st.profileSpeedKmh, st.profileWhy
    end
    -- 期望值：與 Follower 同一份即時帽公式（內側折算、轉向域、地板 12），coast 取該段剖面與 runtime 的較小者
    local function expectKmh(lat, latSafe, envKmh)
        local k = math.max(p.kappa[ai] or 0, p.kappa[ai + 1] or 0)
        local dth = p.segH[ai + 1] - p.segH[ai]
        if dth > math.pi then dth = dth - 2 * math.pi elseif dth < -math.pi then dth = dth + 2 * math.pi end
        local inner = dth > 0 and lat or -lat
        if inner > 0 then k = k / math.max(0.25, 1 - inner * k) end
        local cap = math.sqrt(latSafe / k)
        if p.filletAdaptive then
            cap = math.min(cap, MDADDynamics.steeringSpeedCapKmh(k, p.wheelbase, p.delta0Safe, p.deltaVSafe,
                p.vehicleMaxSpeed) / 3.6)
        end
        cap = math.max(cap, 12 / 3.6)
        local c = p.coastRate and p.coastRate[1] or p.segCoast[1] or 0.6
        c = math.min(c, 1.0 + (p.coastAssistAt and p.coastAssistAt[1] or 0))
        return math.min(envKmh, 3.6 * math.sqrt(cap * cap + 2 * c * (p.s[ai] - sCar)))
    end
    local env, envWhy = pvAt(1.5, 30) -- 即時帽寬鬆（latSafe 30 高於建表側向）：前看不綁，剖面包絡本身
    local out, outWhy = pvAt(-1.5, 3.5)
    -- 1013a pw：弧前 20m 的建表收油包絡（不是從終點倒推的那段）＝coast；即時帽前看壓得更低＝look。
    -- 違規證明：coastEndI 判式反向＝coast 變 stop 紅；前看降速不標＝look 紅。
    checkEq(envWhy, "coast", "1013a pw：彎前建表收油包絡＝coast")
    checkEq(outWhy, "look", "1013a pw：前方弧段即時帽的提前收油＝look")
    local inn = pvAt(1.5, 3.5)
    checkTrue(out < env - 1, string.format("runtime latSafe 低於建表：弧前 20m 目標先降（%.1f < 包絡 %.1f）", out, env))
    checkNear(out, expectKmh(-1.5, 3.5, env), 1e-6, "外側偏移：前看＝sqrt(即時帽²＋2·coast·距離)（中心線 κ）")
    checkNear(inn, expectKmh(F.laneBiasAt(p, 1.5, ai, p.s[ai]), 3.5, env), 1e-6,
        "常駐 1.5：前看用該處常駐 lane 落點（弧口被 laneRoom 夾回）折算半徑")
    checkNear(F.laneBiasAt(p, 1.5, ai, p.s[ai]), 0, 1e-9, "fixture：圓角吃滿 band，弧口內側常駐 lane 夾回 0")
    -- 即時帽與建表同側向時仍有半個弦長的台階：建表頂點帽記在弧的第二點（circumcircle κ 以 m−1,m,m+1 算），
    -- 即時帽從弧口（第一點）就生效＝弧口目標一步掉約 4 km/h（E2E SemiTruckLite 20.2→15.3）。前看把它提前。
    local segLat = p.segLat[ai] or 9
    local same = pvAt(-1.5, segLat)
    checkTrue(same < env - 0.5, string.format("runtime 側向＝建表 %.1f：弧口目標仍提前（%.2f < %.2f）", segLat, same, env))
    checkNear(same, expectKmh(-1.5, segLat, env), 1e-6, "runtime 側向＝建表：前看＝sqrt(帽²＋2·coast·到弧口)")
    local base0 = pvAt(0, 3.5)
    local ovIn = pvAt(0, 3.5, 1.5)
    checkTrue(ovIn < base0 - 0.3, string.format("承諾線蓋到弧口：前看讀承諾線的橫向（%.1f < 常駐 0 的 %.1f）", ovIn, base0))
    checkNear(ovIn, expectKmh(1.5, 3.5, env), 0.3, "承諾線內側 1.5：與常駐 1.5 的前看同值（±0.3）")
end

scenario("1002e：fallback 折點的帽在放行點（頂點前 rMin·tan(θ/2)）就達到，不是到頂點才達到")
do
    -- E2E SemiTruckLite 90° fallback 折點：剖面帽記在頂點，車在頂點前 5.9m 被放行開始轉時還有 34 km/h
    -- （帽 23）→ 打滑外甩 2.3m。違規證明：拿掉前看的頂點分支＝放行點目標與寬鬆對照組相同（第一條紅）。
    local vp = { valid = true, geometryValid = true, halfW = 0.9, halfL = 2.9, rMin = 4.32,
        wheelbase = 3.79, delta0Safe = 0.72, deltaVSafe = 0.24, maxSpeed = 100 }
    local route = { pts = { 0, 0, 60, 0, 60, 60, 60, 120 }, segSurface = { "paved", "paved", "paved" },
        segWidth = { 4, 4, 4 } }
    local p = F.begin(route, 100, 4, vp)
    while not F.stepBuild(p, 4096) do end
    checkEq(p.filletFallbackN, 1, "fixture：4m 路 90° 折點建不出弧（fallback 頂點）")
    local rel = 4.32 * math.tan(math.pi / 4) - F.KINK_PIVOT_WB * 3.79 -- 1006：放行點扣轉向支點
    local function pvAt(sCar, latSafe)
        local st = F.newState()
        st.idx = 1
        F.setRuntimeLimits(st, 3, 6, latSafe, 1.0)
        F.control(p, st, sCar, 0, 0, 40, DT)
        return st.profileSpeedKmh
    end
    local c = p.coastRate and p.coastRate[1] or p.segCoast[1] or 0.6
    c = math.min(c, 1.0 + (p.coastAssistAt and p.coastAssistAt[1] or 0))
    local cap = math.max(math.sqrt(3.5 * 4.32), 12 / 3.6)
    for _, before in ipairs({ 0.2, 6, 12 }) do
        local sCar = 60 - rel - before
        local env = pvAt(sCar, 30) -- 側向寬鬆：頂點帽不綁＝剖面本身
        local got = pvAt(sCar, 3.5)
        local want = math.min(env, 3.6 * math.sqrt(cap * cap + 2 * c * before))
        checkNear(got, want, 1e-6, string.format("放行點前 %.1fm：目標＝sqrt(帽²＋2·coast·到放行點)（%.2f，剖面 %.2f）",
            before, got, env))
        if before < 1 then
            checkTrue(got < env - 3, string.format("放行點目標 %.1f 遠低於剖面在頂點達帽的 %.1f", got, env))
        end
    end
    -- >90° 髮夾也套放行點帽（帽＝MIN_SPEED，geometryStep 的 dth>π/2 同類；1002t）。1002j 一度拿掉（E2E hairpin-sp
    -- 放行 12 km/h 後誤進原地調頭），真因是放行點量中心線、前視走中心線弧長（見「髮夾彎內側以車道折點為基準」）。
    -- 舊斷言「與側向寬鬆對照組相同」在 MIN_SPEED 下恆真、測不到東西；改鎖放行點前 0.2／6／12m 的目標身分。
    -- 違規證明：髮夾不套帽（dth ≤ HAIRPIN_RAD）＝三條紅。
    local hp = F.begin({ pts = { 0, 0, 60, 0, 60 + 40 * math.cos(math.rad(143)), 40 * math.sin(math.rad(143)) },
        segSurface = { "paved", "paved" }, segWidth = { 8, 8 } }, 100, 4, vp)
    while not F.stepBuild(hp, 4096) do end
    local ch = hp.coastRate and hp.coastRate[1] or hp.segCoast[1] or 0.6
    ch = math.min(ch, 1.0 + (hp.coastAssistAt and hp.coastAssistAt[1] or 0))
    for _, before in ipairs({ 0.2, 6, 12 }) do
        local sCar = 60 - 6 - before
        local function at(latSafe)
            local st = F.newState()
            st.idx = 1
            F.setRuntimeLimits(st, 3, 6, latSafe, 1.0)
            F.control(hp, st, sCar, 0, 0, 40, DT)
            return st.profileSpeedKmh
        end
        local want = math.min(at(30), 3.6 * math.sqrt((12 / 3.6) ^ 2 + 2 * ch * before))
        checkNear(at(3.5), want, 1e-6,
            string.format("143° 髮夾放行點前 %.1fm：目標＝sqrt(MIN²＋2·coast·到放行點)（%.2f）", before, want))
    end
end

scenario("1006：重車 fallback 90° 不切內——放行點扣車身轉向支點、放行後 yaw 不超過 rMin 圓（正式服 1004g clip-09 SemiTruck_mil）")
do
    -- 正式服 1004g clip-09：6m 接 4m 碎石路 90° 左轉 (14277,5004) 建不出弧（fallback），頂點前 5.3m 放行（22 km/h）、
    -- st −2.24、yr −1.93（v/rMin 的 1.6 倍）、彎內角半徑 0.7 的物體 (14274.5,4998.5) 18 km/h 撞上。兩個根因：
    -- ① 放行距 rMin·tan(θ/2) 量的是參考點（車身中心），車卻繞後方的無側滑點轉——參考點在它前 LR（語料 vt/yr 中位數：
    --    一般車 0.5–0.7、F350 1.2、半聯結 1.1–1.5），理想 rMin 圓角照樣掃到這個物體（離線 −0.36m）；
    -- ② 放行那幀目標跳到出彎臂、側推飽和，ESC 允許 v/rMin×1.3＋0.3：越慢 floor 佔比越大（語料放行 yaw 峰值對 v/rMin
    --    低速 2–5 倍、20 km/h 以上 1.4 倍），所以放行越慢切得越深——降進角速度反而更糟。
    -- Plant＝1004b 的門檻型 yaw（G1 0.18／U0 0.4／G2 1.4、τ 0.15），yaw 不夾 v/rMin（實車超過），由 Driver 同一支 ESC
    -- （MDADDynamics.escScale）收；參考點在無側滑點前 LR 1.4（SemiTruck_mil 語料中位數）；Driver 管線同 1004b（cross-track、
    -- 回授正規化、死區）。定速跑過放行點：12／18／22／26 km/h。
    -- 違規證明：拿掉放行點扣支點＝12／18 km/h 紅（0.03／0.21）；拿掉放行窗 yaw 上限（kinkTurnR）＝12／18／22 紅
    -- （−0.18／0.01／0.23）；放行窗上限照加 MARGIN／FLOOR＝同上；兩者都拿掉（修前）＝四速全紅（−0.45／−0.36／−0.25／−0.14）。
    local D = MDADDynamics
    local VP = { valid = true, geometryValid = true, halfW = 0.95, halfL = 3.41, rMin = 5.875, wheelbase = 5.153,
        delta0Safe = 0.72, deltaVSafe = 0.2, maxSpeed = 70 }
    local route = { pts = { 14145.5, 5005.5, 14277, 5004, 14277, 4857 }, segSurface = { "gravel", "gravel" },
        segWidth = { 6, 4 } }
    local G1, U0, G2, TAU, LR = 0.18, 0.4, 1.4, 0.15, 1.4
    local OBX, OBY, OBR = 14274.5, 4998.5, 0.7
    local function obbDist(cx, cy, h, hw, hl, px, py)
        local dx, dy = px - cx, py - cy
        local u = math.abs(dx * math.cos(h) + dy * math.sin(h)) - hl
        local w = math.abs(-dx * math.sin(h) + dy * math.cos(h)) - hw
        if u < 0 then u = 0 end
        if w < 0 then w = 0 end
        return math.sqrt(u * u + w * w)
    end
    local p = F.begin(route, VP.maxSpeed, 4, VP)
    p.lookScale = 1.5 -- 片段 header
    while not p.ready do F.stepBuild(p, 4096) end
    checkEq(p.filletFallbackN, 1, "fixture：6m 接 4m 90° 建不出弧（fallback，同 repro_route_profile）")
    local vS = p.s[2]
    -- 回 (車身到內角物體的最小淨距, 出彎臂往彎外偏離常駐車道的最大值, 放行時距頂點)
    local function run(kmh)
        local dt, v = 1 / 60, kmh / KMH
        local st = F.newState()
        F.setLaneBias(st, 0.69) -- 片段 el
        F.setRuntimeLimits(st, 3, 9, 3, 1)
        st.yawGain, st.yawGainFb, st.fbSteerF, st.fbYawF = 0.8, 0.6, 0.5, 0.3 -- 片段 yg／ygf
        local h, s0 = p.segH[1], vS - 45
        local l0 = F.laneBiasAt(p, 0.69, 1, s0)
        local q = { x = p.x[1] + math.cos(h) * (s0 - LR) - math.sin(h) * l0,
            y = p.y[1] + math.sin(h) * (s0 - LR) + math.cos(h) * l0 }
        local w, prevLat, clr, out, relAt = 0, nil, 1e9, 0, nil
        for _ = 1, 60 * 30 do
            local cx, cy = q.x + math.cos(h) * LR, q.y + math.sin(h) * LR
            local steer, _, rem, reached, _, _, latSigned = F.control(p, st, cx, cy, h, kmh, dt)
            local sNow = p.length - rem
            if relAt == nil and st.kinkExitS ~= nil then relAt = vS - sNow end
            local latDev = latSigned - F.laneBiasAt(p, 0.69, st.idx, sNow)
            local dLat = prevLat and (latDev - prevLat) / dt or nil
            if dLat and (dLat > 5 or dLat < -5) then dLat = nil end
            prevLat = latDev
            local xg, xm = D.crossTrackGains(false, false, st.curveHardActive, st.kinkExitS ~= nil, false, latDev, st)
            local u = steer - D.crossTrackSteer(latDev, kmh, dLat, xg, xm)
            local k = 0.5 / (st.yawGainFb or st.yawGain)
            if k < 1 then k = 1 elseif k > 3 then k = 3 end
            local fb = u - (st.ffSteer or 0)
            local lim = math.max(1.5, math.abs(fb))
            u = (st.ffSteer or 0) + math.max(-lim, math.min(lim, k * fb))
            if u * w > 0 then
                u = u * D.escScale(w, v, VP.rMin, 9, st.kinkExitS ~= nil and st.kinkTurnR or nil)
            end
            if u > 5 then u = 5 elseif u < -5 then u = -5 end
            if u < 0.02 and u > -0.02 then u = 0 end
            st.appliedSteer, st.escLimited = u, false
            local au = math.abs(u)
            local wT = (G1 * math.min(au, U0) + G2 * math.max(0, au - U0)) * (u < 0 and -1 or 1)
            w = w + (wT - w) * (dt / TAU)
            h = h + w * dt
            q.x, q.y = q.x + math.cos(h) * v * dt, q.y + math.sin(h) * v * dt
            local o = obbDist(cx, cy, h, VP.halfW, VP.halfL, OBX, OBY) - OBR
            if o < clr then clr = o end
            -- 左轉（heading 減）：彎外＝+latDev
            if sNow > vS + 3 and latDev > out then out = latDev end
            if reached or sNow > vS + 30 then break end
        end
        return clr, out, relAt
    end
    for _, kmh in ipairs({ 12, 18, 22, 26 }) do
        local clr, out, relAt = run(kmh)
        local tag = string.format("%d km/h（放行在頂點前 %.2fm）", kmh, relAt or -1)
        checkTrue(clr >= 0.25, string.format("%s：車身離內角物體 ≥0.25m（實得 %.2f）", tag, clr))
        -- 出彎臂 4m 路：車寬 1.9、常駐車道貼中線，往彎外 1m 內車身仍在路面
        checkTrue(out < 0.8, string.format("%s：出彎往彎外偏 <0.8m（實得 %.2f）", tag, out))
    end
end

scenario("1002t：髮夾彎內側以車道折點為基準：放行、出彎前視、跨臂交接（E2E hairpin-sp／0927 正式服 131°／1006 正式服 117° 共線短樁）")
do
    -- 違規證明：舊制（量中心線）紅 9 項；只加放行點帽（1002j 前）紅 4 項；再加放行窗內不判 ROTATE 紅 2 項。
    -- 閉環 plant 同情境二十六（自行車＋一階 yaw 延遲、Driver 死區），加速度 3／煞車 9 的速度 plant、Driver 一般 cross-track。
    -- 煞車 7→8（1013g）→9（1017h）：剖面彎前收油＝斷油 3＋coastAssist 5.5＝8.5，Driver 照計畫補（前饋＋比例，上限斷油＋
    -- CURVE_ASSIST_MAX）；plant 低於計畫減速度＝量的是 plant 跟不上剖面，不是放行點（1017h 留 8 時三種 bias 放行 21–21.5 km/h）。
    -- 回傳：rotN、放行速度、放行 err、出彎臂往對向的最大偏、是否走過頂點 25m。
    local function closedLoop(p, bias, s0, v0, rMin)
        local st = F.newState()
        F.setRuntimeLimits(st, 3, 7, 6, 6.23)
        F.setLaneBias(st, bias)
        local kinkI
        for i = 2, p.n - 1 do
            local d = math.abs(p.segH[i] - p.segH[i - 1])
            if d > math.pi then d = 2 * math.pi - d end
            if d > math.rad(100) then kinkI = i end
        end
        local sK, hOut = p.s[kinkI], p.segH[kinkI]
        local qi = F.segIndexAt(p, s0)
        local h = p.segH[qi]
        local t = (s0 - p.s[qi]) / p.segLen[qi]
        local car = { x = p.x[qi] + (p.x[qi + 1] - p.x[qi]) * t - math.sin(h) * bias,
            y = p.y[qi] + (p.y[qi + 1] - p.y[qi]) * t + math.cos(h) * bias, h = h, w = 0, v = v0 / KMH }
        local rotN, was, relV, relErr, swing, prevLd = 0, false, nil, nil, 0, nil
        for _ = 1, 1800 do
            local kmh = car.v * KMH
            local steer, tgt, rem, _, err, _, latS = F.control(p, st, car.x, car.y, car.h, kmh, DT)
            local sNow = p.length - rem
            if relV == nil and st.kinkExitS ~= nil then relV, relErr = kmh, err end
            if st.rotating and not was then rotN = rotN + 1 end
            was = st.rotating
            if not st.rotating and kmh >= 3 then
                local ld = latS - bias
                steer = steer - MDADDynamics.crossTrackSteer(ld, kmh, prevLd and (ld - prevLd) / DT or nil)
                prevLd = ld
            end
            local tv = tgt / KMH
            if tv < car.v then car.v = math.max(tv, car.v - 9 * DT) else car.v = math.min(tv, car.v + 3 * DT) end
            if steer > 5 then steer = 5 elseif steer < -5 then steer = -5 end
            if steer < 0.02 and steer > -0.02 then steer = 0 end
            local k = math.max(-1 / rMin, math.min(1 / rMin, steer * 0.4))
            car.w = car.w + (k * car.v - car.w) * (DT / 0.35)
            car.h = car.h + car.w * DT
            car.x = car.x + math.cos(car.h) * car.v * DT
            car.y = car.y + math.sin(car.h) * car.v * DT
            local rx, ry = car.x - p.x[kinkI], car.y - p.y[kinkI]
            local along = rx * math.cos(hOut) + ry * math.sin(hOut)
            local lat = -rx * math.sin(hOut) + ry * math.cos(hOut)
            if along > 0 and along < 25 and bias - lat > swing then swing = bias - lat end
            if sNow > sK + 25 then return rotN, relV, relErr, swing, true end
        end
        return rotN, relV, relErr, swing, false
    end
    -- (1) E2E hairpin-sp：CarNormal、5 點路線 143° fallback 頂點、常駐 1.69（彎內側）。舊制放行點量中心線頂點前 6m＝
    --     車道折點前 0.95m，放行時 34 km/h、err 130–138°＝誤進 ROTATE；放行點帽也套髮夾則先 −13° 再掃到 154°（1002j）。
    local vp = { valid = true, geometryValid = true, halfW = 0.81, halfL = 2.37, rMin = 3.03,
        wheelbase = 2.66, delta0Safe = 0.72, deltaVSafe = 0.24, maxSpeed = 90 }
    local p = F.begin({ pts = { 5217.5, 11108.2, 5217.5, 11122.5, 5230.0, 11147.5, 5244.6, 11176.8, 5159.8, 11134.4 },
        segSurface = { "paved", "paved", "paved", "paved" }, segWidth = { 7, 7, 7, 17 } }, 90, 8, vp)
    p.lookScale = 1.40 -- configureFollower 給 adaptive 車的值（E2E 檔頭 1.4037）
    while not F.stepBuild(p, 100000) do end
    checkEq(p.filletFallbackN, 1, "fixture：143° 頂點建不出弧（fallback）")
    for _, bias in ipairs({ 1.69, 0, -1.69 }) do
        local rotN, relV, relErr, swing, done = closedLoop(p, bias, 20, 50, vp.rMin)
        local tag = string.format("hairpin-sp bias %.2f：", bias)
        checkTrue(done, tag .. "走過頂點 25m")
        checkEq(rotN, 0, tag .. "不誤進 ROTATE")
        checkTrue(relV ~= nil and relV < 14, string.format("%s放行時已降到頂點帽（實得 %.1f km/h）", tag, relV or -1))
        checkTrue(relErr ~= nil and math.abs(relErr) < math.rad(90),
            string.format("%s放行當幀目標在車前、朝彎內（err %.0f°）", tag, math.deg(relErr or 0)))
        checkTrue(swing < 3, string.format("%s出彎臂往對向偏 <3m（實得 %.2f）", tag, swing))
    end
    -- (2) 0927 正式服 131° 右髮夾（非 adaptive、rMin 預設 3、常駐 2.01 彎內側）：舊制 12 km/h 進彎 ROTATE 1 次，
    --     從車道折點前 1m 靜止起步原地繞 7 次走不出去。
    local q = buildRoute({ 2014.25, 14735.25, 2004.75, 14744.75, 2002, 14700, 2002, 14600 }, 70)
    for _, c in ipairs({ { 0, 12 }, { 8, 0 } }) do
        local rotN, _, _, _, done = closedLoop(q, 2.01, c[1], c[2], 3)
        checkTrue(done and rotN == 0, string.format("正式服 131° 常駐 2.01、s0 %.0f／%.0f km/h：走過頂點且不進 ROTATE（rotN %d）",
            c[1], c[2], rotN))
    end
    -- (3) 1006 正式服 117° 右髮夾（rev 1005k，76chevyK10 rMin 3.07、常駐 3＝彎內側）：16m 路在頂點前 2.7m 插了共線點
    --     （路寬 16→8 的分段），彎內側車道折點（頂點前 3.43m）落在短樁之前。車在入彎臂上就轉進出彎車道、到不了短樁，
    --     舊制只問 idx+1（共線頂點、交接圓半徑 1）＝投影釘在入彎臂且往回退，前視點留在身後：正式服 err 0.64→2.60
    --     誤進 ROTATE、7 秒四次調頭＝迴圈防護交還；閉環 plant 則繞著入彎臂原地打轉。路線取片段 route src 第 11–19 點。
    --     違規證明：kinkHandover 不跨共線頂點（alt 恆 nil）＝(3a)(3b) 紅。
    local r117 = F.begin({ pts = { 4498.5, 10500, 4500, 10503, 4570.3, 10643.6, 4571.5, 10646,
            4569.48773099638, 10645.987578586397, 4500, 10645.558641975309, 4490.5, 10645.5, 4483, 10653, 4483, 10744 },
        segSurface = { "paved", "paved", "paved", "paved", "paved", "paved", "paved", "paved" },
        segWidth = { 17, 17, 16, 8, 8, 8, 8, 8 } }, 75, 4, { valid = true, geometryValid = true, halfW = 0.89,
        halfL = 2.21, rMin = 3.067, wheelbase = 2.69, delta0Safe = 0.72, deltaVSafe = 0.24, maxSpeed = 75 })
    r117.lookScale = 1.4116 -- 片段 header profile
    while not F.stepBuild(r117, 100000) do end
    checkEq(r117.filletFallbackN, 1, "fixture：117° 頂點建不出弧（fallback，同 repro_route_profile）")
    -- (3a) 逐幀餵正式服位姿（−2.04…−0.22s；舊制重播 err 與片段逐筆相同、最後一筆 2.60 進 ROTATE）
    local st3 = F.newState()
    F.setRuntimeLimits(st3, 3, 7, 6, 6.23)
    F.setLaneBias(st3, 3)
    local rot3 = false
    for _, r in ipairs({
        { 4564.515625, 10638.328125, 1.0877, 20.52 }, { 4565.046875, 10639.3125, 1.0757, 14.88 },
        { 4565.3984375, 10639.953125, 1.0648, 11.72 }, { 4565.7265625, 10640.53125, 1.0550, 11.71 },
        { 4566.046875, 10641.140625, 1.0801, 11.78 }, { 4566.28125, 10641.765625, 1.1710, 11.83 },
        { 4566.25, 10642.4296875, 1.4091, 12.11 }, { 4565.9609375, 10643.0390625, 1.7037, 12.04 },
        { 4565.53125, 10643.546875, 1.9778, 11.97 }, { 4564.953125, 10643.8828125, 2.2962, 13.45 },
    }) do
        F.control(r117, st3, r[1], r[2], r[3], r[4], 0.2)
        if st3.rotating then rot3 = true end
    end
    checkTrue(not rot3 and st3.idx == 5, string.format(
        "正式服 117° 位姿重播：投影交接到短樁後的出彎臂（idx %d）且不進 ROTATE（%s）", st3.idx, tostring(rot3)))
    -- (3b) 閉環：常駐 3／2.5 從頂點前 43m、13 km/h 進彎
    for _, bias in ipairs({ 3, 2.5 }) do
        local rotN, _, _, _, done = closedLoop(r117, bias, 120, 13, 3.067)
        checkTrue(done and rotN == 0, string.format("正式服 117° 常駐 %.1f：走過頂點 25m 且不進 ROTATE（rotN %d、done %s）",
            bias, rotN, tostring(done)))
    end
end

scenario("1002t：90° fallback 彎內側：跨臂交接量車道折點（正式服 0.17.0 clip-09：投影釘在 4.3m 首段、繞圈撞牆）")
do
    -- 路線起點 4.32m 東行接 90° fallback 右折，E150（rMin 3.32）常駐 2.5＝彎內側。逐幀餵正式服的實際位姿（0.17.0 與
    -- HEAD 重播 rs／err 逐位相同）：車已在出彎車道、車頭朝南，舊制交接圓量中心線頂點（rel 3.32），彎內側的車離頂點
    -- 永遠 ≥3.6m＝投影釘在首段、前視點不前進，車繞著它轉（err 0.59 rad 持續、2.5 秒後 142° 進 ROTATE、繞 6 秒撞牆）。
    -- 違規證明：交接圓圓心退回中心線頂點＝兩條紅（s 3.60、err 34°）。
    local vp = { valid = true, geometryValid = true, halfW = 0.9, halfL = 2.17, rMin = 3.32,
        wheelbase = 2.91, delta0Safe = 0.72, deltaVSafe = 0.24, maxSpeed = 70 }
    local p = F.begin({ pts = { 6382.6787109375, 5283, 6387, 5283, 6387, 5367, 6387, 5400, 6387, 5421.7646484375 },
        segSurface = { "paved", "paved", "paved", "paved" }, segWidth = { 10, 8, 8, 8 } }, 70, 8, vp)
    p.lookScale = 1.468
    while not F.stepBuild(p, 100000) do end
    checkEq(p.filletFallbackN, 1, "fixture：90° 頂點是 fallback")
    local st = F.newState()
    F.setRuntimeLimits(st, 3, 7, 6, 2.1)
    F.setLaneBias(st, 2.5)
    local rows = {
        { 6382.0078125, 5285.4765625, 0.0042, 1.17 },
        { 6382.1640625, 5285.46875, -0.0046, 4.80 },
        { 6382.5390625, 5285.4609375, -0.0185, 8.43 },
        { 6383.15625, 5285.4375, -0.0314, 12.10 },
        { 6383.90625, 5285.4140625, -0.0037, 14.42 },
        { 6384.6171875, 5285.859375, 0.5911, 17.47 },
        { 6385.28125, 5286.7109375, 1.0702, 17.61 },
        { 6385.734375, 5287.5546875, 1.2344, 16.48 },
        { 6386.015625, 5288.4453125, 1.2736, 13.91 },
        { 6386.1953125, 5289.2109375, 1.3216, 11.52 },
        { 6386.28125, 5289.78125, 1.3875, 10.97 },
    }
    local sLast, errLast
    for _, r in ipairs(rows) do
        local _, _, rem, _, err = F.control(p, st, r[1], r[2], r[3], r[4], 0.2)
        sLast, errLast = p.length - rem, err
    end
    checkTrue(sLast > 4.32 + 5, string.format("車在出彎車道朝南：投影已交接到出彎臂（s %.2f）", sLast))
    checkTrue(math.abs(errLast) < math.rad(25), string.format("前視點隨車前進、不再繞著車轉（err %.0f°）", math.deg(errLast)))
end

scenario("1002f：承諾線在急彎外側時切線預視與弧段前饋按線本身（1−l·κ）縮放，不照中心弧切進線內")
do
    -- E2E rc48 0017：R 3.35 弧外側 3.75 的貼縫繞行線，車以中心弧的 yaw 率（−0.9 rad/s）轉、落後線 1.5m 撞上。
    -- 閉環：自行車＋一階 yaw 延遲、Driver 貼縫位置環（×CROSS_TRACK_DODGE_GAIN）、10 km/h。
    -- 違規證明：預視與前饋不縮放（ovDen 恆 nil）＝弧上落後線（往弧內）超過門檻。
    local D = MDADDynamics
    local vp = { valid = true, geometryValid = true, halfW = 0.9, rMin = 3,
        wheelbase = 2.9, delta0Safe = 0.7, deltaVSafe = 0.25, maxSpeed = 100 }
    -- turn＝+1 左轉（往 +y、CCW：lane>0 在 CCW 法向側＝內側，外側用負 offL）；−1 右轉（鏡像，外側用正 offL）
    local function run(turn, kps)
        local route = { pts = { 0, 0, 40, 0, 40, 40 * turn }, segSurface = { "paved", "paved" }, segWidth = { 4.6, 4.6 } }
        local p = F.begin(route, 100, 4, vp)
        while not F.stepBuild(p, 4096) do end
        local ai, ae = nil, nil
        for i = 1, p.n - 1 do
            if p.segKind[i] == D.SEG_ARC then ai = ai or i; ae = i end
        end
        local R = ai and p.filletRadius and p.filletRadius[ai]
        checkTrue(ai ~= nil and R ~= nil and R > 3 and R < 4, string.format("fixture：90° 轉角建出 R≈3.3 圓角（R %s）", tostring(R)))
        if not R then return 99 end
        local offL = -3.0 * turn
        local st = F.newState()
        F.setRuntimeLimits(st, 3, 6, 3.5, 1.2)
        local ox, oy = {}, {}
        local a, b, c, d = p.s[ai] - 16, p.s[ai] - 6, p.s[ae + 1] + 8, p.s[ae + 1] + 18
        local n, s0, reason, s1 = F.buildOffsetLine(p, a - 2, a, b, c, d, offL, 0, ox, oy)
        checkEq(reason, "ok", "外側承諾線可建")
        checkTrue(F.setOffset(st, a, b, c, d, offL, ox, oy, n, s0, s1), "外側承諾線 setOffset")
        st.trackTangent = true
        local car = { x = p.s[ai] - 20, y = 0, h = 0, w = 0 }
        local kmh, dt, KMAX, TAU = 10, 1 / 30, 1 / 2.5, 0.35
        local v = kmh / KMH
        local worst, prevLat = 0, nil
        for _ = 1, 1200 do
            local steer, _, rem, reached, _, _, latSigned, lineLat = F.control(p, st, car.x, car.y, car.h, kmh, dt)
            local sNow = p.length - rem
            local dev = lineLat and (latSigned - lineLat) or 0
            local dLat = prevLat and (dev - prevLat) / dt or nil
            prevLat = dev
            if dLat and (dLat > 5 or dLat < -5) then dLat = nil end
            local u = steer - D.crossTrackSteer(dev, kmh, dLat, D.CROSS_TRACK_DODGE_GAIN, D.CROSS_TRACK_DODGE_MAX)
            if u > 5 then u = 5 elseif u < -5 then u = -5 end
            if u < 0.02 and u > -0.02 then u = 0 end
            st.appliedSteer = u
            local k = u * kps
            if k > KMAX then k = KMAX elseif k < -KMAX then k = -KMAX end
            car.w = car.w + (k * v - car.w) * (dt / TAU)
            car.h = car.h + car.w * dt
            car.x = car.x + math.cos(car.h) * v * dt
            car.y = car.y + math.sin(car.h) * v * dt
            -- 往弧內落後線＝切進線內（左轉 +lane、右轉 −lane）：弧前 2m 到出弧後 4m
            if lineLat and sNow >= p.s[ai] - 2 and sNow <= p.s[ae + 1] + 4 and dev * turn > worst then
                worst = dev * turn
            end
            if reached or sNow > c then break end
        end
        return worst
    end
    for _, turn in ipairs({ 1, -1 }) do
        for _, kps in ipairs({ 0.16, 0.10 }) do
            local inside = run(turn, kps)
            checkTrue(inside < 0.6, string.format("%s轉 K%.2f 10 km/h 過 R≈3.3 弧外側 3m 的承諾線：切進線內 <0.6m（實得 %.2f）",
                turn > 0 and "左" or "右", kps, inside))
        end
    end
end

scenario("1002n：承諾線在弧內側時切線扣掉參考點側滑 β（車頭對準切線＝速度向量多指彎內），不往線內漂")
do
    -- E2E rc53 0005／0022：R≈7–9 弧上的內側繞行線（el 1.7–1.9），車往線內漂 0.45m 擦上（貼縫餘裕 0.29–0.33）。
    -- vehicle:getX/Y 在後軸（無側滑點）前方 lr：穩態彎上行進方向比車頭偏彎內 β≈lr·ω/v。plant 照這個參考點給位置
    -- （既有閉環 plant 全用 car.x += cos(h)·v＝沒有側滑，所以看不到）。違規證明：拿掉 β 扣除＝線內漂超過門檻。
    local D = MDADDynamics
    local vp = { valid = true, geometryValid = true, halfW = 0.9, rMin = 2.8,
        wheelbase = 2.9, delta0Safe = 0.7, deltaVSafe = 0.25, maxSpeed = 100 }
    local function run(turn, kps, lr)
        local route = { pts = { 0, 0, 60, 0, 60, 60 * turn }, segSurface = { "paved", "paved" }, segWidth = { 8, 8 } }
        local p = F.begin(route, 100, 4, vp)
        while not F.stepBuild(p, 4096) do end
        local ai, ae = nil, nil
        for i = 1, p.n - 1 do
            if p.segKind[i] == D.SEG_ARC then ai = ai or i; ae = i end
        end
        local R = ai and p.filletRadius and p.filletRadius[ai]
        checkTrue(R ~= nil and R > 5 and R < 14, string.format("fixture：90° 轉角建出 R 5–14 圓角（R %s）", tostring(R)))
        if not R then return 99 end
        local offL = 1.7 * turn -- 弧內側（左轉 +lane、右轉 −lane）
        local st = F.newState()
        F.setRuntimeLimits(st, 3, 6, 6, 1.2)
        local ox, oy = {}, {}
        local a, b, c, d = p.s[ai] - 22, p.s[ai] - 8, p.s[ae + 1] + 8, p.s[ae + 1] + 20
        local n, s0, reason, s1 = F.buildOffsetLine(p, a - 2, a, b, c, d, offL, 0, ox, oy)
        checkEq(reason, "ok", "內側承諾線可建")
        checkTrue(F.setOffset(st, a, b, c, d, offL, ox, oy, n, s0, s1), "內側承諾線 setOffset")
        st.trackTangent = true
        -- q＝後軸（無側滑點），車位＝q 往車頭前 lr
        local q = { x = p.s[ai] - 30, y = 0, h = 0, w = 0 }
        local kmh, dt, KMAX, TAU = 22, 1 / 30, 1 / 2.5, 0.25
        local v = kmh / KMH
        local worst, prevLat = 0, nil
        for _ = 1, 1500 do
            local cx, cy = q.x + math.cos(q.h) * lr, q.y + math.sin(q.h) * lr
            local steer, _, rem, reached, _, _, latSigned, lineLat = F.control(p, st, cx, cy, q.h, kmh, dt)
            local sNow = p.length - rem
            local dev = lineLat and (latSigned - lineLat) or 0
            local dLat = prevLat and (dev - prevLat) / dt or nil
            prevLat = dev
            if dLat and (dLat > 5 or dLat < -5) then dLat = nil end
            local u = steer - D.crossTrackSteer(dev, kmh, dLat, D.CROSS_TRACK_DODGE_GAIN, D.CROSS_TRACK_DODGE_MAX)
            if u > 5 then u = 5 elseif u < -5 then u = -5 end
            if u < 0.02 and u > -0.02 then u = 0 end
            st.appliedSteer = u
            local k = u * kps
            if k > KMAX then k = KMAX elseif k < -KMAX then k = -KMAX end
            q.w = q.w + (k * v - q.w) * (dt / TAU)
            q.h = q.h + q.w * dt
            q.x = q.x + math.cos(q.h) * v * dt
            q.y = q.y + math.sin(q.h) * v * dt
            -- 往弧內偏離承諾線（左轉 +、右轉 −）：弧上到出弧後 4m
            if lineLat and sNow >= p.s[ai] and sNow <= p.s[ae + 1] + 4 and dev * turn > worst then
                worst = dev * turn
            end
            if reached or sNow > c then break end
        end
        return worst
    end
    for _, turn in ipairs({ 1, -1 }) do
        local inside = run(turn, 0.16, 0.7)
        checkTrue(inside < 0.3, string.format("%s轉 22 km/h、參考點側滑 lr 0.7：弧內側承諾線上往線內漂 <0.3m（實得 %.2f）",
            turn > 0 and "左" or "右", inside))
        local still = run(turn, 0.16, 0)
        checkTrue(still < 0.3, string.format("%s轉 無側滑 plant：同一條線不因扣 β 改壞（實得 %.2f）",
            turn > 0 and "左" or "右", still))
    end
end

scenario("外側承諾線繞非弧折點（髮夾／fallback）：沿線本身追蹤，不在頂點橫切回被繞開的障礙（E2E hairpin-sp hp-t4）")
do
    -- E2E：143° fallback 頂點前 3.7m 停了一台車，承諾 offL −5.25（右髮夾、+l＝彎內，−l＝外側）。車貼線到頂點前 6m，
    -- 投影在外弧上卡在頂點（兩臂垂足都是頂點）、放行後前視點量路線弧長跳到外弧繞完之後、窗內轉角 >15° 退回 pure
    -- pursuit：err 0.12→1.20 一幀，弦橫切頂點內側，12 km/h 撞上停車、StopStuck。
    -- 閉環 plant 同情境二十六（自行車＋一階 yaw 延遲）、Driver 一般 cross-track（latSigned − lineLat）、10 km/h（commit 帽）。
    -- 違規證明：舊制（無 ovOuterBend）髮夾離障礙 0.70／0.08m、切進線內 5.67m（兩檔 plant）；4m 路 90° F350 切進線內 2.59m。
    local D = MDADDynamics
    local function obbDist(cx, cy, h, hw, hl, px, py)
        local dx, dy = px - cx, py - cy
        local u = math.abs(dx * math.cos(h) + dy * math.sin(h)) - hl
        local w = math.abs(-dx * math.sin(h) + dy * math.cos(h)) - hw
        if u < 0 then u = 0 end
        if w < 0 then w = 0 end
        return math.sqrt(u * u + w * w)
    end
    -- 車到 ov 折線的距離與側別（+1＝線的 CCW 側）
    local function lineSide(xs, ys, n, x, y)
        local best, sgn = 1e9, 1
        for i = 1, n - 1 do
            local ex, ey = xs[i + 1] - xs[i], ys[i + 1] - ys[i]
            local L2 = ex * ex + ey * ey
            local t = L2 > 0 and ((x - xs[i]) * ex + (y - ys[i]) * ey) / L2 or 0
            if t < 0 then t = 0 elseif t > 1 then t = 1 end
            local qx, qy = xs[i] + ex * t - x, ys[i] + ey * t - y
            local dd = math.sqrt(qx * qx + qy * qy)
            if dd < best then best, sgn = dd, (ex * (y - ys[i]) - ey * (x - xs[i])) >= 0 and 1 or -1 end
        end
        return best, sgn
    end
    -- 回 離障礙最小車身淨距、往彎內偏離承諾線的最大值、rotN、是否走完 c
    local function closedLoop(p, vp, a, b, c, d, offL, bias, kmh, kmax, tau, obX, obY)
        local turn = 0
        for i = 2, p.n - 1 do
            local dd = p.segH[i] - p.segH[i - 1]
            if dd > math.pi then dd = dd - 2 * math.pi elseif dd < -math.pi then dd = dd + 2 * math.pi end
            if math.abs(dd) > math.abs(turn) then turn = dd end
        end
        local st = F.newState()
        F.setRuntimeLimits(st, 3, 7, 6, 2)
        F.setLaneBias(st, bias)
        local ox, oy = {}, {}
        local n, s0, why, s1 = F.buildOffsetLine(p, a - 4, a, b, c, d, offL, bias, ox, oy, nil, nil, nil, bias)
        checkEq(why, "ok", "外側承諾線可建")
        checkTrue(F.setOffset(st, a, b, c, d, offL, ox, oy, n, s0, s1), "外側承諾線 setOffset")
        st.trackTangent = true
        local qi = F.segIndexAt(p, a - 2)
        local h = p.segH[qi]
        local t = (a - 2 - p.s[qi]) / p.segLen[qi]
        local car = { x = p.x[qi] + (p.x[qi + 1] - p.x[qi]) * t - math.sin(h) * bias,
            y = p.y[qi] + (p.y[qi + 1] - p.y[qi]) * t + math.cos(h) * bias, h = h, w = 0, v = kmh / KMH }
        local clr, inside, rotN, was, prevLd = 1e9, 0, 0, false, nil
        for _ = 1, 3000 do
            local v = car.v * KMH
            local steer, tgt, rem, _, _, _, latS, lineLat = F.control(p, st, car.x, car.y, car.h, v, DT)
            local sNow = p.length - rem
            if st.rotating and not was then rotN = rotN + 1 end
            was = st.rotating
            if not st.rotating and v >= 1 and lineLat then
                local ld = latS - lineLat
                local dl = prevLd and (ld - prevLd) / DT or nil
                if dl and (dl > 5 or dl < -5) then dl = nil end
                steer = steer - D.crossTrackSteer(ld, v, dl)
                prevLd = ld
            else
                prevLd = nil
            end
            local tv = math.min(tgt, kmh) / KMH
            if tv < car.v then car.v = math.max(tv, car.v - 7 * DT) else car.v = math.min(tv, car.v + 3 * DT) end
            if steer > 5 then steer = 5 elseif steer < -5 then steer = -5 end
            if steer < 0.02 and steer > -0.02 then steer = 0 end
            st.appliedSteer = steer
            local k = math.max(-kmax, math.min(kmax, steer * 0.4))
            car.w = car.w + (k * car.v - car.w) * (DT / tau)
            car.h = car.h + car.w * DT
            car.x = car.x + math.cos(car.h) * car.v * DT
            car.y = car.y + math.sin(car.h) * car.v * DT
            if obX then
                local o = obbDist(car.x, car.y, car.h, vp.halfW, vp.halfL, obX, obY)
                if o < clr then clr = o end
            end
            if sNow > a and sNow < c then
                local dv, sg = lineSide(ox, oy, n, car.x, car.y)
                if sg * turn > 0 and dv > inside then inside = dv end
            end
            if sNow > c then return clr, inside, rotN, true end
        end
        return clr, inside, rotN, false
    end
    -- (1) E2E hairpin-sp：CarNormal、第一次 commit 的 a/b/c/d/offL、常駐 0.5。plant 兩檔：rMin 夾限＋τ0.35（情境二十六）、
    --     E2E 實測 yaw（st 2.4 → 2.4 rad/s @12 km/h ≈ κ0.55）＋τ0.25。
    local vp = { valid = true, geometryValid = true, halfW = 0.81, halfL = 2.37, rMin = 3.03,
        wheelbase = 2.66, delta0Safe = 0.72, deltaVSafe = 0.24, maxSpeed = 90 }
    local p = F.begin({ pts = { 5217.5, 11108.2, 5217.5, 11122.5, 5230.0, 11147.5, 5244.6, 11176.8, 5159.8, 11134.4 },
        segSurface = { "paved", "paved", "paved", "paved" }, segWidth = { 7, 7, 7, 17 } }, 90, 8, vp)
    p.lookScale = 1.40
    while not F.stepBuild(p, 100000) do end
    checkEq(p.filletFallbackN, 1, "fixture：143° 頂點是 fallback")
    for _, pl in ipairs({ { 1 / 3.03, 0.35 }, { 0.55, 0.25 } }) do
        local clr, inside, rotN, done = closedLoop(p, vp, 55.83, 66.75, 76.45, 87.17, -5.25, 0.5, 10, pl[1], pl[2],
            5243.5, 11173.2)
        local tag = string.format("髮夾外側 −5.25（κmax %.2f τ%.2f）：", pl[1], pl[2])
        checkTrue(done and rotN == 0, string.format("%s走完保持段且不進 ROTATE（rotN %d）", tag, rotN))
        checkTrue(clr >= 2.5, string.format("%s車身離頂點前的停車 ≥2.5m（實得 %.2f）", tag, clr))
        checkTrue(inside < 1.0, string.format("%s往彎內偏離承諾線 <1m（實得 %.2f）", tag, inside))
    end
    -- (2) 1002g 型：4m 路 90° fallback、F350（rMin 4.32）外側 3m、4 km/h。線在混合區的半徑≈5.5m＞rMin（1002g 記的「|l|<rMin
    --     走不了」不成立）；舊制切進線內 2.6m 是同一個投影卡頂點＋15° 閘。
    local vf = { valid = true, geometryValid = true, halfW = 1.0, halfL = 2.9, rMin = 4.32,
        wheelbase = 3.6, delta0Safe = 0.7, deltaVSafe = 0.25, maxSpeed = 90 }
    local q = F.begin({ pts = { 0, 0, 40, 0, 40, 40 }, segSurface = { "paved", "paved" }, segWidth = { 4, 4 } }, 90, 8, vf)
    q.lookScale = 1.5
    while not F.stepBuild(q, 100000) do end
    checkEq(q.filletFallbackN, 1, "fixture：4m 路 90° 頂點是 fallback")
    local _, inside, rotN, done = closedLoop(q, vf, 24, 34, 46, 56, -3, 0, 4, 1 / 4.32, 0.35)
    checkTrue(done and rotN == 0, string.format("4m 路 90° F350 外側 3m：走完且不進 ROTATE（rotN %d）", rotN))
    checkTrue(inside < 1.0, string.format("4m 路 90° F350 外側 3m：往彎內偏離承諾線 <1m（實得 %.2f）", inside))
end

scenario("1002u：連續小弧——弧間短直段前饋不鋸齒、高速增益只在弧上穩態學（steer 補一階延遲），不被入出弧過渡灌高")
do
    -- 1001h E2E rc45arc 1006：15° 門檻時連續小弧之間前饋收尾＋爬升（sff −0.22／−0.06／−0.13 跳），steer 先降、yaw 還在＝
    -- 高速增益 0.97→2.19，R60 彎前饋只剩四成外漂接觸。Plant 同情境 35（yaw 一階追 G·u、Driver cross-track 弧段 ×ARC、死區）。
    -- 違規證明：收尾不越過短直段＝(1) 鋸齒紅、(2) 學不到紅；舊學法（不看穩態、不補延遲）＝(2) 1.55 紅；只看穩態
    -- 不補延遲＝(3) 0.73 紅；只補延遲不看穩態＝(4) 1.77 紅。
    local D = MDADDynamics
    local VP = { valid = true, geometryValid = true, halfW = 0.9, rMin = 4.3, wheelbase = 2.9,
        delta0Safe = 0.72, deltaVSafe = 0.24, maxSpeed = 120, lookScale = 1.2 }
    local function road(turns, spacing)
        local pts, h, x, y = { 0, 0, 200, 0 }, 0, 200, 0
        for _, t in ipairs(turns) do
            h = h + math.rad(t)
            x, y = x + spacing * math.cos(h), y + spacing * math.sin(h)
            pts[#pts + 1], pts[#pts + 2] = x, y
        end
        x, y = x + 250 * math.cos(h), y + 250 * math.sin(h)
        pts[#pts + 1], pts[#pts + 2] = x, y
        local ss, ww = {}, {}
        for k = 1, #pts / 2 - 1 do ss[k], ww[k] = "paved", 8 end
        return { pts = pts, segSurface = ss, segWidth = ww }
    end
    -- 定速閉環：回 (學滿 0.5s 後的最大高速增益／G, 學習秒數, 弧段區內 |前饋| 最小／最大)
    local function run(route, G, tau)
        local dt = 1 / 60
        local p = F.begin(route, 120, 4, VP)
        while not p.ready do F.stepBuild(p, 4096) end
        local a0, a1
        for i = 1, p.n - 1 do
            if p.segKind[i] == D.SEG_ARC then a0 = a0 or p.s[i]; a1 = p.s[i + 1] end
        end
        local st = F.newState()
        F.setLaneBias(st, 2)
        F.setRuntimeLimits(st, 3, 6, 7, 3)
        st.yawGain = 0.8
        local car = { x = 120, y = 2, h = 0, w = 0, v = 70 / 3.6 }
        local prevLat, gMax, ffs = nil, 0, {}
        for _ = 1, 60 * 120 do
            local steer, _, rem, reached, _, _, latSigned = F.control(p, st, car.x, car.y, car.h, 70, dt)
            local sNow = p.length - rem
            local latDev = latSigned - F.laneBiasAt(p, 2, st.idx, sNow)
            local dLat = prevLat and (latDev - prevLat) / dt or nil
            if dLat and (dLat > 5 or dLat < -5) then dLat = nil end
            prevLat = latDev
            local xg, xm
            if st.curveHardActive then xg, xm = D.CROSS_TRACK_ARC_GAIN, D.CROSS_TRACK_ARC_MAX end
            local u = steer - D.crossTrackSteer(latDev, 70, dLat, xg, xm)
            if u > 5 then u = 5 elseif u < -5 then u = -5 end
            if u < 0.02 and u > -0.02 then u = 0 end
            st.appliedSteer, st.escLimited = u, false
            local wT = G * u
            local wMax = car.v / VP.rMin
            if wT > wMax then wT = wMax elseif wT < -wMax then wT = -wMax end
            car.w = car.w + (wT - car.w) * (dt / tau)
            car.h = car.h + car.w * dt
            car.x, car.y = car.x + math.cos(car.h) * car.v * dt, car.y + math.sin(car.h) * car.v * dt
            if a0 and sNow > a0 + 10 and sNow < a1 - 10 then ffs[#ffs + 1] = st.ffSteer or 0 end
            if st.yawGainHi and (st.hiLearnT or 0) >= 0.5 and st.yawGainHi > gMax then gMax = st.yawGainHi end
            if reached or sNow > p.length - 150 then break end
        end
        table.sort(ffs)
        local med = ffs[(#ffs + (#ffs % 2)) / 2] or 0
        return gMax / G, st.hiLearnT or 0, med > 0 and (ffs[1] or 0) / med or 0, (st.yawGainHi or 0) / G
    end
    local same = road({ 15, 15, 15, 15, 15, 15, 15, 15 }, 15)
    local alt = road({ 18, -18, 18, -18, 18, -18 }, 20)
    -- (1)(2) 同向 15°×8、每 15m（弧間直段約 1.5m，短於 70 km/h 的 lead 6.8m）
    local g, learn, ffRatio = run(same, 1.0, 0.35)
    checkTrue(ffRatio > 0.6, string.format("(1) 連續同向小弧：弧段區內前饋最小／中位 %.2f > 0.6（不在每個子弧間收尾再爬升）", ffRatio))
    checkTrue(learn >= 0.5 and g > 0.85 and g < 1.15,
        string.format("(2) 連續同向小弧學得到高速增益、不灌高：學 %.1fs、最大 %.2f×G", learn, g))
    -- (3) 交錯 ±18°、每 20m（S 彎），G 0.6：steer 不補延遲＝穩態段 yaw 還在追、比值偏低
    local gEnd
    g, _, _, gEnd = run(alt, 0.6, 0.35)
    checkTrue(gEnd > 0.9 and gEnd < 1.1, string.format("(3) 交錯小弧 G 0.6：學到 %.2f×G（不補延遲 0.73）", gEnd))
    -- (4) 同一條、G 1.0、plant 比假設的 τ 快（0.25）：低通補過頭的入出弧幀由穩態門檻擋掉
    g = run(alt, 1.0, 0.25)
    checkTrue(g < 1.4, string.format("(4) τ 0.25 交錯小弧：高速增益最大 %.2f×G < 1.4（不看穩態 1.77）", g))
end

scenario("1006：弧上往彎外側滑（過轉）不灌高 yawGainHi、衝出上限就整份重學（正式服 1005h 12 fps：ygh 貼上限 3、前饋剩三分之一、外漂撞路緣）")
do
    -- 正式服 1005h（92nissanGTR，fdt 83ms）：65 km/h 進 R≈47 右彎、第一個高速弧剛開始學就過轉——yr 0.73（路徑需求 0.38 的
    -- 1.9 倍）、vt 0.2→0.8→1.5 m/s、steer 回到 0.18 再反打，ESC 沒觸發；第一筆 ygh 就是 3.0，sff 剩 −0.03～−0.05（< minFF＝
    -- 學習閘門再也打不開），之後 72 km/h 外漂 1.94m 側滑撞路緣。Plant：yaw 一階追 G·u（τ 0.35）、Driver 同式 cross-track；
    -- 側滑段 yaw 固定 1.9× 路徑需求、與 steer 脫鉤，質心往彎外滑向 1.55 m/s（位置走 h+β，Follower 的 state.slip 量得到），
    -- 之後 0.2s 回抓地。dt 1/12 與 1/60 都跑：學法的弱點與幀率無關，低幀率只是側滑多（語料 >40 km/h 弧上 |vt|/v>0.03：
    -- 低幀率 22%、正常幀率 3%）。(3) 沒有側滑的 yaw 尖刺（碰路緣）照樣能把估計推出上限，那時整份重學、留 hiCapObs 給 Driver 發事件。
    -- 違規證明：拿掉側滑閘門＝(1)(2) 紅；拿掉衝出上限重學＝(3) 紅；學習閘門不乘 ffGateK＝(4) 紅。
    local D = MDADDynamics
    local VP = { valid = true, geometryValid = true, halfW = 0.9, rMin = 4.3, wheelbase = 2.6,
        delta0Safe = 0.72, deltaVSafe = 0.24, maxSpeed = 120, lookScale = 1.2 }
    -- 直 150 → 右 60° R47 → 直 150 → 右 60° R47 → 直 150（y 向南：heading 減＝右轉）
    local R, ang = 47, math.rad(60)
    local tl = R * math.tan(ang / 2)
    local w = 2 * (R * (1 - math.cos(ang / 2)) + VP.halfW + 0.45)
    local x2, y2 = 150 + tl + (150 + 2 * tl) * math.cos(-ang), (150 + 2 * tl) * math.sin(-ang)
    local route = { pts = { 0, 0, 150 + tl, 0, x2, y2, x2 + 150 * math.cos(-2 * ang), y2 + 150 * math.sin(-2 * ang) },
        segSurface = { "paved", "paved", "paved" }, segWidth = { w, w, w } }
    local p = F.begin(route, 120, 4, VP)
    while not p.ready do F.stepBuild(p, 4096) end
    local arcs = {}
    for i = 1, p.n - 1 do
        if p.segKind[i] == D.SEG_ARC then
            local a = arcs[#arcs]
            if a and a[2] == p.s[i] then a[2] = p.s[i + 1] else arcs[#arcs + 1] = { p.s[i], p.s[i + 1] } end
        end
    end
    -- 定速 65 km/h 閉環。slideS＝第一弧前饋穩態後的側滑秒數；bump＝第一弧學滿 0.8s 後三幀 yaw 6 rad/s 尖刺（無側滑）；
    -- seedHi＝起步就帶著學滿的高速增益（種子格式）。回 (第二弧入口的 ygh／G, 第二弧 ±10m 內最大 |latDev|, 跑完的 ygh／G,
    -- 尖刺最後一幀之後那次 control 的 ygh／hiCapLearnT, hiCapObs)
    local function run(dt, G, slideS, bump, seedHi)
        local st = F.newState()
        F.setLaneBias(st, 0.5)
        F.setRuntimeLimits(st, 3, 6, 7, 1.2)
        st.yawGain = G
        if seedHi then st.yawGainHi, st.hiLearnT, st.hiSteerF, st.hiYawF = seedHi, 1, 0.5, seedHi * 0.5 end
        local kmh = 65
        local v = kmh / 3.6
        local car = { x = 60, y = 0.5, h = 0, w = 0, vy = 0 }
        local prevLat, slid, bumped, g2, dev2, capObs, after = nil, 0, 0, nil, 0, nil, nil
        for _ = 1, math.floor(80 / dt) do
            local steer, _, rem, reached, _, _, latSigned = F.control(p, st, car.x, car.y, car.h, kmh, dt)
            local sNow = p.length - rem
            if bumped == 3 and after == nil then after = { yawGainHi = st.yawGainHi, hiCapLearnT = st.hiCapLearnT } end
            if st.hiCapObs then capObs, st.hiCapObs = st.hiCapObs, nil end
            local latDev = latSigned - F.laneBiasAt(p, 0.5, st.idx, sNow)
            local dLat = prevLat and (latDev - prevLat) / dt or nil
            if dLat and (dLat > 5 or dLat < -5) then dLat = nil end
            prevLat = latDev
            local xg, xm
            if st.curveHardActive then xg, xm = D.CROSS_TRACK_ARC_GAIN, D.CROSS_TRACK_ARC_MAX end
            local u = steer - D.crossTrackSteer(latDev, kmh, dLat, xg, xm)
            if u > 5 then u = 5 elseif u < -5 then u = -5 end
            if u < 0.02 and u > -0.02 then u = 0 end
            st.appliedSteer, st.escLimited = u, false
            if slid < slideS and (slid > 0 or (sNow > arcs[1][1] and (st.ffSteadyT or 0) >= 0.35)) then
                slid = slid + dt
                car.w = -1.9 * v / R
                car.vy = car.vy + (1.55 - car.vy) * math.min(1, dt / 0.3)
            elseif bump and bumped < 3 and (bumped > 0 or (sNow < arcs[1][2] and (st.hiLearnT or 0) >= 0.8)) then
                bumped = bumped + 1
                car.w = -6
            else
                local wT = G * u
                if wT > v / VP.rMin then wT = v / VP.rMin elseif wT < -v / VP.rMin then wT = -v / VP.rMin end
                car.w = car.w + (wT - car.w) * math.min(1, dt / 0.35)
                car.vy = car.vy * math.max(0, 1 - dt / 0.2)
            end
            local hm = car.h + car.w * dt * 0.5
            car.h = car.h + car.w * dt
            local b = math.atan(car.vy / v)
            car.x, car.y = car.x + math.cos(hm + b) * v * dt, car.y + math.sin(hm + b) * v * dt
            if g2 == nil and sNow > arcs[2][1] then g2 = (st.yawGainHi or G) / G end
            if sNow > arcs[2][1] - 10 and sNow < arcs[2][2] + 10 and math.abs(latDev) > dev2 then dev2 = math.abs(latDev) end
            if reached or sNow > arcs[2][2] + 30 then break end
        end
        return g2 or -1, dev2, (st.yawGainHi or G) / G, after, capObs
    end
    for _, dt in ipairs({ 1 / 12, 1 / 60 }) do
        local fps = math.floor(1 / dt + 0.5)
        for _, G in ipairs({ 0.7, 1.3 }) do
            local _, dev0 = run(dt, G, 0)
            local g2, dev2 = run(dt, G, 0.5)
            -- (1) 過轉 0.5s 後第二弧入口的高速增益仍在真值附近（修前 2.3–3.2×G 自鎖、前饋剩一半以下）。殘差來自側滑起頭
            --   β 還沒到門檻的一兩幀（yaw 先衝、β 後到），回抓地後第二弧照常學回真值。
            checkTrue(g2 > 0.8 and g2 < 1.5, string.format("(1) %d fps G %.1f 第一弧過轉 0.5s：第二弧入口 ygh %.2f×G 在 0.8–1.5", fps, G, g2))
            -- (2) 第二弧（同半徑同速）偏差：修前 +1.6m 以上（前饋只剩三分之一）
            checkTrue(dev2 < dev0 + 0.4, string.format("(2) %d fps G %.1f：第二弧最大偏差 %.2fm < 無側滑 %.2f＋0.4", fps, G, dev2, dev0))
        end
    end
    -- (3) 12 fps、G 1.1：學滿後碰一下（三幀 yaw 6 rad/s、無側滑，側滑閘門擋不到）把估計推出上限 → 那幀整份重學（ygh 清空、
    --   留 hiCapObs／hiCapLearnT 給 Driver 發 yawgain hi-cap 事件），之後學回真值；修前夾在 3.0、前饋縮到門檻下學不回來。
    local _, _, gEnd, after, capObs = run(1 / 12, 1.1, 0, true)
    checkTrue(capObs ~= nil and capObs > 3 and after ~= nil and after.yawGainHi == nil and (after.hiCapLearnT or 0) >= 0.8,
        string.format("(3) yaw 尖刺推出上限：hiCapObs %.2f > 3、重學（ygh %s）、記下已學 %.2fs", capObs or -1,
            tostring(after and after.yawGainHi), after and after.hiCapLearnT or -1))
    checkTrue(gEnd > 0.85 and gEnd < 1.15, string.format("(3) 重學後學回真值：%.2f×G", gEnd))
    -- (4) 上限內的高估也不自鎖：帶著 2.5（G 1.1 的 2.3 倍，種子格式學滿）起步，補足後前饋縮到 minFF 以下；學習閘門看沒補足
    --   時的前饋（ffGateK）才學得回來。修前整趟停在 2.5。
    local _, _, gSeed = run(1 / 12, 1.1, 0, false, 2.5)
    checkTrue(gSeed > 0.85 and gSeed < 1.15, string.format("(4) 起步帶 2.5 的高估：跑完學回 %.2f×G", gSeed))
end

scenario("1004：≤90° fallback 彎內側放行後前視補車道弧長（正式服 1002y：2.94m 首段接 90°、常駐 2.5，起步誤進 ROTATE 四次＝迴圈交還）")
do
    -- 路線起點 2.94m 東行接 90° fallback 右折（+l＝彎內側），VanSpiffo（rMin 2.92）常駐 2.5，車在首段起點後 0.7m 起步。
    -- 舊制 ≤90° 放行後前視不補車道弧長：90° 彎內側塌掉 2·b·tan45°＝5m，前視下限 4.5m 的目標落在車身旁／車後，
    -- err 一幀 −1.78→+2.92 進 ROTATE（逐幀重播正式服位姿，rs／err 與片段逐位相同）。≤90° 的鉗點／放行仍量中心線頂點
    -- （1002t 未經 campaign 不動）：鉗住時 kinkHeld＝頂點弧長，投影過「頂點−放行距」才放行（舊制第 6 幀 sNow 0.17；
    -- 1006 放行距扣轉向支點後門檻 0.67，片段前 8 幀都鉗住）。
    -- 違規證明：放行後不加 laneExtra＝(1)(3) 紅；≤90° 鉗點改量車道折點＝(2) 紅。
    local D = MDADDynamics
    local vp = { valid = true, geometryValid = true, halfW = 0.85, halfL = 2.12, rMin = 2.9188,
        wheelbase = 2.56, delta0Safe = 0.72, deltaVSafe = 0.24, maxSpeed = 65 }
    local route = F.despikeRoute({ pts = { 12297.0556640625, 1655, 12300, 1655, 12300, 1655.5, 12300, 1656,
        12300, 1726, 12300, 1800 }, segSurface = { "paved", "paved", "paved", "paved", "paved" },
        segWidth = { 10, 10, 10, 10, 10 } })
    local p = F.begin(route, 65, 8, vp)
    p.lookScale = 1.377 -- 片段檔頭的 configureFollower 值
    while not F.stepBuild(p, 100000) do end
    checkEq(p.segKind[1], D.SEG_FALLBACK, "fixture：2.94m 首段後的 90° 頂點是 fallback")
    local sK = p.s[2]
    local rows = { -- 正式服片段 x, y, heading, km/h, 秒
        { 12296.3359375, 1655.8046875, 0.9702, -0.05, 0.000 },
        { 12296.3359375, 1655.8046875, 0.9690, 0.14, 0.206 },
        { 12296.3671875, 1655.84375, 0.9559, 2.12, 0.409 },
        { 12296.53125, 1655.9453125, 0.8676, 4.70, 0.614 },
        { 12296.8203125, 1656.125, 0.7516, 7.18, 0.828 },
        { 12297.2265625, 1656.3984375, 0.6899, 9.96, 1.040 },
        { 12297.484375, 1657, 0.9970, 11.30, 1.246 },
        { 12297.640625, 1657.2734375, 0.9812, 8.57, 1.360 },
        { 12297.765625, 1657.453125, 0.9813, 5.98, 1.466 },
    }
    local st = F.newState()
    F.setLaneBias(st, 2.5)
    -- 1006：放行距扣轉向支點（KINK_PIVOT_WB×軸距），放行門檻＝頂點 − (rMin·tan45° − 支點)
    local relK = 2.9188 - F.KINK_PIVOT_WB * 2.56
    local maxErr, rotSeen, prevT, held, heldAtVertex, ruleOk = 0, false, nil, 0, true, true
    for _, r in ipairs(rows) do
        local _, _, rem, _, err = F.control(p, st, r[1], r[2], r[3], r[4], prevT and r[5] - prevT or 0.2)
        prevT = r[5]
        if math.abs(err) > maxErr then maxErr = math.abs(err) end
        if st.rotating then rotSeen = true end
        -- 只看投影還在入彎臂的幀（片段第 9 幀是舊制放行後已轉進出彎臂的位姿，投影交接到出彎臂）
        local before = p.length - rem < sK - relK
        if st.kinkHeld ~= nil then
            held = held + 1
            if st.kinkHeld ~= sK then heldAtVertex = false end
            if not before then ruleOk = false end
        elseif st.idx == 1 and (before or st.kinkExitS ~= sK) then
            ruleOk = false
        end
    end
    checkTrue(maxErr < math.rad(135) and not rotSeen,
        string.format("(1) 逐幀重播：放行後目標在車前，最大 err %.0f° < ROTATE_ENTER 135°、不進 ROTATE", math.deg(maxErr)))
    checkTrue(held >= 5 and heldAtVertex and ruleOk, string.format(
        "(2) ≤90° 鉗點／放行仍量中心線頂點：鉗 %d 幀（≥5）、鉗在頂點 %s、鉗住⇔投影在頂點−%.2f 之前 %s",
        held, tostring(heldAtVertex), relK, tostring(ruleOk)))
    -- (3) 閉環（plant 同 1002t 髮夾情境：自行車＋一階 yaw 延遲、Driver 一般 cross-track）：同起點靜止起步
    local car = { x = 12296.3359375, y = 1655.8046875, h = 0.9702, w = 0, v = 0 }
    local st2 = F.newState()
    F.setLaneBias(st2, 2.5)
    local rotN, was, prevLd, done = 0, false, nil, false
    for _ = 1, 30 * 20 do
        local kmh = car.v * KMH
        local steer, tgt, rem, _, _, _, latS = F.control(p, st2, car.x, car.y, car.h, kmh, DT)
        if st2.rotating and not was then rotN = rotN + 1 end
        was = st2.rotating
        if not st2.rotating and kmh >= 3 then
            local ld = latS - 2.5
            steer = steer - D.crossTrackSteer(ld, kmh, prevLd and (ld - prevLd) / DT or nil)
            prevLd = ld
        end
        local tv = tgt / KMH
        if tv < car.v then car.v = math.max(tv, car.v - 7 * DT) else car.v = math.min(tv, car.v + 3 * DT) end
        if steer > 5 then steer = 5 elseif steer < -5 then steer = -5 end
        if steer < 0.02 and steer > -0.02 then steer = 0 end
        local k = math.max(-1 / vp.rMin, math.min(1 / vp.rMin, steer * 0.4))
        car.w = car.w + (k * car.v - car.w) * (DT / 0.35)
        car.h = car.h + car.w * DT
        car.x = car.x + math.cos(car.h) * car.v * DT
        car.y = car.y + math.sin(car.h) * car.v * DT
        if p.length - rem > 40 then done = true break end
    end
    checkTrue(done and rotN == 0, string.format("(3) 閉環靜止起步：走過 s 40 且不進 ROTATE（rotN %d、走完 %s）",
        rotN, tostring(done)))
    -- (4) E2E 1004a replay 同一起點：路線從車位起（4m 首段接 90°＋兩段 0.5m 短段），實車在車道折點內側緊轉、沿
    --   彎內側車道直下。車到不了入彎臂段尾；頂點後緊接短段時 idx+1 的端點比入彎臂遠，舊制只有 idx+1 能交接＝投影
    --   釘在 s 1.5、側偏一路長到 7m 後誤進 ROTATE（實機三次交還）。交接圓內＋車頭朝出臂時進度量到出彎臂。
    --   違規證明：段尾延伸拿掉 kinkHandover 條件＝(4) 紅。
    local route4 = F.despikeRoute({ pts = { 12296, 1655, 12300, 1655, 12300, 1655.5, 12300, 1656, 12300, 1726, 12300, 1800 },
        segSurface = { "paved", "paved", "paved", "paved", "paved" }, segWidth = { 10, 10, 10, 10, 10 } })
    local p4 = F.begin(route4, 65, 8, vp)
    while not F.stepBuild(p4, 100000) do end
    local st4 = F.newState()
    F.setLaneBias(st4, 2.5)
    local path = {}
    local px4, py4 = 12296.0, 1655.0
    while px4 < 12297.4 do path[#path + 1] = { px4, py4, math.pi / 4 }; px4, py4 = px4 + 0.0707, py4 + 0.0707 end
    for k = 1, 6 do path[#path + 1] = { 12297.4 + 0.1 * k / 6, py4 + 0.15 * k, math.pi / 4 * (1 + k / 6) } end
    py4 = path[#path][2]
    while py4 < 1666 do py4 = py4 + 0.1; path[#path + 1] = { 12297.5, py4, math.pi / 2 } end
    local rot4, sEnd = false, 0
    for _, q in ipairs(path) do
        local _, _, rem4 = F.control(p4, st4, q[1], q[2], q[3], 11, 1 / 30)
        if st4.rotating then rot4 = true end
        sEnd = p4.length - rem4
    end
    checkTrue(not rot4 and sEnd > 13, string.format(
        "(4) 彎內側緊轉沿車道直下：投影交接到出彎臂（s %.2f > 13）、不進 ROTATE（%s）", sEnd, tostring(rot4)))
end

scenario("1004：回授用 yaw 增益（yawGainFb）不學撞擊／甩尾的反相幀與 ESC 限幅幀；低增益車照常學到低值")
do
    -- 正式服 1002y 片段：撞擊／甩尾時 yaw 與施加轉向反相，yawGainFb 一路夾到 0.08，Driver 回授正規化放大到 FB_NORM_MAX
    -- → 轉向極限環（st ±1.5、yr ±6.6）又餵反相資料、學不回來。合成：直路 20 km/h、30 FPS，施加轉向 ±ap 每 0.5 秒
    -- 換向，yaw＝G·ap（同相，學到的就是 G）；第 4 秒起插入異常窗。噪聲下不偏高的契約在「1001h」情境（反相門檻用 0 即紅）。
    -- 違規證明：拿掉反相剔除＝(1) 紅；拿掉 escLimited 條件＝(2) 紅；剔除條件恆真（全不學）＝(3) 紅。
    local p = buildRoute({ 0, 0, 600, 0 }, 60)
    -- 回 (第 120 幀＝異常窗前, 第 lastK 幀) 的 yawGainFb；anomaly(k, sg) 回 yaw 覆寫（nil＝同相 G·ap）與 escLimited
    local function run(G, ap0, lastK, anomaly)
        local st = F.newState()
        F.setLaneBias(st, 0)
        local x, h, before = 0, 0, nil
        for k = 1, lastK do
            local ap = (math.floor((k - 1) / 15) % 2 == 0) and ap0 or -ap0
            local yaw, esc = anomaly(k, ap > 0 and 1 or -1)
            h = h + (yaw or G * ap) * DT
            x = x + 20 / KMH * DT
            st.appliedSteer, st.escLimited = ap, esc == true
            F.control(p, st, x, 0, h, 20, DT)
            if k == 120 then before = st.yawGainFb end
        end
        return before, st.yawGainFb
    end
    local before, after = run(1.0, 0.8, 138, function(k, sg)
        if k > 120 then return -2.0 * sg, false end
        return nil, false
    end)
    checkTrue(before ~= nil and before > 0.9 and before < 1.1 and after ~= nil and after > 0.5, string.format(
        "(1) G 1 的車 0.6 秒反相 yaw（撞擊／甩尾 −2 rad/s）：回授增益 %.3f→%.3f 仍 > 0.5（窗前 ≈1）", before or -1, after or -1))
    before, after = run(1.0, 0.8, 129, function(k, sg)
        if k > 120 then return 3.0 * sg, true end
        return nil, false
    end)
    checkTrue(after ~= nil and after > 0.9 and after < 1.1, string.format(
        "(2) G 1 的車 0.3 秒 ESC 限幅（同向自轉 3 rad/s）：回授增益 %.3f→%.3f 不被灌高", before or -1, after or -1))
    before, after = run(0.12, 2.0, 180, function() return nil, false end)
    checkTrue(after ~= nil and after > 0.11 and after < 0.13, string.format(
        "(3) Semi 類 G 0.12（同相）：回授增益照常學到 %.3f（0.11–0.13）", after or -1))
end

scenario("1005：同車型轉向增益種子——學滿才記、貼夾限／非有限不收、下一趟從學到的值起步")
do
    -- 每趟 yawGain 從 0.8 重學，重車（G≈0.12–0.15）起步前 1 秒的前饋與回授正規化都照 0.8 算。同一場遊戲同車型
    -- 學過就當種子（MDADFollower.storeGains／seedGains；Driver 在 clearSession 記、startSession 種）。
    -- 違規證明：storeGains 不看學習秒數＝(2) 紅；seedGainOk 收夾限值＝(3) 紅；seedGains 不種 yawGainFb＝(4) 紅。
    local p = buildRoute({ 0, 0, 600, 0 }, 60)
    local function drive(st, G, frames)
        local x, h = 0, 0
        for k = 1, frames do
            local ap = (math.floor((k - 1) / 15) % 2 == 0) and 0.8 or -0.8
            h = h + G * ap * DT
            x = x + 20 / KMH * DT
            st.appliedSteer, st.escLimited = ap, false
            F.control(p, st, x, 0, h, 20, DT)
        end
        return st
    end
    local a = drive(F.newState(), 0.15, 180)
    checkTrue(F.storeGains(a, "T.semi"), "(1) 學滿 6 秒：記下")
    local b = F.newState()
    checkTrue(F.seedGains(b, "T.semi"), "(1) 同鍵新 state：有種子")
    checkNear(b.yawGain, a.yawGain, 1e-12, "(1) yawGain 種子＝上一趟學到的值")
    checkNear(b.yawGainFb, a.yawGainFb, 1e-12, "(1) yawGainFb 種子＝上一趟學到的值")
    checkFalse(F.seedGains(F.newState(), "T.other"), "(1) 別的鍵沒有種子")
    -- (2) 只跑 5 幀（< FF_HI.learnS）就結束：不覆寫已記的值
    local short = drive(F.newState(), 1.0, 5)
    checkFalse(F.storeGains(short, "T.semi"), "(2) 沒學滿：不記")
    local c = F.newState()
    F.seedGains(c, "T.semi")
    checkNear(c.yawGainFb, a.yawGainFb, 1e-12, "(2) 沒學滿的趟次不蓋掉快取")
    -- (3) 貼在夾限上（飽和）、非有限：不收
    local bad = { yawGain = 0.08, ygLearnT = 2, yawGainFb = 0 / 0, fbLearnT = 2, yawGainHi = 3.0, hiLearnT = 2 }
    checkFalse(F.storeGains(bad, "T.bad"), "(3) 0.08／NaN／3.0 全不收")
    checkFalse(F.seedGains(F.newState(), "T.bad"), "(3) 沒有收到東西＝沒有種子")
    -- (4) 下一趟第 10 幀（0.33 秒）：有種子的回授增益已在真值附近，沒種子的還在 0.8 往下爬
    local seeded = F.newState()
    F.seedGains(seeded, "T.semi")
    drive(seeded, 0.15, 10)
    local fresh = drive(F.newState(), 0.15, 10)
    checkTrue(seeded.yawGainFb ~= nil and math.abs(seeded.yawGainFb - 0.15) < 0.03, string.format(
        "(4) 有種子：第 10 幀 yawGainFb %.3f 在 0.15±0.03", seeded.yawGainFb or -1))
    checkTrue(fresh.yawGainFb == nil or fresh.yawGainFb > 0.3, string.format(
        "(4) 對照：沒種子第 10 幀 yawGainFb %s 還 > 0.3", tostring(fresh.yawGainFb)))
    -- (5) 高速增益：學滿（hiLearnT ≥ learnS）才記；種子算學滿、權重 steer 0.5
    local hi = { yawGainHi = 0.4, hiLearnT = 1 }
    checkTrue(F.storeGains(hi, "T.hi"), "(5) 高速增益學滿：記下")
    local d = F.newState()
    F.seedGains(d, "T.hi")
    checkTrue(d.yawGainHi == 0.4 and (d.hiLearnT or 0) >= 0.5 and d.hiSteerF == 0.5 and d.hiYawF == 0.2,
        "(5) 高速增益種子：yawGainHi 0.4、hiLearnT 算學滿、yaw／steer 平均 0.2／0.5")
end

scenario("1004b：彎內偏差退讓——低估增益的過頭前饋＋參考點側滑 plant 上，車已偏內時前饋退讓、不切內擦樹（正式服 0.18.2 兩例半聯結）")
do
    -- 正式服 0.18.2（rev 1002y）SemiTruckLite／SemiTruckBox 內切 1.1–1.4m 擦內側樹、contact 鎖輪：clip-14／17 R≈25 雙 45° 右彎
    -- 44 km/h（學到的 yawGain 0.19、彎上實測 yaw/steer 0.65–0.73，前饋飽和 0.8＝過頭 60%）；clip-31 14m 路轉 8m 路 90° 右彎
    -- 33 km/h（車道 ramp 3→1.74 前段小 steer 轉不動、進弧已偏內，弧上前饋再推）。Plant 照片段擬合：yaw 一階追門檻型目標
    -- （|u|≤0.4 斜率 0.18、以上 1.4；半聯結 |steer|<0.5 實測 0.15–0.2、0.75–1 約 0.6–0.8）、τ 0.15、參考點在無側滑點前 1.5m
    -- （片段 vt/yr 1.3–1.6）；Driver 同式 cross-track（弧段 ×ARC）、回授正規化（FB_NORM_REF 0.5、夾 1..3、放大後上限 1.5）、死區。
    -- 違規證明：FF_HI.inM 改 99（不退讓）＝(1) 1.32、(2) 1.45 紅。(3) 是代價上界：退讓後弧中少轉，門檻型 plant 出彎後小 steer
    -- 轉不動車頭，外漂 0.26／0.63 → 0.57／0.76（離線矩陣同向），超過 0.85 就是退讓換成外甩。
    local D = MDADDynamics
    local VP = { valid = true, geometryValid = true, halfW = 1.06, halfL = 3.6, rMin = 5.875, wheelbase = 5.15,
        delta0Safe = 0.72, deltaVSafe = 0.2, maxSpeed = 50, lookScale = 1.5 }
    local G1, U0, G2, TAU, LR = 0.18, 0.4, 1.4, 0.15, 1.5
    -- 定速閉環：回 (弧前 25m 到弧後 12m 的最大內切, 弧後 15m 的最大外漂)
    local function run(route, kmh, yg, ygf, ygh)
        local dt, v = 1 / 60, kmh / KMH
        local p = F.begin(route, VP.maxSpeed, 4, VP)
        while not p.ready do F.stepBuild(p, 4096) end
        local a0, a9
        for i = 1, p.n - 1 do
            if p.segKind[i] == D.SEG_ARC then a0 = a0 or p.s[i]; a9 = p.s[i + 1] end
        end
        local st = F.newState()
        F.setLaneBias(st, 3)
        F.setRuntimeLimits(st, 3, 6, 3, 1)
        st.yawGain, st.yawGainFb, st.fbSteerF, st.fbYawF = yg, ygf, 0.5, ygf * 0.5
        if ygh then st.yawGainHi, st.hiLearnT, st.hiSteerF, st.hiYawF = ygh, 1, 0.5, ygh * 0.5 end
        -- 起點：弧前 50m（夠在進彎前收斂到常駐車道），q＝無側滑點（參考點後 LR）
        local s0, i0 = math.max(1, a0 - 50), 1
        while p.s[i0 + 1] <= s0 do i0 = i0 + 1 end
        local h = p.segH[i0]
        local f0 = (s0 - p.s[i0]) / (p.s[i0 + 1] - p.s[i0])
        local l0 = F.laneBiasAt(p, 3, i0, s0)
        local q = { x = p.x[i0] + (p.x[i0 + 1] - p.x[i0]) * f0 - math.sin(h) * l0 - math.cos(h) * LR,
            y = p.y[i0] + (p.y[i0 + 1] - p.y[i0]) * f0 + math.cos(h) * l0 - math.sin(h) * LR }
        local w, prevLat, inMax, outMax = 0, nil, 0, 0
        for _ = 1, 60 * 30 do
            local cx, cy = q.x + math.cos(h) * LR, q.y + math.sin(h) * LR
            local steer, _, rem, reached, _, _, latSigned = F.control(p, st, cx, cy, h, kmh, dt)
            local sNow = p.length - rem
            local latDev = latSigned - F.laneBiasAt(p, 3, st.idx, sNow)
            local dLat = prevLat and (latDev - prevLat) / dt or nil
            if dLat and (dLat > 5 or dLat < -5) then dLat = nil end
            prevLat = latDev
            local xg, xm
            if st.curveHardActive then xg, xm = D.CROSS_TRACK_ARC_GAIN, D.CROSS_TRACK_ARC_MAX end
            local u = steer - D.crossTrackSteer(latDev, kmh, dLat, xg, xm)
            local k = 0.5 / (st.yawGainFb or st.yawGain)
            if k < 1 then k = 1 elseif k > 3 then k = 3 end
            local fb = u - (st.ffSteer or 0)
            local lim = math.max(1.5, math.abs(fb))
            u = (st.ffSteer or 0) + math.max(-lim, math.min(lim, k * fb))
            if u > 5 then u = 5 elseif u < -5 then u = -5 end
            if u < 0.02 and u > -0.02 then u = 0 end
            st.appliedSteer, st.escLimited = u, false
            local au = math.abs(u)
            local wT = (G1 * math.min(au, U0) + G2 * math.max(0, au - U0)) * (u < 0 and -1 or 1)
            local wMax = v / VP.rMin
            if wT > wMax then wT = wMax elseif wT < -wMax then wT = -wMax end
            w = w + (wT - w) * (dt / TAU)
            h = h + w * dt
            q.x, q.y = q.x + math.cos(h) * v * dt, q.y + math.sin(h) * v * dt
            -- 右轉（數學 CCW）彎內＝+l
            if sNow > a0 - 25 and sNow < a9 + 12 and latDev > inMax then inMax = latDev end
            if sNow > a9 and sNow < a9 + 15 and -latDev > outMax then outMax = -latDev end
            if reached or sNow > a9 + 15 then break end
        end
        return inMax, outMax
    end
    local r25 = { pts = { -120, 0, 0, 0, 16.5, 15.5, 16.53, 86.5 }, segSurface = { "paved", "paved", "paved" },
        segWidth = { 15, 15, 15 } }
    local in25, out25 = run(r25, 44, 0.19, 0.19, 0.24)
    checkTrue(in25 < 0.7, string.format("(1) R25 雙 45°、44 km/h、學到 0.19（實 0.7）：切內 %.2fm < 0.7（不退讓 1.32）", in25))
    local r90 = { pts = { -65.2, 0, 0, 0, 0, 67 }, segSurface = { "paved", "paved" }, segWidth = { 14, 8 } }
    local in90, out90 = run(r90, 33, 0.32, 0.30, nil)
    checkTrue(in90 < 0.9, string.format("(2) 14m→8m 90°、33 km/h：切內 %.2fm < 0.9（不退讓 1.45）", in90))
    checkTrue(out25 < 0.85 and out90 < 0.85, string.format("(3) 出彎外漂 R25 %.2f／90° %.2f < 0.85（退讓不換成外甩）",
        out25, out90))
end

scenario("1006：出弧殘餘轉角——yaw 快、小 steer 轉不動的車出弧時車頭落後，出口後補轉完（E2E rc61 0008 Silverado 撞路燈）")
do
    -- E2E campaign rc61 0008（1005c）：93chevySilveradoCC 50 km/h 出 R24 46° 左彎（8m 路轉 6m 路），出口車頭落後 0.094 rad，
    -- 1 秒內外漂 0.93m、同時加速到 69 km/h，右前角撞路緣路燈 (2005,14708)。路線＝該案 route cutover 原點、車速照該案 rs→spd
    -- 重播、lookScale 1.5（header profile；begin 不讀 VP.lookScale，Driver configureFollower 才設，這裡直接寫）。Plant 照該案
    -- 擬合：yaw 一階 τ 0.1 追門檻型 G(u)·u（|u|≤0.3 斜率 0.3、以上 1.2：彎上 st 0.5–0.65 時 yr/st≈1.0，出彎 st 0.11–0.25 時
    -- 0.4），參考點在無側滑點前 0.75（片段 vt/yr）；擬合後重現彎上切內 0.47（實 0.47）、出口落後 0.090（實 0.094）、外漂 0.91
    -- （實 0.93）。Driver 管線照實（D.crossTrackGains、回授正規化、死區）。
    -- 違規證明：arcExitResidual 恆回 0＝(1)(2) 紅（0.89／1.09）；拿掉 yaw 率扣除（exitTauS 0）＝(3) 紅（τ0.35 plant 出彎切內
    -- 0.83、重車 1.02）。
    local D = MDADDynamics
    local VP = { valid = true, geometryValid = true, halfW = 0.84, halfL = 2.7, rMin = 3.93, wheelbase = 3.45,
        delta0Safe = 0.72, deltaVSafe = 0.24, maxSpeed = 85 }
    local route = { pts = { 1903.4, 14837.8, 1920.0, 14829.5, 2004.8, 14744.8, 2002.0, 14700.0, 2002.0, 14601.0 },
        segWidth = { 8, 8, 6, 6 }, segSurface = { "paved", "paved", "paved", "paved" } }
    -- 0008 實測（rs, km/h）；rs 1101.52＝弧終點
    local SPD = { 991.7, 71.9, 1012.7, 79.4, 1031.4, 84.9, 1050.8, 85.0, 1055.6, 81.3, 1064.4, 71.9, 1071.9, 63.7,
        1078.7, 54.9, 1084.2, 49.9, 1100.4, 50.1, 1103.4, 52.2, 1109.6, 59.4, 1116.6, 66.6, 1120.5, 69.2 }
    -- 定速 kmh 或重播；回 (弧後 30m 內最大外漂, 弧後 30m 內最大切內)
    local function run(pl, kmh)
        local p = F.begin(route, VP.maxSpeed, 4, VP)
        while not p.ready do F.stepBuild(p, 4096) end
        p.lookScale = 1.5
        local a0, a9
        for i = 1, p.n - 1 do
            if p.segKind[i] == D.SEG_ARC then a0 = a0 or p.s[i]; a9 = p.s[i + 1] end
        end
        local function spdAt(s)
            if kmh then return kmh end
            s = s + 1101.52 - a9
            if s <= SPD[1] then return SPD[2] end
            for i = 3, #SPD - 1, 2 do
                if s <= SPD[i] then return SPD[i - 1] + (SPD[i + 1] - SPD[i - 1]) * (s - SPD[i - 2]) / (SPD[i] - SPD[i - 2]) end
            end
            return math.min(85, SPD[#SPD] + s - SPD[#SPD - 1])
        end
        local st = F.newState()
        F.setLaneBias(st, 1.85)
        F.setRuntimeLimits(st, 3, 6, 7, 1.2)
        st.yawGain, st.yawGainFb, st.fbSteerF, st.fbYawF = pl.yg, pl.yg, 0.5, pl.yg * 0.5
        st.yawGainHi, st.hiLearnT, st.hiSteerF, st.hiYawF = pl.ygh, 1, 0.5, pl.ygh * 0.5
        local dt, LR = 1 / 100, 0.75
        local s0, i0 = a0 - 60, 1
        while p.s[i0 + 1] <= s0 do i0 = i0 + 1 end
        local h = p.segH[i0]
        local f0 = (s0 - p.s[i0]) / (p.s[i0 + 1] - p.s[i0])
        local l0 = F.laneBiasAt(p, 1.85, i0, s0)
        local q = { x = p.x[i0] + (p.x[i0 + 1] - p.x[i0]) * f0 - math.sin(h) * l0 - math.cos(h) * LR,
            y = p.y[i0] + (p.y[i0 + 1] - p.y[i0]) * f0 + math.cos(h) * l0 - math.sin(h) * LR }
        local w, prevLat, out, cut = 0, nil, 0, 0
        for _ = 1, 6000 do
            local v = spdAt(st.projS or s0)
            local steer, _, rem, reached, _, _, latSigned = F.control(p, st, q.x + math.cos(h) * LR,
                q.y + math.sin(h) * LR, h, v, dt)
            local sNow = p.length - rem
            local latDev = latSigned - F.laneBiasAt(p, 1.85, st.idx, sNow)
            local dLat = prevLat and (latDev - prevLat) / dt or nil
            if dLat and (dLat > 5 or dLat < -5) then dLat = nil end
            prevLat = latDev
            local xg, xm = D.crossTrackGains(false, false, st.curveHardActive, false, false, latDev, st)
            local u = steer - D.crossTrackSteer(latDev, v, dLat, xg, xm)
            local k = math.max(1, math.min(3, 0.5 / (st.yawGainFb or st.yawGain)))
            local fb = u - (st.ffSteer or 0)
            u = (st.ffSteer or 0) + math.max(-math.max(1.5, math.abs(fb)), math.min(math.max(1.5, math.abs(fb)), k * fb))
            if u > 5 then u = 5 elseif u < -5 then u = -5 end
            if u < 0.02 and u > -0.02 then u = 0 end
            st.appliedSteer, st.escLimited = u, false
            local au = math.abs(u)
            local wT = (pl.g1 * math.min(au, 0.3) + pl.g2 * math.max(0, au - 0.3)) * (u < 0 and -1 or 1)
            local wMax = v / KMH / VP.rMin
            if wT > wMax then wT = wMax elseif wT < -wMax then wT = -wMax end
            w = w + (wT - w) * (dt / pl.tau)
            h = h + w * dt
            q.x, q.y = q.x + math.cos(h) * v / KMH * dt, q.y + math.sin(h) * v / KMH * dt
            -- 左彎：彎外＝右＝+l
            if sNow > a9 and sNow < a9 + 30 then
                if latDev > out then out = latDev end
                if -latDev > cut then cut = -latDev end
            end
            if reached or sNow > a9 + 30 then break end
        end
        return out, cut
    end
    local FIT = { g1 = 0.3, g2 = 1.2, tau = 0.1, yg = 0.54, ygh = 0.63 }
    local out0008 = run(FIT)
    checkTrue(out0008 < 0.5, string.format("(1) 0008 重播（50 km/h 出彎後加速到 69）：出彎外漂 %.2fm < 0.5（修前 0.89）", out0008))
    local out65 = run(FIT, 65)
    checkTrue(out65 < 0.7, string.format("(2) 同彎定速 65 km/h：出彎外漂 %.2fm < 0.7（修前 1.09）", out65))
    -- (3) yaw 慢的車出口時 yaw 還大、扣完 ≤0 不補：出彎不換成切內（修前 0.40／0.11）
    local _, cutSlow = run({ g1 = 0.6, g2 = 0.6, tau = 0.35, yg = 0.6, ygh = 0.6 }, 65)
    local _, cutHeavy = run({ g1 = 0.15, g2 = 0.6, tau = 0.3, yg = 0.3, ygh = 0.35 })
    checkTrue(cutSlow < 0.5 and cutHeavy < 0.2, string.format(
        "(3) τ0.35 plant 65 km/h／重車重播：出彎切內 %.2f < 0.5、%.2f < 0.2（不扣 yaw 率 0.83／1.02）", cutSlow, cutHeavy))
end

scenario("1006：S 彎反向弧入口偏內——彎內偏差退讓在車已往回走時還回前饋，回程不甩成出彎外偏（E2E e1006e／h1006k f350van 撞路邊樹）")
do
    -- E2E e1006e session-003（1006f）與 h1006k session-004（1006h）：改道長繞行同一個 S 彎（5m 路 26.6° 平移 15m，R42 右弧接 13.5m
    -- 直段接 R42 左弧），93fordF350 55–66 km/h。右弧外漂＋直段上常駐車道 0→0.6 的 ramp，左弧入口車在期望線內側 1.34m，退讓把前饋
    -- 整份收掉 8m（sff 0）、車直走，以 2.5 m/s 橫越期望線、出彎外偏 1.0m，63／66 km/h 右前角撞路邊 r0.7 物 (10922.5,9559.5)。
    -- 路線＝route src 第 14–22 點；車速照實機 rs→spd 重播（rs＝本路線 s＋406.70）；plant 照片段：yaw 一階 τ 0.25 追門檻型
    -- G(u)（|u|≤0.5 斜率 0.2、以上 1.0：入弧 st −0.43／−0.59 時 yr 只有 −0.07／−0.10，弧中 st 0.64 時 0.45），參考點在無側滑點前
    -- 1.2；Driver 管線照實（D.crossTrackGains、回授正規化、死區）。(1)(2) 從實機 t=47.25 的狀態（左弧入口前 1.5m、ld −1.31）起跑。
    -- 違規證明：FF_HI.inLeadS 0（無回程預測）＝(1) 0.83／1.43、(2) 0.74／0.77、(3) 0.83 紅；預測不限回程（往內也加）＝
    -- 1002u (1) 連續小弧前饋塌到 0、0929a ① 出彎外漂 0.83 紅。
    local D = MDADDynamics
    local VP = { valid = true, geometryValid = true, halfW = 0.9, halfL = 2.9, rMin = 4.3212, wheelbase = 3.79,
        delta0Safe = 0.72, deltaVSafe = 0.24, maxSpeed = 85 }
    local route = { pts = { 10945.0, 9406.0, 10940.5, 9414.5, 10940.5, 9463.5, 10940.5, 9509.0, 10940.5, 9511.0,
        10925.5, 9541.0, 10925.5, 9568.0, 10925.0, 9600.0, 10925.0, 9629.0 },
        segWidth = { 5, 5, 5, 5, 5, 5, 5, 5 }, segSurface = { "paved", "paved", "paved", "paved", "paved", "paved", "paved", "paved" } }
    local SPD = { 484.2, 85.1, 489.0, 80.7, 493.3, 76.3, 497.4, 72.4, 501.5, 68.2, 505.2, 66.0, 520.0, 66.0, 527.6, 67.1,
        531.2, 64.9, 534.7, 60.6, 538.2, 56.9, 541.3, 54.3, 544.4, 53.9, 547.6, 55.6, 550.7, 57.6, 554.1, 60.2, 557.4, 61.9,
        560.9, 63.3 }
    local INJ = { x = 10931.1, y = 9531.4, h = 2.0204, w = 0.028, s = 534.7 - 406.70 }
    -- 回 (左弧後 25m 內最大外偏, 左弧起到弧後 25m 的最大 lat)；左彎：彎外＝右＝+l
    local function run(pl, kmh, start)
        local p = F.begin(route, VP.maxSpeed, 4, VP)
        while not p.ready do F.stepBuild(p, 4096) end
        p.lookScale = 1.5
        local a2, b2
        for i = 1, p.n - 1 do
            if p.segKind[i] == D.SEG_ARC and p.s[i] > 120 then a2 = a2 or p.s[i]; b2 = p.s[i + 1] end
        end
        local function spdAt(s)
            if kmh then return kmh end
            s = s + 406.70
            if s <= SPD[1] then return SPD[2] end
            for i = 3, #SPD - 1, 2 do
                if s <= SPD[i] then return SPD[i - 1] + (SPD[i + 1] - SPD[i - 1]) * (s - SPD[i - 2]) / (SPD[i] - SPD[i - 2]) end
            end
            return SPD[#SPD]
        end
        local st = F.newState()
        F.setLaneBias(st, 0.6)
        F.setRuntimeLimits(st, 3, 6, 7, 1.2)
        st.yawGain, st.yawGainFb, st.fbSteerF, st.fbYawF = pl.yg, pl.yg, 0.5, pl.yg * 0.5
        st.yawGainHi, st.hiLearnT, st.hiSteerF, st.hiYawF = pl.ygh, 1, 0.5, pl.ygh * 0.5
        local dt, LR = 1 / 100, 1.2
        local s0, i0 = 30, 1
        while p.s[i0 + 1] <= s0 do i0 = i0 + 1 end
        local h, w = p.segH[i0], 0
        local f0 = (s0 - p.s[i0]) / (p.s[i0 + 1] - p.s[i0])
        local l0 = F.laneBiasAt(p, 0.6, i0, s0)
        local q = { x = p.x[i0] + (p.x[i0 + 1] - p.x[i0]) * f0 - math.sin(h) * l0 - math.cos(h) * LR,
            y = p.y[i0] + (p.y[i0 + 1] - p.y[i0]) * f0 + math.cos(h) * l0 - math.sin(h) * LR }
        if start then
            h, w, s0 = start.h, start.w, start.s
            q.x, q.y = start.x - math.cos(h) * LR, start.y - math.sin(h) * LR
        end
        local prevLat, out, latMax = nil, 0, -9
        for _ = 1, 3000 do
            local v = spdAt(st.projS or s0)
            local steer, _, rem, reached, _, _, latSigned = F.control(p, st, q.x + math.cos(h) * LR,
                q.y + math.sin(h) * LR, h, v, dt)
            local sNow = p.length - rem
            local latDev = latSigned - F.laneBiasAt(p, 0.6, st.idx, sNow)
            local dLat = prevLat and (latDev - prevLat) / dt or nil
            if dLat and (dLat > 5 or dLat < -5) then dLat = nil end
            prevLat = latDev
            local xg, xm = D.crossTrackGains(false, false, st.curveHardActive, false, false, latDev, st)
            local u = steer - D.crossTrackSteer(latDev, v, dLat, xg, xm)
            local k = math.max(1, math.min(3, 0.5 / (st.yawGainFb or st.yawGain)))
            local fb = u - (st.ffSteer or 0)
            u = (st.ffSteer or 0) + math.max(-math.max(1.5, math.abs(fb)), math.min(math.max(1.5, math.abs(fb)), k * fb))
            if u > 5 then u = 5 elseif u < -5 then u = -5 end
            if u < 0.02 and u > -0.02 then u = 0 end
            st.appliedSteer, st.escLimited = u, false
            local au = math.abs(u)
            local wT = (pl.g1 * math.min(au, pl.knee) + pl.g2 * math.max(0, au - pl.knee)) * (u < 0 and -1 or 1)
            local wMax = v / KMH / VP.rMin
            if wT > wMax then wT = wMax elseif wT < -wMax then wT = -wMax end
            w = w + (wT - w) * (dt / pl.tau)
            h = h + w * dt
            q.x, q.y = q.x + math.cos(h) * v / KMH * dt, q.y + math.sin(h) * v / KMH * dt
            if sNow >= b2 and latDev > out then out = latDev end
            if sNow > a2 and latSigned > latMax then latMax = latSigned end
            if reached or sNow > b2 + 25 then break end
        end
        return out, latMax
    end
    local FIT = { g1 = 0.2, knee = 0.5, g2 = 1.0, tau = 0.25, yg = 0.6, ygh = 0.65 }
    local out1, lat1 = run(FIT, nil, INJ)
    checkTrue(out1 < 0.6 and lat1 < 1.2, string.format(
        "(1) F350 擬合 plant、實機左弧入口狀態重播：出彎外偏 %.2fm < 0.6、最大右偏 lat %.2f < 1.2（修前 0.83／1.43）", out1, lat1))
    local outLin = run({ g1 = 0.6, knee = 0.3, g2 = 0.6, tau = 0.25, yg = 0.6, ygh = 0.6 }, nil, INJ)
    local outSlow = run({ g1 = 0.6, knee = 0.3, g2 = 0.6, tau = 0.35, yg = 0.6, ygh = 0.6 }, nil, INJ)
    checkTrue(outLin < 0.4 and outSlow < 0.4, string.format(
        "(2) 線性 plant τ0.25／τ0.35 同狀態：出彎外偏 %.2f／%.2f < 0.4（修前 0.74／0.77）", outLin, outSlow))
    local out3 = run(FIT, 66)
    checkTrue(out3 < 0.75, string.format("(3) F350 擬合 plant 66 km/h 從右弧前起跑：出彎外偏 %.2fm < 0.75（修前 0.83）", out3))
end

scenario("1008：出弧殘餘轉角遇反向轉角——車前反向折角或車已反向轉就收，同向角照補（正式服 0.23.0 ATAMustangClassic Z 字錯位）")
do
    -- 正式服 0.23.0 片段（ATAMustangClassic (10760.5,10050.5)，同一 Z 字錯位兩趟）：左弧出口 2m 後接 +90° fallback 折點（ff 0），
    -- 殘餘轉角只在 ff 反號時收，車右轉時 lag 的 yaw 項反而變大，sff 頂在 −0.80 推到停車，外漂 0.8–1.0m、13／11 km/h 碰外角。
    -- (1)–(7) 直接問 arcExitResidual（手作剖面：段 2 是出口段 s 10–20、朝 0；之後的段朝 h3；出口後 2m、車頭落後 0.1 rad、
    --   ph nil 不更新 yaw 低通）。(8) 閉環重播該案：路線＝route cutover src、路寬照 srcW、lookScale 1.33，車速照片段 rs→spd，
    --   plant 同「1006：出弧殘餘轉角」0008 擬合（門檻型 G、τ 0.1），重建出的剖面與片段同構（fallback 折點 s 204.57＝片段 kxs）。
    -- 違規證明：只留 ff 反號收法（舊制）＝(2)(5)(6)(8) 紅（閉環外漂 1.58、反向前饋 0.80）；同向角也算＝(3) 紅；不限距離＝(4) 紅。
    local function prof(segH, s)
        return { n = #s, s = s, segH = segH }
    end
    local function res(p, opts)
        opts = opts or {}
        local st = { exitEndS = 10, exitH = 0, exitTurn = 1, yawRateF = opts.w or 0, yawGain = 0.6 }
        local add = F.arcExitResidual(st, -0.1, nil, 0.01, 12, opts.ff or 0, p, 2)
        return add, st.exitEndS, st.exitCut
    end
    local S = { 0, 10, 20, 30, 40, 50 }
    local add, keep, cut = res(prof({ 0, 0, 0, 0, 0 }, S))
    checkTrue(add > 0.5 and keep == 10 and cut == nil,
        string.format("(1) 前方直路：照補 %.2f（出口還在）", add))
    add, keep, cut = res(prof({ 0, 0, -math.pi / 2, -math.pi / 2, -math.pi / 2 }, S))
    checkTrue(add == 0 and keep == nil and cut == "kink",
        string.format("(2) 車前 8m 反向 90° 折點：收掉 %.2f、exitCut=%s", add, tostring(cut)))
    add, keep, cut = res(prof({ 0, 0, math.pi / 2, math.pi / 2, math.pi / 2 }, S))
    checkTrue(add > 0.5 and keep == 10 and cut == nil,
        string.format("(3) 車前 8m 同向 90° 折點：照補 %.2f（同向角不受影響）", add))
    add, keep, cut = res(prof({ 0, 0, 0, -math.pi / 2, -math.pi / 2 }, S))
    checkTrue(add > 0.5 and keep == 10,
        string.format("(4) 反向折點在車前 18m（> exitRevM）：照補 %.2f", add))
    add, keep, cut = res(prof({ 0, 0, -0.04, -0.08, -0.12 }, { 0, 10, 13, 16, 19, 22 }))
    checkTrue(add == 0 and cut == "kink",
        string.format("(5) 反向弧 chord 累計 0.12 rad（每個 0.04）：收掉 %.2f、exitCut=%s", add, tostring(cut)))
    add, keep, cut = res(prof({ 0, 0, 0, 0, 0 }, S), { w = -0.3 })
    checkTrue(add == 0 and cut == "yaw",
        string.format("(6) 車已往反向轉（yaw −0.3 rad/s）：收掉 %.2f、exitCut=%s", add, tostring(cut)))
    add, keep, cut = res(prof({ 0, 0, -0.05, -0.05, -0.05 }, S))
    checkTrue(add > 0.5 and cut == nil, string.format("(7) 反向 0.05 rad 小折（< exitRevRad）：照補 %.2f", add))
    -- (8) 閉環重播
    local D = MDADDynamics
    local VP = { valid = true, geometryValid = true, halfW = 0.81, halfL = 2.06, rMin = 2.73, wheelbase = 2.395,
        delta0Safe = 0.72, deltaVSafe = 0.24, maxSpeed = 120 }
    local route = { pts = { 10592, 10089.1005859375, 10592, 10097, 10641, 10097, 10641, 10068.5, 10749.017116989673,
        10070.282005941435, 10756, 10056.5, 10756, 10053, 10773.5, 10053, 10800, 10053, 10838, 10053 },
        segWidth = { 14, 6, 6, 5, 8, 8, 4, 4, 4 }, segSurface = { "paved", "paved", "paved", "paved", "paved", "paved",
            "paved", "paved", "paved" } }
    local SPD = { 176, 42.8, 180, 33.4, 186, 33.9, 196, 35.1, 198, 29.9, 200, 26.9, 202, 18.6, 203, 15.6, 207, 13, 230, 25 }
    local function spdAt(s)
        if s <= SPD[1] then return SPD[2] end
        for i = 3, #SPD - 1, 2 do
            if s <= SPD[i] then return SPD[i - 1] + (SPD[i + 1] - SPD[i - 1]) * (s - SPD[i - 2]) / (SPD[i] - SPD[i - 2]) end
        end
        return SPD[#SPD]
    end
    local pl = { g1 = 0.3, g2 = 1.2, tau = 0.1, yg = 0.54 }
    local p = F.begin(route, VP.maxSpeed, 4, VP)
    while not p.ready do F.stepBuild(p, 4096) end
    p.lookScale = 1.33
    local kinkS = nil
    for i = 2, p.n - 1 do
        if p.s[i] > 200 and p.s[i] < 210 and p.segKind[i] ~= D.SEG_ARC and p.segH[i] - p.segH[i - 1] > 1.5 then kinkS = p.s[i] end
    end
    local st = F.newState()
    F.setLaneBias(st, 0.69)
    F.setRuntimeLimits(st, 3, 6, 7, 1.2)
    st.yawGain, st.yawGainFb, st.fbSteerF, st.fbYawF = pl.yg, pl.yg, 0.5, pl.yg * 0.5
    local dt, LR = 1 / 100, 0.75
    local s0, i0 = 160, 1
    while p.s[i0 + 1] <= s0 do i0 = i0 + 1 end
    local h, w = p.segH[i0], 0
    local f0 = (s0 - p.s[i0]) / (p.s[i0 + 1] - p.s[i0])
    local l0 = F.laneBiasAt(p, 0.69, i0, s0)
    local q = { x = p.x[i0] + (p.x[i0 + 1] - p.x[i0]) * f0 - math.sin(h) * l0 - math.cos(h) * LR,
        y = p.y[i0] + (p.y[i0 + 1] - p.y[i0]) * f0 + math.cos(h) * l0 - math.sin(h) * LR }
    local prevLat, out, opp, cuts = nil, 0, 0, nil
    for _ = 1, 4000 do
        local v = spdAt(st.projS or s0)
        local steer, _, rem, reached, _, _, latSigned = F.control(p, st, q.x + math.cos(h) * LR,
            q.y + math.sin(h) * LR, h, v, dt)
        local sNow = p.length - rem
        local latDev = latSigned - F.laneBiasAt(p, 0.69, st.idx, sNow)
        local dLat = prevLat and (latDev - prevLat) / dt or nil
        if dLat and (dLat > 5 or dLat < -5) then dLat = nil end
        prevLat = latDev
        local xg, xm = D.crossTrackGains(false, false, st.curveHardActive, false, false, latDev, st)
        local u = steer - D.crossTrackSteer(latDev, v, dLat, xg, xm)
        local k = math.max(1, math.min(3, 0.5 / (st.yawGainFb or st.yawGain)))
        local fb = u - (st.ffSteer or 0)
        u = (st.ffSteer or 0) + math.max(-math.max(1.5, math.abs(fb)), math.min(math.max(1.5, math.abs(fb)), k * fb))
        if u > 5 then u = 5 elseif u < -5 then u = -5 end
        if u < 0.02 and u > -0.02 then u = 0 end
        st.appliedSteer, st.escLimited = u, false
        local au = math.abs(u)
        local wT = (pl.g1 * math.min(au, 0.3) + pl.g2 * math.max(0, au - 0.3)) * (u < 0 and -1 or 1)
        local wMax = v / KMH / VP.rMin
        if wT > wMax then wT = wMax elseif wT < -wMax then wT = -wMax end
        w = w + (wT - w) * (dt / pl.tau)
        h = h + w * dt
        q.x, q.y = q.x + math.cos(h) * v / KMH * dt, q.y + math.sin(h) * v / KMH * dt
        -- 折點右轉（segH 增）：外側＝−l
        if kinkS and sNow > kinkS - 2 and sNow < kinkS + 10 then
            if -latDev > out then out = -latDev end
            local sf = st.ffSteer or 0
            if sf * w < 0 and math.abs(sf) > opp then opp = math.abs(sf) end
            cuts = cuts or st.exitCut
        end
        if reached or (kinkS and sNow > kinkS + 10) then break end
    end
    checkTrue(kinkS ~= nil and out < 0.9 and opp < 0.05 and cuts == "kink", string.format(
        "(8) Z 字錯位閉環重播：fallback 折點 %s 後外漂 %.2fm < 0.9、與 yaw 反向的前饋 %.2f < 0.05、exitCut=%s（舊制 1.58／0.80）",
        tostring(kinkS), out, opp, tostring(cuts)))
end

scenario("1004f：承諾線在弧上減速——cross-track 選 ×DODGE（D.crossTrackGains），欠轉前饋＋增益落後的外漂收得回（E2E f1004e dixie9050w）")
do
    -- E2E f1004e dixie9050w 改道線：巡航承諾的 pre-a 線在 R≈40 弧外側 0.2m，48→22 km/h 減速中外漂到 0.5m、前角擦到路邊物。
    -- Plant：yaw 一階追 G·u（τ 0.35，夾 v/rMin），G＝0.065·v（CarNormal 實測 55 km/h 0.98、23 km/h 0.45）；Driver 管線照實
    -- （cross-track 增益由 D.crossTrackGains 選、回授正規化、死區）。違規證明：承諾線在弧上不選 ×DODGE（只貼縫才選）＝紅
    -- （舊制 ×ARC 0.30）。
    local D = MDADDynamics
    local VPc = { valid = true, geometryValid = true, halfW = 0.81, rMin = 3.03, wheelbase = 2.66,
        delta0Safe = 0.72, deltaVSafe = 0.24, maxSpeed = 120, lookScale = 1.0 }
    local R, ang = 40, math.pi / 3
    local w = 2 * (R * (1 - math.cos(ang / 2)) + VPc.halfW + 0.6)
    local p = F.begin({ pts = { 0, 0, 120, 0, 120 + 150 * math.cos(ang), 150 * math.sin(ang) },
        segSurface = { "paved", "paved" }, segWidth = { w, w } }, 120, 4, VPc)
    while not p.ready do F.stepBuild(p, 4096) end
    local arcA, arcB
    for i = 1, p.n - 1 do if p.segKind[i] == D.SEG_ARC then arcA = arcA or p.s[i]; arcB = p.s[i + 1] end end
    checkTrue(arcA ~= nil, "R40 弧建出圓角")
    local st = F.newState()
    F.setLaneBias(st, -0.2)
    F.setRuntimeLimits(st, 3, 6, 7, 1.2)
    st.yawGain = 0.8
    local a = arcB + 40 -- pre-a 沿車的橫向（startLane）＝整個弧都在 pre-a
    local ox, oy = {}, {}
    local n, s0, why, s1 = F.buildOffsetLine(p, 60, a, a + 10, a + 14, a + 30, -0.2, -0.2, ox, oy, nil, nil, nil, -0.2)
    checkEq(why, "ok", "弧上 pre-a 承諾線建好")
    checkTrue(F.setOffset(st, a, a + 10, a + 14, a + 30, -0.2, ox, oy, n, s0, s1), "弧上 pre-a setOffset")
    st.trackTangent = true
    local car = { x = 60, y = -0.2, h = 0, w = 0 }
    local prev, out, inn, kmh, dt = nil, 0, 0, 48, 1 / 30
    for _ = 1, 30 * 40 do
        local steer, _, rem, _, _, _, latS, lineLat = F.control(p, st, car.x, car.y, car.h, kmh, dt)
        local sNow = p.length - rem
        if sNow > arcB + 25 then break end
        local latDev = latS - lineLat
        local dLat = prev and (latDev - prev) / dt or nil
        if dLat and (dLat > 5 or dLat < -5) then dLat = nil end
        prev = latDev
        local xg, xm = D.crossTrackGains(true, false, st.curveHardActive, st.kinkExitS ~= nil, false, latDev, st)
        local u = steer - D.crossTrackSteer(latDev, kmh, dLat, xg, xm)
        local g = st.yawGainFb or st.yawGain -- Drive.normalizeSteer
        local k = 0.5 / g
        if k < 1 then k = 1 elseif k > 3 then k = 3 end
        if k ~= 1 then
            local ff = st.ffSteer or 0
            local fb = u - ff
            local lim = math.abs(fb) > 1.5 and math.abs(fb) or 1.5
            local o = k * fb
            if o > lim then o = lim elseif o < -lim then o = -lim end
            u = ff + o
        end
        if u > F.STEER_MAX then u = F.STEER_MAX elseif u < -F.STEER_MAX then u = -F.STEER_MAX end
        if u < 0.02 and u > -0.02 then u = 0 end
        st.appliedSteer = u
        local v = kmh / KMH
        local wT = math.max(0.12, 0.065 * v) * u
        if wT > v / VPc.rMin then wT = v / VPc.rMin elseif wT < -v / VPc.rMin then wT = -v / VPc.rMin end
        car.w = car.w + (wT - car.w) * (dt / 0.35)
        car.h = car.h + car.w * dt
        car.x = car.x + math.cos(car.h) * v * dt
        car.y = car.y + math.sin(car.h) * v * dt
        if sNow >= arcA - 5 and kmh > 22 then kmh = math.max(22, kmh - 2.3 * KMH * dt) end
        if sNow >= arcA and sNow <= arcB and -latDev > out then out = -latDev end -- 右轉外側＝−
        if sNow >= arcA and sNow <= arcB + 10 and latDev > inn then inn = latDev end
    end
    checkTrue(out < 0.27, string.format("弧外側承諾線 48→22 km/h：外漂 %.2fm < 0.27（×ARC 時 0.30）", out))
    checkTrue(inn < 0.15, string.format("同一段不換成切內：切內 %.2fm < 0.15", inn))
end

-- =====================================================================
scenario("1005i：預計剩餘時間的計畫秒數——巡航＋起步加速、上限、起步車速、長段、彎道、段內、重建換 epoch")
do
    -- 1000m 東向直線、v[i]＝120 km/h 直給，ETA 上限另給（Driver 的檔位／沙盒／車輛極速取小）。名義加速度 2.5 m/s²。
    -- 違規證明：拿掉 cap 夾限＝(上限) 紅；v0 不採用＝(起步車速) 紅；不做前向加速＝(巡航) 下界紅；
    -- 段時間改回兩端平均速度＝(長段) 紅（E2E 1005i：Dixie 直路長段多估 7–8 秒）；段內改線性內插＝(段內) 紅；
    -- stepBuild 不加 epoch＝(epoch) 紅。
    local p = buildRoute(straight(101, 10), 120)
    local function plan(prof, capKmh, v0Kmh)
        local out = { t = {}, s = {} }
        local total = F.planTimes(prof, capKmh / KMH, v0Kmh / KMH, out)
        return total, F.planTimeAt(out, prof.length - F.ARRIVE_M), out
    end
    -- 到站點（終點前 ARRIVE_M）的計畫秒數＝巡航 L/v＋從靜止加速多花的 v/(2a)＋終點收油的一點點
    local _, t72, out = plan(p, 72, 0)
    local arriveL = p.length - F.ARRIVE_M
    checkTrue(t72 >= arriveL / 20 + 20 / 5 - 0.01 and t72 <= arriveL / 20 + 20 / 5 + 1.5,
        string.format("(巡航) 72 km/h 從靜止：%.2f 秒＝%.2f 巡航＋4.00 起步＋收油 <1.5", t72, arriveL / 20))
    local _, t36 = plan(p, 36, 0)
    checkTrue(t36 >= arriveL / 10 + 10 / 5 - 0.01 and t36 <= arriveL / 10 + 10 / 5 + 1.5,
        string.format("(上限) 36 km/h：%.2f 秒（剖面 120 km/h 也照上限算）", t36))
    local _, t72run = plan(p, 72, 72)
    checkNear(t72 - t72run, 20 / 5, 0.05, "(起步車速) 已在上限速度就省掉起步的 v/(2a)")
    -- 同長度的 L 形（500m 東＋500m 北）：90° 彎前收油、彎後再加速，比直線慢
    local pts = straight(51, 10)
    for i = 1, 50 do pts[#pts + 1] = 500; pts[#pts + 1] = i * 10 end
    local pL = buildRoute(pts, 120)
    checkNear(pL.length, p.length, 1e-6, "L 形與直線同長")
    local _, tL = plan(pL, 72, 0)
    checkTrue(tL > t72 + 1, string.format("(彎道) L 形 %.2f 秒 > 直線 %.2f＋1", tL, t72))
    -- 表的形狀：t 從 0 單調不減、s 抄的是剖面弧長
    local mono, sameS = true, true
    for i = 1, p.n - 1 do
        if out.t[i + 1] < out.t[i] then mono = false end
        if out.s[i] ~= p.s[i] then sameS = false end
    end
    checkTrue(out.t[1] == 0 and mono and sameS and out.n == p.n, "表從 0 單調不減、弧長照抄剖面")
    -- (長段) 同一條 1000m 只有兩段各 500m（直路的段常長達上百公尺）：累計表與段內都照段內包絡算，與 10m 一段的版本差不到 0.5 秒
    local p2 = buildRoute({ 0, 0, 500, 0, 1000, 0 }, 120)
    local _, t72long, outLong = plan(p2, 72, 0)
    checkTrue(p2.n == 3 and math.abs(t72long - t72) < 0.5,
        string.format("(長段) 兩段各 500m %.2f 秒 ≈ 10m 一段 %.2f 秒", t72long, t72))
    -- (段內) 長段中間的巡航區：參考值自己算＝靜止以 2.5 加速到 20 m/s（8 秒、80m），之後等速
    local accT, accX = 20 / 2.5, 20 * 20 / 5
    checkNear(F.planTimeAt(outLong, 250), accT + (250 - accX) / 20, 1e-6, "(段內) 長段 250m 處＝加速段＋等速段")
    checkNear(F.planTimeAt(outLong, 40), math.sqrt(2 * 2.5 * 40) / 2.5, 1e-6, "(段內) 加速中 40m 處")
    -- (內插) 頂點上等於表值；給錯的段索引與不給都一樣；超出範圍夾在兩端
    checkEq(F.planTimeAt(out, p.s[30]), out.t[30], "(內插) 頂點上＝表值")
    local mid = (p.s[30] + p.s[31]) / 2
    checkNear(F.planTimeAt(out, mid), (out.t[30] + out.t[31]) / 2, 1e-9, "(內插) 巡航段中＝兩端平均")
    checkEq(F.planTimeAt(out, mid, 30), F.planTimeAt(out, mid), "(內插) 正確的段索引提示")
    checkEq(F.planTimeAt(out, mid, 7), F.planTimeAt(out, mid), "(內插) 錯的提示退回二分")
    checkEq(F.planTimeAt(out, -5), 0, "(內插) 起點之前夾在 0")
    checkEq(F.planTimeAt(out, p.length + 50), out.t[p.n], "(內插) 終點之後夾在總秒數")
    -- 沒建好的剖面、無效上限：不給估計、表不動
    local raw = F.begin(mkRoute(straight(10, 10)), MAXV)
    local keep = { t = { 7 }, s = { 7 } }
    checkNil(F.planTimes(raw, 20, 0, keep), "剖面沒建好不給計畫秒數")
    checkNil(F.planTimes(p, 0, 0, keep), "上限 0 不給計畫秒數")
    checkTrue(keep.t[1] == 7 and keep.n == nil, "失敗時表不動")
    -- (epoch) 每建完一次＋1：同一份 profile 重建（換檔、學到新的煞車）也換，Driver 據此重算計畫表
    local e0 = p.epoch
    checkTrue(type(e0) == "number" and e0 >= 1, "(epoch) 建完就有 epoch")
    F.invalidateDynamics(p)
    while not p.ready do F.stepBuild(p, 4096) end
    checkEq(p.epoch, (e0 or 0) + 1, "(epoch) 重建完 epoch＋1")
end

scenario("1008：拖車改寫弧標回 SEG_ARC——Follower 看得到曲率與前饋、閉環內切不劣於修前（正式服 0.23.0 拖車轉角接觸）")
do
    -- 正式服 0.23.0（rev 1006t）拖車行進接觸 12 件中 10 件是轉角內切 0.5–1.55m：Trailer.shape 把轉角改寫成 0.5m 一點的外拉
    -- 圓弧，遠超圓角 source 容量（filletReason=capacity），弧點照抄成 LINE＝curveKappa 恆 0、沒有弧段前饋與切線追蹤，純追跡
    -- 切弦；虛擬路寬又讓路寬證明永遠不過＝obb 帽 18（test_trailer ⑧）。路線＝片段 route cutover src 該轉角前後點，幾何＝
    -- header／tow attach：案例 A SemiTruckBox_mil＋M101A3（8m 直角 (8644.5,8562)）、案例 B 87chevySuburban＋拖車（8m 直角 (2099,6643)）。
    -- 閉環：真 Follower＋Driver 同式 cross-track／回授正規化／ESC／死區；plant＝yaw 一階 τ0.33 追 G(u)·u（線性 G＝片段 yg 中位；
    -- 凸：|u|≤0.3 斜率 yg/2、以上 1.5·yg），速度追剖面目標（舊制再套 obb 帽 18）。量撞點那個轉角弧前 10m 到弧後 15m 對改寫線的
    -- 內切／外偏。
    -- 違規證明：begin 不標 SEG_ARC＝(1)(2)(3) 紅；despike 不帶 segArcR＝(4) 紅、撤點不清屬性＝(4b) 紅。數字（內切 舊 LINE＋obb 18 → 新弧 18 km/h／彎速）
    -- 見斷言訊息；全路線離線重播（5 個正式服轉角）在 commit 本文。
    loadProduction("client/MDAD_Trailer.lua")
    local D, T = MDADDynamics, MDADTrailer
    local CASES = {
        { name = "案例 A SemiTruckBox_mil", yg = 0.476, hit = { 8643.2, 8555.4 },
            vp = { valid = true, geometryValid = true, halfW = 1.03, halfL = 4.12, rMin = 5.927, wheelbase = 5.198,
                delta0Safe = 0.72, deltaVSafe = 0.28, maxSpeed = 70 },
            tow = { L2 = 2.327, hitchToRear = 7.668 - 4.385, halfW = 0.98 },
            pts = { 8646.0, 8386.5, 8644.0, 8388.5, 8644.034, 8400.0, 8644.5, 8562.0, 8449.0, 8562.0, 8400.0, 8562.0 },
            w = { 8, 8, 8, 8, 8 } },
        { name = "案例 B 87chevySuburban", yg = 0.304, hit = { 2092.0, 6641.8 },
            vp = { valid = true, geometryValid = true, halfW = 0.89, halfL = 2.39, rMin = 3.238, wheelbase = 2.84,
                delta0Safe = 0.72, deltaVSafe = 0.24, maxSpeed = 80 },
            tow = { L2 = 3.357, hitchToRear = 8.032 - 2.542, halfW = 0.78 },
            pts = { 2100.0, 6473.0, 2099.466, 6490.992, 2099.132, 6600.0, 2099.0, 6643.0, 1975.0, 6643.0, 1975.0, 6700.0 },
            w = { 8, 8, 8, 8, 6 } },
    }
    local function profileOf(cs, arcs)
        local sw = {}
        for i = 1, #cs.w do sw[i] = "paved" end
        local route = { pts = cs.pts, segWidth = cs.w, segSurface = sw }
        local sh = F.despikeRoute(T.shape(F.despikeRoute(route),
            { L2 = cs.tow.L2, hitchToRear = cs.tow.hitchToRear, halfW = cs.tow.halfW }, cs.vp.halfW, cs.vp.halfL * 2))
        if not arcs then
            local copy = {}
            for k, v in pairs(sh) do copy[k] = v end
            copy.segArcR = nil
            sh = copy
        end
        local p = F.begin(sh, cs.vp.maxSpeed, 4, cs.vp, F.STYLES.comfort)
        for i = 1, p.n - 1 do p.segLat[i] = 4.2 end -- configureFollower：priors（已乘 LAT_SCALE，片段 pl 4.2）
        while not p.ready do F.stepBuild(p, 100000) end
        p.lookScale = 1.5
        return p, sh
    end
    -- 回 (內切, 外偏, 弧上看到的最大 curveKappa, 最大 |ffSteer|)
    local function run(p, a, b, pl, capKmh, turn)
        local s0, i0 = p.s[a] - 60, 1
        while p.s[i0 + 1] <= s0 do i0 = i0 + 1 end
        local f0 = (s0 - p.s[i0]) / (p.s[i0 + 1] - p.s[i0])
        local car = { x = p.x[i0] + (p.x[i0 + 1] - p.x[i0]) * f0, y = p.y[i0] + (p.y[i0 + 1] - p.y[i0]) * f0,
            h = p.segH[i0], w = 0 }
        local st = F.newState()
        F.setLaneBias(st, 0)
        F.setRuntimeLimits(st, 1.5, 3, 4.16, 1.2)
        st.yawGain, st.yawGainFb, st.fbSteerF, st.fbYawF = pl.yg, pl.yg, 0.5, pl.yg * 0.5
        local dt, v, prevLat = 1 / 40, 30 / 3.6, nil
        local inMax, outMax, kSeen, ffMax = 0, 0, 0, 0
        for _ = 1, 40 * 60 do
            local kmh = v * 3.6
            local steer, tgt, rem, reached, _, _, latDev = F.control(p, st, car.x, car.y, car.h, kmh, dt)
            local sNow = p.length - rem
            if capKmh and sNow > p.s[a] - 25 and sNow < p.s[b + 1] + 10 and tgt > capKmh then tgt = capKmh end
            local dLat = prevLat and (latDev - prevLat) / dt or nil
            if dLat and (dLat > 5 or dLat < -5) then dLat = nil end
            prevLat = latDev
            local xg, xm = D.crossTrackGains(false, false, st.curveHardActive, st.kinkExitS ~= nil, false, latDev, st)
            local u = steer - D.crossTrackSteer(latDev, kmh, dLat, xg, xm)
            local k = math.max(1, math.min(3, 0.5 / (st.yawGainFb or st.yawGain)))
            local fb = u - (st.ffSteer or 0)
            u = (st.ffSteer or 0) + math.max(-math.max(1.5, math.abs(fb)), math.min(math.max(1.5, math.abs(fb)), k * fb))
            if u > 5 then u = 5 elseif u < -5 then u = -5 end
            local esc = D.escScale(car.w, v, p.rMin, 4.16, st.kinkExitS ~= nil and st.kinkTurnR or nil)
            if esc < 1 and u * car.w > 0 then u = u * esc end
            if u < 0.02 and u > -0.02 then u = 0 end
            st.appliedSteer, st.escLimited = u, esc < 1
            local au = math.abs(u)
            local wT = (pl.g1 * math.min(au, 0.3) + pl.g2 * math.max(0, au - 0.3)) * (u < 0 and -1 or 1)
            local wMax = v / p.rMin
            if wT > wMax then wT = wMax elseif wT < -wMax then wT = -wMax end
            car.w = car.w + (wT - car.w) * (dt / 0.33)
            car.h = car.h + car.w * dt
            car.x, car.y = car.x + math.cos(car.h) * v * dt, car.y + math.sin(car.h) * v * dt
            -- 減速＝線上斷油 1.2＋剖面假設的輔助（Driver 前饋補足、掛車同減速度，Drive.towDecel）；1013g 前固定 3，
            -- 低於計畫（1.2＋3.5）照樣過，coastAssist 4.5 後量到的是 plant 跟不上剖面（彎速內切 0.49→0.58）。
            local dv = tgt / 3.6 - v
            local dec = 1.2 + F.STYLES.comfort.coastAssist
            if dv > 1.0 * dt then dv = 1.0 * dt elseif dv < -dec * dt then dv = -dec * dt end
            v = math.max(0.5, v + dv)
            if sNow > p.s[a] - 10 and sNow < p.s[b + 1] + 15 then
                if turn * latDev > inMax then inMax = turn * latDev end
                if -turn * latDev > outMax then outMax = -turn * latDev end
                if (st.curveKappa or 0) > kSeen then kSeen = st.curveKappa end
                if math.abs(st.ffSteer or 0) > ffMax then ffMax = math.abs(st.ffSteer or 0) end
            end
            if reached or sNow > p.s[b + 1] + 16 then break end
        end
        return inMax, outMax, kSeen, ffMax
    end
    for _, cs in ipairs(CASES) do
        local pOld = profileOf(cs, false)
        local p = profileOf(cs, true)
        -- 撞點那個轉角的改寫弧（towArcR 連續段）
        local a, best, kindOk = nil, 1e18, true
        for i = 1, p.n - 1 do
            if p.towArcR and p.towArcR[i] then
                if p.segKind[i] ~= D.SEG_ARC or p.filletRadius[i] ~= p.towArcR[i]
                        or p.laneRoomR[i] > 0.05 + 1e-9 or p.laneRoomL[i] > 0.05 + 1e-9 then kindOk = false end
                local d = (p.x[i] - cs.hit[1]) ^ 2 + (p.y[i] - cs.hit[2]) ^ 2
                if d < best then a, best = i, d end
            end
        end
        local b, arcR = a, a and p.towArcR[a]
        if a then
            while p.towArcR[a - 1] do a = a - 1 end
            while p.towArcR[b + 1] do b = b + 1 end
        end
        -- (1) 剖面：改寫弧標回 SEG_ARC、半徑＝規劃半徑；舊制（不帶 segArcR）同一段是 LINE。車道餘裕照改寫段自己的虛擬路寬
        --     （每側 0.05），不因成了弧就從鄰段原路寬借（違規證明：buildLaneRoom 拿掉 towArcR 例外＝紅）
        checkTrue(a ~= nil and b - a >= 10 and kindOk and pOld.segKind[a] == D.SEG_LINE,
            string.format("(1) %s：改寫弧 %s..%s 段標 SEG_ARC、R=%s（舊制 LINE）", cs.name, tostring(a), tostring(b), tostring(arcR)))
        if a then
            local dh = p.segH[b] - p.segH[a]
            if dh > math.pi then dh = dh - 2 * math.pi elseif dh < -math.pi then dh = dh + 2 * math.pi end
            local turn = dh > 0 and 1 or -1
            local yg = cs.yg
            for _, pl in ipairs({ { g1 = yg, g2 = yg, yg = yg }, { g1 = yg * 0.5, g2 = yg * 1.5, yg = yg } }) do
                local inOld = run(pOld, a, b, pl, 18, turn)
                local in18, _, k18, ff18 = run(p, a, b, pl, 18, turn)
                local inNew, outNew, kNew, ffNew = run(p, a, b, pl, nil, turn)
                -- (2) 弧上看得到曲率（curveKappa＝即時帽的 1/R）與弧段前饋
                checkTrue(k18 > 0.9 / arcR and kNew > 0.9 / arcR and ff18 > 0.1 and ffNew > 0.1, string.format(
                    "(2) %s G1 %.2f：弧上 curveKappa %.3f／%.3f（1/R %.3f）、前饋 %.2f／%.2f", cs.name, pl.g1, k18, kNew, 1 / arcR,
                    ff18, ffNew))
                -- (3) 同樣 18 km/h 內切減少；放開到彎速後內切仍不劣於修前（舊制 LINE＋obb 18）
                checkTrue(in18 < inOld - 0.1 and inNew <= inOld, string.format(
                    "(3) %s G1 %.2f：內切 舊 %.2f → 新 18 km/h %.2f／彎速 %.2f（外偏 %.2f）", cs.name, pl.g1, inOld, in18, inNew,
                    outNew))
            end
        end
    end
    -- (4) 改寫後再 despike（Drive.profileRouteOf 同序）：段被合併時 segArcR 跟著段走——合併段不是弧、其餘照抄、長度對齊。
    --     路線＝改寫轉角後面接一個 0.7m 微反折（地圖資料接點錯位），終點再一個。
    local cs = CASES[1]
    local spiky = { pts = { 8644.0, 8388.5, 8644.034, 8400.0, 8644.5, 8562.0, 8449.0, 8562.0, 8448.3, 8562.0, 8449.0, 8562.0,
        8400.0, 8562.0, 8400.7, 8562.0 }, segWidth = { 8, 8, 8, 8, 8, 8, 8 },
        segSurface = { "paved", "paved", "paved", "paved", "paved", "paved", "paved" } }
    local tw = { L2 = cs.tow.L2, hitchToRear = cs.tow.hitchToRear, halfW = cs.tow.halfW }
    local shaped = T.shape(spiky, tw, cs.vp.halfW, cs.vp.halfL * 2)
    local clean = F.despikeRoute(shaped)
    local arcBefore, arcAfter = 0, 0
    for i = 1, #shaped.segArcR do if shaped.segArcR[i] > 0 then arcBefore = arcBefore + 1 end end
    local aligned = type(clean.segArcR) == "table" and #clean.segArcR == #clean.segWidth
    if aligned then
        for i = 1, #clean.segArcR do
            if clean.segArcR[i] > 0 then
                arcAfter = arcAfter + 1
                if clean.segArcI[i] ~= 3 then aligned = false end -- 轉角索引跟著弧段走（原路線第 3 點）
                local dx, dy = clean.pts[i * 2 + 1] - clean.pts[i * 2 - 1], clean.pts[i * 2 + 2] - clean.pts[i * 2]
                if math.abs(math.sqrt(dx * dx + dy * dy) - 0.5) > 0.05 then aligned = false end
            end
        end
    end
    checkTrue(clean ~= shaped and (clean.despiked or 0) > 0 and aligned and arcAfter == arcBefore and arcBefore > 0,
        string.format("(4) 改寫後 despike 清掉 %s 點：segArcR 對齊（弧段 %d→%d、都是 0.5m 弦）", tostring(clean.despiked),
            arcBefore, arcAfter))
    -- (4b) 反折頂點緊接在弧段後：撤點合併出來的段（弧弦＋折返）不是弧
    local merged = F.despikeRoute({ pts = { 0, 0, 10, 0, 10.5, 0, 10.2, 0, 20, 0 }, segWidth = { 8, 8, 8, 8 },
        segSurface = { "paved", "paved", "paved", "paved" }, segArcR = { 0, 5, 0, 0 } })
    checkTrue(#merged.pts == 8 and #merged.segArcR == 3 and merged.segArcR[2] == 0,
        "(4b) 弧段後的微反折撤點：合併段 segArcR＝0（實得 " .. tostring(merged.segArcR and merged.segArcR[2]) .. "）")
    -- (4c) 反折在弧段前面：段號前移後，弧段的半徑與轉角索引照樣對到自己那一段
    merged = F.despikeRoute({ pts = { 0, 0, 10, 0, 10.5, 0, 10.2, 0, 20, 0, 20.5, 0.05 }, segWidth = { 8, 8, 8, 8, 8 },
        segSurface = { "paved", "paved", "paved", "paved", "paved" }, segArcR = { 0, 0, 0, 0, 7 }, segArcI = { 0, 0, 0, 0, 9 } })
    checkTrue(#merged.segArcI == #merged.segArcR and merged.segArcR[#merged.segArcR] == 7 and merged.segArcI[#merged.segArcI] == 9,
        "(4c) 反折在前：弧段的轉角索引跟著走（實得 " .. table.concat(merged.segArcI, ",") .. "）")
end

scenario("1012d：弧上往彎外偏——cross-track 依側向需求 v²κ 加權（只加往外），外漂減、切內與出彎不變（正式服 0.28 左彎外側車道 40–80 km/h 擦樹）")
do
    -- 正式服 0.28.x：ATAMustangClassic 79 km/h 過 R≈63 左彎（靠右＝外側車道）ld 0.58→1.11 碰路燈、GTR／M1031 同一棵樹 0.57–0.73。
    -- 前饋照設計欠轉，缺口 ∝ v²κ、1/v 的 cross-track 回正與車速無關＝穩態外漂 ∝ v²κ（MDADDynamics.arcOutwardScale）。
    -- Plant：yaw 一階 τ 追門檻型 G(u)、參考點在無側滑點前 LR；Driver 管線照實（D.crossTrackGains 帶 latDev、回授正規化、死區）。
    -- 違規證明：CROSS_TRACK_OUT_MAX＝1（不加權）或 Follower 記的轉向方向反號＝(1)(2) 紅。(3) 是不劣化檢查（加權不碰往內那一側）。
    local D = MDADDynamics
    local KMH_ = 3.6
    local VP = { valid = true, geometryValid = true, halfW = 0.81, halfL = 2.06, rMin = 2.75, wheelbase = 2.41,
        delta0Safe = 0.72, deltaVSafe = 0.24, maxSpeed = 120 }
    -- 直 120 → 左折 ang（圓角 R）→ 直 150；bias＞0＝右＝左彎外側
    local function run(R, angDeg, kmh, bias, pl)
        local ang = math.rad(angDeg)
        local w = math.max(8, 2 * (R * (1 - math.cos(ang / 2)) + VP.halfW + 0.45 + math.abs(bias)))
        local tl = R * math.tan(ang / 2)
        local x2, y2 = 120 + (10 + 2 * tl) * math.cos(-ang), (10 + 2 * tl) * math.sin(-ang)
        local p = F.begin({ pts = { 0, 0, 120, 0, x2, y2, x2 + 150 * math.cos(-ang), y2 + 150 * math.sin(-ang) },
            segWidth = { w, w, w }, segSurface = { "paved", "paved", "paved" } }, VP.maxSpeed, 4, VP)
        while not p.ready do F.stepBuild(p, 4096) end
        p.lookScale = 1.336
        local a0, a9
        for i = 1, p.n - 1 do
            if p.segKind[i] == D.SEG_ARC then a0 = a0 or p.s[i]; a9 = p.s[i + 1] end
        end
        local st = F.newState()
        F.setLaneBias(st, bias)
        F.setRuntimeLimits(st, 3, 6, 7, 1.2)
        st.yawGain, st.yawGainFb, st.fbSteerF, st.fbYawF = pl.yg, pl.yg, 0.5, pl.yg * 0.5
        st.yawGainHi, st.hiLearnT, st.hiSteerF, st.hiYawF = pl.ygh, 1, 0.5, pl.ygh * 0.5
        local dt, LR, v = 1 / 60, pl.lr or 0.6, kmh / KMH_
        local h, w0, prevLat = 0, 0, nil
        local q = { x = 40 - LR, y = F.laneBiasAt(p, bias, 1, 40) }
        local out, cut = 0, 0
        for _ = 1, 60 * 30 do
            local steer, _, rem, reached, _, _, latSigned = F.control(p, st, q.x + math.cos(h) * LR, q.y + math.sin(h) * LR,
                h, kmh, dt)
            local sNow = p.length - rem
            local latDev = latSigned - F.laneBiasAt(p, bias, st.idx, sNow)
            local dLat = prevLat and (latDev - prevLat) / dt or nil
            if dLat and (dLat > 5 or dLat < -5) then dLat = nil end
            prevLat = latDev
            local xg, xm = D.crossTrackGains(false, false, st.curveHardActive, false, false, latDev, st)
            local u = steer - D.crossTrackSteer(latDev, kmh, dLat, xg, xm)
            local k = math.max(1, math.min(3, 0.5 / (st.yawGainFb or st.yawGain)))
            local fb = u - (st.ffSteer or 0)
            u = (st.ffSteer or 0) + math.max(-math.max(1.5, math.abs(fb)), math.min(math.max(1.5, math.abs(fb)), k * fb))
            if u > 5 then u = 5 elseif u < -5 then u = -5 end
            if u < 0.02 and u > -0.02 then u = 0 end
            st.appliedSteer, st.escLimited = u, false
            local au = math.abs(u)
            local wT = (pl.g1 * math.min(au, 0.3) + pl.g2 * math.max(0, au - 0.3)) * (u < 0 and -1 or 1)
            local wMax = v / VP.rMin
            if wT > wMax then wT = wMax elseif wT < -wMax then wT = -wMax end
            w0 = w0 + (wT - w0) * (dt / pl.tau)
            h = h + w0 * dt
            q.x, q.y = q.x + math.cos(h) * v * dt, q.y + math.sin(h) * v * dt
            if sNow > a0 - 5 and sNow < a9 + 30 then
                if latDev > out then out = latDev end
                if -latDev > cut then cut = -latDev end
            end
            if reached or sNow > a9 + 30 then break end
        end
        return out, cut
    end
    local THR = { g1 = 0.3, g2 = 1.2, tau = 0.1, yg = 0.54, ygh = 0.63, lr = 0.75 } -- 0008 擬合（小 steer 轉不動）
    local UNDER = { g1 = 0.8, g2 = 0.8, tau = 0.3, yg = 1.0, ygh = 1.0 }             -- 增益高估＝前饋偏少
    local o1, c1 = run(63, 35, 80, 1.2, THR)
    checkTrue(o1 < 0.55 and c1 < 0.15, string.format("(1) 80 km/h 左彎外側車道、門檻 plant：彎上到出彎外漂 %.2f < 0.55（不加權 0.65）、切內 %.2f", o1, c1))
    local o2, c2 = run(30, 35, 50, 1.2, UNDER)
    checkTrue(o2 < 0.26 and c2 < 0.15, string.format("(2) 50 km/h R30 外側車道、前饋偏少：外漂 %.2f < 0.26（不加權 0.30）、切內 %.2f", o2, c2))
    -- (3) 內側車道（bias＜0）：往外的倍率不碰往內那一側，切內不增
    local _, c3 = run(26, 40, 45, -1.2, THR)
    checkTrue(c3 < 0.50, string.format("(3) 45 km/h R26 內側車道：切內 %.2f < 0.50（不加權 0.48）", c3))
    local rs = F.newState()
    rs.xtTurn = 1
    F.resetControl(rs)
    checkNil(rs.xtTurn, "(4) resetControl 清外漂加權的轉向方向（換線／脫困後不沿用舊弧）")
end

scenario("1013a pw：剖面綁速項——長直路 max、終點前 stop、反向 err、起步段原地轉門檻 start")
do
    -- 違規證明：coastEndI 判式反向＝(stop) 紅；姿態帽不標＝(err) 紅；起步段不分＝(start) 紅。
    local p = buildRoute(straight(41, 10), 70)
    local function why(s, h, extra)
        local st = F.newState()
        st.idx = 1
        F.setRuntimeLimits(st, 3, 6, 7, 2)
        for k, v in pairs(extra or {}) do st[k] = v end
        F.control(p, st, s, 0, h, 30, DT)
        return st.profileWhy
    end
    checkEq(why(25, 0), "max", "(max) 400m 直路段中：剖面＝車輛上限")
    checkEq(why(390, 0), "stop", "(stop) 終點前 10m：終點停車包絡")
    checkEq(why(25, math.pi), "err", "(err) 車頭反向：航向誤差減速")
    checkEq(why(25, math.pi, { rotEnter = 1.0, rotExit = 0.5 }), "start", "(start) 起步段門檻下的姿態帽另記 start")
end

scenario("1014c：弧出口後常駐車道 ramp 續追切線——不在出口那一幀換回長前視點，車道放回時不落後（campaign rc72／73 右彎出口外偏）")
do
    -- 弧半徑貼滿路面帶時彎內側常駐車道在弧上歸零、出口後 12m×dl 內放回（keep-right 1.3＝右彎內側）。舊制出口那一幀換回
    -- pure pursuit，長前視把 ramp 攤成弦、車頭轉得慢：campaign rc72／73 MP 出口後 60m |ld| ≥0.5 的 24 個出口 19 個是這型。
    -- Plant＝yaw 一階 τ 追門檻型 G(u)、參考點在無側滑點前 LR（側滑 plant）；Driver 管線照實（D.crossTrackGains 帶 latDev、
    -- 回授正規化、死區）。違規證明（temp/vp_1014c_lanehold.py）：laneRampHold 恆回 false＝(1)(2)(3) 紅；沒有上一幀車道切線也開續追＝
    -- (7) 與 26 km/h 放行出彎、0929a ① 紅；續追不算車道 l'' 前饋＝(2) 紅；拿掉小折角交回（rampHoldRad）＝0929a ① 紅；resetControl
    -- 不清閂＝(5) 紅。
    local D = MDADDynamics
    local VP = { valid = true, geometryValid = true, halfW = 0.85, halfL = 2.4, rMin = 3.5, wheelbase = 2.8,
        delta0Safe = 0.72, deltaVSafe = 0.24, maxSpeed = 120 }
    -- 直 120 → 折 angDeg（dir +1 右轉）→ 直 190；回 (出口後 60m |ld| p95, 最大外偏, 最大內偏, 出口後續追幀數, 續追結束弧長−出口)
    local function run(angDeg, dir, W, kmh, pl)
        local a = math.rad(angDeg) * dir
        local x2, y2 = 120 + 40 * math.cos(a), 40 * math.sin(a)
        local p = F.begin({ pts = { 0, 0, 120, 0, x2, y2, x2 + 150 * math.cos(a), y2 + 150 * math.sin(a) },
            segWidth = { W, W, W }, segSurface = { "paved", "paved", "paved" } }, VP.maxSpeed, 4, VP)
        while not p.ready do F.stepBuild(p, 4096) end
        p.lookScale = 1.4
        local a9
        for i = 1, p.n - 1 do if p.segKind[i] == D.SEG_ARC then a9 = p.s[i + 1] end end
        local st = F.newState()
        F.setLaneBias(st, 1.3)
        F.setRuntimeLimits(st, 3, 6, 7, 1.2)
        st.yawGain, st.yawGainFb, st.fbSteerF, st.fbYawF = pl.yg, pl.yg, 0.5, pl.yg * 0.5
        st.yawGainHi, st.hiLearnT, st.hiSteerF, st.hiYawF = pl.yg, 1, 0.5, pl.yg * 0.5
        local dt, LR, v = 1 / 60, pl.lr, kmh / KMH
        local h, w, prevLat = 0, 0, nil
        local q = { x = 40 - LR, y = F.laneBiasAt(p, 1.3, 1, 40) }
        local lds, out, inn, holdN, holdEnd, pre = {}, 0, 0, 0, nil, 0
        for _ = 1, 3600 do
            local steer, _, rem, reached, _, _, latSigned = F.control(p, st, q.x + math.cos(h) * LR, q.y + math.sin(h) * LR,
                h, kmh, dt)
            local sNow = p.length - rem
            local latDev = latSigned - F.laneBiasAt(p, 1.3, st.idx, sNow)
            local dLat = prevLat and (latDev - prevLat) / dt or nil
            if dLat and (dLat > 5 or dLat < -5) then dLat = nil end
            prevLat = latDev
            local xg, xm = D.crossTrackGains(false, false, st.curveHardActive, false, false, latDev, st)
            local u = steer - D.crossTrackSteer(latDev, kmh, dLat, xg, xm)
            local k = math.max(1, math.min(3, 0.5 / (st.yawGainFb or st.yawGain)))
            local fb = u - (st.ffSteer or 0)
            u = (st.ffSteer or 0) + math.max(-math.max(1.5, math.abs(fb)), math.min(math.max(1.5, math.abs(fb)), k * fb))
            if u > 5 then u = 5 elseif u < -5 then u = -5 end
            if u < 0.02 and u > -0.02 then u = 0 end
            st.appliedSteer, st.escLimited = u, false
            local au = math.abs(u)
            local wT = (pl.g1 * math.min(au, 0.3) + pl.g2 * math.max(0, au - 0.3)) * (u < 0 and -1 or 1)
            local wMax = v / VP.rMin
            if wT > wMax then wT = wMax elseif wT < -wMax then wT = -wMax end
            w = w + (wT - w) * (dt / pl.tau)
            h = h + w * dt
            q.x, q.y = q.x + math.cos(h) * v * dt, q.y + math.sin(h) * v * dt
            if sNow < a9 and st.laneHold == true then pre = pre + 1 end
            if sNow >= a9 and sNow <= a9 + 60 then
                lds[#lds + 1] = math.abs(latDev)
                local o = -dir * latDev -- 右轉彎外＝左＝−ld
                if o > out then out = o end
                if -o > inn then inn = -o end
                if st.laneHold == true then holdN = holdN + 1 elseif holdN > 0 and holdEnd == nil then holdEnd = sNow - a9 end
            end
            if reached or sNow > a9 + 60 then break end
        end
        table.sort(lds)
        return lds[math.max(1, math.floor(0.95 * #lds + 0.5))] or 0, out, inn, holdN, holdEnd, pre
    end
    local FAST = { g1 = 0.9, g2 = 0.9, tau = 0.1, yg = 0.9, lr = 0.6 }               -- yaw 快、近線性（GTR 類）
    local THR = { g1 = 0.3, g2 = 1.2, tau = 0.1, yg = 0.54, lr = 0.75 }              -- 0008 擬合（小 steer 轉不動）
    local _, o1, _, n1, e1 = run(45, 1, 8, 50, FAST)
    checkTrue(o1 < 0.45 and n1 > 0 and e1 ~= nil and e1 < 20, string.format(
        "(1) 右彎 45° 8m 路 50 km/h、快 plant：出口後外偏 %.2f < 0.45（舊制 0.52），續追 %d 幀、出口後 %s m 交回前視點",
        o1, n1, tostring(e1 and string.format("%.1f", e1))))
    local p2 = run(35, 1, 10, 65, THR)
    checkTrue(p2 < 0.4, string.format("(2) 右彎 35° 10m 路 65 km/h、門檻 plant：出口後 |ld| p95 %.2f < 0.4（舊制 0.50）", p2))
    -- (3) yaw 慢的車：續追不換成越過期望線往右（路緣側）甩
    local _, _, i3 = run(60, 1, 12, 55, { g1 = 0.15, g2 = 0.6, tau = 0.3, yg = 0.3, lr = 1.2 })
    local _, _, i4 = run(60, 1, 12, 55, { g1 = 0.6, g2 = 0.6, tau = 0.35, yg = 0.6, lr = 0.6 })
    checkTrue(i3 < 0.9 and i4 < 0.5, string.format(
        "(3) 右彎 60° 12m 路 55 km/h、重車／τ0.35：出口後越線往右 %.2f < 0.9、%.2f < 0.5（舊制 1.06／0.59）", i3, i4))
    -- (4) 左彎（外側車道、出口沒有 ramp）：不續追
    local _, _, _, n4 = run(45, -1, 8, 50, FAST)
    checkEq(n4, 0, "(4) 左彎外側車道出口沒有車道 ramp：不續追切線")
    -- (7) 只續不開：低速（前視 10m 短於進弧前 15m 的車道收窄）進右彎，弧還沒進前視窗前不得自己開始追車道切線
    local _, _, _, _, _, pre7 = run(45, 1, 8, 15, FAST)
    checkEq(pre7, 0, "(7) 15 km/h 進右彎：進弧前的車道收窄不開續追")
    local rs = F.newState()
    rs.laneTangent, rs.laneHold = true, true
    F.resetControl(rs)
    checkTrue(rs.laneTangent == false and rs.laneHold == false, "(5) resetControl 清續追的閂（換線／脫困後不沿用）")
end

scenario("1015c：彎緊貼終點的低煞車車——制動包絡抬到收油率、上限終點帳（車輛煞車×STOP_BRAKE_RATIO），建表與 control 同一本帳")
do
    -- 300m 直路接直角、彎後 40m 到終點，120 km/h。低煞車車：煞車＝斷油＝1.2，彎前收油率 1.2＋coastAssist 遠高於 1.2×1.5。
    -- 違規證明：raiseBrake 不夾（舊制直接抬到收油率）＝彎前 100m 仍以極速接近，越過 Driver 終點硬煞帳。
    local pts = { 0, 0, 100, 0, 200, 0, 300, 0, 300, 20, 300, 40 }
    local function build(weak)
        local p = F.begin(mkRoute(pts), 120, nil, nil, F.STYLES.brisk)
        if weak then
            for i = 1, p.n - 1 do
                p.segBrake[i], p.segCoast[i], p.segStopCoast[i], p.segStopBrake[i] = weak, weak, weak, weak
            end
            F.invalidateDynamics(p)
        end
        while not p.ready do F.stepBuild(p, 4096) end
        return p
    end
    local p = build(1.2)
    local ledger = 1.2 * F.STOP_BRAKE_RATIO
    checkTrue(1.2 + F.STYLES.brisk.coastAssist > ledger + 1, "前提：彎前收油率高過終點帳")
    local worst = -math.huge
    for i = 1, p.n do
        local over = p.v[i] - math.sqrt(2 * ledger * (p.length - p.s[i]))
        if over > worst then worst = over end
    end
    checkTrue(worst <= 1e-9, string.format("建表每一點 ≤ sqrt(2·煞車×1.5·距終點)（最差 %+.4f m/s）", worst))
    local x, y, h = pointAt(p, p.length - 70)
    local _, target = F.control(p, F.newState(), x, y, h, 20, 1 / 60)
    local bound = math.sqrt(2 * ledger * 70) * KMH
    checkTrue(target <= bound + 0.5,
        string.format("control 彎前（距終點 70m）目標 ≤ 終點帳（%.1f ≤ %.1f km/h）", target, bound))
    -- 一般煞車（預設 8.0×1.5＝12 高過收油率）：同一處仍由彎前收油包絡綁，L5 的晚收油不受影響
    local pN = build(nil)
    local k
    for i = 1, pN.n do if pN.s[i] <= pN.length - 70 then k = i end end
    checkNear(pN.v[k], pN.coastV[k], 1e-9, "一般煞車：彎前仍是收油包絡（制動包絡不先綁）")
end

scenario("1021b：Y 字岔路反折頂點（153°／149°）——車頭朝出臂時投影不退回入臂，車頭朝入臂照舊退（1018a 正式服 69mini：承諾線往楔形內側偏，退回入臂 err>135° 調頭四次交還）")
do
    -- 違規證明：拿掉 control 的「往回退過折點要車頭不朝出臂」，楔形內側案每個角度、每種車頭各紅 3 項＋倒車脫困後 1 項（共 14 項）；
    -- 拿掉「明確重新定位（needsProjection）不套」，讓位恢復反例每個角度紅 2 項（共 4 項，1021i）。
    -- 153° 走調頭遲滯、149° 走髮夾鉗制（HAIRPIN_MAX_RAD 兩側），退回入臂後前視都落到車後。
    local vp = { valid = true, geometryValid = true, halfW = 0.67, halfL = 1.46, rMin = 2.19, wheelbase = 1.92,
        delta0Safe = 0.72, deltaVSafe = 0.24, maxSpeed = 80 }
    local function wrap(a)
        while a > math.pi do a = a - 2 * math.pi end
        while a < -math.pi do a = a + 2 * math.pi end
        return a
    end
    for _, deg in ipairs({ 153, 149 }) do
        local th = math.rad(deg)
        local ux, uy = math.cos(-th), math.sin(-th) -- 出臂方向；入臂沿 +x 進頂點 (100,0)
        local route = { pts = { 0, 0, 100, 0, 100 + 100 * ux, 100 * uy },
            segSurface = { "paved", "paved" }, segWidth = { 6, 8 } }
        local p = F.begin(route, 80, 4, vp)
        while not p.ready do F.stepBuild(p, 4096) end
        local outI
        for i = 2, p.n - 1 do
            if outI == nil and math.abs(math.abs(wrap(p.segH[i] - p.segH[i - 1])) - th) < 1e-6 then outI = i end
        end
        checkTrue(outI ~= nil, deg .. "°：頂點保留成折點（入臂段 outI-1、出臂段 outI）")
        if outI then
            local tag = "（" .. deg .. "°）"
            -- 楔形內側：出臂上頂點後 11m、往入臂那側偏 d，使離入臂比離出臂近 0.6m（正式服 lat −2.61、離入臂 2.8 的同型）
            local a = 11
            local d = (a * math.sin(th) + 0.6) / (1 + math.cos(math.pi - th))
            local x, y = 100 + a * ux + d * uy, a * uy - d * ux
            checkTrue(math.abs(y) < d - 0.5, string.format("前提%s：離入臂 %.2f < 離出臂 %.2f", tag, math.abs(y), d))
            for _, h in ipairs({ -th, math.pi }) do
                local htag = tag .. string.format("車頭 %.0f°", math.deg(h))
                local st = F.newState()
                st.idx, st.needsProjection = outI, false
                local _, _, _, _, err = F.control(p, st, x, y, h, 10, DT)
                checkEq(st.idx, outI, "楔形內側、車頭朝出臂：投影留在出臂" .. htag)
                checkTrue(math.abs(err) < math.rad(100), string.format("前視在車前（|err| %.0f° < 100°）%s", math.deg(math.abs(err)), htag))
                checkFalse(st.rotating, "不進調頭" .. htag)
            end
            -- 反面：被推回入臂、車頭朝入臂（含斜 60°）照舊逐段退回入臂
            for _, h in ipairs({ 0, math.rad(60) }) do
                local st = F.newState()
                st.idx, st.needsProjection = outI, false
                F.control(p, st, 95, 0.3, h, 3, DT)
                checkEq(st.idx, outI - 1, string.format("車在入臂、車頭 %.0f°：退回入臂%s", math.deg(h), tag))
            end
            -- 同一份 state 跨過讓位（審查反例）：出臂上連續跟線 → 讓位中玩家把車開回入臂 (50,0)、車頭向西 → 恢復
            -- （Driver 讓位恢復＝resetControl＋needsProjection）。明確重新定位的那一幀不套防退臂：投影要回入臂、橫偏≈0，
            -- 不能被舊出臂游標鎖住（修前 idx 留出臂、橫偏約 22 m）。
            local function followOut(st)
                for k = 0, 5 do
                    local a = 15 + k * 0.3
                    F.control(p, st, 100 + a * ux, a * uy, -th, 10, DT)
                end
                checkEq(st.idx, outI, "前提：出臂上連續跟線，投影在出臂" .. tag)
            end
            local st = F.newState()
            followOut(st)
            F.resetControl(st)
            st.needsProjection = true
            local _, _, _, _, _, _, latY = F.control(p, st, 50, 0, math.pi, 0, DT)
            checkTrue(st.idx < outI, string.format("讓位恢復、車在入臂車頭向西：投影回入臂（idx %d < 出臂 %d）%s", st.idx, outI, tag))
            checkTrue(math.abs(latY) < 1, string.format("讓位恢復：橫偏 %.2f m（不是對出臂的假橫偏）%s", latY, tag))
            -- 倒車脫困成功（Driver 只 resetControl、不設 needsProjection）＝控制脈絡連續的同一趟：楔形內側照舊留在出臂
            local a = 11
            local d = (a * math.sin(th) + 0.6) / (1 + math.cos(math.pi - th))
            st = F.newState()
            followOut(st)
            F.resetControl(st)
            F.control(p, st, 100 + a * ux + d * uy, a * uy - d * ux, -th, 3, DT)
            checkEq(st.idx, outI, "倒車脫困後（只清控制歷史）楔形內側、車頭朝出臂：照舊留在出臂" .. tag)
        end
    end
end

-- =====================================================================
-- 1114k 追線落後前饋（MDADFollower.setComp／compAt／clearComp）：Driver 轉角改線持有時在 T 的圓角往彎外疊的側移。
-- 形狀＝[a, b] 內 l、弧前 ramp／弧後 tail 線性漸變；疊在常駐 laneBias 與繞行 offL 之上（offL 不吃掉它）；是「設定」：
-- resetControl 不清、clearComp 清。
-- =====================================================================
scenario("1114k 追線落後前饋：形狀、疊在 laneBias／offL 之上、resetControl 不清")
do
    local p = buildRoute(straight(21, 5), MAXV)
    local st = F.newState()
    checkFalse(F.setComp(st, 0.5, 50, 40, 2, 6), "setComp：b < a 拒收")
    checkTrue(F.setComp(st, 0.5, 40, 50, 2, 6), "setComp：合法")
    checkNear(F.compAt(st, 37), 0, 1e-12, "弧前 3 m（漸入外）＝0")
    checkNear(F.compAt(st, 39), 0.25, 1e-12, "弧前 1 m＝一半")
    checkNear(F.compAt(st, 45), 0.5, 1e-12, "弧內＝l")
    checkNear(F.compAt(st, 53), 0.25, 1e-12, "弧後 3 m（tail 6）＝一半")
    checkNear(F.compAt(st, 57), 0, 1e-12, "弧後 7 m＝0")
    F.resetControl(st)
    checkNear(F.compAt(st, 45), 0.5, 1e-12, "resetControl（脫困）不清前饋")
    F.clearComp(st)
    checkNear(F.compAt(st, 45), 0, 1e-12, "clearComp 清掉")
    -- 前視點整段都在前饋範圍內：前饋 0.5 ≡ 常駐 laneBias 0.5（直路、不夾）
    local a1, a2 = F.newState(), F.newState()
    F.setLaneBias(a1, 0.5)
    F.setComp(a2, 0.5, 0, 100, 2, 6)
    local s1 = F.control(p, a1, 30, 0, 0, 20, DT)
    local s2 = F.control(p, a2, 30, 0, 0, 20, DT)
    checkTrue(math.abs(s1) > 1e-3 and math.abs(s1 - s2) < 1e-9,
        string.format("前饋 0.5 ≡ 常駐 0.5 的前視點（steer %.4f／%.4f）", s1, s2))
    -- 繞行保持段 offL −1 上疊前饋 0.5 ≡ offL −0.5：繞行／停留不吃掉前饋
    local b1, b2 = F.newState(), F.newState()
    b1.offA, b1.offB, b1.offC, b1.offD, b1.offL = 5, 10, 90, 95, -1
    b2.offA, b2.offB, b2.offC, b2.offD, b2.offL = 5, 10, 90, 95, -0.5
    F.setComp(b1, 0.5, 0, 100, 2, 6)
    local t1 = F.control(p, b1, 30, -0.5, 0, 20, DT)
    local t2 = F.control(p, b2, 30, -0.5, 0, 20, DT)
    checkTrue(math.abs(t1 - t2) < 1e-9,
        string.format("繞行 offL −1＋前饋 0.5 ≡ offL −0.5（steer %.4f／%.4f）", t1, t2))
    -- exact line 的前視點平移（compShift）與切線追蹤的斜率（compTurn）
    local c1 = F.newState()
    F.setComp(c1, 0.5, 40, 50, 2, 6)
    local sx, sy = F.compShift(c1, 45, 0, 10, 0)
    local nx, ny = F.compShift(c1, 30, 0, 10, 0)
    checkTrue(math.abs(sx - 10) < 1e-12 and math.abs(sy - 0.5) < 1e-12 and nx == 10 and ny == 0,
        string.format("compShift：東行右法向（y 正）平移前饋、範圍外不動（%.3f,%.3f／%.3f,%.3f）", sx, sy, nx, ny))
    local tx1, ty1 = F.compTurn(c1, 38, 1, 0)
    local want = math.atan(0.375, 1.5)
    checkTrue(math.abs(math.atan(ty1, tx1) - want) < 1e-9,
        string.format("compTurn：漸入段 0→0.375（1.5 m）轉進 %.4f rad（實得 %.4f）", want, math.atan(ty1, tx1)))
    -- 弧上切線追蹤時確實轉進前饋斜率：同一車位，前饋漸入段蓋住預視點時 err 與沒前饋不同
    local wA = 2 * (12 * (1 - math.cos(math.pi / 4)) + 0.656 + 0.4)
    local pa = F.begin({ pts = { 0, -40, 0, 0, 40, 0 }, segSurface = { "paved", "paved" }, segWidth = { wA, wA } }, 120, 4,
        { valid = true, geometryValid = true, halfW = 0.656, rMin = 2.26, wheelbase = 1.985, delta0Safe = 0.72,
            deltaVSafe = 0.24, maxSpeed = 120 })
    while not pa.ready do F.stepBuild(pa, 4096) end
    local kArc = nil
    for k = 1, pa.n - 1 do
        if pa.segKind[k] == MDADDynamics.SEG_ARC then kArc = k break end
    end
    local e0, e1 = nil, nil
    if kArc then
        local d1, d2 = F.newState(), F.newState()
        F.setComp(d2, -0.6, pa.s[kArc] + 2.5, pa.s[kArc] + 6, 2, 6)
        _, _, _, _, e0 = F.control(pa, d1, pa.x[kArc], pa.y[kArc], pa.segH[kArc], 10, DT)
        _, _, _, _, e1 = F.control(pa, d2, pa.x[kArc], pa.y[kArc], pa.segH[kArc], 10, DT)
    end
    checkTrue(kArc ~= nil and type(e0) == "number" and type(e1) == "number" and math.abs(e1 - e0) > 1e-4,
        string.format("弧上切線追蹤轉進前饋斜率（err %s／%s）", tostring(e0), tostring(e1)))
end

-- =====================================================================
-- 1214 自訂路反折與 ≥150° 急折防護：不刪點取捷徑，從投影／前視／切線追蹤治本，
-- 同時保護真髮夾（KY79 不削草地溪）、合法 180° 回轉（靠右不死鎖、盡頭不超跑）與窄路髮夾。
-- =====================================================================
scenario("1214 自訂路反折防線單元契約：kinkRelease 守界、findArcInWindow 不跨急折、≥150° 鉗制與遲滯、adjustArm 對稱仲裁、kinkExitS 切線閘")
do
    -- 違規證明（temp/mdad1214/fold_dd36_vp/）：分別拔除 (a) kinkRelease 守界、(b) findArcInWindow 遇急折停止、
    -- (c) ≥150° 頂點鉗制／rotating 遲滯／單趟不跳雙折點、(d) adjustArm 對稱前跳與防退臂、(e) kinkExitS 切線閘，
    -- 對應斷言逐一轉紅。
    local D = MDADDynamics
    local CAR = { valid = true, geometryValid = true, halfW = 0.81, halfL = 2.37, rMin = 3.03, wheelbase = 2.66,
        delta0Safe = 0.72, deltaVSafe = 0.24, maxSpeed = 90, lookScale = math.sqrt(2.66 / 1.35) }
    local F350 = { valid = true, geometryValid = true, halfW = 0.95, halfL = 3.1, rMin = 4.32, wheelbase = 3.6,
        delta0Safe = 0.65, deltaVSafe = 0.20, maxSpeed = 80, lookScale = math.sqrt(3.6 / 1.35) }
    local VOLVO = { valid = true, geometryValid = true, halfW = 0.76, halfL = 2.23, rMin = 2.76, wheelbase = 2.42,
        delta0Safe = 0.72, deltaVSafe = 0.24, maxSpeed = 80, lookScale = math.sqrt(2.42 / 1.35) }
    local function wrap(a)
        while a > math.pi do a = a - 2 * math.pi end
        while a < -math.pi do a = a + 2 * math.pi end
        return a
    end
    local function mkCustom(coords, widths, custom)
        local pts, sw, ss, sc = {}, {}, {}, {}
        for i = 1, #coords do
            pts[#pts + 1] = coords[i][1]
            pts[#pts + 1] = coords[i][2]
            if i > 1 then
                sw[i - 1] = type(widths) == "table" and widths[i - 1] or widths
                ss[i - 1] = "paved"
                sc[i - 1] = custom == true
            end
        end
        return { pts = pts, segWidth = sw, segSurface = ss, segCustom = sc }
    end
    local function buildVp(route, vp)
        local p = assert(F.begin(F.despikeRoute(route), vp.maxSpeed, 4, vp))
        p.lookScale = vp.lookScale
        while not p.ready do F.stepBuild(p, 4096) end
        return p
    end

    -- (1) kinkRelease 守界：短臂 148.1°（Case 4 w=16 b=3）不炸 laneExtra=+21m；176° 反折（Case 3）不炸交接圓心
    local r4e = mkCustom({
        { 7121, 3505.5 }, { 7120.5, 3460.5 }, { 7119.5, 3449.5 },
        { 7116, 3448.5 }, { 7119.5, 3447.5 }, { 7180, 3447.5 },
    }, { 9, 9, 16, 16, 16 }, true)
    local p4e = buildVp(r4e, CAR)
    local st4 = F.newState()
    F.setLaneBias(st4, 3.0)
    st4.idx, st4.needsProjection = 3, false
    F.control(p4e, st4, 7118.0, 3449.0, p4e.segH[3], 12, DT)
    checkTrue(st4.sTarget - st4.projS < 10, string.format(
        "(1a) 短臂 148.1° w=16 b=3：sTarget 不爆衝（sT−sNow %.2f < 10；未守界為 +27m）", st4.sTarget - st4.projS))

    local r3 = mkCustom({
        { 7051.5, 3559.5 }, { 7042.5, 3574.5 }, { 7045, 3576.5 }, { 7044, 3583 },
        { 7045, 3571 }, { 7036.5, 3569 }, { 7036.5, 3565.5 },
    }, 10, true)
    local p3 = buildVp(r3, CAR)
    local st3 = F.newState()
    F.setLaneBias(st3, 2.5)
    st3.idx, st3.needsProjection = 3, false -- seg 3->4 是 +176° 反折
    F.control(p3, st3, 7043.0, 3581.0, p3.segH[4], 5, DT) -- 在頂點 (7044,3583) 2.2m 內、靠右入臂側、車頭已朝出臂
    checkEq(st3.idx, 4, "(1b) 176° 反折靠右調頭後：交接圓心不炸飛，投影順利交接到出臂 seg 4")

    -- (2) findArcInWindow：前視跨過非弧急折／反折時不偷開下游圓弧切線追蹤；過折點後正常進弧
    local st3a = F.newState()
    F.setLaneBias(st3a, 2.5)
    st3a.idx, st3a.needsProjection = 3, false
    local _, _, _, _, err3a = F.control(p3, st3a, 7044.8, 3578.0, p3.segH[3], 12, DT)
    checkNil(F.findArcInWindow(p3, 3, 6), "(2a) findArcInWindow 遇 176° 非弧反折即停，不摸下游 SEG_ARC")
    checkFalse(st3a.laneTangent, "(2b) 反折入臂未跨過反折點：不偷開 laneTangent")
    checkTrue(math.abs(err3a) < math.rad(45) and not st3a.rotating,
        string.format("(2c) 反折入臂航向誤差正常（|err| %.1f° < 45°、不誤進調頭）", math.deg(math.abs(err3a))))
    local firstArc3
    for i = 4, p3.n - 1 do if p3.segKind[i] == D.SEG_ARC then firstArc3 = i break end end
    checkEq(F.findArcInWindow(p3, 4, firstArc3), firstArc3,
        "(2d) 反面：已在出臂 seg 4、中間無急折時 findArcInWindow 照常找到下游圓弧")

    -- (3) ≥150° 頂點鉗制、rotating 放行遲滯、與單趟不跳過兩個 >90° 折點
    local rU = mkCustom({ { 0, 0 }, { 50, 0 }, { 0, 0.5 } }, 8, false)
    local pU = buildVp(rU, CAR)
    local stU = F.newState()
    stU.idx, stU.needsProjection = 1, false
    F.setRuntimeLimits(stU, 2.5, 6.0, 6.0, 2.5)
    local _, tgtU6, _, _, errU6 = F.control(pU, stU, 44, 0, 0, 12, DT) -- 距頂點 6m（> foldReleaseDist 3.03m）
    checkTrue(stU.kinkHeld ~= nil and math.abs(stU.kinkHeld - pU.s[2]) < 1e-6 and stU.sTarget <= pU.s[2] + 1e-6,
        string.format("(3a) 180° 頂點前 6m：鉗在頂點不提前跳到對向臂（sT=%.2f / sV=%.2f）", stU.sTarget, pU.s[2]))
    checkTrue(math.abs(errU6) < math.rad(10) and not stU.rotating,
        "(3b) 180° 頂點前 6m：直開向頂點、不提早切彎或誤進調頭")
    local stUfast = F.newState()
    stUfast.idx, stUfast.needsProjection = 1, false
    F.setRuntimeLimits(stUfast, 2.5, 6.0, 6.0, 2.5)
    local _, tgtU4 = F.control(pU, stUfast, 46, 0, 0, 30, DT) -- 距頂點 4.0m（距放行點 0.97m）
    checkTrue(tgtU4 < 22 and stUfast.profileWhy == "look", string.format(
        "(3c) arcLookaheadMs 同步在 ≥150° 放行點前壓速（%.1f < 22 km/h，why=%s；未壓為 ~30）",
        tgtU4, tostring(stUfast.profileWhy)))

    -- 放行遲滯：剛進 rotating 時微退 0.25m 不被折點重鉗
    local stH = F.newState()
    stH.idx, stH.needsProjection = 1, false
    local relU = F.foldReleaseDist(pU, stH) -- rotating=false -> 3.03m
    stH.rotating = true
    local relUrot = F.foldReleaseDist(pU, stH)
    checkTrue(relUrot > relU + 1.0, string.format("(3d) foldReleaseDist 在 rotating 時帶遲滯（%.2f -> %.2f）", relU, relUrot))
    F.control(pU, stH, 50 - relU - 0.25, 0, 0, 3, DT)
    checkNil(stH.kinkHeld, "(3e) 正在 rotating 微退 0.25m：不重鉗頂點（防邊界震盪 4x UTURN）")

    -- 單趟不跳過兩個 >90° 折點（Case 2：-166° 緊接 +113.8°）
    local r2 = mkCustom({
        { 10018.5, 4955 }, { 9964.5, 4956 }, { 9962.5, 4954 },
        { 9964, 4956.5 }, { 9960, 4957 }, { 9952.5, 4963 },
    }, 9, true)
    local p2v = buildVp(r2, VOLVO)
    local foldIdx2
    for i = 1, p2v.n - 2 do
        if math.abs(wrap(p2v.segH[i + 1] - p2v.segH[i])) > math.rad(150) then foldIdx2 = i break end
    end
    checkTrue(foldIdx2 ~= nil, "(3f) 前提：Case 2 Volvo 剖面保留 -166° 反折頂點")
    if foldIdx2 then
        local st2 = F.newState()
        F.setLaneBias(st2, 2.25)
        st2.idx, st2.needsProjection = foldIdx2, false
        local mx = (p2v.x[foldIdx2] + p2v.x[foldIdx2 + 1]) * 0.5
        local my = (p2v.y[foldIdx2] + p2v.y[foldIdx2 + 1]) * 0.5
        F.control(p2v, st2, mx, my, p2v.segH[foldIdx2], 12, DT)
        checkTrue(st2.kinkHeld ~= nil and math.abs(st2.kinkHeld - p2v.s[foldIdx2 + 2]) < 1e-6,
            string.format("(3g) Case 2 單趟不連跳兩急折：放行 -166° 後仍鉗在下一個 +113.8° 頂點（kh=%s）", tostring(st2.kinkHeld)))
    end

    -- (4) adjustArm 對稱前跳與防退臂（含安全邊界反面斷言）
    local stU1 = F.newState()
    F.setLaneBias(stU1, 2.0)
    stU1.idx, stU1.needsProjection = 1, false
    -- 車在頂點前 2m、靠右 +2m（離入臂 y=0 比離出臂 y=0.5 遠/近？反轉看 y=-1.5：離入臂 1.5 < 離出臂 2.0）
    F.control(pU, stU1, 48, -1.5, math.pi, 3, DT)
    checkEq(stU1.idx, 2, "(4a) 180° 靠側調頭（離入臂較近但車頭已朝出臂且在交接圓內）：主動交接到出臂")

    -- 反面 1：還在入臂（已有上幀行進歷史）、車頭仍朝入臂，即使在交接圓內且靠出臂側也不提前跳臂
    local stU2 = F.newState()
    F.setLaneBias(stU2, 2.0)
    stU2.idx, stU2.needsProjection = 1, false
    stU2.projS, stU2.projX, stU2.projY = 46.8, 46.8, 2.0
    F.control(pU, stU2, 47, 2.0, 0, 12, DT)
    checkEq(stU2.idx, 1, "(4b) 反面：入臂頂點前 3m 車頭仍朝入臂，不得提前跳到出臂")

    -- 反面 2：離頂點 20m（交接圓外），即使車頭朝出臂也不遠距跳臂
    local stU3 = F.newState()
    F.setLaneBias(stU3, 2.0)
    stU3.idx, stU3.needsProjection = 1, false
    stU3.projS, stU3.projX, stU3.projY = 30.1, 30.1, -1.5
    F.control(pU, stU3, 30, -1.5, math.pi, 3, DT)
    checkEq(stU3.idx, 1, "(4c) 反面：交接圓外（距頂點 20m）即使反向也不遠距跳到出臂")

    -- 113.8° 髮夾對稱防乒乓（Case 2 Volvo seg foldIdx2+1 -> foldIdx2+2）
    if foldIdx2 then
        local stP = F.newState()
        F.setLaneBias(stP, 2.25)
        stP.idx, stP.needsProjection = foldIdx2 + 1, false
        F.control(p2v, stP, 9961.73, 4954.50, math.rad(138.1), 12, DT)
        checkEq(stP.idx, foldIdx2 + 2, "(4d) 113.8° 髮夾交接圓內已轉向出臂（離出臂 35°）：主動交接到出臂")
        F.control(p2v, stP, 9961.64, 4954.57, math.rad(140.5), 12, DT)
        checkEq(stP.idx, foldIdx2 + 2, "(4e) 對稱防退臂：次幀同位置穩留出臂，不與入臂打乒乓")
    end

    -- 反面 3：needsProjection=true（讓位恢復）不套對稱前跳，照舊定位真實車位段
    local stNP = F.newState()
    F.setLaneBias(stNP, 2.0)
    stNP.idx, stNP.needsProjection = 1, true
    F.control(pU, stNP, 48, -1.5, math.pi, 0, DT)
    checkEq(stNP.idx, 1, "(4f) 反面：needsProjection 明確重定位不套前跳交接")

    -- (5) kinkExitS ~= nil 期間不開非 ov 的 laneTangent（防大外甩被下游圓弧切線帶飛）
    local p3f = buildVp(r3, F350)
    local stKE = F.newState()
    F.setLaneBias(stKE, 2.5)
    stKE.idx, stKE.needsProjection = 4, false
    stKE.kinkExitS = p3f.s[4] -- 仍在 176° 折點收正期
    F.control(p3f, stKE, 7050.8, 3579.2, math.rad(-80), 12, DT)
    checkFalse(stKE.laneTangent, "(5a) 急折點收正期（kinkExitS~=nil）大橫偏靠近下游圓弧：不開非 ov laneTangent")
    stKE.kinkExitS = nil
    F.control(p3f, stKE, 7050.8, 3579.2, math.rad(-80), 12, DT)
    checkTrue(stKE.laneTangent, "(5b) 反面：收正完成（kinkExitS==nil）後同位置正常開啓 laneTangent")
end

scenario("1214 四條匿名自訂路折返閉環回歸：不發 4x UTURN、不卡死、despikeRoute 不放寬取捷徑")
do
    local D = MDADDynamics
    local VOLVO = { valid = true, geometryValid = true, halfW = 0.76, halfL = 2.23, rMin = 2.76, wheelbase = 2.42,
        delta0Safe = 0.72, deltaVSafe = 0.24, maxSpeed = 80, lookScale = math.sqrt(2.42 / 1.35) }
    local CAR = { valid = true, geometryValid = true, halfW = 0.81, halfL = 2.37, rMin = 3.03, wheelbase = 2.66,
        delta0Safe = 0.72, deltaVSafe = 0.24, maxSpeed = 90, lookScale = math.sqrt(2.66 / 1.35) }
    local F350 = { valid = true, geometryValid = true, halfW = 0.95, halfL = 3.1, rMin = 4.32, wheelbase = 3.6,
        delta0Safe = 0.65, deltaVSafe = 0.20, maxSpeed = 80, lookScale = math.sqrt(3.6 / 1.35) }
    local function wrap(a)
        while a > math.pi do a = a - 2 * math.pi end
        while a < -math.pi do a = a + 2 * math.pi end
        return a
    end
    local function mkRoute(name, coords, widths)
        local pts, sw, ss, sc = {}, {}, {}, {}
        for i = 1, #coords do
            pts[#pts + 1] = coords[i][1]
            pts[#pts + 1] = coords[i][2]
            if i > 1 then
                sw[i - 1] = type(widths) == "table" and widths[i - 1] or widths
                ss[i - 1] = "paved"
                sc[i - 1] = true
            end
        end
        return { name = name, pts = pts, segWidth = sw, segSurface = ss, segCustom = sc }
    end
    local function minDistToRaw(x, y, pts)
        local best = math.huge
        for i = 1, #pts / 2 - 1 do
            local d2 = D.distanceToSegmentSq(x, y, pts[i * 2 - 1], pts[i * 2], pts[i * 2 + 1], pts[i * 2 + 2])
            if d2 < best then best = d2 end
        end
        return math.sqrt(best)
    end
    local function runLoop(route, vp, biasScale, rotMode)
        local p = assert(F.begin(F.despikeRoute(route), vp.maxSpeed, 4, vp))
        p.lookScale = vp.lookScale
        while not p.ready do F.stepBuild(p, 4096) end
        local st = F.newState()
        F.setRuntimeLimits(st, 2.5, 6.0, 6.0, 2.5)
        local x, y, h, v, dt = p.x[1], p.y[1], p.segH[1], 0, 1 / 30
        local uturns, wasRot, rotArmed, maxD = 0, false, false, 0
        for _ = 1, 5000 do
            local d = minDistToRaw(x, y, route.pts)
            if d > maxD then maxD = d end
            local b = biasScale > 0 and math.min(3.0, (p.segWidth[st.idx or 1] or 8) * 0.25 * biasScale) or 0
            F.setLaneBias(st, b)
            local steer, tgtKmh, _, reached, err, _, latS = F.control(p, st, x, y, h, v * KMH, dt)
            if reached then return "REACHED", uturns, maxD end
            if st.rotating and not wasRot then
                rotArmed = false
                uturns = uturns + 1
                if uturns >= 4 then return "4xUTURN", uturns, maxD end
            end
            wasRot = st.rotating
            if st.rotating then
                if rotMode == "block" then
                    local tgt = 3 / KMH
                    if v < tgt then v = math.min(tgt, v + 2 * dt) else v = math.max(tgt, v - 5 * dt) end
                    h = wrap(h + (err >= 0 and 1 or -1) * 0.2 * dt)
                elseif rotMode == "jiggle" then
                    if not rotArmed then
                        v = math.max(-0.5, v - 14 * dt)
                        if v <= -0.45 then rotArmed = true; v = 0 end
                    else
                        v = 0
                        h = wrap(h + (err >= 0 and 1 or -1) * 1.8 * dt)
                    end
                else
                    if not rotArmed and v * KMH <= 8 then rotArmed = true end
                    if not rotArmed or v * KMH > 5 then v = math.max(0, v - 12 * dt)
                    else v = math.max(0, v - 6 * dt); h = wrap(h + (err >= 0 and 1 or -1) * 1.8 * dt) end
                end
            else
                local tgt = tgtKmh / KMH
                if v < tgt then v = math.min(tgt, v + 2.5 * dt) else v = math.max(tgt, v - 8.5 * dt) end
                local latDev = latS - F.laneBiasAt(p, b, st.idx, st.projS)
                local xg, xm = D.crossTrackGains(false, false, st.curveHardActive, st.kinkExitS ~= nil, false, latDev, st)
                local ct = (v * KMH >= 3) and D.crossTrackSteer(latDev, v * KMH, nil, xg, xm) or 0
                local cmd = math.max(-5, math.min(5, steer - ct))
                local yaw = math.max(-v / vp.rMin, math.min(v / vp.rMin, cmd * 0.4 * math.min(1, (v * KMH) / 12)))
                h = wrap(h + yaw * dt)
            end
            x = x + math.cos(h) * v * dt
            y = y + math.sin(h) * v * dt
        end
        return "TIMEOUT", uturns, maxD
    end

    local c1 = mkRoute("Case1_W7", {
        { 9973.5, 3986.5 }, { 9967.5, 3994 }, { 9964.5, 3994.5 }, { 9964, 3990.5 },
        { 9963.5, 3992 }, { 9965.5, 3994.5 }, { 9958, 4004.5 }, { 9958, 4200 },
    }, 7)
    local c2 = mkRoute("Case2_W9", {
        { 10018.5, 4955 }, { 9964.5, 4956 }, { 9962.5, 4954 },
        { 9964, 4956.5 }, { 9960, 4957 }, { 9952.5, 4963 },
    }, 9)
    local c3 = mkRoute("Case3_W10", {
        { 7051.5, 3559.5 }, { 7042.5, 3574.5 }, { 7045, 3576.5 }, { 7044, 3583 },
        { 7045, 3571 }, { 7036.5, 3569 }, { 7036.5, 3565.5 },
    }, 10)
    local c4 = mkRoute("Case4_W9_16", {
        { 7121, 3505.5 }, { 7120.5, 3460.5 }, { 7119.5, 3449.5 },
        { 7116, 3448.5 }, { 7119.5, 3447.5 },
    }, { 9, 9, 16, 16 })
    local c4n = mkRoute("Case4_extN", {
        { 7121, 3505.5 }, { 7120.5, 3460.5 }, { 7119.5, 3449.5 },
        { 7116, 3448.5 }, { 7119.5, 3447.5 }, { 7119.5, 3400 },
    }, { 9, 9, 16, 16, 9 })

    -- 反面防捷徑：despikeRoute 不放寬（僅 Case 1 刪既有的 1.58m < SPIKE_M=2 殘點，其餘完整保留原折返頂點）
    checkEq(F.despikeRoute(c1).despiked, 1, "防捷徑：Case 1 只刪 <2m 單殘點，保留 2.69m/3.20m 163.1° 反折")
    checkNil(F.despikeRoute(c2).despiked, "防捷徑：Case 2 不刪 2.83m/2.92m 反折（保留給世界障礙驗證）")
    checkNil(F.despikeRoute(c3).despiked, "防捷徑：Case 3 不刪 6.58m/12.04m 反折（保留給世界障礙驗證）")
    checkNil(F.despikeRoute(c4).despiked, "防捷徑：Case 4 不刪 3.64m/3.64m 148.1° 折返（保留給世界障礙驗證）")

    for _, r in ipairs({ c1, c2, c3, c4, c4n }) do
        for _, tc in ipairs({
            { "Volvo b=1", VOLVO, 1, "spin" },
            { "Car b=0", CAR, 0, "spin" },
            { "Car b=1", CAR, 1, "spin" },
            { "Car jiggle", CAR, 1, "jiggle" },
            { "Car block", CAR, 1, "block" },
            { "F350 b=1", F350, 1, "spin" },
        }) do
            local res, u, maxD = runLoop(r, tc[2], tc[3], tc[4])
            checkTrue(res == "REACHED" and u < 4, string.format(
                "%s %s => %s（uturn=%d, maxRawDist=%.2fm）", r.name, tc[1], res, u, maxD))
        end
    end
end

scenario("1214 真髮夾 KY79、合法 180° 回轉與窄路髮夾保護：不削草地溪、不死鎖、不超跑死路盡頭")
do
    local D = MDADDynamics
    local VOLVO = { valid = true, geometryValid = true, halfW = 0.76, halfL = 2.23, rMin = 2.76, wheelbase = 2.42,
        delta0Safe = 0.72, deltaVSafe = 0.24, maxSpeed = 80, lookScale = math.sqrt(2.42 / 1.35) }
    local CAR = { valid = true, geometryValid = true, halfW = 0.81, halfL = 2.37, rMin = 3.03, wheelbase = 2.66,
        delta0Safe = 0.72, deltaVSafe = 0.24, maxSpeed = 90, lookScale = math.sqrt(2.66 / 1.35) }
    local F350 = { valid = true, geometryValid = true, halfW = 0.95, halfL = 3.1, rMin = 4.32, wheelbase = 3.6,
        delta0Safe = 0.65, deltaVSafe = 0.20, maxSpeed = 80, lookScale = math.sqrt(3.6 / 1.35) }
    local function wrap(a)
        while a > math.pi do a = a - 2 * math.pi end
        while a < -math.pi do a = a + 2 * math.pi end
        return a
    end
    local function mkRoute(coords, widths)
        local pts, sw, ss = {}, {}, {}
        for i = 1, #coords do
            pts[#pts + 1] = coords[i][1]
            pts[#pts + 1] = coords[i][2]
            if i > 1 then
                sw[i - 1] = type(widths) == "table" and widths[i - 1] or widths
                ss[i - 1] = "paved"
            end
        end
        return { pts = pts, segWidth = sw, segSurface = ss }
    end
    local function minDistToRaw(x, y, pts)
        local best = math.huge
        for i = 1, #pts / 2 - 1 do
            local d2 = D.distanceToSegmentSq(x, y, pts[i * 2 - 1], pts[i * 2], pts[i * 2 + 1], pts[i * 2 + 2])
            if d2 < best then best = d2 end
        end
        return math.sqrt(best)
    end
    local function runGuard(route, vp, biasScale, apexX, apexY)
        local p = assert(F.begin(F.despikeRoute(route), vp.maxSpeed, 4, vp))
        p.lookScale = vp.lookScale
        while not p.ready do F.stepBuild(p, 4096) end
        local st = F.newState()
        F.setRuntimeLimits(st, 2.5, 6.0, 6.0, 2.5)
        local x, y, h, v, dt = p.x[1], p.y[1], p.segH[1], 0, 1 / 30
        local uturns, wasRot, rotArmed, maxD, minApex, maxX = 0, false, false, 0, math.huge, -math.huge
        for _ = 1, 5000 do
            local d = minDistToRaw(x, y, route.pts)
            if d > maxD then maxD = d end
            if x > maxX then maxX = x end
            if apexX then
                local da = math.sqrt((x - apexX) ^ 2 + (y - apexY) ^ 2)
                if da < minApex then minApex = da end
            end
            local b = biasScale > 0 and math.min(3.0, (p.segWidth[st.idx or 1] or 8) * 0.25 * biasScale) or 0
            F.setLaneBias(st, b)
            local steer, tgtKmh, _, reached, err, _, latS = F.control(p, st, x, y, h, v * KMH, dt)
            if reached then return "REACHED", uturns, maxD, minApex, maxX end
            if st.rotating and not wasRot then
                rotArmed = false
                uturns = uturns + 1
                if uturns >= 4 then return "4xUTURN", uturns, maxD, minApex, maxX end
            end
            wasRot = st.rotating
            if st.rotating then
                if not rotArmed and v * KMH <= 8 then rotArmed = true end
                if not rotArmed or v * KMH > 5 then v = math.max(0, v - 12 * dt)
                else v = math.max(0, v - 6 * dt); h = wrap(h + (err >= 0 and 1 or -1) * 1.8 * dt) end
            else
                local tgt = tgtKmh / KMH
                if v < tgt then v = math.min(tgt, v + 2.5 * dt) else v = math.max(tgt, v - 8.5 * dt) end
                local latDev = latS - F.laneBiasAt(p, b, st.idx, st.projS)
                local xg, xm = D.crossTrackGains(false, false, st.curveHardActive, st.kinkExitS ~= nil, false, latDev, st)
                local ct = (v * KMH >= 3) and D.crossTrackSteer(latDev, v * KMH, nil, xg, xm) or 0
                local cmd = math.max(-5, math.min(5, steer - ct))
                local yaw = math.max(-v / vp.rMin, math.min(v / vp.rMin, cmd * 0.4 * math.min(1, (v * KMH) / 12)))
                h = wrap(h + yaw * dt)
            end
            x = x + math.cos(h) * v * dt
            y = y + math.sin(h) * v * dt
        end
        return "TIMEOUT", uturns, maxD, minApex, maxX
    end

    -- (1) 真髮夾 KY79（152.8°，寬 8→6）：保留頂點、正反兩向貼路不削過草地溪
    local kyFwd = mkRoute({
        { 6418.5, 14617 }, { 6418.5, 14610 }, { 6592.0122, 14608.0895 },
        { 6493, 14558.5 }, { 6334, 14400 },
    }, { 8, 8, 6, 6 })
    local kyRev = mkRoute({
        { 6334, 14400 }, { 6493, 14558.5 }, { 6592.0122, 14608.0895 },
        { 6418.5, 14610 }, { 6418.5, 14617 },
    }, { 6, 6, 8, 8 })
    checkNil(F.despikeRoute(kyFwd).despiked, "KY79 正向：despikeRoute 不刪頂點")
    checkNil(F.despikeRoute(kyRev).despiked, "KY79 反向：despikeRoute 不刪頂點")
    for _, spec in ipairs({ { "KY79_fwd", kyFwd }, { "KY79_rev", kyRev } }) do
        for _, tc in ipairs({ { "Volvo b=1", VOLVO, 1, 4.0 }, { "Car b=0", CAR, 0, 4.0 }, { "Car b=1", CAR, 1, 4.0 }, { "F350 b=1", F350, 1, 6.0 } }) do
            local res, u, maxD, minA = runGuard(spec[2], tc[2], tc[3], 6592.0122, 14608.0895)
            checkTrue(res == "REACHED" and u < 4 and maxD <= tc[4] and minA <= 4.5, string.format(
                "%s %s => %s（u=%d, maxRawDist=%.2f<=%.1f, minApex=%.2f<=4.5，不削草地溪）",
                spec[1], tc[1], res, u, maxD, tc[4], minA))
        end
    end

    -- (2) 合法 180° 死路回轉（寬 8m／寬 5m）：不刪點、靠右一次調頭抵達不死鎖、盡頭不超跑
    for _, w in ipairs({ 8, 5 }) do
        local rU = mkRoute({ { 0, 0 }, { 50, 0 }, { 0, 0.5 } }, w)
        checkNil(F.despikeRoute(rU).despiked, "合法 180° W=" .. w .. "：不刪點（雖弦在路寬內但屬合法折返）")
        for _, tc in ipairs({ { "Volvo b=1", VOLVO, 1 }, { "Car b=0", CAR, 0 }, { "Car b=1", CAR, 1 }, { "F350 b=1", F350, 1 } }) do
            local res, u, maxD, _, maxX = runGuard(rU, tc[2], tc[3], 50, 0)
            checkTrue(res == "REACHED" and u == 1 and maxX <= 50.5, string.format(
                "合法 180° W=%d %s => %s（u=%d, maxRawDist=%.2f, maxX=%.2f<=50.5 不超跑）",
                w, tc[1], res, u, maxD, maxX))
        end
    end

    -- (3) 窄路 4m 髮夾（160°／143°）：不刪點、貼路不切內衝出窄路
    local rN160 = mkRoute({ { 0, 0 }, { 50, 0 }, { 50 + 40 * math.cos(math.rad(160)), 40 * math.sin(math.rad(160)) } }, 4)
    local rN143 = mkRoute({ { 0, 0 }, { 50, 0 }, { 50 + 40 * math.cos(math.rad(143)), 40 * math.sin(math.rad(143)) } }, 4)
    checkNil(F.despikeRoute(rN160).despiked, "窄路 4m 160°：不刪頂點")
    checkNil(F.despikeRoute(rN143).despiked, "窄路 4m 143°：不刪頂點")
    for _, tc in ipairs({ { "Volvo b=1", VOLVO, 1 }, { "Car b=0", CAR, 0 }, { "Car b=1", CAR, 1 } }) do
        local res1, u1, d1, _, mx1 = runGuard(rN160, tc[2], tc[3], 50, 0)
        checkTrue(res1 == "REACHED" and u1 <= 1 and d1 <= 4.0 and mx1 <= 50.5, string.format(
            "窄路 4m 160° %s => %s（u=%d, maxRawDist=%.2f<=4.0, maxX=%.2f<=50.5）", tc[1], res1, u1, d1, mx1))
        local res2, u2, d2 = runGuard(rN143, tc[2], tc[3], 50, 0)
        checkTrue(res2 == "REACHED" and u2 <= 1 and d2 <= 3.0, string.format(
            "窄路 4m 143° %s => %s（u=%d, maxRawDist=%.2f<=3.0）", tc[1], res2, u2, d2))
    end
end

scenario("KY-79 長軸車：反折後才開始繞行，交接時轉向不可瞄回入臂")
do
    local p = F.begin({
        pts = {6420.60855,14609.97678, 6592.01221,14608.08950, 6493,14558.5, 6439.67857,14505.32230},
        segWidth = {6, 8, 8}, segSurface = {"unknown", "unknown", "unknown"},
    }, 80, 14, {valid = true, geometryValid = true, halfW = 0.90, halfL = 3.49, wheelbase = 4.19,
        rMin = 4.77733, delta0Safe = 0.72, deltaVSafe = 0.24, maxSpeed = 80}, "brisk")
    p.lookScale = 1.5
    while not p.ready do F.stepBuild(p, 64) end
    local x, y = {}, {}
    local a, b, c, d = 171.91404, 182.46385, 186.96385, 193.94388
    local n, s0, _, s1 = F.buildOffsetLine(p, 106.65928, a, b, c, d, 1.25, 2.45847, x, y, nil, nil, nil, 1.09605)
    local function approach()
        local st = F.newState()
        F.setLaneBias(st, 0.85348)
        assert(F.setOffset(st, a, b, c, d, 1.25, x, y, n, s0, s1))
        st.foldTangent, st.trackTangent, st.kinkFold, st.kinkExitS = true, true, true, p.s[2]
        st.idx, st.needsProjection = 1, false
        local _, _, _, _, err = F.control(p, st, 6589.062, 14609.766, -1.558, 4.90, DT)
        checkTrue(st.idx == 1 and err < -0.5, "(fold-in) 入臂已朝出臂左轉")
        return st
    end
    for _, at in ipairs({ {6588.98,14609.69,-1.587}, {6589.148,14608.828,-1.594}, {6589.10,14608.80,-1.590} }) do
        local st = approach()
        local _, _, _, _, err, _, _, lat = F.control(p, st, at[1], at[2], at[3], 3.71, DT)
        checkTrue(st.idx == 2 and err < -0.5 and lat and lat > 0.5,
            string.format("(fold-out) 交接後續左轉、期望線在出臂右側 (err=%.3f lat=%.2f)", err, lat or -99))
        local _, _, _, _, nextErr = F.control(p, st, 6589.508, 14608.641, -1.411, 10.01, DT)
        checkTrue(st.idx == 2 and nextErr < -0.5, "(fold-hold) 仍在出臂不反打")
        F.control(p, st, 6585, 14608.5, 0, -3, DT)
        checkEq(st.idx, 1, "(fold-back) 真倒車且車頭朝入臂仍可退回")
    end
end

closeScenario()
print()
print("情境 " .. scenarios .. " 個、斷言 " .. assertions .. " 項")
if failures > 0 then
    print(failures .. " 項失敗")
    os.exit(1)
end
print("全部通過")
