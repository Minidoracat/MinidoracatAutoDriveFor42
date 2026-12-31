-- Pure shared dynamics tests; no PZ globals or mocks.

local MEDIA = "MOD/MinidoracatAutoDriveFor42/Contents/mods/MinidoracatAutoDriveFor42/42/media/lua"
local ROOTS = { "", "../" }
local function loadProduction(rel)
    for _, root in ipairs(ROOTS) do
        local path = root .. MEDIA .. "/" .. rel
        local f = io.open(path, "rb")
        if f then
            f:close()
            local chunk, err = loadfile(path)
            if not chunk then error(err) end
            return chunk()
        end
    end
    error("找不到 " .. rel)
end

loadProduction("shared/MDAD_Dynamics.lua")
local D = MDADDynamics
local failures, assertions, scenarios = 0, 0, 0
local base, title

local function check(ok, label)
    assertions = assertions + 1
    if not ok then failures = failures + 1; print("  FAIL: " .. label) end
    return ok
end
local function eq(a, b, label) return check(a == b, label .. "（實得 " .. tostring(a) .. "）") end
local function near(a, b, e, label)
    return check(type(a) == "number" and math.abs(a - b) <= e,
        label .. "（期望 " .. tostring(b) .. "、實得 " .. tostring(a) .. "）")
end
local function scenario(name)
    if title then print("  " .. (assertions - base) .. " 項斷言") end
    scenarios, base, title = scenarios + 1, assertions, name
    print("情境" .. scenarios .. "：" .. name)
end

scenario("finite／clamp／circumcircle")
eq(D.finite(1), true, "有限數")
eq(D.finite(0 / 0), false, "NaN")
eq(D.finite(math.huge), false, "Inf")
near(D.circumcircleKappa(1, 0, 0, 1, -1, 0), 1, 1e-12, "單位圓曲率")
near(D.circumcircleKappa(0, 0, 1, 0, 2, 0), 0, 1e-12, "共線曲率為零")
local lPts, lWidths = { 0, 0, 10, 0, 10, 10 }, { 4, 4 }
check(D.rawBandContains(lPts, lWidths, 1, 1, 6, 0),
    "non-convex union chord start lies in first source capsule")
check(D.rawBandContains(lPts, lWidths, 2, 1, 10, 4),
    "non-convex union chord end lies in second source capsule")
check(not D.chordCoveredByBand(lPts, lWidths, 1, 2, 1, 6, 0, 10, 4),
    "endpoint-only L-union false positive is rejected by midpoint continuity")
check(D.chordCoveredByBand(lPts, lWidths, 1, 2, 1, 9.6, 0, 10, 0.4),
    "corner-overlap chord shares a convex capsule on each half")
-- 帶邊浮點（2026-09-06 session-055，w=4 直路 26 秒 verifyLineReason=band → obb 18）：
-- clampLane 夾到 band 邊的 profile 點，對 raw 段的距離與 erode 是同一個數的兩條浮點
-- 路徑；下面這組幾何 d²−e² ≈ +5e-14，沒有 1mm 容忍 `<=` 就整段翻車。
do
    local w, halfW, h = 4, 0.6, math.rad(7)
    local erode = w * 0.5 - halfW - D.ROAD_EDGE_MARGIN
    local x0, y0, len = 100.25, 200.75, 23.5
    local x1, y1 = x0 + math.cos(h) * len, y0 + math.sin(h) * len
    local pts, widths = { x0, y0, x1, y1 }, { w }
    local bx, by = x0 + (x1 - x0) * 0.37, y0 + (y1 - y0) * 0.37
    local segH = math.atan(y1 - y0, x1 - x0)
    local px, py = bx - math.sin(segH) * erode, by + math.cos(segH) * erode
    check(D.distanceToSegmentSq(px, py, x0, y0, x1, y1) > erode * erode,
        "fixture：帶邊點的浮點距離平方確實 > erode²（容忍拿掉即紅）")
    check(D.rawBandContains(pts, widths, 1, halfW, px, py), "lane==erode 的帶邊點在帶內（1mm 容忍）")
    check(not D.rawBandContains(pts, widths, 1, halfW,
        bx - math.sin(segH) * (erode + 0.002), by + math.cos(segH) * (erode + 0.002)),
        "帶邊外 2mm 不在帶內：容忍不是放寬")
    check(not D.rawBandContains(pts, { 2 * (halfW + D.ROAD_EDGE_MARGIN) }, 1, halfW, bx, by),
        "erode==0 的路（寬＝2(halfW+邊界)）連中線點都不算帶內：容忍不得無中生有")
end

scenario("steering／curve／visibility caps")
local k0 = D.steeringKappa(2.5, 0.7, 0.25, 120, 0)
local k120 = D.steeringKappa(2.5, 0.7, 0.25, 120, 120)
check(k0 > k120 and k120 > 0, "高速 steering kappa 單調降低")
local curve = D.curveSpeedCapKmh(0.05, 3.5, 2.5, 0.7, 0.25, 120)
check(curve > 0 and curve < 120, "曲率 cap 同時受 lateral／steering 限制")
local vis = D.visibilityCapKmh(110, 0.5, 3, 2.2)
check(vis < 120, "110m＋保守 brake 不硬放 120")
local stop = D.stoppingDistance(vis / 3.6, 0.5, 3, 2.2)
check(stop <= 110 + 1e-9, "visibility 正根代回不超 D")
near(D.visibilityCapKmh(stop, 0.5, 3, 2.2), vis, 1e-9, "二次式正根可逆")
-- approachCapKmh（2026-09-02 s064）：到 d 之後要降到 exit，現在最多多快。
-- 契約：exit=0 退化成 visibility 同一式、對 d 單調遞增、代回不超 d、
-- d≤0 或 a≤0 回 exit（不得回 0＝把已可行的縫壓死）。
near(D.approachCapKmh(110 - 2.2 - 2, 0, 0.5, 3), D.visibilityCapKmh(110, 0.5, 3, 2.2), 1e-9,
    "approach exit=0 與 visibilityCap 同一二次式")
local ap20 = D.approachCapKmh(20, 4.23, 0.5, 4.2)
local ap5 = D.approachCapKmh(5, 4.23, 0.5, 4.2)
check(ap20 > ap5 and ap5 > 4.23, "approach cap 隨剩餘距離單調遞增、且永不低於出口速")
check(ap20 > 35, "20m＋4.2m/s² 只從 43 壓到 ~40，不是壓成爬行 4.23（s064 定罪值）")
near(D.approachCapKmh(0, 4.23, 0.5, 4.2), 4.23, 1e-12, "抵達縫口＝出口速本身")
near(D.approachCapKmh(-5, 4.23, 0.5, 4.2), 4.23, 1e-12, "已過縫口不放寬")
near(D.approachCapKmh(20, 4.23, 0.5, 0), 4.23, 1e-12, "無煞車能力＝退回出口速，不回 0")
near(D.approachCapKmh(20, 0 / 0, 0.5, 4.2), D.approachCapKmh(20, 0, 0.5, 4.2), 1e-12,
    "出口速非有限＝當 0（fail-safe，不放寬）")
local back = D.stoppingDistance(ap20 / 3.6, 0.5, 4.2, 0) - 2
check(back >= 20 - 1e-6 and back <= 20 + 5,
    "approach 正根代回：從 cap 煞到停的距離 ≥ 到縫口距離（出口速 >0 故略長）")
-- hardBreachKmh（2026-09-04 issue #2）：forceBrake 是引擎 1 秒 ×13 鎖輪閂鎖，
-- 門檻必須高於致動器雜訊（整數化 0.5＋bang-bang ~1＋進弧追蹤落後 ~0.7）。
-- 契約：cap + max(3, 6%·cap)、對 cap 單調、非有限／負 cap 回 0（fail-closed）。
near(D.hardBreachKmh(26.19), 29.19, 1e-9, "低速 cap：地板 3 km/h（26.19→29.19）")
near(D.hardBreachKmh(50), 53, 1e-9, "50 km/h：6%＝3＝地板臨界")
near(D.hardBreachKmh(70), 74.2, 1e-9, "70 km/h：6% 比例檔（4.2）")
check(D.hardBreachKmh(64.3) > 65.1, "s005 實錄：65.1 vs cap 64.3 不再觸發鎖輪")
check(D.hardBreachKmh(64.3) < 69, "超 4.7 km/h 仍會 forceBrake（安全帳：v·tau 緩衝內）")
check(D.hardBreachKmh(19.28) > 19.91, "s007 實錄：19.91 vs cap 19.28 不再觸發鎖輪")
check(D.hardBreachKmh(40) < D.hardBreachKmh(60) and D.hardBreachKmh(60) < D.hardBreachKmh(80),
    "門檻對 cap 單調遞增")
near(D.hardBreachKmh(0), 3, 1e-12, "cap 0＝門檻 3（不是 0：hold 狀態另有 hardClampReason 路徑）")
near(D.hardBreachKmh(0 / 0), 0, 1e-12, "NaN cap＝門檻 0（fail-closed：任何實速都 breach）")
near(D.hardBreachKmh(-1), 0, 1e-12, "負 cap＝門檻 0（fail-closed）")
near(D.steeringSpeedCapKmh(0.1, 2.5, 0.5, 0.5, 120), 120, 1e-12,
    "constant steering clamp accepts feasible required angle")
near(D.steeringSpeedCapKmh(1, 2.5, 0.5, 0.5, 120), 0, 1e-12,
    "constant steering clamp rejects infeasible required angle")
near(D.crossTrackSteer(2, 15), 0.3696, 1e-12,
    "15km/h 右偏 2m 產生正向修正量")
near(D.crossTrackSteer(-2, 15), -0.3696, 1e-12,
    "cross-track 修正左右鏡像")
-- 貼縫承諾位置環（2026-09-04 s003「右轉不夠多」）：5 km/h、latDev −1.04 → 一般 −0.32，
-- 貼縫倍率 3 → −0.96；上限 2.5 由大偏差夾住；預設參數行為逐位元不變。
near(D.crossTrackSteer(-1.04, 5), -0.77 * 1.04 / 2.5, 1e-12, "一般跟線 5 km/h latDev −1.04 → −0.32")
near(D.crossTrackSteer(-1.04, 5, nil, D.CROSS_TRACK_DODGE_GAIN, D.CROSS_TRACK_DODGE_MAX),
    -0.77 * 3 * 1.04 / 2.5, 1e-12, "貼縫承諾倍率 3 → −0.96")
near(D.crossTrackSteer(-5, 5, nil, D.CROSS_TRACK_DODGE_GAIN, D.CROSS_TRACK_DODGE_MAX),
    -2.5, 1e-12, "貼縫承諾上限 2.5")
near(D.crossTrackSteer(-5, 5), -0.77, 1e-12, "一般上限仍 0.77")
-- 貼縫兩檔地板（2026-09-04「只用 5 km 太慢」）：淨距 <0.15 → 5、≥0.15 → 10；非法輸入慢檔。
near(D.crawlFloorKmh(0.05, 5, 10, 0.15), 5, 1e-12, "淨距 0.05 → 5")
near(D.crawlFloorKmh(0.16, 5, 10, 0.15), 10, 1e-12, "淨距 0.16 → 10")
near(D.crawlFloorKmh(0.15, 5, 10, 0.15), 10, 1e-12, "淨距＝門檻 → 10")
near(D.crawlFloorKmh(nil, 5, 10, 0.15), 5, 1e-12, "淨距缺席 → 慢檔")
near(D.crawlFloorKmh(0.5, 5, 3, 0.15), 5, 1e-12, "mid<min 夾回 min")
local highSpeedCross = D.crossTrackSteer(1.9, 70)
check(highSpeedCross > 0 and highSpeedCross < 0.08,
    "70km/h 的 cross-track 修正保持小幅")
near(D.crossTrackSteer(10, 0), 0.77, 1e-12,
    "低速大偏離夾在獨立的安全轉向增量上限")
near(D.crossTrackSteer(0 / 0, 15), 0, 1e-12,
    "非法 cross-track 輸入不產生推力")
near(D.longitudinalAssistRatio(0, 15), 0.2, 1e-12,
    "重車靜止且速度差充足時使用完整前推比例（2026-09-02 0.15→0.2）")
near(D.longitudinalAssistRatio(9.5, 10), 0, 1e-12,
    "距目標 1km/h 內不再前推（2026-09-02 斜坡提前：3→1）")
near(D.longitudinalAssistRatio(-1, 15), 0, 1e-12,
    "倒退中不施加向前推力")
near(D.longitudinalAssistRatio(25, 70), 0, 1e-12,
    "25km/h 以上交還原生引擎與 regulator")
near(D.longitudinalAssistRatio(0 / 0, 15), 0, 1e-12,
    "非法速度不產生前推比例")
-- 越野／繞行推力補償（2026-09-02 增幅加大：使用者裁定「越野增幅多一點」）：
-- rough 情境保底 ×ASSIST_OFFROAD_BASE（eff≈1 的普通車在草地也掉牽引，舊制
-- 1/eff 對它們＝零增幅）；效率更低的車取 1/eff；上限 ASSIST_OFFROAD_MAX。
near(D.assistOffroadScale(1), D.ASSIST_OFFROAD_BASE, 1e-12,
    "標定車（eff 1）也吃保底增幅（草地掉牽引是普遍事實）")
near(D.assistOffroadScale(0.5), D.ASSIST_OFFROAD_BASE, 1e-12, "效率 0.5 的 1/eff=2 低於保底 3＝吃保底")
near(D.assistOffroadScale(0.1), D.ASSIST_OFFROAD_MAX, 1e-12,
    "效率 0.1 的補償被上限夾住，不無限放大")
