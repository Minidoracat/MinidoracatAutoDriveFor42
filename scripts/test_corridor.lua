--[[
繞行縫隙規劃器與 current-pose footprint guard 的離線測試：載入真正的 production Lua。

    lua scripts/test_corridor.lua        （repo 根目錄或 scripts/ 執行皆可；標準 Lua 5.x）

為什麼需要（縫隙／車身幾何判定的錯誤 luac -p 與 smoke_harness 都抓不到）：
- 「車半寬有沒有膨脹進障礙」寫錯，遊戲裡的表徵是車擦著障礙開過去或明明過得去卻
  停在路中央。肉眼分不出是門檻少加了 OBS_HALF、還是群聚合把遠障礙拉進來
- 群聚合是「多輪線性掃描直到邊界不再擴張」（Kahlua 不准 table.sort），輪數上限
  截短群的行為必須有測試釘住，否則之後有人把上限改小會安靜地生出偏短的繞行段
- 斷點單調（a < b <= c < d）是側偏剖面的前提；障礙就在眼前時的夾限最容易破壞它
- 兩個純函式的「零 table 配置」沒有計數器就無法證明

本檔載入的 production（真檔，無任何 source-text 斷言）：
    shared/MDAD_Corridor.lua

不需要任何假 PZ 全域——corridor 是純數學模組，這正是它獨立成一檔的理由。

每個情境都包在 do ... end 裡：Lua 單一函式（含主 chunk）的 local 上限是 200 個，
情境用的暫時變數若全放檔案層級會頂到上限，之後新增一條斷言就編譯不過。

限制（必須誠實面對）：
- 本檔驗「(s, l) 點集 → 側偏剖面」與「hard 點集 → current OBB 淨空」兩層。
  點集本身正不正確（sprite 分類、走廊投影）屬 client/MDAD_Sensor 的責任，不在此驗
- 所有期望值都由測試自己按契約手算（planner 膨脹半徑、格點／群距，以及 footprint
  的 rectangle-vs-disk 與固定 0.15m），刻意不重用 production 常數推導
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

loadProduction("shared/MDAD_Corridor.lua")

local C = MDADCorridor

-- =====================================================================
-- 測試工具（與 scripts/test_follower.lua 同一套形狀）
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
-- 契約小工具（測試自己按檔頭契約手算參考值，刻意不讀 production 的推導）
-- =====================================================================

local NEED = 1.4      -- 典型車半寬 + margin
local CORR = 3.0      -- 典型走廊半寬（6 公尺道寬）
local OBS = 0.7       -- 契約寫死的障礙格半寬
local CLR = OBS + NEED  -- 膨脹後的橫向淨空門檻＝2.1
local EPS = 1e-9

-- 四個斷點的單調性：側偏剖面的前提，任何 mode == "dodge" 都必須成立
local function checkMono(a, b, c, d, label)
    checkTrue(a < b, label .. "：a < b（進入段長度 > 0）")
    checkTrue(b <= c, label .. "：b <= c（保持段長度 >= 0）")
    checkTrue(c < d, label .. "：c < d（回歸段長度 > 0）")
end

-- 候選 lane 對「s 窗口內每個障礙」的橫向淨空（測試端獨立實作，O(n)）
local function worstClearance(sArr, lArr, n, sLo, sHi, l)
    local worst = nil
    for i = 1, n do
        local s = sArr[i]
        if s >= sLo and s <= sHi then
            local d = math.abs(l - lArr[i])
            if worst == nil or d < worst then worst = d end
        end
    end
    return worst
end

-- 第 13 參 minS（規劃群的弧長下界）的呼叫殼：其餘選填參數一律走預設語意，
-- 讓「有沒有下界」成為兩次呼叫之間唯一的差異
local function planMinS(sArr, lArr, n, minS)
    return C.plan(sArr, lArr, n, NEED, CORR, 0, nil, nil, nil, nil, nil, nil, minS)
end

-- =====================================================================
-- 情境一：沒有障礙擋住中心線 → clear（含「全在走廊邊緣」）
-- =====================================================================
scenario("clear：障礙全落在中心線外（|l| >= 膨脹門檻）時不規劃繞行")
do
    -- |l| = 2.2 與 3.0 都 >= CLR = 2.1：車沿 l = 0 開得過去，不該生出繞行剖面
    local mode, a, b, c, d, offL = C.plan({ 20, 30 }, { 2.2, -3.0 }, 2, NEED, CORR)
    checkEq(mode, "clear", "走廊邊緣的兩個障礙 → clear")
    checkEq(a, 0, "clear 的 a 為 0")
    checkEq(b, 0, "clear 的 b 為 0")
    checkEq(c, 0, "clear 的 c 為 0")
    checkEq(d, 0, "clear 的 d 為 0")
    checkEq(offL, 0, "clear 的 offL 為 0")

    -- 門檻是嚴格小於：恰好等於 CLR 的障礙算「不擋線」
    local m2 = C.plan({ 40 }, { CLR }, 1, NEED, CORR)
    checkEq(m2, "clear", "|l| 恰等於膨脹門檻 → 仍算不擋線")

    -- 差一點點就擋線
    local m3 = C.plan({ 40 }, { CLR - 0.05 }, 1, NEED, CORR)
    checkEq(m3, "dodge", "|l| 比門檻小 0.05 → 進入繞行")
end

-- =====================================================================
-- 情境二：單一擋線障礙 → dodge，往障礙的反側偏、斷點單調
-- =====================================================================
scenario("dodge：單一擋線障礙往反側偏，左右鏡像對稱、斷點單調")
do
    -- 障礙在 l=+1.5。原最近 safe lane 是 -0.75；comfort refinement 只沿同一
    -- 側最多外推 0.75m，第一條達 need+0.7 的 lane 是 -1.50。
    local mode, a, b, c, d, offL = C.plan({ 30 }, { 1.5 }, 1, NEED, CORR)
    checkEq(mode, "dodge", "障礙在右 → dodge")
    checkTrue(offL < 0, "障礙在右（l > 0）→ 往左偏（offL 為負）")
    checkEq(offL, -1.5, "offL ＝ 同側最近的 comfort lane")
    checkTrue(math.abs(offL - 1.5) >= CLR + 0.7 - EPS,
        "comfort lane 對障礙多保留 0.7m（供 24 km/h margin）")
    checkEq(a, 30 - 8, "a ＝ sObs0 - ENTRY")
    checkEq(b, 30 - 2, "b ＝ sObs0 - GAP")
    checkEq(c, 30 + 2, "c ＝ sObs1 + GAP")
    checkEq(d, 30 + 8, "d ＝ sObs1 + EXIT")
    checkMono(a, b, c, d, "單一障礙")

    -- 鏡像：同一場景左右翻轉必須得到符號相反、大小相同的結果
    local mMir, aMir, bMir, cMir, dMir, offMir = C.plan({ 30 }, { -1.5 }, 1, NEED, CORR)
    checkEq(mMir, "dodge", "鏡像場景同樣 dodge")
    checkEq(offMir, 1.5, "障礙在左 → 往右 comfort lane（與鏡像大小相同）")
    checkEq(aMir, a, "鏡像不影響 a")
    checkEq(bMir, b, "鏡像不影響 b")
    checkEq(cMir, c, "鏡像不影響 c")
    checkEq(dMir, d, "鏡像不影響 d")

    -- 障礙就在眼前：a 夾在 >= 0，進入段被壓到 MIN_SEG = 2，單調性仍須成立
    local mNear, aNear, bNear, cNear, dNear, offNear = C.plan({ 1 }, { 1.5 }, 1, NEED, CORR)
    checkEq(mNear, "dodge", "障礙在 s = 1 仍規劃繞行")
    checkEq(aNear, 0, "a 夾在 >= 0（不得倒退到路線起點之前）")
    checkEq(bNear, 2, "進入段壓到 MIN_SEG ＝ 2")
    checkEq(cNear, 3, "c ＝ sObs1 + GAP（未被夾限）")
    checkEq(dNear, 9, "d ＝ sObs1 + EXIT")
    checkEq(offNear, -1.5, "近距離不改變 comfort lane 選擇")
    checkMono(aNear, bNear, cNear, dNear, "障礙就在眼前")
end

-- =====================================================================
-- 情境二b：逐點半徑（hardR）——樹幹細桿 vs 整格箱型物
-- =====================================================================
scenario("hardR 逐點半徑：路緣樹（r=0）不擋線、同位置箱型物（r=0.7）擋線")
do
    -- 路緣樹 l=1.9：細桿門檻 0+1.4=1.4 < 1.9 → 不擋線＝clear（實機 2026-08-28：
    -- 統一肥半徑 2.1 把整排路緣樹判成擋路，車長期貼對側路緣不回中）
    local mTree = C.plan({ 30 }, { 1.9 }, 1, NEED, CORR, 0, { 0 })
    checkEq(mTree, "clear", "路緣樹 l=1.9（r=0）：門檻 1.4 → 不擋線")
    -- 同位置整格箱型物：0.7+1.4=2.1 > 1.9 → 擋線照繞
    local mBox = C.plan({ 30 }, { 1.9 }, 1, NEED, CORR, 0, { 0.7 })
    checkEq(mBox, "dodge", "同位置箱型物（r=0.7）：門檻 2.1 → 擋線繞行")
    -- 樹真擋路（l=0.5 < 1.4）照樣繞；縫隙判定也用細半徑（可行 lane 距樹 ≥1.4）
    local mT2, _, _, _, _, offT2 = C.plan({ 30 }, { 0.5 }, 1, NEED, 6.0, 0, { 0 })
    checkEq(mT2, "dodge", "路中樹（l=0.5）：照樣擋線繞行")
    checkTrue(offT2 <= 0.5 - 1.4 or offT2 >= 0.5 + 1.4,
        "繞樹的 lane 對樹幹保持 1.4 淨空（實得 " .. tostring(offT2) .. "）")
    -- hardR 缺項／壞值：該點退肥半徑（保守），不整批拒收
    local mBad = C.plan({ 30 }, { 1.9 }, 1, NEED, CORR, 0, { "x" })
    checkEq(mBad, "dodge", "hardR 壞值：該點退 OBS_HALF（保守擋線）")
    local mNil = C.plan({ 30 }, { 1.9 }, 1, NEED, CORR, 0, nil)
    checkEq(mNil, "dodge", "hardR 缺席：全部肥半徑（向後相容）")
    -- baseL 行駛基準線：樹 l=1.5 不擋中心線、但擋 bias=1.0 的行駛線。
    -- 最近 safe 是 0；同側向左外推到 -0.75 才達 comfort。
    local mBase, _, _, _, _, offBase = C.plan({ 30 }, { 1.5 }, 1, NEED, 6.0, 1.0, { 0 }, 1.0)
    checkEq(mBase, "dodge", "樹擋行駛線（bias 1.0）：觸發繞行")
    checkEq(offBase, -0.75, "從中心線 safe lane 同側外推至 -0.75 comfort lane")
    checkEq(C.plan({ 30 }, { 1.5 }, 1, NEED, 6.0, 0, { 0 }, 0), "clear",
        "同一棵樹、沿中心線行駛（baseL 0）：不擋線")
    checkEq(C.plan({ 30 }, { 1.5 }, 1, NEED, 6.0, 1.0, { 0 }, 0 / 0), "clear",
        "baseL 為 NaN：當 0（向後相容），不炸")
end

-- =====================================================================
-- 情境三：雙障礙夾縫 → 走中間；不擋線的側邊障礙真的參與縫隙判定
-- =====================================================================
scenario("夾縫：擋線障礙 + 不擋線側邊障礙夾出的縫，offL 落在縫內且靠近縫中央")
do
    -- 障礙 A 在 +2.0（擋線，2.0 < 2.1）、障礙 B 在 -2.4（不擋線，但決定縫的另一邊）。
    -- 可行帶：l <= 2.0 - 2.1 = -0.1 且 l >= -2.4 + 2.1 = -0.3 → [-0.3, -0.1]
    -- 兩障礙中點 = (2.0 + (-2.4)) / 2 = -0.2；最靠中線的可行格點 = -0.25
    local mode, a, b, c, d, offL = C.plan({ 30, 30 }, { 2.0, -2.4 }, 2, NEED, CORR)
    checkEq(mode, "dodge", "縫寬足夠 → dodge")
    checkEq(offL, -0.25, "offL ＝ 縫內最靠中線的格點")
    checkTrue(offL >= -0.3 - EPS and offL <= -0.1 + EPS, "offL 落在解析可行帶 [-0.3, -0.1] 內")
    checkNear(offL, -0.2, 0.3, "offL 靠近兩障礙中點（-0.2）")
    local worst = worstClearance({ 30, 30 }, { 2.0, -2.4 }, 2, 30 - OBS, 30 + OBS, offL)
    checkTrue(worst >= CLR - EPS, "對縫兩側都保有膨脹淨空（實得最小淨空 "
        .. show(worst) .. "）")
    checkMono(a, b, c, d, "夾縫")

    -- 把不擋線的那顆從 -2.4 收到 -2.2：解析可行帶收成單點 l = -0.1，格點掃不到 → blocked。
    -- 這一組證明「不擋中心線的側邊障礙也參與縫隙判定」——否則結果會與上面一樣是 dodge。
    local mTight, aTight, bTight, cTight, dTight, offTight =
        C.plan({ 30, 30 }, { 2.0, -2.2 }, 2, NEED, CORR)
    checkEq(mTight, "blocked", "縫收窄到 0.2 公尺（< 格點步長）→ blocked")
    checkEq(offTight, 0, "blocked 的 offL 為 0")
    checkEq(aTight, 30, "blocked 的 a ＝ 障礙群起點")
    checkEq(bTight, 30, "blocked 的 b ＝ 障礙群起點")
    checkEq(cTight, 30, "blocked 的 c ＝ 障礙群終點")
    checkEq(dTight, 30, "blocked 的 d ＝ 障礙群終點")

    -- 同 |l| 時先選實際左側的最近 safe，再保持同側最多外推 0.75m 找 comfort。
    local _, _, _, _, _, offTie = C.plan({ 30 }, { 0 }, 1, NEED, 6.0)
    checkEq(offTie, -3.0, "對稱障礙：左側 safe -2.25 同側外推到 comfort -3.0")

    -- preferL 側別黏著：不換側，只沿既有 safe lane 的同一側外推。
    local _, _, _, _, _, offRight = C.plan({ 30 }, { 0 }, 1, NEED, 6.0, 2.25)
    checkEq(offRight, 3.0, "上輪走右 → 右側 comfort 3.0")
    local _, _, _, _, _, offBad = C.plan({ 30 }, { 0 }, 1, NEED, 6.0, 0 / 0)
    checkEq(offBad, -3.0, "preferL NaN → 當 0，走左側 comfort")
    local _, _, _, _, _, offBias = C.plan({ 30 }, { 0 }, 1, NEED, 6.0, 1.0)
    checkEq(offBias, 3.0, "首次靠右 bias → 選右 safe，再同側外推 comfort")
    local _, _, _, _, _, offSmallRight = C.plan({ 30 }, { 0 }, 1, NEED, 6.0, 0.1)
    checkEq(offSmallRight, 3.0, "非格點 bias +0.1：維持右側並外推")
    local _, _, _, _, _, offSmallLeft = C.plan({ 30 }, { 0 }, 1, NEED, 6.0, -0.1)
    checkEq(offSmallLeft, -3.0, "鏡像 bias -0.1：維持左側並外推")
    -- safe tie-break 仍先較小 l；若同側 0.75m 內找到 comfort，才往外。
    local _, _, _, _, _, offHalfRight = C.plan({ 30 }, { -1.5 }, 1, NEED, 6.0, 1.125)
    checkEq(offHalfRight, 1.0, "正半格 tie：safe 1.0 已無同側 comfort，逐位元 fallback")
    local _, _, _, _, _, offHalfLeft = C.plan({ 30 }, { 1.5 }, 1, NEED, 6.0, -1.125)
    checkEq(offHalfLeft, -1.5, "負半格 tie：safe -1.25 同側外推到 comfort -1.5")
    -- 把右側（lane ≥ -0.6 全被 2.1 淨空要求吃掉）封死，唯一縫在左緣
    local _, _, _, _, _, offForce = C.plan({ 30, 30 }, { 0, 1.5 }, 2, NEED, 4.0, 2.25)
    checkTrue(offForce < 0, "偏好右側但右側被第二顆障礙封死 → 換左側（實得 "
        .. tostring(offForce) .. "）")
end

-- =====================================================================
-- 情境四：整排堵死 → blocked，回障礙群 s 範圍供煞停
-- =====================================================================
scenario("blocked：整排障礙橫跨走廊時回報障礙群範圍，不硬擠")
do
    local sArr = { 25, 25, 25, 25, 25 }
    local lArr = { -3, -1.5, 0, 1.5, 3 }
    local mode, a, b, c, d, offL = C.plan(sArr, lArr, 5, NEED, CORR)
    checkEq(mode, "blocked", "五顆橫排 → blocked")
    checkEq(a, 25, "a ＝ sObs0")
    checkEq(b, 25, "b ＝ sObs0")
    checkEq(c, 25, "c ＝ sObs1")
    checkEq(d, 25, "d ＝ sObs1")
    checkEq(offL, 0, "offL ＝ 0")

    -- 走廊半寬比車半寬還小（needHalf > corridorHalf）：可用半幅為負，一律 blocked
    local mNarrow, aNarrow = C.plan({ 30 }, { 0 }, 1, 4.0, 3.0)
    checkEq(mNarrow, "blocked", "車比走廊寬 → blocked")
    checkEq(aNarrow, 30, "blocked 仍回報障礙群起點")

    -- 只要放寬走廊，同一顆障礙就繞得過去（證明 blocked 不是硬編死路）
    local mWide, _, _, _, _, offWide = C.plan({ 30 }, { 0 }, 1, NEED, 5.0)
    checkEq(mWide, "dodge", "走廊放寬到半寬 5 公尺 → 同一顆障礙可繞")
    checkTrue(math.abs(offWide) >= CLR - EPS, "繞行 lane 對正中障礙保有膨脹淨空")
end

-- =====================================================================
-- 情境五：障礙群聚合 — 6 公尺內合併、遠的不合併、鏈式擴張與輪數上限
-- =====================================================================
scenario("群聚合：GROUP_GAP 內合併成一段持續側偏，超出的留給下一次規劃")
do
    -- (a) 相隔 4 公尺（<= 6）→ 一群：保持段 c - b 必須跨越兩顆
    local _, a1, b1, c1, d1 = C.plan({ 30, 34 }, { 1.5, 1.5 }, 2, NEED, CORR)
    checkEq(b1, 28, "群起點 30 → b = 28")
    checkEq(c1, 36, "群終點 34 → c = 36")
    checkTrue(c1 - b1 >= 34 - 30, "保持段跨越整個障礙群")
    checkMono(a1, b1, c1, d1, "相隔 4 公尺")

    -- (b) 相隔 20 公尺（> 6）→ 只處理近的那顆
    local _, a2, b2, c2, d2 = C.plan({ 30, 50 }, { 1.5, 1.5 }, 2, NEED, CORR)
    checkEq(b2, 28, "只取近障礙：b = 28")
    checkEq(c2, 32, "只取近障礙：c = 32（不跨到 s = 50）")
    checkEq(d2, 38, "只取近障礙：d = 38")
    checkMono(a2, b2, c2, d2, "相隔 20 公尺")

    -- (c) 鏈式擴張：30-35-40 每節 5 公尺 → 群 [30, 40]
    local _, _, b3, c3 = C.plan({ 30, 35, 40 }, { 1.5, 1.5, 1.5 }, 3, NEED, CORR)
    checkEq(b3, 28, "鏈式群起點 30")
    checkEq(c3, 42, "鏈式群終點 40（每節 5 公尺逐節串起來）")

    -- (d) 同一組資料倒序輸入 → 結果必須一致（多輪掃描的存在理由）
    local _, _, b4, c4 = C.plan({ 40, 35, 30 }, { 1.5, 1.5, 1.5 }, 3, NEED, CORR)
    checkEq(b4, b3, "倒序輸入的群起點與正序相同")
    checkEq(c4, c3, "倒序輸入的群終點與正序相同")

    -- (e) 輪數上限：11 節倒序鏈（每節 5 公尺）在最壞排序下每輪只串一節，
    --     8 輪用盡群邊界仍在成長＝沒收斂——截短的群會漏掉群尾障礙、算出擦撞
    --     剖面，所以 fail-safe 回 blocked（等下一輪；感知層天然輸出遞增，
    --     一輪就收斂，這條只防契約允許的最壞排序）。
    local sDesc, lDesc = {}, {}
    for i = 1, 11 do
        sDesc[i] = 85 - i * 5     -- 80, 75, ..., 30
        lDesc[i] = 1.5
    end
    local mDesc = C.plan(sDesc, lDesc, 11, NEED, CORR)
    checkEq(mDesc, "blocked", "最壞排序下 8 輪沒收斂：fail-safe 回 blocked（不拿截短群規劃）")

    -- 8 輪內收斂的倒序鏈（7 節）仍正常繞行：上限防的是「沒收斂」，不是「倒序」
    local sDesc7, lDesc7 = {}, {}
    for i = 1, 7 do
        sDesc7[i] = 65 - i * 5    -- 60, 55, ..., 30
        lDesc7[i] = 1.5
    end
    local m7, _, b7, c7 = C.plan(sDesc7, lDesc7, 7, NEED, CORR)
    checkEq(m7, "dodge", "7 節倒序鏈第 8 輪收斂：照常繞行")
    checkEq(b7, 28, "7 節倒序鏈群起點")
    checkEq(c7, 62, "7 節倒序鏈群終點 60 → c = 62")

    -- 同一組資料改成 s 遞增（感知層的自然輸出）→ 邊界即時生效，一輪就收完整群
    local sAsc, lAsc = {}, {}
    for i = 1, 11 do
        sAsc[i] = 25 + i * 5      -- 30, 35, ..., 80
        lAsc[i] = 1.5
    end
    local _, _, bAsc, cAsc = C.plan(sAsc, lAsc, 11, NEED, CORR)
    checkEq(bAsc, 28, "遞增輸入的群起點")
    checkEq(cAsc, 82, "遞增輸入一輪就串完整條鏈 → c = 82")
end

-- =====================================================================
-- 情境六：邊界防呆 — 筆數、缺項、非法半寬
-- =====================================================================
scenario("防呆：非法筆數／缺項一律當 0 筆，非法半寬回落預設值")
do
    local sArr, lArr = { 30 }, { 1.5 }   -- 這組資料在正常參數下是 dodge

    checkEq(C.plan(sArr, lArr, 0, NEED, CORR), "clear", "hardN = 0（明確空）→ clear")
    -- malformed 一律 fail-safe 回 blocked：「資料壞掉＝當作沒障礙」會讓已知硬障礙
    -- 被靜默降級成淨空、車直接開過去；壞資料該讓車停著等下一輪好資料
    checkEq(C.plan(sArr, lArr, -1, NEED, CORR), "blocked", "hardN 為負 → blocked（fail-safe）")
    checkEq(C.plan(sArr, lArr, 2.5, NEED, CORR), "blocked", "hardN 非整數 → blocked")
    checkEq(C.plan(sArr, lArr, "1", NEED, CORR), "blocked", "hardN 非數字 → blocked")
    checkEq(C.plan(sArr, lArr, nil, NEED, CORR), "blocked", "hardN 為 nil → blocked")
    checkEq(C.plan(sArr, lArr, 0 / 0, NEED, CORR), "blocked", "hardN 為 NaN → blocked")
    checkEq(C.plan(nil, lArr, 1, NEED, CORR), "blocked", "hardS 不是 table → blocked")
    checkEq(C.plan(sArr, nil, 1, NEED, CORR), "blocked", "hardL 不是 table → blocked")
    checkEq(C.plan("x", "y", 1, NEED, CORR), "blocked", "兩條陣列都不是 table → blocked")

    -- 缺項／非有限值 → 整批不信、fail-safe（不逐點跳過；理由見檔頭契約）
    checkEq(C.plan({ 30, 40 }, { 1.5 }, 2, NEED, CORR), "blocked", "hardL 缺第 2 格 → blocked")
    checkEq(C.plan({ 30 }, { 1.5, 1.5 }, 2, NEED, CORR), "blocked", "hardS 缺第 2 格 → blocked")
    checkEq(C.plan({ 30, 0 / 0 }, { 1.5, 1.5 }, 2, NEED, CORR), "blocked", "hardS 有 NaN → blocked")
    checkEq(C.plan({ 30, 40 }, { 1.5, "x" }, 2, NEED, CORR), "blocked", "hardL 有字串 → blocked")

    -- 非法 needHalf / corridorHalf → 回落預設 1.4 / 3.0，結果必須與顯式傳預設值一致
    local rm, ra, rb, rc, rd, ro = C.plan(sArr, lArr, 1, 1.4, 3.0)
    local badNeed = { 0, -1, 0 / 0, "1.4", nil }
    for i = 1, 5 do
        local m, a, b, c, d, o = C.plan(sArr, lArr, 1, badNeed[i], 3.0)
        checkEq(m, rm, "非法 needHalf 回落預設：mode 一致")
        checkEq(o, ro, "非法 needHalf 回落預設：offL 一致")
        checkTrue(a == ra and b == rb and c == rc and d == rd,
            "非法 needHalf 回落預設：四個斷點一致")
    end
    local badCorr = { 0, -2, 0 / 0, "3.0", nil }
    for i = 1, 5 do
        local m, a, b, c, d, o = C.plan(sArr, lArr, 1, 1.4, badCorr[i])
        checkEq(m, rm, "非法 corridorHalf 回落預設：mode 一致")
        checkEq(o, ro, "非法 corridorHalf 回落預設：offL 一致")
        checkTrue(a == ra and b == rb and c == rc and d == rd,
            "非法 corridorHalf 回落預設：四個斷點一致")
    end
    checkEq(ro, -1.5, "預設半寬下的 comfort offL 基準值")

    -- 加寬走廊不會把 satisficing 變成 max-margin；達 0.8 即止。
    local _, _, _, _, _, offWide = C.plan(sArr, lArr, 1, NEED, 10.0)
    checkEq(offWide, ro, "走廊加寬仍在同一條最近 comfort lane 停止")

    -- 回傳值一律六個純量、恆非 nil
    local m6, a6, b6, c6, d6, o6 = C.plan(sArr, lArr, 1, NEED, CORR)
    checkEq(type(m6), "string", "mode 是 string")
    checkTrue(type(a6) == "number" and type(b6) == "number"
        and type(c6) == "number" and type(d6) == "number" and type(o6) == "number",
        "a, b, c, d, offL 都是 number（恆非 nil）")
end

-- =====================================================================
-- 情境七：熱路徑守則 — 兩個純函式都不改輸入陣列、零 table 配置
-- =====================================================================
scenario("熱路徑守則：plan／currentFootprintHit 唯讀，且呼叫期間不配置 table")
do
    local sArr = { 12, 18, 30, 34, 41, 60 }
    local lArr = { 2.6, -0.4, 1.5, 1.5, -2.9, 0.2 }
    local N = 6
    local fpS, fpL = { 14, 13.1 }, { 0, 0.2 }
    local fpX, fpY, fpR = { 104, 103.1 }, { 200, 200.2 }, { 0, 0.7 }
    local function footprintChecksum()
        local acc = 0
        for i = 1, 2 do
            acc = acc + fpS[i] * 3 + fpL[i] * 5 + fpX[i] * 7 + fpY[i] * 11
                + fpR[i] * 13
        end
        return acc
    end

    local function checksum()
        local acc = 0
        for i = 1, N do
            acc = acc + sArr[i] * 3 + lArr[i] * 7
        end
        return acc
    end

    local before = checksum()
    for k = 1, 500 do
        C.plan(sArr, lArr, N, NEED, CORR)
    end
    checkEq(checksum(), before, "plan 跑 500 次完全不改動輸入陣列（唯讀）")
    checkEq(#sArr, N, "hardS 長度沒被動到")
    checkEq(#lArr, N, "hardL 長度沒被動到")

    local fpBefore = footprintChecksum()
    for k = 1, 500 do
        C.currentFootprintHit(fpS, fpL, fpX, fpY, fpR, 2,
            100, 200, 0, 0.8, 2.9, 2.5)
    end
    checkEq(footprintChecksum(), fpBefore,
        "currentFootprintHit 跑 500 次完全不改動五條輸入陣列")
    checkEq(#fpS, 2, "footprint hardS 長度沒被動到")
    checkEq(#fpL, 2, "footprint hardL 長度沒被動到")
    checkEq(#fpX, 2, "footprint hardX 長度沒被動到")
    checkEq(#fpY, 2, "footprint hardY 長度沒被動到")
    checkEq(#fpR, 2, "footprint hardR 長度沒被動到")

    -- 零配置：關掉 GC 讓堆增量純粹反映配置量。
    -- 每次呼叫若建一個 table（Lua 5.4 空表約 56 bytes），2 萬次會多出 1MB 以上。
    local accS, accN, fpAcc, fpHits = 0, 0, 0, 0
    collectgarbage("collect")
    collectgarbage("stop")
    local kb0 = collectgarbage("count")
    for k = 1, 20000 do
        local mode, a, b, c, d, offL = C.plan(sArr, lArr, N, 1.2 + (k % 5) * 0.1, CORR)
        accS = accS + a + b + c + d + offL
        if mode == "dodge" then accN = accN + 1 end
        local blocked, actual, planned, hitIndex, hitS, hitL, hitX, hitY, poseOnly =
            C.currentFootprintHit(fpS, fpL, fpX, fpY, fpR, 2,
                100, 200, 0, 0.8, 2.9, 2.5)
        fpAcc = fpAcc + actual + planned + hitIndex + hitS + hitL + hitX + hitY
        if blocked and poseOnly then fpHits = fpHits + 1 end
    end
    local kb1 = collectgarbage("count")
    collectgarbage("restart")
    checkTrue(accS == accS, "累加值是有限數（迴圈真的跑完了）")
    checkTrue(accN > 0, "迴圈裡確實走過 dodge 分支（不是空轉）")
    checkTrue(fpAcc == fpAcc, "footprint 累加值是有限數（迴圈真的跑完了）")
    checkEq(fpHits, 20000, "配置 spy 每圈都走 footprint hit／poseOnly 分支")
    checkTrue(kb1 - kb0 < 16, "20000 次 plan＋currentFootprintHit 的堆增量 < 16KB（實得 "
        .. string.format("%.1f", kb1 - kb0) .. "KB；每次建一個 table 會是 1MB 以上）")

    -- 模組表面：該有的都在，且沒有任何 PZ 相依
    checkEq(type(C.plan), "function", "plan 存在")
    checkEq(type(C.currentFootprintHit), "function", "currentFootprintHit 存在")
    checkEq(C.OBS_HALF, 0.7, "OBS_HALF 常數")
    checkEq(C.GROUP_GAP, 6, "GROUP_GAP 常數")
    checkEq(C.ROUNDS_MAX, 8, "ROUNDS_MAX 常數")
    checkEq(C.ENTRY, 8, "ENTRY 常數")
    checkEq(C.EXIT, 8, "EXIT 常數")
    checkEq(C.GAP, 2, "GAP 常數")
    checkEq(C.MIN_SEG, 2, "MIN_SEG 常數")
    checkEq(C.STEP, 0.25, "STEP 常數")
    checkEq(C.NEED_HALF_DEFAULT, 1.4, "needHalf 預設值")
    checkEq(C.CORRIDOR_HALF_DEFAULT, 3.0, "corridorHalf 預設值")
end

-- =====================================================================
-- 情境九：路面帶兩遍搜尋 — 帶內縫優先於較近的帶外縫；帶內全滅才放開全域
-- =====================================================================
scenario("路面帶：帶內縫優先（即使帶外縫離 preferL 更近）、無帶資訊退回全域")
do
    -- 障礙 l=+0.5。最近 safe 是 -1.75／+2.75；同側 comfort 外推後是
    -- -2.50／+3.50。路面帶 [-1,4] 只容得右 comfort，因此選 +3.50。
    local sArr, lArr = { 30 }, { 0.5 }
    local mode, _, _, _, _, offL = C.plan(sArr, lArr, 1, NEED, 5, 0, nil, 0, -1, 4)
    checkEq(mode, "dodge", "路面帶內有縫：dodge")
    checkEq(offL, 3.5, "路面內右 comfort 優先於較近的帶外 safe")

    -- 無帶資訊：全域先選左 safe -1.75，再同側外推到 -2.50。
    local m2, _, _, _, _, off2 = C.plan(sArr, lArr, 1, NEED, 5, 0, nil, 0)
    checkEq(m2, "dodge", "無路面資訊：照樣 dodge")
    checkEq(off2, -2.5, "無路面資訊：全域左 comfort")

    -- 帶內全滅 → 放開全域 comfort，不會變 blocked。
    local m3, _, _, _, _, off3 = C.plan(sArr, lArr, 1, NEED, 5, 0, nil, 0, -1, 2.5)
    checkEq(m3, "dodge", "帶內全滅：放開全域仍找得到縫")
    checkEq(off3, -2.5, "全域 comfort＝-2.50")

    -- 壞帶（lo >= hi）＝無資訊
    local m4, _, _, _, _, off4 = C.plan(sArr, lArr, 1, NEED, 5, 0, nil, 0, 3, -3)
    checkEq(m4, "dodge", "壞帶（lo>=hi）：當無資訊處理")
    checkEq(off4, -2.5, "壞帶退回全域 comfort")
end

-- =====================================================================
scenario("外圈 ringFrom（1004c 寬帶第二級）：內圈有縫也只搜 |lane| > ringFrom−needHalf；不給或壞值＝不分圈")
do
    -- 障礙 l=+0.5：不分圈時最近 safe 在左 −1.75（comfort −2.50）。ringFrom 4 → 內圈 |lane| ≤ 4−NEED 不當候選，
    -- 最近的外圈縫在左側內圈邊界外一格。違規證明：plan 不讀 ringFrom＝回內圈 −2.50。
    local sArr, lArr = { 30 }, { 0.5 }
    local m0, _, _, _, _, off0 = C.plan(sArr, lArr, 1, NEED, 9, 0, nil, 0)
    local m1, _, _, _, _, off1 = C.plan(sArr, lArr, 1, NEED, 9, 0, nil, 0, nil, nil, nil, nil, nil, 4)
    checkEq(m0, "dodge", "不分圈：dodge")
    checkEq(off0, -2.5, "不分圈：內圈左 comfort")
    checkEq(m1, "dodge", "外圈：dodge")
    checkTrue(math.abs(off1) > 4 - NEED + 1e-9, "外圈：候選在內圈外（offL=" .. tostring(off1) .. "）")
    -- 內圈有縫、外圈全擋：擋線點 l=0.5、左側 −4.5 以外與右側 3 以外鋪滿 → 不分圈時左內圈 −2 附近可過；
    -- ringFrom 4（內圈 |lane| ≤ 2.6）只剩外圈、全被擋＝blocked，不退回內圈
    local sW, lW = { 30 }, { 0.5 }
    for l = -9, -4.5, 0.5 do sW[#sW + 1], lW[#lW + 1] = 30, l end
    for l = 3, 9, 0.5 do sW[#sW + 1], lW[#lW + 1] = 30, l end
    local mIn, _, _, _, _, offIn = C.plan(sW, lW, #sW, NEED, 9, 0, nil, 0)
    local m2 = C.plan(sW, lW, #sW, NEED, 9, 0, nil, 0, nil, nil, nil, nil, nil, 4)
    checkTrue(mIn == "dodge" and math.abs(offIn) <= 4 - NEED, "內圈有縫（不分圈 offL=" .. tostring(offIn) .. "）")
    checkEq(m2, "blocked", "外圈沒縫＝blocked，內圈的縫不收")
    -- 壞值＝不分圈
    local m3, _, _, _, _, off3 = C.plan(sArr, lArr, 1, NEED, 9, 0, nil, 0, nil, nil, nil, nil, nil, -1)
    checkTrue(m3 == "dodge" and off3 == off0, "ringFrom 非正＝不分圈（offL=" .. tostring(off3) .. "）")
end

-- =====================================================================
-- 情境十：comfort refinement — 寬縫滿額、窄縫逐位元 fallback、路面與側別不變
-- =====================================================================
scenario("comfort refinement：同側最多外推 0.75m，找不到即回原 safe lane")
do
    -- 靠路邊停車的兩個箱型點；最近 safe=2.75，向同側 3 格到 3.50 即達 comfort。
    local mode, _, _, _, _, off = C.plan(
        { 30, 30 }, { -0.5, 0.5 }, 2, NEED, 7, 1.0, { 0.7, 0.7 }, 1.0)
    checkEq(mode, "dodge", "黑車情境仍是 dodge")
    checkEq(off, 3.5, "黑車情境選最近同側 comfort lane 3.50")
    local _, _, _, _, _, offSafe = C.plan(
        { 30, 30 }, { -0.5, 0.5 }, 2, NEED, 7, 1.0, { 0.7, 0.7 }, 1.0,
        nil, nil, false)
    checkEq(offSafe, 2.75, "禁用 refinement 時保留 first-safe lane，供實體回饋 ban 重規劃")
    local minDist = math.min(math.abs(off + 0.5), math.abs(off - 0.5))
    checkNear(minDist - 2.0, 1.0, EPS,
        "對 Driver sweep 門檻 2.0 的推導 margin 為 1.0（可吃滿 24）")

    -- 走廊邊界只容得 normal safe，沒有 need+0.7 comfort；不得改 blocked。
    local mNarrow, _, _, _, _, offNarrow = C.plan({ 30 }, { 1.5 }, 1, NEED, 2.4, 0)
    checkEq(mNarrow, "dodge", "無 comfort 的窄走廊仍 fallback dodge")
    checkEq(offNarrow, -0.75, "窄走廊逐位元保留原 first-safe lane")

    -- 路面帶內只有 safe，帶外有 comfort；路面優先高於速度 comfort。
    local mRoad, _, _, _, _, offRoad = C.plan(
        { 30 }, { 0.5 }, 1, NEED, 5, 0, nil, 0, -2.0, -1.7)
    checkEq(mRoad, "dodge", "路面內 safe 仍可用")
    checkEq(offRoad, -1.75, "不為帶外 comfort 放棄路面內 safe")

    -- refinement 不換側、橫移硬上限 0.75m；達標即止，不跑到走廊邊緣。
    local _, _, _, _, _, offSide = C.plan({ 30 }, { 0 }, 1, NEED, 6, 2.25)
    checkTrue(offSide > 0, "既有右側 safe 維持右側")
    checkNear(offSide - 2.25, 0.75, EPS, "同側外推量恰為上限 0.75m")
    checkEq(C.COMFORT_EXTRA, 0.7, "comfort extra 由既有 margin 飽和點固定為 0.7")
end

-- =====================================================================
-- 情境十一：current-pose 車身 OBB — world 權威、壞資料 fail-closed
-- =====================================================================
scenario("current footprint：長車旋轉 OBB 對 point disk，另與 expected lane 做 OR-gate 歸因")
do
    local bodyX, bodyY = 100, 200
    local halfW, halfL = 0.8, 2.9 -- F350 近似 extents；長車前緣比 planner 掃描起點更早碰障礙

    -- 最近 actual clearance 必選第二點：車身座標 u=3.1、v=0.2、r=0.7。
    -- du=0.2、dv=0、disk=0.85，所以 actual=-0.65；expected lane=2.5 則 planned=+0.65。
    local sArr, lArr = { 14, 13.1 }, { 0, 0.2 }
    local xArr, yArr, rArr = { 104, 103.1 }, { 200, 200.2 }, { 0, 0.7 }
    local blocked, actual, planned, hitIndex, hitS, hitL, hitX, hitY, poseOnly =
        C.currentFootprintHit(sArr, lArr, xArr, yArr, rArr, 2,
            bodyX, bodyY, 0, halfW, halfL, 2.5)
    checkTrue(blocked, "F350 u=3.1／v=0.2／r=0.7 命中 current body")
    checkNear(actual, -0.65, EPS, "rectangle-vs-disk actual clearance")
    checkNear(planned, 0.65, EPS, "同一點對 expected lane 尚有正淨空")
    checkEq(hitIndex, 2, "多點時選 actual clearance 最小者")
    checkNear(hitS, 13.1, EPS, "回傳命中點 hardS")
    checkNear(hitL, 0.2, EPS, "回傳命中點 hardL")
    checkNear(hitX, 103.1, EPS, "world 模式原樣回傳權威 hardX")
    checkNear(hitY, 200.2, EPS, "world 模式原樣回傳權威 hardY")
    checkTrue(poseOnly, "actual hit 但 expected path clear → poseOnly")

    local nearBlocked, _, nearPlanned, _, _, _, _, _, nearPoseOnly =
        C.currentFootprintHit({ 13.1 }, { 0.2 }, { 103.1 }, { 200.2 }, { 0.7 }, 1,
            bodyX, bodyY, 0, halfW, halfL, 0.2)
    checkTrue(nearBlocked, "planned lane 靠近時 current body 仍命中")
    checkNear(nearPlanned, -1.65, EPS, "expected lane 貼點時 planned clearance 為負")
    checkEq(nearPoseOnly, false, "planned lane 也受威脅 → 非 poseOnly")

    -- pad 參數（2026-09-04 s063/s064 貼縫承諾中 contact 與物理檔同源）：點在 v=0.9+0.1、
    -- r=0（樹幹）→ dv=0.1：預設 pad 0.15 命中、pad 0（貼縫承諾）不命中；負 pad 夾 0，車身內
    -- 的點仍命中。
    local padHit = C.currentFootprintHit({ 0 }, { 0.9 }, { 100 }, { 200.9 }, { 0 }, 1,
        bodyX, bodyY, 0, halfW, halfL, 2.5)
    checkTrue(padHit, "預設 pad 0.15：離車身 0.1 命中")
    local padClear = C.currentFootprintHit({ 0 }, { 0.9 }, { 100 }, { 200.9 }, { 0 }, 1,
        bodyX, bodyY, 0, halfW, halfL, 2.5, 0)
    checkEq(padClear, false, "pad 0（貼縫承諾）：離車身 0.1 不命中")
    local padOverlap = C.currentFootprintHit({ 0 }, { 0.6 }, { 100 }, { 200.6 }, { 0 }, 1,
        bodyX, bodyY, 0, halfW, halfL, 2.5, -0.1)
    checkTrue(padOverlap, "負 pad：r+pad 夾 0，點在車身內仍命中（不 fail-open）")
    -- 負 pad 對 r=0.15 輪廓點：離車身 0.03（<0.05=r+pad）命中、0.08 不命中
    checkTrue(C.currentFootprintHit({ 0 }, { 0.83 }, { 100 }, { 200.83 }, { 0.15 }, 1,
        bodyX, bodyY, 0, halfW, halfL, 2.5, -0.1), "pad −0.1、r 0.15：離車身 0.03 命中")
    checkEq(C.currentFootprintHit({ 0 }, { 0.88 }, { 100 }, { 200.88 }, { 0.15 }, 1,
        bodyX, bodyY, 0, halfW, halfL, 2.5, -0.1), false, "pad −0.1、r 0.15：離車身 0.08 不命中")

    -- 車尾後方帶內的點不算 contact（2026-09-04 s021 倒車貼後車後 9 秒 HOLD）：u=−3.0、v=0.2
    -- （距車尾 0.1）→ 不命中；同 u 但 v=0.9（車側後半外 0.1）→ 仍命中（車尾外甩）。
    checkEq(C.currentFootprintHit({ 0 }, { 0.2 }, { bodyX - 3.0 }, { bodyY + 0.2 }, { 0 }, 1,
        bodyX, bodyY, 0, halfW, halfL, 2.5), false, "車尾後方帶內 u=−3.0：前進不算 contact")
    checkTrue(C.currentFootprintHit({ 0 }, { 0.9 }, { bodyX - 3.0 }, { bodyY + 0.9 }, { 0 }, 1,
        bodyX, bodyY, 0, halfW, halfL, 2.5), "車尾後方但在車側帶外 v=0.9：仍 contact")
    checkTrue(C.currentFootprintHit({ 0 }, { 0.2 }, { bodyX + 3.0 }, { bodyY + 0.2 }, { 0 }, 1,
        bodyX, bodyY, 0, halfW, halfL, 2.5), "車頭前方帶內 u=+3.0：contact")

    -- 同一顆障礙移到 v=1.8：du=0.2、dv=1.0，圓角淨距
    -- sqrt(0.2²+1.0²)-0.85 > 0，不應只因落在 OBB 的 AABB 就誤擋。
    local clear, clearActual, _, clearIndex =
        C.currentFootprintHit({ 13.1 }, { 1.8 }, { 103.1 }, { 201.8 }, { 0.7 }, 1,
            bodyX, bodyY, 0, halfW, halfL, 2.5)
    checkEq(clear, false, "u=3.1／v=1.8 已離開 rounded OBB")
    checkNear(clearActual, math.sqrt(0.2 * 0.2 + 1.0) - 0.85, EPS,
        "未命中仍回最小正 actual clearance")
    checkEq(clearIndex, 1, "合法非命中 snapshot 仍回最近點索引")

    -- 半徑是逐點契約：同一 u=3.2，細桿 r=0 尚有 0.15m，箱型 r=0.7 已侵入 0.55m。
    local thin, thinActual = C.currentFootprintHit(
        { 13.2 }, { 0 }, { 103.2 }, { 200 }, { 0 }, 1,
        bodyX, bodyY, 0, halfW, halfL, 0)
    local box, boxActual = C.currentFootprintHit(
        { 13.2 }, { 0 }, { 103.2 }, { 200 }, { 0.7 }, 1,
        bodyX, bodyY, 0, halfW, halfL, 0)
    checkEq(thin, false, "hardR=0 細桿不命中")
    checkNear(thinActual, 0.15, EPS, "hardR=0 的 actual clearance")
    checkTrue(box, "hardR=0.7 箱型點命中")
    checkNear(boxActual, -0.55, EPS, "hardR=0.7 的 actual clearance")

    -- 45° 長車：先將車身座標的前角點旋回世界。corner distance 逐軸算，不用 AABB。
    local h45, c45 = math.pi * 0.25, math.sqrt(0.5)
    local u45, v45 = 3.45, 1.35
    local x45 = bodyX + u45 * c45 - v45 * c45
    local y45 = bodyY + u45 * c45 + v45 * c45
    local cornerHit, cornerActual = C.currentFootprintHit(
        { 13.45 }, { 1.35 }, { x45 }, { y45 }, { 0.7 }, 1,
        bodyX, bodyY, h45, halfW, halfL, 1.35)
    checkTrue(cornerHit, "45° 長車前角與 disk 相交")
    checkNear(cornerActual, math.sqrt(0.55 * 0.55 + 0.55 * 0.55) - 0.85, EPS,
        "45° 前角用 oriented rectangle 淨空")

    local uOutside, vOutside = 3.7, 1.2
    local xOutside = bodyX + uOutside * c45 - vOutside * c45
    local yOutside = bodyY + uOutside * c45 + vOutside * c45
    local cornerClear, cornerClearance = C.currentFootprintHit(
        { 13.7 }, { 1.2 }, { xOutside }, { yOutside }, { 0.7 }, 1,
        bodyX, bodyY, h45, halfW, halfL, 1.2)
    checkEq(cornerClear, false, "45° expanded AABB 角落不誤判為 OBB-disk 命中")
    checkNear(cornerClearance, math.sqrt(0.8 * 0.8 + 0.4 * 0.4) - 0.85, EPS,
        "AABB 角落保留正 clearance")

    -- X/Y 整組缺失＝感知快照破損：不做 Frenet 重建，一律 fail-closed。
    local noWorld, _, _, noWorldIndex = C.currentFootprintHit(
        { 13.1 }, { 0.2 }, nil, nil, { 0.7 }, 1,
        bodyX, bodyY, h45, halfW, halfL, 0)
    checkTrue(noWorld, "hardX/Y 整組缺失 → fail-closed blocked")
    checkEq(noWorldIndex, 0, "缺 world 陣列回 invalid hitIndex=0")

    -- 任一必要 parallel 格有洞／NaN 都拒絕整份 snapshot；hitIndex=0 是 invalid sentinel。
    local badNaN, _, _, badNaNIndex = C.currentFootprintHit(
        { 0 / 0 }, { 0.2 }, { 103.1 }, { 200.2 }, { 0.7 }, 1,
        bodyX, bodyY, 0, halfW, halfL, 2.5)
    checkTrue(badNaN, "hardS NaN → fail-closed")
    checkEq(badNaNIndex, 0, "NaN snapshot 回 invalid hitIndex=0")
    local badMissing, _, _, badMissingIndex = C.currentFootprintHit(
        { 13.1 }, {}, { 103.1 }, { 200.2 }, { 0.7 }, 1,
        bodyX, bodyY, 0, halfW, halfL, 2.5)
    checkTrue(badMissing, "hardL 缺項 → fail-closed")
    checkEq(badMissingIndex, 0, "缺項 snapshot 回 invalid hitIndex=0")
    local badWorld, _, _, badWorldIndex = C.currentFootprintHit(
        { 13.1 }, { 0.2 }, { 103.1 }, {}, { 0.7 }, 1,
        bodyX, bodyY, 0, halfW, halfL, 2.5)
    checkTrue(badWorld, "hardY 有洞 → fail-closed")
    checkEq(badWorldIndex, 0, "world parallel array 有洞 → invalid hitIndex=0")
    local badRadius, _, _, badRadiusIndex = C.currentFootprintHit(
        { 13.1 }, { 0.2 }, { 103.1 }, { 200.2 }, {}, 1,
        bodyX, bodyY, 0, halfW, halfL, 2.5)
    checkTrue(badRadius, "hardR 缺項 → fail-closed")
    checkEq(badRadiusIndex, 0, "radius parallel array 有洞 → invalid hitIndex=0")
end

-- =====================================================================
-- Long-vehicle trajectory OBB：中心點淨空但前角命中
-- =====================================================================
scenario("swept OBB：同一障礙對 SmallCar clear、對長車前角 hit")
do
    local px, py = 3.0, 1.2
    local centreRadius = math.sqrt(px * px + py * py)
    checkTrue(centreRadius > 1.0 + 0.2 + 0.15,
        "legacy centre-distance/half-width circle would report clear")
    local rr = 0.2 + 0.15
    local small = C.orientedDistanceSqUnchecked(0, 0, 1, 0, 1.0, 1.8, px, py)
    local long = C.orientedDistanceSqUnchecked(0, 0, 1, 0, 1.0, 3.0, px, py)
    checkTrue(small > rr * rr, "SmallCar front does not reach obstacle")
    checkTrue(long <= rr * rr, "long vehicle front corner hits obstacle")
    local rotated = C.orientedDistanceSqUnchecked(0, 0, 0, 1, 1.0, 3.0, px, py)
    checkTrue(rotated > rr * rr, "OBB heading, not an axis-aligned length box, controls the hit")
    local realType, typeCalls = type, 0
    _G.type = function(v) typeCalls = typeCalls + 1; return realType(v) end
    for _ = 1, 100 do
        C.orientedDistanceSqUnchecked(0, -1, 1, 0, 1, 2, 0, -2.2)
    end
    _G.type = realType
    checkEq(typeCalls, 0, "unchecked hard-pair helper performs no repeated type validation")
end

-- =====================================================================
scenario("殭屍軟縫 softZombieLane：無殭屍回常駐、縫寬夠才偏、無縫回 nil、連續項、窗外不算、快照有洞整批不信")
do
    local lo, hi = {}, {}
    local function z(sl, base, prev, delta, lam)
        local S, L = {}, {}
        for i, p in ipairs(sl) do S[i], L[i] = p[1], p[2] end
        return C.softZombieLane(S, L, #sl, 0, 30, 0.9, base, prev, base - delta, base + delta, lam, lo, hi)
    end
    -- R＝halfW 0.9＋ZOMBIE_R 0.35＋MARGIN 0.30＝1.55；自由段夠寬時離殭屍區間邊再多留 PREFER 0.5
    -- （2026-09-07 實機：貼著 R 過＝0.3m 淨距，殭屍一撲就中，玩家看不出有閃）；段不夠寬退回貼 R
    local P = C.ZOMBIE_PREFER
    checkNear(C.ZOMBIE_R + C.ZOMBIE_MARGIN, 0.65, 1e-12, "殭屍佔位半徑常數＝0.35＋0.30")
    checkNear(P, 0.5, 1e-12, "PREFER＝0.5")
    checkNear(z({}, 0.5, 0.5, 2, 1), 0.5, 1e-12, "窗內無殭屍：回常駐 lane")
    checkNear(z({ { 40, 0 } }, 0, 0, 2, 1), 0, 1e-12, "殭屍在窗外（s=40 > 30）：回常駐 lane")
    checkEq(z({ { 10, 0 } }, 0, 0, 1.5, 1), nil, "中線殭屍、可行帶 ±1.5 < R 1.55：無縫回 nil")
    checkNear(z({ { 10, 0 } }, 0, 0, 2, 1), 1.55, 1e-9, "中線殭屍、可行帶 ±2：右段 [1.55,2] 寬 0.45 留不下 PREFER → 貼區間邊緣 1.55，同 cost 取右")
    checkNear(z({ { 10, 0.5 } }, 0, 0, 2, 1), -1.05 - P, 1e-9, "殭屍偏右 0.5：往左，左段 [−2,−1.05] 留得下 → −1.05−PREFER")
    checkNear(z({ { 10, -2.5 }, { 12, 2.5 } }, 0, 0, 2, 1), 0, 1e-9, "兩側殭屍中間有縫：常駐 lane 本身可行＝不動")
    checkNear(z({ { 10, -1 } }, 0, 1, 2, 1), 0.55 + P, 1e-9,
        "連續項：prev=1 時無約束極小 0.5 落在區間內，投影到 0.55＋PREFER")
    checkEq(z({ { 10, -2 }, { 10, 0 }, { 10, 2 } }, 0, 0, 2, 1), nil, "三隻橫排蓋滿可行帶：nil")
    checkEq(C.softZombieLane({ 1 }, {}, 1, 0, 30, 0.9, 0, 0, -2, 2, 1, lo, hi), nil, "快照缺項：整批不信回 nil")
    checkEq(z({ { 10, 0 } }, 0, 0, 0, 1), nil, "可行帶零寬且被殭屍區間蓋住：nil")
    checkNear(C.softZombieLane({ 10 }, { 0 }, 1, 0, 30, 0.9, 0, 0, 1, -1, 1, lo, hi), 0, 1e-12, "aLo > aHi：回常駐")
    -- 實機 2026-09-06「完全沒閃」：殭屍正壓在常駐 lane（base 1.0）上，帶 ±1.5 → nil；帶 ±3 → 兩側等距取右
    checkEq(z({ { 10, 1.0 } }, 1.0, 1.0, 1.5, 1), nil, "帶寬 ±1.5 < R：正壓車道的殭屍無縫（舊 bug 的形狀）")
    checkNear(z({ { 10, 1.0 } }, 1.0, 1.0, 3.0, 1), 2.55 + P, 1e-9, "帶寬 ±3：正壓車道的殭屍兩側等距（1.55＋PREFER），同 cost 取右 3.05")
    -- 7m 路的真實帶（laneRoom ±2.2 → [−2.0, 2.2]）：右側出帶，只剩左側 −0.55−PREFER
    checkNear(C.softZombieLane({ 10 }, { 1.0 }, 1, 0, 30, 0.9, 1.0, 1.0, -2.0, 2.2, 1, lo, hi), -0.55 - P, 1e-9,
        "非對稱帶 [−2, 2.2]：右側出帶，往左 −0.55−PREFER（2.05 側移）")
    -- 帶邊不留 PREFER：左段 [−2, −1.05]，u0 落在段外時夾到 −1.55（離帶邊 −2 只有 0.45 也可）
    checkNear(C.softZombieLane({ 10 }, { 0.5 }, 1, 0, 30, 0.9, -1.9, -1.9, -2, 2, 1, lo, hi), -1.9, 1e-9,
        "帶邊不留 PREFER：常駐 −1.9 在左段內直接取用")
    -- 零配置：呼叫期間不建 table
    local S, L = { 10, 12, 14 }, { -1.5, 0.2, 1.8 }
    local before = collectgarbage("count")
    collectgarbage("stop")
    for _ = 1, 200 do C.softZombieLane(S, L, 3, 0, 30, 0.9, 0, 0, -2, 2, 1, lo, hi) end
    local after = collectgarbage("count")
    collectgarbage("restart")
    checkTrue(after - before < 8, "200 次呼叫記憶體成長 < 8KB（零 table 配置；實得 " .. string.format("%.1f", after - before) .. "）")
end

-- =====================================================================
-- 情境十四：minS（第 13 參）＝規劃群的弧長下界
-- =====================================================================
scenario("minS：車後點不當群錨、前方照擋、群擴張不把裁掉的後方點接回、nil 保持全點語意")
do
    -- 呼叫端傳 minS = rs − halfL（車尾的弧長）：只有車尾之後的點有資格當**前向**
    -- 規劃群的錨。車後的點不刪、不改語意，交給 contact／倒車另管（見情境十五）。
    -- (a) 同一點集：車後整寬牆（s=6 橫跨 ±3）＋ 前方單一擋線障礙（s=40, l=1.5）
    local sA = { 6, 6, 6, 6, 6, 40 }
    local lA = { -3.0, -1.5, 0, 1.5, 3.0, 1.5 }
    local mNil, aNil, bNil = planMinS(sA, lA, 6, nil)
    checkEq(mNil, "blocked", "無 minS：車後整寬牆當群錨，眼前這條路被判死")
    checkNear(aNil, 6, EPS, "無 minS 的煞停群起點就是車後那道牆")
    checkNear(bNil, 6, EPS, "blocked 的第二回傳同為群起點")
    local mA, aA, bA, cA, dA, offA = planMinS(sA, lA, 6, 20)
    checkEq(mA, "dodge", "有 minS：車後牆不當群錨，前方 40m 那顆才是群")
    checkNear(aA, 32, EPS, "群錨 40 − ENTRY 8 ＝ 32")
    checkNear(bA, 38, EPS, "b ＝ 40 − GAP 2")
    checkNear(cA, 42, EPS, "c ＝ 40 + GAP 2")
    checkNear(dA, 48, EPS, "d ＝ 40 + EXIT 8")
    checkMono(aA, bA, cA, dA, "裁掉車後牆後的剖面")
    checkNear(offA, -1.5, EPS, "側偏只由前方那顆決定（反側第一條 comfort lane）")
    checkTrue(aA >= 20, "側移進入段不再落在車尾之後（那種剖面執行不出來）")
    checkTrue(worstClearance(sA, lA, 6, aA, dA, offA) >= CLR - EPS,
        "選出的 lane 對剖面窗內每個點仍保有膨脹淨空")

    -- (b) 前方障礙照擋：同一道整寬牆搬到前方，minS 不得把已知障礙降級成 clear
    local sB = { 6, 6, 6, 6, 6, 40, 40, 40, 40, 40 }
    local lB = { -3.0, -1.5, 0, 1.5, 3.0, -3.0, -1.5, 0, 1.5, 3.0 }
    local mB, aB, _, _, dB = planMinS(sB, lB, 10, 20)
    checkEq(mB, "blocked", "前方整寬牆照擋（裁的是車後，不是「看不到的就當淨空」）")
    checkNear(aB, 40, EPS, "煞停群回報前方那道牆")
    checkNear(dB, 40, EPS, "群尾同為前方牆，不摻車後那道的 s")

    -- (c) 群擴張不得把裁掉的後方點接回：車後擋線點鏈 8→13→18 與前方 22 每段間距
    -- 都 ≤ GROUP_GAP 6，沒有下界時一輪就串成 [8,22]（群裡含車後點 ⇒ 沒縫）
    local sC = { 8, 13, 18, 22 }
    local lC = { 0, 0, 0, 1.5 }
    local mC0, aC0, _, cC0 = planMinS(sC, lC, 4, nil)
    checkEq(mC0, "blocked", "無 minS：鏈式擴張把三個車後點與前方障礙串成一群")
    checkNear(aC0, 8, EPS, "串成的群從 8 起")
    checkNear(cC0, 22, EPS, "串成的群到 22")
    local mC, aC, bC, cC, dC, offC = planMinS(sC, lC, 4, 18.01)
    checkEq(mC, "dodge", "minS 18.01：三個車後點全裁 ⇒ 群只剩 22 那顆")
    checkNear(aC, 14, EPS, "群錨仍是 22（擴張沒把 4m 外的 18 接回來）⇒ a = 14")
    checkNear(dC, 30, EPS, "d ＝ 22 + EXIT 8")
    checkNear(offC, -1.5, EPS, "側偏由 22 那顆決定")
    checkMono(aC, bC, cC, dC, "裁掉後方鏈後的剖面")
    -- 下界是閉區間：s == minS 的點仍算前向；一旦算進來群就長回 18 ⇒ 沒縫。
    -- 這條同時證明上面的裁切不是空轉（那三點真的能改變結果）
    local mIn, aIn = planMinS(sC, lC, 4, 18)
    checkEq(mIn, "blocked", "minS 18：s == minS 算前向（>=），群長到 18 ⇒ 沒縫")
    checkNear(aIn, 18, EPS, "含 18 的群從 18 起")
    -- 前向鏈照串：下界之後的 25、30 間距 5 ≤ 6 ⇒ 同一群、保持段跨兩顆
    local sD, lD = { 10, 25, 30 }, { 0, 1.5, 1.5 }
    local mD, aD, bD, cD, dD = planMinS(sD, lD, 3, 20)
    checkEq(mD, "dodge", "車後點裁掉後，前向兩顆仍合成一群")
    checkNear(aD, 17, EPS, "a ＝ 25 − 8")
    checkNear(dD, 38, EPS, "d ＝ 30 + 8")
    checkTrue(cD - bD >= 30 - 25, "保持段跨越群裡的兩顆障礙")

    -- (d) nil ＝ 原全點語意：省略第 13 參／明寫 nil／傳一個比所有點都小的下界，三者同義
    local m1, a1, b1, c1, d1, o1 = C.plan(sC, lC, 4, NEED, CORR)
    local m2, a2, b2, c2, d2, o2 = planMinS(sC, lC, 4, nil)
    local m3, a3, b3, c3, d3, o3 = planMinS(sC, lC, 4, -1e6)
    checkTrue(m1 == m2 and a1 == a2 and b1 == b2 and c1 == c2 and d1 == d2 and o1 == o2,
        "省略第 13 參 ＝ 明寫 nil")
    checkTrue(m1 == m3 and a1 == a3 and b1 == b3 and c1 == c3 and d1 == d3 and o1 == o3,
        "全點都在下界之上 ＝ 不裁（與 nil 同語意）")
    -- 壞下界一律 fail-safe：不能把「下界壞掉」變成「當作沒有下界」而規劃到車後
    checkEq(planMinS(sA, lA, 6, 0 / 0), "blocked", "minS NaN → blocked")
    checkEq(planMinS(sA, lA, 6, 1 / 0), "blocked", "minS Inf → blocked")
    checkEq(planMinS(sA, lA, 6, "20"), "blocked", "minS 非數字 → blocked")

    -- (e) 裁的是「群錨／群聚合」，不是點雲：群窗（sObs0 − OBS_HALF）內的車後點仍
    -- 參與候選 lane 的淨空判定。清得過群、卻剛好刮到後輪旁那顆的 lane 不是能走的
    -- lane——這個方向必須保守，不能為了「一致」把候選搜尋也一起裁掉
    local sE, lE = { 24.5, 25 }, { -1.5, 1.5 }
    checkEq(planMinS(sE, lE, 2, 25), "blocked",
        "群窗內的車後點（24.5 ≥ 25−0.7）照樣夾死候選 ⇒ 沒縫")
    local sF = { 24.0, 25 }
    local mF, aF, _, _, _, oF = planMinS(sF, lE, 2, 25)
    checkEq(mF, "dodge", "同一顆點退到群窗外（24.0 < 24.3）就不再參與 ⇒ 有縫")
    checkNear(aF, 17, EPS, "群仍只有 25 那顆（a ＝ 25 − 8）")
    checkNear(oF, -1.5, EPS, "側偏由 25 那顆決定")
end

-- =====================================================================
-- 情境十五：規劃裁切與接觸判定分權 — minS 不是「刪點」
-- =====================================================================
scenario("minS 只裁規劃群：同一份點雲的車後側點仍由 currentFootprintHit 命中")
do
    -- 車身中心 (100,200)、heading 0（+X）、halfW 0.9、halfL 2.4 ⇒ 車尾在 minS = 20。
    -- 點 1 貼在車尾外側 0.1m（u=−2.5、v=1.0：|v| ≥ halfW＝車側後半，不吃車尾帶內豁免），
    -- 弧長 17.5 < minS ⇒ 規劃裁掉；點 2 是前方 40m 的擋線障礙。
    local bodyX, bodyY, halfW, halfL = 100, 200, 0.9, 2.4
    local sArr, lArr = { 17.5, 40 }, { 1.0, 1.5 }
    local xArr, yArr, rArr = { 97.5, 140 }, { 201.0, 201.5 }, { 0.7, 0.7 }
    -- 規劃端：沒有下界時，貼車尾那顆點自己當群錨，側移進入段落在車後
    local mNil, aNil, _, _, _, oNil = planMinS(sArr, lArr, 2, nil)
    checkEq(mNil, "dodge", "無 minS：貼車尾那顆點自己生出一段側移")
    checkNear(aNil, 9.5, EPS, "無 minS 的進入段從 9.5 起（車尾在 20）")
    checkTrue(aNil < 20, "無 minS 的剖面起點在車尾之後＝執行不出來")
    checkNear(oNil, -1.25, EPS, "無 minS 時側偏被那顆車後點牽著走")
    local mMin, aMin, _, _, dMin, oMin = planMinS(sArr, lArr, 2, 20)
    checkEq(mMin, "dodge", "有 minS：規劃只看前方那顆")
    checkNear(aMin, 32, EPS, "剖面改由 40m 的障礙定義（a ＝ 32）")
    checkNear(dMin, 48, EPS, "d ＝ 48")
    checkNear(oMin, -1.5, EPS, "側偏由前方障礙決定")
    -- 接觸端：同一份陣列、同一個 hardN。規劃裁切不得變成「假淨空」——minS 不刪點，
    -- Sensor 也不刪點，車尾那顆實體點照命中，否則貼著障礙也能宣稱過得去
    local blocked, actual, planned, hitI, hitS, hitL, hitX, hitY, poseOnly =
        C.currentFootprintHit(sArr, lArr, xArr, yArr, rArr, 2,
            bodyX, bodyY, 0, halfW, halfL, oMin)
    checkTrue(blocked, "同點雲：貼車尾外側 0.1m 的實體點仍是 contact")
    checkEq(hitI, 1, "命中的正是規劃裁掉的那一顆")
    checkNear(actual, math.sqrt(0.02) - 0.85, EPS,
        "rectangle-vs-disk 淨空（du=dv=0.1、r+pad=0.85）")
    checkNear(hitS, 17.5, EPS, "回傳命中點 hardS（< minS）")
    checkNear(hitL, 1.0, EPS, "回傳命中點 hardL")
    checkNear(hitX, 97.5, EPS, "world 權威 hardX")
    checkNear(hitY, 201.0, EPS, "world 權威 hardY")
    checkNear(planned, 0.75, EPS, "同一顆點對繞行 lane −1.5 尚有 0.75 淨空")
    checkTrue(poseOnly, "規劃線淨空、當前姿態命中 ⇒ poseOnly（歸因是姿態不是路線）")
end

-- =====================================================================
scenario("current footprint：整格方塊（hardB）以方塊算淨距，不是外接圓")
do
    -- 0929j：solidtrans／solid 是引擎的整格方塊（半邊 0.5）。外接圓 0.7 在軸向多估 0.2，玩家 Oshkosh 與 E2E
    -- 的窄縫都卡在這 0.2；方塊以它在車身兩軸的外框算（軸對齊時與引擎一致，斜向略保守）。
    local bodyX, bodyY = 100, 200
    local halfW, halfL = 0.9, 2.2
    -- 方塊中心在車右側 v=1.7：面在 1.2，車身右緣 0.9 → 真淨距 0.3
    local hit, actual = C.currentFootprintHit({ 0 }, { 1.7 }, { 100 }, { 201.7 }, { 0.7 }, 1,
        bodyX, bodyY, 0, halfW, halfL, 0, 0, { 0.5 })
    checkEq(hit, false, "軸對齊方塊：面距 0.3、pad 0 不命中")
    checkNear(actual, 0.3, EPS, "軸對齊方塊：淨距＝方塊面到車身（圓會算成 0.1）")
    local _, actualPad = C.currentFootprintHit({ 0 }, { 1.7 }, { 100 }, { 201.7 }, { 0.7 }, 1,
        bodyX, bodyY, 0, halfW, halfL, 0, 0.15, { 0.5 })
    checkNear(actualPad, 0.15, EPS, "正 pad 照圓的語意再扣（0.3−0.15）")
    local _, circle = C.currentFootprintHit({ 0 }, { 1.7 }, { 100 }, { 201.7 }, { 0.7 }, 1,
        bodyX, bodyY, 0, halfW, halfL, 0, 0)
    checkNear(circle, 0.1, EPS, "沒有 hardB（舊呼叫端）照舊是外接圓")
    -- 45° 車身：方塊外框在車身兩軸各 0.5·√2
    local h45 = math.pi * 0.25
    local c45 = math.sqrt(0.5)
    local u, v = 0, 2.0
    local x45, y45 = bodyX + u * c45 - v * c45, bodyY + u * c45 + v * c45
    local _, diag = C.currentFootprintHit({ 0 }, { 2.0 }, { x45 }, { y45 }, { 0.7 }, 1,
        bodyX, bodyY, h45, halfW, halfL, 0, 0, { 0.5 })
    checkNear(diag, 2.0 - 0.9 - 0.5 * math.sqrt(2), EPS, "斜向：方塊外框（對角）不低估")
    -- 負 pad：外框縮 |pad|，車身壓進方塊仍命中（不 fail-open）
    local inside = C.currentFootprintHit({ 0 }, { 1.0 }, { 100 }, { 201.0 }, { 0.7 }, 1,
        bodyX, bodyY, 0, halfW, halfL, 0, -0.1, { 0.5 })
    checkTrue(inside, "負 pad：車身在方塊裡仍命中")
    -- 方塊面在 0.85、車身右緣 0.9＝名義重疊 0.05；物理檔 pad −0.1 允許 0.1 的名義重疊 → 仍有 0.05
    local nominalHit, nominal = C.currentFootprintHit({ 0 }, { 1.35 }, { 100 }, { 201.35 }, { 0.7 }, 1,
        bodyX, bodyY, 0, halfW, halfL, 0, -0.1, { 0.5 })
    checkEq(nominalHit, false, "負 pad −0.1：名義重疊 0.05 不命中（物理檔同源）")
    checkNear(nominal, 0.05, EPS, "負 pad −0.1：名義重疊 0.05 還剩 0.05")
end

-- =====================================================================
scenario("轉角改線格網 cornerCut（1017j）：只取內側、成本排序、截斷、零配置")
do
    -- 合成 L 型：K=(0,0)，入彎臂往東 (1,0)、左轉出彎臂往 −y（PZ 世界 y 向南＝往北）。內側＝l<0（入臂的 −y、出臂的 −x）。
    local function newSc()
        return { u1 = {}, v1 = {}, u2 = {}, v2 = {}, rr = {}, lin = {}, lout = {}, cost = {}, win = {}, wout = {} }
    end
    local NEED, LIM, STEP, ARM, ZONE = 1.4, 12, 0.5, 9, 40
    local function run(px, py, pr, inner, maxPairs, sc, outer)
        sc = sc or newSc()
        local n = #px
        local found, tried, trunc = C.cornerCut(px, py, pr, n, 0, 0, 1, 0, 0, -1, inner or -1, NEED, LIM, LIM, STEP,
            ARM, ARM, ZONE, maxPairs or 400, 4, sc, outer)
        return found, tried, trunc, sc
    end
    -- (ok) 入臂原線上 u=−6 一根柱、內側 4.5m 再一根（r 0.15）＝內側一道門：可行 l_in ∈ [−2.95, −1.55]
    local px, py, pr = { -6, -6 }, { 0, -4.5 }, { 0.15, 0.15 }
    local found, tried, trunc, sc = run(px, py, pr, -1, 1000)
    checkTrue(found >= 1, "(ok) 內側一道門：找得到候選（found=" .. found .. "）")
    checkNear(sc.lin[1], -2.0, EPS, "(ok) 第一名的入臂平移＝離原線最近的可行內側格（−2.0）")
    checkNear(sc.lout[1], 0, EPS, "(ok) 第一名的出臂不平移（T 只往入臂內側移）")
    checkNear(sc.win[1], 2.35, EPS, "(ok) 入臂內側淨空＝到內側柱 2.5 扣半徑 0.15")
    checkNear(sc.wout[1], 5.85, EPS, "(ok) 出臂窗（T 後 2..11m）內側那根柱離出臂線 6m 扣半徑")
    for q = 1, found do
        checkTrue(sc.lin[q] <= 0 and sc.lout[q] <= 0, "(ok) 第 " .. q .. " 名只在內側（lin=" .. sc.lin[q] .. " lout=" .. sc.lout[q] .. "）")
        if q > 1 then checkTrue(sc.cost[q] >= sc.cost[q - 1], "(ok) 成本由小到大（第 " .. q .. " 名）") end
    end
    checkTrue(not trunc and tried == 624, "(ok) 25×25−1 對全試、不截斷（tried=" .. tried .. "）")
    -- (wall) 內側整片封死（入臂原線上一排、內側象限每 1m 一點）＋外側也封：0 條
    local wx, wy, wr = {}, {}, {}
    local function put(x, y) wx[#wx + 1], wy[#wy + 1], wr[#wr + 1] = x, y, 0.15 end
    for x = -20, -1 do put(x, 0) end
    for x = -20, -1 do for y = -20, -1 do put(x, y) end end
    found = run(wx, wy, wr)
    checkEq(found, 0, "(outer) 內側封死、外側空著：預設只取內側＝0 條（外圈由 Driver 另外問）")
    -- 同一份點雲問外圈（1225a）：只出外側的平移，內外不混搭。違規證明：outer 不翻方向＝0 條、紅
    local fo, _, _, so = run(wx, wy, wr, -1, 400, nil, true)
    local outOnly = fo >= 1
    for q = 1, fo do if so.lin[q] < 0 or so.lout[q] < 0 then outOnly = false end end
    checkTrue(outOnly, "(outer) outer 真：同一份點雲外側有候選、平移都在外側（found=" .. fo .. " lin=" .. tostring(so.lin[1]) .. " lout="
        .. tostring(so.lout[1]) .. "）")
    -- 同一份點雲當右轉（內側變成 +y／+x，那一側是空的）＝找得到：上面的 0 條是「只取內側」造成的，不是格網壞掉
    found = run(wx, wy, wr, 1)
    checkTrue(found >= 1, "(outer) 對照：同一點雲換成右轉（內側＝空的那邊）就有候選（found=" .. found .. "）")
    for x = -20, 20 do for y = 1, 20 do put(x, y) end end
    for y = -20, 20 do put(1, y) end
    found = run(wx, wy, wr)
    fo = run(wx, wy, wr, -1, 400, nil, true)
    checkTrue(found == 0 and fo == 0, "(wall) 內外都封死：內圈、外圈都 0 條")
    -- (pairs) 格網 625−1 對、上限 400：試滿 400 就截斷並回報
    found, tried, trunc = run({}, {}, {}, -1, 400)
    checkTrue(trunc == true and tried == 400 and found == 4,
        "(pairs) 截斷在 CORNER_CUT_PAIRS（tried=" .. tried .. " trunc=" .. tostring(trunc) .. "）、仍保留前 4 名")
    -- 壞輸入＝0 條（fail-closed）
    found = C.cornerCut({ 0 / 0 }, { 0 }, { 0.1 }, 1, 0, 0, 1, 0, 0, -1, -1, NEED, LIM, LIM, STEP, ARM, ARM, ZONE, 400, 4, newSc())
    checkEq(found, 0, "NaN 點＝0 條")
    found = C.cornerCut(px, py, pr, 2, 0, 0, 1, 0, 1, 0, -1, NEED, LIM, LIM, STEP, ARM, ARM, ZONE, 400, 4, newSc())
    checkEq(found, 0, "兩臂平行（不是轉角）＝0 條")
    -- (zero-alloc)
    local zsc = newSc()
    run(px, py, pr, -1, 400, zsc)
    collectgarbage("collect")
    collectgarbage("stop")
    local kb0 = collectgarbage("count")
    for _ = 1, 200 do run(px, py, pr, -1, 400, zsc) end
    local kb1 = collectgarbage("count")
    collectgarbage("restart")
    checkTrue(kb1 - kb0 < 8, "(zero-alloc) 200 次呼叫記憶體成長 < 8KB（實得 " .. string.format("%.1f", kb1 - kb0) .. "）")
    -- (zone) 1114m：每一對只走 K 周圍 zoneR 內壓緊的點。區外加 2000 個點、區內同一份點雲：結果逐位不變（舊制每一對走全部 hn 點）；
    --   隨機點雲與逐點走全部點的參考實作逐位相同。缺 sc.rr＝0 條（fail-closed）。
    --   違規證明：壓緊時漏寫 rr（沿用全域索引 p）＝(zone-ref) 紅。
    local function refCut(hx, hy, hr, hn, kx, ky, ix, iy, ox, oy, inner, needHalf, limIn, limOut, step, armIn, armOut,
            zoneR, maxPairs, maxOut)
        local u1, v1, u2, v2, out = {}, {}, {}, {}, {}
        for p = 1, hn do
            local dx, dy = hx[p] - kx, hy[p] - ky
            if dx * dx + dy * dy <= zoneR * zoneR then
                u1[p], v1[p], u2[p], v2[p] = dx * ix + dy * iy, -dx * iy + dy * ix, dx * ox + dy * oy, -dx * oy + dy * ox
            else
                u1[p], v1[p], u2[p], v2[p] = 1e9, 0, 1e9, 0
            end
        end
        local sn, cs = ix * oy - iy * ox, ix * ox + iy * oy
        local iMax, jMax, tried = math.floor(limIn / step + 1e-9), math.floor(limOut / step + 1e-9), 0
        for k = 1, iMax + jMax do
            for i = math.max(0, k - jMax), math.min(iMax, k) do
                if tried >= maxPairs then return out, tried end
                tried = tried + 1
                local lin, lout = inner * i * step, inner * (k - i) * step
                local ut = (lout - lin * cs) / -sn
                local upt = lin * sn + ut * cs
                local win, wout, ok = 1e9, 1e9, true
                for p = 1, hn do
                    local r = hr[p]
                    if u1[p] >= ut - armIn and u1[p] <= ut + needHalf then
                        local d = v1[p] - lin
                        if math.abs(d) < r + needHalf then ok = false; break end
                        if d * inner > 0 and math.abs(d) - r < win then win = math.abs(d) - r end
                    end
                    if u2[p] >= upt - needHalf and u2[p] <= upt + armOut then
                        local d = v2[p] - lout
                        if math.abs(d) < r + needHalf then ok = false; break end
                        if d * inner > 0 and math.abs(d) - r < wout then wout = math.abs(d) - r end
                    end
                end
                if ok then
                    out[#out + 1] = { lin = lin, lout = lout, win = win, wout = wout,
                        cost = math.abs(lin) + math.abs(lout) + math.sqrt(ut * ut + lin * lin), q = #out }
                end
            end
        end
        return out, tried
    end
    local seed = 12345
    local function rnd() seed = (seed * 1103515245 + 12345) % 2147483648; return seed / 2147483648 end
    local bad = 0
    for trial = 1, 30 do
        local qx, qy, qr = {}, {}, {}
        for p = 1, 60 + trial * 10 do
            qx[p], qy[p], qr[p] = (rnd() - 0.7) * 80, (rnd() - 0.6) * 80, 0.15 + rnd() * 0.6
        end
        local f1, t1, _, s1 = run(qx, qy, qr, -1, 400)
        local ref, t2 = refCut(qx, qy, qr, #qx, 0, 0, 1, 0, 0, -1, -1, NEED, LIM, LIM, STEP, ARM, ARM, ZONE, 400, 4)
        table.sort(ref, function(a, b) if a.cost ~= b.cost then return a.cost < b.cost end return a.q < b.q end)
        local same = t1 == t2 and f1 == math.min(4, #ref)
        for q = 1, f1 do
            local e = ref[q]
            if not e or e.lin ~= s1.lin[q] or e.lout ~= s1.lout[q] or e.win ~= s1.win[q] or e.wout ~= s1.wout[q]
                    or e.cost ~= s1.cost[q] then same = false end
        end
        if not same then bad = bad + 1 end
    end
    checkEq(bad, 0, "(zone-ref) 30 份隨機點雲（含區外點）與逐點走全部點的參考實作逐位相同")
    local fx, fy, fr = { px[1], px[2] }, { py[1], py[2] }, { pr[1], pr[2] }
    for p = 1, 2000 do fx[#fx + 1], fy[#fy + 1], fr[#fr + 1] = 200 + p, -300, 0.15 end
    local fA, tA, _, sA = run(px, py, pr, -1, 1000)
    local fB, tB, _, sB = run(fx, fy, fr, -1, 1000)
    checkTrue(fA == fB and tA == tB and sA.lin[1] == sB.lin[1] and sA.win[1] == sB.win[1] and sA.wout[1] == sB.wout[1],
        "(zone) 區外多 2000 點：結果不變（found " .. fA .. "/" .. fB .. "）")
    local noRr = newSc()
    noRr.rr = nil
    checkEq(C.cornerCut(px, py, pr, 2, 0, 0, 1, 0, 0, -1, -1, NEED, LIM, LIM, STEP, ARM, ARM, ZONE, 400, 4, noRr), 0,
        "(zone) 缺 sc.rr＝0 條（fail-closed）")
end

-- =====================================================================
scenario("看出口的改線格網 cornerThrough（1227x）：出口要淨空到 uNeed、兩臂左右不限、整條都寬的先送、零配置")
do
    -- 同上面的 L 型：K=(0,0)、入彎臂往東、左轉出彎臂往 −y（出臂座標 u′＝−y、l_out＝x）；車在入臂 u=−25 的中心線上
    local function newSc() return { lin = {}, lout = {}, cost = {}, win = {}, wout = {}, tIn = {}, tOut = {} } end
    local NEED, LIM, STEP, ARM, RUN, LOOK = 1.2, 12, 0.5, 9, 7, 30
    local function run(P, sc, look, uCar, lCar)
        local px, py, pr = {}, {}, {}
        for i, q in ipairs(P) do px[i], py[i], pr[i] = q[1], q[2], q[3] or 0.15 end
        sc = sc or newSc()
        local found, tried = C.cornerThrough(px, py, pr, #P, 0, 0, 1, 0, 0, -1, NEED, LIM, LIM, STEP, uCar or -25, lCar or 0, RUN,
            look or LOOK, ARM, 4, sc)
        return found, tried, sc
    end
    local function wall(P, x0, x1, y) for x = x0, x1, 0.5 do P[#P + 1] = { x, y } end end
    -- (free) 空的：原線第一名
    local found, tried, sc = run({})
    checkTrue(found == 4 and sc.lin[1] == 0 and sc.lout[1] == 0 and tried == 49 * 49, "(free) 沒有障礙：原線第一名（found=" .. found
        .. " tried=" .. tried .. " lin=" .. tostring(sc.lin[1]) .. " lout=" .. tostring(sc.lout[1]) .. "）")
    -- (exit) 轉角後 25 m 一排路障，只留 x −10..−5 的缺口：出臂線要對準缺口（l_out ∈ (−10＋1.35, −5−1.35)）。違規證明：只看到 uNeed 10＝紅
    local P = {}
    wall(P, -20, -10, -25)
    wall(P, -5, 20, -25)
    found, _, sc = run(P)
    local inGap = found >= 1
    for q = 1, found do if sc.lout[q] < -8.65 or sc.lout[q] > -6.35 then inGap = false end end
    checkTrue(inGap, "(exit) 出臂線都對準 25 m 外的缺口（found=" .. found .. " lout=" .. tostring(sc.lout[1]) .. "）")
    found, _, sc = run(P, nil, 10)
    checkTrue(found >= 1 and sc.lout[1] == 0, "(exit) 對照：只看 10 m 就照原線（lout=" .. tostring(sc.lout[1]) .. "）")
    -- (shut) 缺口也封：0 條
    wall(P, -10, -5, -25)
    checkEq(run(P), 0, "(shut) 出口整排封死：0 條")
    -- (short) 下一個彎很近（uNeed 11.8）、中間整排封死：交點不能落在要看的那一段之後（德克丹那種短出臂）。違規證明：不限交點＝紅
    local S = {}
    wall(S, -20, 20, -9.5)
    checkEq(run(S, nil, 11.8), 0, "(short) 短出臂整排封死：0 條")
    -- (mixed) 入臂內側與原線封死（只剩外側 ＋y）、出口缺口在內側（−x）：兩側混搭也找得到（cornerCut 不混搭）
    P = {}
    for y = -14, 1.5, 0.5 do P[#P + 1] = { -15, y } end
    wall(P, -20, -9, -25)
    wall(P, -4, 20, -25)
    found, _, sc = run(P, nil, nil, -50)
    checkTrue(found >= 1 and sc.lin[1] > 0 and sc.lout[1] < 0, "(mixed) 入臂偏外、出臂偏內（found=" .. found .. " lin="
        .. tostring(sc.lin[1]) .. " lout=" .. tostring(sc.lout[1]) .. "）")
    -- (slant) 入臂只剩 l=4 的缺口（u=−5），車還在斜切過去的 u=−20 那裡、正對缺口有一根柱：不算這條線的。違規證明：照樣算＝0 條、紅
    P = {}
    for y = -14, 14, 0.5 do if y < 2.5 or y > 5.5 then P[#P + 1] = { -5, y } end end
    P[#P + 1] = { -20, 4 }
    found, _, sc = run(P)
    checkTrue(found >= 1 and sc.lin[1] == 4, "(slant) 斜切過去那段的柱不擋（found=" .. found .. " lin=" .. tostring(sc.lin[1]) .. "）")
    -- (room) 車離 T 不到最短進場長：不送。車在 u=−5、RUN=7：入臂 ut＝−l_out（出臂往外 l_out ≥ 2 才夠）
    found, _, sc = run({}, nil, nil, -5)
    local far = found >= 1
    for q = 1, found do if sc.lout[q] < 2 then far = false end end
    checkTrue(far, "(room) 進場長不夠的不送（found=" .. found .. " lout=" .. tostring(sc.lout[1]) .. "）")
    -- (wide) 原線剛好擠得過（兩側各 1.4 m）、旁邊 2.5 m 外整條都寬：寬的先送
    P = {}
    for y = -28, -4, 0.5 do
        P[#P + 1] = { 1.4, y }
        P[#P + 1] = { -1.4, y }
    end
    found, _, sc = run(P)
    checkTrue(found >= 1 and sc.lout[1] ~= 0, "(wide) 擠得過的原線不排第一（lout=" .. tostring(sc.lout[1]) .. "）")
    -- (bad) 壞輸入 0 條；大點雲不配置 table
    checkEq(run({ { 0 / 0, 0 } }), 0, "(bad) NaN 點＝0 條")
    checkEq(C.cornerThrough({}, {}, {}, 0, 0, 0, 1, 0, 1, 0, NEED, LIM, LIM, STEP, -25, 0, RUN, LOOK, ARM, 4, newSc()), 0,
        "(bad) 兩臂同向＝0 條")
    P = {}
    for k = 1, 500 do P[k] = { -20 + k % 40, -k * 0.1 } end
    local bx, by, br, bs = {}, {}, {}, newSc()
    for i, q in ipairs(P) do bx[i], by[i], br[i] = q[1], q[2], 0.15 end
    local function again() return C.cornerThrough(bx, by, br, 500, 0, 0, 1, 0, 0, -1, NEED, LIM, LIM, STEP, -25, 0, RUN, LOOK, ARM, 4, bs) end
    again()
    collectgarbage()
    collectgarbage("stop")
    local k0 = collectgarbage("count")
    for _ = 1, 20 do again() end
    local grown = collectgarbage("count") - k0
    collectgarbage("restart")
    checkTrue(grown < 1, "(alloc) 重複呼叫不配置（" .. string.format("%.2f", grown) .. " KB）")
end

-- =====================================================================
closeScenario()
print()
print("情境 " .. scenarios .. " 個、斷言 " .. assertions .. " 項")
if failures > 0 then
    print(failures .. " 項失敗")
    if os and os.exit then os.exit(1) end
    error(failures .. " 項失敗")
end
print("全部通過")
