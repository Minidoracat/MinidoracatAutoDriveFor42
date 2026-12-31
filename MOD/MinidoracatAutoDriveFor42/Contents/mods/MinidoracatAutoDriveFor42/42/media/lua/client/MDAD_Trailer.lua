-- MDAD_Trailer.lua — 拖掛車支援（2026-09-24；Workshop 回報 W900＋貨櫃在急彎翻車，E2E semi-hairpin-mp 重現）。
-- 三件事：
--   1. attach：讀牽引車正在拖的掛車（BaseVehicle.getVehicleTowing:9857），量掛點→掛車軸距 L2、掛車長寬、質量。
--   2. shape：建路線時對每個轉角跑掛車運動學（掛點走車頭路線，掛車軸無側滑 tractrix 跟隨），
--      找出「車頭先往外靠 a、以半徑 R 轉」讓車頭留在路面、掛車出路面 ≤ INTRUSION_MAX、折角 ≤ HITCH_MAX
--      的最小外靠走法，把該轉角換成這條車頭路線（大貨車司機的外拉大彎）。找不到＝blocked（行駛中接近就停下交還）。
--   3. 行駛防線與倒車：每 100ms 讀折角／掛車傾斜（原版傾斜 >~37° 自動斷開：BaseVehicle.checkTrailerVerticalAlignment:10186）。
-- 路寬來自路線 segWidth（主 MOD 讀 streets.xml），不含路口圓弧加寬與路邊物件——後者仍靠感測。
MDADTrailer = MDADTrailer or {}
local T = MDADTrailer

T.KEY_UNSUPPORTED = "UI_MinidoracatAutoDrive_TrailerUnsupported"
T.KEY_FRONT = "UI_MinidoracatAutoDrive_TrailerFront" -- 掛在牽引車車頭前方（推著走），自駕只能拖在車尾
T.KEY_CORNER = "UI_MinidoracatAutoDrive_TrailerCorner"
T.KEY_ROTATE = "UI_MinidoracatAutoDrive_TrailerRotate"
T.KEY_LOST = "UI_MinidoracatAutoDrive_TrailerLost"
T.KEY_TURN = "UI_MinidoracatAutoDrive_TrailerTurn" -- 需要調頭時改走不用調頭的繞行（Driver.towTurnaround）

T.LAT_SCALE = 0.525        -- 拖車時彎道側向加速度預算乘數（牽引車單體預算對掛車太快：E2E 23 km/h 進 143° 斷開）；
                           -- 0928m 單車天花板 7→8，這裡 0.6→0.525 讓拖車實際預算維持 4.2
-- 小於此折角不改寫。20°＝MDADDynamics.FILLET_MIN_RAD：改寫後的路線點數遠超 Follower 圓角的 source 容量
-- （FILLET_SOURCE_MAX，1009 前 128、現 256），容量外 ≥20° 的頂點全標 fallback＝12 km/h 爬行（GitHub #6 拖車 20–25° 小彎）；
-- 這些折角改由本檔排圓弧。規劃不出來的 <BLOCK_MIN_RAD 折角照舊保留頂點、不列不可過（舊制本來就照開）。
T.TURN_MIN_RAD = 20 * math.pi / 180
T.BLOCK_MIN_RAD = 25 * math.pi / 180
T.INTRUSION_MAX = 1.0      -- 掛車內輪壓出路面的容許量（轉角外的草地；桿／號誌由感測另管）
T.HITCH_MAX = 60 * math.pi / 180      -- 規劃期車頭—掛車最大折角
T.STEP = 0.5               -- 運動學步長（公尺）
T.RAMP_MIN, T.RAMP_MAX = 8, 16        -- 外靠過渡段長
T.R_MIN, T.R_MAX = 4, 60             -- 外拉圓弧半徑掃描範圍（planCorner 取不比最小可行半徑更切內的最大；60＝拖車預算 ~4 m/s² 下約 55 km/h）
T.SEG_SHARE = 0.45 -- 圓弧切點距占臂長上限（同 MDADDynamics.FILLET_SEGMENT_SHARE：相鄰兩角合計 ≤90%）
T.ENTRY_SHARE = 0.9 -- 後彎基準解若本來就要外靠，漸入最早能回到共用臂的這個比例
T.CUT_TOL = 0.05  -- 大半徑候選的掛車出路量只准比最小可行半徑多這麼多（m，數值容差；見 planCorner）
T.LONG_M = 10 -- 牽引車車心至掛車尾；轉彎留邊、原線判定、實體坡道共用
T.INNER_ROOM = 0.8 -- 給長掛車實際內切留邊；只用於偏好選線，不影響能不能過
T.OUTWARD_M = 2 -- 轉角追加外移上限；掛車硬點記憶也要涵蓋這段距離
T.EXIT_HOLD = 8                       -- 轉出外偏保持段長（掛車軸跟進窄路）
T.GUARD_MS = 100
T.HITCH_SLOW = 45 * math.pi / 180     -- 行駛中折角超過＝降到爬行；也是轉向曲率上限的穩態折角（T.minTurnR）
T.TILT_SLOW = 0.94                    -- 掛車 upVectorDot 低於（≈20°）＝降到爬行
T.CRAWL_KMH = 5
T.CORNER_STOP_M = 18                  -- 不可過轉角：停在距轉角這麼遠
T.REVERSE_GAIN = 2.5                  -- 倒車折角回正增益（steer＝-gain×φ）
T.REVERSE_HITCH_MAX = 30 * math.pi / 180 -- 倒車折角超過＝收手
T.CACHE_MAX = 8
T.ROPE_M = 1.5 -- 兩台都不是 Trailer 腳本＝繩索連結，最長 1.5m（BaseVehicle.addPointConstraint:10069-10070）

local sqrt, abs, atan2, cos, sin, floor = math.sqrt, math.abs, math.atan2, math.cos, math.sin, math.floor

local function finite(n) return type(n) == "number" and n * 0 == 0 end

local function dist(ax, ay, bx, by)
    local dx, dy = ax - bx, ay - by
    return sqrt(dx * dx + dy * dy)
end

local function wrap(a)
    while a > math.pi do a = a - 2 * math.pi end
    while a < -math.pi do a = a + 2 * math.pi end
    return a
end
T.wrap = wrap