near(D.assistOffroadScale(2), D.ASSIST_OFFROAD_BASE, 1e-12,
    "效率優於標定仍吃保底（rough 已是事實）")
near(D.assistOffroadScale(nil), D.ASSIST_OFFROAD_BASE, 1e-12,
    "讀不到效率＝保底增幅（rough 由呼叫端把關）")
near(D.assistOffroadScale(0 / 0), D.ASSIST_OFFROAD_BASE, 1e-12, "非法效率＝保底")
near(D.assistOffroadScale(0), D.ASSIST_OFFROAD_BASE, 1e-12, "效率 0（除零）＝保底")
check(D.ASSIST_OFFROAD_BASE > 1 and D.ASSIST_OFFROAD_BASE < D.ASSIST_OFFROAD_MAX,
    "保底落在 (1, MAX) 帶內")
-- 橫向速度阻尼（2026-09-02 前臂化補課）：向線收斂太快（dLat 與 latDev 反號）
-- 時提前回打；遠離線（同號）時加強修正。第三參缺席＝原 P 行為不變。
near(D.crossTrackSteer(2, 36), D.crossTrackSteer(2, 36, nil), 1e-12,
    "無阻尼參數＝原 P 行為")
check(D.crossTrackSteer(2, 36, -3) < D.crossTrackSteer(2, 36),
    "朝線收斂中（dLat<0）阻尼提前回打（修正變小）")
check(D.crossTrackSteer(2, 36, 3) > D.crossTrackSteer(2, 36),
    "遠離線中（dLat>0）阻尼加強修正")
near(D.crossTrackSteer(0, 36, 0), 0, 1e-12, "在線且無橫速＝零修正")
check(D.crossTrackSteer(9, 36, 99) <= 0.77 + 1e-12,
    "PD 合成仍受最大轉向夾限")
-- ratio 端：on-road 行為完全不變（第三參數省略／1）；越野 scale 直接放大
near(D.longitudinalAssistRatio(0, 15), D.longitudinalAssistRatio(0, 15, 1), 1e-12,
    "省略 scale 等同 on-road scale 1（原契約不變）")
near(D.longitudinalAssistRatio(0, 15, 2), 0.40, 1e-12,
    "越野補償把上限一併放大（否則補償等於沒補）")
check(D.longitudinalAssistRatio(0, 15, 2) > D.longitudinalAssistRatio(0, 15),
    "同條件下越野 assist 嚴格大於 on-road")
near(D.longitudinalAssistRatio(0, 15, 99), 0.2 * D.ASSIST_OFFROAD_MAX, 1e-12,
    "ratio 端同樣夾上限（呼叫端傳爛值不得突破）")
near(D.longitudinalAssistRatio(0, 15, 0.1), 0.2, 1e-12,
    "scale<1 一律當 1（補償只會加不會減）")
near(D.longitudinalAssistRatio(0, 15, 0 / 0), 0.2, 1e-12, "非法 scale 退 1")
-- 0928m：路外（呼叫端傳 speedMaxKmh）25 以上照補；不傳＝路面 25 上限不變；非法值退 25。
--   違規證明：函式忽略第 4 參＝第一行紅。
near(D.longitudinalAssistRatio(40, 60, 3, 120), 0.2 * 3, 1e-12, "路外 40 km/h 差 20：照補（上限放寬到 120）")
near(D.longitudinalAssistRatio(40, 60, 3), 0, 1e-12, "不傳上限：路面 25 以上不補")
near(D.longitudinalAssistRatio(40, 60, 3, 0 / 0), 0, 1e-12, "非法上限退 25")
near(D.longitudinalAssistRatio(119.5, 125, 3, 120), 0.2 * 3 * (125 - 119.5 - 1) / 5, 1e-12, "上限內照比例")
near(D.longitudinalAssistRatio(120, 130, 3, 120), 0, 1e-12, "達上限不補")
near(D.longitudinalAssistRatio(-1, 15, 2), 0, 1e-12,
    "倒退中即使在越野也不施加向前推力")
near(D.longitudinalAssistRatio(25, 70, 2), 0, 1e-12,
    "25km/h 以上即使在越野也交還原生引擎")
near(D.sweepRadius(0.7, 0.35, 0.05, 0.1), 0.95, 1e-12,
    "整格障礙的厚規劃 pad 補償 0.1 量化肥邊")
near(D.sweepRadius(0.7, 0.06, 0.05, 0.1), 0.76, 1e-12,
    "薄規劃 pad 不補償：規劃半徑永不低於物理包絡")
near(D.sweepRadius(0.7, 0.15, 0.05, 0.1), 0.85, 1e-12,
    "補償門檻邊界（pad=phys+comp）不觸發")
near(D.sweepRadius(0.4, 0.35, 0.05, 0.1), 0.75, 1e-12,
    "非整格障礙（樹幹細桿）不補償")
-- 1012d 弧上外漂加權（D.arcOutwardScale／crossTrackGains）：左彎（xtTurn −1）外側＝latDev>0。違規證明：不看方向（往內也加）＝
--   「往內不加」紅；不乘 ramp＝「收尾段」紅；不看 latSafe＝「超預算」兩行紅；承諾／軟縫／回線照乘＝「off」紅。
do
    local f = { xtTurn = -1, xtDem = 7, xtRamp = 1, latSafe = 7.7 }
    near(D.arcOutwardScale(0.5, f, true), 1 + (math.min(7 / D.CROSS_TRACK_OUT_REF, D.CROSS_TRACK_OUT_MAX) - 1), 1e-12,
        "弧上往外偏 0.5、需求 7 m/s²：倍率 v²κ/REF")
    near(f.xtOut, D.arcOutwardScale(0.5, f, true), 1e-12, "倍率記在 fstate.xtOut（遙測 xto）")
    near(D.arcOutwardScale(-0.5, f, true), 1, 1e-12, "往內偏不加")
    near(D.arcOutwardScale(0.5, f, false), 1, 1e-12, "不在弧上（或承諾／軟縫／回線）不加")
    f.xtDem = 30
    near(D.arcOutwardScale(0.5, f, true), 1, 1e-12, "需求超過 latSafe×OVER（超速入彎）不加")
    f.xtDem, f.latSafe = 8, 4
    near(D.arcOutwardScale(0.5, f, true), 1, 1e-12, "需求 2×latSafe 不加")
    f.latSafe = 8 / ((1 + D.CROSS_TRACK_OUT_OVER) / 2)
    near(D.arcOutwardScale(0.5, f, true), 1 + (D.CROSS_TRACK_OUT_MAX - 1) * 0.5, 1e-9, "超預算一半＝倍率退一半")
    f.xtDem, f.latSafe, f.xtRamp = 6, 7.7, 0.25
    near(D.arcOutwardScale(0.5, f, true), 1 + (6 / D.CROSS_TRACK_OUT_REF - 1) * 0.25, 1e-12, "收尾段乘前饋 ramp")
    f.xtRamp = 1
    f.xtDem = 1
    near(D.arcOutwardScale(0.5, f, true), 1, 1e-12, "需求 < REF 不加")
    f.xtDem = 6
    local g, m = D.crossTrackGains(false, false, true, false, false, 0.5, f)
    near(g, D.CROSS_TRACK_ARC_GAIN * 3, 1e-12, "crossTrackGains：弧段增益再乘倍率")
    eq(m, D.CROSS_TRACK_ARC_MAX, "上限不放大")
    g = D.crossTrackGains(true, false, true, false, false, 0.5, f)
    near(g, D.CROSS_TRACK_DODGE_GAIN, 1e-12, "承諾線在弧上照 ×DODGE、不乘")
    near(f.xtOut, 1, 1e-12, "off 時 xtOut 歸 1")
    g = D.crossTrackGains(false, false, true, false, true, 0.5, f)
    near(g, D.CROSS_TRACK_ARC_GAIN, 1e-12, "軟縫／回線（arcLike）不乘")
    near(D.crossTrackGains(false, false, true, false, false), D.CROSS_TRACK_ARC_GAIN, 1e-12, "不給 latDev／fstate＝原三檔")
    near(D.arcOutwardScale(0 / 0, f, true), 1, 1e-12, "非法 latDev 不加")
end

scenario("full-speed gate truth table")
local all = { true, true, true, true, true, true, true, true, true, true, true, true }
local ok, reason = D.fullSpeedGate(table.unpack(all))
eq(ok, true, "全真 gate 開啟")
eq(reason, "clear", "全真理由")
local reasons = { "sensor", "stale", "visibility", "corridor", "obb", "state",
    "return", "align", "progress", "arc", "band", "sweep" }
for i = 1, #all do
    local args = {}
    for j = 1, #all do args[j] = true end
    args[i] = false
    local pass, why = D.fullSpeedGate(table.unpack(args))
    eq(pass, false, "第 " .. i .. " gate fail")
    eq(why, reasons[i], "第 " .. i .. " 具名理由")
end
-- 15 地板只留近場未知三位：sensor(1)/obb(5)/sweep(12)。stale/visibility/
-- corridor 走 90% 比例檔——固定 15 會覆蓋連續 visibilityCap
--（2026-09-01 三模型對抗審 P0）。0924c 起沒有固定 80 天花板（MAX 檔 120 → 108）。
for i = 1, #reasons do
    local cap, why = D.ungatedCapKmh(120, reasons[i], 90, false)
    check(type(cap) == "number" and cap >= 0 and cap < 120,
        "gate false bit " .. i .. " produces a real strict cap")
    if i == 1 or i == 5 or i == 12 then
        check(cap <= 18, "near-field gate bit <=18（2026-09-02 警戒帽 15→18）#" .. i)
    elseif i == 8 then
        near(cap, 90, 1e-9, "align bit follows the supplied alignment cap")
    else
        check(cap > 15, "proportional gate bit stays above 15 #" .. i)
        near(cap, 108, 1e-9, "proportional gate bit is 90%, no fixed 80 ceiling #" .. i)
    end
    eq(why, reasons[i], "ungated reason remains named #" .. i)
end
local visCap = D.ungatedCapKmh(85, "visibility", 0, true)
near(visCap, 76.5, 1e-9,
    "visibility gate failure is proportional (85×0.9), never the old 15 floor")
local staleCap = D.ungatedCapKmh(60, "stale", 0, true)
near(staleCap, 54, 1e-9, "stale gate failure is proportional (90%)")
local zeroCap, zeroReason = D.ungatedCapKmh(0, "align", 0, true)
eq(zeroCap, 0, "zero full target is a legal arrived cap")
eq(zeroReason, "align", "zero full target does not become dynamics-invalid")
near(D.ungatedCapKmh(12, "align", 12, true), 12, 1e-9,
    "已套姿態爬行帽，不為了gate未開再打成10.8")
near(D.ungatedCapKmh(12, "state", 12, true), 12, 1e-9,
    "已有自己的狀態速度帽，低速不再被比例折扣壓低")
near(D.ungatedCapKmh(5, "state", 5, true), 5, 1e-9,
    "低於爬行值的有效原帽保留，不反向抬高")
near(D.ungatedCapKmh(12, "state", 12, false), 10.8, 1e-9,
    "舒適風格沿用原比例策略")

scenario("jerk invariant and named hard bypass")
local v, a = 0, 0
local dt, lastA = 0.05, 0
for _ = 1, 200 do
    v, a = D.jerkCommand(v, a, 30, dt, 2.5, 6, 2)
    check(math.abs(a - lastA) <= 2 * dt + 1e-12, "正常 transition |da|<=j*dt")
    lastA = a
    check(v <= 30 + 1e-12, "normal jerk command never overshoots desired")
end
local hv, ha, bypass = D.jerkCommand(v, a, 5, dt, 2.5, 6, 2, 3, "visibility")
near(hv, 3, 1e-12, "hard cap 立即 clamp")
near(ha, 0, 1e-12, "bypass 後 command acceleration 歸零")
eq(bypass, "visibility", "bypass 必須具名")
local iv, ia, ir = D.jerkCommand(1, 0, 2, 0 / 0, 2.5, 6, 2)
eq(iv, 0, "invalid jerk scalar fail-stops")
eq(ia, 0, "invalid jerk acceleration clears")
eq(ir, "dynamics-invalid", "invalid jerk is named")
local noOverV, noOverA = D.jerkCommand(10, 2, 11, 1, 2.5, 6, 2)
check(noOverV <= 11, "10m/s command with positive acceleration cannot overshoot 11m/s")
check(math.abs(noOverA - 2) <= 2 * 0.25 + 1e-12,
    "stopping-aware unwind still obeys jerk after dt clamp")
local landV, landA, landReason = D.jerkCommand(10, 2.5, 10.01, 0.25, 2.5, 6, 2)
near(landV, 10.01, 1e-12, "infeasible last-step landing uses exact desired speed")
near(landA, 0, 1e-12, "landing bypass resets acceleration state coherently")
eq(landReason, "landing", "infeasible jerk landing is explicitly named")

scenario("dynamic lateral shift length／space inverse／dodge class")
local l1 = D.shiftLength(1, 5, 3.5, 0.2, 2, 2)
local l2 = D.shiftLength(2, 5, 3.5, 0.2, 2, 2)
local l3 = D.shiftLength(2, 10, 3.5, 0.2, 2, 2)
check(l2 >= l1, "側移量增加，L 不減")
check(l3 >= l2, "速度增加，L 不減")
check(l1 >= 4, "L>=2*halfL")
local space20 = D.shiftSpaceSpeedCapKmh(2, 20, 3.5, 2.5, 0.7, 0.25, 120, 2)
local space10 = D.shiftSpaceSpeedCapKmh(2, 10, 3.5, 2.5, 0.7, 0.25, 120, 2)
check(space10 < space20, "空間縮短，反解速度 cap 下降")
local staticCap = D.dodgeSpeedCapKmh(60, 60, 60, 60, 60, D.DODGE_STATIC)
local vehicleCap = D.dodgeSpeedCapKmh(60, 60, 60, 60, 60, D.DODGE_VEHICLE)
check(staticCap > 28, "寬裕 static 公式可高於 28")
check(vehicleCap <= 20, "stopped/moving vehicle 不高於 20")
-- one-size squeeze 帽退役（2026-09-01 使用者裁定「速度隨餘裕連續縮放」）：
-- 縫餘裕經 clearanceCap 連續傳入，離散檔位不再另蓋一層
check(D.dodgeSpeedCapKmh(60, 60, 60, 7, 60, D.DODGE_STATIC) <= 7,
    "小餘裕由 clearanceCap 連續壓速（不靠離散爬行帽）")
