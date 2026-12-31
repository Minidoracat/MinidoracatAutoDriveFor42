-- MDAD_Dynamics.lua -- shared, pure scalar vehicle/path dynamics.
-- No PZ API. Hot-path helpers return only scalars and allocate no tables.

MDADDynamics = MDADDynamics or {}
if MDADDynamics.finite then return end

local D = MDADDynamics
local sqrt, sin, cos, tan = math.sqrt, math.sin, math.cos, math.tan
local acos = math.acos
local atan2 = math.atan2 or math.atan
local PI = math.pi
local DEG20 = 20 * PI / 180
local EPS = 1e-9

D.JERK_MAX = 4                 -- m/s^3；2→4（2026-09-07 session-012 t=22-24：coast 剖面 2.9 m/s² 的斜坡輸入
                               -- 下 jerk 積分穩態落後 a²/(2j)＝1.5 m/s，命令比剖面高 4 km/h 進弧＝a_lat 超 20%）
D.LATERAL_JERK_MAX = 2         -- m/s^3, same conservative provisional bound
D.SNAPSHOT_FRESH_MS = 750
D.ALIGN_HOLD_MS = 250
-- Client sensing preference shared by HUD and Driver; range extensions have a separate hard cap.
D.PERCEPTION_DISTANCES = { 48, 80, 120, 160, 200 }
D.PERCEPTION_DEFAULT_INDEX = 3
D.PERCEPTION_DEFAULT_M = D.PERCEPTION_DISTANCES[D.PERCEPTION_DEFAULT_INDEX]
D.PERCEPTION_HARD_MAX_M = 240
D.PERCEPTION_MIN_EFFECTIVE_M = 24
D.PERCEPTION_EXT_M = 32
-- 穩定幀率下的輪時目標：近端資料要留給下一輪，兩輪合計不超過新鮮度預算。
-- EWMA、極低FPS與引擎長幀不是硬期限保證，仍由既有新鮮度／可視速度閘把關。
D.PERCEPTION_ROUND_MS = D.SNAPSHOT_FRESH_MS * 0.5
D.PERCEPTION_STOP_MARGIN_M = 5 -- 反函式停距之外留一輪反應／加速餘裕，避免小基礎值自限加速
-- 每幀世界查詢額度（0929o）：基準 56 格；平均幀時超過 60 FPS 的 16.7ms 就按比例放大，最多 3 倍。
-- 舊制固定 56 格：低幀率每秒掃得少，可負擔視距跟著縮（30 FPS 47m、20 FPS 32m），車只能慢開，而且感知
-- 占每幀時間的比例反而隨幀率下降變小。放大後感知占幀時的比例固定在 60 FPS 的水準（實測單格約 6µs、
-- 56 格約 0.35ms＝16.7ms 的 2%），20–60 FPS 都看得到 60 FPS 的 92m，超過 3 倍對應的 50ms 才縮。
-- 放大會讓幀時再長一點（正回饋），但回授比例就是這 2%，收斂在 +2% 左右，不會越掃越卡。
D.SCAN_BUDGET_BASE = 56
D.SCAN_BUDGET_REF_FRAME_MS = 1000 / 60
D.SCAN_BUDGET_SCALE_MAX = 3
D.SOFT_LOOKAHEAD_M = 40
D.SOFT_LOOKAHEAD_S = 4.5 -- 0925d 3→4.5：70 km/h 看 87m，交錯／成群殭屍在還來得及整段偏開時就看全

-- 2026-09-01 telemetry s062（capReason align 137 筆、S 彎壓到 4 km/h 蠕動）：
-- 彎中 heading error 12-15° 是前視點幾何常態，5° 閾值把正常過彎姿態當
-- 「未對齊」二次懲罰（剖面已為彎減速）。15° 起罰、22° 破遲滯（維持 ~1.5×
-- 非對稱），對齊資格更穩、full gate 不再被彎中姿態反覆打斷。
D.ALIGN_BREAK_RAD = 22 * PI / 180
D.ALIGN_HEADING_RAD = 15 * PI / 180
D.FILLET_SAMPLE_MAX_M = 1
-- 圓角門檻：≥ FILLET_MIN_RAD 建不出弧＝fallback 頂點（爬行）。FILLET_SMALL_RAD..FILLET_MIN_RAD 的小折角（1002u）也試建弧，
-- 建不出來維持 LINE（不爬行，照舊由前視弦／外接圓限速）；以下＝路網量化抖動不算折（Follower TURN_GEOM_MIN_RAD 同一條線）。
-- 舊制小折角只留頂點：證明線 1m 取樣的外接圓把 15° 量成 R≈4m，彎道每個 10–20° 折點都減到 20–40 km/h。
-- 1001h 試過把門檻降到 15° 撤回（高速小弧變多，高速前饋增益被入出弧過渡灌高，R60 彎 80 km/h 外漂 1.2m 接觸）——
-- 1002u 先修增益學習（Follower FF_HI：只在弧上穩態、steer 補一階 yaw 延遲）與弧間短直段的前饋鋸齒才放。
-- 小折角的弧另限切角（弧中點離頂點 ≤ FILLET_SMALL_CUT_M）：切角越大，彎內側的常駐車道被 laneRoom 夾回越多，
-- 夾限的 ramp（LANE_BLEND 12m）本身的曲率反而變成限速（離線 8m 路右轉內側：切角 1.0 → 53 km/h、0.6 → 64–71）；
-- 外側則車心往中線移切角那麼多（8m 路靠右 2m：0.6 時車左緣離中線 0.5m）。
D.FILLET_MIN_RAD = DEG20
D.FILLET_SMALL_RAD = 10 * PI / 180
D.FILLET_SMALL_CUT_M = 0.6
-- 剛出彎的小折角（1235，卡 #771，2026-12-31 使用者裁定只補這種）：FILLET_TINY_RAD..FILLET_SMALL_RAD 的折角，往回 FILLET_TINY_BACK_M
-- 內遇到的第一個 ≥FILLET_SMALL_RAD 折角和它同方向才建弧。只留頂點時前饋在彎的弧尾就收掉、方向盤到折點才打，出彎加速中的車被甩到
-- 彎外（正式服 16 次貼上路燈／樹）。單獨的小折角照舊不補（全部補要多動兩倍多的地方）。BACK_M 量頂點到頂點＝弧尾後 25 m＋前一個弧自己
-- 佔掉的切線長約 12 m；不量真的弧尾：前一個角在滑動窗起點之前時沒有建弧，新舊兩窗會判得不同。
-- 半徑夾在 [R_MIN, R_MAX]：更小會變成限速，寧可留頂點；更大只是多吃輸出點數。
D.FILLET_TINY_RAD = 4 * PI / 180
D.FILLET_TINY_BACK_M = 37
D.FILLET_TINY_R_MIN = 75
D.FILLET_TINY_R_MAX = 130
-- 90°→100°（2026-09-02 s013 定罪：vanilla 折線量化讓路口折角 90.9°，舊上限
-- 90° 整數判為「>90° 急折」→ 不建弧、保留折點爬行；F350（rMin 4.3）根本轉不出
-- 折點，pure pursuit 切內 1m 撞進路口內側圍籬）。弧能不能建仍由 band／臂長閘門
-- 決定，這裡只放過量化噪音；真正的急折（120°、U-turn）照樣保留折點。
D.FILLET_MAX_RAD = 100 * PI / 180
D.FILLET_SEGMENT_SHARE = 0.45  -- two adjacent corners therefore consume <=90%
D.ROAD_EDGE_MARGIN = 0.4
D.FILLET_ANGLE_MAX_RAD = 2 * PI / 180
-- 容量：一窗最多 256 個 source 點參與圓角展開，這一窗最多輸出 2048 點。
-- 0927 正式服長路線定罪：超過 source 上限不能整條放棄圓角；原始尾段逐點保留，
-- 角度合格者標 fallback。尾段每點只加一點、不裁遠端；建構仍 O(輸出)。
-- 1009 128／1024→256／2048：0.25.0 建線 21/77 次帶 filletReason=capacity，12.8 km 路線第 140／141 點的 48° S 錯位
-- 成了無弧頂點、7.2m 卡車 12 km/h 擦路邊物。同路線實機（單機）：圓角 35→70、退化頂點 26→1；單幀建構 47→72 ms、
-- 剖面點 1054→2043、背景重建 37–52→93–99 ms（分幀，最長幀 37.7→43.2 ms、幀時 p50 不變）。短路線不受影響。
-- 1108c 起窗會跟著車滑（buildFilletPath 的 emitFrom、Driver 的 Drive.filletSlide）：Real USA 這類長路線不再只有前 256 點有弧。
D.FILLET_SOURCE_MAX = 256
D.FILLET_OUTPUT_MAX = 2048
D.FILLET_ARC_MAX = 64
D.FILLET_FIT_ITERS = 4
D.SEG_LINE = 0
D.SEG_ARC = 1
D.SEG_FALLBACK = 2

D.DODGE_STATIC = 1
D.DODGE_VEHICLE = 2
D.DODGE_STATIC_CAP = 160
D.DODGE_VEHICLE_CAP = 20
D.DODGE_SQUEEZE_CAP = 12

function D.finite(n)
    return type(n) == "number" and n * 0 == 0
end

-- 軟避讓採集與選縫共用同一個窗；遠處屍堆不能擠掉近端64點額度。
function D.softLookahead(speedKmh)
    if not D.finite(speedKmh) then return D.SOFT_LOOKAHEAD_M end
    return math.min(D.PERCEPTION_HARD_MAX_M,
        math.max(D.SOFT_LOOKAHEAD_M, math.abs(speedKmh) / 3.6 * D.SOFT_LOOKAHEAD_S))
end

-- 本幀世界查詢額度（整數）：幀時 ≤16.7ms 為 SCAN_BUDGET_BASE；更慢就按幀時比例放大、最多 SCALE_MAX 倍。
-- 非有限或非正幀時（session 首輪還沒有樣本）回基準額度。
function D.scanBudget(frameMs)
    local k = 1
    if D.finite(frameMs) and frameMs > D.SCAN_BUDGET_REF_FRAME_MS then
        k = frameMs / D.SCAN_BUDGET_REF_FRAME_MS
        if k > D.SCAN_BUDGET_SCALE_MAX then k = D.SCAN_BUDGET_SCALE_MAX end
    end
    return math.floor(D.SCAN_BUDGET_BASE * k + 1e-9)
end

-- 每輪只掃得到「名目輪時內 stepsPerFrame 能走完的距離」，超過就縮實際視距；請求（玩家偏好與幾何
-- 延伸）不改。stepsPerFrame 由 Sensor 以 scanBudget(幀時)／橫向條數傳入。
-- affordableFloor（可選）＝本輪可負擔視距的下限：Sensor 以上一輪可負擔值減每輪回縮上限餵入，
-- 幀時 EWMA 突然變長時前緣不一口氣縮回（2026-09-27 正式服 33 段 eff-regress：可負擔視距一輪
-- 縮 9–33m＝前緣瞬間拉近，硬煞帳跟著崩）；代價只是那幾輪多掃幾格、輪時略長。
-- 回 (實際視距, 本輪可負擔視距)。
function D.perceptionEffective(requested, frameMs, stepsPerFrame, near, affordableFloor)
    if not D.finite(requested) then requested = D.PERCEPTION_DEFAULT_M end
    if requested > D.PERCEPTION_HARD_MAX_M then requested = D.PERCEPTION_HARD_MAX_M end
    if requested < D.PERCEPTION_MIN_EFFECTIVE_M then requested = D.PERCEPTION_MIN_EFFECTIVE_M end
    local affordable = D.PERCEPTION_HARD_MAX_M
    if D.finite(frameMs) and frameMs > 0 and D.finite(stepsPerFrame) and stepsPerFrame > 0 then
        affordable = near + stepsPerFrame * D.PERCEPTION_ROUND_MS / frameMs
        if affordable < D.PERCEPTION_MIN_EFFECTIVE_M then affordable = D.PERCEPTION_MIN_EFFECTIVE_M end
        if D.finite(affordableFloor) and affordable < affordableFloor then
            affordable = affordableFloor
            if affordable > D.PERCEPTION_HARD_MAX_M then affordable = D.PERCEPTION_HARD_MAX_M end
        end
        if affordable < requested then requested = affordable end
    end
    return requested, affordable