-- ---------------------------------------------------------------- 1. attach（冷路徑）
-- 回 nil＝沒在拖；字串＝不能自駕的翻譯鍵（呼叫端拒絕啟動）；table＝掛車幾何。
-- 原版拖法（ISVehicleMenu.lua TowMenu）不只「車尾→被拖車頭」：一般車互拖會先試車尾對車尾（被拖的車倒著走），
-- 也能掛在牽引車車頭。三件事都照實際幾何量，不照掛點名稱：
--   輪位＝輪子 offset＋模型 offset（Bullet 建輪就是這樣加：VehicleScript.java:586-588）。原版車模型 offset z 多為 0，
--     MOD 掛車常不是（Autotsar KBAC −1.25：輪 +1.25 只是抵銷；W900 貨櫃 +1.27）——漏加會把軸量到掛點旁，KBAC 的
--     L2 量成 0.81＜1 而拒絕啟動。
--   掛車尾＝離掛點較遠的那端：倒著拖時是被拖車的車頭（舊制取車尾＝貼著掛點，車對車尾互拖一律拒絕）。
--   掛點在牽引車車頭前方＝推著走：自駕只會往前開，那台車又被感測當成自己的掛車而看不見，一律拒絕。
-- 繩索拖車（兩台都不是 Trailer）起步時繩子可能是鬆的，開起來會拉直到 ROPE_M：沿軸向補上還沒拉直的長度。
function T.attach(vehicle)
    local ok, trailer = pcall(function() return vehicle:getVehicleTowing() end)
    if not ok or trailer == nil then return nil end
    local ok2, geo = pcall(function()
        local h = vehicle:getTowingWorldPos(vehicle:getTowAttachmentSelf(), Vector3f.new())
        local sc = trailer:getScript()
        local ext = sc:getExtents()
        local com = sc:getCenterOfMassOffset()
        local mo = sc:getModelOffset()
        local n = sc:getWheelCount()
        local zSum = 0
        for i = 0, n - 1 do zSum = zSum + sc:getWheel(i):getOffset():z() end
        local axleZ = zSum / math.max(n, 1) + (mo and mo:z() or 0)
        local axle = trailer:getWorldPos(com:x(), 0, axleZ, Vector3f.new())
        local front = trailer:getWorldPos(com:x(), 0, com:z() + ext:z() * 0.5, Vector3f.new())
        local rear = trailer:getWorldPos(com:x(), 0, com:z() - ext:z() * 0.5, Vector3f.new())
        local slack, rope = 0, false
        if not string.find(vehicle:getScriptName(), "Trailer", 1, true)
                and not string.find(trailer:getScriptName(), "Trailer", 1, true) then
            rope = true
            local hb = trailer:getTowingWorldPos(trailer:getTowAttachmentSelf(), Vector3f.new())
            slack = T.ROPE_M - dist(h:x(), h:y(), hb:x(), hb:y())
            if slack < 0 then slack = 0 end
        end
        local toRear = dist(h:x(), h:y(), rear:x(), rear:y())
        local toFront = dist(h:x(), h:y(), front:x(), front:y())
        -- 候選線掛車掃掠用（0929p，Driver sweepLine）：掛點在牽引車座標（車位＋前向／右向）裡的位置、
        -- 掛車車身中心在掛車軸座標裡的位置。掛車軸向＝量到的「軸→掛點」單位向量 v0，不是掛車 forward：
        -- 被倒著拖的車 forward 朝後（0929p 審查），拿 forward 當軸向會把軸放到掛點前面、軌跡變成推車。
        -- axisSign＝v0 與掛車 forward 同向（1）或反向（−1），sweep 起算時用實車 forward×axisSign 當軸向。
        -- 右向同 Driver 的 COM 慣例 (fy, −fx)。
        local vf = vehicle:getForwardVector(Vector3f.new())
        local vfx, vfy = vf:x(), vf:z()
        local vl = sqrt(vfx * vfx + vfy * vfy)
        local tf = trailer:getForwardVector(Vector3f.new())
        local tfx, tfy = tf:x(), tf:z()
        local center = trailer:getWorldPos(com:x(), 0, com:z(), Vector3f.new())
        local dx, dy = h:x() - vehicle:getX(), h:y() - vehicle:getY()
        local cx, cy = center:x() - h:x(), center:y() - h:y()
        local ux, uy = h:x() - axle:x(), h:y() - axle:y()
        local ul = sqrt(ux * ux + uy * uy)
        local hitchZ, hitchX, boxBack, boxSide, axisSign
        if vl > 1e-6 then
            vfx, vfy = vfx / vl, vfy / vl
            hitchZ, hitchX = dx * vfx + dy * vfy, dx * vfy - dy * vfx
        end
        if ul > 1e-6 then
            ux, uy = ux / ul, uy / ul
            boxBack, boxSide = -(cx * ux + cy * uy) + slack, cx * uy - cy * ux
            axisSign = (ux * tfx + uy * tfy) >= 0 and 1 or -1
        end
        -- 繩索（1017e）：牽引車車尾到被拖車近端（離掛點近的那端）沿牽引車前向的車身間距；ropeHdMin 由它推（見下方）。
        -- 自己 pcall：量不到只少倒車上限，不拒絕啟動。
        local ropeGap = nil
        if rope and vl > 1e-6 then
            pcall(function()
                local vs = vehicle:getScript()
                local vext, vcom = vs:getExtents(), vs:getCenterOfMassOffset()
                local tr = vehicle:getWorldPos(vcom:x(), 0, vcom:z() - vext:z() * 0.5, Vector3f.new())
                local near = toFront < toRear and front or rear
                ropeGap = (tr:x() - near:x()) * vfx + (tr:y() - near:y()) * vfy
            end)
        end
        return {
            trailer = trailer,
            L2 = ul + slack,
            -- 掛點到掛車尾（拖行方向的尾端＝離掛點遠的那端；倒著拖時是被拖車的車頭）
            hitchToRear = (toRear > toFront and toRear or toFront) + slack,
            halfW = ext:x() * 0.5,
            halfL = ext:z() * 0.5,
            comX = com:x(), comZ = com:z(),
            mass = trailer:getMass(),
            wheels = n,
            hitchZ = hitchZ, hitchX = hitchX, boxBack = boxBack, boxSide = boxSide, axisSign = axisSign,
            rope = rope or nil, ropeGap = ropeGap,
        }
    end)
    local why = nil
    if not ok2 or type(geo) ~= "table" then
        why = T.KEY_UNSUPPORTED
    elseif finite(geo.hitchZ) and geo.hitchZ > 0 then
        why = T.KEY_FRONT
    elseif not (finite(geo.L2) and geo.L2 >= 1 and geo.L2 <= 25
            and finite(geo.halfW) and geo.halfW > 0.3 and geo.halfW < 3
            and finite(geo.hitchToRear) and geo.hitchToRear >= geo.L2 * 0.5
            and finite(geo.mass) and geo.mass > 0 and geo.wheels > 0) then
        why = T.KEY_UNSUPPORTED
    end
    if why then
        -- 玩家回報「量不到掛車」時 console 唯一的線索：哪兩台、量到什麼
        local g = type(geo) == "table" and geo or {}
        local okN, names = pcall(function()
            return tostring(vehicle:getScriptName()) .. " -> " .. tostring(trailer:getScriptName())
        end)
        print(string.format("[MinidoracatAutoDriveFor42] tow refused (%s): %s L2=%s tail=%s halfW=%s hitchZ=%s wheels=%s",
            why, okN and names or "?", tostring(g.L2), tostring(g.hitchToRear), tostring(g.halfW),
            tostring(g.hitchZ), tostring(g.wheels)))
        return why
    end
    -- 車位到掛車尾（直線時）：繞行保持段要多撐的長度（Driver shapeProfile）。量不到掛點偏移時不延長、
    -- sweepLine 也不驗掛車（退回舊制只驗牽引車），不因此拒絕啟動。
    if finite(geo.hitchZ) and finite(geo.hitchX) and finite(geo.boxBack) and finite(geo.boxSide)
            and (geo.axisSign == 1 or geo.axisSign == -1) then
        geo.trailLen = -geo.hitchZ + geo.hitchToRear
    else
        geo.hitchZ, geo.hitchX, geo.boxBack, geo.boxSide, geo.axisSign = nil, nil, nil, nil, nil
    end
    -- 脫開鑑識用（T.lostState、Driver 的 tow phase=lost）：掛車 id（脫開後用 getVehicleById 查還在不在）與 script 名、
    -- 兩邊掛點名（牽引車自己的／掛車的）。各自 pcall：量不到只少鑑識欄，不拒絕啟動。
    pcall(function() geo.id = trailer:getId() end)
    pcall(function() geo.script = trailer:getScriptName() end)
    pcall(function() geo.hitchSelf = vehicle:getTowAttachmentSelf() end)
    pcall(function() geo.hitchOther = vehicle:getTowAttachmentOther() end)
    -- 繩索拖法倒車上限（1017e，Driver Drive.ropeStop）：兩車身相碰時的兩掛點距 ropeHdMin＝當下掛點距−車身間距（直線時）。
    -- 正式服 P05 三次倒車 thd 2.12→1.26–1.35 m 後不再縮、牽引車再退 1.3–2 m（頂到被拖車）。間距量成 ≤0（extents 框比車模大、
    -- 起步時兩框已重疊）＝量不到相碰距、不設上限：E2E CarNormal 拖 SmallCar 起步掛點距 0.57、框已重疊，base 倒車退到掛點距
    -- 0.09 才停，拿 0.57 當相碰距會一寸都不准倒。
    if geo.rope and finite(geo.ropeGap) and geo.ropeGap > 0 then
        local hd0 = T.hitchDist(vehicle, geo)
        if hd0 then geo.ropeHdMin = hd0 - geo.ropeGap end
    end
    return geo
end

-- 掛點到牽引車車頭（shape 的 tractorFront：simulate 從掛點往前量車頭懸伸）。hitchZ＝掛點在牽引車座標的縱向位置
-- （車位起算，負＝在後），量得到＝halfL−hitchZ；量不到（attach 已清掉偏移）退回整車長（保守）。舊制一律整車長＝
-- 第五輪牽引車高估 1.2–1.4 m（正式服 0.23.0 片段 SemiTruckLite 7.20 vs 5.83：兩個 90° 轉角誤判不可過）。
function T.hitchFront(tow, halfL)
    if finite(tow.hitchZ) then return halfL - tow.hitchZ end
    return halfL * 2
end

-- ---------------------------------------------------------------- 2. 轉角運動學（純函式，離線可測）
local function segDist(px, py, ax, ay, bx, by)
    local dx, dy = bx - ax, by - ay
    local l2 = dx * dx + dy * dy
    local t = 0
    if l2 > 0 then t = ((px - ax) * dx + (py - ay) * dy) / l2 end
    if t < 0 then t = 0 elseif t > 1 then t = 1 end
    local qx, qy = ax + t * dx - px, ay + t * dy - py
    return sqrt(qx * qx + qy * qy)
end

-- 兩段路面（進入段／轉出段，各自中心線＋半寬）聯集的有號距離；負值是路面內的餘裕。
local function outside(c, px, py)
    local d1 = segDist(px, py, c.ax, c.ay, c.nx1, c.ny1) - c.hwIn
    local d2 = segDist(px, py, c.nx0, c.ny0, c.bx, c.by) - c.hwOut
    return d1 < d2 and d1 or d2
end

-- 車頭（掛點）沿路線走一遍：回 ok, 最大折角, 最大出路量（牽引車車頭＋掛車）, 掛車車身最大出路量, 牽引車車頭最大出路量, 掛車彎內側餘裕。
-- 牽引車車身以「掛點前 front、半寬 thw」；掛車以軸 L2、尾 rear、半寬 hw。
local function simulate(c, xs, ys, n, g)
    local hx, hy = xs[1], ys[1]
    local dx, dy = xs[2] - hx, ys[2] - hy
    local dl = sqrt(dx * dx + dy * dy)
    local ax, ay = hx - dx / dl * g.L2, hy - dy / dl * g.L2
    local inner = -c.hwIn - c.hwOut
    local worstHitch, worstOut, worstTrailer, worstNose = 0, 0, 0, 0
    for i = 2, n do
        local px, py = xs[i], ys[i]
        local tx, ty = px - hx, py - hy
        local tl = sqrt(tx * tx + ty * ty)
        if tl > 1e-6 then
            tx, ty = tx / tl, ty / tl
            hx, hy = px, py
            local vx, vy = hx - ax, hy - ay
            local vl = sqrt(vx * vx + vy * vy)
            vx, vy = vx / vl, vy / vl
            ax, ay = hx - vx * g.L2, hy - vy * g.L2
            local hitch = abs(atan2(tx * vy - ty * vx, tx * vx + ty * vy))
            if hitch > worstHitch then worstHitch = hitch end
            -- 牽引車：掛點與車頭兩側
            local nx, ny = -ty, tx
            local fx, fy = hx + tx * g.front, hy + ty * g.front
            -- 後軸（掛點）兩側必須在路面；車頭懸伸（長鼻牽引車 5-7m）轉彎時必然甩過路緣／路口對邊，
            -- 與掛車內輪同樣只容許 INTRUSION_MAX（草地可壓、硬物由感測管）。
            for side = -1, 1, 2 do
                if outside(c, hx + nx * g.thw * side, hy + ny * g.thw * side) > 0 then
                    return false, worstHitch, worstOut, worstTrailer
                end
                local o = outside(c, fx + nx * g.thw * side, fy + ny * g.thw * side)
                if o > worstOut then worstOut = o end
                if o > worstNose then worstNose = o end
            end
            -- 掛車：掛點、軸、尾、中段兩側
            local mx, my = -vy, vx
            local rx, ry = hx - vx * g.rear, hy - vy * g.rear
            for k = 0, 3 do
                local qx, qy
                if k == 0 then qx, qy = hx, hy
                elseif k == 1 then qx, qy = ax, ay
                elseif k == 2 then qx, qy = rx, ry
                else qx, qy = (hx + rx) * 0.5, (hy + ry) * 0.5 end
                for side = -1, 1, 2 do
                    local o = outside(c, qx + mx * g.hw * side, qy + my * g.hw * side)
                    if o > worstOut then worstOut = o end
                    if o > worstTrailer then worstTrailer = o end
                    if side == c.turnSign and o > inner then inner = o end
                end
            end
            if worstOut > T.INTRUSION_MAX then return false, worstHitch, worstOut, worstTrailer end
        end
    end
    return worstHitch <= T.HITCH_MAX, worstHitch, worstOut, worstTrailer, worstNose, -inner
