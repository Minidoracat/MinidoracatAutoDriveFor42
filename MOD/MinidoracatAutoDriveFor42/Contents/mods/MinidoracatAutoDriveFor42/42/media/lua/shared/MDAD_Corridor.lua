-- MDAD_Corridor.lua — 繞行縫隙規劃與 current-pose 車身守門：純數學，不碰任何 PZ API。
--
-- 這個檔案裡沒有 getGridSquare、沒有 vehicle、沒有 SandboxVars、沒有 Events、
-- 沒有 userdata。輸入全是純量與扁平陣列，輸出也全是純量。
-- 理由與 shared/MDAD_Follower.lua 同一套：
--   1. 離線可測：scripts/test_corridor.lua 直接 loadfile 本檔就能跑完整情境，
--      不需要任何假全域。縫隙判定算錯在遊戲裡的表徵是「車擦著障礙開過去」，
--      那種回歸靠肉眼看不出是「膨脹半徑漏加車寬」還是「群聚合把遠障礙拉進來」。
--   2. 職責邊界清楚：感知（client/MDAD_Sensor）負責把世界掃成扁平點集，
--      本模組只做縫隙規劃與「目前車身是否已碰到點集」的純幾何判定。
--
-- ---------------------------------------------------------------------------
-- 介面契約（感知層與 driver 依此接線，勿在此處加入 PZ 相依）
-- ---------------------------------------------------------------------------
-- MDADCorridor.plan(hardS, hardL, hardN, needHalf, corridorHalf, preferL?, hardR?, baseL?, roadLo?, roadHi?, refineComfort?)
--     hardS, hardL ＝ 硬障礙點的扁平陣列（**兩條平行陣列**，第 i 點＝hardS[i], hardL[i]）。
--                    hardS[i] ＝ 該點投影到路線的弧長 s（公尺，與 follower 的 profile.s 同一空間）。
--                    hardL[i] ＝ 橫向偏移 l（公尺；PZ 世界 Y 向南，數學 CCW 法向＝行進方向右側，故正號＝右）。
--                    **本模組視兩條陣列為唯讀**，不寫、不排序、不複製。
--     hardN        ＝ 有效筆數。感知層的 buffer 會重用，所以筆數是參數而不是 #hardS。
--     needHalf     ＝ 車半寬 ＋ 安全 margin（典型 1.4）。非有限正數 → 預設 1.4。
--     corridorHalf ＝ 走廊半寬（典型 3.0，即 6 公尺道寬）。非有限正數 → 預設 3.0。
--     preferL       ＝ 候選搜尋中心（選填）；按實際橫移距離選最近可行 lane。
--                     非有限數 → 0；只改搜尋順序，不改候選集與淨空門檻。
--     hardR         ＝ 逐點障礙半徑平行陣列（選填）；壞值保守回落 OBS_HALF。
--     baseL         ＝ 實際行駛基準線（選填）；擋線判定以它為中心。
--     roadLo/roadHi ＝ 路面帶邊界（選填）；有帶內縫時不為 comfort 偏到帶外。
--     refineComfort ＝ 是否在 safe lane 同側找額外餘裕（選填，預設 true）。
--                     false 保留原 first-safe lane，供 ban 後重規劃（物理推撞 ban
--                     與 world-sweep 候選枚舉）使用，避免又走回剛否決的縫。
--     筆數防呆：hardN 非有限非負整數、hardS／hardL 不是 table、或 1..hardN 之間
--               **任一格缺項／非有限數** → 整批不信，fail-safe 回 "blocked"；
--               只有合法的 hardN == 0 才回 "clear"。缺項代表呼叫端 buffer 沒填滿
--               或掃描中途被打斷，此時前半段資料的「沒有障礙」也不可信，逐點跳過
--               只會生出一份看似完整、其實有洞的規劃。
--
--     回 mode, a, b, c, d, offL（六個純量，恆非 nil）
--       mode ＝ "clear"   沒有任何障礙擋住 baseL 行駛基準線。a..offL 全為 0。
--       mode ＝ "dodge"   找到縫隙。四個斷點是側偏剖面的 s 座標（絕對弧長）：
--                         a  開始離開呼叫端的 baseline（通常是 laneBias）
--                         b  側移到位（此後 offset 恆為 offL）
--                         c  開始回歸
--                         d  回歸完成（此後回到呼叫端 baseline）
--                         恆滿足 a < b <= c < d；offL ＝ 保持段的橫向偏移（正號＝右）。
--       mode ＝ "blocked" 走廊內沒有任何可行縫隙。此時
--                         a ＝ b ＝ 障礙群起點 sObs0（呼叫端據此算煞停距離），
--                         c ＝ d ＝ 障礙群終點 sObs1，offL ＝ 0。
--
--     **零 table 配置**：不建陣列、不建 closure、多回傳值走 Lua 堆疊。
--     "clear"／"dodge"／"blocked" 是 chunk 的常數字串，也不配置。
--
-- MDADCorridor.currentFootprintHit(
--     hardS, hardL, hardX, hardY, hardR, hardN,
--     bodyX, bodyY, vehicleH, halfW, halfL, expectedLane)
--     ＝ expected-path planner 之外的 current-body OR-gate；不改 plan() 的 baseline。
--       位置一律以世界座標 hardX／hardY 為權威（Sensor 永遠成對配置）；
--       陣列缺失、table 內有洞、或任一必要純量非有限時，保守回 blocked。
--     bodyX/bodyY ＝車身 OBB 中心；halfW/halfL ＝ script extents 的一半。
--       呼叫端應用 vehicle:getWorldPos(COM offset) 算中心；PZ 原生碰撞多邊形同樣以
--       COM transform 與 extents 建四角（zombie/vehicles/VehiclePoly.java:52-88）。
--     點視為半徑 hardR+0.15 的 disk；0.15m 與原生擴張 poly 的安全圈一致
--       （zombie/vehicles/BaseVehicle.java:4133-4168）。
--     回 blocked, actualClearance, plannedClearance, hitIndex, hitS, hitL, hitX, hitY,
--       poseOnly（九個純量，恆非 nil）。actualClearance 取全部點的最小
--       rectangle-vs-disk 淨空；plannedClearance 是同一點對 expectedLane 的橫向淨空。
--       blocked iff actualClearance <= 0；poseOnly iff blocked 且 plannedClearance > 0。
--       合法 hardN==0 回 false 與八個 0/false；壞 snapshot 回 true、hitIndex=0，
--       讓呼叫端能 fail-closed 又不把資料破損誤記成真實障礙。
--     **零 table 配置且唯讀**：不建陣列、不改任何輸入，只回多個純量。
--     車尾後方且在車寬帶內（u<0、|v|<halfW）的點不參與——這是「前進 contact」閘，
--     前進本身就是脫離方向；倒車安全由 Driver 的 rear probe 另管。
--
-- ---------------------------------------------------------------------------
-- plan() 演算法（四步；為什麼是這四步）
-- ---------------------------------------------------------------------------
-- ① 擋行駛線篩選：把車半寬一次性膨脹進障礙，淨空門檻 clr ＝ 點半徑 + needHalf。
--    |l - baseL| < clr 才算擋線。全部沒有 → "clear"。
--    膨脹（Minkowski sum）做在這裡的好處：之後所有判定都退化成「點可行性」，
--    不必在縫隙寬度、車寬、障礙寬之間反覆換算——那正是這類程式最會寫錯的地方。
--
-- ② 最近障礙群：取擋線障礙中 s 最小者為錨，把 s 距離 GROUP_GAP（6 公尺）內的
--    擋線障礙逐一拉進群，群邊界可再擴張（鏈式）。得 [sObs0, sObs1]。
--    為什麼要「群」而不是逐一障礙：一排路障、一列拋錨車是**一個**障礙事件，
--    逐一繞行會生出 S 形的來回側移（進入-回歸-進入-回歸），實機表現是車在障礙
--    之間左右甩。群聚合把它們合成一段「持續側偏」。
--    不排序（Kahlua 的 table.sort 是遞迴 quicksort，已排序輸入會退化成 O(n) 深度、
--    數百筆就爆 coroutine 堆疊；AGENTS.md 鐵則），改用多輪線性掃描直到邊界不再
--    擴張，輪數上限 ROUNDS_MAX ＝ 8。輸入若是 s 遞增（感知層的自然輸出）一輪就收；
--    最壞排序下 8 輪只能串 8 節，群被截短的後果僅是「繞行段偏短」，而繞行是事件
--    驅動的——下一輪掃描會用新的錨再算一次。
--
-- ③ safe 縫隙搜尋：在群的 s 範圍（各向擴張 OBS_HALF）內，取**全部**硬障礙
--    （含不擋中心線的），因為決定縫隙邊界的正是那些側邊障礙。可行的 l 必須與
--    每個點都保持 clr 的橫向距離。在
--    [-(corridorHalf - needHalf), corridorHalf - needHalf] 內用固定步長
--    STEP＝0.25 的格點線性掃描；候選集錨在 l＝0，搜尋順序依與 preferL 的實際
--    距離由近而遠。完全等距時偏左。找到第一條 safe lane；找不到 → "blocked"。
--    格點錨在 0 讓左右候選集完全對稱；代價是走廊邊緣最後不到 0.25 公尺的縫隙
--    掃不到——那種縫吃不下感知誤差，不要也罷。
--
-- ④ comfort refinement：first-safe 的格點殘差只有 0.10..0.35m，若直接映射
--    sweep margin，正常寬縫也會被系統性壓到約 12..16 km/h。保留已選側別與
--    路面優先級，最多再往同側外推 3 格（0.75m），取第一條達
--    needHalf + COMFORT_EXTRA 的 lane；沒有就逐位元回傳原 safe lane。不是
--    max-margin 搜尋，不會一路跑到走廊／人行道邊緣；offL == preferL 無既有
--    側別時，refinement 固定往正側（右）嘗試。
--
-- 明確不做（規劃書 D6 §2.4）：同倫類枚舉、elastic band 迭代、動態障礙重規劃、
-- 倒車規劃。理由不是難寫，是**每幀全軌跡優化的成本吃掉整個 0.5ms 預算**，而
-- 「一次側偏繞開靜止障礙」已經涵蓋實機 95% 的情況；剩下的 5% 走保守 fallback
-- （減速停車請玩家接管）遠比一份算不完的最佳軌跡安全。
--
-- 已知殘留（誠實面對，別在此處偷偷擴大範圍）：
-- * 縫隙只在障礙群的 s 範圍內判定。落在 b..c 之外、a..b／c..d 這兩段 2 公尺
--   進退區間裡的**不擋線**障礙，不參與 offL 的可行性——它們在側移過程中理論上
--   可能被擦到。真正擋線的那些不受影響（GROUP_GAP ＝ 6 > GAP ＝ 2，早被拉進群）。
--   把窗口開到 [a, d] 會讓遠處的路肩障礙否決掉眼前這條真的過得去的縫。
-- * 完整停車輪廓可含掃描起點後方的點；呼叫端用 minS 限定規劃群的起點。
--   原始世界點不刪，車身接觸與候選掃掠仍須看完整輪廓。
--
-- 效能守則（Kahlua）：庫函式都是 JavaFunction，每次呼叫都跨 Lua↔Java 邊界。
-- 因此 type／math.floor 在載入期取成 local upvalue；絕對值一律用 `if v < 0 then
-- v = -v end`、夾限一律用純 Lua 比較，全程不呼叫 math.abs／math.min／math.max。
-- 整個 plan() 只剩最多兩次 floor 跨界（筆數整數檢查、格點上限），其餘純算術。