end

function D.distanceToSegmentSq(px, py, ax, ay, bx, by)
    local ex, ey = bx - ax, by - ay
    local den = ex * ex + ey * ey
    local t = 0
    if den > 0 then
        t = ((px - ax) * ex + (py - ay) * ey) / den
        if t < 0 then t = 0 elseif t > 1 then t = 1 end
    end
    local dx, dy = px - ax - ex * t, py - ay - ey * t
    return dx * dx + dy * dy
end
function D.rawBandContains(rawPts, rawWidths, src, halfW, x, y)
    if type(rawPts) ~= "table" or type(rawWidths) ~= "table"
            or not D.finite(src) or not D.finite(halfW)
            or not D.finite(x) or not D.finite(y) then return false end
    local width = rawWidths[src]
    if not D.finite(width) then return false end
    -- 帶邊 1mm 容忍：clampLane 把 lane 夾到 band 邊時，profile 點對 raw 段的距離與
    -- erode 是同一個數的兩條浮點路徑，`<=` 會依捨入方向整段路失敗（2026-09-06
    -- session-055：w=4／w=5 直路 26 秒 verifyLineReason=band → obb 18）。
    local erode = width * 0.5 - halfW - D.ROAD_EDGE_MARGIN + 1e-3
    local p = src * 2 - 1
    return erode > 1e-3 and D.finite(rawPts[p]) and D.finite(rawPts[p + 3])
        and D.distanceToSegmentSq(x, y,
            rawPts[p], rawPts[p + 1], rawPts[p + 2], rawPts[p + 3])
            <= erode * erode
end

-- The source-band union is non-convex. Splitting at the midpoint is continuous:
-- each half-chord must have both endpoints in the same convex source capsule.
function D.chordCoveredByBand(rawPts, rawWidths, sourceA, sourceB, halfW,
        x0, y0, x1, y1)
    if not (D.finite(x0) and D.finite(y0) and D.finite(x1) and D.finite(y1)) then
        return false
    end
    local mx, my = (x0 + x1) * 0.5, (y0 + y1) * 0.5
    local a0 = D.rawBandContains(rawPts, rawWidths, sourceA, halfW, x0, y0)
    local b0 = D.rawBandContains(rawPts, rawWidths, sourceB, halfW, x0, y0)
    local am = D.rawBandContains(rawPts, rawWidths, sourceA, halfW, mx, my)
    local bm = D.rawBandContains(rawPts, rawWidths, sourceB, halfW, mx, my)
    local a1 = D.rawBandContains(rawPts, rawWidths, sourceA, halfW, x1, y1)
    local b1 = D.rawBandContains(rawPts, rawWidths, sourceB, halfW, x1, y1)
    return ((a0 and am) or (b0 and bm))
        and ((am and a1) or (bm and b1))
end

-- Three-point circumcircle curvature. Collinear/degenerate triples return zero.
function D.circumcircleKappa(ax, ay, bx, by, cx, cy)
    if not (D.finite(ax) and D.finite(ay) and D.finite(bx) and D.finite(by)
            and D.finite(cx) and D.finite(cy)) then return 0 end
    local abx, aby = bx - ax, by - ay
    local bcx, bcy = cx - bx, cy - by
    local acx, acy = cx - ax, cy - ay
    local ab2 = abx * abx + aby * aby
    local bc2 = bcx * bcx + bcy * bcy
    local ac2 = acx * acx + acy * acy
    if ab2 <= EPS or bc2 <= EPS or ac2 <= EPS then return 0 end
    local cross = abx * bcy - aby * bcx
    if cross < 0 then cross = -cross end
    return 2 * cross / sqrt(ab2 * bc2 * ac2)
end

-- Conservative steering curvature reconstructed from the script's linear clamp.
function D.steeringKappa(wheelbase, delta0, deltaV, maxSpeedKmh, speedKmh)
    if not (D.finite(wheelbase) and wheelbase > 0 and D.finite(delta0) and delta0 > 0
            and D.finite(deltaV) and deltaV > 0 and D.finite(maxSpeedKmh)
            and maxSpeedKmh > 0) then return 0 end
    local v = speedKmh
    if not D.finite(v) then v = 0 end
    if v < 0 then v = -v end
    local t = v / maxSpeedKmh
    if t > 1 then t = 1 end
    local delta = delta0 + (deltaV - delta0) * t
    if delta <= 0 then return 0 end
    return tan(delta) / wheelbase
end

-- Highest speed whose linearly reduced steering clamp can supply kappa.
function D.steeringSpeedCapKmh(kappa, wheelbase, delta0, deltaV, maxSpeedKmh)
    if not (D.finite(maxSpeedKmh) and maxSpeedKmh > 0) then return 0 end
    if not D.finite(kappa) or kappa <= EPS then return maxSpeedKmh end
    if not (D.finite(wheelbase) and wheelbase > 0 and D.finite(delta0)
            and D.finite(deltaV) and delta0 >= deltaV and deltaV > 0) then return 0 end
    local deltaReq = math.atan(kappa * wheelbase)
    if delta0 == deltaV then
        if deltaReq <= delta0 then return maxSpeedKmh end
        return 0
    end
    if deltaReq >= delta0 then return 0 end
    if deltaReq <= deltaV then return maxSpeedKmh end
    local cap = maxSpeedKmh * (delta0 - deltaReq) / (delta0 - deltaV)
    if cap < 0 then return 0 end
    if cap > maxSpeedKmh then return maxSpeedKmh end
    return cap
end

-- Stanley-style cross-track term in follower steer units. Driver subtracts the
-- signed correction because positive latDev is right of the committed lane.
-- Gain and clamp happen to share 0.77; they are independent tuning limits.
-- 量綱註記：P 項 Kp·e/v（秒）、D 項 Kd·ė/v（無因次）——刻意的經驗式相加，
-- 相對權重與車速無關（純量綱一致版 Kd·ė/v² 在低速會過度阻尼）；行為由
-- test_dynamics 的 PD 契約鎖住，調參不改式。
local CROSS_TRACK_GAIN = 0.77
local CROSS_TRACK_DAMP = 0.35  -- 橫向速度阻尼（2026-09-02 前臂化補課：s026
                               -- 定罪彎中 |ld| 1.23→2.17——前臂側移與轉向
                               -- 同向後位置環失去後臂時代的天然阻尼，車帶著
                               -- 橫向速度衝過線再慢慢擺回＝「彎尾不順」。
                               -- P→PD：朝線收斂太快就提前回打）
local CROSS_TRACK_SPEED_FLOOR_MS = 2.5
local CROSS_TRACK_MAX_STEER = 0.77
-- 貼縫承諾中（1004f 起承諾線在弧上也用，選擇見 D.crossTrackGains）的增益倍率／上限（2026-09-04
-- s003@0904m 定罪「右轉不夠多」：offL 2.00 承諾、5 km/h 執行，latDev 從 −1.27 收到 −1.04 花 3 秒，steer 只用
-- 0.1-0.2（力 2-14% 權威），前角撞黑車 contact。低速下 v² 項為零、pure pursuit 對 1m 側偏只給 0.15rad 誤差，
-- 位置環是唯一能救的項；一般跟線不動（s026 調過的 0.77 保留）。
D.CROSS_TRACK_DODGE_GAIN = 3
D.CROSS_TRACK_DODGE_MAX = 2.5
-- 弧段（v4 圓角）的增益倍率／上限（2026-09-07 session-058 定罪：R≈12 左彎 12-26 km/h
-- pure pursuit 對弧上前視點的弦角一路切內 lat +1.1→−1.7 撞路燈；Follower 弧段改追切線後
-- 姿態由切線管、位置只剩 cross-track，0.77/v 在 20 km/h 只有 0.14/m。離線閉環
-- temp/exp_arc_tracking.lua：切線＋×2 切內 1.0-1.8 → 0.3-0.75m；當時 ×3 在弧上會擺——死區 0.1、沒有弧段前饋的年代，
-- 1004f 以現制重跑（scripts/exp_arc_commit.lua 三種 plant）×3 外漂與切內都更小、不擺，承諾線在弧上改用 ×DODGE）。
D.CROSS_TRACK_ARC_GAIN = 2
D.CROSS_TRACK_ARC_MAX = 1.5
function D.crossTrackSteer(latDev, speedKmh, dLatPerSec, gainScale, maxSteer)
    if not D.finite(latDev) or not D.finite(speedKmh) then return 0 end
    if not D.finite(gainScale) or gainScale <= 0 then gainScale = 1 end
    if not D.finite(maxSteer) or maxSteer <= 0 then maxSteer = CROSS_TRACK_MAX_STEER end
    local speedMs = speedKmh / 3.6
    if speedMs < 0 then speedMs = -speedMs end
    if speedMs < CROSS_TRACK_SPEED_FLOOR_MS then
        speedMs = CROSS_TRACK_SPEED_FLOOR_MS
    end
    local correction = CROSS_TRACK_GAIN * gainScale * latDev / speedMs
    if D.finite(dLatPerSec) then
        correction = correction + CROSS_TRACK_DAMP * gainScale * dLatPerSec / speedMs
    end
    if correction > maxSteer then
        correction = maxSteer
    elseif correction < -maxSteer then
        correction = -maxSteer
    end
    return correction
end

-- cross-track 增益倍率／上限的選擇（Driver stepFollow 每幀；test_follower 的承諾線弧上閉環用同一支）。回 (gainScale,
-- maxSteer)，nil＝基礎增益。
-- ×DODGE：承諾繞行中且（貼縫 crawl 或車在弧上），但不在出彎收正窗（kinkExit）——遠處爬行承諾的 pre-a 還沒接手近處
--   fallback 折點時 Follower 正朝出彎臂轉、lineLat 卻仍是來向臂上的值，×3 把它拉回來向臂、兩項抵消成 st≈0 直撞外側
--   （2026-09-27 正式服 SemiBox 片段，oracle 逐樣本重播定罪）。承諾線在弧上（巡航檔也算，1004f）：弧段前饋照設計欠轉
--   （Follower CURVE_FF_FRAC），穩態外漂全靠位置環收，×ARC 在減速中跟不上 yaw 增益的變化（E2E f1004e dixie9050w：R≈40
--   弧外側 0.2m 的 pre-a 線、48→22 km/h 外漂到 0.5m 擦路邊物）。離線 scripts/exp_arc_commit.lua (B)：外漂 0.30→0.23
--   （減速）、0.44→0.38（45 km/h）；前饋偏大的高增益 plant 切內 0.79→0.68、0.60→0.46；其餘切內增加 ≤0.06，不擺。
-- ×ARC：車在弧上（理由見 CROSS_TRACK_ARC_GAIN），或 arcLike——殭屍軟縫側移中（0925p E2E road MAX：110 km/h 車身只
--   橫移 1.4 m/s；隨車速再放大至 ×5 實測更差，兩輪 15／18 撞）、回線精確線非 hold（1002p；正式服 0.17.0 起步斜 0.37 rad
--   回線 25 km/h 衝過期望線 1.1m，切線追蹤把姿態誤差歸零後位置只剩 0.77/v＝2 秒收不回；離線 temp/exp_return_gain.lua
--   過衝 0.91→0.66m、線後偏 >0.3m 的時間 3.6→2.0 秒）。
-- 弧上往彎外偏（1012d，D.arcOutwardScale）：不承諾、不在軟縫／回線時再乘外漂倍率。latDev／fstate 不給＝不加權。
function D.crossTrackGains(dodging, crawl, curveHard, kinkExit, arcLike, latDev, fstate)
    local k = D.arcOutwardScale(latDev, fstate, curveHard and not dodging and not arcLike)
    if dodging and (crawl or curveHard) and not kinkExit then
        return D.CROSS_TRACK_DODGE_GAIN, D.CROSS_TRACK_DODGE_MAX
    end
    local gain, maxSteer = nil, nil
    if curveHard or arcLike then gain, maxSteer = D.CROSS_TRACK_ARC_GAIN, D.CROSS_TRACK_ARC_MAX end
    if k > 1 then gain = (gain or 1) * k end
    return gain, maxSteer