end
T._simulate = simulate

-- 弧段內輪差（1013e，Driver Drive.towArcRuns／落後守門的掛車車身）：牽引車參考點從直線切入半徑 R、轉 dth 的弧、再沿出口切線
-- 走 2·(L2＋|hz|)（掛車起始拖在正後方；掛點在參考點後 |hz|、軸再後 L2），tractrix（同 simulate）每 0.25m 推一步，回掛車軸
-- 偏到這條路徑（入口直線∪弧∪出口直線）彎內側的最大量（≥0；L2 比 |hz| 短的掛車穩態往外甩，只剩出弧時幾公分）。短急彎最深的內切在牽引車
-- 出弧之後；長弧收斂到穩態 R−sqrt(R²+hz²−L2²)（弧推 8·L2 就當穩態）。穩態在 R < sqrt(L2²−hz²) 時把軸拉到弧心，不能直接用
-- （E2E 1013e semi-corner：W900＋貨櫃 L2 8 的 R6 90° 角穩態給 6m，整段推下來 3.4m）。牽引車出弧後掛車還會在弧尾內側多切一點，
-- 所以取整段最深、不是只取弧尾（正式服 Q10 clip-30：Mustang hz −2.31、L2 3.25、R42 轉 26°，穩態 0.06、整段 0.10）。
-- 步長 0.25m 比 0.05m 多內切約 1cm（偏保守）。
-- out（選填）＝逐站表：out[b]＝掛車軸走到路徑站 [b−1, b) 公尺（從弧起點沿路徑量；入口段不記）時的最大內切，回第二值＝格數。
-- 落後守門照硬點所在站查表，不拿整段最深值套到每個點（1013e semi-corner：整段最深 3.4m，彎內 4.5m 那點實際只切到約 2.5m）。
function T.arcOfftrack(R, dth, hz, L2, out)
    if not (R > 0 and dth > 0 and L2 > 0) then return 0, 0 end
    if R * dth > 8 * L2 then dth = 8 * L2 / R end
    if dth > math.pi then dth = math.pi end -- 角度判定（atan2）只到半圈；更長的弧早已穩態
    local len = R * dth
    local ex, ey, tx, ty = R * sin(dth), R - R * cos(dth), cos(dth), sin(dth) -- 弧尾與出口切線（弧心 (0, R)）
    local total = len + 2 * (L2 + abs(hz))
    local n, nb = math.ceil(total / 0.25), math.ceil(total) + 1
    if out then for b = 1, nb do out[b] = 0 end end
    local ax, ay, best = hz - L2, 0, 0 -- 參考點自 (0,0) 朝 +x 切入
    for k = 1, n do
        local d = total * k / n
        local px, py, fx, fy
        if d <= len then
            fx, fy = cos(d / R), sin(d / R)
            px, py = R * fy, R - R * fx
        else
            fx, fy = tx, ty
            px, py = ex + tx * (d - len), ey + ty * (d - len)
        end
        local hx, hy = px + fx * hz, py + fy * hz
        local vx, vy = hx - ax, hy - ay
        local vl = sqrt(vx * vx + vy * vy)
        ax, ay = hx - vx / vl * L2, hy - vy / vl * L2
        -- 軸到路徑三段（入口射線 x≤0／弧／出口射線）最近那段的帶號距離（彎內側正）
        local off, dmin, st = ay, ax <= 0 and abs(ay) or sqrt(ax * ax + ay * ay), ax
        local a, r = atan2(ax, R - ay), sqrt(ax * ax + (ay - R) * (ay - R))
        if a >= 0 and a <= dth and abs(R - r) < dmin then off, dmin, st = R - r, abs(R - r), a * R end
        local qx, qy = ax - ex, ay - ey
        local u, c = qx * tx + qy * ty, qy * tx - qx * ty
        if (u >= 0 and abs(c) or sqrt(qx * qx + qy * qy)) < dmin then off, st = c, len + (u > 0 and u or 0) end
        if off > best then best = off end
        if out and st >= 0 then
            local b = floor(st) + 1
            if b <= nb and off > out[b] then out[b] = off end
        end
    end
    return best, nb
end

-- 繞行候選線上的掛車折角（Driver Drive.towFold）：牽引車參考點（車輛原點）沿候選線 (cx, cy) 與基準線 (bx, by)（同弧長取樣、
-- 不偏移照原 lane）各推一台掛車：掛點＝參考點＋前向×hz＋法向×hx（同 Driver sweepLine），掛車軸無側滑（tractrix，同 simulate）；
-- 起始軸向＝線首航向減實測折角 phi0（T.state 同號）。某點候選 |折角| > max(lim, 同點基準 |折角|＋tol)＝不 ok：超過門檻的部分
-- 必須是候選自己加的。回 ok, 候選線最大 |折角|（rad）, 最壞違規點索引（ok 時 nil）。
local function trail(xs, ys, k, ax, ay, hz, hx, L2, phi0)
    local fx, fy = xs[k + 1] - xs[k], ys[k + 1] - ys[k]
    local fl = sqrt(fx * fx + fy * fy)
    if fl < 1e-6 then return ax, ay, nil end
    fx, fy = fx / fl, fy / fl
    local px, py = xs[k] + fx * hz + fy * hx, ys[k] + fy * hz - fx * hx
    local vx, vy
    if ax == nil then
        local h = atan2(fy, fx) - phi0
        vx, vy = cos(h), sin(h)
    else
        vx, vy = px - ax, py - ay
        local vl = sqrt(vx * vx + vy * vy)
        if vl < 1e-6 then return ax, ay, nil end
        vx, vy = vx / vl, vy / vl
    end
    return px - vx * L2, py - vy * L2, abs(atan2(fx * vy - fy * vx, fx * vx + fy * vy))
end
function T.dodgeFold(cx, cy, bx, by, n, hz, hx, L2, phi0, lim, tol)
    local cax, cay, bax, bay, cphi, bphi
    local worst, badK, badPhi, base = 0, nil, 0, 0
    for k = 1, n - 1 do
        cax, cay, cphi = trail(cx, cy, k, cax, cay, hz, hx, L2, phi0)
        bax, bay, bphi = trail(bx, by, k, bax, bay, hz, hx, L2, phi0)
        if bphi then base = bphi end
        if cphi then
            if cphi > worst then worst = cphi end
            if cphi > lim and cphi > base + tol and cphi > badPhi then badK, badPhi = k, cphi end
        end
    end
    return badK == nil, worst, badK
end

-- 產生候選車頭路線：進入段外靠 a、轉出段外偏 b（兩者正＝往轉彎外側），圓角半徑 R。
-- 轉出後保持 b 一段再 smoothstep 回中線（大貨車司機轉進窄路後先貼外側、掛車進來再回正）。
-- scratch 陣列重用（冷路徑，但一條路線可能試上百組）。
local XS, YS = {}, {}
local function candidate(c, a, b, R, ramp, approach, exitLen, holdM)
    local s = c.turnSign
    local oxIn, oyIn = c.nIn[1] * (-s) * a, c.nIn[2] * (-s) * a
    local oxOut, oyOut = c.nOut[1] * (-s) * b, c.nOut[2] * (-s) * b
    -- 圓心：進入外靠線與轉出外偏線各往彎內偏 R 的交點
    local c1x = c.nx + oxIn + c.nIn[1] * s * R
    local c1y = c.ny + oyIn + c.nIn[2] * s * R
    local c2x = c.nx + oxOut + c.nOut[1] * s * R
    local c2y = c.ny + oyOut + c.nOut[2] * s * R
    local den = c.dIn[1] * c.dOut[2] - c.dIn[2] * c.dOut[1]
    if abs(den) < 1e-6 then return 0 end
    local t = ((c2x - c1x) * c.dOut[2] - (c2y - c1y) * c.dOut[1]) / den
    local cx, cy = c1x + c.dIn[1] * t, c1y + c.dIn[2] * t
    local tax, tay = cx - c.nIn[1] * s * R, cy - c.nIn[2] * s * R     -- 切入點（外靠線上）
    local tbx, tby = cx - c.nOut[1] * s * R, cy - c.nOut[2] * s * R   -- 切出點（轉出外偏線上）
    local sIn = (tax - c.nx) * c.dIn[1] + (tay - c.ny) * c.dIn[2]
    local sOut = (tbx - c.nx) * c.dOut[1] + (tby - c.ny) * c.dOut[2]
    if sIn > c.wOut * 0.5 + 2 or sOut < -c.wIn * 0.5 - 2 then return 0 end
    local n = 0
    local step = T.STEP
    local s0 = sIn - approach
    local rampEnd = s0 + ramp
    local sCur = s0
    while sCur < sIn do
        local off = a
        if sCur < rampEnd then
            local u = (sCur - s0) / ramp
            off = a * u * u * (3 - 2 * u)
        end
        n = n + 1
        XS[n] = c.nx + c.dIn[1] * sCur + c.nIn[1] * (-s) * off
        YS[n] = c.ny + c.dIn[2] * sCur + c.nIn[2] * (-s) * off
        sCur = sCur + step
    end
    local arc0 = n + 1 -- 圓弧第一點的索引（shape 標記弧段給 Follower）
    local a0 = atan2(tay - cy, tax - cx)
    local sweep = c.turnAbs
    local m = floor(sweep * R / step)
    if m < 2 then m = 2 end
    for i = 0, m do
        local ang = a0 + s * sweep * i / m
        n = n + 1
        XS[n], YS[n] = cx + R * cos(ang), cy + R * sin(ang)
    end
    local arc1 = n
    -- 轉出：保持 b 直到掛車也進來（hold），再 ramp 回中線；exitLen 截斷
    local hold = b ~= 0 and (holdM or T.EXIT_HOLD) or 0
    local e = step
    while e <= exitLen do
        local off = b
        if e > hold then
            local u = (e - hold) / ramp
            if u >= 1 then off = 0 else off = b * (1 - u * u * (3 - 2 * u)) end
        end
        local dOff = off - b
        n = n + 1
        XS[n] = tbx + c.dOut[1] * e + c.nOut[1] * (-s) * dOff
        YS[n] = tby + c.dOut[2] * e + c.nOut[2] * (-s) * dOff
        e = e + step
    end
    return n, sIn, sOut, arc0, arc1
