-- MDAD_Overlay.lua — 自駕世界軌跡＋debug 感知標記。
--
-- 一般玩家：自駕 session 活著時，以半透明連續世界線畫未來 52m 實走軌跡；session 結束
-- 但仍在導航（停止／手動接手後）改畫導航路線前方 52m（updatePassive）；
-- 藍＝正常 follower 線，黃＝已 commit 的 dodge 進入／保持／收回線。停止、
-- 失效或換 route 立即清快取；沒有 session 就不提交任何 renderIsoLine。
--
-- DebugOverlay 只額外顯示：
--   障礙紅圈  感知快照的硬障礙（圈半徑＝逐點半徑＋車安全裕度示意）
--   路面帶綠點 roadLo/roadHi 邊界；橙圈＝最近行進中前車錨
-- 一般軌跡不再使用 marker 圈，因此 debug 關閉也能畫線且不建立 WorldMarkers。
--
-- API 出處（家規：每個呼叫都要有原版出處）：
--   renderIsoLine(x,y,z,tx,ty,tz,thickness,r,g,b,a)
--      LuaManager.java:10141-10154；原版用例 ISMoveableCursor.lua:443-460。
--   OnPostRender 位於世界繪製之後、UI 之前且逐 split viewport 觸發：
--      IngameState.java:1165-1175/1257-1273；getPlayer() 回該 viewport 的
--      IsoPlayer.instance（LuaManager.java:3873-3879）。
--   getWorldMarkers()/addGridSquareMarker/remove 只供 debug 圈：
--      ISSpawnHordeUI.lua:398/406；WorldMarkers.java:508。
--   cell:getGridSquare(x,y,z)  用例 ISDestroyCursor.lua:278。

MDADOverlay = MDADOverlay or {}

local sin, cos = math.sin, math.cos

local TRAIL_AHEAD = 52      -- 玩家軌跡前視（公尺；比標準掃描帶 48 略長，看得到回歸）
local TRAIL_STEP = 1.5      -- 線段取樣距；連續直線不需要舊 marker 的 0.8m 密度
local TRAIL_ALPHA = 0.48    -- 半透明；LineDrawer 直接吃 0..1 alpha
local TRAIL_Z_LIFT = 0.02   -- 略抬離地面，避免非 FBO 路徑與地板同面閃爍
local BLUE_R, BLUE_G, BLUE_B = 0.15, 0.85, 1.0
local YELLOW_R, YELLOW_G, YELLOW_B = 1.0, 0.85, 0.1
local HARD_MAX_SHOW = 24    -- debug 障礙圈上限（快照可能上百點）
local ROAD_STEP = 6         -- debug 路面帶邊界點間距
local ROAD_SIZE = 0.4
local MAX_PLAYERS = 4
local TRAIL_THICKNESS = { 1, 3, 7 } -- 細／標準／粗：單一世界線的像素粗細
local OV_STEP = MDADFollower.OV_STEP -- M6 承諾折線步距的跨模組單一事實源

-- 每槽常駐緩衝：update 每 250ms 覆寫，OnPostRender 只讀；第一輪撐容後不再配置。
local trailX = { {}, {}, {}, {} }
local trailY = { {}, {}, {}, {} }
local trailDodge = { {}, {}, {}, {} }
local trailN = { 0, 0, 0, 0 }
local trailZ = { 0, 0, 0, 0 }
local trailWidth = { 2, 2, 2, 2 }
-- 軌跡點列照算（FSD 卡片的路徑也讀它），關閉軌跡顯示只是 render 不畫地面線（1024a）。
local trailShow = { true, true, true, true }
-- FSD 卡片場景來源（MDAD_Scene.lua 讀，1024a）：與軌跡同一輪覆寫的世界座標——路緣（Sensor roadLo/roadHi 沿中心線
-- 每 SCENE_ROAD_STEP 公尺一對點）、殭屍等軟目標（Sensor zom*，前 SCENE_ZOM_MAX 個；zB＝在 ±3 減速帶內）、
-- 車輛（Sensor sc*）。沒有 session 時（1025a）：路緣由 updatePassive 沿導航線＋路段寬度算，軟目標與車輛由
-- scanPassive（FSD 卡片展開時）寫；掃描還沒完成＝0 筆。
local SCENE_ROAD_STEP = 3
local SCENE_ZOM_MAX = 24
local world = {}
for i = 1, MAX_PLAYERS do
    world[i] = { rN = 0, rLX = {}, rLY = {}, rRX = {}, rRY = {},
        zN = 0, zX = {}, zY = {}, zK = {}, zB = {},
        vN = 0, vX = {}, vY = {}, vFx = {}, vFy = {}, vHL = {}, vHW = {}, vStill = {} }