end

-- 弧上外漂的位置環倍率（1012d；正式服 0.28.x contact ≥10 km/h 22 件裡 9 件是左彎靠右（外側車道）40–80 km/h 弧上到出彎外漂
-- 0.6–1.1m 擦路邊樹與路燈，落後守門 arm 只早 0.3–0.5 秒）：弧段前饋照設計欠轉（Follower CURVE_FF_FRAC／FF_HI.frac，2026-09-08
-- 裁定由位置環補），缺口的側向加速度 ∝ (1−frac)·v²κ，cross-track 的回正加速度 ≈ G·K·e 與車速無關——穩態外漂 ∝ v²κ，
-- 同一個彎開越快偏越多。車在弧上往彎外偏（latDev 與轉向反號）時，增益乘 v²κ／CROSS_TRACK_OUT_REF（夾 CROSS_TRACK_OUT_MAX）；
-- 只加往外那一側：越過期望線往內就回原增益。兩個退場（離線閉環 test_follower「1006：出弧殘餘轉角」(3) 定的，沒有就把出彎切內
-- 0.40 推到 0.74）：①倍率乘弧段前饋的 ramp（進弧爬升、出弧收尾同一個 lead）——收尾段照樣加權，yaw 滯後讓修正帶過出口、
-- 出彎往內甩；②行駛線需求超過 Follower 側向預算 latSafe 時線性退回，到 CROSS_TRACK_OUT_OVER 倍歸 1——超速入彎是抓地域，
-- 加權只會把 yaw 堆到出口。v²κ（行駛線曲率 1/(R∓l)）、轉向方向、ramp 由 Follower arcFeedForward 記在 fstate.xtDem／xtTurn／
-- xtRamp。arc＝車在弧上且不在承諾／軟縫／回線。回倍率（1＝不加權），同時記在 fstate.xtOut（遙測 xto）。
D.CROSS_TRACK_OUT_REF = 2      -- m/s²
D.CROSS_TRACK_OUT_MAX = 4
D.CROSS_TRACK_OUT_OVER = 1.3
function D.arcOutwardScale(latDev, fstate, arc)
    if type(fstate) ~= "table" then return 1 end
    local k, turn, dem, ls = 1, fstate.xtTurn, fstate.xtDem, fstate.latSafe
    if arc and turn ~= nil and D.finite(latDev) and latDev * turn < 0 and D.finite(dem) then
        local fade = fstate.xtRamp or 1
        if D.finite(ls) and ls > 0 and dem > ls then
            local o = (D.CROSS_TRACK_OUT_OVER - dem / ls) / (D.CROSS_TRACK_OUT_OVER - 1)
            fade = fade * (o > 0 and o or 0)
        end
        local r = dem / D.CROSS_TRACK_OUT_REF
        if r > D.CROSS_TRACK_OUT_MAX then r = D.CROSS_TRACK_OUT_MAX end
        if r > 1 and fade > 0 then k = 1 + (r - 1) * fade end
    end
    fstate.xtOut = k
    return k
end

-- 車身 yaw 率限制（0928a，ESC 式；0.13.1 正式服片段 >3 rad/s 自轉 24 次，0.13.0 只有 2 次）：側推是施在
-- 車頭的外力、不受前輪轉角限制，目標點突然跳到 90° 外（Z 字短 jog 放行下一臂、窄出口繞行線、大弧調頭）
-- 時 steer 飽和，0.2 秒內自轉 6–9 rad/s（clip-06 SmallCar 18 km/h、clip-04 GTR 大弧調頭、
-- clip-08 窄出口繞行）。量到的 yaw 率（Driver 以 ≥TUNE.ESC_WINDOW_MS 視窗量）超過「運動學 v/rMin 與
-- 抓地 safeLat/v 的較小者 ×MARGIN＋FLOOR」時，同向 steer 依超出量線性收掉（兩倍上限歸零）；反向（修正自轉）
-- 不受限（呼叫端判）。耦力原地調頭不經此限。Driver Drive.yawGovern 每幀與 test_follower 閉環共用這一支。
-- 回同向 steer 的保留比例（1＝不限）；yawRate rad/s、v m/s。
-- turnR（1006）：≤90° fallback 折點放行後、出彎收正前（Follower state.kinkTurnR，呼叫端只在 kinkExitS 有值時傳）。
-- 放行點就是半徑 turnR 圓角的切點，車該走的就是這個圓：上限＝v/turnR、不加 MARGIN／FLOOR，超出 1/ESC_KINK_SLOPE
-- 收光。一般上限在低速幾乎全是 FLOOR：語料放行後 yaw 峰值對 v/rMin 在 20 km/h 以上 1.4 倍、10 km/h 以下 2–5 倍，
-- 越慢切得越深（正式服 1004g clip-09 SemiTruck_mil 22 km/h 放行 yr 1.93＝1.6 倍，撞內角物體）。
D.ESC_MARGIN = 1.3
D.ESC_FLOOR_RADS = 0.3
D.ESC_KINK_SLOPE = 5
function D.escScale(yawRate, v, rMin, safeLat, turnR)
    local ar = yawRate < 0 and -yawRate or yawRate
    if D.finite(turnR) and turnR > 0 then
        local allow = v / turnR
        if ar <= allow then return 1 end
        local k = 1 - D.ESC_KINK_SLOPE * (ar / allow - 1)
        if k < 0 then k = 0 end
        return k
    end
    if not D.finite(rMin) or rMin < 0.5 then rMin = 5 end
    local allow = v / rMin
    if D.finite(safeLat) and safeLat > 0 and v > 0.1 and safeLat / v < allow then allow = safeLat / v end
    allow = allow * D.ESC_MARGIN + D.ESC_FLOOR_RADS
    if ar <= allow then return 1 end
    local k = 2 - ar / allow
    if k < 0 then k = 0 end
    return k
end

local ASSIST_MAX_RATIO = 0.2   -- 0.15→0.2（2026-09-02 使用者裁定「推力要增加」）
local ASSIST_GAP_MIN_KMH = 1   -- 3→1（2026-09-02 質量等比評估：實測 ratio 只用到
local ASSIST_GAP_FULL_KMH = 6  -- 0.056/上限 0.225——瓶頸是斜坡不是上限；低速差
                               -- 6 km/h 即滿載，rough 卡住救援提前到位）
local ASSIST_SPEED_MAX_KMH = 25
-- 越野／繞行推力補償（2026-09-01 使用者裁定：「車子如果在非道路上，自動駕駛
-- 可以提供推力，協助早點回到正確道路上；包括繞行的時候，可以用推力幫助加速
-- 通過，才不會有卡住的情況」）。
-- offroadEff＝VehicleScript.getOffroadEfficiency（VehicleScript.java:2002-2003，
-- 值域 (0,10]，1 是標定越野能力）。rough 情境一律保底 ×BASE（普通車草地也掉
-- 牽引），效率更低的車取 1/eff，上限 ×MAX。讀不到（nil／非法）＝保底 BASE
-- （rough 已由呼叫端確認為事實，fail-safe 方向仍是「不亂放大」）。
D.ASSIST_OFFROAD_MAX = 6     -- 4→5→6（2026-09-04 三次上調「非道路推力再稍微增加一點點」）
D.ASSIST_OFFROAD_BASE = 3    -- 2→2.5→3：rough 保底增幅（疊乘重車超線性 massScale
                             -- 後，2600kg 重車草地滿載可達 ratio×mass×6×2）
function D.assistOffroadScale(offroadEff)
    local scale = D.ASSIST_OFFROAD_BASE
    if D.finite(offroadEff) and offroadEff > 0 then
        local byEff = 1 / offroadEff
        if byEff > scale then scale = byEff end
    end
    -- BASE ≥ 1 且只會被 1/eff 抬高：下限 1 由 BASE 保證，無需再夾
    if scale > D.ASSIST_OFFROAD_MAX then return D.ASSIST_OFFROAD_MAX end
    return scale
end
-- offroadScale 由呼叫端以 assistOffroadScale 導出；on-road 傳 nil／1 即原行為。
-- 上限一併放大（否則補償只是把已經飽和的比例再乘一次，等於沒補）。
-- speedMaxKmh（選填，0928m）：推力的車速上限，預設 ASSIST_SPEED_MAX_KMH（路面上引擎本來推得動）；
-- 真的在路外時呼叫端放寬——引擎推力在路外乘「檔位遞減×0.6×越野效率」（CarController.java:310-319），
-- 高檔位損失更多，25 以上不補就是「一出路面就掉速」。
function D.longitudinalAssistRatio(speedKmh, targetKmh, offroadScale, speedMaxKmh)
    if not (D.finite(speedMaxKmh) and speedMaxKmh > 0) then speedMaxKmh = ASSIST_SPEED_MAX_KMH end
    if not D.finite(speedKmh) or not D.finite(targetKmh)
            or speedKmh < 0 or targetKmh <= speedKmh + ASSIST_GAP_MIN_KMH
            or speedKmh >= speedMaxKmh then return 0 end
    local ratio = (targetKmh - speedKmh - ASSIST_GAP_MIN_KMH)
        / (ASSIST_GAP_FULL_KMH - ASSIST_GAP_MIN_KMH)
    if ratio > 1 then ratio = 1 end
    local scale = offroadScale
    if not D.finite(scale) or scale < 1 then scale = 1
    elseif scale > D.ASSIST_OFFROAD_MAX then scale = D.ASSIST_OFFROAD_MAX end
    return ASSIST_MAX_RATIO * ratio * scale
end


function D.curveSpeedCapKmh(kappa, aLat, wheelbase, delta0, deltaV, maxSpeedKmh)
    if not (D.finite(maxSpeedKmh) and maxSpeedKmh > 0) then return 0 end
    if not D.finite(kappa) or kappa <= EPS then return maxSpeedKmh end
    if not D.finite(aLat) or aLat <= 0 then return 0 end
    local cap = 3.6 * sqrt(aLat / kappa)
    local steer = D.steeringSpeedCapKmh(kappa, wheelbase, delta0, deltaV, maxSpeedKmh)
    if steer < cap then cap = steer end
    if cap > maxSpeedKmh then cap = maxSpeedKmh end
    if cap < 0 then cap = 0 end
    return cap
end

-- D = v*tau + v^2/(2*aBrake) + halfL + 2.
function D.stoppingDistance(vMs, tau, aBrake, halfL)
    if not D.finite(vMs) then vMs = 0 end
    if vMs < 0 then vMs = -vMs end
    if not D.finite(tau) or tau < 0 then tau = 0 end
    if not D.finite(halfL) or halfL < 0 then halfL = 0 end
    if not D.finite(aBrake) or aBrake <= 0 then return halfL + 2 end
    return vMs * tau + vMs * vMs / (2 * aBrake) + halfL + 2