MDADCorridor = MDADCorridor or {}

-- type 刻意走全域（不取 `local type = type`）：plan 是事件驅動、每次呼叫 type 至多
-- 2n+4 次，跨界成本無感；而 self-init 寫法會被 check_lua_bindings 的前向引用掃描
-- 誤判（bytecode 看到 GETGLOBAL 撞同名 local）。floor 從 math 表取不受影響。
local floor = math.floor
local sqrt, cos, sin = math.sqrt, math.cos, math.sin

local OBS_HALF = 0.7              -- 障礙格半寬（公尺）：B42 一格 1 公尺，取略小於半格
local FOOTPRINT_PAD = 0.15        -- current body 對點障礙的固定安全圈（見介面契約來源）
-- 起步近物限速的前方帶（1004e）：第 10 回傳只算車身往前延伸、兩側各再寬這麼多的帶內點。舊制取前半車身任何方向
-- 最近的點：正式服 0.18.x 28 段起步有 27 段被車側 1.6–4m 外的東西壓到 8 km/h 以下（MIN_EXEC 抬回 8 爬 1–4 秒）；
-- 往常駐線斜切會掃到的點改由 Driver 的 Drive.transitionHold 管。
local FRONT_STRIP_PAD = 0.5
MDADCorridor.FRONT_STRIP_PAD = FRONT_STRIP_PAD
MDADCorridor.FOOTPRINT_PAD = FOOTPRINT_PAD -- Driver 實測落後量守門的預測車身用同一個安全圈（Drive.lagGuardScan）
local GROUP_GAP = 6               -- 群聚合的 s 間距上限（公尺）
local ROUNDS_MAX = 8              -- 群邊界擴張的輪數上限（見上方 ② 的說明）
local ENTRY = 8                   -- 進入段長度（公尺）：a = sObs0 - ENTRY
local EXIT = 8                    -- 回歸段長度（公尺）：d = sObs1 + EXIT
local GAP = 2                     -- 障礙前後的保持餘裕（公尺）：b = sObs0 - GAP、c = sObs1 + GAP
local MIN_SEG = 2                 -- 進入／回歸段的最小長度（障礙就在眼前時的下限）
local STEP = 0.25                 -- 橫向格點步長（公尺）
local COMFORT_EXTRA = 0.7         -- 淨空加碼；含 planner/sweep 的 0.1 差後，margin 可達 0.8
local NEED_HALF_DEFAULT = 1.4     -- needHalf 預設（車半寬 + margin）
local CORRIDOR_HALF_DEFAULT = 3.0 -- corridorHalf 預設（6 公尺道寬）

MDADCorridor.OBS_HALF = OBS_HALF
MDADCorridor.GROUP_GAP = GROUP_GAP
MDADCorridor.ROUNDS_MAX = ROUNDS_MAX
MDADCorridor.ENTRY = ENTRY
MDADCorridor.EXIT = EXIT
MDADCorridor.GAP = GAP
MDADCorridor.MIN_SEG = MIN_SEG
MDADCorridor.STEP = STEP
MDADCorridor.COMFORT_EXTRA = COMFORT_EXTRA
MDADCorridor.NEED_HALF_DEFAULT = NEED_HALF_DEFAULT
MDADCorridor.CORRIDOR_HALF_DEFAULT = CORRIDOR_HALF_DEFAULT

-- n * 0 == 0 一次擋掉 NaN 與 ±Inf（有限數乘 0 必為 0，這兩者乘 0 都是 NaN），
-- 不用 math.huge（Kahlua 未保證提供；shared/MDAD.lua 的 isFiniteInt 同一理由）
local function isFinitePos(n)
    if type(n) ~= "number" then return false end
    if n * 0 ~= 0 then return false end
    return n > 0
end