end

local markers = { {}, {}, {}, {} } -- debug WorldMarkers 亦按 split-screen 槽隔離
local markerN = { 0, 0, 0, 0 }

local function slotOf(playerNum)
    if type(playerNum) ~= "number" or playerNum < 0 or playerNum >= MAX_PLAYERS
            or playerNum % 1 ~= 0 then return nil end
    return playerNum + 1
end

local function clearMarkerSlot(slot)
    local list = markers[slot]
    for i = 1, markerN[slot] do
        local m = list[i]
        if m ~= nil then
            m:remove()
            list[i] = nil
        end
    end
    markerN[slot] = 0
end

local function clearMarkers(playerNum)
    local slot = slotOf(playerNum)
    if slot then
        clearMarkerSlot(slot)
        return
    end
    for i = 1, MAX_PLAYERS do clearMarkerSlot(i) end
end

local function clearSlot(slot)
    local w = world[slot]
    trailN[slot], w.rN, w.zN, w.vN = 0, 0, 0, 0
end

function MDADOverlay.clearTrail(...)
    local playerNum = ...
    local slot = slotOf(playerNum)
    if slot then
        clearSlot(slot)
        return
    end
    for i = 1, MAX_PLAYERS do clearSlot(i) end
end

-- MDAD_Scene 讀（唯讀）：軌跡世界點列 x／y／dodge、點數，與本槽的場景來源表（見上方 world）。
function MDADOverlay.trail(playerNum)
    local slot = slotOf(playerNum)
    if not slot then return nil end
    return trailX[slot], trailY[slot], trailDodge[slot], trailN[slot], world[slot]
end

function MDADOverlay.clear(playerNum)
    clearMarkers(playerNum)
    MDADOverlay.clearTrail(playerNum)
end

function MDADOverlay.setTrajectoryWidth(width)
    if type(width) ~= "number" or width ~= width or width < 1 or width > 3 then return false end
    width = width - width % 1
    for slot = 1, MAX_PLAYERS do trailWidth[slot] = width end
    return true
end

-- OnPostRender 在每個 split viewport 的世界之後、UI 之前呼叫；只畫目前
-- IsoPlayer.instance 所屬 slot。粗細是 renderIsoLine 的單一 thickness 參數，
-- 三檔每段都只有一次 client 呼叫。
function MDADOverlay.render()
    if type(renderIsoLine) ~= "function" or type(getPlayer) ~= "function" then return end
    local playerObj = getPlayer()
    if playerObj == nil then return end
    local slot = slotOf(playerObj:getPlayerNum())
    if not slot then return end
    local n = trailN[slot]
    if n < 2 or not trailShow[slot] then return end
    local xs, ys, ds = trailX[slot], trailY[slot], trailDodge[slot]
    local thickness = TRAIL_THICKNESS[trailWidth[slot]] or TRAIL_THICKNESS[2]
    local z = trailZ[slot] + TRAIL_Z_LIFT
    local x1, y1, d1 = xs[1], ys[1], ds[1]
    for i = 2, n do
        local x2, y2, d2 = xs[i], ys[i], ds[i]
        if x1 ~= x2 or y1 ~= y2 then
            local r, g, b = BLUE_R, BLUE_G, BLUE_B
            if d1 or d2 then r, g, b = YELLOW_R, YELLOW_G, YELLOW_B end
            renderIsoLine(x1, y1, z, x2, y2, z, thickness, r, g, b, TRAIL_ALPHA)
        end
        x1, y1, d1 = x2, y2, d2
    end
end