end

function D.visibilityCapKmh(visibleAhead, tau, aBrake, halfL)
    if not D.finite(visibleAhead) or visibleAhead <= 0
            or not D.finite(aBrake) or aBrake <= 0 then return 0 end
    if not D.finite(tau) or tau < 0.5 then tau = 0.5 end
    if not D.finite(halfL) or halfL < 0 then halfL = 0 end
    -- 與 approachCapKmh 同一條式（出口速 0）；房間 ≤ 0 那邊回 exit＝0
    return D.approachCapKmh(visibleAhead - halfL - 2, 0, tau, aBrake)
end

-- 前緣停滯保持帽（2026-09-27 正式服 visibility 硬煞定罪；Driver 的 Drive.visibilityCaps 用在巡航帳）：
-- 回最大 v（km/h）：若可視前緣從現在起停住 hold 秒、期間只能以 coast 滑行，停滯結束時實速
-- 仍不超過硬煞帳 visibilityCapKmh(ahead − v·hold + coast·hold²/2, tau, aHard, halfL)；
-- 滑行途中就停住則只要求停點不越過前緣緩衝。hold≤0 退化成硬煞帳本身。
-- 可行性對 v 單調（v 越小停滯後剩的距離越多、速度越低），二分 14 次（誤差 < 上限/16384）。
function D.visibilityHoldCapKmh(visibleAhead, tau, aHard, halfL, coast, hold)
    local hi = D.visibilityCapKmh(visibleAhead, tau, aHard, halfL) / 3.6
    if not D.finite(hold) or hold <= 0 or hi <= 0 then return hi * 3.6 end
    if not D.finite(coast) or coast < 0 then coast = 0 end
    if not D.finite(halfL) or halfL < 0 then halfL = 0 end
    local lo = 0
    for _ = 1, 14 do
        local v = (lo + hi) * 0.5
        local ok
        if coast > 0 and v <= coast * hold then
            ok = visibleAhead - v * v / (2 * coast) >= halfL + 2
        else
            local dT = visibleAhead - v * hold + coast * hold * hold * 0.5
            ok = v - coast * hold <= D.visibilityCapKmh(dT, tau, aHard, halfL) / 3.6
        end
        if ok then lo = v else hi = v end
    end
    return lo * 3.6
end

-- 接近某個限速區的最高進入速（2026-09-02 s064 定罪：舊制「進入 slowZone 就整段
-- 套繞行帽」用 safeCoast（0.6 m/s² 純滑行）算 slowZone，43 km/h 下 slowZone
-- ≈118m ⇒ 繞行縫還在 20m 外車就被壓到 4 km/h；而且門檻是二值的，車一減速
-- slowZone 就縮、帽解除、又加速、又套帽——自激震盪，平均掉到 4 km/h 爬完整段）。
-- 這裡回「距離 distance 之後要降到 exitKmh，現在最多能開多快」：
--   distance = v*tau + (v² − exit²)/(2a)  ⇒  v = −a·tau + √((a·tau)² + exit² + 2a·d)
-- 單調、無門檻、exit=0 時退化成 visibilityCapKmh 的同一式。
function D.approachCapKmh(distance, exitKmh, tau, aBrake)
    if not D.finite(exitKmh) or exitKmh < 0 then exitKmh = 0 end
    if not D.finite(aBrake) or aBrake <= 0 then return exitKmh end
    if not D.finite(distance) or distance <= 0 then return exitKmh end
    if not D.finite(tau) or tau < 0 then tau = 0 end
    local exit = exitKmh / 3.6
    local at = aBrake * tau
    local v = -at + sqrt(at * at + exit * exit + 2 * aBrake * distance)
    if v < exit then v = exit end
    return v * 3.6
end
-- Full-speed is an all-true proof. Reasons are interned literals, not allocations.
-- sweep 檢查排在 arc/band 之前：煞停視界內的世界掃掠真命中必須歸因 "sweep"
--（近場警戒帽 18，ungatedCapKmh），不得被同幀的證明距離不足搶先改名成
-- "arc"（90% 比例檔）——近場實體障礙與證明品質是不同風險等級（2026-09-01）。
function D.fullSpeedGate(sensorReady, fresh, brakeLoaded, corridorClear, obbClear,
        track, returnDone, aligned, progressHealthy, arcVerified, bandVerified, worldVerified)
    if sensorReady ~= true then return false, "sensor" end
    if fresh ~= true then return false, "stale" end
    if brakeLoaded ~= true then return false, "visibility" end
    if corridorClear ~= true then return false, "corridor" end
    if obbClear ~= true then return false, "obb" end
    if track ~= true then return false, "state" end
    if returnDone ~= true then return false, "return" end
    if aligned ~= true then return false, "align" end
    if progressHealthy ~= true then return false, "progress" end
    if worldVerified ~= true then return false, "sweep" end
    if arcVerified ~= true then return false, "arc" end
    if bandVerified ~= true then return false, "band" end
    return true, "clear"
end


-- 繞行解析 cap（curve/space 假 0 族）的抬升下限（2026-09-02 使用者「繞行速度
-- 再快一點」）：比 MIN_EXEC 高一檔——這些是解析公式的量化假 0，不是真物理
-- 極限；世界掃掠終審把關、contact fail-closed 兜底。
D.DODGE_CAP_FLOOR_KMH = 15   -- 12→15（2026-09-02 s008 剖析：curve FLOOR 主導
                             -- 12-14.7 km/h 全程順跑無 contact＝還有餘裕）
-- 最低可執行速度（2026-09-01 階段 2 首步，codex 契約）：引擎 regulator 是
-- bang-bang（throttle 固定 0.5、超速斷油掛 N，CarController.java:240-245、522），
-- (0, 8) km/h 的目標物理上執行不出來——只會蠕動或誤觸卡死監督。
-- 不變式：powered command 必須是 0 或 ≥ MIN_EXEC。可視上限低於 MIN_EXEC
-- 時歸 WAIT（該停就停），不准用 max() 抬高安全證明。
D.MIN_EXEC_KMH = 8
-- 硬煞門檻（2026-09-04 GitHub issue #1/#2 定罪）：forceBrake 是引擎的 1 秒閂鎖
-- （BaseVehicle.setForceBrake 只寫時戳 :9899-9901；CarController.updateControls
-- :973-977 在 dt<1000 內每幀強制 brake=true，control_Braking :519-528 煞車力 ×13
-- 並掛 N，**無取消 API**），telemetry 每次觸發 minWheelSkid 掉到 0.06＝鎖輪。
-- 舊門檻「實速 > cap + 0.5 km/h」低於致動器自身雜訊：regulator 命令整數化 0.5
-- ＋bang-bang 供油漣漪 ~1＋進弧瞬間 cap 下降而實速沿 coast 包絡追蹤落後 ~0.7
-- ≈ 2.2 km/h——彎道入口必觸發、鎖輪一秒失去側向抓地（issue #2 撞分隔島的可信
-- 機制；0903c s005/s007/s010 超 0.6-0.8 即鎖輪實錄）。門檻以下走 applySpeed
-- （regulator 目標 ≤ cap＝斷油滑行、檔位保留）。安全帳：curve 超 6% → 側向
-- 加速 1.12×，latSafe 3.5 下 3.9 m/s²，遠低於 prior 5.3；visibility 65 km/h
-- 超 4 km/h 多 ~5.6m 煞停距，落在 stoppingDistance 的 v·tau（0.5s ≈ 9m）＋
-- halfL+2 緩衝內；blocked／contact／return／arrive 不經此門檻。
D.HARD_BREACH_MIN_KMH = 3
D.HARD_BREACH_RATIO = 0.06
-- 回「超過此實速才 forceBrake」的門檻速（km/h）。非有限／負 cap 回 0＝
-- 任何實速都算 breach（fail-closed；呼叫端另有 finite(cap) 前置檢查）。
function D.hardBreachKmh(capKmh)
    if not D.finite(capKmh) or capKmh < 0 then return 0 end
    local margin = capKmh * D.HARD_BREACH_RATIO
    if margin < D.HARD_BREACH_MIN_KMH then margin = D.HARD_BREACH_MIN_KMH end
    return capKmh + margin
end
-- blocked 煞停判距（2026-09-01 s045/s051 兩輪遙測定罪）：route 繞遠／橫偏時
-- 投影弧長虛高（s045 弧長差 1m、世界實距 18m，25m 外停死）；點雲成員資格
-- 也不可用弧長——blockS 是「判 blocked 那輪快照」的弧長、hardS 是當前快照
-- 的弧長，車一移動兩基準就脫節（s051 members=0 → 永遠退弧長）。權威判準＝
-- 車到「群最近擋線點」（呼叫端 blocked 時解析並存於 blockHitX/Y）的世界
-- 歐氏距離；座標缺失才退投影弧長差。
-- 輸入不可信時回 true（fail-closed 煞停，與 contact 同語意）。
-- 第二回傳＝世界距離（座標路徑才有，退弧長時 nil）——telemetry 用。
function D.blockedNear(blockS, sNow, stopDist, vx, vy, hitX, hitY)
    if not D.finite(blockS) or not D.finite(stopDist) then return true end
    if D.finite(hitX) and D.finite(hitY)
            and D.finite(vx) and D.finite(vy) then
        local dx, dy = hitX - vx, hitY - vy
        local d2 = dx * dx + dy * dy
        return d2 <= stopDist * stopDist, sqrt(d2)
    end
    if not D.finite(sNow) then return true end
    return sNow >= blockS - stopDist
end

-- 意圖分類（2026-09-01 架構重構階段 1，codex＋Grok 對抗審共識）：八輪實機
-- 衝突的共同根因是「十幾個 cap 依序 min()，監督層再拿結果數字反推該走/該停
-- /卡死」——速度數字承擔了它表達不了的語意。這裡把語意抽成顯式意圖，
-- 優先序第一命中、interned 字串、零 table（比照 fullSpeedGate）。
-- 契約：
--   STOP    = 車身接觸／已到站／動力學失效——必須零速。
--   RECOVER = 恢復鏈進行中（unstick/settle/gear-reset/recover）。
--   ROTATE  = 調頭姿態（follower rotating）——visibility/blocked 的路線
--             前向語意不適用（幾何盲區），不得把它降級成 WAIT。
--   WAIT    = 合法停等（blockedStop/followHold/returnHold/可視歸零）——
--             預算計時歸 WAIT 全體，不逐旗標各自為政。
--   CRAWL   = 保守爬行（squeeze/首輪掃描前/return-unsafe/感知未就緒）。
--   GO      = 正常跟線；cap min() 只該修飾 GO/CRAWL 的數字。
-- 階段 1 僅 shadow（telemetry 驗證分類），不接管行為；階段 2 才由意圖
-- 驅動 demand／wait-budget／MIN_EXEC。
function D.classifyIntent(currentBlocked, reached, dynamicsFault,
        recovering, rotating, blockedStop, followHold, returnHold,
        visibilityCapKmh, squeeze, warm, returnUnsafe, sensorReady)
    if currentBlocked == true or reached == true or dynamicsFault == true then
        return "STOP"
    end
    if recovering == true then return "RECOVER" end
    if rotating == true then return "ROTATE" end
    if blockedStop == true or followHold == true or returnHold == true
            or (D.finite(visibilityCapKmh)
                and visibilityCapKmh < D.MIN_EXEC_KMH) then
        -- 可視上限低於最低可執行速度＝執行不出的減速要求＝該停等；
        -- 不准抬 target 蓋過煞停證明（codex 契約）。
        return "WAIT"
    end
    if squeeze == true or warm == true or returnUnsafe == true
            or sensorReady ~= true then
        return "CRAWL"
    end
    return "GO"