-- currentFootprintHit 的 fail-closed 出口。九個回傳值只在這裡寫一次：把字面值
-- 複製到九個檢查點時，任何一處漏一個 0 就是把「資料破損」靜靜回成「淨空」，
-- 而這個函式正是安全 OR-gate，回錯方向不會有第二道關卡攔得住。
local function footprintFailClosed()
    return true, 0, 0, 0, 0, 0, 0, 0, false
end

-- Prepared hot-loop helper: caller supplies normalized F and the already
-- transformed COM centre. No type checks, normalization, COM work or sqrt.
function MDADCorridor.orientedDistanceSqUnchecked(cx, cy, fx, fy, halfW, halfL,
        pointX, pointY)
    local dx, dy = pointX - cx, pointY - cy
    local u = dx * fx + dy * fy
    local v = -dx * fy + dy * fx
    if u < 0 then u = -u end
    if v < 0 then v = -v end
    u, v = u - halfL, v - halfW
    if u < 0 then u = 0 end
    if v < 0 then v = 0 end
    return u * u + v * v
end

-- 目前車身的 oriented rectangle 對 Sensor 點 disk。位置一律用世界座標
-- hardX／hardY，整組缺失或有洞直接 fail-closed。此函式是 plan() 之外的安全
-- OR-gate，不能拿感知快照覆寫 planner baseline。
-- pad（選填）：安全圈；nil＝FOOTPRINT_PAD。物理檔承諾（車身 −0.1 掃過的貼縫）執行中由
-- 呼叫端傳承諾同源的負 pad——否則「規劃說 10cm 名義重疊沒事、contact 說要 15cm 淨空」
-- 兩套標準打架，貼縫永遠在半路被 contact 煞停（2026-09-04 s063/s064 只差一點點）。
-- 第 10 回傳（0928a；1004e 改前方帶）：車頭前方、橫向落在車身往前延伸 ±FRONT_STRIP_PAD 帶內的點中最近者的淨距，
-- 沒有這種點＝nil；Driver 起步近物限速用。
-- hardB（選填，0929j）：逐點的整格方塊半邊長（0／缺＝圓）。方塊以它在車身座標的外框算（軸對齊時與
-- 引擎方塊完全一致，斜向時略保守），r 不用。pad ≥0 照圓的語意在外框外再扣；負 pad 改成把外框縮 |pad|
-- （夾 ≥0），同圓的 r+pad≥0：不讓車身內的點判成淨空。
function MDADCorridor.currentFootprintHit(hardS, hardL, hardX, hardY, hardR, hardN,
        bodyX, bodyY, vehicleH, halfW, halfL, expectedLane, pad, hardB)
    -- 負 pad 允許到 −r（逐點夾 r+pad ≥ 0）：OBB 內部距離已夾 0，r+pad 一旦為負會讓
    -- 「點在車身裡」判成淨空（fail-open）；夾到 0 仍能抓車身內的點。
    if type(pad) ~= "number" or pad * 0 ~= 0 then pad = FOOTPRINT_PAD end
    if type(hardS) ~= "table" or type(hardL) ~= "table" or type(hardR) ~= "table"
        or type(hardX) ~= "table" or type(hardY) ~= "table"
        or type(hardN) ~= "number" or hardN * 0 ~= 0
        or hardN < 0 or floor(hardN) ~= hardN then
        return footprintFailClosed()
    end

    if type(bodyX) ~= "number" or bodyX * 0 ~= 0
        or type(bodyY) ~= "number" or bodyY * 0 ~= 0
        or type(vehicleH) ~= "number" or vehicleH * 0 ~= 0
        or type(halfW) ~= "number" or halfW * 0 ~= 0 or halfW <= 0
        or type(halfL) ~= "number" or halfL * 0 ~= 0 or halfL <= 0
        or type(expectedLane) ~= "number" or expectedLane * 0 ~= 0 then
        return footprintFailClosed()
    end

    local cv, sv = cos(vehicleH), sin(vehicleH)
    if cv * 0 ~= 0 or sv * 0 ~= 0 then
        return footprintFailClosed()
    end

    local boxK = (cv < 0 and -cv or cv) + (sv < 0 and -sv or sv) -- 軸對齊方塊投影到車身兩軸的外框倍率
    local bestClear, bestPlanned = 0, 0
    local bestI, bestS, bestL, bestX, bestY = 0, 0, 0, 0, 0
    local bestFront, frontX, frontY = nil, nil, nil
    for i = 1, hardN do
        local hs, hl, r = hardS[i], hardL[i], hardR[i]
        if type(hs) ~= "number" or hs * 0 ~= 0
            or type(hl) ~= "number" or hl * 0 ~= 0
            or type(r) ~= "number" or r * 0 ~= 0 or r < 0 then
            return footprintFailClosed()
        end

        local hx, hy = hardX[i], hardY[i]
        if type(hx) ~= "number" or hx * 0 ~= 0
            or type(hy) ~= "number" or hy * 0 ~= 0 then
            return footprintFailClosed()
        end
        local dx, dy = hx - bodyX, hy - bodyY
        local u = dx * cv + dy * sv
        local v = -dx * sv + dy * cv

        local au, av = u, v
        if au < 0 then au = -au end
        if av < 0 then av = -av end
        -- 車尾後方、落在車寬帶內的點（u<0 且 |v|<halfW）對前進不構成 contact：倒車退到
        -- 貼著後車才 settle（2026-09-04 s021 t=44：rear-blocked 命中點 u≈−2），這種點會讓
        -- contact HOLD→倒車又 rear-blocked→HOLD，9 秒後 StopStuck；前進本身就是脫離方向。
        -- 車側後半（|v|≥halfW）的點照算——轉向時車尾外甩會掃到。倒車安全由 rear probe 另管。
        if not (u < 0 and av < halfW) then
            local rp = r + pad
            if rp < 0 then rp = 0 end
            local b = hardB and hardB[i] or 0
            local du, dv, ra
            if type(b) == "number" and b > 0 then
                local ext = b * boxK
                ra = pad
                if pad < 0 then
                    ext, ra = ext + pad, 0
                    if ext < 0 then ext = 0 end
                end
                du, dv = au - halfL - ext, av - halfW - ext
            else
                du, dv, ra = au - halfL, av - halfW, rp
            end
            if du < 0 then du = 0 end
            if dv < 0 then dv = 0 end
            local actual = sqrt(du * du + dv * dv) - ra
            local planned = hl - expectedLane
            if planned < 0 then planned = -planned end
            planned = planned - (halfW + rp)
            if actual * 0 ~= 0 or planned * 0 ~= 0 then
                return footprintFailClosed()
            end

            if bestI == 0 or actual < bestClear then
                bestClear, bestPlanned = actual, planned
                bestI, bestS, bestL, bestX, bestY = i, hs, hl, hx, hy
            end
            if u >= 0 and dv - ra <= FRONT_STRIP_PAD and (bestFront == nil or actual < bestFront) then
                bestFront, frontX, frontY = actual, hx, hy
            end
        end
    end

    if bestI == 0 then return false, 0, 0, 0, 0, 0, 0, 0, false, nil end
    local blocked = bestClear <= 0
    return blocked, bestClear, bestPlanned, bestI, bestS, bestL, bestX, bestY,
        blocked and bestPlanned > 0, bestFront, frontX, frontY
end

-- 候選 lane l 是否與 [sLo, sHi] 內每個硬障礙都保持「該點半徑＋needHalf」的
-- 橫向淨空。hardR＝逐點半徑（nil＝全部 OBS_HALF）：樹幹（r=0）與整格箱型物
-- （r=0.7）的危險帶差 0.7 公尺——統一肥半徑會把路緣樹排判成擋路、車長期
-- 貼對側路緣（2026-08-28 實機）。
-- 刻意「每個候選重掃一次輸入陣列」而不先把障礙收成區間表：建表就是配置，而
-- 繞行規劃是事件驅動（障礙集合變了才呼叫一次），(2*jMax+1) * hardN 次純算術
-- 比較（典型 13 * n，n 是感知 buffer 的筆數上限）比一次 table 配置便宜得多。
local function laneFree(hardS, hardL, hardR, hardN, sLo, sHi, l, needHalf)
    for i = 1, hardN do
        local s = hardS[i]
        if s >= sLo and s <= sHi then
            local d = l - hardL[i]
            if d < 0 then d = -d end
            local r = hardR and hardR[i] or OBS_HALF
            if type(r) ~= "number" or r ~= r or r < 0 then r = OBS_HALF end
            if d < r + needHalf then return false end
        end
    end
    return true