-- 內部：在世界 (wx, wy, z) 放一顆圈。square 不存在（未載入）就跳過。
-- alpha 三坑（2026-08-28 全踩過，出處都在反編譯）：
--   1. doAlpha=true＝脈動模式，alpha 從 0 以 0.006/tick 爬升（WorldMarkers.java
--      :453-476），~0.5 秒才可見——本模組每 250ms 整批重建，永遠停在隱形段。
--   2. 舊渲染管線 doAlpha=false 恆全亮（WorldMarkers.java:553）——所以傳 false。
--   3. **B42 實際走 FBO 管線**（PerformanceSettings.fboRenderChunk），它直接畫
--      m.alpha、完全無視 doAlpha（FBORenderWorldMarkers.java:75）；而 alpha
--      建構初值是 0（WorldMarkers.java:532）——必須 add 後立刻 setAlpha(1)
--      抬到全亮，否則 FBO 畫出來的圈近全透明＝「開了什麼都看不到」。
local function put(slot, cell, wx, wy, z, r, g, b, size)
    local sq = cell:getGridSquare(wx - wx % 1, wy - wy % 1, z)
    if sq == nil then return end
    local m = getWorldMarkers():addGridSquareMarker(sq, r, g, b, false, size)
    if m ~= nil then
        m:setAlpha(1)
        local n = markerN[slot] + 1
        markerN[slot] = n
        markers[slot][n] = m
    end
end

-- 內部：弧長 s 的中心線點與段朝向。startIdx 由同輪前一取樣傳回，52m 點列
-- 只單調走一次 profile；debug edgeAt 不傳時才從 1 起掃。
local function lineAt(profile, sPos, startIdx)
    local ss = profile.s
    local hi = profile.n - 1
    local idx = startIdx
    if type(idx) ~= "number" or idx < 1 then idx = 1
    elseif idx > hi then idx = hi end
    while idx > 1 and ss[idx] > sPos do idx = idx - 1 end
    while idx < hi and ss[idx + 1] <= sPos do idx = idx + 1 end
    local t = 0
    local segLen = profile.segLen[idx]
    if segLen > 0 then
        t = (sPos - ss[idx]) / segLen
        if t < 0 then t = 0 elseif t > 1 then t = 1 end
    end
    local x = profile.x[idx] + (profile.x[idx + 1] - profile.x[idx]) * t
    local y = profile.y[idx] + (profile.y[idx + 1] - profile.y[idx]) * t
    return x, y, profile.segH[idx], idx
end

-- 中心線橫向偏 l 的世界點（路面帶邊界用；l 正＝行進方向右側，同 follower 慣例）
local function edgeAt(profile, sPos, l)
    local x, y, h = lineAt(profile, sPos)
    return x - sin(h) * l, y + cos(h) * l
end

-- 由弧長 s 取剖面上的實際行駛點（含 laneBias 與側偏剖面 smoothstep——
-- 與 MDADFollower.control 的前視點公式同一套；fstate 欄位是 follower 的
-- 公開狀態：laneBias／offA..offD／offL）。
local function trailPoint(profile, fstate, sPos, startIdx)
    local x, y, h, idx = lineAt(profile, sPos, startIdx)
    local lane = fstate.laneBias
    if type(lane) ~= "number" or lane ~= lane then lane = 0 end
    local dodging = false
    local offL = fstate.offL
    -- M6：承諾折線在就直接畫它（畫的＝掃的＝走的同一條世界線）
    if offL ~= nil and type(fstate.ovN) == "number" and fstate.ovN >= 2
            and type(fstate.ovS0) == "number" and fstate.ovS0 == fstate.ovS0
            and type(fstate.ovEndS) == "number" and fstate.ovEndS == fstate.ovEndS then
        local ovN, ovS0, ovEndS = fstate.ovN, fstate.ovS0, fstate.ovEndS
        local lastStart = ovS0 + (ovN - 2) * OV_STEP
        if ovEndS > lastStart and sPos >= ovS0 and sPos <= ovEndS then
            local i0, ft
            if sPos >= lastStart then
                i0 = ovN - 1
                ft = (sPos - lastStart) / (ovEndS - lastStart)
            else
                local fi = (sPos - ovS0) / OV_STEP + 1
                i0 = fi - fi % 1
                ft = fi - i0
            end
            local ovX, ovY = fstate.ovX, fstate.ovY
            local wx = ovX[i0] + (ovX[i0 + 1] - ovX[i0]) * ft
            local wy = ovY[i0] + (ovY[i0 + 1] - ovY[i0]) * ft
            local oa, od = fstate.offA, fstate.offD
            return wx, wy, sPos > oa and sPos < od, idx
        end
    end
    if type(offL) == "number" and offL == offL then
        local oa, ob, oc, od = fstate.offA, fstate.offB, fstate.offC, fstate.offD
        if sPos > oa and sPos < od then
            local k
            if sPos < ob then
                k = (sPos - oa) / (ob - oa)
            elseif sPos > oc then
                k = (od - sPos) / (od - oc)
            else
                k = 1
            end
            k = k * k * (3 - 2 * k)
            lane = lane + (offL - lane) * k
            dodging = k > 0.05
        end
    end
    if lane ~= 0 then
        x = x - sin(h) * lane
        y = y + cos(h) * lane
    end
    return x, y, dodging, idx