check(D.dodgeSpeedCapKmh(60, 60, 60, 60, 60, D.DODGE_STATIC) == staticCap,
    "大餘裕不再被 one-size 爬行帽壓 10")
local badCap, _, badReason = D.dodgeSpeedCapKmh(
    60, 60, 0 / 0, 60, 60, D.DODGE_STATIC)
eq(badCap, 0, "invalid dodge scalar fail-stops")
eq(badReason, "dynamics-invalid", "invalid dodge scalar is named")

scenario("polylineKappaMax 尾段：已駛過的量化尖角不再限速（0906g）")
do
    -- 承諾線折線的量化尖角讓「整條線」的 κ 假爆——production 註解記的
    -- `dodge cap zero: curve=0.0` 就是這個：1m 腿的 90° 折角 → curveCap 0 →
    -- 世界掃掠已證可過的縫被整條否決。車尾都開過那個折角了，還拿它定速
    -- ＝用一段已經走完的幾何 artifact 把剩下的路封死。
    -- 折線：p2=(1,0) 是 90° 尖角；p5=(1,21) 是前方出口的緩彎；其餘共線。
    local kx = { 0, 1, 1, 1,  1,  6, 11 }
    local ky = { 0, 0, 1, 11, 21, 26, 31 }
    local kn = 7
    local function cap(k) return D.curveSpeedCapKmh(k, 3.5, 2.5, 0.7, 0.25, 120) end
    local kFull = D.polylineKappaMax(kx, ky, kn)
    local kTail = D.polylineKappaMax(kx, ky, kn, 3)
    eq(cap(kFull), 0, "整線 κ 讓 curveCap 歸零（量化尖角假爆的定罪值）")
    eq(D.polylineKappaMax(kx, ky, kn, 1), kFull, "省略 startIndex 逐位元等同 =1")
    check(cap(kTail) > 20, "尖角已駛過後 curveCap 由「否決」變成可行速度")
    -- off-by-one 護欄：startIndex 是「第一個保留點」，它自己的折角需要已被丟掉
    -- 的前一點才算得出來 → 從 =2 起 p2 的尖角就該消失。迴圈下界少減一格即紅。
    eq(D.polylineKappaMax(kx, ky, kn, 2), kTail,
        "startIndex=2 即丟掉第一個保留點自身的折角")
    -- 尾段不是「只看直線」的免死金牌：還沒走到的出口彎必須留在帽裡，
    -- 一路開過它之後 κ 才准降到剩餘直線的 0。
    check(D.polylineKappaMax(kx, ky, kn, 5) < kTail,
        "前方出口彎仍被計算，直到也駛過才降")
    -- 區間內的小數是真缺陷面：截斷若發生在界限檢查之後，2.5 會落到 2、
    -- 放掉 p2 的尖角 → curveCap 從 0 被抬成 20+，垃圾輸入換到速度。
    eq(D.polylineKappaMax(kx, ky, kn, 2.5), kFull,
        "區間內小數 startIndex 退整線，不抬速度帽")
    local relaxed
    for _, bad in ipairs({ 0, -3, kn + 1, kn + 4, 0 / 0, math.huge, "3", true }) do
        if D.polylineKappaMax(kx, ky, kn, bad) ~= kFull then relaxed = bad end
    end
    eq(relaxed, nil, "界外／非數值 startIndex 一律退整線")
    -- 承諾線陣列是 session 的，量測只能讀（0906d ⑩d 釘的 commit 線 identity）
    local kxCopy, kyCopy = {}, {}
    for i = 1, kn do kxCopy[i], kyCopy[i] = kx[i], ky[i] end
    D.polylineKappaMax(kx, ky, kn, 3)
    D.polylineKappaMax(kx, ky, kn, 0 / 0)
    local intact = #kx == kn and #ky == kn
    for i = 1, kn do
        if kx[i] ~= kxCopy[i] or ky[i] ~= kyCopy[i] then intact = false end
    end
    check(intact, "polylineKappaMax 不修改傳入的承諾線陣列")
    -- 0906i：上界 last（含）——Driver 只量兩段過渡 [a,b]／[c,d]，保持段的路線彎由
    -- profile 曲率表管（session-055：彎道旁一根桿子的 tight 繞行把整條 20-50m 線壓 15）。
    eq(D.polylineKappaMax(kx, ky, kn, 1, 4), kFull, "窗含 p2 尖角＝整線值（last 含頂點）")
    eq(D.polylineKappaMax(kx, ky, kn, 3, 4), 0, "窗 [3,4] 全共線：p5 出口彎在 last 之後不計")
    eq(D.polylineKappaMax(kx, ky, kn, 3, 5), kTail, "last=5 剛好含 p5 出口彎＝尾段值")
    eq(D.polylineKappaMax(kx, ky, kn, 1, 1), 0, "first==last：沒有可量的頂點＝0")
    local relaxedLast
    for _, bad in ipairs({ 2, 0, -1, kn + 1, 4.5, 0 / 0, math.huge, "5", true }) do
        if D.polylineKappaMax(kx, ky, kn, 3, bad) ~= kTail then relaxedLast = bad end
    end
    eq(relaxedLast, nil, "last < first／界外／小數／非數值一律退回量到線尾")
    eq(D.polylineKappaMax(kx, ky, kn, 3, kn), kTail, "last=n 視同 n−1（末點沒有折角）")
end

scenario("C1 fillet／band union／metadata／fallback")
local src = { 0, 0, 30, 0, 30, 30 }
local surface, width = { 1, 2 }, { 12, 10 }
local pts, ss, sw, kind, sa, sb, radius = {}, {}, {}, {}, {}, {}, {}
local n, fn, fallback, valid = D.buildFilletPath(src, surface, width, 1, 3,
    pts, ss, sw, kind, sa, sb, radius)