end

-- 擋線判定（單一定義；plan 步驟①②與 Driver 的 blocksLine 共用）：第 i 點擋不擋以 bl 為中心、半寬 needHalf 的行駛線。
-- lineL／lineR（選填）＝Sensor 的 hardLc／hardW：引擎形狀位置的橫向偏移與掃掠模型的橫向半寬（方塊半邊×|cos|+|sin|、
-- 圓半徑），＝sweepLine 以 pad＝needHalf−halfW 掃同一條線時的命中條件 |l−bl| < halfW＋半寬＋pad——「規劃說淨空」
-- 與「世界掃掠說淨空」對同一條線一致（1005；正式服 0.18.2 clip-19：取樣點 l 在快照間 4.38→3.50→4.31，
-- 樹被判成擋線 0.01m、停止錨跳到車前；clip-22／23：端柱取樣 l 4.5、形狀 4.03，以 0.01m 判淨空後撞上）。
-- 該點沒有形狀位置（呼叫端附加的虛擬 ban、舊 fixture）退回取樣點 hardL＋規劃半徑 hardR。縫隙搜尋（laneFree）
-- 刻意留在取樣點：那份 ±0.5 的隱含餘裕蓋住彎中追線落後（0929f 全面改格心的教訓）。
-- ponytail: 掃掠對 r ≥ 0.5 的圓扣 SWEEP_QUANT_COMP（MDADDynamics.sweepRadius），這裡不扣；Sensor 目前沒有這種圓
-- （方塊走 lineR 方塊式），出現時改成讓 lineR 帶同一個扣除。
function MDADCorridor.blocksLine(hardL, hardR, lineL, lineR, i, bl, needHalf)
    local l, r = lineL and lineL[i], nil
    if type(l) == "number" and l * 0 == 0 then
        r = lineR and lineR[i]
    else
        l = hardL[i]
    end
    if r == nil then r = hardR and hardR[i] or OBS_HALF end
    if type(r) ~= "number" or r ~= r or r < 0 then r = OBS_HALF end
    l = l - bl
    if l < 0 then l = -l end
    return l < r + needHalf
end