end

-- 停等預算的「真進度」判準（2026-09-01 階段 2 主體 1，codex 契約）。
-- 舊制 waitSince 的重置條件是「任一 1m 世界位移／10° yaw／route cutover／
-- recover 循環」，於是同一個未解決僵局可以無限續命——實測 40s+ 乾等後才
-- 紅字。真進度只有三種，且必須與當下意圖相稱：
--   ROTATE  → 角誤差收斂（原地轉的沿線 s 沒有意義）
--   RETURN  → 橫向偏差收斂（回線中沿線前進不代表回到車道）
--   其餘    → 沿線淨前進（TRACK：真的往目標走了一段）
-- ds／dLat／dErr 一律是「相對本 episode 錨點的改善量」（呼叫端先取絕對值
-- 再相減），非有限值一律不算進度＝fail-closed（寧可交還玩家不可假續命）。
D.WAIT_PROGRESS_M = 10
D.WAIT_CONVERGE_M = 0.5
D.WAIT_CONVERGE_RAD = 8.7266462599716e-2 -- 5°
function D.waitProgressed(rotating, returnActive, ds, dLat, dErr)
    if rotating == true then
        return D.finite(dErr) and dErr >= D.WAIT_CONVERGE_RAD
    end
    if returnActive == true then
        return D.finite(dLat) and dLat >= D.WAIT_CONVERGE_M
    end
    return D.finite(ds) and ds >= D.WAIT_PROGRESS_M
end

-- 只有「近場未知」才配警戒帽：sensor 未 ready、車身 OBB 接觸不確定、世界掃掠
-- 證明缺失。其餘 gate 失敗走比例檔——2026-09-01 三模型對抗審定案（Grok #1
-- blocker）：stale／visibility／corridor 一律打固定地板會覆蓋 stepFollow 已經
-- 算好的連續 visibilityCapKmh（快照年齡已由 tau 膨脹反映在該 cap 裡），Sport
-- 70＋潮濕/重車下 brakeLoaded 幾乎永久失敗＝空直路被鎖死。visibility 的真正
-- 防線是連續煞停證明與 breach forceBrake，不是這裡的固定地板。
-- MAX保留既有低速／姿態帽，不再為了「嚴格更低」重複折扣成10.8或4.5。
-- 舒適風格原策略不變；一般證明缺口仍走90%，未知近場仍限18。
-- 0924c 起不再有固定 80 上限：速度本身的安全由連續 visibility／curve／繞行帽負責，
-- 固定天花板只會讓 MAX 檔在證明短暫缺口時掉到 80（正式服 MAX 檔被壓在 80 以下的來源之一）。
local UNGATED_RATIO = 0.9
local UNGATED_NEAR_CAP_KMH = 18
function D.ungatedCapKmh(fullTarget, reason, alignmentCap, brisk)
    if not D.finite(fullTarget) or fullTarget < 0 or type(reason) ~= "string" then
        return 0, "dynamics-invalid"
    end
    if fullTarget == 0 then return 0, reason end
    local cap
    if reason == "sensor" or reason == "obb" or reason == "sweep" then
        cap = UNGATED_NEAR_CAP_KMH
    elseif reason == "align" and D.finite(alignmentCap) and alignmentCap >= 0 then
        cap = alignmentCap
    else
        cap = fullTarget * UNGATED_RATIO
        if brisk and cap < 12 then cap = fullTarget < 12 and fullTarget or 12 end
    end
    if cap < 0 then cap = 0 end
    if cap >= fullTarget then cap = brisk and fullTarget or fullTarget * UNGATED_RATIO end
    return cap, reason
end

function D.lowerHardCap(currentCap, currentReason, candidateCap, candidateReason)
    if not D.finite(currentCap) or currentCap < 0
            or not D.finite(candidateCap) or candidateCap < 0
            or type(currentReason) ~= "string" or type(candidateReason) ~= "string" then
        return 0, "dynamics-invalid", false
    end
    if currentReason == "dynamics-invalid" then return 0, currentReason, false end
    if candidateCap <= currentCap then return candidateCap, candidateReason, true end
    return currentCap, currentReason, true
end

-- A non-gated line remains proportional to its measured alignment error; the
-- ALIGN_HOLD_MS settle window uses 85% rather than reintroducing a fixed 70km/h ceiling.
-- 1014h：已在門檻內（航向 ≤ ALIGN_HEADING_RAD、偏差 ≤ latTol，ratio＝1）只是在等 ALIGN_HOLD_MS 時不套 85%（gate 仍關、
-- 照 ungatedCapKmh 的檔位比例）；85% 只留給落在遲滯帶、還沒 settle 的姿態。
function D.alignmentCapKmh(targetKmh, headingError, latDev, latTol, settled)
    if not D.finite(targetKmh) or targetKmh <= 0 then return 0 end
    local ah = headingError
    if not D.finite(ah) then ah = PI end
    if ah < 0 then ah = -ah end
    local al = latDev
    if not D.finite(al) then al = 99 end
    if al < 0 then al = -al end
    if not D.finite(latTol) or latTol <= 0 then latTol = 0.5 end
    local ratio = 1
    if ah > D.ALIGN_HEADING_RAD then ratio = D.ALIGN_HEADING_RAD / ah end
    if al > latTol then
        local lr = latTol / al
        if lr < ratio then ratio = lr end
    end
    if settled ~= true and ratio < 1 and ratio > 0.85 then ratio = 0.85 end
    if ratio < 0.2 then ratio = 0.2 end
    local cap = targetKmh * ratio
    -- 地板無條件化（2026-09-01 s060/s062）：舊版只在 targetKmh>12 時地板，
    -- target 已被彎剖面壓到 ≤12 再乘 ratio 會出 2-4 km/h——引擎 regulator
    -- 是 bang-bang（throttle 固定 0.5，CarController.java:240-245），這種目標
    -- 執行不出來＝蠕動或僵住（調頭 12×0.2=2.4 恆停）。正常玩家姿態再歪也
    -- 保持怠速爬行邊走邊修，不會停下來等姿態變好。
    if cap < 12 then cap = targetKmh < 12 and targetKmh or 12 end
    if cap > targetKmh then cap = targetKmh end
    return cap
end

-- cmdV is m/s, cmdA is m/s^2. Normal steps use jerk-bounded trapezoidal
-- integration and start unwinding at a^2/(2j), so they never cross desiredV.
function D.jerkCommand(cmdV, cmdA, desiredV, dt, aDrive, aBrake, jMax, hardCapV, hardReason)
    if not D.finite(cmdV) or cmdV < 0 or not D.finite(cmdA)
            or not D.finite(desiredV) or desiredV < 0
            or not D.finite(dt) or dt <= 0
            or not D.finite(aDrive) or aDrive < 0
            or not D.finite(aBrake) or aBrake < 0
            or not D.finite(jMax) or jMax <= 0 then
        return 0, 0, "dynamics-invalid"
    end
    if dt > 0.25 then dt = 0.25 end
    local dv = desiredV - cmdV
    local dir = dv >= 0 and 1 or -1
    local distance = dv
    if distance < 0 then distance = -distance end
    local alongA = cmdA * dir
    local aReq = dir > 0 and aDrive or -aBrake
    if distance <= EPS then
        aReq = 0
    elseif alongA > 0 and alongA * alongA / (2 * jMax) >= distance then
        aReq = 0
    end
    local daMax = jMax * dt
    local da = aReq - cmdA
    if da > daMax then da = daMax elseif da < -daMax then da = -daMax end
    local nextA = cmdA + da
    if nextA > aDrive then nextA = aDrive elseif nextA < -aBrake then nextA = -aBrake end
    local nextV = cmdV + (cmdA + nextA) * 0.5 * dt
    local crossed = (dir > 0 and nextV > desiredV) or (dir < 0 and nextV < desiredV)
    if crossed then
        local lastA = 2 * (desiredV - cmdV) / dt - cmdA
        local lo, hi = cmdA - daMax, cmdA + daMax
        if lastA >= lo and lastA <= hi and lastA <= aDrive and lastA >= -aBrake then
            nextA, nextV = lastA, desiredV
        else
            return desiredV, 0, "landing"
        end
    end
    if nextV < 0 then nextV, nextA = 0, 0 end
    if D.finite(hardCapV) and hardCapV >= 0 and nextV > hardCapV then
        return hardCapV, 0, type(hardReason) == "string" and hardReason or "hard"
    elseif hardCapV ~= nil and (not D.finite(hardCapV) or hardCapV < 0) then
        return 0, 0, "dynamics-invalid"
    end
    return nextV, nextA, nil
end

function D.shiftLength(deltaL, speedMs, aLat, kSteer, halfL, jLat)
    if not D.finite(deltaL) then return 0, 0, 0, 0 end
    if deltaL < 0 then deltaL = -deltaL end
    if not D.finite(speedMs) or speedMs < 0 then speedMs = 0 end
    if not D.finite(halfL) or halfL < 0 then halfL = 0 end
    if not D.finite(jLat) or jLat <= 0 then jLat = D.LATERAL_JERK_MAX end
    local base = 2 * halfL
    if base < 2 then base = 2 end
    if deltaL <= EPS then return base, 0, 0, 0 end
    if not D.finite(aLat) or aLat <= 0 or not D.finite(kSteer) or kSteer <= 0 then
        return 0, 0, 0, 0
    end
    local kLat = kSteer
    if speedMs > EPS then
        local byAccel = aLat / (speedMs * speedMs)
        if byAccel < kLat then kLat = byAccel end
    end
    if kLat <= 0 then return 0, 0, 0, 0 end
    local lLat = sqrt(6 * deltaL / kLat)
    local lJerk = speedMs * (12 * deltaL / jLat) ^ (1 / 3)
    local length = base
    if lLat > length then length = lLat end
    if lJerk > length then length = lJerk end
    return length, kLat, lLat, lJerk
end

function D.shiftSpaceSpeedCapKmh(deltaL, available, aLat, wheelbase,
        delta0, deltaV, maxSpeedKmh, jLat)
    if not D.finite(deltaL) then return 0 end
    if deltaL < 0 then deltaL = -deltaL end
    if deltaL <= EPS then return maxSpeedKmh end
    if not D.finite(available) or available <= 0 or not D.finite(aLat) or aLat <= 0 then return 0 end
    if not D.finite(jLat) or jLat <= 0 then jLat = D.LATERAL_JERK_MAX end
    local vLat = sqrt(aLat * available * available / (6 * deltaL)) * 3.6
    local vJerk = available * (jLat / (12 * deltaL)) ^ (1 / 3) * 3.6
    local kReq = 6 * deltaL / (available * available)
    local vSteer = D.steeringSpeedCapKmh(kReq, wheelbase, delta0, deltaV, maxSpeedKmh)
    local cap = maxSpeedKmh
    if vLat < cap then cap = vLat end
    if vJerk < cap then cap = vJerk end
    if vSteer < cap then cap = vSteer end
    if cap < 0 then cap = 0 end
    return cap
end