end

local function trajectoryOptions()
    local hud = MDAD and MDAD.HUD
    local visible = true
    local width = 2
    if type(hud) == "table" then
        if type(hud.trajectoryVisible) == "function" then
            visible = hud.trajectoryVisible() == true
        end
        if type(hud.trajectoryWidth) == "function" then
            width = hud.trajectoryWidth()
        end
    end
    if type(width) ~= "number" or width ~= width or width < 1 or width > 3 then width = 2 end
    return visible, width - width % 1
end

-- 被動路緣：(x, y) 沿方向 (ex, ey) 的左右緣（橫向正＝行進方向右側，同 edgeAt）各 寬/2，追加到 w.r*。
-- 寬度不是正數（v2/v3 不知道）或方向長度 0（投影點正好在折點）＝不加。
local function curbAt(w, x, y, ex, ey, width)
    local len = math.sqrt(ex * ex + ey * ey)
    if type(width) ~= "number" or not (width > 0) or not (len > 1e-6) then return end
    local nx, ny, hw = -ey / len, ex / len, width * 0.5
    local n = w.rN + 1
    w.rLX[n], w.rLY[n], w.rRX[n], w.rRY[n] = x - nx * hw, y - ny * hw, x + nx * hw, y + ny * hw
    w.rN = n
end

-- 沒有自駕 session 時（按下停止／手動接手之後）：仍在導航就沿導航路線畫同一條藍線，
-- 讓玩家照著自己開。由 HUD 250ms refresh 呼叫（Driver 的 OnPlayerUpdate 在無 session 時
-- 必須零成本）；route 取主 MOD requestRoute 的共用快取（小地圖同一條），車位投影到折線、
-- 往前 TRAIL_AHEAD。不在駕駛座、沒目標、沒路線＝清空；關閉軌跡顯示照算（FSD 卡片要用），只是不畫地面線。
-- 同時給 FSD 卡片的路緣：每個點用所在路段的寬度 route.segWidth ±寬/2（純算術；寬度 0＝不知道，該點不畫）。
-- 軟目標與車輛歸 scanPassive，這裡不清。
function MDADOverlay.updatePassive(playerNum, player, vehicle)
    local slot = slotOf(playerNum)
    if not slot then return end
    trailN[slot], world[slot].rN = 0, 0
    local api = MinidoracatMiniMapAPI
    if vehicle == nil or player == nil or not vehicle:isDriver(player) or type(api) ~= "table"
            or type(api.getNavTarget) ~= "function" or type(api.requestRoute) ~= "function" then return end
    local showTrajectory, width = trajectoryOptions()
    trailShow[slot] = showTrajectory
    local tx, ty = api.getNavTarget(playerNum)
    if not tx then return end
    local ok, route, state = pcall(api.requestRoute, playerNum, tx, ty)
    if not ok or state ~= "ok" or type(route) ~= "table" or type(route.pts) ~= "table" then return end
    local pts = route.pts
    local np = #pts / 2
    if np < 2 then return end
    local px, py = vehicle:getX(), vehicle:getY()
    local best, bi, bt = nil, 1, 0
    for i = 1, np - 1 do
        local ax, ay, bx, by = pts[i * 2 - 1], pts[i * 2], pts[i * 2 + 1], pts[i * 2 + 2]
        local ex, ey = bx - ax, by - ay
        local den = ex * ex + ey * ey
        local t = den > 0 and ((px - ax) * ex + (py - ay) * ey) / den or 0
        if t < 0 then t = 0 elseif t > 1 then t = 1 end
        local dx, dy = ax + ex * t - px, ay + ey * t - py
        local d = dx * dx + dy * dy
        if best == nil or d < best then best, bi, bt = d, i, t end
    end
    local xs, ys, ds = trailX[slot], trailY[slot], trailDodge[slot]
    local widths, w = route.segWidth, world[slot]
    if type(widths) ~= "table" then widths = nil end
    local ax, ay = pts[bi * 2 - 1], pts[bi * 2]
    local cx, cy = ax + (pts[bi * 2 + 1] - ax) * bt, ay + (pts[bi * 2 + 2] - ay) * bt
    local n, left = 1, TRAIL_AHEAD
    xs[1], ys[1], ds[1] = cx, cy, false
    if widths then curbAt(w, cx, cy, pts[bi * 2 + 1] - ax, pts[bi * 2 + 2] - ay, widths[bi]) end
    for i = bi + 1, np do
        local nx, ny = pts[i * 2 - 1], pts[i * 2]
        local dx, dy = nx - cx, ny - cy
        local len = math.sqrt(dx * dx + dy * dy)
        n = n + 1
        if len >= left then
            local k = len > 0 and left / len or 0
            xs[n], ys[n], ds[n] = cx + dx * k, cy + dy * k, false
            if widths then curbAt(w, xs[n], ys[n], dx, dy, widths[i - 1]) end
            break
        end
        xs[n], ys[n], ds[n] = nx, ny, false
        if widths then
            -- 折點用出去那段的法向與寬度；終點沒有下一段，用進來那段
            if i < np then
                curbAt(w, nx, ny, pts[i * 2 + 1] - nx, pts[i * 2 + 2] - ny, widths[i])
            else
                curbAt(w, nx, ny, dx, dy, widths[i - 1])
            end
        end
        left, cx, cy = left - len, nx, ny
    end
    local z = vehicle:getZ()
    trailZ[slot], trailWidth[slot], trailN[slot] = z - z % 1, width, n
