-- test_trailer.lua：MDAD_Trailer 純運動學契約（轉角外拉規劃、不可過判定、route 改寫、倒車回正方向）。
-- 幾何取 rSemiTruck W900＋SemiTrailerContainer（腳本×1.43，E2E 掛點對齊實測）。
local ROOT = "MOD/MinidoracatAutoDriveFor42/Contents/mods/MinidoracatAutoDriveFor42/42/media/lua/"
dofile(ROOT .. "shared/MDAD_Dynamics.lua") -- shape 的虛擬路寬下限讀 ROAD_EDGE_MARGIN；⑩ 用路寬證明
dofile(ROOT .. "shared/MDAD_Follower.lua") -- shape 讀 MDADFollower.ARRIVE_M（終點殘段不列不可過）
dofile(ROOT .. "client/MDAD_Trailer.lua")
local T = MDADTrailer

local fails, asserts = 0, 0
local function check(c, msg)
    asserts = asserts + 1
    if not c then fails = fails + 1; print("[FAIL] " .. msg) end
end

local G = { L2 = 9.5, rear = 12.0, hw = 1.27, front = 7.1, thw = 1.19 }

-- ① 12m 路直角轉 6m 路：要外拉才過，且外拉方向在轉彎外側。
local c = T.cornerOf(-60, 0, 0, 0, 0, 60, 12, 6)
local t0 = os.clock()
local plan = T.planCorner(c, G)
local ms = (os.clock() - t0) * 1000
check(plan ~= nil, "12m→6m 90° 有可行走法")
check(plan and plan.a > 0, "12m→6m 需要外拉（置中轉不過）: a=" .. tostring(plan and plan.a))
check(ms < 500, string.format("單一轉角規劃 <500ms（實測 %.0fms）", ms))
-- 轉向往 +y（右轉，y 向南）：內側是 +y，外拉＝往 -y
local tow = { L2 = G.L2, hitchToRear = G.rear, halfW = G.hw }
local route = { pts = { -60, 0, 0, 0, 0, 60 }, segWidth = { 12, 6 }, segSurface = { "paved", "paved" } }
local shaped = T.shape(route, tow, G.thw, G.front)
local minY = 0
for k = 2, #shaped.pts, 2 do if shaped.pts[k] < minY then minY = shaped.pts[k] end end
check(minY < -0.4, "外拉往轉彎外側（-y）: minY=" .. minY)
check(#shaped.towBlocked == 0, "可過轉角不列 blocked")
check(#shaped.segWidth == #shaped.pts / 2 - 1 and #shaped.segSurface == #shaped.segWidth,
    "route 改寫後段屬性數量對齊點數")
local okW = true
for i = 1, #shaped.segWidth do
    local w = shaped.segWidth[i]
    if type(w) ~= "number" or w < 1 or w > 64 then okW = false end
end
check(okW, "所有段寬落在 Follower 接受範圍 [1,64]")
check(T.shape(route, tow, G.thw, G.front) == shaped, "同一路線同一掛車回快取（Driver 以原 identity 比對）")
check(shaped.towSource == route, "改寫線記得原路線")

-- ② 4m 窄巷直角：不可過
local narrow = { pts = { -60, 0, 0, 0, 0, 60 }, segWidth = { 4, 4 }, segSurface = { "paved", "paved" } }
local ns = T.shape(narrow, tow, G.thw, G.front)
check(#ns.towBlocked == 2 and ns.towBlocked[1] == 0 and ns.towBlocked[2] == 0, "4m 巷直角列為不可過轉角")
local d = T.nearestBlocked(ns, 0, -20)
check(d and math.abs(d - 20) < 1e-6, "nearestBlocked 回世界距離")

-- ②b Fallas 143°（KY-60 17m→支路 7m，Workshop 回報翻車點）：外靠＋轉出偏移後可過
local fal = T.cornerOf(5150, 11129.5, 5244.6, 11176.8, 5230, 11147.5, 17, 7)
local fp = T.planCorner(fal, G)
check(fp ~= nil and fp.a > 0, "Fallas 143° 用外拉大彎可過: " .. tostring(fp and (fp.a .. "/" .. fp.b)))

-- ②c 改寫後的路線不得往回折（轉出偏移段畫過下一點＝Follower 判成原地調頭）
local falRoute = { pts = { 5150, 11129.5, 5244.6, 11176.8, 5230, 11147.5, 5217.5, 11122.5 },
    segWidth = { 17, 7, 7 }, segSurface = { "paved", "paved", "paved" } }
local fs = T.shape(falRoute, tow, G.thw, G.front)
local maxTurn = 0
for k = 3, #fs.pts - 3, 2 do
    local ax, ay = fs.pts[k] - fs.pts[k - 2], fs.pts[k + 1] - fs.pts[k - 1]
    local bx, by = fs.pts[k + 2] - fs.pts[k], fs.pts[k + 3] - fs.pts[k + 1]
    local turn = math.abs(math.atan2(ax * by - ay * bx, ax * bx + ay * by))
    if turn > maxTurn then maxTurn = turn end
end
check(#fs.towBlocked == 0 and maxTurn < math.pi / 2,
    string.format("Fallas 改寫線無折返（最大相鄰折角 %.0f°）", math.deg(maxTurn)))

-- ②d 相鄰轉角段很短（0.13.1 正式服 StepVan＋掛車 clip-31：90° 左轉接 13m 後 28° 彎）：前一個轉角的轉出點
-- 已畫進本段、下一個轉角的外靠點又從段中起算，舊版在 (10853,9976) 折返 176°＝Follower 判原地調頭交還。
-- 違規證明：拿掉 push 的 fold 撤點＝紅。
local shortPts = { 10857, 10055, 10857, 10016.5, 10857, 9976, 10844, 9976, 10831, 9969, 10825, 9963,
    10819, 9944, 10819, 9900 }
local shortRoute = { pts = shortPts, segWidth = { 4, 4, 8, 8, 8, 8, 8 },
    segSurface = { "paved", "paved", "paved", "paved", "paved", "paved", "paved" } }
local smallTow = { L2 = 3.2, hitchToRear = 4.2, halfW = 0.9 }
local ss2 = T.shape(shortRoute, smallTow, 1.1, 6)
local maxShort, atX, atY = 0, 0, 0
for k = 3, #ss2.pts - 3, 2 do
    local ax, ay = ss2.pts[k] - ss2.pts[k - 2], ss2.pts[k + 1] - ss2.pts[k - 1]
    local bx, by = ss2.pts[k + 2] - ss2.pts[k], ss2.pts[k + 3] - ss2.pts[k + 1]
    local turn = math.abs(math.atan2(ax * by - ay * bx, ax * bx + ay * by))
    if turn > maxShort then maxShort, atX, atY = turn, ss2.pts[k], ss2.pts[k + 1] end
end
check(maxShort <= math.pi / 2 + 1e-6, string.format("短段相鄰轉角改寫線無折返（最大相鄰折角 %.0f° 在 %.1f,%.1f）",
    math.deg(maxShort), atX, atY))
check(#ss2.segWidth == #ss2.pts / 2 - 1 and #ss2.segSurface == #ss2.segWidth, "撤點後段屬性數量仍對齊點數")

-- ③ 小折角不動
local gentle = { pts = { -60, 0, 0, 0, 60, 10 }, segWidth = { 8, 8 }, segSurface = { "paved", "paved" } }
local gs = T.shape(gentle, tow, G.thw, G.front)
check(#gs.pts == 6, "小於門檻的折角原樣保留")

-- ③b 可行的走法取最大半徑，不取最小的 R=4（GitHub #6：StepVan＋原版掛車連 28° 寬彎都排成 R=4 圓弧，剖面
--    sqrt(aLat·4) 壓到 12 km/h 地板；玩家路線離線剖面 27 個轉角全是 12.0）。另驗切點不超過臂長份額。
--    違規證明：planCorner 改回 R 由 4 往上取第一個可行＝紅；拿掉臂長份額判斷＝短段直角紅。
local GV = { L2 = 1.79, rear = 2.67, hw = 0.57, front = 4.24, thw = 0.81 } -- StepVan＋Base.Trailer（腳本×1.82）
local wide = T.planCorner(T.cornerOf(6737, 6700, 6737, 6663, 6754, 6630, 8, 8), GV)
check(wide and wide.R >= 20, "28° 寬彎 8m 路取大半徑: R=" .. tostring(wide and wide.R))
local right = T.planCorner(T.cornerOf(-60, 0, 0, 0, 0, 60, 8, 8), GV)
check(right and right.R > 4 and right.a == 0 and right.b == 0,
    "8m 路直角：不外拉、半徑大於 4: R=" .. tostring(right and right.R))
-- 圓弧切點不得超過相鄰段長一半（下一個轉角的圓弧從另一半開始，重疊＝撤點折線）
local shortC = T.cornerOf(-12, 0, 0, 0, 0, 12, 8, 8)
local sp = T.planCorner(shortC, GV)
check(sp and sp.sIn >= -0.5 * shortC.lenIn - 1e-6 and sp.sOut <= 0.5 * shortC.lenOut + 1e-6,
    "12m 短段直角：切點在段長一半內: sIn=" .. tostring(sp and sp.sIn) .. " sOut=" .. tostring(sp and sp.sOut))
-- ③c 20–25° 小彎也改寫（改寫線點數超過 Follower 圓角容量，留著的 ≥20° 頂點會被標 fallback 爬行 12 km/h），
--    但規劃不出來時照舊保留頂點、不列不可過（舊制 <25° 本來就照開，不得因此新增 TrailerCorner）。
--    違規證明：TURN_MIN_RAD 改回 25°＝第一項紅；拿掉 BLOCK_MIN_RAD 判斷＝第二項紅。
local k22 = { pts = { -60, 0, 0, 0, 60 * math.cos(math.rad(22)), 60 * math.sin(math.rad(22)) },
    segWidth = { 8, 8 }, segSurface = { "paved", "paved" } }
check(#T.shape(k22, tow, G.thw, G.front).pts > 6, "22° 小彎改寫成圓弧")
local k22n = { pts = k22.pts, segWidth = { 2, 2 }, segSurface = { "paved", "paved" } }
local s22n = T.shape(k22n, tow, G.thw, G.front)
check(#s22n.towBlocked == 0 and #s22n.pts == 6, "規劃不出來的 22° 小彎保留頂點、不列不可過")
-- ③d 連續小折點組成的彎（玩家路線 (6973.5,7540)→(7003,7569)，四個 18–25° 折點、臂長 13–16m）：前一個圓弧畫到
--    下一臂的 SEG_SHARE，下一個轉角不外靠的進入段若從臂長 0.9 處起算＝撤點把弧截成 40°+ 折點。
--    違規證明：shape 的 a＝0 進入段改回 0.9 臂長起留＝紅（42°）。
local curvePts = { 6950, 7529, 6973.5, 7540, 6986, 7546, 6997.5, 7557, 7003, 7569, 7003, 7585, 7003, 7650 }
local cs4 = T.shape({ pts = curvePts, segWidth = { 8, 8, 8, 8, 8, 8 },
    segSurface = { "paved", "paved", "paved", "paved", "paved", "paved" } },
    { L2 = GV.L2, hitchToRear = GV.rear, halfW = GV.hw }, GV.thw, GV.front)
local maxCurve = 0
for k = 3, #cs4.pts - 3, 2 do
    local ax, ay = cs4.pts[k] - cs4.pts[k - 2], cs4.pts[k + 1] - cs4.pts[k - 1]
    local bx, by = cs4.pts[k + 2] - cs4.pts[k], cs4.pts[k + 3] - cs4.pts[k + 1]
    local turn = math.abs(math.atan2(ax * by - ay * bx, ax * bx + ay * by))
    if turn > maxCurve then maxCurve = turn end
end
check(maxCurve < math.rad(20), string.format("連續小折點的改寫線無 ≥20° 折點（最大 %.1f°）", math.deg(maxCurve)))

-- ③e 大半徑不得讓掛車比最小可行半徑更切內（1006 E2E semi-corner：#6 取最大半徑後 Dixie 14m→8m 直角 R 6→12，
--    牽引車走大弧＝弧中點往彎內移，掛車車身出路 0.07→0.71m，撞上彎內角 0.8m 外的路邊物）。幾何取 E2E 實測
--    SemiTruck＋貨櫃（tow attach L2 7.99、trailLen 12.38、hitchZ −2.23、halfW 1.16；牽引車 halfW 0.95、halfL 3.41）。
--    違規證明：planCorner 拿掉「cut ≤ baseCut＋CUT_TOL」＝兩項紅。
local GS = { L2 = 7.994, rear = 12.377 - 2.233, hw = 1.16, front = 3.41 * 2, thw = 0.95 }
local function cutOf(cc, p)
    local ramp = (p.a > 0 or p.b ~= 0) and T.RAMP_MAX or T.RAMP_MIN
    local n, xs, ys = T._candidate(cc, p.a, p.b, p.R, ramp, p.approach, p.exitLen)
    local _, _, _, cut = T._simulate(cc, xs, ys, n, GS)
    return cut
end
local function baseOf(cc, p)
    for R = T.R_MIN, 60, 2 do
        local q = { a = p.a, b = p.b, R = R, approach = p.approach, exitLen = p.exitLen }
        local ramp = (p.a > 0 or p.b ~= 0) and T.RAMP_MAX or T.RAMP_MIN
        local n, xs, ys = T._candidate(cc, p.a, p.b, R, ramp, p.approach, p.exitLen)
        if n > 3 and T._simulate(cc, xs, ys, n, GS) then return q end
    end
end
for _, cc in ipairs({
    { "Dixie 14m→8m 直角", T.cornerOf(10592, 9600, 10592, 9627, 10642, 9627, 14, 8), 0.2 },
    { "Fallas 90° 接 72°（第二彎）", T.cornerOf(5244.6, 11176.8, 5249.5, 11167, 5230, 11147.5, 7, 7), nil },
}) do
    local p = T.planCorner(cc[2], GS)
    local cut, base = p and cutOf(cc[2], p), p and baseOf(cc[2], p)
    local baseCut = base and cutOf(cc[2], base)
    check(p and base and cut <= baseCut + T.CUT_TOL + 1e-9,
        string.format("%s：掛車出路不比最小可行半徑多（R=%s 出路 %.2f／R=%s 出路 %.2f）", cc[1],
            tostring(p and p.R), cut or -1, tostring(base and base.R), baseCut or -1))
    if cc[3] then
        check(cut and cut <= cc[3], string.format("%s：掛車出路 ≤%.1fm（實測 %.2f）", cc[1], cc[3], cut or -1))
    end
end

-- ③f Tesla Semi：轉角前 27 m 有共線預切點。只看短臂會漏掉可行的外靠，從中途截斷又會讓車橫跳。
local GT = { L2 = 10.062, rear = 15.119 - 2.531, hw = 1.074, front = 5.777, thw = 1.039 }
local tesla = T.cornerOf(10592, 9600, 10592, 9627, 10642, 9627, 14, 8)
local old = T.planCorner(tesla, GT)
check(old and old.a == 0 and old.b == 0, "只有 27 m 入臂：不硬塞放不下的漸入段，也不封路")
tesla.armIn = 9627 - 9480.954
local tp = T.planCorner(tesla, GT)
local valid, hitch, cut, nose
if tp then
    local n, xs, ys = T._candidate(tesla, tp.a, tp.b, tp.R, tp.ramp, tp.approach, tp.exitLen)
    local outside
    valid, hitch, outside, cut, nose = T._simulate(tesla, xs, ys, n, GT)
end
check(valid and old and tp.R == old.R and cut <= 0.05 and nose <= 0.1 and hitch <= math.rad(60),
    string.format("Tesla Semi 同半徑：掛車出路 %.3f m、車頭出路 %.3f m、折角 %.1f°", cut or -1, nose or -1, math.deg(hitch or 0)))
local tr = T.shape({ pts = { 10592, 9480.954, 10592, 9600, 10592, 9627, 10642, 9627, 10690, 9627 },
    segWidth = { 14, 14, 8, 8 }, segSurface = { "paved", "paved", "paved", "paved" } },
    { L2 = GT.L2, hitchToRear = GT.rear, halfW = GT.hw, trailLen = 15.119 }, GT.thw, GT.front)
local function maxBend(p)
    local m = 0
    for k = 3, #p - 3, 2 do
        local ax, ay = p[k] - p[k - 2], p[k + 1] - p[k - 1]
        local bx, by = p[k + 2] - p[k], p[k + 3] - p[k + 1]
        m = math.max(m, math.abs(math.atan2(ax * by - ay * bx, ax * bx + ay * by)))
    end
    return m
end
-- 110° 轉入 45 m 共用臂再右轉。第一彎的外偏還沒收回就接中線，會在直線中段折近 90°。
do
    local a = math.rad(110)
    local pair = T.shape({ pts = { -150 * math.sin(a), -150 * math.cos(a), 0, 0, 0, 45, 150, 45 },
        segWidth = { 6, 12, 10 }, segSurface = { "paved", "paved", "paved" } },
        { L2 = G.L2, hitchToRear = G.rear, halfW = G.hw }, G.thw, G.front)
    local bend = math.deg(maxBend(pair.pts))
    check(#pair.towBlocked == 0 and bend < 12,
        string.format("連續轉角：保留前彎完整轉出，不從外偏線硬接中線（最大折角 %.2f°）", bend))
end
local outer, tMax = false, maxBend(tr.pts)
for k = 1, #tr.pts, 2 do if tr.pts[k + 1] < 9622 and tr.pts[k] < 10591.5 then outer = true end end
-- 圓弧每點約 5°；外靠過渡被 shape 從中線截斷＝一步橫跳 1m（約 19°）
check(outer and #tr.towBlocked == 0 and tMax < math.rad(10),
    string.format("Tesla Semi E2E 路線：改寫線進彎前外靠、最大折角 <10°（%.1f°）、不列不可過", math.deg(tMax)))
local shortOut = T.cornerOf(10592, 9481, 10592, 9627, 10610, 9627, 14, 8)
local shortPlan = T.planCorner(shortOut, GT)
check(shortPlan and shortPlan.b == 0, "短出臂：不能在回中之前把外偏截斷")
-- 前一個轉角的弧尾也在這一段上；下一個轉角若從太早開始外靠，撤點會削掉弧尾。
for _, gap in ipairs({39, 40, 41, 42, 53, 60}) do
    local pair = T.shape({ pts = {10500, 9630 - gap, 10592, 9630 - gap, 10592, 9630, 10642, 9630, 10690, 9630},
        segWidth = {14, 14, 8, 8}, segSurface = {"paved", "paved", "paved", "paved"} },
        { L2 = GT.L2, hitchToRear = GT.rear, halfW = GT.hw, trailLen = 15.119 }, GT.thw, GT.front)
    local turn = maxBend(pair.pts)
    check(pair.towArcN == 2 and #pair.towBlocked == 0 and turn < math.rad(10),
        string.format("Tesla Semi 雙直角相距 %d m：保留兩段圓弧（最大相鄰折角 %.1f°）", gap, math.deg(turn)))
end

-- 後彎原本就得外靠，不能讓它的漸入截去前彎新增的漸出。
for _, dir in ipairs({ -1, 1 }) do
    local x = dir * 66.7
    local pair = T.shape({ pts = { 0, -146, 0, -27, 0, 0, x, 0, x, 98 },
        segWidth = { 14, 14, 8, 7 }, segSurface = { "paved", "paved", "paved", "paved" } },
        { L2 = 7.997, hitchToRear = 10.147, halfW = 1.16, trailLen = 12.38 }, 0.95, 5.643)
    local turn = math.deg(maxBend(pair.pts))
    check(pair.towArcN == 2 and #pair.towBlocked == 0 and turn < 10,
        string.format("貨櫃連續轉窄：兩彎完整、銜接不突折（方向 %d，%.1f°）", dir, turn))
end

-- 整條改寫線左右鏡像：縮窄兩側 0.75 m 再掃，不只檢查原路面內／外。
for _, g in ipairs({
    { L2 = 7.997, rear = 10.147, hw = 1.16, front = 5.643, thw = 0.95, r = 6 },
    { L2 = 6.724, rear = 8.348, hw = 1.02, front = 5.643, thw = 0.95, r = 10 },
    { L2 = 6.718, rear = 8.882, hw = 1.10, front = 5.643, thw = 0.95, r = 10 },
}) do
    for _, dir in ipairs({ -1, 1 }) do
        local shaped = T.shape({ pts = { 0, -146, 0, -27, 0, 0, dir * 50, 0, dir * 98, 0 },
            segWidth = { 14, 14, 8, 8 }, segSurface = { "paved", "paved", "paved", "paved" } },
            { L2 = g.L2, hitchToRear = g.rear, halfW = g.hw, trailLen = g.rear + 2.233 }, g.thw, g.front)
        -- 沒有外偏的轉出段只留終點；逐段補點，否則模擬會跨過最切內的位置。
        local p = shaped.pts
        local xs, ys, radius = { p[1] }, { p[2] }, 0
        for i = 3, #p, 2 do
            local dx, dy = p[i] - p[i - 2], p[i + 1] - p[i - 1]
            local n = math.ceil(math.sqrt(dx * dx + dy * dy) / 0.25)
            for j = 1, n do
                xs[#xs + 1], ys[#ys + 1] = p[i - 2] + dx * j / n, p[i - 1] + dy * j / n
            end
            radius = math.max(radius, shaped.segArcR[(i - 1) / 2])
        end
        local cc = T.cornerOf(0, -146, 0, 0, dir * 98, 0, 14, 8)
        local ok, _, _, _, nose = T._simulate(cc, xs, ys, #xs, g)
        cc.hwIn, cc.hwOut = cc.hwIn - 0.75, cc.hwOut - 0.75
        local complete, _, _, cut = T._simulate(cc, xs, ys, #xs, g)
        check(ok and complete and nose <= 0.1 and radius == g.r and cut == 0 and maxBend(shaped.pts) < math.rad(10),
            string.format("長掛車 R%d 方向 %d：車頭不越預算、掛車內側留 0.75 m（差 %.3f m）", g.r, dir, cut))
    end
end
-- KY-79，實測 152.77° 及兩臂路寬。不可用額外外靠換取原本不可行的彎。
local rig = { L2 = 7.996, hitchToRear = 10.145, halfW = 1.16, trailLen = 12.378 }
do
    local route = { pts = { 0, -27, 0, 0, 50, 0 }, segWidth = {14,8}, segSurface = {"paved","paved"} }
    local before = T.shape(route, rig, 0.95, 5.643)
    local p = T.exitPlan(T.cornerOf(0,-27,0,0,50,0,14,8), rig, 0.95, 5.643, 17, 0)
    local function at(pts, x)
        for i = 1, #pts, 2 do if math.abs(pts[i] - x) < 0.01 then return pts[i+1] end end
    end
    local changed = p and T.shape(route, rig, 0.95, 5.643, p)
    check(changed and at(changed.pts, 22) and at(changed.pts, 22) >= 2.4 and at(changed.pts, 42) == 0,
        "(exit) 長車靠外到車尾過障礙，之後平順回正")
    check(changed ~= before and T.shape(route, rig, 0.95, 5.643) == before, "(exit-cache) 不改一般路線")
    check(not T.exitPlan(T.cornerOf(0,-27,0,0,35,0,14,8), rig, 0.95, 5.643, 17, 0),
        "(exit-short) 共用臂放不下完整回正段不可改線")
    check(not T.exitPlan(T.cornerOf(0,-27,0,0,50,0,14,8), rig, 0.95, 5.643, 6, 0),
        "(exit-past) 過切點不可倒接")
    local pair = { pts = {-90,-30,0,-30,0,0,50,0}, segWidth = {6,9,8}, segSurface = {"paved","paved","paved"} }
    local second = T.exitPlan(T.cornerOf(0,-30,0,0,50,0,9,8), rig, 0.95, 5.643, 17, 0)
    local line, why = T.shape(pair, rig, 0.95, 5.643, second)
    check(not line and why == "entry-room", "(exit-pair) 前彎還在回正，不得假稱已套用第二彎外拉線")
    pair.pts = {-90,-37,0,-37,0,0,50,0}
    second = T.exitPlan(T.cornerOf(0,-37,0,0,50,0,9,8), rig, 0.95, 5.643, 17, 0)
    line, why = T.shape(pair, rig, 0.95, 5.643, second)
    check(not line and why == "entry-room", "(exit-approach) 前彎外偏未退到車後，不沿假想直線承諾")
    pair.pts, pair.segWidth = {0,0,60,0,60,-45,120,-45}, {14,8,14}
    local first = T.exitPlan(T.cornerOf(0,0,60,0,60,-45,14,8), rig, 0.95, 5.643, 17, 0)
    line, why = T.shape(pair, rig, 0.95, 5.643, first)
    check(not line and why == "exit-room", "(exit-next) 後彎回剪已掃過的保持段或回正段時不承諾")
    local left = T.exitPlan(T.cornerOf(0,-60,0,0,-60,0,14,8), rig, 0.95, 5.643, 17, 0.51)
    check(left and left.a == 0.51 and left.ox == -1, "(exit-left) 左轉也保留外側停車線")
    check(not T.exitPlan(T.cornerOf(0,-60,0,0,60,0,14,8), rig, 0.95, 5.643, 34, 0.51),
        "(exit-ramp) 起點仍在橫移段內不能假設已到位")
    -- (exit-arm-end) 車停在入臂尾端（26 m／27 m、外偏 0.51 m）：改寫線在車位必須仍是預驗的 0.51 m，不得被 0.9 臂長裁點改成斜線
    local tail = T.exitPlan(T.cornerOf(0,-27,0,0,50,0,14,8), rig, 0.95, 5.643, 26, 0.51)
    local tailLine = tail and T.shape(route, rig, 0.95, 5.643, tail)
    local offAt = nil
    if tailLine then
        local q = tailLine.pts
        for i = 1, #q - 3, 2 do
            if (q[i + 1] - (-26)) * (q[i + 3] - (-26)) <= 0 and q[i + 3] ~= q[i + 1] then
                offAt = q[i] + (q[i + 2] - q[i]) * (-26 - q[i + 1]) / (q[i + 3] - q[i + 1])
                break
            end
        end
    end
    -- 沿 +y 入彎、往 +x 轉出：外側是 x＜0
    check(tail ~= nil and offAt ~= nil and math.abs(offAt + 0.51) < 0.05,
        "(exit-arm-end) 入臂尾端停車的外拉線經過車位（車位偏移 " .. tostring(offAt) .. "）")
    -- (exit-arm-clip) 車位往後退一步就越過上一路線點（27 m 臂停 26.5 m）：不承諾
    local edge = T.exitPlan(T.cornerOf(0,-27,0,0,50,0,14,8), rig, 0.95, 5.643, 26.5, 0.51)
    local edgeLine, edgeWhy = nil, nil
    if edge then edgeLine, edgeWhy = T.shape(route, rig, 0.95, 5.643, edge) end
    check(edge ~= nil and edgeLine == nil and edgeWhy == "arm-clip",
        "(exit-arm-clip) 退不到上一路線點前就不改線（plan " .. tostring(edge ~= nil) .. "、why " .. tostring(edgeWhy) .. "）")
    rig.trailLen = 18
    check(not T.exitPlan(T.cornerOf(0,-27,0,0,50,0,14,8), rig, 0.95, 5.643, 17, 0),
        "(exit-long) 外拉段走完車尾還沒過，不能承諾")
    rig.trailLen = nil
    check(not T.exitPlan(T.cornerOf(0,-27,0,0,50,0,14,8), rig, 0.95, 5.643, 17, 0),
        "(exit-unknown) 量不到掛點時保留普通跟線，不可承諾外拉")
    rig.trailLen = 12.378
end
-- (bend) 單彎換小半徑（T.bendPlan）：半徑不超過上限、外靠量不變；交給 shape 只改那一個轉角，不污染路線快取
do
    local tow = { L2 = 2.13, hitchToRear = 3.2, halfW = 0.68, trailLen = 5.1 }
    local route = { pts = { 0,0, 60,0, 120,60, 220,60 }, segWidth = {8,8,8}, segSurface = {"paved","paved","paved"} }
    local function radii(r)
        local out, last = {}, 0
        for i = 1, #r.segArcR do
            if r.segArcR[i] ~= 0 and r.segArcR[i] ~= last then out[#out + 1] = r.segArcR[i] end
            last = r.segArcR[i]
        end
        return out
    end
    local before = T.shape(route, tow, 0.79, 4)
    local base = radii(before)
    local function corner(k) local p = route.pts return T.cornerOf(p[2*k-3],p[2*k-2],p[2*k-1],p[2*k],p[2*k+1],p[2*k+2],8,8) end
    for k = 2, 3 do
        local plan, n, xs = T.bendPlan(corner(k), tow, 0.79, 4, 18)
        local bent = plan and radii(T.shape(route, tow, 0.79, 4, nil, { [k] = plan.R })) or {}
        check(plan and plan.R == 18 and plan.a == 0 and n > 20 and xs[1] ~= nil and base[1] > 18
            and bent[k - 1] == 18 and bent[4 - k] == base[4 - k],
            string.format("(bend) 只有第 %d 個彎換成 R18（原 %s → %s）", k - 1, table.concat(base, "/"), table.concat(bent, "/")))
    end
    check(T.shape(route, tow, 0.79, 4) == before, "(bend-cache) 換小半徑不寫進路線快取")
    local both = radii(T.shape(route, tow, 0.79, 4, nil, { [2] = 18, [3] = 12 }))
    check(both[1] == 18 and both[2] == 12, "(bend-both) 兩個彎的上限同時生效（" .. table.concat(both, "/") .. "）")
end
for _, route in ipairs({
    { pts = { 6476.29,14609.36, 6592.01,14608.09, 6493,14558.5 }, segWidth = { 6, 8 } },
    { pts = { 6521.15,14572.60, 6592.01,14608.09, 6420,14609.98 }, segWidth = { 8, 6 } },
}) do
    route.segSurface = { "unknown", "unknown" }
    local blocked = T.shape(route, rig, 0.95, 5.643).towBlocked
    check(#blocked == 2 and blocked[1] == route.pts[3] and blocked[2] == route.pts[4],
        "W900 貨櫃 " .. route.segWidth[1] .. " m 入彎：交給改道，不畫穿過髮夾彎的外拉線")
end

-- ④ 倒車回正：牽引車航向變化率＝steer（正＝航向增加），掛車 θ2' = v/L2·sin(θ1-θ2)，v<0。
local function reverseRun(control)
    local th1, th2, v, dt = 0.2, 0, -1.5, 0.05
    for _ = 1, 200 do
        local phi = T.wrap(th1 - th2)
        local steer = control and T.reverseSteer(phi) or 0
        th1 = th1 + steer * 0.25 * dt
        th2 = th2 + v / G.L2 * math.sin(th1 - th2) * dt
    end
    return math.abs(T.wrap(th1 - th2))
end
check(reverseRun(false) > 0.2, "沒控制時倒車折角發散（證明模型有意義）")
check(reverseRun(true) < 0.02, "reverseSteer 把倒車折角拉回 0")

-- ⑤ 模擬器本身：直線行駛折角 0、不出路面
local cs = T.cornerOf(-60, 0, 0, 0, 0, 60, 12, 6)
local xs, ys = {}, {}
for i = 1, 100 do xs[i], ys[i] = -59 + i * 0.5, 0 end
local ok, hitch, outM = T._simulate(cs, xs, ys, 100, G)
check(ok and hitch < 1e-6 and outM == 0, "直線：折角 0、不出路面")

-- ⑥ attach（0929p 候選線掛車掃掠用的幾何；1002a 拖法通用化）：掛點在牽引車座標、車身中心在「軸→掛點」座標、
--    axisSign。假車沿 x 軸：牽引車在 0、朝 +x；被拖車車心 cx、forward fwd（±1）、輪 local z、模型 offset z、自己的掛點 local z。
local function V(x, y, z)
    return { _x = x, _y = y, _z = z,
        x = function(v) return v._x end, y = function(v) return v._y end, z = function(v) return v._z end,
        set = function(v, a, b, cc) v._x, v._y, v._z = a, b, cc; return v end }
end
Vector3f = { new = function() return V(0, 0, 0) end }
BaseVehicle = { allocVector3f = function() return V(0, 0, 0) end, releaseVector3f = function() end }
local function fakeTrailer(o)
    return {
        getScript = function() return {
            getExtents = function() return V(o.w or 2.5, 1, o.len) end,
            getCenterOfMassOffset = function() return V(0, 0, 0) end,
            getModelOffset = function() return o.mz and V(0, 0, o.mz) or nil end,
            getWheelCount = function() return 2 end,
            getWheel = function() return { getOffset = function() return V(0, 0, o.wheelZ) end } end,
        } end,
        getWorldPos = function(_, _, _, lz, out) return out:set(o.cx + o.fwd * lz, 0, 0) end,
        getForwardVector = function(_, out) return out:set(o.fwd, 0, 0) end,
        getMass = function() return 1500 end,
        getScriptName = function() return o.name end,
        getTowAttachmentSelf = function() return "self" end,
        getTowingWorldPos = function(_, _, out) return out:set(o.cx + o.fwd * o.attZ, 0, 0) end,
        getUpVectorDot = function() return 1 end,
    }
end
local function fakeTractor(trl, hx)
    return {
        getVehicleTowing = function() return trl end,
        getTowAttachmentSelf = function() return "trailer" end,
        getTowingWorldPos = function(_, _, out) return out:set(hx, 0, 0) end,
        getForwardVector = function(_, out) return out:set(1, 0, 0) end,
        getX = function() return 0 end, getY = function() return 0 end,
        getScriptName = function() return "Base.PickUpTruck" end,
    }
end
local function near(a, b) return type(a) == "number" and math.abs(a - b) < 1e-9 end
-- 掛車（腳本名含 Trailer＝剛性連結，不補繩長）：車身中心 x=−8、長 12、軸在中心後 4（x=−12），掛點 x=−2
local gN = T.attach(fakeTractor(fakeTrailer({ name = "Base.Trailer", cx = -8, fwd = 1, len = 12, wheelZ = -4,
    attZ = 6 }), -2))
check(type(gN) == "table" and near(gN.hitchZ, -2) and near(gN.hitchX, 0) and near(gN.L2, 10)
    and near(gN.boxBack, 6) and near(gN.boxSide, 0) and gN.axisSign == 1 and near(gN.trailLen, 14),
    "attach 正常掛車：掛點在車後 2m、L2 10、車身中心在掛點後 6m、軸向同 forward、車位到掛車尾 14m")
-- Autotsar KBAC（Workshop 3402493701，腳本×1.9）：輪 offset z +1.25 被模型 offset −1.25 抵銷＝軸在車心；
-- 掛點（attachment 3.31＋模型 −1.25）在車心前 2.06。漏加模型 offset＝軸量到掛點旁、L2 0.81 拒絕啟動（玩家實例）。
local gK = T.attach(fakeTractor(fakeTrailer({ name = "Base.TrailerKbac", cx = -4.06, fwd = 1, w = 1.2, len = 1.78,
    wheelZ = 1.25, mz = -1.25, attZ = 2.06 }), -2))
check(type(gK) == "table" and near(gK.L2, 2.06) and gK.axisSign == 1,
    "attach 模型 offset：KBAC 的軸在車心、L2＝2.06（不是 0.81）")
-- 一般車互拖、車尾對車尾（原版 TowMenu 先試 trailer↔trailer）：被拖車朝 −x 倒著走、車尾掛點在 x=−2.5，
-- 繩子還鬆 0.5m（兩台都不是 Trailer＝繩索 1.5m）。掛車尾＝被拖車的車頭 x=−7.1。
local gB = T.attach(fakeTractor(fakeTrailer({ name = "Base.SmallCar", cx = -4.8, fwd = -1, len = 4.6, wheelZ = 0,
    attZ = -2.3 }), -2))
check(type(gB) == "table" and gB.axisSign == -1 and near(gB.L2, 2.8 + 1.0) and near(gB.hitchToRear, 5.1 + 1.0)
    and near(gB.boxBack, 2.8 + 1.0) and near(gB.trailLen, 2 + 5.1 + 1.0),
    "attach 車尾對車尾：axisSign −1、尾端取被拖車車頭、軸向長度補上沒拉直的繩長 1.0")
-- 一般車互拖、車尾對車頭：同樣補繩長
local gF = T.attach(fakeTractor(fakeTrailer({ name = "Base.SmallCar", cx = -4.7, fwd = 1, len = 4.6, wheelZ = 0,
    attZ = 2.3 }), -2))
check(type(gF) == "table" and gF.axisSign == 1 and near(gF.L2, 2.7 + 1.1) and near(gF.hitchToRear, 5.0 + 1.1),
    "attach 車尾對車頭（繩索）：L2 與尾端都補繩長 1.1")
-- 掛在牽引車車頭前方（原版 trailerfront↔trailer）：自駕只會往前開＝推著那台車，拒絕並給專屬原因
local gP = T.attach(fakeTractor(fakeTrailer({ name = "Base.SmallCar", cx = 5.3, fwd = 1, len = 4.6, wheelZ = 0,
    attZ = -2.3 }), 2.5))
check(gP == T.KEY_FRONT, "attach 掛在車頭前方：回 KEY_FRONT（got " .. tostring(gP) .. "）")
check(T.attach(fakeTractor(fakeTrailer({ name = "Base.Trailer", cx = -8, fwd = 1, len = 12, wheelZ = -4, attZ = 6,
    w = 0.4 }), -2)) == T.KEY_UNSUPPORTED, "attach 量到不合理的寬度：回 KEY_UNSUPPORTED")
-- 折角／倒車探測照拖行軸：倒著拖的車直線時折角 0（照 forward 會量成 180° 而永遠爬行 5 km/h）
local trB = fakeTrailer({ name = "Base.SmallCar", cx = -4.8, fwd = -1, len = 4.6, wheelZ = 0, attZ = -2.3 })
local trac = fakeTractor(trB, -2)
local phiB = T.state(trac, { trailer = trB, axisSign = -1 })
check(near(phiB, 0), "state 倒著拖直線：折角 0（got " .. tostring(phiB) .. "）")
local bx, by, bfx, bfy = T.body({ trailer = trB, axisSign = -1, comX = 0, comZ = 0, halfW = 0.9, halfL = 2.3 })
check(near(bx, -4.8) and near(bfx, 1) and near(bfy, 0),
    "body 倒著拖：拖行軸朝掛點（+x），倒車探測往 −x")

-- ⑦ 1006 脫開鑑識（T.lostState；Driver 在 TrailerLost 交還前寫 tow phase=lost——1002y 兩次平穩行駛中脫開只有 tph／tup
--    查不下去）：attach 記下掛車 id 與兩邊掛點名；脫開後量「牽引車掛著誰」「掛車還在不在（getVehicleById）」「掛車被誰拖」
--    「兩掛點距離」「掛車速度／傾斜」。違規證明：attach 不記 id＝(alive) 紅；距離不用記下的掛車掛點名＝(hd) 紅；
--    cur 分不出別台＝(other) 紅；不查 getVehicleById＝(gone) 紅。
local trL = fakeTrailer({ name = "Base.Trailer", cx = -8, fwd = 1, len = 12, wheelZ = -4, attZ = 6 })
trL.getId = function() return 42 end
trL.getCurrentSpeedKmHour = function() return 37.5 end
trL.getUpVectorDot = function() return 0.6 end
trL.getVehicleTowedBy = function() return nil end
trL.getTowedByWorldPos = function(_, name, out)
    if name ~= "trailerfront" then return nil end
    return out:set(-5, 0, 0)
end
local tracL = fakeTractor(trL, -2)
tracL.getTowAttachmentOther = function() return "trailerfront" end
local gL = T.attach(tracL)
check(type(gL) == "table" and gL.id == 42 and gL.hitchSelf == "trailer" and gL.hitchOther == "trailerfront",
    "attach 記下掛車 id 與兩邊掛點名")
-- 1010：掛車 script 名一併記下（tow lost 事件 script；脫開後掛車可能已不存在、讀不到）；讀不到 script 只少這一欄、照樣掛上。
--   違規證明：拿掉 attach 的 geo.script＝(script) 紅；script getter 失敗連帶整個 attach 失敗＝(script-fail) 紅。
check(type(gL) == "table" and gL.script == "Base.Trailer", "(script) attach 記下掛車 script（got " .. tostring(gL and gL.script) .. "）")
do
    local trS = fakeTrailer({ name = "Base.Trailer", cx = -8, fwd = 1, len = 12, wheelZ = -4, attZ = 6 })
    local realName = trS.getScriptName
    local calls = 0
    -- 量幾何（attach 前段）可能也讀 script 名：前幾次照回，之後才丟錯，確定只少 script 欄
    trS.getScriptName = function(self) calls = calls + 1 if calls > 1 then error("no script") end return realName(self) end
    local gS = T.attach(fakeTractor(trS, -2))
    check(type(gS) == "table" and gS.script == nil and type(gS.L2) == "number",
        "(script-fail) 讀不到 script：只少 script、照樣掛上（got " .. tostring(gS) .. "）")
end
tracL.getVehicleTowing = function() return nil end
getVehicleById = function(id) if id == 42 then return trL end end
local cur, alive, by, hd, kmh, up = T.lostState(tracL, gL)
check(cur == "nil" and alive == true and by == "nil", "(alive) 脫開：牽引車沒掛東西、掛車還在、掛車沒被拖（got "
    .. tostring(cur) .. "/" .. tostring(alive) .. "/" .. tostring(by) .. "）")
check(near(hd, 3), "(hd) 兩掛點距離 3m（got " .. tostring(hd) .. "）")
check(near(kmh, 37.5) and near(up, 0.6), "掛車速度與 upVectorDot")
tracL.getVehicleTowing = function() return {} end
check((T.lostState(tracL, gL)) == "other", "(other) 牽引車掛著別台")
getVehicleById = function() return nil end
cur, alive, by, hd = T.lostState(tracL, gL)
check(alive == false and by == nil and hd == nil, "(gone) 掛車已不存在：alive=false、不量距離")
getVehicleById = nil

-- ⑦b 1010c 掛車不在世界的延後鑑識（T.lostWhere 脫開當下、T.relook 脫開後回看；正式服平穩行駛中 TrailerLost 6/6 alive=false）：
--    分出「被移除後沒回來」「同 id 新物件（fsc 看是不是同型）」「附近另有同 script 車」。各步各自 pcall、讀不到只少那幾欄。
--    違規證明：lostWhere 讀不到掛車位置不退回牽引車位＝(lw-fb) 紅；relook 不比物件（same 恆真）＝(rl-new) 紅；
--    同 script 計數不排除牽引車＝(rl-sn) 紅；不限半徑＝(rl-sn) 紅；getVehicleById 丟錯整個 relook 丟出＝(rl-err) 紅；
--    fsc 寫成掛車 script（不讀找到那台）＝(rl-fsc-other) 紅；fsc 與車位共用一個 pcall＝(rl-fsc-err) 紅。
do
    local function veh(id, script, x, y)
        return { getId = function() return id end, getScriptName = function() return script end,
            getX = function() return x end, getY = function() return y end }
    end
    local old = veh(42, "Base.Trailer", 100, 0)
    old.isRemovedFromWorld = function() return true end
    local trac = veh(7, "Base.Trailer", 103, 4) -- 牽引車同 script 也不能算進 sn
    local tw = { trailer = old, id = 42, script = "Base.Trailer" }
    local rmw, ox, oy, od, x0, y0 = T.lostWhere(trac, tw)
    check(rmw == true and ox == 100 and oy == 0 and near(od, 5) and x0 == 100 and y0 == 0,
        "(lw) 脫開當下：舊物件 rmw、最後車位、牽引車到它 5m、回看基準＝舊物件車位（got " .. tostring(rmw) .. " "
        .. tostring(ox) .. "," .. tostring(oy) .. " od=" .. tostring(od) .. "）")
    old.getX = function() error("gone") end
    rmw, ox, oy, od, x0, y0 = T.lostWhere(trac, tw)
    check(rmw == true and ox == nil and od == nil and x0 == 103 and y0 == 4,
        "(lw-fb) 舊物件位置讀不到：ox／od 缺、回看基準退回牽引車位（got x0=" .. tostring(x0) .. "）")
    old.getX = function() return 100 end

    local list = {}
    local cellOk = true
    getCell = function()
        if not cellOk then error("cell") end
        return { getVehicles = function() return { iterator = function()
            local i = 0
            return { hasNext = function() return i < #list end, next = function() i = i + 1 return list[i] end }
        end } end }
    end
    local byId = nil
    getVehicleById = function(id) if id == 42 then return byId end end
    -- 同物件還在（只是牽引車沒掛著）
    byId, list = old, { trac, old }
    local vid, found, same, fx, fy, fd, rrmw, sn, sd, sv, fsc = T.relook(trac, tw, 100, 0)
    check(vid == 42 and found == true and same == true and fx == 100 and fy == 0 and near(fd, 0) and rrmw == true
        and sn == 1 and near(sd, 0) and sv == 42 and fsc == "Base.Trailer",
        "(rl-same) 同物件：found／same、車位、fd 0、fsc、sn 只算掛車本身（got " .. tostring(found) .. "/" .. tostring(same)
        .. " sn=" .. tostring(sn) .. " sv=" .. tostring(sv) .. " fsc=" .. tostring(fsc) .. "）")
    -- 同 id、同 script 的新物件、在 30m 外（重建或同型新車拿到同 id，分不出）
    local reborn = veh(42, "Base.Trailer", 130, 0)
    byId, list = reborn, { trac, reborn }
    vid, found, same, fx, fy, fd, rrmw, sn, sd, sv, fsc = T.relook(trac, tw, 100, 0)
    check(found == true and same == false and fx == 130 and near(fd, 30) and fsc == "Base.Trailer" and sn == 1
        and near(sd, 30) and sv == 42,
        "(rl-new) 同 id 同 script 新物件：same=false、fsc＝掛車 script、新車位與到脫開點 30m（got same=" .. tostring(same)
        .. " fsc=" .. tostring(fsc) .. " fd=" .. tostring(fd) .. "）")
    -- 同 id 但別的 script（別台車拿到釋放的 id：VehicleIDMap LIFO 空號）
    local other = veh(42, "Base.SmallCar", 120, 0)
    byId, list = other, { trac, other }
    vid, found, same, fx, fy, fd, rrmw, sn, sd, sv, fsc = T.relook(trac, tw, 100, 0)
    check(found == true and same == false and fsc == "Base.SmallCar" and near(fd, 20) and sn == 0 and sv == nil,
        "(rl-fsc-other) 同 id 別 script：fsc＝那台的 script、sn 不算它（got fsc=" .. tostring(fsc) .. " sn=" .. tostring(sn) .. "）")
    -- 找到但 script 讀不到：只少 fsc
    other.getScriptName = function() error("noscript") end
    list = { trac }
    vid, found, same, fx, fy, fd, rrmw, sn, sd, sv, fsc = T.relook(trac, tw, 100, 0)
    check(found == true and same == false and fx == 120 and near(fd, 20) and fsc == nil,
        "(rl-fsc-err) 找到那台 script 讀不到：只少 fsc、車位照記（got fx=" .. tostring(fx) .. " fsc=" .. tostring(fsc) .. "）")
    -- 找不到；附近有同 script 新車（3m，id 99）、別的 script 更近、同 script 但 150m 外
    byId = nil
    list = { trac, veh(99, "Base.Trailer", 103, 0), veh(5, "Base.SmallCar", 101, 0), veh(6, "Base.Trailer", 250, 0) }
    vid, found, same, fx, fy, fd, rrmw, sn, sd, sv, fsc = T.relook(trac, tw, 100, 0)
    check(found == false and same == nil and fx == nil and fd == nil and fsc == nil and sn == 1 and near(sd, 3) and sv == 99,
        "(rl-sn) 找不到、脫開點 100m 內同 script 1 台（不含牽引車、別 script、範圍外）最近 3m id 99（got found="
        .. tostring(found) .. " sn=" .. tostring(sn) .. " sd=" .. tostring(sd) .. " sv=" .. tostring(sv) .. "）")
    list = { trac }
    vid, found, same, fx, fy, fd, rrmw, sn, sd, sv = T.relook(trac, tw, 100, 0)
    check(found == false and sn == 0 and sd == nil and sv == nil, "(rl-none) 附近沒有同 script 車：sn=0、sd／sv 缺")
    -- getter 丟錯：只少那幾欄
    getVehicleById = function() error("byid") end
    old.isRemovedFromWorld = function() error("rmw") end
    cellOk = false
    local okR, rv, rf, rs, rfx, rfy, rfd, rr, rsn = pcall(T.relook, trac, tw, 100, 0)
    check(okR and rv == 42 and rf == nil and rs == nil and rr == nil and rsn == nil,
        "(rl-err) getVehicleById／isRemovedFromWorld／getCell 丟錯：不丟出、只少那幾欄（got ok=" .. tostring(okR)
        .. " found=" .. tostring(rf) .. " sn=" .. tostring(rsn) .. "）")
    cellOk = true
    getVehicleById = function() return nil end
    list = { trac, { getScriptName = function() error("bad") end } }
    vid, found, same, fx, fy, fd, rrmw, sn = T.relook(trac, tw, 100, 0)
    check(found == false and sn == nil, "(rl-err) 列舉中某台 getter 丟錯：sn 整欄缺、其他照記")
    getVehicleById, getCell = nil, nil
end

-- ⑧ 1008 拖車樣本（T.sampleState；collectPhys 每筆取樣讀一次，telemetry tlo／tla／tkm／thd）：掛車相對牽引車的縱向（車頭正）
--    ／橫向（右正，同 nb；朝 +x 時世界 +y＝右）、掛車 km/h、兩掛點距離；掛點讀不到只少 hd。
--    違規證明：橫向符號反了＝(lat) 紅；hd 不用記下的掛車掛點名＝(thd) 紅；位置與 hd 共用一個 pcall＝(hd-fail) 紅。
tracL.getVehicleTowing = function() return trL end
trL.getX = function() return -8 end
trL.getY = function() return 1.5 end
local lon, lat, skmh, shd = T.sampleState(tracL, gL, 1, 0)
check(near(lon, -8) and near(lat, 1.5), "(lat) 掛車在牽引車後 8m、右側 1.5m（got " .. tostring(lon) .. "," .. tostring(lat) .. "）")
check(near(skmh, 37.5) and near(shd, 3), "(thd) 掛車 km/h 與兩掛點距離（got " .. tostring(skmh) .. "," .. tostring(shd) .. "）")
trL.getTowedByWorldPos = function() error("hitch") end
lon, lat, skmh, shd = T.sampleState(tracL, gL, 1, 0)
check(near(lon, -8) and near(skmh, 37.5) and shd == nil, "(hd-fail) 掛點讀不到只少 hd")

-- ⑨ 1008 正式服 0.23.0 拖車轉角的兩個過度保守（temp/prod1008/report-trailer.md F1／F2）與倒車折角門檻。
--   (front) 外拉規劃的車頭懸伸從量到的掛點起算（T.hitchFront＝halfL−hitchZ）：第五輪 SemiTruckLite＋SemiTrailerVan
--           （正式服 0.23.0 案例 A）在 6m→6m 直角 (14013,2263)：整車長 7.20 判不可過、實值 5.83 可過；量不到 hitchZ
--           退回整車長。違規證明：hitchFront 恆回整車長＝紅。
--   (stub)  路線終點 0.7m 殘段折 135°（正式服 0.23.0 案例 B，(13956.5,3757)）不列不可過；同一個角出臂 6m（> ARRIVE_M）照列。
--           違規證明：拿掉出臂條件＝stub 紅；出臂門檻改恆真＝6m 紅。
--   (rev)   canReverse：上限內可倒、超過或讀不到不行。違規證明：nil 當可倒＝紅。
do
    local nrTow = { L2 = 6.715, hitchToRear = 8.880, halfW = 1.10, hitchZ = -2.23 }
    local front = T.hitchFront(nrTow, 3.60)
    check(math.abs(front - 5.83) < 1e-9, "(front) 第五輪：掛點→車頭＝halfL−hitchZ（got " .. tostring(front) .. "）")
    check(T.hitchFront({ L2 = 6.715 }, 3.60) == 7.2, "(front) 量不到 hitchZ 退回整車長")
    local function nr() return { pts = { 14013, 2171, 14013, 2263, 14100, 2263 }, segWidth = { 6, 6 },
        segSurface = { "paved", "paved" } } end
    check(#T.shape(nr(), nrTow, 1.06, 7.20).towBlocked == 2, "(front) 整車長 7.20：6m 直角判不可過（舊制誤判）")
    check(#T.shape(nr(), nrTow, 1.06, front).towBlocked == 0, "(front) 實值 5.83：同一個直角可過")

    local tmTow = { L2 = 5.773, hitchToRear = 9.533, halfW = 1.11 }
    local stub = T.shape({ pts = { 13800, 3757, 13956.5, 3757, 13956, 3757.5 }, segWidth = { 4, 3 },
        segSurface = { "paved", "paved" } }, tmTow, 1.09, 7.16)
    check(#stub.towBlocked == 0, "(stub) 終點 0.7m 殘段 135° 不列不可過（n=" .. #stub.towBlocked / 2 .. "）")
    local d = 6 / math.sqrt(2)
    local long = T.shape({ pts = { 13800, 3757, 13956.5, 3757, 13956.5 - d, 3757 + d }, segWidth = { 4, 3 },
        segSurface = { "paved", "paved" } }, tmTow, 1.09, 7.16)
    check(#long.towBlocked == 2, "(stub) 同一個角出臂 6m（> ARRIVE_M）照列不可過")

    local lim = T.REVERSE_HITCH_MAX
    check(T.canReverse(0) and T.canReverse(-lim) and not T.canReverse(lim + 0.01) and not T.canReverse(-lim - 0.01)
        and not T.canReverse(nil), "(rev) 倒車折角門檻：上限內可倒、超過或讀不到不行")
end

-- ⑩ 1008 改寫段要過 Follower 路寬證明、圓弧要標出來（正式服 0.23.0：虛擬路寬下限 2·thw+0.4 每側只留 0.2，證明要 0.4＝
--    改寫段 verifyLineReason 永遠 band→obb 帽 18；弧點照抄成 LINE＝Follower 看不到曲率、沒有前饋，切弦內切）。
--    證明照 Driver buildSnapshotProof：每條弦（兩端同一 raw 段）以牽引車半寬 chordCoveredByBand。幾何同 ①、正式服 0.23.0
--    片段 SemiTruckBox_mil（halfW 1.03、halfL 4.12）＋M101A3（tow attach L2 2.33、trailLen 7.67、hitchZ −4.39、halfW 0.98）。
--    違規證明：下限改回 2·thw+0.4＝(band) 紅；push 不帶弧半徑＝(arc) 紅。
local D = MDADDynamics
for _, cc in ipairs({
    { "12m→6m 直角＋W900 貨櫃", route, tow, G.thw, G.front },
    { "8m 直角＋SemiTruckBox_mil", { pts = { 8644.0, 8388.5, 8644.034, 8400.0, 8644.5, 8562.0, 8449.0, 8562.0, 8400.0, 8562.0 },
        segWidth = { 8, 8, 8, 8 }, segSurface = { "paved", "paved", "paved", "paved" } },
        { L2 = 2.327, hitchToRear = 7.670 - 4.385, halfW = 0.98 }, 1.03, 4.12 * 2 },
}) do
    local sh = T.shape(cc[2], cc[3], cc[4], cc[5])
    local bandBad, narrowN, arcN, arcTurn, badR = 0, 0, 0, 0, nil
    local plan
    for v = 2, #cc[2].pts / 2 - 1 do
        local p = cc[2].pts
        local cv = T.cornerOf(p[v * 2 - 3], p[v * 2 - 2], p[v * 2 - 1], p[v * 2], p[v * 2 + 1], p[v * 2 + 2],
            cc[2].segWidth[v - 1], cc[2].segWidth[v])
        plan = plan or (cv and T.planCorner(cv, { L2 = cc[3].L2, rear = cc[3].hitchToRear, hw = cc[3].halfW,
            front = cc[5], thw = cc[4] }))
    end
    for i = 1, #sh.segWidth do
        local x0, y0, x1, y1 = sh.pts[i * 2 - 1], sh.pts[i * 2], sh.pts[i * 2 + 1], sh.pts[i * 2 + 2]
        if sh.segWidth[i] < 6 then
            narrowN = narrowN + 1
            if not D.chordCoveredByBand(sh.pts, sh.segWidth, i, i, cc[4], x0, y0, x1, y1) then bandBad = bandBad + 1 end
        end
        local r = sh.segArcR[i]
        if r > 0 then
            arcN = arcN + 1
            if r ~= plan.R then badR = r end
            if i > 1 and sh.segArcR[i - 1] > 0 then
                local ha = math.atan2(sh.pts[i * 2] - sh.pts[i * 2 - 2], sh.pts[i * 2 - 1] - sh.pts[i * 2 - 3])
                local hb = math.atan2(y1 - y0, x1 - x0)
                arcTurn = arcTurn + math.abs(T.wrap(hb - ha))
            end
        end
    end
    check(narrowN > 0 and bandBad == 0, string.format("(band) %s：改寫段 %d 條弦過路寬證明（失敗 %d）", cc[1], narrowN, bandBad))
    check(#sh.segArcR == #sh.segWidth and sh.towArcN == 1 and arcN > 0 and badR == nil
        and math.abs(arcTurn - math.pi / 2) < math.rad(10),
        string.format("(arc) %s：segArcR 對齊段數、弧 %d 段半徑＝規劃 R %s、弧內轉角 %.0f°", cc[1], arcN,
            tostring(plan and plan.R), math.deg(arcTurn)))
end

-- ⑪ 1011a 自動掛回（T.rehitchOK／T.hitchGap；Driver Drive.rehitch*）。牽引車沿 +x、掛點在 (hx, 0)；回來的掛車掛點 (px, py)、
--    forward (fx, fy)。
--   (ok)    能不能掛回：缺 id／script／掛點名／軸向、或任一邊是第五輪 trailerTruck＝不行。違規證明：拿掉 trailerTruck 判斷＝紅。
--   (gap)   hd＝兩掛點距離；phi＝牽引車航向減拖行軸航向；lat＝牽引車掛點離軸線的橫向（右正）；對準點＝掛車掛點沿軸往前
--           min(hd/2, AIM_MAX)。違規證明：對準點不夾 AIM_MAX＝(gap-far) 紅；lat 正負號反了＝(gap-lat) 紅。
--   (axis)  倒著拖（axisSign −1）：拖行軸＝forward 反向，直線 phi 0、對準點仍在掛點朝牽引車那側。違規證明：不乘 axisSign＝紅。
--   (pool)  池向量成對歸還、讀不到回 nil。違規證明：讀失敗時不還向量＝(pool) 紅。
do
    local base = { id = 7, script = "Base.Trailer", hitchSelf = "trailer", hitchOther = "trailerfront", axisSign = 1 }
    local function with(k, v)
        local t = {}
        for kk, vv in pairs(base) do t[kk] = vv end
        t[k] = v
        return t
    end
    check(T.rehitchOK(base) and T.rehitchOK(with("axisSign", -1)), "(ok) 一般掛車／倒著拖：可以掛回")
    check(not T.rehitchOK(with("hitchSelf", "trailerTruck")) and not T.rehitchOK(with("hitchOther", "trailerTruck")),
        "(ok) 第五輪（trailerTruck）：不掛回")
    check(not T.rehitchOK(with("id", nil)) and not T.rehitchOK(with("script", nil))
        and not T.rehitchOK(with("hitchOther", nil)) and not T.rehitchOK(with("axisSign", nil)) and not T.rehitchOK(nil),
        "(ok) 量不到 id／script／掛點名／軸向：不掛回")
    local alloc, release = 0, 0
    local realAlloc, realRelease = BaseVehicle.allocVector3f, BaseVehicle.releaseVector3f
    BaseVehicle.allocVector3f = function() alloc = alloc + 1 return V(0, 0, 0) end
    BaseVehicle.releaseVector3f = function() release = release + 1 end
    local function gap(hx, heading, px, py, fx, fy, sign)
        local tr = { getForwardVector = function(_, out) return out:set(fx, 0, fy) end,
            getTowedByWorldPos = function(_, _, out) return out:set(px, py, 0) end }
        local veh = { getTowingWorldPos = function(_, _, out) return out:set(hx, 0, 0) end,
            getForwardVector = function(_, out) return out:set(math.cos(heading), 0, math.sin(heading)) end }
        return T.hitchGap(veh, tr, { hitchSelf = "trailer", hitchOther = "trailerfront", axisSign = sign or 1 })
    end
    local hd, phi, lat, ax, ay = gap(28, 0, 14, 0.5, 1, 0)
    check(near(hd, math.sqrt(14 * 14 + 0.25)) and near(phi, 0) and near(lat, -0.5) and near(ax, 14 + T.REHITCH_AIM_MAX)
        and near(ay, 0.5), "(gap-far) 遠：對準點夾在掛點前 AIM_MAX、牽引車掛點在軸線左 0.5（lat −0.5）")
    hd, phi, lat, ax, ay = gap(16, 0.2, 14, -0.5, 1, 0)
    check(near(hd, math.sqrt(4.25)) and near(phi, 0.2) and near(lat, 0.5) and near(ax, 14 + hd / 2) and near(ay, -0.5),
        "(gap-lat) 近：對準點在掛點前 hd/2；航向比拖行軸大 0.2＝phi 0.2；牽引車掛點在軸線右 0.5")
    hd, phi, lat, ax = gap(28, 0, 14, 0, -1, 0, -1)
    check(near(phi, 0) and near(lat, 0) and near(ax, 14 + T.REHITCH_AIM_MAX), "(axis) 倒著拖：拖行軸朝牽引車、直線 phi 0")
    check(alloc == 6 and release == 6, "(pool) 三次量測借 6 顆、還 6 顆（借 " .. alloc .. "、還 " .. release .. "）")
    local bad = { getForwardVector = function() error("gone") end, getTowedByWorldPos = function() error("gone") end }
    local veh = { getTowingWorldPos = function(_, _, out) return out:set(0, 0, 0) end,
        getForwardVector = function(_, out) return out:set(1, 0, 0) end }
    check(T.hitchGap(veh, bad, base) == nil and alloc == release, "(pool) 讀不到回 nil、向量照樣還")
    BaseVehicle.allocVector3f, BaseVehicle.releaseVector3f = realAlloc, realRelease
end

-- ⑩ 1013e 弧段內輪差（T.arcOfftrack；Driver Drive.towArcRuns／落後守門的掛車車身）：牽引車參考點從直線切入半徑 R、轉 dth 的弧，
-- 掛點在參考點後 |hz|、掛車軸再後 L2，回掛車軸偏到路徑彎內的最大量。長弧對照穩態解析式 R−sqrt(R²+hz²−L2²)；急彎走不到穩態
-- （穩態在 R < sqrt(L2²−hz²) 時把軸拉到弧心）；正式服 Q10 clip-30 Mustang hz −2.31、L2 3.25、R42 轉 26°。
do
    local function steady(R, hz, L2) return R - math.sqrt(math.max(0, R * R + hz * hz - L2 * L2)) end
    for _, c in ipairs({ { 42, -2.31, 3.25 }, { 20, -1, 9 }, { 60, -1.5, 8 } }) do
        local f, sim = steady(c[1], c[2], c[3]), T.arcOfftrack(c[1], math.pi, c[2], c[3])
        check(sim >= f and sim - f < 0.06,
            string.format("(off) 長弧 R%g hz%g L2 %g：收斂到穩態 %.3f（推得 %.3f，離散只會偏內幾公分）", c[1], c[2], c[3], f, sim))
    end
    local q10 = T.arcOfftrack(42, 26 * math.pi / 180, -2.31, 3.25)
    check(q10 > 0.05 and q10 < 0.12, string.format("(off) 正式服 Q10 clip-30 幾何：往內 %.3f（穩態 0.062，出弧多切）", q10))
    local semi = T.arcOfftrack(6, math.pi / 2, -2.23, 8)
    check(semi > 2.5 and semi < 0.7 * steady(6, -2.23, 8),
        string.format("(off) W900＋貨櫃 R6 90°：急彎走不到穩態（%.2f，穩態 %.2f 是軸拉到弧心）", semi, steady(6, -2.23, 8)))
    check(T.arcOfftrack(20, 0.5, -1, 9) < T.arcOfftrack(20, 2, -1, 9), "(off) 同半徑轉得越多切得越深")
    check(T.arcOfftrack(15, math.pi, -3, 2) < 0.1, "(off) L2 比掛點後移短（穩態往外）：幾乎不往內")
    check(T.arcOfftrack(0, 1, -1, 9) == 0 and T.arcOfftrack(20, 0, -1, 9) == 0, "(off) 半徑或轉角非正：0")
    local tab = {}
    local best, nb = T.arcOfftrack(6, math.pi / 2, -2.23, 8, tab)
    local mx, late = 0, tab[18] -- 站 17–18m＝出弧後約 8m
    for b = 1, nb do if tab[b] > mx then mx = tab[b] end end
    check(math.abs(mx - best) < 1e-9 and late < 0.5 * best,
        string.format("(off-tab) 逐站表最大＝整段最深 %.2f；出弧後 8m 那站剩 %.2f（硬點照所在站查，不拿整段最深）", best, late))
end

-- ⑪ 1017e 起步大角度發散（正式服 D2：SemiTruckLite＋SemiTrailerVan L2 6.71，航向差 94–134° 滿舵，折角 1 秒內 0.15–0.47→1.4–1.55 rad
-- 斷鉤）。掛車無側滑 φ' = v·κ − v/L2·sin φ（v 約掉＝按走過的距離積分）。牽引車把航向轉過 dth：滿舵（R≈3）折角衝過 80°；
-- 曲率帽 κ ≤ 1/T.minTurnR(L2) 折角停在 HITCH_SLOW 內，起步就已折 0.96 rad（P36 clip-20）也往回收。
do
    local L2 = 6.71
    local function run(R, phi0, dth)
        local phi, mx, ds = phi0, phi0, 0.05
        for _ = 1, math.floor(dth * R / ds) do
            phi = phi + ds * (1 / R - math.sin(phi) / L2)
            if phi > mx then mx = phi end
        end
        return mx, phi
    end
    local R = T.minTurnR(L2)
    check(math.abs(R - L2 / math.sin(T.HITCH_SLOW)) < 1e-9 and R > 9.4 and R < 9.6,
        string.format("(d2-r) SemiTrailerVan L2 6.71 最小轉彎半徑 %.2f m（L2/sin 45°）", R))
    local free = run(3, 0.4, 2.0)
    check(free > 80 * math.pi / 180,
        string.format("(d2-free) 沒有曲率帽：滿舵 R3 轉 115° 折角衝到 %.0f°（證明模型會發散）", math.deg(free)))
    local capped = run(R, 0.4, 2.4)
    check(capped <= T.HITCH_SLOW + 1e-6,
        string.format("(d2-cap) 曲率帽 R%.2f 轉 137°：折角最大 %.1f° ≤ HITCH_SLOW", R, math.deg(capped)))
    local mx, last = run(R, 0.96, 2.4)
    check(mx <= 0.96 + 1e-9 and last < 0.96 - 0.05,
        string.format("(d2-back) 起步已折 55°（P36）：曲率帽下只往回收（末值 %.1f°）", math.deg(last)))
    check(run(R * 0.9, 0.4, 6) > T.HITCH_SLOW, "(d2-edge) 半徑小於上限就會越過 HITCH_SLOW（上限不是寬鬆值）")
end

-- ⑫ 1017e 繩索拖法倒車上限（正式服 D7：P05 三次倒車 thd 2.12→1.26–1.35 m 後不再縮、牽引車再退 1.3–2 m）：attach 量兩車身相碰時
-- 的兩掛點距 ropeHdMin＝當下掛點距−車身間距；T.ropeRoom＝當下掛點距−ropeHdMin。假車沿 x：牽引車車心 0、長 4.6（車尾 −2.3）、
-- 掛點 −2.5；被拖車朝 +x、車心 −5.5、長 4.6（車頭 −3.2）、自己的掛點在車頭內 0.3（−3.5）：間距 0.9、掛點距 1.0、相碰距 0.1。
do
    local o = { name = "Base.SmallCar", cx = -5.5, fwd = 1, len = 4.6, wheelZ = 0, attZ = 2.0 }
    local trl = fakeTrailer(o)
    trl.getTowedByWorldPos = function(_, _, out) return out:set(o.cx + o.fwd * o.attZ, 0, 0) end
    local trac = fakeTractor(trl, -2.5)
    trac.getTowAttachmentOther = function() return "trailerfront" end
    trac.getScript = function() return { getExtents = function() return V(1.8, 1, 4.6) end,
        getCenterOfMassOffset = function() return V(0, 0, 0) end } end
    trac.getWorldPos = function(_, _, _, lz, out) return out:set(lz, 0, 0) end
    local g = T.attach(trac)
    check(type(g) == "table" and g.rope == true and near(g.ropeHdMin, 0.1),
        "(rope) attach 繩索：相碰時兩掛點距 0.1（got " .. tostring(type(g) == "table" and g.ropeHdMin) .. "）")
    local room, hd = T.ropeRoom(trac, g)
    check(near(room, 0.9) and near(hd, 1.0), "(rope-room) 當下還能退 0.9（掛點距 1.0）")
    o.cx = -5.0 -- 牽引車往後退 0.5＝等於被拖車往前 0.5
    room = T.ropeRoom(trac, g)
    check(near(room, 0.4), "(rope-room2) 退 0.5 之後剩 0.4（got " .. tostring(room) .. "）")
    o.name = "Base.Trailer"
    local gt = T.attach(trac)
    check(type(gt) == "table" and gt.rope == nil and gt.ropeHdMin == nil and T.ropeRoom(trac, gt) == nil,
        "(rope-rigid) 掛車（腳本名含 Trailer＝剛性連結）不設繩索上限")
    o.name = "Base.SmallCar"
    o.cx = -4.0 -- 被拖車車頭 −1.7 已越過牽引車車尾 −2.3：extents 框重疊＝量不到相碰距
    local go = T.attach(trac)
    check(type(go) == "table" and go.rope == true and go.ropeHdMin == nil and T.ropeRoom(trac, go) == nil,
        "(rope-overlap) 起步兩車框已重疊：不設倒車上限（E2E CarNormal 拖 SmallCar）")
    trac.getScript = function() error("no script") end
    local gx = T.attach(trac)
    check(type(gx) == "table" and gx.rope == true and gx.ropeHdMin == nil,
        "(rope-noscript) 量不到牽引車車尾：照常啟動、只少倒車上限")
end

-- ⑬ 1017e 折角歷史（T.guard 每次讀折角記一筆；tow lost alive=true 的 phiMax／phiRate）：D2 那例 0.40→0.47→0.74→1.10→1.41 rad，
-- 每 100ms 一筆；1 秒窗外的舊筆不算。
do
    local s = { towPhiRing = { k = 0 } }
    local function put(t, p)
        local r = s.towPhiRing
        local k = r.k % T.PHI_RING + 1
        r.k, r[k * 2 - 1], r[k * 2] = k, t, p
    end
    put(0, 1.5) -- 窗外
    for i, p in ipairs({ 0.40, 0.47, 0.74, 1.10, 1.41 }) do put(1000 + i * 100, p) end
    local mx, rate = T.phiStats(s, 1500)
    check(near(mx, 1.41) and math.abs(rate - 3.6) < 1e-6,
        string.format("(phi-stats) 1 秒內最大 1.41、最大變化率 3.6 rad/s（got %s, %s）", tostring(mx), tostring(rate)))
    for i = 1, 12 do put(2000 + i * 100, 0.1) end -- 繞過環尾
    mx, rate = T.phiStats(s, 3200)
    check(near(mx, 0.1) and near(rate, 0), "(phi-ring) 環繞回後只看最近 1 秒")
    check(T.phiStats({}, 0) == nil, "(phi-none) 沒讀過折角：nil")
end

-- ⑭ 1026g T10 掛車拉回跳動（T.guard 每次量兩掛點距；tow lost alive=true 的 tj／tps）：相鄰兩次 |Δhd| >JUMP_M＝跳動、記時間；
-- 間隔超過 JUMP_GAP_MS 不比（掛回、倒車期間 guard 不跑）；jumpAt＝當下掛點距減最後一次（帶號）＋距上次跳動 ms。
-- 違規證明：jumpTrack 不看間隔＝(jump-gap) 紅；jumpAt 用絕對值＝(jump-at) 正負號紅；門檻用 ≥ 0＝(jump-small) 紅。
do
    local hx = 0
    local veh = { getTowingWorldPos = function(_, _, out) return out:set(0, 0, 0) end }
    local tow = { hitchSelf = "trailer", hitchOther = "trailerfront",
        trailer = { getTowedByWorldPos = function(_, _, out) return out:set(hx, 0, 0) end } }
    local s = {}
    hx = 0.02
    T.jumpTrack(s, veh, tow, 1000)
    hx = 0.15
    T.jumpTrack(s, veh, tow, 1100)
    check(s.towJAt == nil, "(jump-small) 0.13 m 的變化不算跳動")
    hx = 0.95
    T.jumpTrack(s, veh, tow, 1200)
    check(s.towJAt == 1200, "(jump) |Δhd| 0.8 m＞JUMP_M：記跳動時間")
    check(s.towJDelta and near(s.towJDelta, 0.8) and s.towJSpan == 100, "(jump-size) 保留帶號跳幅與兩次量測的間隔")
    hx = 0.1
    T.jumpTrack(s, veh, tow, 1800)
    check(s.towJAt == 1200, "(jump-gap) 間隔 600 ms＞JUMP_GAP_MS：不比、只重新起算")
    check(s.towJDelta and near(s.towJDelta, 0.8), "(jump-gap) 隔太久的反向變化不能覆蓋跳幅")
    hx = 1.0
    local tj, tps = T.jumpAt(s, veh, tow, 1900)
    check(near(tj, 0.9) and tps == 700, "(jump-at) 脫開那刻：tj＝當下減最後一次（+0.9）、tps＝距上次跳動 700 ms（got "
        .. tostring(tj) .. ", " .. tostring(tps) .. "）")
    hx = 0.05
    tj = T.jumpAt(s, veh, tow, 1900)
    check(near(tj, -0.05), "(jump-at) 帶號：掛點距縮小為負")
    tj, tps = T.jumpAt(s, veh, tow, 2500)
    check(tj == nil and tps == 1300, "(jump-stale) 最後一次記錄太舊：tj 缺、tps 照給")
    tj, tps = T.jumpAt({}, veh, tow, 0)
    check(tj == nil and tps == nil, "(jump-none) 沒記過：兩欄都缺")
    local s2 = {}
    T.jumpTrack(s2, veh, { trailer = tow.trailer }, 0)
    check(s2.towJt == nil, "(jump-nohitch) 量不到掛點名：不記")
end

-- ⑮ 1224a 讀取失敗也要歸還向量（state／body／hitchDist／guard）：掛車剛消失的那幾幀 getter 會丟錯，舊制把歸還寫在 pcall 裡面，
-- 每次漏一顆（或兩顆）。每個函式在每一個會讀的點各丟一次：回值是「讀不到」、借幾顆還幾顆；借不到向量也不能去還 nil。
-- 違規證明：歸還搬回 pcall 裡＝(leak) 紅；拿掉歸還前的 nil 檢查＝(leak-noalloc) 紅。
do
    local alloc, release, badRelease, noAlloc = 0, 0, 0, false
    local realAlloc, realRelease = BaseVehicle.allocVector3f, BaseVehicle.releaseVector3f
    BaseVehicle.allocVector3f = function()
        if noAlloc then error("pool") end
        alloc = alloc + 1
        return V(0, 0, 0)
    end
    BaseVehicle.releaseVector3f = function(v)
        if v == nil then badRelease = badRelease + 1 end
        release = release + 1
    end
    local stage, calls = 0, 0 -- 第 stage 次讀取丟錯（0＝都不丟）
    local function read(out, x, y, z)
        calls = calls + 1
        if calls == stage then error("gone") end
        return out and out:set(x, y, z)
    end
    local lostTow = false
    local trailer = { getForwardVector = function(_, out) return read(out, 1, 0, 0) end,
        getUpVectorDot = function() read() return 1 end,
        getWorldPos = function(_, _, _, _, out) return read(out, 5, 6, 0) end,
        getTowedByWorldPos = function(_, _, out) return read(out, 3, 0, 0) end }
    local veh = { getForwardVector = function(_, out) return read(out, 1, 0, 0) end,
        getTowingWorldPos = function(_, _, out) if read(out, 0, 0, 0) and not lostTow then return out end end,
        getVehicleTowing = function() return trailer end, getX = function() return 0 end, getY = function() return 0 end }
    local tow = { trailer = trailer, axisSign = 1, comX = 0, comZ = 0, halfW = 1, halfL = 2, hitchSelf = "trailer",
        hitchOther = "trailerfront" }
    local function run(fn, n, tag)
        alloc, release, badRelease = 0, 0, 0
        for i = 0, n do
            stage, calls = i, 0
            local v = fn()
            check((v ~= nil) == (i == 0), "(leak) " .. tag .. " 第 " .. i .. " 個讀取丟錯＝" .. (i == 0 and "讀得到" or "讀不到"))
        end
        check(alloc == n + 1 and release == alloc and badRelease == 0,
            "(leak) " .. tag .. " 借 " .. alloc .. " 還 " .. release)
        stage, calls, noAlloc, alloc, release = 0, 0, true, 0, 0
        check(fn() == nil and release == 0, "(leak-noalloc) " .. tag .. " 借不到向量：回讀不到、不亂還")
        noAlloc = false
    end
    run(function() return (T.state(veh, tow)) end, 3, "state")
    run(function() return (T.body(tow)) end, 2, "body")
    run(function() return T.hitchDist(veh, tow) end, 2, "hitchDist")
    lostTow, stage, calls, alloc, release = true, 0, 0, 0, 0
    check(T.hitchDist(veh, tow) == nil and alloc == 1 and release == 1, "(leak) hitchDist 沒有那個掛點：讀不到、照樣還")
    lostTow = false
    -- guard：前方有不可過轉角才讀車頭方向；state（3 次讀取）＋jumpTrack 的 hitchDist（2 次）之後的第 6 次
    for i = 0, 6, 6 do
        stage, calls, alloc, release = i, 0, 0, 0
        local s = { tow = tow, profileRoute = { towBlocked = { 40, 0 } }, safeCoast = 0.6 }
        local cap, why = T.guard(s, veh, 1000, 30)
        check(why == nil and (cap ~= nil) == (i == 0) and calls == 6 and alloc == 3 and release == 3,
            "(leak) guard " .. (i == 0 and "讀得到：接近帽" or "讀車頭丟錯：不加帽") .. "、借 3 還 3（cap=" .. tostring(cap)
            .. " 讀=" .. calls .. " 借=" .. alloc .. " 還=" .. release .. "）")
    end
    BaseVehicle.allocVector3f, BaseVehicle.releaseVector3f = realAlloc, realRelease
end

-- ⑳ 掛拖車的改寫線不補剛出彎的小弧（1235，卡 #771）：離線有幾處掛車離硬物變近。15° 左彎不到改寫門檻，後面 11 m 的 5° 左折角
-- 不掛車會補（drop＝true：路線帶一個反折，begin 前的第二次 despikeRoute 有真的重建表，標記要跟著）。
for _, drop in ipairs({ false, true }) do
    local function dir(deg) return math.cos(math.rad(deg)), math.sin(math.rad(deg)) end
    local pts, x, y = { -100, 0 }, 0, 0
    if drop then for _, v in ipairs({ -60, 0, -60.3, 0 }) do pts[#pts + 1] = v end end
    pts[#pts + 1], pts[#pts + 2] = 0, 0
    for _, leg in ipairs({ { -15, 30 }, { -20, 80 } }) do
        local dx, dy = dir(leg[1])
        x, y = x + dx * leg[2], y + dy * leg[2]
        pts[#pts + 1], pts[#pts + 2] = x, y
    end
    local w, sf = {}, {}
    for i = 1, #pts / 2 - 1 do w[i], sf[i] = 8, "paved" end
    local raw = { pts = pts, segWidth = w, segSurface = sf, len = 210 }
    local vp = { valid = true, geometryValid = true, halfW = 0.8, halfL = 2.1, rMin = 2.7, wheelbase = 2.4,
        delta0Safe = 0.72, deltaVSafe = 0.24, maxSpeed = 120, lookScale = 1.3 }
    local function tinyN(r)
        local p, n = MDADFollower.begin(r, 120, 4, vp), 0
        while not MDADFollower.stepBuild(p, 100000) do end
        for i = 1, p.n - 1 do if MDADFollower.tinyArc(p, i) then n = n + 1 end end
        return n
    end
    local small = { L2 = 2.084, hitchToRear = 3.169, halfW = 0.68 }
    local towed = MDADFollower.despikeRoute(T.shape(drop and raw or MDADFollower.despikeRoute(raw), small, 0.8, 2.4))
    check(tinyN(MDADFollower.despikeRoute(raw)) > 0, "(tow-tiny) 不掛車：剛出彎的小折角補成弧")
    check(tinyN(towed) == 0, "(tow-tiny) 掛拖車：不補（反折=" .. tostring(drop) .. "）")
end

print(string.format("test_trailer: %d 項斷言、%d 項失敗", asserts, fails))
if fails > 0 then os.exit(1) end