eq(valid, true, "fillet build valid")
eq(fn, 1, "90° 可行折點生成 fillet")
eq(fallback, 0, "可行折點不 fallback")
eq(#ss, n - 1, "segSurface 與輸出 segment 對齊")
eq(#sw, n - 1, "segWidth 與輸出 segment 對齊")
eq(#kind, n - 1, "seg kind 對齊")
local firstArc, lastArc
for i = 1, n - 1 do
    check(type(ss[i]) == "number" and type(sw[i]) == "number", "metadata 無洞 #" .. i)
    local dx, dy = pts[i * 2 + 1] - pts[i * 2 - 1], pts[i * 2 + 2] - pts[i * 2]
    check(math.sqrt(dx * dx + dy * dy) <= 1.000001 or kind[i] == 0,
        "arc sample spacing <=1m #" .. i)
    if kind[i] == 1 then
        firstArc = firstArc or i
        lastArc = i
        check(radius[i] >= 3, "R>=rMin #" .. i)
        eq(ss[i], 2, "mixed paved/gravel arc takes rougher surface")
        local mx = (pts[i * 2 - 1] + pts[i * 2 + 1]) * 0.5
        local my = (pts[i * 2] + pts[i * 2 + 2]) * 0.5
        local d1 = D.distanceToSegmentSq(mx, my, 0, 0, 30, 0)
        local d2 = D.distanceToSegmentSq(mx, my, 30, 0, 30, 30)
        local b1, b2 = 12 / 2 - 1 - 0.4, 10 / 2 - 1 - 0.4
        check(d1 <= b1 * b1 + 1e-8 or d2 <= b2 * b2 + 1e-8,
            "arc midpoint 在兩 source road-band union #" .. i)
    end
end
check(firstArc ~= nil and lastArc ~= nil, "找得到 arc segment")
local up, us, uw, uk, ua, ub, ur = {}, {}, {}, {}, {}, {}, {}
local un = D.buildFilletPath(src, { 0, 3 }, { 12, 10 }, 1, 3,
    up, us, uw, uk, ua, ub, ur)
local sawUnknownArc = false
for i = 1, un - 1 do
    if uk[i] == D.SEG_ARC then
        sawUnknownArc = true
        eq(us[i], 0, "any unknown source makes mixed arc surface unknown")
    end
end
check(sawUnknownArc, "unknown/dirt metadata test generated an arc")
local maxK = D.polylineKappaMax((function()
    local x = {}; for i = 1, n do x[i] = pts[i * 2 - 1] end; return x end)(),
    (function() local y = {}; for i = 1, n do y[i] = pts[i * 2] end; return y end)(), n)
check(maxK <= 1 / 3 + 1e-3, "fillet kappa<=1/rMin")
local tInX, tInY = pts[firstArc * 2 - 1] - pts[firstArc * 2 - 3], pts[firstArc * 2] - pts[firstArc * 2 - 2]
local tArcX, tArcY = pts[firstArc * 2 + 1] - pts[firstArc * 2 - 1], pts[firstArc * 2 + 2] - pts[firstArc * 2]
local crossIn = math.abs(tInX * tArcY - tInY * tArcX)
    / math.sqrt((tInX * tInX + tInY * tInY) * (tArcX * tArcX + tArcY * tArcY))
check(crossIn < 0.08, "fillet entry tangent C1")

local p2, s2, w2, k2, a2, b2, r2 = {}, {}, {}, {}, {}, {}, {}
local n2, fn2, fb2 = D.buildFilletPath(src, surface, { 3, 3 }, 1, 3,
    p2, s2, w2, k2, a2, b2, r2)
eq(fn2, 0, "窄 band 不生成假 fillet")
local sawFallbackKind = false
for i = 1, #k2 do if k2[i] == D.SEG_FALLBACK then sawFallbackKind = true end end
check(sawFallbackKind, "raw fallback is localized in per-segment metadata")
check(fb2 >= 1 and n2 == 3, "窄 band 保留原折點＋fallback")
local u = { 0, 0, 20, 0, 10, 17.3205080757 }
local p3, s3, w3, k3, a3, b3, r3 = {}, {}, {}, {}, {}, {}, {}
local n3, fn3, fb3 = D.buildFilletPath(u, { 1, 1 }, { 20, 20 }, 1, 2,
    p3, s3, w3, k3, a3, b3, r3)
eq(fn3, 0, ">90° 保留折點")
local hugePts, hugeSurface, hugeWidth = {}, {}, {}
local oversize = D.FILLET_SOURCE_MAX + 1
for i = 1, oversize do
    hugePts[i * 2 - 1], hugePts[i * 2] = i, 0
    if i < oversize then hugeSurface[i], hugeWidth[i] = 1, 12 end
end
local hn, _, _, hv, hr = D.buildFilletPath(
    hugePts, hugeSurface, hugeWidth, 1, 3, {}, {}, {}, {}, {}, {}, {})
eq(hn, oversize, "source 超限仍保留完整路線")
eq(hv, true, "source 超限的原始尾段仍有 band 證明")
eq(hr, "capacity", "source 超限明確匯出容量降階")
check(fb3 >= 1 and n3 == 3, "U-turn/急折點低速 fallback")

-- 輸出預算部分退化（2026-09-02 玩家 telemetry s001-s010：7.4 km 路線預測 824 點
-- 超過舊上限 512 → 整條放棄＋bandValid=false → obb 警戒帽 18 常駐）。契約：
-- 超出預算只把後段彎降 fallback，前段弧照建、bandValid 照 true、輸出 ≤ 上限。
scenario("fillet output budget degrades tail corners only")
do
    -- 8 個 90° 階梯彎、band 12：每彎 2° 取樣 ≈46 點，總需 ≈370 點
    local zig = { 0, 0 }
    local zs, zw = {}, {}
    for k = 1, 8 do
        local x, y = zig[#zig - 1], zig[#zig]
        if k % 2 == 1 then zig[#zig + 1], zig[#zig + 2] = x + 40, y
        else zig[#zig + 1], zig[#zig + 2] = x, y + 40 end
    end
    zig[#zig + 1], zig[#zig + 2] = zig[#zig - 1] + 40, zig[#zig]
    for i = 1, #zig / 2 - 1 do zs[i], zw[i] = 1, 12 end
    local savedMax = D.FILLET_OUTPUT_MAX
    local fullPts, fullKind = {}, {}
    local fullN, fullFn, fullFb, fullValid, fullReason = D.buildFilletPath(
        zig, zs, zw, 1, 3, fullPts, {}, {}, fullKind, {}, {}, {})
    eq(fullValid, true, "預算充足：8 彎全 fillet 有效")
    eq(fullFn, 8, "預算充足：8 個弧")
    eq(fullFb, 0, "預算充足：零 fallback")
    check(fullReason == nil, "預算充足：無 reason")
    D.FILLET_OUTPUT_MAX = 200
    local pp, pk, psa, psb = {}, {}, {}, {}
    local pn, pfn, pfb, pvalid, preason = D.buildFilletPath(
        zig, zs, zw, 1, 3, pp, {}, {}, pk, psa, psb, {})
    D.FILLET_OUTPUT_MAX = savedMax
    eq(pvalid, true, "預算不足：band 仍有效（不整條放棄）")
    check(preason == nil, "預算不足：不是 capacity 失敗")
    check(pn >= 2 and pn <= 200, "預算不足：輸出 2..上限（實得 " .. pn .. "）")
    check(pfn >= 3, "預算不足：前段仍有弧（實得 " .. pfn .. "）")
    check(pfb >= 3, "預算不足：後段降 fallback（實得 " .. pfb .. "）")
    eq(pfn + pfb, 8, "預算不足：每個彎都被分類")
    -- 弧集中在前段：第一個角是弧、最後一個角保留 source 折點
    eq(pk[1], D.SEG_LINE, "起點段是直線")
    local firstArc, lastArcEnd = nil, nil
    for i = 1, pn - 1 do
        if pk[i] == D.SEG_ARC then firstArc = firstArc or i; lastArcEnd = i end
    end
    check(firstArc ~= nil and firstArc < 60, "第一個彎是弧（實得 " .. tostring(firstArc) .. "）")
    local lastCornerX, lastCornerY = zig[#zig - 3], zig[#zig - 2]
    local keptLast = false
    for i = 1, pn do
        if pp[i * 2 - 1] == lastCornerX and pp[i * 2] == lastCornerY then keptLast = true end
    end
    check(keptLast, "最後一個彎保留 source 折點")
    -- nearestRawSeg 臂窗：弧段的 (sourceA, sourceB)＝(起點最近 raw 段, 終點最近 raw 段)，
    -- 各自必須是該端點真正最近的 raw 段（2026-09-04 起兩端分記：弧貼滿 band 時
    -- 弧中點落在兩臂帶交界，只記終點側會把起點側驗證點判出帶）
    local windowOk, pairOk = true, true
    local function nearestAll(px, py)
        local best, bestD = 1, 1 / 0
        for si = 1, #zig / 2 - 1 do
            local d = D.distanceToSegmentSq(px, py,
                zig[si * 2 - 1], zig[si * 2], zig[si * 2 + 1], zig[si * 2 + 2])
            if d < bestD then best, bestD = si, d end
        end
        return best, bestD
    end
    for i = 1, pn - 1 do
        if pk[i] == D.SEG_ARC then
            local ex, ey = pp[i * 2 + 1], pp[i * 2 + 2]
            local sb = psb[i]
            local _, dBest = nearestAll(ex, ey)
            local dSb = D.distanceToSegmentSq(ex, ey,
                zig[sb * 2 - 1], zig[sb * 2], zig[sb * 2 + 1], zig[sb * 2 + 2])
            if dSb > dBest + 1e-9 then windowOk = false end
            local sx, sy = pp[i * 2 - 1], pp[i * 2]
            local sa = psa[i]
            local _, dBestA = nearestAll(sx, sy)
            local dSa = D.distanceToSegmentSq(sx, sy,
                zig[sa * 2 - 1], zig[sa * 2], zig[sa * 2 + 1], zig[sa * 2 + 2])
            if dSa > dBestA + 1e-9 then pairOk = false end
        end
    end
    check(windowOk, "臂窗 nearestRawSeg：sourceB 與終點全窗最近段一致")
    check(pairOk, "臂窗 nearestRawSeg：sourceA 與起點全窗最近段一致")
end

-- 1108c 長路線圓角滑動窗（buildFilletPath 的 emitFrom）：Driver 換窗靠「從錨點起和整條建的輸出逐位元相同」保住弧長座標。
-- 違規證明：入臂從 emitFrom 起算、不往回找折點＝(sw-same) 紅；窗尾索引沒指到窗尾頂點＝(sw-end) 紅。
scenario("1108c 滑動窗：emitFrom 起建、窗內弧與整條建逐位元相同、窗尾索引、不合法 emitFrom")
do
    -- 鋸齒路：2m 取樣，每 10 點（第 10、20…400 點）左右折 30°，路寬 12；共 406 點＞256
    local zp, zs, zw = { 0, 0 }, {}, {}
    local h, n = 15 * math.pi / 180, D.FILLET_SOURCE_MAX + 150
    for k = 1, n - 1 do
        if k % 10 == 0 then h = -h end
        zp[k * 2 + 1], zp[k * 2 + 2] = zp[k * 2 - 1] + 2 * math.cos(h), zp[k * 2] + 2 * math.sin(h)
        zs[k], zw[k] = 1, 12
    end
    local function build(from)
        local o = { p = {}, k = {}, r = {} }
        o.n, o.fn, o.fb, o.valid, o.reason, o.endOut, o.srcOut = D.buildFilletPath(zp, zs, zw, 1, 3,
            o.p, {}, {}, o.k, {}, {}, o.r, from)
        return o
    end
    local function at(o, src)  -- source 點在輸出裡的索引（照原樣輸出的點座標逐位元相等）
        for i = 1, o.n do
            if o.p[i * 2 - 1] == zp[src * 2 - 1] and o.p[i * 2] == zp[src * 2] then return i end
        end
    end
    local full, one, win = build(nil), build(1), build(125)
    eq(full.reason, "capacity", "(sw-full) 整條建超過 256 點＝capacity")
    eq(full.fn .. "/" .. full.fb, "25/15", "(sw-full) 窗內 25 個弧、窗外 15 個角 fallback")
    local same1 = one.n == full.n and one.endOut == full.endOut
    for i = 1, full.n * 2 do if one.p[i] ~= full.p[i] then same1 = false end end
    check(same1, "(sw-one) emitFrom=1 與不帶參數逐位元相同")
    eq(full.endOut, at(full, D.FILLET_SOURCE_MAX), "(sw-end) 第 6 回傳＝窗尾頂點（第 256 點）的輸出索引")
    eq(win.endOut, at(win, 125 + D.FILLET_SOURCE_MAX - 1), "(sw-end) 窗從 125 起：窗尾是第 380 點")
    eq(win.p[1] .. "," .. win.p[2], zp[249] .. "," .. zp[250], "(sw-start) 輸出從第 125 點起")
    eq(win.fn .. "/" .. win.fb, "25/3", "(sw-win) 窗內 130–370 的 25 個角有弧，380 起 3 個 fallback")
    -- 從第 125 點到舊窗尾前最後一個角（250，出臂被窗尾截短）之前的直段中點（第 245 點）：
    -- 點、段種類、半徑逐位元相同（直段只有中點離兩角都超過切線長，照原樣輸出）
    local j, stop, diff = at(full, 125), at(full, 245), nil
    check(j ~= nil and stop ~= nil, "(sw-same) 兩個比對點都照原樣輸出")
    for m = 1, (stop or 0) - (j or 0) + 1 do
        local f = j + m - 1
        if win.p[m * 2 - 1] ~= full.p[f * 2 - 1] or win.p[m * 2] ~= full.p[f * 2]
                or (f < stop and (win.k[m] ~= full.k[f] or win.r[m] ~= full.r[f])) then
            diff = diff or m
        end
    end
    eq(diff, nil, "(sw-same) 窗內離舊窗尾夠遠的段和整條建逐位元相同")
    -- (sw-cap) 輸出預算在窗內就把大角降成 fallback（Real USA 實機：256 點窗的弧在第 137 點就停了）：窗尾改指第一個降級的角，
    --   整條不到 256 點（不開窗）也一樣有窗尾；換窗的相同範圍與前看距離都以它為準（1108i）
    local perArc = (full.n - n) / full.fn -- 每個弧多出的輸出點
    local savedMax = D.FILLET_OUTPUT_MAX
    D.FILLET_OUTPUT_MAX = D.FILLET_SOURCE_MAX + math.floor(perArc * 12.5)
    local capped = build(nil)
    local shortN = 200
    local sp, ss2, sw2 = {}, {}, {}
    for i = 1, shortN * 2 do sp[i] = zp[i] end
    for i = 1, shortN - 1 do ss2[i], sw2[i] = zs[i], zw[i] end
    local so = { p = {}, k = {} }
    D.FILLET_OUTPUT_MAX = 100 + math.floor(perArc * 6.5)
    so.n, so.fn, so.fb, so.valid, so.reason, so.endOut, so.srcOut = D.buildFilletPath(sp, ss2, sw2, 1, 3, so.p, {}, {}, so.k, {}, {}, {})
    D.FILLET_OUTPUT_MAX = savedMax
    local function srcAt(o, pts, idx) -- 輸出點 idx 是第幾個 source 點（座標逐位元相等）
        for k = 1, #pts / 2 do
            if idx and o.p[idx * 2 - 1] == pts[k * 2 - 1] and o.p[idx * 2] == pts[k * 2] then return k end
        end
    end
    local c = srcAt(capped, zp, capped.endOut)
    check(c ~= nil and c % 10 == 0 and c < D.FILLET_SOURCE_MAX and capped.fn == c / 10 - 1,
        "(sw-cap) 窗尾＝第一個被預算降級的角（第 " .. tostring(c) .. " 點、之前 " .. tostring(capped.fn) .. " 個弧）")
    eq(srcAt(capped, zp, capped.srcOut), D.FILLET_SOURCE_MAX, "(sw-cap) 第 7 回傳＝source 窗尾（第 256 點），給 Driver 在預算窗尾太短時用")
    eq(full.srcOut, full.endOut, "(sw-cap) 預算夠時兩個窗尾是同一點")
    local sc = srcAt(so, sp, so.endOut)
    check(so.reason == nil and sc ~= nil and sc % 10 == 0 and so.fn == sc / 10 - 1,
        "(sw-cap) 不開窗的短路線預算不夠也有窗尾（第 " .. tostring(sc) .. " 點、" .. tostring(so.fn) .. " 個弧）")
    eq(so.srcOut, nil, "(sw-cap) 不開窗的短路線沒有 source 窗尾")
    -- (sw-capsame) 小角（15°）與大角（30°）交錯、預算在窗內用完：從錨點（第 125 點）起建的新窗，到舊窗窗尾的大角入口前
    --   和整條建逐位元相同——預算照順序分，錨點後每個角分到的只會更多（1108i；大角先分時，剩給小角的要看整窗的大角，
    --   錨點後的小角分得不同，Real USA 實機相同範圍在錨點後 300 m 就斷）
    local mp, ms, mw, mh, sgn = { 0, 0 }, {}, {}, 0, 1
    for k = 1, n - 1 do
        if k % 10 == 0 then
            local m = k / 10
            mh = mh + sgn * math.rad(m % 2 == 1 and 15 or 30)
            if m % 2 == 0 then sgn = -sgn end
        end
        mp[k * 2 + 1], mp[k * 2 + 2] = mp[k * 2 - 1] + 2 * math.cos(mh), mp[k * 2] + 2 * math.sin(mh)
        ms[k], mw[k] = 1, 12
    end
    local function mbuild(from)
        local o = { p = {}, k = {}, r = {} }
        o.n, o.fn, o.fb, o.valid, o.reason, o.endOut = D.buildFilletPath(mp, ms, mw, 1, 3, o.p, {}, {}, o.k, {}, {}, o.r, from)
        return o
    end
    local mfull = mbuild(nil)
    D.FILLET_OUTPUT_MAX = D.FILLET_SOURCE_MAX + math.floor((mfull.n - n) / mfull.fn * 30) -- 窗尾約在第 170 點
    local mold, mnew = mbuild(nil), mbuild(125)
    D.FILLET_OUTPUT_MAX = savedMax
    local mEnd = srcAt(mold, mp, mold.endOut)
    local mj -- 第 125 點在舊輸出的索引（照原樣輸出、座標逐位元相等）
    for i = 1, mold.n do if mold.p[i * 2 - 1] == mp[249] and mold.p[i * 2] == mp[250] then mj = i break end end
    local same = 0
    while mj and mj + same <= mold.n and 1 + same <= mnew.n and mold.p[(mj + same) * 2 - 1] == mnew.p[same * 2 + 1]
            and mold.p[(mj + same) * 2] == mnew.p[same * 2 + 2] and mold.k[mj + same] == mnew.k[same + 1]
            and mold.r[mj + same] == mnew.r[same + 1] do
        same = same + 1
    end
    -- 分家點（舊輸出第一個不同的點）到窗尾頂點之間只能是窗尾入臂的直段：新窗替窗尾的角建弧，入彎切點吞掉臂上的共線點，
    --   舊窗最後一個弧必須在分家點之前結束
    local armOnly = mj ~= nil and mj + same <= mold.endOut
    for i = (mj or 1) + same, (mold.endOut or 0) - 1 do
        if mold.k[i] == D.SEG_ARC then armOnly = false end
    end
    check(mEnd ~= nil and mEnd > 135 and mEnd < D.FILLET_SOURCE_MAX and armOnly,
        "(sw-capsame) 錨點起到舊窗尾（第 " .. tostring(mEnd) .. " 點）入臂前逐點相同（座標、段種類、半徑；同到舊輸出第 "
        .. tostring(mj and mj + same - 1) .. " 點、窗尾在 " .. tostring(mold.endOut) .. "）")
    for _, bad in ipairs({ 0, n, 1.5, 0 / 0, math.huge, "5" }) do
        local o = build(bad)
        eq(tostring(o.valid) .. "/" .. tostring(o.reason), "false/window",
            "(sw-bad) emitFrom=" .. tostring(bad) .. " 回 window")
    end
end

-- 1002u：10–20° 小折角也建弧（證明線不再把 15° 量成外接圓 R≈4m），但①切角（弧中點離頂點）≤ FILLET_SMALL_CUT_M，
-- ②建不出來維持 LINE、不標 fallback（不爬行），③輸出預算照窗內順序分（1108i 起；之前大角先分、小弧只用剩下的）。
-- 違規證明：拿掉切角上限＝(1) 紅；小角建不出標 fallback＝(3) 紅；大角先分＝(4) 大角拿到弧、(sw-capsame) 錨點後的小角分得不同 紅。
scenario("1002u 小折角圓角：切角上限、建不出維持 LINE、預算照順序分")
do
    local function corner(deg, w, arm)
        local th = math.rad(deg)
        local pts = { 0, 0, arm, 0, arm + arm * math.cos(th), arm * math.sin(th) }
        local kind, rad = {}, {}
        local n, fn, fb = D.buildFilletPath(pts, { 1, 1 }, { w, w }, 1, 3, {}, {}, {}, kind, {}, {}, rad)
        local rMax, sawFallback = 0, false
        for i = 1, n - 1 do
            if kind[i] == D.SEG_ARC and rad[i] > rMax then rMax = rad[i] end
            if kind[i] == D.SEG_FALLBACK then sawFallback = true end
        end
        return fn, fb, rMax, sawFallback
    end
    -- (1) 15°、臂 60m、路寬 10：臂長（205m）與帶寬（420m）都比切角上限（69.5m）寬鬆＝切角綁
    local fn, fb, r = corner(15, 10, 60)
    eq(fn, 1, "(1) 15° 建弧")
    eq(fb, 0, "(1) 15° 不 fallback")
    near(r * (1 / math.cos(math.rad(7.5)) - 1), D.FILLET_SMALL_CUT_M, 1e-6, "(1) 切角＝上限（R " .. r .. "）")
    -- (2) 9°（< FILLET_SMALL_RAD）：照舊不建弧、不 fallback
    fn, fb = corner(9, 10, 60)
    check(fn == 0 and fb == 0, "(2) 9° 不建弧也不 fallback（fn " .. fn .. "、fb " .. fb .. "）")
    -- (3) 帶寬 ≤ 0（路寬 2.6、halfW 1）：15° 建不出 → LINE、不 fallback；同路寬 25° 照舊 fallback
    local sawFb
    fn, fb, _, sawFb = corner(15, 2.6, 60)
    check(fn == 0 and fb == 0 and not sawFb, "(3) 15° 建不出弧維持 LINE（fn " .. fn .. "、fb " .. fb .. "）")
    fn, fb, _, sawFb = corner(25, 2.6, 60)
    check(fn == 0 and fb == 1 and sawFb, "(3) 同路寬 25° 照舊 fallback")
    -- (4) 40 個 ±15° 小角（每個約 20 點）後接 60° 大角，輸出上限壓到 200：前面的小角先分到弧，分不到的小角退回 LINE、
    --   60° 大角標 fallback；窗尾（第 6 回傳）＝第一個分不到的小角（換窗會在車到它之前補弧）
    local pts, ss, ww = { 0, 0 }, {}, {}
    local h, x, y = 0, 0, 0
    for k = 1, 41 do
        x, y = x + 30 * math.cos(h), y + 30 * math.sin(h)
        pts[#pts + 1], pts[#pts + 2] = x, y
        h = h + math.rad(k <= 40 and (k % 2 == 1 and 15 or -15) or 60)
    end
    x, y = x + 30 * math.cos(h), y + 30 * math.sin(h)
    pts[#pts + 1], pts[#pts + 2] = x, y
    for i = 1, #pts / 2 - 1 do ss[i], ww[i] = 1, 10 end
    local bigX, bigY = pts[#pts - 3], pts[#pts - 2]
    local savedMax = D.FILLET_OUTPUT_MAX
    D.FILLET_OUTPUT_MAX = 200
    local op, ok = {}, {}
    local on, ofn, ofb, ovalid, _, oend = D.buildFilletPath(pts, ss, ww, 1, 3, op, {}, {}, ok, {}, {}, {})
    D.FILLET_OUTPUT_MAX = savedMax
    local bigArc, keptBig = false, false
    for i = 1, on - 1 do
        if ok[i] == D.SEG_ARC then
            local d = (op[i * 2 - 1] - bigX) ^ 2 + (op[i * 2] - bigY) ^ 2
            if d < 20 * 20 then bigArc = true end
        end
    end
    for i = 1, on do
        if op[i * 2 - 1] == bigX and op[i * 2] == bigY then keptBig = true end
    end
    check(ovalid == true and on <= 200, "(4) 輸出 ≤ 上限（" .. on .. "）")
    eq(ofb, 1, "(4) 分不到預算的 60° 大角標 fallback")
    check(not bigArc and keptBig, "(4) 60° 大角留原頂點")
    check(ofn >= 2 and ofn < 40, "(4) 前面的小角照順序分到弧、之後的退回 LINE（弧 " .. ofn .. "）")
    local endSrc
    for k = 1, #pts / 2 do
        if oend and op[oend * 2 - 1] == pts[k * 2 - 1] and op[oend * 2] == pts[k * 2] then endSrc = k end
    end
    eq(endSrc, ofn + 2, "(4) 窗尾＝第一個分不到的小角（source " .. tostring(endSrc) .. "）")
end

-- 1235（卡 #771，2026-12-31 使用者裁定）：4–10° 的小折角只有剛出同方向的彎（往回 37 m 內第一個 ≥10° 折角同方向）才建 R 75–130 的弧。
-- 違規證明（temp/card771/fix/vp）：不判剛出彎（全部小折角都補）＝(alone)／(opp)／(far) 紅；不看方向＝(opp) 紅；往回找不越過滑動窗起點
--   ＝(slide) 紅；小弧從輸出預算扣＝(cap) 紅；半徑下限用 rMin＝(arm)／(band) 紅；臂照大角穿越共線取樣點、
--   拿掉 armSwallowed＝(join) 紅。
scenario("1235 剛出彎的小折角：真實路燈路線會補，單獨的／反方向的／太遠的／臂太短的不補")
do
    local function build(pts, w, from, halfW)
        local n = #pts / 2
        local ss, ww = {}, {}
        for i = 1, n - 1 do ss[i], ww[i] = 1, w end
        local o = { p = {}, k = {}, r = {}, w = ww }
        o.n, o.fn, o.fb, o.valid, o.reason, o.endOut = D.buildFilletPath(pts, ss, ww, halfW or 0.8, 2.64, o.p, {}, {}, o.k, {}, {}, o.r, from)
        return o
    end
    -- 輸出裡的弧：起迄索引、半徑、總轉角（度）、兩端切線交點＝折點
    local function arcs(o)
        local list, i = {}, 1
        while i <= o.n - 1 do
            if o.k[i] == D.SEG_ARC then
                local e, len = i, 0
                while e < o.n - 1 and o.k[e + 1] == D.SEG_ARC and o.r[e + 1] == o.r[i] do e = e + 1 end
                for q = i, e do
                    len = len + math.sqrt((o.p[q * 2 + 1] - o.p[q * 2 - 1]) ^ 2 + (o.p[q * 2 + 2] - o.p[q * 2]) ^ 2)
                end
                list[#list + 1] = { i = i, e = e, r = o.r[i], deg = math.deg(len / o.r[i]) }
                i = e
            end
            i = i + 1
        end
        return list
    end
    local function tinyArc(o) -- 唯一的小弧（轉角 <10°）；沒有＝nil、多於一個＝紅
        local t
        for _, a in ipairs(arcs(o)) do
            if a.deg < 9.99 then check(t == nil, "同一條短路線只有一個小弧"); t = a end
        end
        return t
    end
    -- 由長度與轉角（度，＋＝航向遞增＝往右）排出折線
    local function bendy(legs)
        local pts, h, x, y = { 0, 0 }, 0, 0, 0
        for _, g in ipairs(legs) do
            x, y = x + g[1] * math.cos(h), y + g[1] * math.sin(h)
            pts[#pts + 1], pts[#pts + 2] = x, y
            h = h + math.rad(g[2] or 0)
        end
        return pts
    end
    -- (real) 正式服貼上路燈／樹的三處真實路線（source 點、路寬照片段）
    local real = {
        { "第一根路燈（5.2° 左、前一個 21.6°）", 6, 0.8, 5261.0554486871215, 8155.642300663653, { 5141, 8163, 5142.5, 8163, 5242.5, 8163,
            5261.0554486871215, 8155.642300663653, 5287.444310858901, 8142.302875829566, 5292, 8140, 5320, 8111 } },
        { "第二根路燈（7.1° 左、前一個 21°）", 6, 0.82, 5289, 7873.5, { 5292, 7902.5, 5301, 7896.5, 5318.5, 7880, 5309.5, 7875.5,
            5289, 7873.5, 5270.5, 7874, 5255.5, 7868.5, 5245, 7859.5 } },
        { "松樹（5.8° 左）", 5, 1.0, 4402.5, 7150, { 4419, 7166, 4416, 7161, 4411, 7154, 4402.5, 7150, 4394, 7147, 4386.5, 7144.5,
            4372.5, 7145 } },
    }
    for _, c in ipairs(real) do
        local o = build(c[6], c[2], nil, c[3])
        local hit
        for _, a in ipairs(arcs(o)) do
            for q = a.i, a.e do
                if a.deg < 9.99 and (o.p[q * 2 - 1] - c[4]) ^ 2 + (o.p[q * 2] - c[5]) ^ 2 < 1 then hit = a end
            end
        end
        check(hit ~= nil and hit.r >= D.FILLET_TINY_R_MIN and hit.r <= D.FILLET_TINY_R_MAX,
            "(real) " .. c[1] .. "會補（R " .. tostring(hit and hit.r) .. "）")
    end
    -- 基準：20° 右彎、30 m 後 6° 右
    local base20 = { { 60, 20 }, { 30, 6 }, { 60 } }
    local t = tinyArc(build(bendy(base20), 8))
    check(t ~= nil and math.abs(t.deg - 6) < 0.01, "(base) 剛出 20° 右彎 30 m 的 6° 右小折角會補")
    check(tinyArc(build(bendy({ { 60, -20 }, { 30, -6 }, { 60 } }), 8)) ~= nil, "(base) 往左同樣會補")
    check(tinyArc(build(bendy({ { 60 }, { 30, 6 }, { 60 } }), 8)) == nil, "(alone) 同樣 6° 的單獨小折角不補")
    check(tinyArc(build(bendy({ { 60, 9 }, { 30, 6 }, { 60 } }), 8)) == nil, "(alone) 前面只有 9° 的小折角：不算剛出彎，兩個都不補")
    check(tinyArc(build(bendy({ { 60, 20 }, { 30, -6 }, { 60 } }), 8)) == nil, "(opp) 剛出右彎接左小折角不補")
    check(tinyArc(build(bendy({ { 60, 20 }, { 12, -12 }, { 18, 6 }, { 60 } }), 8)) == nil, "(opp) 最近的彎是反方向：不補")
    check(tinyArc(build(bendy({ { 60, 99 }, { 14, 6 }, { 60 } }), 8)) ~= nil, "(hair) 剛出 99° 的彎會補")
    check(tinyArc(build(bendy({ { 60, 101 }, { 14, 6 }, { 60 } }), 8)) == nil, "(hair) 剛出 101° 的反折（沒有圓弧、車用爬的）不補")
    check(tinyArc(build(bendy({ { 60, 20 }, { 36.9, 6 }, { 60 } }), 8)) ~= nil, "(far) 離彎 36.9 m 會補")
    check(tinyArc(build(bendy({ { 60, 20 }, { 37.1, 6 }, { 60 } }), 8)) == nil, "(far) 離彎 37.1 m 不補")
    check(tinyArc(build(bendy({ { 60, 20 }, { 30, 3.9 }, { 60 } }), 8)) == nil, "(deg) 3.9° 不補")
    check(tinyArc(build(bendy({ { 60, 20 }, { 30, 4.1 }, { 60 } }), 8)) ~= nil, "(deg) 4.1° 會補")
    -- 45% 臂長 ÷ tan(3°)：臂 8.8 m＝R 75.6、8.6 m＝R 73.8
    check(tinyArc(build(bendy({ { 60, 20 }, { 30, 6 }, { 8.8 } }), 8)) ~= nil, "(arm) 出臂 8.8 m（R 75.6）會補")
    local o = build(bendy({ { 60, 20 }, { 30, 6 }, { 8.6 } }), 8)
    check(tinyArc(o) == nil and o.fb == 0 and o.k[o.n - 1] == D.SEG_LINE, "(arm) 出臂 8.6 m 做不出 R 75：不補、維持 LINE、不爬行")
    -- 路面帶只剩 3 cm：弧中點離兩臂約 0.03·…，R 75 出帶就不補，不往更小的半徑找
    o = build(bendy(base20), 2 * (0.8 + D.ROAD_EDGE_MARGIN) + 0.06)
    check(tinyArc(o) == nil, "(band) 路面帶容不下 R 75：不補（不縮成更小的弧）")
    -- (over) 連續兩個小折角、小折角後緊接下一個彎：各弧切點順序往前、不折返（重疊＝輸出折線倒退，相鄰段差 >90°）
    for name, legs in pairs({
        ["兩個小折角"] = { { 60, 20 }, { 14, 6 }, { 14, 6 }, { 60 } },
        ["小折角後接下一個彎"] = { { 60, 20 }, { 14, 6 }, { 10, 40 }, { 60 } },
        ["小折角後接反向彎"] = { { 60, 20 }, { 14, 6 }, { 10, -40 }, { 60 } },
    }) do
        local oo = build(bendy(legs), 8)
        local tiny, worst, srcLen, outLen, big = 0, 0, 0, 0, 0
        for _, a in ipairs(arcs(oo)) do if a.deg < 9.99 then tiny = tiny + 1 else big = big + 1 end end
        for _, g in ipairs(legs) do srcLen = srcLen + g[1] end
        local ph
        for q = 1, oo.n - 1 do
            local dx, dy = oo.p[q * 2 + 1] - oo.p[q * 2 - 1], oo.p[q * 2 + 2] - oo.p[q * 2]
            outLen = outLen + math.sqrt(dx * dx + dy * dy)
            local h = math.atan(dy, dx)
            if ph and math.abs(h - ph) > worst then worst = math.abs(h - ph) end
            ph = h
        end
        check(tiny == (name == "兩個小折角" and 2 or 1) and big == (name == "兩個小折角" and 1 or 2) and worst < math.rad(3)
            and outLen <= srcLen + 1e-9, string.format("(over) %s：%d 個小弧、%d 個大弧、相鄰段最多差 %.2f°、長度 %.2f ≤ %.2f", name,
            tiny, big, math.deg(worst), outLen, srcLen))
    end
    -- (cap) 輸出上限在長路線中段用完：補小弧不改變任何一個大彎分不分得到弧、也不改窗尾
    local legs = {}
    for k = 1, 40 do
        local sg = k % 2 == 1 and 1 or -1
        legs[#legs + 1], legs[#legs + 2] = { 60, sg * 30 }, { 25, sg * 6 }
    end
    legs[#legs + 1] = { 60 }
    local cp = bendy(legs)
    local savedMax, savedTiny = D.FILLET_OUTPUT_MAX, D.FILLET_TINY_RAD
    D.FILLET_OUTPUT_MAX = 500
    local on = build(cp, 8)
    D.FILLET_TINY_RAD = D.FILLET_SMALL_RAD -- 關掉小弧＝1229w
    local off = build(cp, 8)
    D.FILLET_OUTPUT_MAX, D.FILLET_TINY_RAD = savedMax, savedTiny
    local function bigs(q)
        local s, t2 = {}, 0
        for _, a in ipairs(arcs(q)) do
            if a.deg < 9.99 then t2 = t2 + 1 else s[#s + 1] = string.format("%.17g,%.17g,%.17g", q.p[a.i * 2 - 1], q.p[a.i * 2], a.r) end
        end
        return table.concat(s, ";"), #s, t2
    end
    local s1, b1, t1 = bigs(on)
    local s0, b0, t0 = bigs(off)
    check(s1 == s0 and b0 > 5 and b0 < 40 and t0 == 0 and t1 >= b1 and on.fb == off.fb
        and on.p[on.endOut * 2 - 1] == off.p[off.endOut * 2 - 1] and on.p[on.endOut * 2] == off.p[off.endOut * 2],
        string.format("(cap) 輸出上限用完：大彎的弧照舊（%d→%d 個、小弧 %d 個）、降級的彎 %d→%d、窗尾不動", b0, b1, t1, off.fb, on.fb))
    -- (slide) 滑動窗起點落在彎與小折角之間：新窗看不到那個彎的弧，小弧仍和整條建逐位元相同
    local sp = bendy({ { 60, 20 }, { 15 }, { 15, 6 }, { 60, 25 }, { 60 } })
    local full, win = build(sp, 8), build(sp, 8, 3)
    local ft, wt = tinyArc(full), tinyArc(win)
    local same = ft ~= nil and wt ~= nil and ft.e - ft.i == wt.e - wt.i
    for q = 0, same and ft.e - ft.i + 1 or -1 do
        if full.p[(ft.i + q) * 2 - 1] ~= win.p[(wt.i + q) * 2 - 1] or full.p[(ft.i + q) * 2] ~= win.p[(wt.i + q) * 2] then same = false end
    end
    check(same and win.p[1] == sp[5] and win.p[2] == sp[6], "(slide) 窗起點在彎與小折角之間：小弧與整條建逐位元相同")
    -- (join) 小弧只用緊鄰段（1235 審查）：共線臂穿越 1–2° 的取樣點時，切點偏離被蓋過的點、留下的點又貼著切點＝約 80° 假折角；
    -- 滑動窗起點落在切線裡＝180° 倒鉤。後面那個 25° 彎的弧照舊
    for name, c in pairs({
        ["入臂有歪的短段"] = { { { 60, 21 }, { 23.17 }, { 5.83, 1 }, { 1, 6 }, { 60, 25 }, { 60 } } },
        ["出臂有歪的短段"] = { { { 60, 21 }, { 30, 6 }, { 1, 1 }, { 5.83 }, { 54, 25 }, { 60 } } },
        ["兩個小折角共用歪的短段"] = { { { 60, 21 }, { 15, 6 }, { 2.8, 1.8 }, { 5 }, { 5.2, 1.8 }, { 1, 6 }, { 60, 25 }, { 60 } } },
        ["前一個彎吞掉歪的取樣點"] = { { { 60, 35 }, { 1, 1.8 }, { 13, 6 }, { 60, 25 }, { 60 } } },
        ["前一個彎吞掉五個 0.05° 的取樣點"] = { { { 60, 35 }, { 0.2, 0.05 }, { 0.2, 0.05 }, { 0.2, 0.05 }, { 0.2, 0.05 }, { 0.2, 0.05 }, { 15, 6 }, { 60, 25 }, { 60 } } },
        ["取樣點剛好在前一個彎的切點上"] = { { { 60, 35 }, { 1, 1.8 }, { 8.0000000005 }, { 11, 6 }, { 60, 25 }, { 60 } } },
        ["後一個彎吞掉歪的取樣點"] = { { { 60, 21 }, { 30, 6 }, { 13, 1.8 }, { 1, 25 }, { 60 } } },
        ["窗起點在切線裡"] = { { { 60, 20 }, { 29 }, { 1, 6 }, { 60, 25 }, { 60 } }, 3 },
    }) do
        local q, worst, big, ph = build(bendy(c[1]), 8, c[2]), 0, 0, nil
        for i = 1, q.n - 1 do
            local h = math.atan(q.p[i * 2 + 2] - q.p[i * 2], q.p[i * 2 + 1] - q.p[i * 2 - 1])
            if ph and math.abs(h - ph) > worst then worst = math.abs(h - ph) end
            ph = h
        end
        for _, a in ipairs(arcs(q)) do if a.deg > 24 and a.deg < 26 then big = big + 1 end end
        check(tinyArc(q) == nil and worst < math.rad(6.3) and big == 1,
            string.format("(join) %s：不補、相鄰段最多差 %.1f°（小折角自己 6°）、後面的彎照舊", name, math.deg(worst)))
    end
    -- (slide) 後一個小折角剛好是舊窗的窗尾（舊窗不建它、新窗建）：前一個小弧兩窗逐位元相同
    local wl = {}
    local nb = D.FILLET_SOURCE_MAX - 3 -- 第 FILLET_SOURCE_MAX 點（舊窗尾）＝第二個小折角
    for k = 1, nb do wl[k] = { 8, k == nb and 21 or 0 } end
    wl[nb + 1], wl[nb + 2], wl[nb + 3] = { 15, 6 }, { 14, 6 }, { 60 }
    for _ = 1, 40 do wl[#wl + 1] = { 8 } end
    local function firstTiny(q)
        local t2, c2 = nil, 0
        for _, a in ipairs(arcs(q)) do if a.deg < 9.99 then t2, c2 = t2 or a, c2 + 1 end end
        return t2, c2
    end
    local wp = bendy(wl)
    local w1, w2 = build(wp, 8), build(wp, 8, 100)
    local a1, c1 = firstTiny(w1)
    local a2, c2 = firstTiny(w2)
    local eq = a1 ~= nil and a2 ~= nil and a1.e - a1.i == a2.e - a2.i
    for q = 0, eq and a1.e - a1.i + 1 or -1 do
        if w1.p[(a1.i + q) * 2 - 1] ~= w2.p[(a2.i + q) * 2 - 1] or w1.p[(a1.i + q) * 2] ~= w2.p[(a2.i + q) * 2] then eq = false end
    end
    check(eq and c1 == 1 and c2 == 2, string.format("(slide) 後一個小折角在舊窗尾：前一個小弧兩窗逐位元相同（舊窗 %d 個、新窗 %d 個）", c1, c2))
end

scenario("hot scalar helpers do not retain per-call tables")
collectgarbage("collect")
local kb0 = collectgarbage("count")
local vv, aa = 0, 0
for i = 1, 50000 do
    vv, aa = D.jerkCommand(vv, aa, 20, 0.016, 2.5, 6, 2)
    D.fullSpeedGate(true, true, true, true, true, true, true, true, true, true, true, true)
    D.visibilityCapKmh(110, 0.5, 3, 2)
    D.shiftLength(2, 10, 3.5, 0.1, 2, 2)
end
collectgarbage("collect")
local kb1 = collectgarbage("count")
check(kb1 - kb0 < 16, "hot scalar calls retained <16KB（實得 " .. tostring(kb1 - kb0) .. "KB）")

scenario("alignmentCapKmh：彎中常態姿態不罰、爬行地板無條件（2026-09-01 s060/s062）")
-- 彎中 err 11.5°（<15°）、lat 在容差內：正常過彎姿態不受罰（舊 5° 閾值會壓 0.25×）
eq(D.alignmentCapKmh(40, 0.20, 0.3, 0.5, true), 40, "err<15° 且 lat 在容差內不壓速")
-- s060 調頭現場：err 118°、lat 3、target 12（Follower 調頭爬行）→ 地板 12
-- （舊條件地板只在 target>12 生效，12×0.2=2.4 → 引擎 bang-bang 執行不出＝僵死）
eq(D.alignmentCapKmh(12, 2.06, 3.0, 0.5, false), 12, "調頭姿態 target 12 地板保住爬行")
-- target 已低於爬行（近終點制動段）：全額放行，不再打折
eq(D.alignmentCapKmh(8, 2.06, 3.0, 0.5, false), 8, "target<12 全額傳遞")
-- 未對齊仍壓（err 34°>15°）但絕不低於爬行檔
local ac = D.alignmentCapKmh(40, 0.6, 0.3, 0.5, true)
check(ac < 40 and ac >= 12, "err 34° 仍壓速但不低於爬行（實得 " .. tostring(ac) .. "）")
-- 1014h：已在門檻內（err 8°、lat 0.3 ≤ latTol 0.5）只是還沒 settle（等 ALIGN_HOLD_MS）：不套 85%；遲滯帶（err 16°、ratio
-- 0.94）還沒 settle：照 85%。違規證明：85% 不看 ratio＝第一條紅；整個拿掉 settle＝第二條紅。
eq(D.alignmentCapKmh(40, 0.14, 0.3, 0.5, false), 40, "(align-settle) 門檻內、等 settle：不套 85%")
eq(D.alignmentCapKmh(40, 16 * math.pi / 180, 0.3, 0.5, false), 40 * 0.85, "(align-settle) 遲滯帶、未 settle：照 85%")

scenario("buildFilletPath：臂長預算按角間距、不按取樣段（2026-09-01 過彎太慢定罪）")
-- 4m 取樣、兩臂各 12m 的 90° 路口（住宅區真實幾何）＋皮卡 rMin 5：
-- 舊版預算按取樣段（4×0.45=1.8 < rMin）→ 整批 fallback 爬行 7 km/h。
-- 新版共線點不吃預算 → r=0.45×12=5.4 ≥ rMin → fillet 成功。
do
    local pts = {0,0, 4,0, 8,0, 12,0, 12,4, 12,8, 12,12}
    local oR = {}
    local count, fN, fbN, valid = D.buildFilletPath(
        pts, {1,1,1,1,1,1}, {7,7,7,7,7,7}, 0.9, 5, {}, {}, {}, {}, {}, {}, oR)
    local rMax = 0
    for i = 1, count do if oR[i] and oR[i] > rMax then rMax = oR[i] end end
    check(valid == true and fN == 1 and fbN == 0,
        "4m 取樣 12m 臂 90° 角 fillet 成功（fillet=" .. tostring(fN)
        .. " fallback=" .. tostring(fbN) .. "）")
    check(rMax >= 5, "半徑吃滿角間臂（實得 " .. tostring(rMax) .. "）")
    -- 對照：真短臂（4m 到頭）幾何真的不夠 → 照舊 fallback 爬行
    local c2, f2, fb2 = D.buildFilletPath(
        {0,0, 4,0, 4,4}, {1,1}, {7,7}, 0.9, 5, {}, {}, {}, {}, {}, {}, {})
    check(f2 == 0 and fb2 == 1, "真 4m 短臂照舊 fallback（安全語意保留）")
    -- Z 字相鄰雙角共享 10m 臂：各吃 45%、合計 ≤90% 不重疊
    local o3R = {}
    local c3, f3, fb3 = D.buildFilletPath(
        {0,0, 5,0, 10,0, 10,5, 10,10, 15,10, 20,10},
        {1,1,1,1,1,1}, {7,7,7,7,7,7}, 0.9, 3, {}, {}, {}, {}, {}, {}, o3R)
    local r3 = 0
    for i = 1, c3 do if o3R[i] and o3R[i] > r3 then r3 = o3R[i] end end
    check(f3 == 2 and fb3 == 0 and r3 * 2 <= 10 + 1e-9,
        "相鄰雙角共享臂不重疊（r=" .. tostring(r3) .. "）")
    -- 被弧跨過的共線取樣點不得輸出（2026-09-02 s035 實機：T 字切點距真角 3.1m、
    -- tangent 5.5m，輸出「切點→退回 tangent 點→弧」＝導航線倒鉤、車壓到 12 km/h）。
    -- 同一條 12m 臂：tangent 5.4 吞掉 (8,0) 與 (12,4)，(4,0)／(12,8) 在跨距外保留。
    local oP, oK = {}, {}
    local oc = D.buildFilletPath(pts, {1,1,1,1,1,1}, {7,7,7,7,7,7}, 0.9, 5,
        oP, {}, {}, oK, {}, {}, {})
    local worstTurn, saw8, saw4 = 0, false, false
    for i = 2, oc - 1 do
        local ax, ay = oP[i*2-1] - oP[i*2-3], oP[i*2] - oP[i*2-2]
        local bx, by = oP[i*2+1] - oP[i*2-1], oP[i*2+2] - oP[i*2]
        local la, lb = math.sqrt(ax*ax + ay*ay), math.sqrt(bx*bx + by*by)
        if la > 1e-9 and lb > 1e-9 then
            local c = (ax*bx + ay*by) / (la*lb)
            if c < -1 then c = -1 elseif c > 1 then c = 1 end
            local deg = math.deg(math.acos(c))
            if deg > worstTurn then worstTurn = deg end
        end
    end
    for i = 1, oc do
        if oP[i*2-1] == 8 and oP[i*2] == 0 then saw8 = true end
        if oP[i*2-1] == 4 and oP[i*2] == 0 then saw4 = true end
    end
    check(worstTurn < 45, "弧跨過的共線點不輸出＝無倒鉤（最大折角 "
        .. string.format("%.1f", worstTurn) .. "°）")
    check(not saw8, "tangent 跨距內的共線點 (8,0) 被吞掉")
    check(saw4, "跨距外的共線點 (4,0) 保留")
end
-- 帶檢查沿共線臂鏈（2026-09-04 實機定罪：主 MOD 在 cell 邊界預切的共線點落在彎
-- 頂點旁 1m，舊 filletFits 只查緊鄰兩段的膠囊 → 弧一過 1m 端點即「出帶」→ 二分
-- 縮到 R=15、27° 公路彎 26 km/h）。契約：頂點兩側各多一個共線點，半徑與無該點
-- 時相同；離線點（>2°）仍是真折點、不得被當共線臂（安全語意保留）。
do
    local function maxR(pts)
        local n = #pts / 2
        local ss, ww = {}, {}
        for i = 1, n - 1 do ss[i], ww[i] = 1, 8 end
        local oR = {}
        local count, fN, fbN = D.buildFilletPath(pts, ss, ww, 0.85, 2.9, {}, {}, {}, {}, {}, {}, oR)
        local r = 0
        for i = 1, count do if oR[i] and oR[i] > r then r = oR[i] end end
        return r, fN, fbN
    end
    local bend = {6100,5725, 6226.5,5662.5, 6289.5,5631, 6531,5631}
    local rRaw = maxR(bend)
    check(rRaw > 90, "27° 公路彎（8m 路）圓角 R>90（實得 " .. string.format("%.1f", rRaw) .. "）")
    local rCut = maxR({6100,5725, 6226.5,5662.5, 6288.6,5631.45, 6289.5,5631, 6290.5,5631, 6531,5631})
    near(rCut, rRaw, 1e-6, "頂點兩側各 1m 的共線切點不縮半徑（cell 邊界預切）")
    local rCut8 = maxR({6100,5725, 6226.5,5662.5, 6289.5,5631, 6297.5,5631, 6531,5631})
    near(rCut8, rRaw, 1e-6, "彎後 8m 共線點不縮半徑")
    local _, fOff, fbOff = maxR({6100,5725, 6226.5,5662.5, 6289.5,5631, 6291.5,5631.3, 6531,5631})
    check(fOff == 0 and fbOff >= 1, "彎後 2m 的離線點（8.5°）是真折點：不建弧、保留折點爬行")
end

scenario("classifyIntent：優先序與八輪衝突的 characterization 矩陣（重構階段 1）")
-- 參數順序：currentBlocked, reached, dynamicsFault, recovering, rotating,
--           blockedStop, followHold, returnHold, visCap, squeeze, warm,
--           returnUnsafe, sensorReady
local function intent(over)
    local p = { false, false, false, false, false,
        false, false, false, 40, false, false, false, true }
    for k, v in pairs(over) do p[k] = v end
    return D.classifyIntent(p[1], p[2], p[3], p[4], p[5], p[6], p[7],
        p[8], p[9], p[10], p[11], p[12], p[13])
end
-- 基本態
eq(intent({}), "GO", "全清＝GO")
eq(intent({ [1] = true }), "STOP", "contact＝STOP")
eq(intent({ [2] = true }), "STOP", "reached＝STOP")
eq(intent({ [3] = true }), "STOP", "dynamicsFault＝STOP")
eq(intent({ [4] = true }), "RECOVER", "恢復鏈進行中＝RECOVER")
eq(intent({ [5] = true }), "ROTATE", "調頭姿態＝ROTATE")
eq(intent({ [6] = true }), "WAIT", "blockedStop＝WAIT")
eq(intent({ [7] = true }), "WAIT", "followHold＝WAIT")
eq(intent({ [8] = true }), "WAIT", "returnHold＝WAIT")
eq(intent({ [9] = 0 }), "WAIT", "可視歸零＝WAIT（衝突 2：壓停不是卡死）")
eq(intent({ [10] = true }), "CRAWL", "squeeze＝CRAWL")
eq(intent({ [11] = true }), "CRAWL", "首輪掃描前＝CRAWL")
eq(intent({ [13] = false }), "CRAWL", "感知未就緒＝CRAWL")
-- 優先序（衝突史核心）
eq(intent({ [1] = true, [4] = true, [5] = true }), "STOP",
    "contact 蓋過 recover/rotate")
eq(intent({ [4] = true, [5] = true, [9] = 0 }), "RECOVER",
    "恢復鏈蓋過 rotate 與可視歸零")
eq(intent({ [5] = true, [9] = 0 }), "ROTATE",
    "衝突 5：調頭不因可視歸零降級成 WAIT（幾何盲區豁免的意圖化）")
eq(intent({ [5] = true, [6] = true }), "ROTATE",
    "衝突 5：調頭不因走廊反向掃 blocked 降級成 WAIT")
eq(intent({ [6] = true, [10] = true }), "WAIT",
    "WAIT 蓋 CRAWL（停等優先於爬行）")
eq(intent({ [9] = 0, [13] = false }), "WAIT",
    "可視歸零蓋感知未就緒")
-- MIN_EXEC 契約（階段 2 首步）：可視低於最低可執行速度＝執行不出的減速
-- 要求＝WAIT；恰在門檻上＝GO（powered command 非 0 即 ≥MIN_EXEC）。
eq(intent({ [9] = 0.5 }), "WAIT", "visCap 0.5 < MIN_EXEC＝WAIT（不准抬 target 蓋煞停證明）")
eq(intent({ [9] = D.MIN_EXEC_KMH - 0.01 }), "WAIT", "visCap 恰低於 MIN_EXEC＝WAIT")
eq(intent({ [9] = D.MIN_EXEC_KMH }), "GO", "visCap 恰等於 MIN_EXEC＝GO")
check(D.MIN_EXEC_KMH >= 8 and D.MIN_EXEC_KMH <= 12,
    "MIN_EXEC 落在引擎 bang-bang 可執行帶（實得 " .. tostring(D.MIN_EXEC_KMH) .. "）")

scenario("waitProgressed：停等預算的真進度判準（階段 2 主體 1）")
-- TRACK：沿線淨前進滿 10m 才算真進度；9.99m 不算（零星蠕動不得續命）
check(D.waitProgressed(false, false, D.WAIT_PROGRESS_M, 0, 0),
    "TRACK 淨前進 10m＝真進度")
check(not D.waitProgressed(false, false, D.WAIT_PROGRESS_M - 0.01, 0, 0),
    "TRACK 淨前進 9.99m 不算")
check(not D.waitProgressed(false, false, -20, 0, 0), "沿線倒退不算進度")
-- ROTATE：原地轉的沿線 s 無意義，只認角誤差收斂
check(D.waitProgressed(true, false, 0, 0, D.WAIT_CONVERGE_RAD),
    "ROTATE 角誤收斂 5°＝真進度")
check(not D.waitProgressed(true, false, 999, 999, 0),
    "ROTATE 不吃沿線／橫偏進度（幾何盲區）")
check(not D.waitProgressed(true, false, 0, 0, -0.5),
    "ROTATE 角誤擴大不算進度")
-- RETURN：回線中沿線前進不代表回到車道，只認橫偏收斂
check(D.waitProgressed(false, true, 0, D.WAIT_CONVERGE_M, 0),
    "RETURN 橫偏收斂 0.5m＝真進度")
check(not D.waitProgressed(false, true, 999, 0, 999),
    "RETURN 不吃沿線／角誤進度（平行爬行不是回線）")
-- ROTATE 優先於 RETURN（調頭姿態下橫偏無意義）
check(not D.waitProgressed(true, true, 0, 99, 0),
    "ROTATE 蓋 RETURN 判準")
-- 非有限值一律 fail-closed（寧可交還玩家，不可假續命）
check(not D.waitProgressed(false, false, 0 / 0, 0, 0), "ds NaN fail-closed")
check(not D.waitProgressed(true, false, 0, 0, 1 / 0 - 1 / 0), "dErr NaN fail-closed")
check(not D.waitProgressed(false, true, 0, 0 / 0, 0), "dLat NaN fail-closed")
check(D.WAIT_PROGRESS_M >= 5 and D.WAIT_CONVERGE_M > 0 and D.WAIT_CONVERGE_RAD > 0,
    "預算門檻常數皆為正且 TRACK 門檻不低於 5m")

scenario("blockedNear：blocked 煞停判距以世界距離為權威（s045/s051 定罪）")
-- s045 實機重現：投影說車距群 1m（rs 39.5、bs 40.5），世界實距 18m。
-- 舊弧長判定＝25m 外停死；世界距離（呼叫端存的群最近擋線點）＝滑行接近。
-- s051 補課：點雲成員資格不可用弧長（blockS 舊快照 vs hardS 新快照脫節、
-- members=0 永遠退弧長）——簽名改吃 blockHitX/Y 座標錨。
check(not D.blockedNear(40.5, 39.5, 10, 10668, 9711, 10665.5, 9729.5),
    "投影差 1m 但世界距 18.7m＝不停（滑行接近）")
check(D.blockedNear(40.5, 39.5, 10, 10666, 9721, 10665.5, 9729.5),
    "世界距 8.5m＝煞停（同一錨點，車真的近了）")
-- 座標錨缺失→退投影弧長差（保守分支沒有擋線點）
check(D.blockedNear(40.5, 39.5, 10, 10668, 9711, nil, nil),
    "無錨退弧長：39.5 >= 30.5＝停")
check(not D.blockedNear(40.5, 25.0, 10, 10668, 9711, nil, nil),
    "無錨退弧長：25 < 30.5＝滑行")
-- fail-closed：輸入不可信一律煞停
check(D.blockedNear(0 / 0, 39.5, 10, 10668, 9711, 10665.5, 9729.5),
    "blockS NaN fail-closed")
check(D.blockedNear(40.5, 0 / 0, 10, 10668, 9711, nil, nil),
    "sNow NaN 且無錨 fail-closed")
check(D.blockedNear(40.5, 39.5, 10, 0 / 0, 9711, 10665.5, 9729.5),
    "車座標 NaN＝座標路徑失效退弧長（39.5>=30.5 停）")
-- corner 檔距（8m）同函式共用
check(not D.blockedNear(40.5, 39.5, 8, 10666, 9721, 10665.5, 9729.5),
    "corner 檔 8m：世界距 8.5m＝還不停")
-- 第二回傳＝世界距（telemetry wd）；退弧長時 nil
local _, wdA = D.blockedNear(40.5, 39.5, 10, 10668, 9711, 10665.5, 9729.5)
check(wdA ~= nil and wdA > 18 and wdA < 19, "第二回傳＝世界距 18.x")
local _, wdB = D.blockedNear(40.5, 39.5, 10, 10668, 9711, nil, nil)
check(wdB == nil, "退弧長時第二回傳 nil")

scenario("perceptionEffective：玩家可調視距在給定每幀預算下的有效範圍（0909b）")
do
    -- 契約（下面每個期望值的唯一來源，手算不讀 production 推導）：可選 48/80/120/160/200、
    -- 預設120、硬上限240、有效地板24、名目輪時目標375ms。本情境固定 near=2（車前 2m 起掃）與
    -- stepsPerFrame=4（60 FPS 以上的 56 格／14 條），所以「預算內的請求距離」＝2＋4×375/frameMs，與請求值取小。
    -- Sensor 實際傳入的額度自 0929o 起隨幀時放大（見下方 scanBudget 情境），這裡只驗換算與夾限。
    local N, F = 2, 4
    local frames = { 6, 8, 10, 12, 16, 20, 25, 33, 50, 100, 250 }
    local badOption = 0
    for i = 1, #D.PERCEPTION_DISTANCES do
        local m = D.PERCEPTION_DISTANCES[i]
        if m < D.PERCEPTION_MIN_EFFECTIVE_M or m > D.PERCEPTION_HARD_MAX_M then
            badOption = badOption + 1
        end
        if i > 1 and m <= D.PERCEPTION_DISTANCES[i - 1] then badOption = badOption + 1 end
    end
    eq(badOption, 0, "每個檔位都落在 [地板, 硬上限] 內且嚴格遞增（不給執行不出的設定）")
    -- 幀長 → 有效範圍
    near(D.perceptionEffective(120, 8, F, N), 120, 1e-12,
        "125fps：120m請求全額給，不無故縮短")
    near(D.perceptionEffective(120, 20, F, N), 77, 1e-12,
        "50fps：同一請求縮到77m")
    near(D.perceptionEffective(120, 100, F, N), 24, 1e-12,
        "10fps：預算不足時保留24m最低範圍")
    near(D.perceptionEffective(120, 250, F, N), 24, 1e-12, "4fps：仍是地板 24，不歸零")
    near(D.perceptionEffective(200, 6, F, N), 200, 1e-12,
        "高幀率把 200m 檔完整交付（不被 110m 那種隱含天花板寫死）")
    local prev, mono = nil, true
    for i = 1, #frames do
        local e = D.perceptionEffective(200, frames[i], F, N)
        if prev ~= nil and e > prev then mono = false end
        prev = e
    end
    check(mono, "有效範圍對幀長單調不增（幀變長只會看得更近）")
    -- 請求端的夾限與 fail-safe
    near(D.perceptionEffective(999, nil, nil, N), 240, 1e-12, "超上限請求夾到 240")
    near(D.perceptionEffective(241, 4, F, N), 240, 1e-12, "241 也夾 240（快幀不放行超限）")
    near(D.perceptionEffective(0 / 0, 8, F, N), 120, 1e-12,
        "NaN 請求退預設 120（不是 0、也不是 240）")
    near(D.perceptionEffective(1 / 0, 8, F, N), 120, 1e-12,
        "Inf 請求退預設 120（非有限一律退設定值，不當成「要看最遠」）")
    near(D.perceptionEffective(10, nil, nil, N), 24, 1e-12, "低於地板的請求抬到 24")
    near(D.perceptionEffective(-5, nil, nil, N), 24, 1e-12, "負請求抬到 24")
    near(D.perceptionEffective(120, nil, F, N), 120, 1e-12,
        "還沒有幀率樣本（session 首輪）不預先縮")
    near(D.perceptionEffective(120, 0, F, N), 120, 1e-12,
        "frameMs 0 不縮（每幀 56 格的硬額度另有把關）")
    near(D.perceptionEffective(120, -16, F, N), 120, 1e-12, "負幀長不縮")
    near(D.perceptionEffective(120, 20, 0, N), 120, 1e-12, "stepsPerFrame 0 不縮")
    near(D.perceptionEffective(120, 20, 0 / 0, N), 120, 1e-12, "stepsPerFrame NaN 不縮")
    local reqs = { 24, 48, 80, 120, 160, 200, 240, 999 }
    local violations = 0
    for i = 1, #reqs do
        local ceil = reqs[i] < 240 and reqs[i] or 240
        for j = 1, #frames do
            local e = D.perceptionEffective(reqs[i], frames[j], F, N)
            if not (e >= 24 and e <= ceil) then violations = violations + 1 end
        end
    end
    eq(violations, 0, "任何（請求, 幀長）組合都落在 [24, min(請求, 240)]")
    -- 可調視距的意義在速度：可視帽是同一條二次式（tau 0.5、a 3、halfL 2.2）
    local v48 = D.visibilityCapKmh(D.PERCEPTION_DISTANCES[1], 0.5, 3, 2.2)
    local v200 = D.visibilityCapKmh(D.PERCEPTION_DISTANCES[5], 0.5, 3, 2.2)
    local v240 = D.visibilityCapKmh(D.PERCEPTION_HARD_MAX_M, 0.5, 3, 2.2)
    check(v48 > 50 and v48 < 56,
        "48m 檔的可視帽 ~53 km/h（選短距＝自願慢；實得 " .. tostring(v48) .. "）")
    check(v200 > 115 and v200 < 120,
        "200m 檔把可視帽抬到 ~118（110m 只有 85）；滿 120 仍要靠 EXT／240（實得 "
        .. tostring(v200) .. "）")
    check(v240 >= 120, "硬上限 240m 才涵蓋 120km/h 的煞停視界（實得 " .. tostring(v240) .. "）")
    local visMono = true
    for i = 2, #D.PERCEPTION_DISTANCES do
        if D.visibilityCapKmh(D.PERCEPTION_DISTANCES[i], 0.5, 3, 2.2)
                <= D.visibilityCapKmh(D.PERCEPTION_DISTANCES[i - 1], 0.5, 3, 2.2) then
            visMono = false
        end
    end
    check(visMono, "五個檔位的可視帽嚴格遞增（設定調高必須換得到速度）")
end

scenario("scanBudget：每幀查詢額度隨幀時放大到 3 倍，20–60 FPS 看得一樣遠（0929o）")
do
    -- 契約（手算）：幀時 ≤1000/60 ms 為 56 格；更慢乘 幀時÷(1000/60)，最多 3 倍、取整。
    -- 舊制固定 56 格：30 FPS 只看 47m、20 FPS 32m，車就只能慢開；感知占幀時的比例反而隨幀率下降變小。
    eq(D.scanBudget(nil), 56, "還沒有幀時樣本：基準 56")
    eq(D.scanBudget(0), 56, "幀時 0：基準 56")
    eq(D.scanBudget(-5), 56, "負幀時：基準 56")
    eq(D.scanBudget(0 / 0), 56, "NaN 幀時：基準 56")
    eq(D.scanBudget(4), 56, "250 FPS：不縮到 56 以下")
    eq(D.scanBudget(1000 / 60), 56, "60 FPS：56")
    eq(D.scanBudget(1000 / 30), 112, "30 FPS：2 倍 112")
    eq(D.scanBudget(50), 168, "20 FPS：到上限 3 倍 168")
    eq(D.scanBudget(250), 168, "4 FPS（EWMA 上限）：仍是 168，不無上限放大")
    local N = 2
    local function eff(frame) return (D.perceptionEffective(200, frame, D.scanBudget(frame) / 14, N)) end
    near(eff(1000 / 60), 92, 1e-9, "60 FPS 可負擔 92m")
    near(eff(1000 / 30), 92, 1e-9, "30 FPS 同樣 92m（舊制 47m）")
    near(eff(50), 92, 1e-9, "20 FPS 同樣 92m（舊制 32m）")
    near(eff(100), 47, 1e-9, "10 FPS 額度到上限後才縮（47m）")
    local band = true
    for _, f in ipairs({ 1000 / 60, 20, 25, 30, 1000 / 30, 40, 45, 50 }) do
        local e = eff(f)
        if e < 91 or e > 92 + 1e-9 then band = false end
    end
    check(band, "20–60 FPS 的可負擔視距都在 60 FPS 的 91–92m（取整只差不到 1m），不會超過 60 FPS")
end

scenario("visibilityHoldCapKmh：前緣停滯保持帽（2026-09-27 正式服 visibility 一秒鎖輪）")
do
    local tau, aH, halfL = 0.5, 11.5, 2.4
    -- 手算的數值積分：從 v0 開始前緣不動、只滑行 hold 秒，結束時「實速 ≤ 硬煞帳」（硬煞帳即
    -- 上面已驗過可逆的 visibilityCapKmh）。hold 帽必須是滿足這件事的最大 v0。
    local function survives(v0kmh, ahead, coast, hold)
        local v, d, t, dt = v0kmh / 3.6, ahead, 0, 0.001
        while t < hold and v > 0 do
            local nv = math.max(0, v - coast * dt)
            d = d - (v + nv) * 0.5 * dt
            v, t = nv, t + dt
        end
        if v <= 0 then return d >= halfL + 2 - 1e-3 end
        return v * 3.6 <= D.visibilityCapKmh(d, tau, aH, halfL) + 0.05
    end
    local cases = { { 70, 3.0, 1.5 }, { 50, 3.0, 1.5 }, { 35, 2.5, 0.6 }, { 90, 4.0, 1.2 }, { 24, 0, 0.8 } }
    for _, c in ipairs(cases) do
        local ahead, coast, hold = c[1], c[2], c[3]
        local cap = D.visibilityHoldCapKmh(ahead, tau, aH, halfL, coast, hold)
        check(cap > 0 and cap < D.visibilityCapKmh(ahead, tau, aH, halfL),
            string.format("前緣 %dm、滑行 %.1f、保持 %.1fs：帽低於硬煞帳且可開（%.2f）", ahead, coast, hold, cap))
        check(survives(cap, ahead, coast, hold),
            string.format("以帽速開、前緣停住 %.1fs 後仍不越過硬煞帳（%dm）", hold, ahead))
        check(not survives(cap + 1.5, ahead, coast, hold),
            string.format("帽＋1.5 km/h 就會越線＝帽是最大值不是隨便保守（%dm）", ahead))
    end
    near(D.visibilityHoldCapKmh(60, tau, aH, halfL, 3, 0), D.visibilityCapKmh(60, tau, aH, halfL), 1e-9,
        "保持 0 秒退化成硬煞帳")
    local mono, coastMono = true, true
    local prev, prevC
    for i = 0, 20 do
        local v = D.visibilityHoldCapKmh(60, tau, aH, halfL, 3, i * 0.1)
        if prev and v > prev + 1e-6 then mono = false end
        prev = v
        local vc = D.visibilityHoldCapKmh(60, tau, aH, halfL, i * 0.25, 1.2)
        if prevC and vc < prevC - 1e-6 then coastMono = false end
        prevC = vc
    end
    check(mono, "保持越久帽越低（單調）")
    check(coastMono, "滑行能力越強帽越高（單調）")
    eq(D.visibilityHoldCapKmh(0 / 0, tau, aH, halfL, 3, 1), 0, "NaN 前緣距離回 0（fail-closed）")
    eq(D.visibilityHoldCapKmh(60, tau, 0, halfL, 3, 1), 0, "無煞車能力回 0")

    -- perceptionEffective 的回縮下限（Sensor 每輪傳上一輪可負擔值減回縮上限）
    local F, N = 56 / 14, 2
    local e, a = D.perceptionEffective(200, 60, F, N)
    near(a, 27, 1e-9, "60ms 幀的可負擔視距 27m（2＋4×375/60）")
    near(e, 27, 1e-9, "請求 200 時實際視距＝可負擔")
    e, a = D.perceptionEffective(200, 60, F, N, 73)
    near(a, 73, 1e-9, "上一輪 77m 減回縮上限 4m：本輪可負擔不低於 73m")
    near(e, 73, 1e-9, "實際視距跟著下限")
    e = D.perceptionEffective(48, 60, F, N, 73)
    near(e, 48, 1e-9, "下限高於請求時仍只給請求（下限不放寬請求）")
    e = D.perceptionEffective(200, 8, F, N, 30)
    near(e, 189.5, 1e-9, "可負擔本來就高於下限時不受影響（2＋4×375/8＝189.5）")
end

scenario("summonPushAccel：召喚縱向推力（低於目標 >0、到了只剩滾阻項、上限 A_MAX、fail-closed）")
do
    local KR = D.SUMMON_K_R * D.SUMMON_FRICTION_REF
    check(D.summonPushAccel(0, 10) > 0, "低於目標速度：推")
    check(D.summonPushAccel(5, 10) > D.summonPushAccel(8, 10), "離目標越遠推越大")
    check(D.summonPushAccel(10, 10) <= KR + 1e-9, "到目標速度：只剩滾阻項")
    eq(D.summonPushAccel(20, 10), 0, "超速：不推（不倒推）")
    check(D.summonPushAccel(-50, 10) <= D.SUMMON_A_MAX, "上限 A_MAX")
    eq(D.summonPushAccel(-50, 10), D.SUMMON_A_MAX, "遠低於目標：夾到 A_MAX")
    check(D.summonPushAccel(10, 10, 4) > D.summonPushAccel(10, 10, 1), "抓地大（滾阻／輪拖大）的車多補一點")
    eq(D.summonPushAccel(0 / 0, 10), 0, "車速 NaN：0")
    eq(D.summonPushAccel(0, 0), 0, "目標 0：0")
    eq(D.summonPushAccel(0, 1 / 0), 0, "目標 inf：0")
    near(D.summonPushAccel(0, 10, 0 / 0), D.summonPushAccel(0, 10), 1e-9, "抓地 NaN＝參考值")
    -- vCap（前進／後退，E2E tesla-sum-1027-sp-g 每 tick 最高 3.9／4.1 km/h）：超過目標後前饋淡出、到 vCap 歸零
    check(D.summonPushAccel(3, 1) > 0, "對照：沒有 vCap 時 3 km/h（目標 1）還在推")
    near(D.summonPushAccel(1, 1, nil, 1.5), KR, 1e-9, "vCap：到目標前照舊（滾阻項全給）")
    eq(D.summonPushAccel(1.5, 1, nil, 1.5), 0, "vCap：到 1.5 km/h 不推")
    eq(D.summonPushAccel(3, 1, nil, 1.5), 0, "vCap：超過 1.5 km/h 不推")
    near(D.summonPushAccel(1.25, 1, nil, 1.5), 0.5 * KR + D.SUMMON_GAIN * (1 - 1.25), 1e-9,
        "vCap：目標與上限正中間，前饋剛好剩一半（線性淡出）")
    near(D.summonPushAccel(0.5, 1, nil, 1.5), D.summonPushAccel(0.5, 1), 1e-9, "vCap：低於目標時不影響")
    near(D.summonPushAccel(3, 1, nil, 0.5), D.summonPushAccel(3, 1), 1e-9, "vCap 不大於目標：忽略")
    near(D.summonPushAccel(0.5, 1, nil, 1.5, 2), D.summonPushAccel(0.5, 1) + 2, 1e-9, "bias：加在前饋上")
    near(D.summonPushAccel(1.25, 1, nil, 1.5, 2), 0.5 * (KR + 2) + D.SUMMON_GAIN * (1 - 1.25), 1e-9,
        "bias：跟前饋一起照 vCap 淡出")
    eq(D.summonPushAccel(1.5, 1, nil, 1.5, 10), 0, "bias：到 vCap 照樣不推")
    near(D.summonPushAccel(0.5, 1, nil, 1.5, -100), D.SUMMON_GAIN * 0.5, 1e-9, "bias 負到底：前饋夾在 0，比例項照給")
    near(D.summonPushAccel(0.5, 1, nil, 1.5, 0 / 0), D.summonPushAccel(0.5, 1), 1e-9, "bias NaN：忽略")
end

print("  " .. (assertions - base) .. " 項斷言")
print()
print("情境 " .. scenarios .. " 個、斷言 " .. assertions .. " 項")
if failures > 0 then print(failures .. " 項失敗"); os.exit(1) end
print("全部通過")