end

-- 沒有 session 時 FSD 卡片的障礙（1025a）：FSD 卡片展開時 MDADFSD.update（約 10 Hz）每次都呼叫，把附近的殭屍、玩家、
-- 動物與車輛寫進 world 槽（近→遠，各取前 SCENE_ZOM_MAX／Sensor.SCENE_VEH_MAX）。只走引擎現成清單——殭屍
-- IsoCell.getZombieList（活 ArrayList）、車輛 IsoCell.getVehicles（Set）、動物 IsoCell.getAnimals（Java 端過濾 objectList
-- 回新 LinkedList）、MP 線上玩家 getOnlinePlayers——不逐格掃（單格查詢約 6µs，sensor.md）。
-- 一輪分好幾拍做，每拍有上限：殭屍每拍最多 PASSIVE_SLICE 隻（成本隨載入的殭屍數線性長，殭屍群實測每隻約 1.3µs），看完殭屍
-- 才收動物／玩家，車輛另一拍（固定約 0.1 ms），最後一拍才整份發布；上一輪開始滿 PASSIVE_MS 才開新的一輪。殭屍越多一輪越久、
-- 卡片上的位置越舊，但每拍與每秒的成本都有上限。中斷超過 PASSIVE_STALE_MS（自駕、收起卡片）就從頭來。
-- 範圍＝卡片畫得到的自車座標 y∈[PASSIVE_BACK, PASSIVE_FAR]、|x|≤PASSIVE_SIDE、同一層，自車位姿每拍重讀。
-- 屍體與路面帶要逐格掃，被動不做。清單在模擬端增刪（拍與拍之間索引會位移，偶爾漏看或重複一隻，只影響顯示）；
-- 每拍包 pcall，丟錯＝本輪作廢、卡片 0 筆，下一拍重來。
local PASSIVE_BACK, PASSIVE_FAR, PASSIVE_SIDE = -6, 54, 24
local PASSIVE_MS, PASSIVE_SLICE, PASSIVE_STALE_MS = 250, 80, 1000
local passive = {}
for i = 1, MAX_PLAYERS do
    passive[i] = { stage = nil, zi = 0, zn = 0, at = 0, nextAt = 0, zb = { d = {}, x = {}, y = {}, k = {} },
        vb = { d = {}, x = {}, y = {}, k = {} } } -- vb.k＝車輛物件，發布完即清
end
local vehScratch = { wScN = 0, wScX = {}, wScY = {}, wScFx = {}, wScFy = {}, wScHL = {}, wScHW = {}, wScStill = {} }
local pox, poy, poz, pfx, pfy = 0, 0, 0, 0, 1
local passiveFwd = nil