end

T._candidate = function(...) return candidate(...), XS, YS end

-- 寬帶確認出口被占用時才試：從直列進彎，沿外側多帶一段，讓後軸過障礙才回正。
-- 回傳的座標共用 candidate 暫存；呼叫端必須先用實際車身掃掠，再把 plan 交給 shape。
function T.exitPlan(c, tow, thw, front, distIn, a)
    if not finite(tow.trailLen) then return nil end
    -- 沿實際停車線切入，外偏不可越過半個車身；往內仍只容許原本的半公尺。
    if a < -0.5 or a > thw or abs(a) + math.max(thw, tow.halfW) + 0.3 > c.hwIn then return nil end
    local b = floor((c.hwOut - math.max(thw, tow.halfW) - 0.3) * 2) * 0.5
    if b <= 0 then return nil end
    local R = math.ceil((tow.L2 + thw) * 0.5) * 2
    local hold, ramp = math.max(T.EXIT_HOLD, math.ceil(2 * tow.L2)), T.RAMP_MAX
    local approach, exitLen = tow.L2 + tow.hitchToRear + ramp + 4, hold + ramp
    if tow.trailLen + 1 > ramp or R > T.R_MAX or distIn > approach or exitLen >= c.lenOut then return nil end
    local n, si, so = candidate(c, a, b, R, ramp, approach, exitLen, hold)
    local room = T.SEG_SHARE * math.min(c.lenIn, c.lenOut)
    if n < 4 or si >= 0 or so <= 0 or -si > room or so > room
            or a ~= 0 and distIn + si > approach - ramp
            or distIn + si < front or so + exitLen > c.lenOut - 1 then return nil end
    local g = { L2 = tow.L2, rear = tow.hitchToRear, hw = tow.halfW, front = front, thw = thw }
    local ok, _, _, cut = simulate(c, XS, YS, n, g)
    if not ok or cut > T.CUT_TOL then return nil end
    return { nx = c.nx, ny = c.ny, a = a, b = b, R = R, ramp = ramp, hold = hold,
        distIn = distIn, ox = c.dOut[1], oy = c.dOut[2], sIn = si, sOut = so, approach = approach, exitLen = exitLen }, n, XS, YS
end

-- 固定半徑再向外找最多 2 m。先保留原本第一條能收回路面的走法，找不到更有餘裕的線時仍用它。
local function reduceCut(c, g, base, nose, maxA, maxB, maxT, needCut)
    local ramp = T.RAMP_MAX
    local room = (1 - T.SEG_SHARE) * (c.armIn or c.lenIn)
    if c.entryRoom then room = math.min(room, c.entryRoom) end
    local offset = base.a + abs(base.b)
    for total = offset + 0.5, offset + T.OUTWARD_M, 0.5 do
        if total > maxA + maxB then break end
        for a = math.min(total, maxA), math.max(0, total - maxB), -0.5 do
            local b = total - a
            local n, sIn, sOut = candidate(c, a, b, base.R, ramp, base.approach, base.exitLen, nil)
            local used = n > 3 and math.max(0, sOut) + T.EXIT_HOLD + ramp
            if used and (a == 0 or base.approach - sIn < room) and (b == 0 or used <= c.lenOut - 1) then
                local ok, _, _, cut, front, inside = simulate(c, XS, YS, n, g)
                if ok and cut <= T.CUT_TOL and front <= nose + 0.1 then
                    local clear = not maxT or (inside >= T.INNER_ROOM and front <= nose
                        and sIn >= -maxT and sOut <= maxT and (b == 0 or
                            (used < c.lenOut - 1 and used <= c.exitShare)))
                    if needCut or clear then
                        base.a, base.b, base.ramp = a, b, ramp
                        base.sIn, base.sOut, base.armIn = sIn, sOut, c.armIn
                        if clear then return end
                        needCut = false
                    end
                end
            end
        end
    end
end

-- 轉角規劃：回 {a, b, R, ramp, sIn, sOut, approach, exitLen} 或 nil（不可過）。外靠／外偏都用到
-- 路面邊緣（後軸在路面、半寬＋0.3m 餘裕）；先找總偏移最小的走法。同一組偏移先找最小可行半徑（＝舊制，
-- 可過與否、最保守的掛車軌跡都由它決定），再從大往小找更大的可行半徑：剖面照圓弧曲率限速（sqrt(aLat·R)），
-- 只取最小的 R=4 連 28° 寬彎都壓到 12 km/h 地板（GitHub #6）。更大的半徑要同時滿足：①圓弧切點距在短臂段長
-- ×SEG_SHARE 內（相鄰轉角各用不到一半，重疊＝撤點折線）；②掛車車身出路量不超過最小可行半徑那條＋CUT_TOL
-- ——牽引車走大弧＝弧中點往彎內移 R(1/cos(θ/2)−1)，掛車再往內 off-track，車身掃進彎內角路外（1006 E2E
-- semi-corner：14m→8m 直角 R 6→12，掛車出路 0.07→0.71m，撞上彎內 0.8m 外的路邊物）；路外有什麼只有感測知道，
-- 規劃不得比舊制更切內。都不符就用最小可行半徑。
function T.planCorner(c, g)
    local maxA = c.wIn * 0.5 - g.thw - 0.3
    if maxA < 0 then maxA = 0 end
    local maxB = c.wOut * 0.5 - g.thw - 0.3
    if maxB < 0 then maxB = 0 end
    local approach = g.L2 + g.rear + T.RAMP_MAX + 4
    local exitLen = g.rear + g.L2 + T.RAMP_MAX
    -- 掃描上限：置中圓弧切點距 R·tan(θ/2) 到短臂份額為止；舊範圍（≤24）照掃，退回最小可行半徑要看得到它
    local maxT = T.SEG_SHARE * (c.lenIn < c.lenOut and c.lenIn or c.lenOut)
    local rTop = floor(maxT / math.tan(c.turnAbs * 0.5) * 0.5) * 2
    if rTop > T.R_MAX then rTop = T.R_MAX end
    if rTop < 24 then rTop = 24 end
    if c.capR and rTop > c.capR then rTop = c.capR end -- 單彎換小半徑（T.bendPlan）：壓在 24 的保底之後
    local total = 0
    while total <= maxA + maxB + 1e-9 do
        local a = total < maxA and total or maxA
        while a >= 0 do
            local bAbs = total - a
            for sign = 1, -1, -2 do
              local b = bAbs * sign
              if bAbs <= maxB + 1e-9 and not (sign < 0 and bAbs == 0) then
                local ramp = (a > 0 or b ~= 0) and T.RAMP_MAX or T.RAMP_MIN
                -- 基準：最小可行半徑（舊制的走法與掛車出路量）
                local base, baseCut, baseNose, baseRoom
                for R = T.R_MIN, rTop, 2 do
                    local n, sIn, sOut = candidate(c, a, b, R, ramp, approach, exitLen, nil)
                    if n > 3 then
                        local ok, _, _, cut, nose, inside = simulate(c, XS, YS, n, g)
                        if ok then
                            base = { a = a, b = b, R = R, ramp = ramp, sIn = sIn, sOut = sOut,
                                approach = approach, exitLen = exitLen }
                            baseCut, baseNose, baseRoom = cut, nose, inside
                            break
                        end
                    end
                end
                if base then
                    for R = rTop, base.R + 2, -2 do
                        local n, sIn, sOut = candidate(c, a, b, R, ramp, approach, exitLen, nil)
                        if n > 3 and sIn >= -maxT and sOut <= maxT then
                            local ok, _, _, cut, nose, inside = simulate(c, XS, YS, n, g)
                            if ok and cut <= baseCut + T.CUT_TOL then
                                base.R, base.sIn, base.sOut = R, sIn, sOut
                                baseCut, baseNose, baseRoom = cut, nose, inside
                                break
                            end
                        end
                    end
                    local needCut = baseCut > T.CUT_TOL
                    local reserve = c.exitShare and baseRoom < T.INNER_ROOM
                        and exitLen >= T.EXIT_HOLD + T.RAMP_MAX
                    if needCut or reserve then
                        reduceCut(c, g, base, baseNose, maxA, maxB, reserve and maxT, needCut)
                    end
                    return base
                end
              end
            end
            a = a - 0.5
        end
        total = total + 0.5
    end
    return nil