-- first＝第一個保留點（其自身折角已在車下，不計）；last＝最後要量的頂點（含）。
-- 省略／非法值保守取整線。
function D.polylineKappaMax(xs, ys, n, ...)
    local first, last = ...
    if type(xs) ~= "table" or type(ys) ~= "table" or not D.finite(n) then return 0 end
    n = n - n % 1
    if n < 3 then return 0 end
    if not D.finite(first) or first < 1 or first > n or first % 1 ~= 0 then first = 1 end
    if not D.finite(last) or last < first or last > n or last % 1 ~= 0 then last = n end
    if last > n - 1 then last = n - 1 end
    local best = 0
    for i = first + 1, last do
        local k = D.circumcircleKappa(
            xs[i - 1], ys[i - 1], xs[i], ys[i], xs[i + 1], ys[i + 1])
        if k > best then best = k end
    end
    return best
end
-- 多出量化肥邊，規劃 pad 夠厚才補償；扣除後永不低於物理 pad 包絡。
function D.sweepRadius(r, pointPad, physPad, comp)
    local rr = r + pointPad
    if r >= 0.5 and pointPad > physPad + comp then
        rr = rr - comp
    end
    return rr
end


function D.clearanceCapKmh(minClearance, errorReserve, tau, aLat, sinHeading)
    if not D.finite(minClearance) or not D.finite(aLat) or aLat <= 0 then return 0 end
    if not D.finite(errorReserve) or errorReserve < 0 then errorReserve = 0.4 end
    if not D.finite(tau) or tau < 0 then tau = 0.5 end
    local margin = minClearance - errorReserve
    if margin <= 0 then return 0 end
    local at = aLat * tau
    local u = sqrt(at * at + 2 * aLat * margin) - at
    local sh = sinHeading
    if not D.finite(sh) then sh = 1 end
    if sh < 0 then sh = -sh end
    if sh < 0.05 then sh = 0.05 end
    return 3.6 * u / sh
end

-- 貼縫承諾可執行地板（兩檔）：淨距 < midMargin → minKmh；≥ midMargin → midKmh。
-- 純量分段、無狀態；非法輸入退回 minKmh（fail-safe＝慢檔）。
function D.crawlFloorKmh(margin, minKmh, midKmh, midMargin)
    if not D.finite(minKmh) or minKmh < 0 then minKmh = 0 end
    if not D.finite(midKmh) or midKmh < minKmh then midKmh = minKmh end
    if not D.finite(margin) or not D.finite(midMargin) then return minKmh end
    if margin >= midMargin then return midKmh end
    return minKmh
end

-- 繞行速度上限＝連續物理量的 min（2026-09-01 使用者裁定「確定可過＝全油門、
-- 速度隨餘裕縮放」）：clearanceCap（縫餘裕連續）、spaceCap（過渡長連續，經
-- profileCap 入口）、curveCap（曲率）、visibilityCap（可視）。舊 one-size
-- squeeze 帽（縫再大也 10）退役——margin 0.05 的縫由 clearanceCap 自然壓到
-- 個位數、margin 1.0 自然放行 30+，不需離散檔位再蓋一層。
function D.dodgeSpeedCapKmh(gearCap, profileCap, curveCap, clearanceCap,
        visibilityCap, classId)
    if not (D.finite(gearCap) and gearCap >= 0
            and D.finite(profileCap) and profileCap >= 0
            and D.finite(curveCap) and curveCap >= 0
            and D.finite(clearanceCap) and clearanceCap >= 0
            and D.finite(visibilityCap) and visibilityCap >= 0)
            or (classId ~= D.DODGE_STATIC and classId ~= D.DODGE_VEHICLE) then
        return 0, 0, "dynamics-invalid"
    end
    local cap = gearCap
    if profileCap < cap then cap = profileCap end
    if curveCap < cap then cap = curveCap end
    if clearanceCap < cap then cap = clearanceCap end
    if visibilityCap < cap then cap = visibilityCap end
    local classCap = D.DODGE_STATIC_CAP
    if classId == D.DODGE_VEHICLE then classCap = D.DODGE_VEHICLE_CAP end
    if classCap < cap then cap = classCap end
    return cap, classCap, nil
end

local function conservativeSurface(a, b)
    if a == 0 or b == 0 then return 0 end
    if a == b then return a end
    if a > b then return a end
    return b
end

local function appendPoint(outPts, outSurface, outWidth, outKind, outSourceA, outSourceB,
        outRadius, count, x, y, surface, width, kind, sourceA, sourceB, radius)
    if count > 0 then
        local ox, oy = outPts[count * 2 - 1], outPts[count * 2]
        if ox == x and oy == y then return count end
    end
    count = count + 1
    outPts[count * 2 - 1], outPts[count * 2] = x, y
    if count > 1 then
        local s = count - 1
        outSurface[s], outWidth[s], outKind[s] = surface, width, kind
        outSourceA[s], outSourceB[s], outRadius[s] = sourceA, sourceB, radius
    end
    return count
end

-- Interior turn angle at a corner, from its unit in/out directions.
local function cornerTheta(inX, inY, outX, outY)
    local dot = inX * outX + inY * outY
    if dot < -1 then dot = -1 elseif dot > 1 then dot = 1 end
    return acos(dot)
end

-- Unit in/out directions of corner b plus the raw source segment lengths.
-- Coincident points give zero directions; callers gate on the returned lengths.
local function cornerDirs(ax, ay, bx, by, cx, cy)
    local ix, iy, ox, oy = bx - ax, by - ay, cx - bx, cy - by
    local il, ol = sqrt(ix * ix + iy * iy), sqrt(ox * ox + oy * oy)
    if il <= EPS or ol <= EPS then return 0, 0, 0, 0, il, ol end
    return ix / il, iy / il, ox / ol, oy / ol, il, ol
end

-- Arc subdivision satisfies both chord length <=1m and tangent error <=2deg.
local function arcSteps(arc, theta)
    local steps = arc / D.FILLET_SAMPLE_MAX_M
    local angleSteps = theta / D.FILLET_ANGLE_MAX_RAD
    if angleSteps > steps then steps = angleSteps end
    local whole = steps - steps % 1
    if whole < steps then whole = whole + 1 end
    if whole < 1 then whole = 1 end
    return whole
end

-- Fillet arc of corner b: turn angle, tangent entry point, arc centre.
local function filletGeometry(bx, by, inX, inY, outX, outY, radius, turnSign)
    local theta = cornerTheta(inX, inY, outX, outY)
    local tangent = radius * tan(theta * 0.5)
    local px, py = bx - inX * tangent, by - inY * tangent
    local nx, ny = -inY * turnSign, inX * turnSign
    return theta, px, py, px + nx * radius, py + ny * radius
end

-- 小折角 i（轉向 cross）是不是剛出同方向的彎（FILLET_TINY_BACK_M）。只看 source 幾何，可以往回看到滑動窗起點之前。
-- 前一個是反折（>FILLET_MAX_RAD，沒有弧）不算：車用爬的出來、不會被甩，補弧反而切短出彎的第一段，折點的外接圓曲率變大、前視縮短
-- （離線 149° 反折後 14 m 接 6°：三種車都多倒車、多花 13–27 秒）。
local function exitsBend(srcPts, i, cross)
    local back = 0
    for j = i - 1, 2, -1 do
        local ix, iy, ox, oy, il, ol = cornerDirs(
            srcPts[j * 2 - 3], srcPts[j * 2 - 2],
            srcPts[j * 2 - 1], srcPts[j * 2],
            srcPts[j * 2 + 1], srcPts[j * 2 + 2])
        back = back + ol
        if back > D.FILLET_TINY_BACK_M then return false end
        local theta = il > EPS and ol > EPS and cornerTheta(ix, iy, ox, oy) or 0
        if theta >= D.FILLET_SMALL_RAD then
            return theta <= D.FILLET_MAX_RAD and (ix * oy - iy * ox) * cross > 0
        end
    end
    return false
end

-- 小折角 i 在 side 那側的緊鄰段（長 seg），另一端會不會被再過去的 ≥10° 彎吞掉：那個彎的切線取整條共線臂的 45%，臂從它量到 i。
-- 吞掉歪 1–2° 的取樣點後，它的切點就不在小弧的切線上，兩弧之間多一個假折角、小弧第一弦的彎向也會判反（1235 審查）。
-- 完全共線的取樣點（路網長段切點，第一根路燈就有）吞掉也沒差，不算；門檻 5e-4 rad＝接線最多歪 0.13°，小於小弧每弦轉角的一半（0.2°）。
local function armSwallowed(srcPts, n, i, side, seg)
    local d, j, bent = 0, i + side, 0
    while j > 1 and j < n and d <= (d + seg) * D.FILLET_SEGMENT_SHARE + EPS do
        local ix, iy, ox, oy, il, ol = cornerDirs(
            srcPts[j * 2 - 3], srcPts[j * 2 - 2],
            srcPts[j * 2 - 1], srcPts[j * 2],
            srcPts[j * 2 + 1], srcPts[j * 2 + 2])
        local theta = cornerTheta(ix, iy, ox, oy)
        if theta >= D.FILLET_SMALL_RAD then return bent > 5e-4 end
        if theta > D.FILLET_ANGLE_MAX_RAD then return false end
        bent = bent + theta
        d = d + (side < 0 and il or ol)
        j = j + side
    end
    return false
end

-- 弧取樣點是否落在「臂鏈」（raw 段 lo..hi）任一段的膠囊內（帶寬逐段各自算＝
-- 與 rawBandContains 的聯集語意一致）。
local function armContains(srcPts, srcWidth, lo, hi, halfW, x, y, sagitta)
    for k = lo, hi do
        local band = srcWidth[k] * 0.5 - halfW - D.ROAD_EDGE_MARGIN
        if band > 0 then
            local p = k * 2 - 1
            local d = sqrt(D.distanceToSegmentSq(x, y,
                srcPts[p], srcPts[p + 1], srcPts[p + 2], srcPts[p + 3])) + sagitta
            if d <= band then return true end
        end
    end
    return false
end

-- 弧是否整段留在路面帶內。膠囊查的是**共線臂鏈** [inFrom, i-1]／[i, outTo-1]，
-- 不是只查角的緊鄰兩段（2026-09-04 實機定罪：主 MOD 路線在 cell 邊界（256 格）
-- 預切一點，Olin Road 兩個 27° 彎的頂點旁 1m 各多一個共線取樣點，緊鄰段只剩
-- 1m → 弧超出緊鄰段端點即判出帶 → 二分縮到 R=15、彎速 26 km/h；同一彎按
-- 8m 路寬本可 R≈97、65 km/h 直過）。臂長預算早已沿共線臂累積（armIn/armOut），
-- 帶檢查不跟著累積＝預算白給。
local function filletFits(srcPts, srcWidth, i, inFrom, outTo, bx, by,
        inX, inY, outX, outY, radius, turnSign, halfW)
    local theta, px, py, cx, cy = filletGeometry(
        bx, by, inX, inY, outX, outY, radius, turnSign)
    local steps = arcSteps(radius * theta, theta)
    if steps > D.FILLET_ARC_MAX then return false end
    local a0 = atan2(py - cy, px - cx)
    local halfStep = theta / steps * 0.5
    local sagitta = radius * (1 - cos(halfStep))
    for j = 0, steps do
        local a = a0 + turnSign * theta * (j / steps)
        local x, y = cx + cos(a) * radius, cy + sin(a) * radius
        if not armContains(srcPts, srcWidth, inFrom, i - 1, halfW, x, y, sagitta)
                and not armContains(srcPts, srcWidth, i, outTo - 1, halfW, x, y, sagitta) then
            return false
        end
        if j < steps then
            a = a0 + turnSign * theta * ((j + 0.5) / steps)
            x, y = cx + cos(a) * radius, cy + sin(a) * radius
            if not armContains(srcPts, srcWidth, inFrom, i - 1, halfW, x, y, sagitta)
                    and not armContains(srcPts, srcWidth, i, outTo - 1, halfW, x, y, sagitta) then
                return false
            end
        end
    end
    return true