-- 在掃描框內＝回到自車的平方距離，否則 nil（rx,ry＝(−fy, fx)，同 MDAD_Scene）。
local function boxD2(wx, wy)
    local dx, dy = wx - pox, wy - poy
    local ey = dx * pfx + dy * pfy
    if ey < PASSIVE_BACK or ey > PASSIVE_FAR then return nil end
    local ex = pfx * dy - pfy * dx
    if ex < -PASSIVE_SIDE or ex > PASSIVE_SIDE then return nil end
    return dx * dx + dy * dy
end

-- 依距離插入排序、只留最近 cap 筆（滿了就擠掉最遠的）。回新筆數。
local function keepNear(b, n, cap, d, x, y, k)
    local bd = b.d
    if n >= cap then
        if d >= bd[n] then return n end
    else
        n = n + 1
    end
    local i = n
    while i > 1 and bd[i - 1] > d do
        bd[i], b.x[i], b.y[i], b.k[i] = bd[i - 1], b.x[i - 1], b.y[i - 1], b.k[i - 1]
        i = i - 1
    end
    bd[i], b.x[i], b.y[i], b.k[i] = d, x, y, k
    return n
end

local function sameFloor(m)
    local dz = m:getZ() - poz
    return dz > -1 and dz < 1
end

-- softKindOf 判種類（死亡、被抱著、在車上＝nil）；players 是 Java List。
local function scanSoft(b, vehicle, list, zn, useIterator)
    if list == nil then return zn end
    local kindOf = MDADSensor.softKindOf
    if useIterator then
        local it = list:iterator()
        while it:hasNext() do
            local m = it:next()
            local d = boxD2(m:getX(), m:getY())
            if d and sameFloor(m) then
                local k = kindOf(m, vehicle)
                if k then zn = keepNear(b, zn, SCENE_ZOM_MAX, d, m:getX(), m:getY(), k) end
            end
        end
        return zn
    end
    for i = 1, list:size() do
        local m = list:get(i - 1)
        local d = m and boxD2(m:getX(), m:getY())
        if d and sameFloor(m) then
            local k = kindOf(m, vehicle)
            if k then zn = keepNear(b, zn, SCENE_ZOM_MAX, d, m:getX(), m:getY(), k) end
        end
    end
    return zn
end

-- 一拍：stage "zom" 看下一段殭屍（看完再收動物／玩家，轉 "veh"）；stage "veh" 收車輛並整份發布。
local function passiveStep(st, w, vehicle, cell)
    local b = st.zb
    if st.stage == "zom" then
        local list = cell:getZombieList()
        local n = list:size()
        local last = st.zi + PASSIVE_SLICE
        if last > n then last = n end
        local zn = st.zn
        for i = st.zi + 1, last do
            local m = list:get(i - 1)
            if m then
                local x, y = m:getX(), m:getY()
                local d = boxD2(x, y)
                if d and (zn < SCENE_ZOM_MAX or d < b.d[zn]) and sameFloor(m) then
                    zn = keepNear(b, zn, SCENE_ZOM_MAX, d, x, y, "zombie")
                end
            end
        end
        st.zi = last
        if last >= n then
            zn = scanSoft(b, vehicle, cell:getAnimals(), zn, true)
            if isClient() then zn = scanSoft(b, vehicle, getOnlinePlayers(), zn, false) end
            st.stage = "veh"
        end
        st.zn = zn
        return
    end
    local vb, cap, vn = st.vb, MDADSensor.SCENE_VEH_MAX, 0
    local towing = vehicle:getVehicleTowing()
    local it = cell:getVehicles():iterator()
    while it:hasNext() do
        local v = it:next()
        if v ~= vehicle and v ~= towing then
            local x, y = v:getX(), v:getY()
            local d = boxD2(x, y)
            if d then vn = keepNear(vb, vn, cap, d, x, y, v) end
        end
    end
    local sc = vehScratch
    sc.wScN = 0
    for i = 1, vn do
        local v = vb.k[i]
        local kmh = v:getCurrentSpeedKmHour()
        local still = kmh > -1 and kmh < 1
        if still then
            -- 42.22 起 MP 下沒駕駛、由別的客戶端模擬的車（召喚車、別人拖的掛車）車速讀 0，線速度照插值更新：
            -- 同 MDADSensor 靜止判定例外①，線速度 ≥1 m/s 就不算停著
            local vx, vz = MDADSensor.vehVelocity(v)
            still = vx == nil or vx * vx + vz * vz < MDADSensor.VEL_KNOWN2
        end
        MDADSensor.pushSceneVeh(sc, v, vb.x[i], vb.y[i], still)
    end
    for i = 1, st.zn do
        w.zX[i], w.zY[i], w.zK[i], w.zB[i] = b.x[i], b.y[i], b.k[i], false
    end
    w.zN = st.zn
    for i = 1, sc.wScN do
        w.vX[i], w.vY[i], w.vFx[i], w.vFy[i] = sc.wScX[i], sc.wScY[i], sc.wScFx[i], sc.wScFy[i]
        w.vHL[i], w.vHW[i], w.vStill[i] = sc.wScHL[i], sc.wScHW[i], sc.wScStill[i]
    end
    w.vN = sc.wScN
    st.stage = nil