-- 規劃入口。零配置：只讀入來的兩條陣列，只回純量。
-- preferL（選填）＝縫隙掃描的中心，「距 preferL 最近的可行 lane」優先（而不是
-- 「距中線最近」）。呼叫端的兩種用法：
--   繞行中傳上輪側偏——感知層的 l 記錄有 ±0.5 的量化跳動，同一顆障礙在連續
--   掃描輪之間可能換記錄側、讓可行縫隙整個翻面——沿用上輪側別就不左右震盪；
--   首次繞行傳當前 laneBias（靠右偏移）——「離現在實際行駛線橫移最小的縫」
--   才是最優縫；以中心線為基準會在障礙居中時左右對稱、tie-break 固定選左，
--   車得先橫跨整個 bias 才進縫（2026-08-28 實機：靠右行駛卻每次往左繞）。
-- 隱含前提：候選以 l＝0（nav 線）對稱、半幅 corridorHalf−needHalf，沒掃過的地方在這裡等於淨空。Sensor 一般帶
-- 以行駛線為心（bandBias）、帶心偏離 nav 線時遠側有一條沒掃過；Driver 以世界掃掠終審（sweepLine 橫向覆蓋，
-- Drive.lineBandCovers）拒收落在帶外的候選、並讓下一輪換帶心補掃（nav 線或車位↔常駐線中點，Drive.bandNavRequest）。
-- hardR（選填）＝逐點半徑平行陣列：樹幹 0、整格箱型物 OBS_HALF。非 table 或
-- 缺項／壞值＝該點退 OBS_HALF（保守肥半徑），不整批拒收。
-- baseL（選填）＝**行駛基準線**（呼叫端的常駐 laneBias）。擋線與群聚合以它為
-- 中心判定：車實際走「中心線＋bias」，障礙擋不擋「那條線」才是要不要繞的
-- 判準——以中心線判會漏掉「不擋中線但擋行駛線」的路緣樹，車直接蹭上卡死
-- （2026-08-28 實機：lat=1.2 完美跟線、hardN=2 不擋線、speed=0 卡死 ×3）。
-- 縫隙搜尋的**可行域與順序不受 baseL 影響**（全寬掃、以 preferL 排序）。
-- 非有限數＝0（向後相容：舊呼叫以中心線判）。
-- roadLo／roadHi（選填）＝路面帶邊界（相對中心線；Sensor 的地板 sprite 統計）。
-- 縫隙搜尋改**兩遍**：第一遍只接受「車中心落在路面帶內」的候選，一個都沒有
-- 才放開第二遍全域——繞出路面（草地）是最後手段，不是與路面縫平權的選項
-- 壞值／反向邊界視為無帶資訊，直接走單遍全域；不讓壞資料把所有候選排除。
-- 2026-08-28 實機：右樹排曾把縫逼到左外 3.5m，帶內優先修正車繞上草地。
-- refineComfort=false 時停在 first-safe lane；driver 的 world-sweep ban 重試必用此模式。
-- baseAt（第 12 參，選填）＝逐點行駛基準線平行陣列（第 i 點的實際落點 lane）：常駐 laneBias
-- 在弧內側與弧前後 12m 會被路面餘裕收緊（Follower clampLane 沿弧長連續），一個常數 baseL
-- 表達不了「行駛線在這一點到底在哪」——障礙擋不擋線要用它所在 s 的落點判（0907d Codex lane
-- 反例：raw bias 2、弧前 6m 實際 1.0，l=0 的硬物對 2 不擋、對 1.0 擋，舊制 clear 直接撞）。
-- 缺項退 baseL。縫隙搜尋（candidate lane）仍是常數 lane——側偏承諾線本身由掃掠驗。
-- minS（第 13 參，選填）＝規劃群的弧長下界；省略不裁。只篩群錨／群聚合，不改原始點雲。
-- ringFrom（第 14 參，選填）＝上一級寬帶的走廊半寬：只搜 |lane| > ringFrom−needHalf 的外圈（Driver 寬帶第二級，
-- 1004c）。內圈第一級已用同一個點雲判過；不排除的話近處那幾條「走廊淨空、世界掃掠撞」的縫會先把候選額度用完、
-- 輪不到外圈，額度放大又讓一次判堵在樹叢地卡到半秒。非有限正數＝不分圈。
-- lineL／lineR（第 15／16 參，選填）＝擋線判定（步驟①②）用的形狀橫向位置與掃掠半寬，見 MDADCorridor.blocksLine；
-- 省略＝照舊以 hardL／hardR 判。縫隙搜尋（步驟③）不受影響。
function MDADCorridor.plan(hardS, hardL, hardN, needHalf, corridorHalf, preferL, hardR, baseL,
        roadLo, roadHi, refineComfort, baseAt, minS, ringFrom, lineL, lineR)
    if minS ~= nil and (type(minS) ~= "number" or minS * 0 ~= 0) then
        return "blocked", 0, 0, 0, 0, 0
    end
    if type(hardR) ~= "table" then hardR = nil end
    if type(baseAt) ~= "table" then baseAt = nil end
    if type(baseL) ~= "number" or baseL * 0 ~= 0 then baseL = 0 end
    if not isFinitePos(needHalf) then needHalf = NEED_HALF_DEFAULT end
    if not isFinitePos(corridorHalf) then corridorHalf = CORRIDOR_HALF_DEFAULT end
    if type(preferL) ~= "number" or preferL * 0 ~= 0 then preferL = 0 end

    -- 筆數防呆：任何一項不對就整批回 blocked（fail-safe）。這裡曾經 fail-open
    -- 回 clear——「資料壞掉＝當作沒障礙」會讓已知存在的硬障礙被靜默降級成淨空，
    -- 呼叫端（driver）拿到 clear 會解除煞停直接開過去；壞資料該讓車停下來等
    -- 下一輪好資料，而不是賭它是空的（M4 review）。
    local n = 0
    local valid = false
    if type(hardS) == "table" and type(hardL) == "table"
        and type(hardN) == "number" and hardN * 0 == 0
        and hardN >= 0 and floor(hardN) == hardN then
        n = hardN
        valid = true
        for i = 1, n do
            local s, l = hardS[i], hardL[i]
            if type(s) ~= "number" or s * 0 ~= 0
                or type(l) ~= "number" or l * 0 ~= 0 then
                valid = false
                break
            end
        end
    end
    if not valid then return "blocked", 0, 0, 0, 0, 0 end
    if n == 0 then return "clear", 0, 0, 0, 0, 0 end

    -- 逐點把「該點半徑＋車半寬」膨脹進障礙：之後所有判定都是「點可行性」。
    -- 統一肥半徑（OBS_HALF）曾把路緣樹排判成擋路（樹幹實際 ~0.3 格）。
    if type(lineL) ~= "table" then lineL = nil end
    if type(lineR) ~= "table" then lineR = nil end

    -- ① 擋行駛線篩選 ＋ 取錨（擋線障礙中 s 最小者）：以 baseL（行駛基準線）
    -- 為中心——障礙擋不擋「車實際要走的那條線」才是要不要繞的判準
    local sObs0 = nil
    for i = 1, n do
        local bl = baseAt and baseAt[i] or baseL
        if type(bl) ~= "number" or bl * 0 ~= 0 then bl = baseL end
        if (minS == nil or hardS[i] >= minS)
                and MDADCorridor.blocksLine(hardL, hardR, lineL, lineR, i, bl, needHalf) then
            local s = hardS[i]
            if sObs0 == nil or s < sObs0 then sObs0 = s end
        end
    end
    if sObs0 == nil then return "clear", 0, 0, 0, 0, 0 end

    -- ② 最近障礙群：多輪線性掃描擴張 [sObs0, sObs1]，不排序
    local sObs1 = sObs0
    local grown = false
    for _ = 1, ROUNDS_MAX do
        grown = false
        -- 邊界即時生效（不在輪首快照）：s 遞增的輸入（感知層的自然輸出）一輪就收
        for i = 1, n do
            local bl = baseAt and baseAt[i] or baseL
            if type(bl) ~= "number" or bl * 0 ~= 0 then bl = baseL end
            if (minS == nil or hardS[i] >= minS)
                    and MDADCorridor.blocksLine(hardL, hardR, lineL, lineR, i, bl, needHalf) then
                local s = hardS[i]
                if s >= sObs0 - GROUP_GAP and s <= sObs1 + GROUP_GAP then
                    if s < sObs0 then
                        sObs0 = s
                        grown = true
                    end
                    if s > sObs1 then
                        sObs1 = s
                        grown = true
                    end
                end
            end
        end
        if not grown then break end
    end
    -- 輪數用盡仍在成長＝群邊界沒收斂（極端亂序輸入），截短的群會漏掉群尾障礙、
    -- 算出擦撞剖面——fail-safe 回 blocked，等下一輪（感知層天然輸出遞增，一輪
    -- 就收斂；這條只防契約允許的最壞排序）
    if grown then return "blocked", sObs0, sObs0, sObs1, sObs1, 0 end

    -- ③ 縫隙搜尋：群的 s 範圍內取全部硬障礙。候選格點錨在 0、以 preferL 為
    -- 中心由近而遠掃。**符號慣例**：l 的數學正向（CCW 法向）在 PZ 世界（Y 向南）
    -- 是行進方向的**右側**。preferL=0 的同距 tie-break 先試**負側**＝實際左側
    -- ——1993 肯塔基右側通行，超車走左。
    local sLo, sHi = sObs0 - OBS_HALF, sObs1 + OBS_HALF
    local limit = corridorHalf - needHalf   -- lane 中心的可用半幅
    local offL = nil
    local foundPass = 0
    -- 路面帶有效性：任一邊壞值或帶寬非正＝無路面資訊，直接單遍全域。
    local roadOK = type(roadLo) == "number" and roadLo * 0 == 0
        and type(roadHi) == "number" and roadHi * 0 == 0 and roadLo < roadHi
    -- 外圈（ringFrom，見檔頭）：|j| ≤ jIn 的格點是內圈，不當候選；jIn＝−1＝不分圈
    local jIn = -1
    if isFinitePos(ringFrom) and ringFrom > needHalf then jIn = floor((ringFrom - needHalf) / STEP + 1e-9) end
    if limit >= 0 then
        local jMax = floor(limit / STEP)
        -- 取離 preferL 最近的格點；恰在兩格中點時取較小 l（實際左側）。
        -- 候選集不變，只有掃描順序改變。
        local scaled = preferL / STEP
        local pj = floor(scaled)
        if scaled - pj > 0.5 then pj = pj + 1 end
        if pj > jMax then pj = jMax end
        if pj < -jMax then pj = -jMax end
        -- preferL 若落在 pj 格點右側，同半徑先試右候選；落在左側或正好重合，
        -- 先試左候選。非 STEP 倍數按真實距離選最近縫，完全等距才偏左。
        local firstSign = -1
        if preferL > pj * STEP then firstSign = 1 end
        -- 兩遍掃描：pass 1 只收路面帶內的候選（無路面資訊直接從 pass 2 開始）；
        -- pass 1 落空才放開全域。帶內候選在 pass 2 會重驗一次 laneFree——事件
        -- 驅動的重複算術比記錄狀態便宜（零配置契約）。
        for pass = (roadOK and 1 or 2), 2 do
            for r = 0, 2 * jMax do
                local j = pj + firstSign * r
                if j >= -jMax and j <= jMax and (j > jIn or j < -jIn) then
                    local cand = j * STEP
                    if (pass == 2 or (cand >= roadLo and cand <= roadHi))
                        and laneFree(hardS, hardL, hardR, n, sLo, sHi, cand, needHalf) then
                        offL = cand
                        foundPass = pass
                        break
                    end
                end
                if r > 0 then
                    j = pj - firstSign * r
                    if j >= -jMax and j <= jMax and (j > jIn or j < -jIn) then
                        local cand = j * STEP
                        if (pass == 2 or (cand >= roadLo and cand <= roadHi))
                            and laneFree(hardS, hardL, hardR, n, sLo, sHi, cand, needHalf) then
                            offL = cand
                            foundPass = pass
                            break
                        end
                    end
                end
            end
            if offL ~= nil then break end
        end
    end
    -- first-feasible 只多出 0.10..0.35m 的格點殘差，若直接拿它映射速度，所有
    -- 正常繞行都只剩 12..16 km/h。保留最近 safe lane 的側別，最多外推 3 格
    -- （0.75m）找第一條 comfort lane；相等於 preferL 時固定往正側，找不到回原 lane。
    if offL ~= nil and refineComfort ~= false then
        local dir = offL < preferL and -1 or 1
        local safeL = offL
        for k = 1, 3 do
            local cand = safeL + dir * k * STEP
            if cand < -limit or cand > limit then break end
            if cand <= jIn * STEP + 1e-9 and cand >= -jIn * STEP - 1e-9 then break end
            if foundPass == 1 and (cand < roadLo or cand > roadHi) then break end
            if laneFree(hardS, hardL, hardR, n, sLo, sHi, cand,
                    needHalf + COMFORT_EXTRA) then
                offL = cand
                break
            end
        end
    end
    if offL == nil then
        -- 沒有縫隙：把群的 s 範圍回給呼叫端算煞停距離（保守 fallback）
        return "blocked", sObs0, sObs0, sObs1, sObs1, 0
    end

    -- ④ 側偏剖面的四個斷點。夾限順序保證 a < b <= c < d 恆成立（MIN_SEG > 0）：
    -- 障礙就在眼前（sObs0 < ENTRY）時進入段被壓到 MIN_SEG，b 甚至可能落在 sObs0
    -- 之後——那代表「來不及完全側移」，呼叫端該同時降速；規劃器不假裝辦得到。
    local a = sObs0 - ENTRY
    if a < 0 then a = 0 end
    local b = sObs0 - GAP
    if b < a + MIN_SEG then b = a + MIN_SEG end
    local c = sObs1 + GAP
    if c < b then c = b end
    local d = sObs1 + EXIT
    if d < c + MIN_SEG then d = c + MIN_SEG end
    return "dodge", a, b, c, d, offL