end

-- 單彎換小半徑（1222c，Driver Drive.towBendTry）：同一個轉角把半徑上限壓到 capR 重排，外靠量、掛車出路容許、切點份額照
-- planCorner 原規則。回 (plan, 點數, 座標暫存 XS、YS)；採用時把 plan.R 放進 shape 的 caps（轉角索引→上限）。
function T.bendPlan(c, tow, thw, front, capR)
    c.capR = capR
    local plan = T.planCorner(c, { L2 = tow.L2, rear = tow.hitchToRear, hw = tow.halfW, front = front, thw = thw })
    if not plan then return nil end
    plan.nx, plan.ny = c.nx, c.ny
    local n = candidate(c, plan.a, plan.b, plan.R, plan.ramp, plan.approach, plan.exitLen, nil)
    return plan, n, XS, YS
end

-- 由路線三點建轉角幾何。回 nil＝折角小於 TURN_MIN。
function T.cornerOf(px, py, nx, ny, qx, qy, wIn, wOut)
    local dix, diy = nx - px, ny - py
    local dox, doy = qx - nx, qy - ny
    local li, lo = sqrt(dix * dix + diy * diy), sqrt(dox * dox + doy * doy)
    if li < 1e-6 or lo < 1e-6 then return nil end
    dix, diy, dox, doy = dix / li, diy / li, dox / lo, doy / lo
    local turn = atan2(dix * doy - diy * dox, dix * dox + diy * doy)
    if abs(turn) < T.TURN_MIN_RAD then return nil end
    local c = {
        nx = nx, ny = ny, dIn = { dix, diy }, dOut = { dox, doy },
        nIn = { -diy, dix }, nOut = { -doy, dox },
        turnSign = turn > 0 and 1 or -1, turnAbs = abs(turn),
        wIn = wIn, wOut = wOut, hwIn = wIn * 0.5, hwOut = wOut * 0.5,
        lenIn = li, lenOut = lo,
    }
    -- 路面模型：進入段往回 li、跨過節點半個轉出路寬（路口方塊）；轉出段從節點前半個進入路寬起
    -- 進入路面往回多延伸 40m：掛車尾在規劃起點後方，路本來就在（前一個轉角另算）
    c.ax, c.ay = nx - dix * (li + 40), ny - diy * (li + 40)
    c.nx1, c.ny1 = nx + dix * wOut * 0.5, ny + diy * wOut * 0.5
    c.nx0, c.ny0 = nx - dox * wIn * 0.5, ny - doy * wIn * 0.5
    c.bx, c.by = nx + dox * (lo + 40), ny + doy * (lo + 40) -- 轉出後同理：下一個轉角另算
    return c
end

-- ---------------------------------------------------------------- shape：整條路線
-- 回新 route table（pts／segSurface／segWidth 同格式，給 MDADFollower.begin），加 towBlocked＝{x1,y1,x2,y2,...}、
-- towBlockedR＝{r1,r2,...}（每個不可過轉角的路口方塊半對角線＝兩臂半路寬的斜邊；Driver 改道避讓圈要蓋住整個轉角）、
-- segArcR＝每段的規劃圓弧半徑（0＝不是弧）：改寫線 0.5m 一點、遠超 Follower 圓角 source 容量，不標的話 Follower 只看到
-- 逐點小折線——沒有弧段前饋、切線追蹤與弧上即時帽，純追跡切弦內切（正式服 0.23.0 拖車轉角 ld 0.5–1.55m）。
-- segArcI＝那段弧屬於原路線第幾點的轉角（0＝不是弧）：換單彎半徑要認得是哪一個彎，用座標猜在折返路線上會認錯（1222e）。
-- 同一個原始 route table 快取（Driver 用原始 identity 比對 cutover）。
local cacheA, cacheB = nil, nil -- 最近兩條（現行＋cutover 新線）；不用弱表