end

function MDADOverlay.scanPassive(playerNum, vehicle, now)
    local slot = slotOf(playerNum)
    if not slot then return end
    local st, w = passive[slot], world[slot]
    if st.stage and now - st.at > PASSIVE_STALE_MS then st.stage = nil end
    if not st.stage then
        if now < st.nextAt then return end
        st.stage, st.zi, st.zn, st.nextAt = "zom", 0, 0, now + PASSIVE_MS
    end
    st.at = now
    local cell = getCell()
    if vehicle == nil or cell == nil or type(MDADSensor) ~= "table" then
        st.stage, w.zN, w.vN = nil, 0, 0
        return
    end
    passiveFwd = passiveFwd or Vector3f.new()
    local f = vehicle:getForwardVector(passiveFwd)
    local fx, fy = f:x(), f:z()
    local len = math.sqrt(fx * fx + fy * fy)
    if not (len > 1e-3) then return end
    pfx, pfy = fx / len, fy / len
    pox, poy, poz = vehicle:getX(), vehicle:getY(), vehicle:getZ()
    if not pcall(passiveStep, st, w, vehicle, cell) then st.stage, w.zN, w.vN = nil, 0, 0 end
    if not st.stage then
        local vk = st.vb.k
        for i = 1, MDADSensor.SCENE_VEH_MAX do vk[i] = nil end
    end
end

-- FSD 卡片場景來源（world 槽）：路緣、軟目標與車輛換成世界座標。zomS／zomL 與 roadLo／roadHi 是相對 nav 中心線的
-- (弧長, 橫向)，橫向正＝行進方向右側（同 edgeAt）；索引從追線段 idx0（fstate.idx）起、沿用上一點（掃描近→遠，lineAt
-- 單調前進）——從 1 起找會在長路線後段每輪線性走完前綴（smoke late-index 斷言）。
-- 路緣先用感測路面帶；帶兩緣都要在掃描帶內才成立（寬路常是 nil，Sensor finishRound），這時退用該段路線寬度
-- （profile.segWidth＝streets.xml，中心線 ±寬/2；0＝v2/v3 不知道，該點不畫）。
local function fillWorld(w, profile, sen, sFrom, sTo, idx0)
    local lo, hi, sEnd = sen.roadLo, sen.roadHi, sen.scanEndS
    local band = type(lo) == "number" and type(hi) == "number"
    local widths = profile.segWidth
    if type(sEnd) == "number" and (band or type(widths) == "table") then
        if sEnd > sTo then sEnd = sTo end
        local n, sPos, idx = 0, sFrom, idx0
        while sPos <= sEnd do
            local x, y, h
            x, y, h, idx = lineAt(profile, sPos, idx)
            if not band then
                local sw = widths[idx]
                hi = type(sw) == "number" and sw > 0 and sw * 0.5 or nil
                lo = hi and -hi
            end
            if lo then
                local nx, ny = -sin(h), cos(h)
                n = n + 1
                w.rLX[n], w.rLY[n], w.rRX[n], w.rRY[n] = x + nx * lo, y + ny * lo, x + nx * hi, y + ny * hi
            end
            sPos = sPos + SCENE_ROAD_STEP
        end
        w.rN = n
    end
    local zn = sen.zomN
    if type(zn) == "number" and zn > 0 then
        if zn > SCENE_ZOM_MAX then zn = SCENE_ZOM_MAX end
        local idx = idx0
        for i = 1, zn do
            local x, y, h
            x, y, h, idx = lineAt(profile, sen.zomS[i], idx)
            local l = sen.zomL[i]
            w.zX[i], w.zY[i] = x - sin(h) * l, y + cos(h) * l
            w.zK[i] = sen.zomKind[i]
            w.zB[i] = l >= -3 and l <= 3 -- Sensor SLOW_BAND_HALF（帶偏移 bandBias 略：只決定顏色）
        end
        w.zN = zn
    end
    local vn = sen.scN
    if type(vn) == "number" and vn > 0 then
        for i = 1, vn do
            w.vX[i], w.vY[i], w.vFx[i], w.vFy[i] = sen.scX[i], sen.scY[i], sen.scFx[i], sen.scFy[i]
            w.vHL[i], w.vHW[i], w.vStill[i] = sen.scHL[i], sen.scHW[i], sen.scStill[i]
        end
        w.vN = vn
    end