end

-- ---------------------------------------------------------------------------
-- 轉角改線格網（1017j，design-raven 方案二；Driver Drive.cornerCutPlan 的候選篩選）
-- ---------------------------------------------------------------------------
-- MDADCorridor.cornerCut(hx, hy, hr, hn, kx, ky, ix, iy, ox, oy, inner, needHalf, limIn, limOut, step,
--         armIn, armOut, zoneR, maxPairs, maxOut, sc, outer)
--     hx/hy/hr ＝ 硬點世界座標與規劃半徑（Sensor hardX／hardY／hardR，唯讀）；hn 有效筆數。
--     K＝(kx,ky) 路線轉角頂點；(ix,iy)／(ox,oy)＝入彎臂／出彎臂單位方向。inner＝內側號（右轉 +1、左轉 −1，
--       l 正號＝行進方向右側，同 plan）。
--     格網 l_in × l_out：只取內側（l·inner ≥ 0），outer 真＝只取外側（l·inner ≤ 0，1225a；內側無解才由 Driver 問），兩側不混搭；
--       步長 step，上限 limIn／limOut（帶半寬 − needHalf）；(0,0)＝原線不算。
--       每一對：T＝兩條偏移線（入臂平移 l_in、出臂平移 l_out）的交點；入臂窗 [T−armIn, T+needHalf]、出臂窗 [T−needHalf, T+armOut]
--       （越過 T 一個 needHalf：車身轉過 T 時前後角會擺到兩臂延長線外側）內
--       每個硬點都要離偏移線 ≥ 半徑＋needHalf（同 laneFree 的判法，位置用世界座標投影到兩臂的局部座標）。
--       淨空寬 w＝窗內「內側」硬點到偏移線的最近距離扣半徑（圓角只往內切；沒有點＝BIG）。
--     只看 K 周圍 zoneR 內的點：先逐點投影一次到兩臂（hn 次），區內的點壓緊寫進 sc.u1／v1／u2／v2／rr（容量 ≥ hn），每一對只走
--     這些點（區外的點本來就落不進兩臂窗；1114m 前每一對走全部 hn 點，實機 hn 500、400 對＝cut commit ms 40–55）。
--     格網依 i+j 由小到大走，試滿 maxPairs 對就截斷。
--     依成本（|l_in|＋|l_out|＋|T−K|）由小到大保留前 maxOut 條，寫進 sc.lin／lout／cost／win／wout（呼叫端預配）。
--     回 found, tried, truncated。只篩候選、不否決：能不能過由 Driver 的世界掃掠決定。
--     **零 table 配置**；任一輸入壞掉＝0 條（fail-closed）。
local CUT_BIG = 1e9
MDADCorridor.CUT_BIG = CUT_BIG
local function isNum(v) return type(v) == "number" and v * 0 == 0 end
function MDADCorridor.cornerCut(hx, hy, hr, hn, kx, ky, ix, iy, ox, oy, inner, needHalf,
        limIn, limOut, step, armIn, armOut, zoneR, maxPairs, maxOut, sc, outer)
    if type(hx) ~= "table" or type(hy) ~= "table" or type(sc) ~= "table" or type(sc.rr) ~= "table"
            or not isNum(hn) or hn < 0 or floor(hn) ~= hn
            or not isFinitePos(step) or not isFinitePos(zoneR) or not isFinitePos(needHalf)
            or not isNum(maxPairs) or maxPairs < 1 or not isNum(maxOut) or maxOut < 1
            or (inner ~= 1 and inner ~= -1)
            or not (isNum(kx) and isNum(ky) and isNum(ix) and isNum(iy) and isNum(ox) and isNum(oy)
                and isNum(limIn) and isNum(limOut) and isNum(armIn) and isNum(armOut)) then
        return 0, 0, false
    end
    local u1, v1, u2, v2, rr = sc.u1, sc.v1, sc.u2, sc.v2, sc.rr
    local oLin, oLout, oCost, oWin, oWout = sc.lin, sc.lout, sc.cost, sc.win, sc.wout
    -- 兩臂夾角：sn＝cross(入, 出)（左轉 <0）、cs＝內積；|sn| 太小＝不是轉角
    local sn, cs = ix * oy - iy * ox, ix * ox + iy * oy
    if (sn < 0 and -sn or sn) < 0.2 then return 0, 0, false end
    local z2 = zoneR * zoneR
    local zn = 0
    for p = 1, hn do
        local x, y = hx[p], hy[p]
        if type(x) ~= "number" or x * 0 ~= 0 or type(y) ~= "number" or y * 0 ~= 0 then return 0, 0, false end
        local dx, dy = x - kx, y - ky
        if dx * dx + dy * dy <= z2 then
            -- 局部座標：u 沿臂、v＝右法向 (−dy, dx)
            zn = zn + 1
            u1[zn], v1[zn] = dx * ix + dy * iy, -dx * iy + dy * ix
            u2[zn], v2[zn] = dx * ox + dy * oy, -dx * oy + dy * ox
            local r = hr and hr[p] or OBS_HALF
            if type(r) ~= "number" or r ~= r or r < 0 then r = OBS_HALF end
            rr[zn] = r
        end
    end
    local iMax = floor(limIn / step + 1e-9)
    local jMax = floor(limOut / step + 1e-9)
    if iMax < 0 then iMax = 0 end
    if jMax < 0 then jMax = 0 end
    local dir = outer and -inner or inner
    local found, tried, truncated = 0, 0, false
    local pb = 0 -- 上一對被哪個點擋住：相鄰的對多半是同一個點擋，先看它（結果不變；全滅的格網省下大半）
    for k = 1, iMax + jMax do
        local i0, i1 = k - jMax, k
        if i0 < 0 then i0 = 0 end
        if i1 > iMax then i1 = iMax end
        for i = i0, i1 do
            if tried >= maxPairs then
                truncated = true
                break
            end
            tried = tried + 1
            local lin, lout = dir * i * step, dir * (k - i) * step
            -- T＝K＋lin·n_in＋t·d_in，t 使 T 落在出臂偏移線上；ut／upt＝T 在入臂／出臂的 u
            local ut = (lout - lin * cs) / -sn
            local upt = lin * sn + ut * cs
            local inLo, inHi, outLo, outHi = ut - armIn, ut + needHalf, upt - needHalf, upt + armOut
            local cost = (lin < 0 and -lin or lin) + (lout < 0 and -lout or lout) + sqrt(ut * ut + lin * lin)
            -- 池滿又不比最後一名便宜＝排不進去，不必逐點驗
            local win, wout, ok = CUT_BIG, CUT_BIG, found < maxOut or cost < oCost[maxOut]
            for q = pb > 0 and 0 or 1, ok and zn or -1 do
                local p = q == 0 and pb or q
                local r = rr[p]
                local u = u1[p]
                if u >= inLo and u <= inHi then
                    local d = v1[p] - lin
                    local ad = d < 0 and -d or d
                    if ad < r + needHalf then
                        ok, pb = false, p
                        break
                    end
                    if d * inner > 0 and ad - r < win then win = ad - r end
                end
                u = u2[p]
                if u >= outLo and u <= outHi then
                    local d = v2[p] - lout
                    local ad = d < 0 and -d or d
                    if ad < r + needHalf then
                        ok, pb = false, p
                        break
                    end
                    if d * inner > 0 and ad - r < wout then wout = ad - r end
                end
            end
            if ok then
                -- 插入排序（保留前 maxOut 條）
                local at = found + 1
                while at > 1 and oCost[at - 1] > cost do at = at - 1 end
                if at <= maxOut then
                    local last = found < maxOut and found + 1 or maxOut
                    for q = last, at + 1, -1 do
                        oLin[q], oLout[q], oCost[q], oWin[q], oWout[q] =
                            oLin[q - 1], oLout[q - 1], oCost[q - 1], oWin[q - 1], oWout[q - 1]
                    end
                    oLin[at], oLout[at], oCost[at], oWin[at], oWout[at] = lin, lout, cost, win, wout
                    if found < maxOut then found = found + 1 end
                end
            end
        end
        if truncated then break end
    end
    return found, tried, truncated