function T.shape(route, tow, tractorHalfW, tractorFront, exit, caps)
    if type(route) ~= "table" or type(tow) ~= "table" then return route end
    local plain = not exit and not caps -- 改過彎的不進快取
    if plain and cacheA and cacheA.route == route and cacheA.tow == tow then return cacheA.shaped end
    if plain and cacheB and cacheB.route == route and cacheB.tow == tow then return cacheB.shaped end
    local pts, sw, ss = route.pts, route.segWidth, route.segSurface
    if type(pts) ~= "table" or type(sw) ~= "table" or type(ss) ~= "table" then return route end
    local np = #pts / 2
    local g = { L2 = tow.L2, rear = tow.hitchToRear, hw = tow.halfW,
        front = tractorFront or 4, thw = tractorHalfW or 1.2 }
    local out, ow, os, oa, oi, blocked, blockedR, arcN = {}, {}, {}, {}, {}, {}, {}, 0
    local exitEnd, clipped, node
    -- fold＝true（轉角規劃出來的點）：新點讓上一段反向（>90°；規劃點 0.5m 一點、圓弧 R≥4，正常每點
    -- 只轉幾度）就撤掉上一點再比。相鄰轉角段很短時，前一個轉角的轉出點已畫進本段、本轉角的外靠點又從
    -- 段中起算＝線往回折（0.13.1 正式服 StepVan＋掛車：90° 左轉接 13m 後 28° 彎，改寫線在 (10853,9976)
    -- 折返 176°，車頭到那裡 Follower 判原地調頭→TrailerRotate 交還）。原始路線節點（不可過的轉角）不做。
    local function push(x, y, w, surf, fold, arcR)
        local k = #out
        if k >= 2 and out[k - 1] == x and out[k] == y then return end
        while fold and k >= 4 do
            local ux, uy = out[k - 1] - out[k - 3], out[k] - out[k - 2]
            local vx, vy = x - out[k - 1], y - out[k]
            if ux * vx + uy * vy > 0 then break end
            if exitEnd and k <= exitEnd then clipped = true end
            out[k], out[k - 1] = nil, nil
            ow[#ow], os[#os], oa[#oa], oi[#oi] = nil, nil, nil, nil
            k = k - 2
        end
        arcR = arcR or 0
        if k >= 2 then ow[#ow + 1], os[#os + 1], oa[#oa + 1], oi[#oi + 1] = w, surf, arcR, arcR > 0 and node or 0 end
        out[k + 1], out[k + 2] = x, y
    end
    push(pts[1], pts[2], sw[1], ss[1])
    local exitNode, exitUsed
    for i = 2, np - 1 do
        node = i
        local px, py = pts[i * 2 - 3], pts[i * 2 - 2]
        local nx, ny = pts[i * 2 - 1], pts[i * 2]
        local qx, qy = pts[i * 2 + 1], pts[i * 2 + 2]
        local wIn, wOut = sw[i - 1], sw[i]
        local c = T.cornerOf(px, py, nx, ny, qx, qy, wIn, wOut)
        if c and i > 2 then
            -- 同寬或更寬的共線接點不是路口；保留整段漸入，不能從半途截出橫向階梯。
            local j = i - 1
            while j > 1 and sw[j - 1] >= wIn do
                local ux, uy = pts[j * 2 - 1] - pts[j * 2 - 3], pts[j * 2] - pts[j * 2 - 2]
                if abs(atan2(ux * c.dIn[2] - uy * c.dIn[1], ux * c.dIn[1] + uy * c.dIn[2])) > 1e-3 then break end
                j = j - 1
            end
            if j < i - 1 then c.armIn = dist(pts[j * 2 - 1], pts[j * 2], nx, ny) end
            -- SEG_SHARE 只限制圓弧，前彎的外偏還要經過保持段和漸出段才回到中線。
            if j == exitNode then c.entryRoom = (c.armIn or c.lenIn) - exitUsed end
        end
        -- 長掛車多留餘裕時，連保持、漸出也要留空間給下一彎。只跨同寬或更寬的共線點計算份額，
        -- 實際回中仍須在第一個點前完成，否則畫線時會截掉漸出尾端。
        if c and (tow.trailLen or 0) >= T.LONG_M then
            local j = i + 1
            while j < np and sw[j] >= wOut do
                local ux, uy = pts[j * 2 + 1] - pts[j * 2 - 1], pts[j * 2 + 2] - pts[j * 2]
                if abs(atan2(ux * c.dOut[2] - uy * c.dOut[1], ux * c.dOut[1] + uy * c.dOut[2])) > 1e-3 then break end
                j = j + 1
            end
            -- 尚有後彎時，其基準外靠不經 reduceCut，可能回剪到前彎漸出；只把保證空出的部分給新增外偏。
            local share = j == np and T.SEG_SHARE or (1 - T.ENTRY_SHARE)
            c.exitShare = share * dist(nx, ny, pts[j * 2 - 1], pts[j * 2])
        end
        local here = exit and exit.nx == nx and exit.ny == ny and (not exit.index or exit.index == i)
        if c and caps then c.capR = caps[i] end
        local plan = c and T.planCorner(c, g) or nil
        if here then
            if not plan then return nil, "no-corner" end
            if c.entryRoom and (exit.distIn > c.entryRoom
                    or exit.a ~= 0 and exit.approach - exit.sIn > c.entryRoom) then return nil, "entry-room" end
            plan = exit
        end
        if plan then
            arcN = arcN + 1
            -- 車頭路線寫進 route：外靠段寬度縮成「以偏移線為中心的虛擬路寬」，
            -- 讓 Follower 的路寬證明對偏移線仍保守成立。
            -- 轉出段只能畫到下一個路線點之前（從切出點算起）：畫過頭再接下一點＝路線往回折，
            -- Follower 判成要原地調頭（E2E semi-hairpin-mp：轉過 143° 後在支路上被 TrailerRotate 交還）
            local exitRoom = c.lenOut - 1 - (plan.sOut > 0 and plan.sOut or 0)
            if exitRoom < 0 then exitRoom = 0 end
            local exitLen = plan.b ~= 0 and math.min(plan.exitLen, exitRoom) or 0
            exitNode, exitUsed = i, plan.sOut + math.min(exitLen, (plan.hold or T.EXIT_HOLD) + plan.ramp)
            local n, _, _, arc0, arc1 = candidate(c, plan.a, plan.b, plan.R, plan.ramp, plan.approach, exitLen, plan.hold)
            -- 只取節點前後各自實際段長內的點，不越過前一個／下一個路線點。不外靠（a＝0）的進入段就是原中心線，
            -- 只留到臂長一半：前一個轉角的圓弧可能畫到這一臂的 SEG_SHARE，進入點從更前面起算＝撤點後弧被截成
            -- 40°+ 的折點（容量外標 fallback 爬行）；退回的小半徑切點在一半外時從切點起留。
            local back = -(plan.armIn or c.lenIn) * T.ENTRY_SHARE
            if plan.a == 0 then
                back = plan.sIn - 1e-6
                if back > -c.lenIn * 0.5 then back = -c.lenIn * 0.5 end
                if back < -c.lenIn * T.ENTRY_SHARE then back = -c.lenIn * T.ENTRY_SHARE end
                if c.entryRoom then back = math.max(back, math.min(-c.entryRoom, plan.sIn - 1e-6)) end
            end
            -- 外拉線從車位起預驗：車停在入臂尾端時不能裁掉車位那段改接斜線；退不到前一路線點之前就不承諾。
            if plan == exit then
                local keep = -exit.distIn - T.STEP
                if c.entryRoom and keep < -c.entryRoom then keep = -c.entryRoom end
                if keep <= -c.lenIn then return nil, "arm-clip" end
                if keep < back then back = keep end
            end
            -- 虛擬路寬下限＝Follower 路寬證明（MDADDynamics.rawBandContains：每側 halfW＋ROAD_EDGE_MARGIN）剛好過、再留
            -- 每側 0.05：改寫線本身已由 simulate 驗過（掛點兩側在路面、車頭與掛車出路 ≤INTRUSION_MAX），證明只需認它。
            -- 舊下限每側只留 0.2＝改寫段證明永遠不過，彎速一律落到 obb 近場帽 18 km/h（正式服 1,290 筆 sw＝2·halfW＋0.4）。
            local minW = 2 * (g.thw + MDADDynamics.ROAD_EDGE_MARGIN) + 0.1
            local prevK = nil
            for k = 1, n do
                local x, y = XS[k], YS[k]
                local along = (x - nx) * c.dIn[1] + (y - ny) * c.dIn[2]
                local ahead = (x - nx) * c.dOut[1] + (y - ny) * c.dOut[2]
                if along > back and ahead < c.lenOut - 1 then
                    local vw = minW
                    if along < plan.sIn then
                        local off = abs((x - nx) * c.nIn[1] + (y - ny) * c.nIn[2])
                        vw = 2 * (wIn * 0.5 - off)
                        if vw < minW then vw = minW end
                    end
                    if vw < 1 then vw = 1 end
                    -- 弧段＝前後兩點都是這個轉角的圓弧點（弧第一點之前那段是外靠直線）
                    push(x, y, vw, ss[i - 1], true, (prevK == k - 1 and k > arc0 and k <= arc1) and plan.R or 0)
                    prevK = k
                end
            end
            -- 後彎不能倒刪已掃掠過的外拉段。
            if clipped then return nil, "exit-room" end
            if plan == exit then exitEnd = #out end
        else
            -- 最後一個節點的出臂短於到站半徑（MDADFollower.ARRIVE_M）＝車在轉之前就到站，不是要轉的角
            -- （正式服 0.23.0 片段 (13956.5,3757)：路線終點 0.7 m 殘段折 135°，列不可過→終點前 19 m 交還、改道圈蓋住終點全被 end 拒收）
            if c and not plan and c.turnAbs >= T.BLOCK_MIN_RAD
                    and not (i == np - 1 and c.lenOut < MDADFollower.ARRIVE_M) then
                blocked[#blocked + 1] = nx; blocked[#blocked + 1] = ny
                blockedR[#blockedR + 1] = sqrt(c.hwIn * c.hwIn + c.hwOut * c.hwOut)
            end
            push(nx, ny, wIn, ss[i - 1])
        end
    end
    if exit and not exitEnd then return nil, "no-vertex" end
    push(pts[np * 2 - 1], pts[np * 2], sw[np - 1], ss[np - 1])
    -- 最後一段寬度／路面補齊（push 以「前一段」屬性記，最後一點需要 np-1 段）
    while #ow < #out / 2 - 1 do ow[#ow + 1], os[#os + 1], oa[#oa + 1], oi[#oi + 1] = sw[np - 1], ss[np - 1], 0, 0 end
    local shaped = {}
    for k, v in pairs(route) do shaped[k] = v end
    shaped.pts, shaped.segWidth, shaped.segSurface, shaped.segArcR, shaped.segArcI, shaped.towArcN = out, ow, os, oa, oi, arcN
    shaped.towBlocked, shaped.towBlockedR = blocked, blockedR
    shaped.towSource = route
    -- 掛拖車不補剛出彎的小弧（1235，卡 #771）：離線 127 趟裡有幾處掛車離硬物變近（最多 0.77 m）、3 趟慢 7–12 秒
    shaped.noTiny = true
    if plain then cacheB, cacheA = cacheA, { route = route, tow = tow, shaped = shaped } end
    return shaped
end

-- ---------------------------------------------------------------- 3. 行駛防線與倒車
-- 車頭—掛車折角（有號，rad，正＝牽引車航向比掛車大）與掛車 upVectorDot。掛車航向取拖行軸
-- （forward×axisSign，朝掛點）：倒著拖的車 forward 朝後，直接拿 forward 會讓直線時折角量成 180°。
function T.state(vehicle, tow)
    local v = nil -- 在 pcall 外歸還：讀取中途丟錯也不漏（掛車剛消失的那幾幀）
    local ok, phi, up = pcall(function()
        v = BaseVehicle.allocVector3f()
        vehicle:getForwardVector(v)
        local h1 = atan2(v:z(), v:x())
        tow.trailer:getForwardVector(v)
        local h2 = atan2(v:z(), v:x()) + (tow.axisSign == -1 and math.pi or 0)
        return wrap(h1 - h2), tow.trailer:getUpVectorDot()
    end)
    if v then BaseVehicle.releaseVector3f(v) end
    if not ok then return nil, nil end
    return phi, up
end

-- 倒車時把折角拉回 0：牽引車要往掛車方向轉（航向減 φ）。steer 正＝航向增加（右轉，y 向南）。
-- 推導：倒車 φ' = v/L1·tanδ − v/L2·sinφ（v<0 時第二項使 |φ| 發散），要 φ' 與 φ 反號需 tanδ 同號且
-- 大於 (L1/L2)sinφ——等價於牽引車航向變化 −sign(φ)。離線驗證見 scripts/test_trailer.lua。
function T.reverseSteer(phi)
    local s = -T.REVERSE_GAIN * phi
    if s > 2 then s = 2 elseif s < -2 then s = -2 end
    return s
end

-- 倒車折角還在上限內（讀不到＝不行）。Driver 起手（startRecoveryAttempt：超限＝rear=hitch 不吃額度）與
-- 倒車中（stepUnstick：已退出 UNSTICK_MIN_M＝倒夠了，否則同起手）共用。
function T.canReverse(phi)
    return phi ~= nil and abs(phi) <= T.REVERSE_HITCH_MAX
end

-- 前進時的最小轉彎半徑（1017e，2026-10-17 使用者裁定；Driver Drive.towTurnR）：掛車無側滑 φ' = v·κ − v/L2·sin φ，
-- 穩態 sin φ = L2·κ；κ ≤ sin(HITCH_SLOW)/L2 折角就收斂在 HITCH_SLOW 內，再大任何車速都發散（降速只拖慢）。掛點在牽引車
-- 參考點後方時穩態折角更小（偏保守）。離線驗證見 scripts/test_trailer.lua ⑪。
function T.minTurnR(L2)
    return L2 / sin(T.HITCH_SLOW)
end

-- 掛車車身（倒車後方探測用）：中心、拖行軸（forward×axisSign，朝掛點；探測往它的反方向）、半寬、半長。
function T.body(tow)
    local v = nil
    local ok, x, y, fx, fy = pcall(function()
        local tr = tow.trailer
        v = BaseVehicle.allocVector3f()
        tr:getWorldPos(tow.comX, 0, tow.comZ, v)
        local cx, cy = v:x(), v:y()
        tr:getForwardVector(v)
        local l = sqrt(v:x() * v:x() + v:z() * v:z())
        local sg = tow.axisSign == -1 and -1 or 1
        return cx, cy, sg * v:x() / l, sg * v:z() / l
    end)
    if v then BaseVehicle.releaseVector3f(v) end
    if not ok then return nil end
    return x, y, fx, fy, tow.halfW, tow.halfL
end

-- 距離最近的不可過轉角（世界座標）；無則 nil。
function T.nearestBlocked(route, x, y)
    local b = type(route) == "table" and route.towBlocked or nil
    if not b or #b == 0 then return nil end
    local best, bx, by = nil, nil, nil
    for k = 1, #b, 2 do
        local d = dist(b[k], b[k + 1], x, y)
        if best == nil or d < best then best, bx, by = d, b[k], b[k + 1] end
    end
    return best, bx, by
end

-- 掛車還掛著嗎（getter 失敗不當脫開，避免誤停）。
function T.lost(vehicle, tow)
    local ok, cur = pcall(function() return vehicle:getVehicleTowing() end)
    return ok and cur ~= tow.trailer
end

-- 脫開當下的鑑識（1006；Driver 在 TrailerLost 交還前寫 tow phase=lost）：1002y 兩次平穩行駛中脫開，片段只有 tph／tup，
-- 分不出掛車被刪、被別台搶走、還是約束斷了。回 cur（牽引車 getVehicleTowing：nil／same／other；讀不到 nil）、
-- alive（getVehicleById(掛車 id) 找得到；沒記到 id 或沒有這個全域＝nil）、by（掛車 getVehicleTowedBy：nil／self／other）、
-- hd（牽引車掛點↔掛車掛點的世界距離，m）、kmh、up（掛車車速與 upVectorDot）。掛車已不存在就不讀它。只在交還時跑一次。
function T.lostState(vehicle, tow)
    local cur, alive, by, hd, kmh, up = nil, nil, nil, nil, nil, nil
    pcall(function()
        local c = vehicle:getVehicleTowing()
        cur = c == nil and "nil" or (c == tow.trailer and "same" or "other")
    end)
    local tr = tow.trailer
    if tow.id ~= nil and type(getVehicleById) == "function" then
        local okV, v = pcall(getVehicleById, tow.id)
        if okV then alive, tr = v ~= nil, v end
    end
    if tr == nil then return cur, alive, by, hd, kmh, up end
    pcall(function()
        local b = tr:getVehicleTowedBy()
        by = b == nil and "nil" or (b == vehicle and "self" or "other")
    end)
    pcall(function() kmh = tr:getCurrentSpeedKmHour() end)
    pcall(function() up = tr:getUpVectorDot() end)
    if tow.hitchSelf ~= nil and tow.hitchOther ~= nil then
        pcall(function()
            local a = vehicle:getTowingWorldPos(tow.hitchSelf, Vector3f.new())
            local b = tr:getTowedByWorldPos(tow.hitchOther, Vector3f.new())
            hd = dist(a:x(), a:y(), b:x(), b:y())
        end)
    end
    return cur, alive, by, hd, kmh, up
end

-- 掛車不在世界時的延後鑑識（1010c；正式服平穩行駛中 TrailerLost 6/6 是 alive=false）：掛車只在客戶端被移出世界——2026-10-11
-- 正式服 Vehicle Trace 裡同一台掛車沒有伺服器端 removeFromWorld、拖掛授權也沒變；客戶端走哪條移除路徑未定（伺服器送的
-- VehicleRemove＝VehicleRemovePacket.processClient 只是候選之一）。掛車回到客戶端時是同一個 id 的新物件。
-- RELOOK_MS＝脫開後兩次回看的時間（Driver Drive.relookStep），RELOOK_R＝找同 script 車的半徑（m）。
T.RELOOK_MS = { 1000, 5000 }
T.RELOOK_R = 100

-- 脫開當下舊掛車物件（tow.trailer）的狀態：rmw＝isRemovedFromWorld、ox／oy＝最後車位、od＝牽引車到它的距離；
-- x0／y0＝回看的基準點（ox／oy，讀不到就用牽引車車位）。各自 pcall，讀不到的回 nil。
function T.lostWhere(vehicle, tow)
    local tr = tow.trailer
    local rmw, ox, oy, od, px, py = nil, nil, nil, nil, nil, nil
    pcall(function() rmw = tr:isRemovedFromWorld() end)
    pcall(function()
        local x, y = tr:getX(), tr:getY()
        if finite(x) and finite(y) then ox, oy = x, y end
    end)
    pcall(function()
        local x, y = vehicle:getX(), vehicle:getY()
        if finite(x) and finite(y) then px, py = x, y end
    end)
    if ox and px then od = dist(px, py, ox, oy) end
    if ox then return rmw, ox, oy, od, ox, oy end
    return rmw, ox, oy, od, px, py
end

-- 脫開後回看一次（Driver 在 alive=false 的 TrailerLost 後 RELOOK_MS 各記一筆 tow phase=relook）：vid＝掛車 id；
-- found＝getVehicleById(vid) 找得到、same＝找到的就是舊物件、fx／fy／fd＝找到的車位與它到 (x0, y0) 的距離、fsc＝找到那台的 script；
-- rmw＝舊物件 isRemovedFromWorld；sn＝(x0, y0) 方圓 RELOOK_R 內同 script 的車數（不含牽引車）、sd／sv＝最近那台的距離與 id。
-- 伺服器車輛 id 是 LIFO 空號堆疊（VehicleIDMap.allocateID:94-95）：剛釋放的 id 下一台新車就拿走，所以 same=false 時看 fsc——
-- ≠掛車 script＝別台車拿到這個 id；＝掛車 script＝同一台被重建或同型新車拿到同 id（分不出）。found=false、sn=0＝被移除沒回來；
-- found=false 而 sv≠vid＝附近另有同 script 的車。每一步各自 pcall，讀不到的回 nil；冷路徑（每次脫開最多 3 次）。
function T.relook(vehicle, tow, x0, y0)
    local vid, script = tow.id, tow.script
    local found, same, fx, fy, fd, rmw, sn, sd, sv, fsc = nil, nil, nil, nil, nil, nil, nil, nil, nil, nil
    if vid ~= nil and type(getVehicleById) == "function" then
        local okV, v = pcall(getVehicleById, vid)
        if okV then
            found = v ~= nil
            if v ~= nil then
                same = v == tow.trailer
                pcall(function()
                    local x, y = v:getX(), v:getY()
                    if finite(x) and finite(y) then fx, fy = x, y end
                end)
                if fx and x0 then fd = dist(fx, fy, x0, y0) end
                pcall(function()
                    local sc = v:getScriptName()
                    if type(sc) == "string" then fsc = sc end
                end)
            end
        end
    end
    pcall(function() rmw = tow.trailer:isRemovedFromWorld() end)
    if script ~= nil and x0 ~= nil and type(getCell) == "function" then
        pcall(function()
            local n, bestD, bestId = 0, nil, nil
            local it = getCell():getVehicles():iterator()
            while it:hasNext() do
                local v = it:next()
                if v ~= vehicle and v:getScriptName() == script then
                    local d = dist(v:getX(), v:getY(), x0, y0)
                    if d <= T.RELOOK_R then
                        n = n + 1
                        if bestD == nil or d < bestD then bestD, bestId = d, v:getId() end
                    end
                end
            end
            sn, sd, sv = n, bestD, bestId
        end)
    end
    return vid, found, same, fx, fy, fd, rmw, sn, sd, sv, fsc
end

-- 兩掛點世界距離（m；牽引車 getTowingWorldPos(hitchSelf)↔掛車 getTowedByWorldPos(hitchOther)，同 lostState 的 hd）；
-- 量不到掛點名或讀取失敗回 nil。樣本 thd（sampleState）與繩索倒車上限（ropeRoom）共用。
function T.hitchDist(vehicle, tow)
    if tow.hitchSelf == nil or tow.hitchOther == nil then return nil end
    local hd, v = nil, nil
    pcall(function()
        v = BaseVehicle.allocVector3f()
        local p = vehicle:getTowingWorldPos(tow.hitchSelf, v) -- 沒有這個掛點回 nil：p:x() 丟錯＝量不到
        local ax, ay = p:x(), p:y()
        p = tow.trailer:getTowedByWorldPos(tow.hitchOther, v)
        hd = dist(ax, ay, p:x(), p:y())
    end)
    if v then BaseVehicle.releaseVector3f(v) end
    return hd
end

-- 繩索拖法還能往後退多少（1017e）：當下兩掛點距−車身相碰時的掛點距（attach 的 ropeHdMin），回 room, hd；不是繩索或量不到回 nil。
-- 倒車探測排除自己的掛車（selfTrailer），被拖車在車尾只有這道看得到。
function T.ropeRoom(vehicle, tow)
    if not finite(tow.ropeHdMin) then return nil end
    local hd = T.hitchDist(vehicle, tow)
    if not hd then return nil end
    return hd - tow.ropeHdMin, hd
end

-- 拖車樣本（1008；Driver collectPhys 只在拖車時、每筆取樣讀一次，telemetry tlo／tla／tkm／thd）：掛車車位相對牽引車車位的
-- 縱向（車頭正）／橫向（右正，同 nb），fx, fy＝牽引車前向單位向量；掛車 km/h；hd（兩掛點世界距離 m，T.hitchDist）。
-- MP 同步拉回掛車時看得到位置跳動與 hd 尖峰（正式服 0.23.0 SemiTruckLite＋貨櫃週期性掉速，缺這幾欄定不了罪）。
-- 位置／車速與 hd 各自 pcall，讀不到的回 nil。
function T.sampleState(vehicle, tow, fx, fy)
    local tr = tow.trailer
    local lon, lat, kmh = nil, nil, nil
    pcall(function()
        local dx, dy = tr:getX() - vehicle:getX(), tr:getY() - vehicle:getY()
        lon, lat = dx * fx + dy * fy, dy * fx - dx * fy
        kmh = tr:getCurrentSpeedKmHour()
    end)
    return lon, lat, kmh, T.hitchDist(vehicle, tow)
end

-- 折角歷史（1017e；tow lost alive=true 的 phiMax／phiRate，D2 起步折斷一眼分辨）：guard 每次讀折角記一筆（GUARD_MS 節流，
-- PHI_RING 筆環＝約 1 秒），環在 session 第一次讀時配一次。phiStats 回 now 前 PHI_WIN_MS 內最大 |φ| 與相鄰兩筆最大 |Δφ/Δt|（rad/s）。
T.PHI_RING = 10
T.PHI_WIN_MS = 1000
function T.phiStats(s, now)
    local r = s.towPhiRing
    if r == nil or r.k == 0 then return nil, nil end
    local N, k = T.PHI_RING, r.k
    local mx, rate, tPrev, pPrev = nil, nil, nil, nil
    for _ = 1, N do
        local t, p = r[k * 2 - 1], r[k * 2]
        if t == nil or now - t > T.PHI_WIN_MS then break end
        local a = abs(p)
        if mx == nil or a > mx then mx = a end
        if tPrev and tPrev > t then
            local v = abs(pPrev - p) * 1000 / (tPrev - t)
            if rate == nil or v > rate then rate = v end
        end
        tPrev, pPrev = t, p
        k = k - 1
        if k < 1 then k = N end
    end
    return mx, rate
end

-- 掛車拉回跳動（1026g T10；tow lost alive=true 的 tj／tps）：guard 每次（GUARD_MS 節流）量兩掛點距離（T.hitchDist，同樣本
-- thd），相鄰兩次的差 |Δhd| ＞ JUMP_M＝跳動（MP 同步把掛車拽回時 thd 跳）。報告原提「掛車位移 − 牽引車位移」，但兩節車位
-- 取樣不同步：巡航中 tlo 每筆就隨幀時跳 ±0.2–0.6 m、thd 不動（telemetry.md〈已知坑〉tow-sync 那條），車位差會把正常拖行
-- 也記成跳動，所以改量掛點距。兩次相隔超過 JUMP_GAP_MS（掛回、倒車脫困期間 guard 不跑）不比、從這次重新起算。
-- jumpAt 在脫開那一刻拿當下掛點距跟最後一次比。
T.JUMP_M = 0.3
T.JUMP_GAP_MS = 400
function T.jumpTrack(s, vehicle, tow, now)
    local hd = T.hitchDist(vehicle, tow)
    if not finite(hd) then
        s.towJt = nil
        return
    end
    if s.towJt ~= nil and now - s.towJt <= T.JUMP_GAP_MS and abs(hd - s.towJhd) > T.JUMP_M then
        s.towJAt, s.towJSpan = now, now - s.towJt
        s.towJDelta = math.floor((hd - s.towJhd) * 1000 + 0.5) / 1000
    end
    s.towJt, s.towJhd = now, hd
end
-- 回 tj（當下掛點距減最後一次記錄，m，帶號：正＝拉開；沒有可比的記錄＝nil）, tps（距上一次跳動的 ms；沒跳過＝nil）。
function T.jumpAt(s, vehicle, tow, now)
    local tps = s.towJAt ~= nil and now - s.towJAt or nil
    if s.towJt == nil or now - s.towJt > T.JUMP_GAP_MS then return nil, tps end
    local hd = T.hitchDist(vehicle, tow)
    if not finite(hd) then return nil, tps end
    return math.floor((hd - s.towJhd) * 1000 + 0.5) / 1000, tps
end

-- 行駛防線（Driver 每幀呼叫；Java 讀取以 GUARD_MS 節流）。回 cap（km/h 或 nil）, why：
--   "lost"＝掛車脫落（原版傾斜斷開或玩家拆掉）；"corner"＝已停在不可過轉角前。
function T.guard(s, vehicle, now, speedKmh)
    local tow = s.tow
    if T.lost(vehicle, tow) then return nil, "lost" end
    if now < (s.towNextMs or 0) then return s.towCap, nil end
    s.towNextMs = now + T.GUARD_MS
    local cap = nil
    local phi, up = T.state(vehicle, tow)
    s.towPhi, s.towUp = phi, up -- telemetry tph／tup：脫掛前的折角與傾斜（TrailerLost 定罪用）
    if phi then
        local r = s.towPhiRing
        if r == nil then r = { k = 0 }; s.towPhiRing = r end
        local k = r.k % T.PHI_RING + 1 -- kahlua-mod-ok: r.k ≥ 0
        r.k, r[k * 2 - 1], r[k * 2] = k, now, phi
    end
    T.jumpTrack(s, vehicle, tow, now) -- 1026g T10：掛車位移跳動（tow lost 的 tj／tps）
    if phi and (abs(phi) > T.HITCH_SLOW or (finite(up) and up < T.TILT_SLOW)) then cap = T.CRAWL_KMH end
    -- 剖面實際建構的那條（Driver.profileRouteOf：清過微反折再改寫）；拿原始路線重算會把資料殘點
    -- 當成不可過轉角（2026-09-28 正式服 SemiTruck 在 (5180,11145) 反折點前停下交還）
    local shaped = s.profileRoute or T.shape(s.route, tow, nil, nil, nil, nil)
    local vx, vy = vehicle:getX(), vehicle:getY()
    local d, bx, by = T.nearestBlocked(shaped, vx, vy)
    if d then
        local f = nil
        local okF, fx, fy = pcall(function()
            f = BaseVehicle.allocVector3f()
            vehicle:getForwardVector(f)
            return f:x(), f:z()
        end)
        if f then BaseVehicle.releaseVector3f(f) end
        if okF and (bx - vx) * fx + (by - vy) * fy > 0 then
            local room = d - T.CORNER_STOP_M
            if room <= 1 then
                local av = speedKmh < 0 and -speedKmh or speedKmh
                if av < 2 then
                    s.towCap = 0
                    return 0, "corner"
                end
                cap = 0
            else
                -- 只能斷油滑行（沒有比例煞車）：以學到的滑行減速度反推接近帽
                local a = s.safeCoast
                if not finite(a) or a <= 0 then a = 0.6 end
                local v = sqrt(2 * a * room) * 3.6
                if cap == nil or v < cap then cap = v end
            end
        end
    end
    s.towCap = cap
    return cap, nil
end

-- ---------------------------------------------------------------- 4. 自動掛回（1011a）
-- 掛車只在客戶端消失（lost alive=false）時，同 id 掛車回到客戶端後，牽引車每幀的 BaseVehicle.tryReconnectToTowedVehicle
-- 在兩掛點水平距離² <10、兩車前向 |內積| ≥0.6 時自己掛回（canAttachTrailer reconnect）。Driver（Drive.rehitch*）負責
-- 停車、等它回來、倒過去；這裡放判斷與幾何。E2E 1011：原版掛車、拖一般車對準時 8/8 掛回；半聯結車 0/4。
T.KEY_SYNC = "UI_MinidoracatAutoDrive_TrailerSyncLost"            -- 交還時的完整說明（Toast、HUD 停止原因 tooltip）
T.KEY_SYNC_SHORT = "UI_MinidoracatAutoDrive_TrailerSyncLostShort" -- 同一件事的頭上短句
T.REHITCH_AIM_MAX = 5 -- 倒車對準點在掛車掛點沿拖行軸往前的最遠距離（m；見 hitchGap）

-- 能不能自動掛回：量得到掛車 id／script、兩邊掛點名與拖行軸向，而且不是第五輪（掛點 trailerTruck：半聯結車 E2E 0/4——
-- 直線倒車側漂對不上，或掛上那一下就折成 V 字、之後 StopStuck）。
function T.rehitchOK(tow)
    return type(tow) == "table" and tow.id ~= nil and tow.script ~= nil
        and tow.hitchSelf ~= nil and tow.hitchOther ~= nil
        and tow.hitchSelf ~= "trailerTruck" and tow.hitchOther ~= "trailerTruck"
        and (tow.axisSign == 1 or tow.axisSign == -1)
end

-- 倒車掛回的幾何（Driver Drive.rehitchStep 每幀；trailer＝回到客戶端的掛車物件，tow＝脫開前量的幾何）：
-- hd＝兩掛點水平距離；phi＝牽引車航向減掛車拖行軸航向（同 T.state，0＝對齊）；lat＝牽引車掛點離掛車軸線的橫向距離
-- （沿拖行軸看右正，同 T.sampleState）；px, py＝對準點（掛車掛點沿拖行軸往前 min(hd/2, REHITCH_AIM_MAX)：遠時先開上軸線、
-- 越近越貼掛點，接上時兩車才對齊——直接對掛點倒，車停歪就會歪著掛上，E2E 內積 0.81 那輪掛上 174ms 又斷）；
-- hx, hy＝牽引車掛點；fx, fy＝牽引車前向單位向量。讀不到回 nil。
function T.hitchGap(vehicle, trailer, tow)
    local a, b = BaseVehicle.allocVector3f(), BaseVehicle.allocVector3f()
    local ok, hx, hy, tx, ty, fx, fy, ux, uy = pcall(function()
        vehicle:getTowingWorldPos(tow.hitchSelf, a)
        trailer:getTowedByWorldPos(tow.hitchOther, b)
        local x1, y1, x2, y2 = a:x(), a:y(), b:x(), b:y()
        vehicle:getForwardVector(a)
        trailer:getForwardVector(b)
        return x1, y1, x2, y2, a:x(), a:z(), b:x(), b:z()
    end)
    BaseVehicle.releaseVector3f(a)
    BaseVehicle.releaseVector3f(b)
    if not ok or not (finite(hx) and finite(hy) and finite(tx) and finite(ty)) then return nil end
    local fl, ul = sqrt(fx * fx + fy * fy), sqrt(ux * ux + uy * uy)
    if not (finite(fl) and fl > 1e-6 and finite(ul) and ul > 1e-6) then return nil end
    local sg = tow.axisSign == -1 and -1 or 1
    fx, fy, ux, uy = fx / fl, fy / fl, sg * ux / ul, sg * uy / ul
    local dx, dy = hx - tx, hy - ty
    local hd = sqrt(dx * dx + dy * dy)
    local aim = hd * 0.5
    if aim > T.REHITCH_AIM_MAX then aim = T.REHITCH_AIM_MAX end
    return hd, wrap(atan2(fy, fx) - atan2(uy, ux)), dy * ux - dx * uy, tx + ux * aim, ty + uy * aim, hx, hy, fx, fy
end

return T