end

-- Builds an owned path copy. Eligible corners use tangent circular geometry, emitted
-- as a driven polyline with <=1m chords and <=2° tangent error; infeasible/>90°
-- corners retain the source vertex as SEG_FALLBACK. Adjacent 45% shares consume <=90%.
-- Small corners (FILLET_SMALL_RAD..FILLET_MIN_RAD) also try an arc, cut-capped; if none
-- fits they stay SEG_LINE (never fallback). Arcs take output budget in window order (1108i).
-- 剛出同方向彎的更小折角（FILLET_TINY_RAD..FILLET_SMALL_RAD，exitsBend）同小角，半徑限 [FILLET_TINY_R_MIN, FILLET_TINY_R_MAX]；
-- noTiny（選填，emitFrom 之後）＝不補這種（route.noTiny：掛拖車的改寫線、轉角改線）。
-- emitFrom（選填，source 索引，預設 1）＝滑動窗起點（1108c）：只輸出 emitFrom 起的路線，只在
-- [emitFrom, emitFrom+FILLET_SOURCE_MAX-1] 內找圓角。臂鏈從 emitFrom 往回最近的折點（沒有＝路線起點）算起，
-- 和從路線起點整條建時同一個 from，所以窗內離窗尾夠遠的角，弧和整條建的逐位元相同（Driver 換窗靠這點保住弧長座標）；
-- emitFrom=1 與舊制完全相同。第 6 回傳＝窗尾頂點在輸出中的索引：第一個不找圓角的 source 點，或第一個分不到輸出預算的角
-- （大角降成 fallback、小角退回 LINE；較前者。1108i：Real USA 實機 256 點窗的弧在第 137 點就因預算停了，之後 95 個角是
-- fallback）；窗涵蓋到終點、預算也夠＝nil。窗尾之後的角和換窗後的新窗不同，Driver 換窗的相同範圍只到這裡。第 7 回傳＝
-- source 窗尾頂點（第一個不找圓角的 source 點）在輸出中的索引，沒開窗＝nil（預算窗尾太短時 Driver 改用它觸發換窗）。
function D.buildFilletPath(srcPts, srcSurface, srcWidth, halfW, rMin,
        outPts, outSurface, outWidth, outKind, outSourceA, outSourceB, outRadius, ...)
    local emitFrom, noTiny = ...
    if type(srcPts) ~= "table" or type(srcSurface) ~= "table" or type(srcWidth) ~= "table"
            or type(outPts) ~= "table" or type(outSurface) ~= "table"
            or type(outWidth) ~= "table" or type(outKind) ~= "table"
            or type(outSourceA) ~= "table" or type(outSourceB) ~= "table"
            or type(outRadius) ~= "table" or not D.finite(halfW) or halfW <= 0
            or not D.finite(rMin) or rMin <= 0 then return 0, 0, 0, false end
    local n = #srcPts / 2
    if n < 2 or n % 1 ~= 0
            or #srcSurface ~= n - 1 or #srcWidth ~= n - 1 then
        return 0, 0, 0, false, "capacity"
    end
    local first = emitFrom or 1
    if not D.finite(first) or first < 1 or first > n - 1 or first % 1 ~= 0 then return 0, 0, 0, false, "window" end
    local fitN, outputMax = n, D.FILLET_OUTPUT_MAX
    local reason
    if n - first + 1 > D.FILLET_SOURCE_MAX then
        fitN = first + D.FILLET_SOURCE_MAX - 1
        outputMax = outputMax + (n - first + 1) - D.FILLET_SOURCE_MAX
        reason = "capacity"
    end
    -- 臂長預算（2026-09-01 定罪「過彎太慢／減速太早」）：tangent 消耗上限
    -- 舊版按**相鄰取樣段長**×SHARE——12m 直臂被 4m 取樣切碎後 90° 角只分到
    -- 1.8m，半徑永遠小於車輛 rMin（皮卡 ~5m）→ 住宅區路網所有路口整批
    -- fallback 爬行。改按「沿嚴格共線臂的累積折線長」：取樣點偏角 ≤
    -- FILLET_ANGLE_MAX_RAD（2°，既有「視為直線」閾值）才可穿越累積——
    -- tangent 點的幾何放置假設臂是直線（沿緊鄰段方向延伸），微彎（2°~20°）
    -- 一旦穿越，tangent 點就會偏出實際路線畫出鬼圈（2026-09-01 實機：S 彎
    -- 連續 10° 折點被當共線，導航線彎成三角圈）。相鄰兩真角共享直臂 L 時
    -- 各吃 0.45L 合計 ≤0.9L——防重疊不變式原樣保留。
    -- 弧不出路面仍由 bandA/bandB sagitta 與 filletFits 把關，安全語意不動。
    -- armFrom／armTo＝該角入臂起點／出臂終點的 source 索引（共線臂的兩端 bend）；
    -- tangent ≤ 0.45×臂保證 tangent 點與弧點的最近 raw 段落在 [armFrom, armTo-1]。
    -- 近處建構窗同時限制臂鏈，不能讓每個弧取樣點反覆掃描數千點的共線尾段。
    local armIn, armOut, armFrom, armTo = {}, {}, {}, {}
    do
        local isBend = {}
        local function bendAt(i)
            local ix, iy, ox, oy, il, ol = cornerDirs(
                srcPts[i * 2 - 3], srcPts[i * 2 - 2],
                srcPts[i * 2 - 1], srcPts[i * 2],
                srcPts[i * 2 + 1], srcPts[i * 2 + 2])
            return il <= EPS or ol <= EPS
                or cornerTheta(ix, iy, ox, oy) > D.FILLET_ANGLE_MAX_RAD
        end
        -- 滑動窗：入臂從窗首往回最近的折點（沒有＝路線起點）累積，和整條建時同一個 from、同一個 acc 起算點。
        local armLo = first
        while armLo > 1 and not bendAt(armLo) do armLo = armLo - 1 end
        for i = armLo + 1, fitN - 1 do
            isBend[i] = bendAt(i)
        end
        local acc, from = 0, armLo
        for i = armLo + 1, fitN - 1 do
            local dx = srcPts[i * 2 - 1] - srcPts[i * 2 - 3]
            local dy = srcPts[i * 2] - srcPts[i * 2 - 2]
            acc = acc + sqrt(dx * dx + dy * dy)
            armIn[i], armFrom[i] = acc, from
            if isBend[i] then acc, from = 0, i end
        end
        local to = fitN
        acc = 0
        for i = fitN - 1, first + 1, -1 do
            local dx = srcPts[i * 2 + 1] - srcPts[i * 2 - 1]
            local dy = srcPts[i * 2 + 2] - srcPts[i * 2]
            acc = acc + sqrt(dx * dx + dy * dy)
            armOut[i], armTo[i] = acc, to
            if isBend[i] then acc, to = 0, i end
        end
    end
    local radii, signA, tanS, fallbackCorner, thetaA = {}, {}, {}, {}, {}
    local filletN, fallbackN = 0, 0
    for i = first + 1, n - 1 do
        local ax, ay = srcPts[i * 2 - 3], srcPts[i * 2 - 2]
        local bx, by = srcPts[i * 2 - 1], srcPts[i * 2]
        local cx, cy = srcPts[i * 2 + 1], srcPts[i * 2 + 2]
        local ix, iy, ox, oy, il, ol = cornerDirs(ax, ay, bx, by, cx, cy)
        if il > EPS and ol > EPS then
            local theta = cornerTheta(ix, iy, ox, oy)
            local small = theta < D.FILLET_MIN_RAD
            local tiny = theta < D.FILLET_SMALL_RAD
            local cross = ix * oy - iy * ox
            if not tiny or not noTiny and theta >= D.FILLET_TINY_RAD and exitsBend(srcPts, i, cross)
                    and not armSwallowed(srcPts, n, i, -1, il) and not armSwallowed(srcPts, n, i, 1, ol) then
                local rLow = tiny and D.FILLET_TINY_R_MIN or rMin
                local radius
                if i < fitN and theta <= D.FILLET_MAX_RAD and cross * cross > EPS then
                    local bandA = srcWidth[i - 1] * 0.5 - halfW - D.ROAD_EDGE_MARGIN
                    local bandB = srcWidth[i] * 0.5 - halfW - D.ROAD_EDGE_MARGIN
                    -- 剛出彎的小折角只用緊鄰段，不穿越 1–2° 的取樣點：穿越時切點偏離被蓋過的點，留下的點又剛好貼著切點就連成幾十度的假折角，
                    -- 弧也會跟著鄰弧、窗起點變（1235 審查）
                    local maxT = (tiny and il or armIn[i]) * D.FILLET_SEGMENT_SHARE
                    local shareOut = (tiny and ol or armOut[i]) * D.FILLET_SEGMENT_SHARE
                    if shareOut < maxT then maxT = shareOut end
                    local tanHalf = tan(theta * 0.5)
                    local upper = tanHalf > EPS and maxT / tanHalf or 0
                    local sagittaScale = 1 - cos(theta * 0.5)
                    local maxBand = bandA
                    if bandB > maxBand then maxBand = bandB end
                    if sagittaScale > EPS then
                        local bandUpper = maxBand / sagittaScale
                        if bandUpper < upper then upper = bandUpper end
                    end
                    -- 小折角：弧中點離頂點 R·(1/cos(θ/2)−1) ≤ 切角上限（理由見 FILLET_SMALL_CUT_M）
                    if small then
                        local cutScale = 1 / cos(theta * 0.5) - 1
                        if cutScale > EPS and D.FILLET_SMALL_CUT_M / cutScale < upper then
                            upper = D.FILLET_SMALL_CUT_M / cutScale
                        end
                    end
                    if tiny and upper > D.FILLET_TINY_R_MAX then upper = D.FILLET_TINY_R_MAX end
                    local sign = cross >= 0 and 1 or -1
                    local inFrom, outTo = armFrom[i], armTo[i]
                    if bandA > 0 and bandB > 0 and upper >= rLow
                            and filletFits(srcPts, srcWidth, i, inFrom, outTo, bx, by,
                                ix, iy, ox, oy, rLow, sign, halfW) then
                        radius = upper
                        if not filletFits(srcPts, srcWidth, i, inFrom, outTo, bx, by,
                                ix, iy, ox, oy, radius, sign, halfW) then
                            local lo, hi = rLow, upper
                            for _ = 1, D.FILLET_FIT_ITERS do
                                local mid = (lo + hi) * 0.5
                                if filletFits(srcPts, srcWidth, i, inFrom, outTo, bx, by,
                                        ix, iy, ox, oy, mid, sign, halfW) then lo = mid else hi = mid end
                            end
                            radius = lo
                        end
                        radii[i], signA[i], tanS[i], thetaA[i] = radius, sign, radius * tanHalf, theta
                    end
                end
                -- Angle-eligible corners that cannot host an arc keep the source
                -- vertex; the explicit crawl fallback owns them. Small corners stay LINE.
                if not radius and not small then
                    fallbackN = fallbackN + 1
                    fallbackCorner[i] = true
                end
            end
        end
    end
    -- 輸出預算（2026-09-02 玩家 telemetry s001-s010 定罪：7.4 km／24 彎路線預測
    -- 824 點 > 舊上限 512 → 整條 fillet 放棄＋bandValid=false → 每幀 band proof
    -- 零長 → obb 警戒帽 18 km/h 常駐全程，直路也是）。超出預算不再整條放棄：
    -- 從超出的那個彎起降為 fallback 折點（各佔 1 點，剩餘角與終點的 1 點先保留），
    -- 前段弧照建、band 證明照常成立；後段折點由 curveV 折角限速與 sweep 管。
    -- 大角、小折角（1002u）的弧照窗內順序同一趟分預算（1108i；1002u 原本大角先分、小弧只用剩下的）：分不到的大角標
    -- fallback、小角退回 LINE（不標 fallback），第一個分不到的角＝窗尾（capAt，見函式頭註解）。換窗後的新窗從錨點起分，
    -- 舊窗窗尾之前的角在新窗分到的只會更多（舊窗在那之前沒拒收過、新窗少扣了錨點前的弧），所以兩窗的弧到舊窗尾入臂前逐位元
    -- 相同（Driver 無縫換窗靠這點；窗尾之後不保證，新窗可能接受舊窗拒收的、拒收舊窗接受的）；大角先分時，
    -- 剩下多少給小角要看整窗的大角，窗起點一換、錨點後的小角就分得不同（Real USA 實機：相同範圍在錨點後 300 m 就斷，
    -- 只能走 near→cutover）。被擠掉的大角在窗尾之後，換窗在車到之前發生、由下一窗補弧。
    -- 剛出彎的小折角不從預算扣（只算原本那一點），後面的彎一個都不會少。
    -- shortcut: 輸出會超過 outputMax，每個這種弧最多多 23 點（正式服 9302 條路線一窗最多 5 個、多 74 點）；哪天要硬上限再納入預算。
    local predicted, capAt = 2, nil
    for i = first + 1, n - 1 do
        local need = 1
        local theta = thetaA[i]
        if theta and radii[i] and theta >= D.FILLET_SMALL_RAD then
            local steps = arcSteps(radii[i] * theta, theta)
            if predicted + 1 + steps + (n - 1 - i) > outputMax then
                radii[i], signA[i], tanS[i] = nil, nil, nil
                if theta >= D.FILLET_MIN_RAD then
                    fallbackCorner[i] = true
                    fallbackN = fallbackN + 1
                end
                capAt = capAt or i
            else
                need = 1 + steps
            end
        end
        predicted = predicted + need
    end

    -- 臂長預算升級後 tangent 點可落在角的緊鄰段之外（共線臂上游），source
    -- 若仍寫死 i-1/i，band 驗證的膠囊查找會撲空（點距 i-1 段端點可達十餘米）
    -- → 整條 proof 判 band fail。輸出點的 source 改記「實際最近的 raw 段」，
    -- 只掃該角的兩臂 [armFrom, armTo-1]：成本與路線總長無關，且折返／平行
    -- 路段不會被全窗掃誤配成「更近的別段」。
    -- 輸出段的 (sourceA, sourceB)＝「段起點最近的 raw 段、段終點最近的 raw 段」
    -- （2026-09-04：弧半徑改沿共線臂鏈後貼滿 band，弧中點正落在兩臂帶交界，
    -- 舊制 (best, best+1) 只記終點那側，起點側的驗證點差 3cm 出帶 → 每個彎
    -- verifyLineReason=band）。chordCoveredByBand 的「前半在 A、後半在 B」正是
    -- 這個語意。
    local function nearestRawSeg(px, py, lo, hi)
        local best, bestD = lo, 1 / 0
        for si = lo, hi do
            local p = si * 2 - 1
            local d = D.distanceToSegmentSq(px, py,
                srcPts[p], srcPts[p + 1], srcPts[p + 2], srcPts[p + 3])
            if d < bestD then best, bestD = si, d end
        end
        return best
    end
    -- 同一個預算升級的另一半：tangent 跨過共線取樣點後，被跨過的點若照序輸出，
    -- 折線會「先到取樣點、再退回 tangent 點、才進弧」＝倒鉤（2026-09-02 s035
    -- 實機：路網 T 字切點距真角 3.1m、tangent 5.5m，導航線在路口折返、曲率表把
    -- 該點壓到 12 km/h）。以 source 弧長判定：取樣點落在前一弧出口 tangent 之前
    -- 或下一弧入口 tangent 之後就跳過。tangent ≤ 0.45×共線臂、臂在 >2° 折點歸零，
    -- 所以被吞的只可能是共線取樣點，真折點（含 fallback 角）永不被跳過。
    local cum = {}
    cum[first] = 0
    for i = first + 1, n do
        local dx = srcPts[i * 2 - 1] - srcPts[i * 2 - 3]
        local dy = srcPts[i * 2] - srcPts[i * 2 - 2]
        cum[i] = cum[i - 1] + sqrt(dx * dx + dy * dy)
    end
    local nextArc = {}
    do
        local k
        for i = n - 1, first + 1, -1 do
            if radii[i] then k = i end
            nextArc[i] = k
        end
    end
    local covered = -1
    local count, lastSrc, endOut, srcOut = 0, first, nil, nil
    local endAt = capAt or reason and fitN or nil -- 窗尾（函式頭註解）
    count = appendPoint(outPts, outSurface, outWidth, outKind, outSourceA, outSourceB,
        outRadius, count, srcPts[first * 2 - 1], srcPts[first * 2], 0, 0, 0, 0, 0, 0)
    for i = first + 1, n - 1 do
        -- 窗尾頂點不找圓角（預算降級的角也是 fallback、照原樣輸出），前一角的出臂也止於它，所以它一定照原樣輸出
        if i == endAt then endOut = count + 1 end
        if reason and i == fitN then srcOut = count + 1 end
        local bx, by = srcPts[i * 2 - 1], srcPts[i * 2]
        local radius = radii[i]
        if radius then
            local ix, iy, ox, oy = cornerDirs(
                srcPts[i * 2 - 3], srcPts[i * 2 - 2], bx, by,
                srcPts[i * 2 + 1], srcPts[i * 2 + 2])
            local theta, px, py, ccx, ccy = filletGeometry(
                bx, by, ix, iy, ox, oy, radius, signA[i])
            local lo, hi = armFrom[i], armTo[i] - 1
            local ta = nearestRawSeg(px, py, lo, hi)
            count = appendPoint(outPts, outSurface, outWidth, outKind,
                outSourceA, outSourceB, outRadius, count, px, py,
                srcSurface[i - 1], srcWidth[i - 1],
                fallbackCorner[i - 1] and D.SEG_FALLBACK or D.SEG_LINE,
                lastSrc, ta, 0)
            lastSrc = ta
            local steps = arcSteps(radius * theta, theta)
            local a0 = atan2(py - ccy, px - ccx)
            local surface = conservativeSurface(srcSurface[i - 1], srcSurface[i])
            local width = srcWidth[i - 1]
            if srcWidth[i] < width then width = srcWidth[i] end
            for j = 1, steps do
                local a = a0 + signA[i] * theta * (j / steps)
                local axp = ccx + cos(a) * radius
                local ayp = ccy + sin(a) * radius
                local aa = nearestRawSeg(axp, ayp, lo, hi)
                count = appendPoint(outPts, outSurface, outWidth, outKind,
                    outSourceA, outSourceB, outRadius, count,
                    axp, ayp, surface, width, D.SEG_ARC, lastSrc, aa, radius)
                lastSrc = aa
            end
            filletN = filletN + 1
            covered = cum[i] + tanS[i]
        else
            local k = nextArc[i]
            local swallowed = cum[i] <= covered + EPS
                or (k ~= nil and cum[k] - tanS[k] <= cum[i] + EPS)
            if not swallowed then
                local fallback = fallbackCorner[i] or fallbackCorner[i - 1]
                count = appendPoint(outPts, outSurface, outWidth, outKind,
                    outSourceA, outSourceB, outRadius, count, bx, by,
                    srcSurface[i - 1], srcWidth[i - 1],
                    fallback and D.SEG_FALLBACK or D.SEG_LINE, lastSrc, i - 1, 0)
                lastSrc = i
            end
        end
    end
    count = appendPoint(outPts, outSurface, outWidth, outKind,
        outSourceA, outSourceB, outRadius, count, srcPts[n * 2 - 1], srcPts[n * 2],
        srcSurface[n - 1], srcWidth[n - 1],
        fallbackCorner[n - 1] and D.SEG_FALLBACK or D.SEG_LINE,
        lastSrc, n - 1, 0)
    return count, filletN, fallbackN, true, reason, endOut, srcOut