end

-- ---------------------------------------------------------------------------
-- 看出口的轉角改線（1227x，卡 #693；Driver Drive.cutSide 的 side="thru"）
-- ---------------------------------------------------------------------------
-- MDADCorridor.cornerThrough(hx, hy, hr, hn, kx, ky, ix, iy, ox, oy, needHalf, limIn, limOut, step, uCar, lCar, run, uNeed,
--         arm, maxOut, sc)
--     和 cornerCut 同一種線（入臂平移 l_in、出臂平移 l_out、在交點 T 轉彎），差在先看出口：出臂那條線要從轉完彎一路淨空到 uNeed
--     （出臂座標，過下一關之後）才算候選；兩臂的左右側不限、可以混搭（德克丹檢查站往南：入臂靠北、出臂靠西）。
--     uCar／lCar＝車在入臂座標的位置、run＝T 前至少要的進場長。每條平移線各看三級寬度（needHalf、＋0.45、＋0.9 m；最寬那級兩側
--     2.1 m，圓角吃得到 rMin），整條都寬的先送（cost 每級減 THRU_WIDE_M）。逐點只掃一次，記「入臂線從車往前第一個擋點」
--     「出臂線 uNeed 之前最後一個擋點」，配對時各比一次大小，不用每一對重走點雲。
--     依 cost（|l_in − lCar|＋|l_out|，扣寬度）由小到大寫前 maxOut 條進 sc.lin／lout／cost；win／wout＝T 前後各 arm 內彎內側的
--     淨空寬（同 cornerCut，圓角半徑用）。回 found, tried。零 table 配置。
local THRU_TIER_M, THRU_TIERS, THRU_WIDE_M = 0.45, 3, 3
function MDADCorridor.cornerThrough(hx, hy, hr, hn, kx, ky, ix, iy, ox, oy, needHalf, limIn, limOut, step,
        uCar, lCar, run, uNeed, arm, maxOut, sc)
    if type(hx) ~= "table" or type(hy) ~= "table" or type(sc) ~= "table" or type(sc.tIn) ~= "table" or type(sc.tOut) ~= "table"
            or not isNum(hn) or hn < 0 or floor(hn) ~= hn or not isFinitePos(step) or not isFinitePos(needHalf)
            or not isNum(maxOut) or maxOut < 1 or not (isNum(kx) and isNum(ky) and isNum(ix) and isNum(iy) and isNum(ox)
                and isNum(oy) and isNum(limIn) and isNum(limOut) and isNum(uCar) and isNum(lCar) and isNum(run) and isNum(uNeed)
                and isNum(arm)) then
        return 0, 0
    end
    local sn, cs = ix * oy - iy * ox, ix * ox + iy * oy
    if (sn < 0 and -sn or sn) < 0.2 then return 0, 0 end
    local tIn, tOut = sc.tIn, sc.tOut
    local iMax, jMax = floor(limIn / step + 1e-9), floor(limOut / step + 1e-9)
    if iMax < 0 then iMax = 0 end
    if jMax < 0 then jMax = 0 end
    for q = 1, (2 * iMax + 1) * THRU_TIERS do tIn[q] = CUT_BIG end
    for q = 1, (2 * jMax + 1) * THRU_TIERS do tOut[q] = -CUT_BIG end
    local wide = needHalf + THRU_TIER_M * (THRU_TIERS - 1)
    for p = 1, hn do
        local dx, dy = hx[p] - kx, hy[p] - ky
        if dx * 0 ~= 0 or dy * 0 ~= 0 then return 0, 0 end
        local r = hr and hr[p] or OBS_HALF
        if type(r) ~= "number" or r ~= r or r < 0 then r = OBS_HALF end
        for k = 1, 2 do
            local ax, ay, lim, tab, m = ix, iy, limIn, tIn, iMax
            if k == 2 then ax, ay, lim, tab, m = ox, oy, limOut, tOut, jMax end
            local u, v = dx * ax + dy * ay, -dx * ay + dy * ax
            if v < lim + r + wide and v > -lim - r - wide and (k == 1 and u > uCar or k == 2 and u <= uNeed) then
                local lo, hi = -floor((r + wide - v) / step), floor((v + r + wide) / step)
                if lo < -m then lo = -m end
                if hi > m then hi = m end
                for i = lo, hi do
                    local d = v - i * step
                    if d < 0 then d = -d end
                    -- 車還在斜切過去的那段（每橫移 1 m 給 2 m）不算這條線的
                    local side = i * step - lCar
                    if side < 0 then side = -side end
                    if k == 2 or u > uCar + 2 * side then
                        for t = 0, THRU_TIERS - 1 do
                            if d < r + needHalf + THRU_TIER_M * t then
                                local q = (i + m) * THRU_TIERS + t + 1
                                if k == 1 then
                                    if u < tab[q] then tab[q] = u end
                                elseif u > tab[q] then
                                    tab[q] = u
                                end
                            end
                        end
                    end
                end
            end
        end
    end
    local oLin, oLout, oCost, oWin, oWout = sc.lin, sc.lout, sc.cost, sc.win, sc.wout
    local found, tried, inner = 0, 0, sn > 0 and 1 or -1
    for i = -iMax, iMax do
        local lin = i * step
        for j = -jMax, jMax do
            local lout = j * step
            tried = tried + 1
            local ut = (lout - lin * cs) / -sn
            local upt = lin * sn + ut * cs
            if ut - uCar >= run and upt < uNeed - needHalf then -- T 已經超過要看的那一段＝出口沒看到
                local tier = -1
                for t = 0, THRU_TIERS - 1 do
                    if ut + needHalf >= tIn[(i + iMax) * THRU_TIERS + t + 1]
                            or upt - needHalf <= tOut[(j + jMax) * THRU_TIERS + t + 1] then break end
                    tier = t
                end
                if tier >= 0 then
                    local side = lin - lCar
                    local cost = (side < 0 and -side or side) + (lout < 0 and -lout or lout) - THRU_WIDE_M * tier
                    local at = found + 1
                    while at > 1 and oCost[at - 1] > cost do at = at - 1 end
                    if at <= maxOut then
                        if found < maxOut then found = found + 1 end
                        for q = found, at + 1, -1 do oLin[q], oLout[q], oCost[q] = oLin[q - 1], oLout[q - 1], oCost[q - 1] end
                        oLin[at], oLout[at], oCost[at] = lin, lout, cost
                    end
                end
            end
        end
    end
    for q = 1, found do
        local lin, lout, win, wout = oLin[q], oLout[q], CUT_BIG, CUT_BIG
        local ut = (lout - lin * cs) / -sn
        local upt = lin * sn + ut * cs
        for p = 1, hn do
            local dx, dy = hx[p] - kx, hy[p] - ky
            local r = hr and hr[p] or OBS_HALF
            if type(r) ~= "number" or r ~= r or r < 0 then r = OBS_HALF end
            local u, d = dx * ix + dy * iy, (-dx * iy + dy * ix - lin) * inner - r
            if d > 0 and d < win and u >= ut - arm and u <= ut + needHalf then win = d end
            u, d = dx * ox + dy * oy, (-dx * oy + dy * ox - lout) * inner - r
            if d > 0 and d < wout and u >= upt - needHalf and u <= upt + arm then wout = d end
        end
        oWin[q], oWout[q] = win, wout
    end
    return found, tried