end

-- 每輪掃描完成更新軌跡快取與 FSD 場景來源；debugOn 只控制額外 markers，不控制一般線。
function MDADOverlay.update(playerNum, s, vehicle, cell, debugOn)
    local slot = slotOf(playerNum)
    if not slot then return end
    clearMarkers(playerNum)
    clearSlot(slot)
    if vehicle == nil then return end
    local profile = s.profile
    if type(profile) ~= "table" or profile.ready ~= true then return end
    local z = vehicle:getZ()
    z = z - z % 1

    local showTrajectory, width = trajectoryOptions()
    trailWidth[slot], trailShow[slot] = width, showTrajectory
    local sFrom = s.lastSNow
    if type(sFrom) ~= "number" then sFrom = 0 end
    local sTo = sFrom + TRAIL_AHEAD
    if sTo > profile.length then sTo = profile.length end
    local xs, ys, ds = trailX[slot], trailY[slot], trailDodge[slot]
    local n = 0
    local sPos = sFrom
    local segIdx = s.fstate.idx
    while sPos <= sTo do
        local x, y, dodging
        x, y, dodging, segIdx = trailPoint(profile, s.fstate, sPos, segIdx)
        n = n + 1
        xs[n], ys[n], ds[n] = x, y, dodging
        sPos = sPos + TRAIL_STEP
    end
    if n == 1 and sTo > sFrom then
        local x, y, dodging = trailPoint(profile, s.fstate, sTo, segIdx)
        n = 2
        xs[n], ys[n], ds[n] = x, y, dodging
    end
    trailZ[slot] = z
    trailN[slot] = n
    local sen = s.sensor
    if type(sen) == "table" and sen.ready == true then fillWorld(world[slot], profile, sen, sFrom, sTo, s.fstate.idx) end

    if debugOn ~= true or type(getWorldMarkers) ~= "function" or cell == nil then return end

    -- ① 感知快照的硬障礙（世界座標現成；只畫前 HARD_MAX_SHOW 顆）
    local sen = s.sensor
    if type(sen) == "table" and sen.ready == true then
        local nShow = sen.hardN
        if nShow > HARD_MAX_SHOW then nShow = HARD_MAX_SHOW end
        for i = 1, nShow do
            local r = sen.hardR[i] or 0.7
            put(slot, cell, sen.hardX[i], sen.hardY[i], z, 1.0, 0.25, 0.2, r + 0.4)
        end

        -- ①b 橙圈＝格級幾何命中且判為行進中的最近前車錨。
        local va = sen.vehAheadS
        if type(va) == "number" then
            local vx2, vy2 = edgeAt(profile, va, 0)
            put(slot, cell, vx2, vy2, z, 1.0, 0.55, 0.1, 1.2)
        end

        -- ② 路面帶邊界；nil＝樣本不足／歧義，不畫。
        local lo, hi2 = sen.roadLo, sen.roadHi
        if type(lo) == "number" and type(hi2) == "number" then
            local sEdge = sen.scanS
            local sEnd = sen.scanEndS
            while sEdge <= sEnd do
                local xL, yL = edgeAt(profile, sEdge, lo)
                local xR, yR = edgeAt(profile, sEdge, hi2)
                put(slot, cell, xL, yL, z, 0.3, 1.0, 0.4, ROAD_SIZE)
                put(slot, cell, xR, yR, z, 0.3, 1.0, 0.4, ROAD_SIZE)
                sEdge = sEdge + ROAD_STEP
            end
        end
    end
end

Events.OnPostRender.Add(MDADOverlay.render)