end

-- 召喚的縱向推力（Driver Drive.summonPush 換算成外力；summon-design §1.4）：車上沒有駕駛時 CarController 不跑，定速與強制煞車
-- 都沒有作用，而 park() 每幀把輪子煞住（BaseVehicle.java:3365-3366、CarController.java:984-986）——車只能靠沿車身中線的外力
-- 推著走、推力一歸零就自己煞停。a＝K_R×wheelFriction（抵消煞住的輪子）＋GAIN×(目標－實速)，夾在 [0, A_MAX]；目標 ≤0 不推。
-- 係數來自 DummyDriver 實測：目標 10 km/h 時單人、多人都穩定在約 6 km/h，換算煞住的阻力約 14.4 m/s²，除以 Tesla 的
-- wheelFriction 2.0 得 K_R；A_MAX＝實驗的 PUSHK 60（m/s²×0.6）。wheelFriction 讀不到時用 SUMMON_FRICTION_REF。
-- v、vTgt 單位 km/h（v 可負：倒退中＝離目標更遠）；回 m/s²。
-- vCap（選填，> vTgt）：實速超過 vTgt 後前饋線性淡出、到 vCap 歸零。沒有它時推力要到 vTgt＋K_R×wf／GAIN 才歸零（wf 2.0、
-- 目標 1 km/h＝5 km/h）：輪子實際阻力比 K_R×wf 小時（滾動、路面、坡度）車會一路被推到 3–5 km/h（E2E tesla-sum-1027-sp-g
-- 前進／後退每 tick 取樣最高 3.9／4.1 km/h；到我這裡 12.0、指定地點 10.4，當時限速 10、前進／後退 1）。召喚一律帶 vCap＝目標＋0.5
-- （Driver TUNE.SUMMON_PUSH_OVER_KMH；現行限速見 Driver TUNE.SUMMON_MAX_KMH／SUMMON_DUMB_KMH）。
-- bias（選填，m/s²）：加在前饋上的學習值（前進／後退的積分項，Driver Drive.summonDumbStep）。只有比例項時穩態車速＝
-- vTgt－(實際阻力－K_R×wf)／GAIN，GAIN 只有 3.6，阻力差 2 m/s² 就少 0.6 km/h：E2E adsum-1028-d2-s10 原版車前進 12m 143 秒
-- （0.30 km/h）、integsum-1028-a Model Y 前進 0.9、後退 0.4 km/h。前饋加 bias 後再照 vCap 淡出，夾在 ≥0。
D.SUMMON_A_MAX = 36
D.SUMMON_GAIN = 3.6
D.SUMMON_K_R = 7.2
D.SUMMON_FRICTION_REF = 2.0
function D.summonPushAccel(v, vTgt, wheelFriction, vCap, ...)
    local bias = ...
    if not D.finite(v) or not D.finite(vTgt) or vTgt <= 0 then return 0 end
    local wf = wheelFriction
    if not D.finite(wf) or wf <= 0 then wf = D.SUMMON_FRICTION_REF end
    local ff = D.SUMMON_K_R * wf
    if D.finite(bias) then
        ff = ff + bias
        if ff < 0 then ff = 0 end
    end
    if D.finite(vCap) and vCap > vTgt and v > vTgt then
        local k = (vCap - v) / (vCap - vTgt)
        if k < 0 then k = 0 end
        ff = ff * k
    end
    local a = ff + D.SUMMON_GAIN * (vTgt - v)
    if a < 0 then return 0 end
    if a > D.SUMMON_A_MAX then return D.SUMMON_A_MAX end
    return a
end