end

-- ---------------------------------------------------------------------------
-- 殭屍軟縫（2026-09-06；殭屍當「軟縫」處理：只出一個橫向目標，
-- 不動 commit／掃掠體系）
-- ---------------------------------------------------------------------------
-- MDADCorridor.softZombieLane(zomS, zomL, zomN, sFrom, sTo, halfW, base, prev, aLo, aHi, lambda, tmpLo, tmpHi)
--     zomS/zomL ＝ 殭屍 (s,l) 平行陣列（Sensor 完成輪快照，唯讀）；zomN 有效筆數。
--     sFrom..sTo ＝ 看哪一段弧長的殭屍（車身前緣到前視窗）。
--     halfW      ＝ 車半寬；每隻殭屍佔 [l−R, l+R]，R＝halfW＋ZOMBIE_R＋ZOMBIE_MARGIN。
--     base       ＝ 常駐 lane；prev＝上一輪已採納的 lane（時間連續項）。
--     aLo..aHi   ＝ 可行帶（呼叫端＝常駐 lane ±DELTA 與路面餘裕的交集）。**帶寬必須容得下
--                  一個 R 以上的側移**——2026-09-06 實機「完全沒閃」定罪：帶只給 ±1.5、R 1.55，
--                  殭屍正壓在車道上時任何帶內 lane 都在它的區間裡＝永遠 nil。
--     lambda     ＝ 連續項權重：cost(u)＝(u−base)²＋lambda·(u−prev)²。
--     回 u（可行帶內離殭屍區間最近的最佳 lane）；窗內無殭屍回 base；可行帶全被
--     殭屍區間蓋住回 nil（＝無縫：呼叫端維持原 lane，殭屍是可撞的，交給減速檔）。
--     零 table 配置：區間以插入排序就地排在呼叫端提供的暫存陣列 tmpLo/tmpHi 裡
--     （呼叫端預配置、容量 ≥ zomN）。不驗硬障礙——採納前由呼叫端以 plan() 驗該 lane。
local ZOMBIE_R = 0.35        -- 殭屍實體半徑（IsoZombie 碰撞圓 ~0.3）
local ZOMBIE_MARGIN = 0.30   -- 殭屍會動＋快照年齡的餘裕
-- 自由段夠寬時，離殭屍區間邊再多留這麼多（2026-09-07 實機：貼著 R 過＝0.3m 淨距，殭屍一撲
-- 就中，玩家看不出有閃）；段不夠寬退回貼 R（窄路的最小閃避不犧牲）。帶邊（aLo/aHi）不留。
local ZOMBIE_PREFER = 0.50
MDADCorridor.ZOMBIE_R = ZOMBIE_R
MDADCorridor.ZOMBIE_MARGIN = ZOMBIE_MARGIN
MDADCorridor.ZOMBIE_PREFER = ZOMBIE_PREFER

-- prefer（選填）＝離殭屍區間邊多留的距離，預設 ZOMBIE_PREFER；逐群換邊要貼緣時傳 0。
function MDADCorridor.softZombieLane(zomS, zomL, zomN, sFrom, sTo, halfW, base, prev,
        aLo, aHi, lambda, tmpLo, tmpHi, ...)
    local prefer = ...
    if type(prefer) ~= "number" or prefer * 0 ~= 0 or prefer < 0 then prefer = ZOMBIE_PREFER end
    if type(zomS) ~= "table" or type(zomL) ~= "table" or type(tmpLo) ~= "table"
            or type(tmpHi) ~= "table" then return nil end
    if type(zomN) ~= "number" or zomN * 0 ~= 0 or zomN < 0 then return nil end
    if type(base) ~= "number" or base * 0 ~= 0 then base = 0 end
    if type(prev) ~= "number" or prev * 0 ~= 0 then prev = base end
    if type(aLo) ~= "number" or aLo * 0 ~= 0 or type(aHi) ~= "number" or aHi * 0 ~= 0
            or aLo > aHi then return base end
    if type(lambda) ~= "number" or lambda * 0 ~= 0 or lambda < 0 then lambda = 0 end
    if not isFinitePos(halfW) then halfW = 0.9 end
    local R = halfW + ZOMBIE_R + ZOMBIE_MARGIN
    -- ① 收窗內殭屍區間（插入排序，n ≤ 64）
    local n = 0
    for i = 1, zomN do
        local s, l = zomS[i], zomL[i]
        if type(s) ~= "number" or s * 0 ~= 0 or type(l) ~= "number" or l * 0 ~= 0 then
            return nil -- 快照有洞：整批不信
        end
        if s >= sFrom and s <= sTo then
            local lo, hi = l - R, l + R
            local k = n
            while k >= 1 and tmpLo[k] > lo do
                tmpLo[k + 1], tmpHi[k + 1] = tmpLo[k], tmpHi[k]
                k = k - 1
            end
            tmpLo[k + 1], tmpHi[k + 1] = lo, hi
            n = n + 1
        end
    end
    if n == 0 then return base end
    -- ② 可行帶 [aLo, aHi] 扣掉區間聯集，逐段取 cost 最小點：無約束極小值
    --    u0＝(base＋lambda·prev)/(1＋lambda) 投影到每個自由段
    local u0 = (base + lambda * prev) / (1 + lambda)
    local bestU, bestCost = nil, 0
    local cursor = aLo
    local i = 1
    while true do
        -- 下一個區間起點之前的自由段 [cursor, gapEnd]
        local gapEnd = aHi
        local lo, hi
        if i <= n then
            lo, hi = tmpLo[i], tmpHi[i]
            if lo < gapEnd then gapEnd = lo end
        end
        if gapEnd >= cursor then
            -- 段的哪一邊是殭屍區間邊（不是帶邊）就多留 PREFER；留不下退回整段（貼 R）
            local plo, phi = cursor, gapEnd
            if cursor > aLo then plo = plo + prefer end
            if gapEnd < aHi then phi = phi - prefer end
            if plo > phi then plo, phi = cursor, gapEnd end
            local u = u0
            if u < plo then u = plo elseif u > phi then u = phi end
            local du, dp = u - base, u - prev
            local cost = du * du + lambda * dp * dp
            -- 同 cost 取右側（靠右行駛慣例：正號＝右）
            if bestU == nil or cost < bestCost - 1e-9
                    or (cost <= bestCost + 1e-9 and u > bestU) then
                bestU, bestCost = u, cost
            end
        end
        if i > n then break end
        if hi > cursor then cursor = hi end
        i = i + 1
        if cursor > aHi then break end
    end
    return bestU
end
