-- test_upload.lua — 伺服器診斷上傳：client/MDAD_Upload.lua＋server/MDAD_UploadServer.lua
-- 以真程式碼跑（假 PZ 全域；sendClientCommand 直接轉給伺服器模組，模擬網路）。
-- 執行：lua scripts/test_upload.lua（repo 根目錄）

local MEDIA = "MOD/MinidoracatAutoDriveFor42/Contents/mods/MinidoracatAutoDriveFor42/42/media/lua/"

local assertions, failures, scenarios = 0, 0, 0
local function check(ok, label)
    assertions = assertions + 1
    if not ok then
        failures = failures + 1
        print("  [FAIL] " .. label)
    end
end
local function checkEq(a, b, label)
    check(a == b, label .. " (got " .. tostring(a) .. ", want " .. tostring(b) .. ")")
end
local function scenario(title)
    scenarios = scenarios + 1
    print("scenario " .. scenarios .. ": " .. title)
end

-- ---------------------------------------------------------------- 假 PZ 全域
local files = {}
local nowMs = 1000000
local client = true
local sandbox = { DiagnosticsUpload = true, DiagnosticsUploadMaxMB = 2048 }
local share = true
local halos = {}
local sent = {}           -- 每一塊的 { at, args }
local netHold = nil       -- 非 nil：網路先扣住（情境自己決定何時、以什麼節奏送到伺服器）
local serverUser = "玩家/One:?"

function getTimestampMs() return nowMs end
function isClient() return client end
function isServer() return false end
function getText(k) return k end
function getMyDocumentFolder() return "C:/Zomboid" end
function getFileSeparator() return "/" end
-- 42.23 起只走 ModStorage。一般情境＝沒有舊根的乾淨安裝；雙根案例另用 storage_fixture。
-- 主 chunk 的 local 已滿（Lua 200），假 store 收成一張表。
function fileExists(path)
    local private = "C:/Zomboid/mod_storage/minidoracatautodrivefor42/"
    if path:sub(1, #private) == private then return files[path:sub(#private + 1)] ~= nil end
    return false
end

-- 測試只接受這幾種副檔名（原 42.22 白名單），其餘回 nil；用來演寫入被拒。
local store = { ext = { ini = true, cfg = true, txt = true, log = true, json = true } }
function store.open(path, append)
    if not store.ext[string.match(path, "%.(%w+)$") or ""] then return nil end
    if not append or files[path] == nil then files[path] = "" end
    return {
        write = function(_, s) files[path] = files[path] .. s end,
        close = function() end,
    }
end
function store:reader(path)
    local content = files[path]
    if content == nil then return nil end
    local pos, mark = 1
    return {
        mark = function() mark = pos end,
        reset = function() pos = mark end,
        skip = function(_, n) local len = math.min(n, #content - pos + 1); pos = pos + len; return len end,
        read = function() local c = content:byte(pos); pos = pos + 1; return c or -1 end,
        readLine = function()
            if pos > #content then return nil end
            local i = string.find(content, "\n", pos, true)
            local line
            if i then line = string.sub(content, pos, i - 1); pos = i + 1
            else line = string.sub(content, pos); pos = #content + 1 end
            return line
        end,
        close = function() end,
    }
end

function store:writer(path) return store.open(path, false) end
function store:appender(path) return store.open(path, true) end
function getModStorage(id)
    assert(id == "MinidoracatAutoDriveFor42")
    return store
end
local player0 = { getUsername = function() return serverUser end, getOnlineID = function() return 0 end }
function getSpecificPlayer(pn) if pn == 0 then return player0 end return nil end
HaloTextHelper = {
    addText = function(_, t) halos[#halos + 1] = t end,
    addGoodText = function(_, t) halos[#halos + 1] = t end,
    addBadText = function(_, t) halos[#halos + 1] = t end,
}

local handlers = {}
Events = setmetatable({}, { __index = function(t, k)
    local e = { Add = function(fn) handlers[k] = handlers[k] or {}; handlers[k][#handlers[k] + 1] = fn end }
    rawset(t, k, e)
    return e
end })
local function fire(name)
    local list = handlers[name] or {}
    for i = 1, #list do list[i]() end
end

function require() end

MDAD = {
    MOD_ID = "MinidoracatAutoDriveFor42",
    BUILD = "test-build",
    Drive = { REV = "0924t", isActive = function() return activeDrive end },
    HUD = {
        telemetryEnabled = function() return false end,
        shareDiagnostics = function() return share end,
    },
}
activeDrive = false
function MDAD.sandbox(name, default)
    local v = sandbox[name]
    if v == nil then return default end
    return v
end
MDAD.CMD_DIAG_UPLOAD = "DiagUpload"

local function copy(t)
    local o = {}
    for k, v in pairs(t) do o[k] = v end
    return o
end

-- 網路：客戶端送出的表逐欄複製後交給伺服器（TableNetworkUtils 只傳字串／數字／布林）
function sendClientCommand(player, module, command, args)
    checkEq(module, MDAD.MOD_ID, "module id")
    checkEq(command, MDAD.CMD_DIAG_UPLOAD, "command")
    sent[#sent + 1] = { at = nowMs, args = copy(args) }
    if netHold then netHold[#netHold + 1] = copy(args); return end
    MDADUploadServer.receive(player0, copy(args))
end

local function loadFile(rel)
    local fn, err = loadfile(MEDIA .. rel)
    if not fn then error(err) end
    fn()
end

client = false
loadFile("shared/MDAD_Storage.lua")
loadFile("server/MDAD_UploadServer.lua")
client = true
loadFile("client/MDAD_Diagnostics.lua")
loadFile("client/MDAD_Upload.lua")
local D, U, S = MDADDiagnostics, MDADUpload, MDADUploadServer

-- ---------------------------------------------------------------- 輔助
local profile = { scriptName = "Base.CarNormal", mass = 1200, halfW = 0.9, halfL = 2.3 }
local x = 100

local function sample(opts)
    opts = opts or {}
    x = x + (opts.speed or 30) / 3.6 * 0.2
    local phys = opts.phys or { capReason = opts.cap or "profile", frameMs = 16 }
    return D.sample(0, nowMs, x, 200, opts.heading or 0, opts.speed or 30, opts.target or 40, 500, opts.lat or 0.1,
        0.02, 0.1, 0, opts.mode or "follow", 3, true, opts.sensor, false,
        "clear", opts.rs or 10, nil, nil, nil, 0, nil, nil, 5,
        opts.blocked == true, false, false, false, false, phys,
        1, 1, 0, "ok", 0, false, nil, nil, 0, 0, 2.0, 2.0, opts.contact == true, nil, nil)
end

-- 以 200ms 取樣推進 ms；每 100ms 也跑一次上傳節奏
local function drive(ms, opts)
    local stop = nowMs + ms
    while nowMs < stop do
        nowMs = nowMs + 100
        U.tick()
        if nowMs % 200 == 0 then sample(opts) end
    end
end

local function pump(ms)
    local stop = nowMs + ms
    while nowMs < stop do
        nowMs = nowMs + 100
        U.tick()
    end
end

local ROOT = "MinidoracatAutoDrive/Uploads/"
local function folderPath() return ROOT .. "玩家_One__/" end

local function indexRows(kind)
    local out = {}
    local content = files[ROOT .. "index.txt"] or ""
    for line in string.gmatch(content, "[^\n]+") do
        if string.sub(line, 1, 2) == (kind or "C") .. "\t" then out[#out + 1] = line end
    end
    return out
end

local function field(row, n)
    local i = 0
    for v in string.gmatch(row .. "\t", "([^\t]*)\t") do
        i = i + 1
        if i == n then return v end
    end
end

local function count(s, needle)
    local n, pos = 0, 1
    while true do
        local i = string.find(s or "", needle, pos, true)
        if not i then return n end
        n, pos = n + 1, i + 1
    end
end

local function start()
    nowMs = math.floor(nowMs / 200) * 200
    return D.start(0, nil, profile)
end

-- ================================================================ 情境
scenario("off paths: sandbox off / opt-out / single-player never record or send")
sandbox.DiagnosticsUpload = false
checkEq(start(), false, "sandbox off: no session")
sandbox.DiagnosticsUpload = true
share = false
checkEq(start(), false, "opt-out: no session")
share = true
local liveShare = MDAD.HUD.shareDiagnostics
MDAD.HUD.shareDiagnostics = function() error("option read failed") end
checkEq(start(), false, "unreadable share option counts as opted out: no session")
MDAD.HUD.shareDiagnostics = liveShare
client = false
checkEq(start(), false, "single-player: no session")
client = true
checkEq(#sent, 0, "nothing sent")
local fileCount = 0
for _ in pairs(files) do fileCount = fileCount + 1 end
checkEq(fileCount, 0, "no file IO on client or server")

scenario("contact clip: header + route + pre-window + post; chunked and paced; one notice")
checkEq(start(), true, "upload session starts without local telemetry")
checkEq(#halos, 1, "first drive shows the participation notice")
D.event(0, "route", { phase = "cutover", src = "1,2;3,4", srcW = "5", srcS = "asphalt" })
D.event(0, "dyn", { phase = "dirty", why = "key" })
drive(40000)
D.event(0, "replan", { phase = "x" })
local tContact = nowMs + 200
drive(200, { contact = true })
drive(4000)
checkEq(#sent, 0, "still inside post window: nothing sent")
drive(2000)
pump(60000)
local clipRows = indexRows("C")
checkEq(#clipRows, 1, "one clip indexed")
local row = clipRows[1] or ""
checkEq(field(row, 7), "contact", "kind contact")
checkEq(field(row, 8), "2", "priority 2")
checkEq(field(row, 14), serverUser, "user column is the actor")
local clip = files[folderPath() .. "clip-01.log"] or ""
checkEq(tonumber(field(row, 6)), #clip, "indexed bytes match file")
check(string.find(clip, '^{"t":"clip"') ~= nil, "clip starts with meta line")
checkEq(count(clip, '"t":"h"'), 1, "header included once")
checkEq(count(clip, '"src":"1,2;3,4"'), 1, "route source included once")
checkEq(count(clip, '"n":"dyn"'), 1, "whole-drive event before window kept")
checkEq(count(clip, '"n":"replan"'), 1, "replan only inside the window")
-- 1110c：片段裡的列不照時間排（離觸發近的先送），窗的範圍看最小／最大 ts
local firstTs, lastTs = nil, nil
for ts in string.gmatch(clip, '{"t":"s","ts":(%d+)') do
    ts = tonumber(ts)
    if not firstTs or ts < firstTs then firstTs = ts end
    if not lastTs or ts > lastTs then lastTs = ts end
end
check(firstTs and firstTs >= tContact - U.PRE_MS and firstTs <= tContact - U.PRE_MS + 200,
    "pre window starts 30s before the contact")
check(lastTs and lastTs >= tContact + 5000, "post window continues after the contact")
local maxChunk, minGap = 0, 1e9
for i = 1, #sent do
    local d = sent[i].args.data or ""
    if #d > maxChunk then maxChunk = #d end
    if i > 1 then
        local gap = sent[i].at - sent[i - 1].at
        if gap < minGap then minGap = gap end
    end
end
check(maxChunk <= U.CHUNK, "every chunk <= 10000 chars (32767-byte string limit)")
check(#sent > 1, "clip spans several chunks")
check(minGap >= 500, "at most one packet per 500ms")
D.stop(0, "arrive")
pump(5000)
local sum = files[ROOT .. "summary-1.log"] or ""
checkEq(count(sum, '"t":"sum"'), 1, "summary written")
check(string.find(sum, '^{"srv":%d+,"u":"玩家/One:%?",') ~= nil, "server stamps time and actor")
check(string.find(sum, '"reason":"arrive"', 1, true) ~= nil, "summary keeps end reason")
check(string.find(sum, '"contact":1', 1, true) ~= nil, "summary counts contact")
check(string.find(sum, '"veh":"Base.CarNormal"', 1, true) ~= nil, "summary keeps vehicle")

scenario("takeover: clip only when an anomaly happened in the last 10s")
local before = #indexRows("C")
start()
drive(5000)
D.stop(0, "takeover")
pump(10000)
checkEq(#indexRows("C"), before, "calm takeover: summary only")
start()
drive(4000, { blocked = true })
drive(2000)
D.stop(0, "takeover")
pump(60000)
checkEq(#indexRows("C"), before + 1, "takeover after blocked: clip")
checkEq(field(indexRows("C")[before + 1] or "", 7), "takeover", "kind takeover")
-- 1008：takeover phase=resume（讓位恢復）不是接手：異常後 10 秒內恢復也不開 takeover 片段（只有 phase=yield 會）
nowMs = nowMs + 3600000 -- 跨過同 kind 冷卻與每小時上限
before = #indexRows("C")
start()
drive(4000, { blocked = true })
drive(2000)
D.event(0, "takeover", { phase = "resume", ms = 2000 })
drive(2000)
D.stop(0, "button")
pump(60000)
checkEq(#indexRows("C"), before, "takeover resume after blocked: no takeover clip")

scenario("slow retarget braking is not an incident")
nowMs = nowMs + 3600000
before = #indexRows("C")
start()
drive(3000, { speed = 6, target = 0, phys = { forceBrakeLeft = 900, forceBrakeWhy = "retarget" } })
D.event(0, "takeover", { phase = "yield", key = "steer" })
D.stop(0, "button")
pump(60000)
checkEq(#indexRows("C"), before, "retarget must not spend a brake clip")

scenario("stuck handback and expected braking")
before = #indexRows("C")
start()
drive(3000, { phys = { forceBrakeLeft = 900, forceBrakeWhy = "arrive" } })
drive(3000)
D.stop(0, "UI_MinidoracatAutoDrive_StopStuck")
pump(60000)
checkEq(#indexRows("C"), before + 1, "arrive brake is not an incident; stuck is")
local stuckRow = indexRows("C")[before + 1] or ""
checkEq(field(stuckRow, 7), "stuck", "kind stuck")
checkEq(field(stuckRow, 8), "1", "priority 1")
-- 2026-09-27：拖掛終局（脫開／需要調頭／轉角過不去）也要留片段，否則 TrailerLost 無從定罪
nowMs = nowMs + 3600000 -- 跨過每小時上限
before = #indexRows("C")
start()
drive(3000)
D.stop(0, "UI_MinidoracatAutoDrive_TrailerLost")
pump(60000)
checkEq(#indexRows("C"), before + 1, "trailer lost handback: clip")
local trailerRow = indexRows("C")[before + 1] or ""
checkEq(field(trailerRow, 7), "trailer", "kind trailer")
checkEq(field(trailerRow, 8), "2", "trailer priority 2")
-- 1006：行程模式的交還（TripLost：行程中目標消失、行程 API 失敗）也留片段——單站同義的 LostRoute 是 route，
-- 歸同一類（不新增 kind、伺服器 KINDS 不動）。違規證明：STOP_KIND 拿掉 TripLost＝紅。
nowMs = nowMs + 3600000
before = #indexRows("C")
start()
drive(3000)
D.stop(0, "UI_MinidoracatAutoDrive_TripLost")
pump(60000)
checkEq(#indexRows("C"), before + 1, "trip lost handback: clip")
local tripRow = indexRows("C")[before + 1] or ""
checkEq(field(tripRow, 7), "route", "trip lost files under kind route (same as LostRoute)")
checkEq(field(tripRow, 8), "3", "trip lost priority 3")
-- 1218 終點到不了（Driver Drive.KEY_END_STOP：終點窗內的調頭迴圈交還）：同 StopStuck 留 stuck 片段（不新增 kind、伺服器
-- KINDS 不動）。違規證明：STOP_KIND 拿掉 StopEndUnreachable＝紅。
nowMs = nowMs + 3600000
before = #indexRows("C")
start()
drive(3000)
D.stop(0, "UI_MinidoracatAutoDrive_StopEndUnreachable")
pump(60000)
checkEq(#indexRows("C"), before + 1, "end unreachable handback: clip")
local endRow = indexRows("C")[before + 1] or ""
checkEq(field(endRow, 7), "stuck", "end unreachable files under kind stuck")
checkEq(field(endRow, 8), "1", "end unreachable priority 1")
-- 1004b：改道請求（不論成敗）留片段，事前窗看得到判堵與寬帶判定（判斷是否太早改道）；交還前沒問的 skip 不留。
-- 違規證明：拿掉 Upload 的 detour 觸發＝第一條紅；skip 也觸發＝第二條紅。
nowMs = nowMs + 3600000
before = #indexRows("C")
start()
drive(3000, { blocked = true })
D.event(0, "detour", { phase = "skip", why = "off" })
drive(3000)
D.stop(0, "button")
pump(60000)
checkEq(#indexRows("C"), before, "detour skip (option off): no clip")
start()
drive(3000, { blocked = true })
D.event(0, "detour", { phase = "auto", why = "noroad", ms = 12000 })
drive(3000)
D.stop(0, "button")
pump(60000)
checkEq(#indexRows("C"), before + 1, "auto detour request: clip")
local detourRow = indexRows("C")[before + 1] or ""
checkEq(field(detourRow, 7), "detour", "kind detour")
checkEq(field(detourRow, 8), "3", "detour priority 3")

scenario("near-standstill brake is not an incident")
before = #indexRows("C")
start()
-- 0924b 正式服：回線待命在 0-1 km/h 觸發的一秒煞車也被收成急煞片段
drive(1000, { speed = 0.5, phys = { forceBrakeLeft = 900, forceBrakeWhy = "return" } })
drive(1000, { speed = 0.5 })
D.stop(0, "button")
pump(60000)
checkEq(#indexRows("C"), before, "standstill return brake: no clip")
start()
drive(1000, { speed = 20, phys = { forceBrakeLeft = 900, forceBrakeWhy = "return" } })
drive(1000)
D.stop(0, "button")
pump(60000)
checkEq(#indexRows("C"), before + 1, "moving return brake: clip")

scenario("per-drive cap and same-kind cooldown")
nowMs = nowMs + 3600000
before = #indexRows("C")
start()
for _ = 1, 3 do
    drive(200, { contact = true })
    drive(6000)
end
D.stop(0, "arrive")
pump(120000)
checkEq(#indexRows("C"), before + 1, "repeat contacts inside 60s cooldown: one clip")

-- 0928a 摘要補欄位：起步越野接線長、前方區域未載入等待（次數／毫秒）、自轉次數（|yaw|>3 上升緣、<1.5 才
-- 重新武裝）、有未載入前緣的毫秒。違規證明：拿掉 spinArmed 重新武裝＝同一次自轉被數兩次（spin 3）紅。
scenario("0928a summary: approach, area wait, spins, unloaded front")
nowMs = nowMs + 3600000
start()
D.event(0, "route", { phase = "ready", approach = 12.34 })
local function ph(extra)
    local t = { capReason = "profile", frameMs = 16 }
    for k, v in pairs(extra) do t[k] = v end
    return { phys = t }
end
drive(1000, ph({ areaWait = true }))
drive(600)
drive(400, ph({ areaWait = true }))
drive(400, ph({ yawRate = 4 }))
drive(400, ph({ yawRate = 2 }))    -- 仍 >1.5：同一次自轉
drive(400, ph({ yawRate = -5 }))   -- 還沒重新武裝：不算新的一次
drive(400, ph({ yawRate = 0.5 }))  -- 重新武裝
drive(400, ph({ yawRate = -3.5 })) -- 第二次
drive(1000, ph({ unloadedS = 40 }))
D.stop(0, "arrive")
pump(5000)
local sumAll = files[ROOT .. "summary-1.log"] or ""
local lastSum = nil
for line in string.gmatch(sumAll, "[^\n]+") do lastSum = line end
lastSum = lastSum or ""
check(string.find(lastSum, '"apr":12.3', 1, true) ~= nil, "summary keeps approach length")
-- 第一筆取樣沒有前一筆可差分（dt 0）：第一段 5 筆只記 800ms，第二段 400ms
check(string.find(lastSum, '"aw":2,"awMs":1200', 1, true) ~= nil,
    "area wait: two episodes, 1200ms (got " .. tostring(string.match(lastSum, '"aw":[^,]*,"awMs":[^,]*')) .. ")")
check(string.find(lastSum, '"spin":2,', 1, true) ~= nil, "spins counted on rising edge with re-arm")
check(string.find(lastSum, '"unlMs":1000', 1, true) ~= nil, "unloaded-front time accumulated")

-- 0929c 摘要：卡頓降速（Driver.updateLowFps 遲滯後的狀態，經 phys.lowFps 帶進每筆取樣）的進入次數與毫秒。
-- 正式服 0.13.1 的 805 趟有 149 趟出現過卡頓降速，舊摘要只有 on／off 事件合計次數，量不到被幀率壓速多久。
-- 違規證明：拿掉上升緣判斷＝每筆都算一次（lf 5）紅。
scenario("0929c summary: low-FPS slowdown episodes and time")
nowMs = nowMs + 3600000
start()
drive(600)
drive(600, ph({ lowFps = true }))
drive(400)
drive(400, ph({ lowFps = true }))
D.stop(0, "arrive")
pump(5000)
sumAll = files[ROOT .. "summary-1.log"] or ""
for line in string.gmatch(sumAll, "[^\n]+") do lastSum = line end
check(string.find(lastSum, '"lf":2,"lfMs":1000', 1, true) ~= nil,
    "low-FPS slowdown: two episodes, 1000ms (got " .. tostring(string.match(lastSum, '"lf":[^,]*,"lfMs":[^,]*')) .. ")")

-- 2026-10-01：片段檔頭帶出事當下的狀態（被截斷時第一塊仍看得到車速）；摘要帶目的地與起步航向（重跑用）；
-- 撞擊（減速度超過一秒鎖輪能給的）自成一類——0.16.0 兩車對撞只被記成「煞車」片段、摘要 contact 0。
-- 違規證明：拿掉撞擊判定＝kind／impact 紅；拿掉檔頭 at＝車速紅；門檻降到 10＝鎖輪也算撞擊紅。
scenario("1001a: impact clip, trigger-time state in the clip head, replay fields in the summary")
nowMs = nowMs + 3600000
before = #indexRows("C")
start()
D.event(0, "route", { phase = "ready", target = "8946.8,11645" })
drive(3000, { speed = 60, heading = 1.25 })
-- 一秒鎖輪 60→51.4 km/h／200ms＝12 m/s²：煞車，不是撞擊
drive(200, { speed = 51.4, phys = { capReason = "arrive", frameMs = 16, forceBrakeLeft = 900, forceBrakeWhy = "arrive" } })
drive(2400, { speed = 51.4 }) -- 隔過同一次撞擊的去重窗，鎖輪若被誤算會多一次
drive(200, { speed = 10, cap = "moving" }) -- 撞上：51→10 km/h／200ms
drive(200, { speed = 2 })
drive(6000, { speed = 0 })
D.stop(0, "arrive")
pump(120000)
checkEq(#indexRows("C"), before + 1, "impact makes a clip")
local impactRow = indexRows("C")[before + 1] or ""
checkEq(field(impactRow, 7), "impact", "kind impact")
checkEq(field(impactRow, 8), "2", "impact is as important as contact")
local impactClip = files[folderPath() .. "clip-" .. string.format("%02d", tonumber(field(impactRow, 5)) or 0) .. ".log"] or ""
local head = string.match(impactClip, "^[^\n]*") or ""
check(string.find(head, '"at":{"spd":10', 1, true) ~= nil, "clip head keeps the speed at the impact (" .. head .. ")")
check(string.find(head, '"cap":"moving"', 1, true) ~= nil, "clip head keeps the cap reason at the impact")
sumAll = files[ROOT .. "summary-1.log"] or ""
for line in string.gmatch(sumAll, "[^\n]+") do lastSum = line end
check(string.find(lastSum, '"impact":1', 1, true) ~= nil, "summary: one impact, the locked-wheel brake is not one")
check(string.find(lastSum, '"target":"8946.8,11645"', 1, true) ~= nil, "summary keeps the destination")
check(string.find(lastSum, '"h0":1.25', 1, true) ~= nil, "summary keeps the starting heading")

-- 1009：第一筆取樣前就交還（起步第一幀判堵交還之類）的趟，摘要起點／終點＝起步車位，不是 0。
-- 違規證明：D.start 不預填車位＝這條紅。
scenario("1009: a drive stopped before its first sample keeps the start position in the summary")
nowMs = math.floor((nowMs + 3600000) / 200) * 200
D.start(0, { getX = function() return 8946.5 end, getY = function() return 11645.25 end }, profile)
D.stop(0, "UI_MinidoracatAutoDrive_StopStuck")
pump(10000)
sumAll = files[ROOT .. "summary-1.log"] or ""
for line in string.gmatch(sumAll, "[^\n]+") do lastSum = line end
check(string.find(lastSum, '"x0":8946.5,"y0":11645.25,"x1":8946.5,"y1":11645.25', 1, true) ~= nil,
    "summary start/end = the car position, not 0 (" .. string.sub(lastSum, 1, 240) .. ")")

-- 2026-10-01：正式服 225 段有 11 段只收到前幾塊（檔長是 10000 的整數倍、index 沒有這一列），其中 8 段同趟
-- 摘要照樣收到＝客戶端送完了。網路重送／伺服器卡頓讓間隔 500ms 送出的塊同一刻到齊，舊的固定 250ms 節流
-- 丟掉後一塊，伺服器依序號放棄整段。違規證明：MDAD_Server 的 UPLOAD_BURST 改 1（＝固定間隔）即紅。
scenario("server throttle: chunks sent 500ms apart but delivered 8 at a time are all kept")
nowMs = nowMs + 3600000
client = false
MDAD.CMD_DEVICE, MDAD.CMD_USAGE = "Device", "Usage"
MDAD.CMD_NAV_USAGE, MDAD.CMD_RECIPE_RESCAN, MDAD.CMD_SUMMON = "NavUsage", "RecipeRescan", "Summon"
function MDAD.isFiniteInt(n) return type(n) == "number" and n * 0 == 0 and n % 1 == 0 end
loadFile("server/MDAD_Server.lua")
client = true
local onCmd = handlers.OnClientCommand[#handlers.OnClientCommand]
netHold = {}
before = #indexRows("C")
start()
drive(40000)
drive(200, { contact = true })
drive(6000)
D.stop(0, "arrive")
pump(120000)
local held = netHold
netHold = nil
check(#held >= 6, "clip spans several chunks (" .. #held .. ")")
local k = 1
while k <= #held do
    local b = 0
    while b < 8 and k <= #held do
        onCmd(MDAD.MOD_ID, MDAD.CMD_DIAG_UPLOAD, player0, held[k])
        k, b = k + 1, b + 1
    end
    nowMs = nowMs + 4000
end
checkEq(#indexRows("C"), before + 1, "clip indexed although chunks arrived 8 at a time")
local passed = 0
local realReceive = MDADUploadServer.receive
MDADUploadServer.receive = function() passed = passed + 1; return true end
for _ = 1, 20 do
    onCmd(MDAD.MOD_ID, MDAD.CMD_DIAG_UPLOAD, player0, { id = 1, q = 1, n = 1, k = "sum", data = "{}" })
end
MDADUploadServer.receive = realReceive
check(passed < 20, "a flood is still throttled (" .. passed .. " of 20 passed)")

scenario("server: sandbox off, bad chunks, out-of-order sequence")
local rejected = 0
local function rx(args) if not S.receive(player0, args) then rejected = rejected + 1 end end
sandbox.DiagnosticsUpload = false
rx({ id = 900, q = 1, n = 1, k = "sum", data = '{"t":"sum"}' })
sandbox.DiagnosticsUpload = true
rx({ id = 901, q = 1, n = 1, k = "sum", data = string.rep("x", S.CHUNK_MAX + 1) })
rx({ id = 902, q = 1, n = 2, k = "clip", len = 20, kind = "hack", pri = 1, data = "a" })
rx({ id = 903, q = 1, n = 3, k = "clip", len = 30, kind = "brake", pri = 4, data = "0123456789" })
rx({ id = 903, q = 3, n = 3, k = "clip", data = "0123456789" })
rx({ id = 903, q = 2, n = 3, k = "clip", data = "0123456789" })
rx({ id = 904, q = 1, n = 1, k = "clip", len = 5, kind = "brake", pri = 4, data = "0123456789" })
checkEq(rejected, 6, "sandbox-off, oversize, unknown kind, gap, orphan, over-declared rejected")

scenario("server: per-player 32 slots keep the most important")
S._reset()
for k in pairs(files) do if string.find(k, ROOT, 1, true) == 1 then files[k] = nil end end
local id = 1000
local function clipMsg(kind, pri)
    id = id + 1
    nowMs = nowMs + 1000
    local data = kind .. "-" .. id
    return S.receive(player0, { id = id, q = 1, n = 1, k = "clip", len = #data, kind = kind,
        pri = pri, data = data })
end
for _ = 1, 32 do clipMsg("brake", 4) end
check(clipMsg("stuck", 1), "stuck accepted when full")
local st = S._stats()
local fo = st.folders["玩家_One__"]
local kinds = { brake = 0, stuck = 0 }
local oldestBrakeGone = true
for slot = 1, 32 do
    local c = fo.slots[slot]
    kinds[c.kind] = kinds[c.kind] + 1
    if c.kind == "brake" and string.find(files[folderPath() .. "clip-" .. string.format("%02d", slot) .. ".log"], "brake%-1001") then
        oldestBrakeGone = false
    end
end
checkEq(kinds.stuck, 1, "stuck stored")
checkEq(kinds.brake, 31, "one brake replaced")
check(oldestBrakeGone, "the oldest low-priority clip was replaced")

scenario("server: global cap clears the oldest clip anywhere; restart rebuilds from index")
S.capOverride = 60
serverUser = "Second"
check(clipMsg("contact", 2), "second player's clip accepted")
st = S._stats()
check(st.total <= 60, "total within cap")
check(st.folders["Second"] and st.folders["Second"].slots[1] ~= nil, "new clip kept, old ones cleared")
serverUser = "玩家/One:?"
local liveBefore, totalBefore = st.live, st.total
S.capOverride = nil
S._reset()
S.receive(player0, { id = 5000, q = 1, n = 1, k = "sum", data = '{"t":"sum"}' })
st = S._stats()
checkEq(st.live, liveBefore, "restart: live clips rebuilt from index")
checkEq(st.total, totalBefore, "restart: byte total rebuilt")
checkEq(#indexRows("X"), 0, "restart compacts cleared rows away")
check(files[ROOT .. "Second/clip-01.log"] ~= nil, "second player has own folder")

scenario("main menu drops pending uploads")
start()
drive(200, { contact = true })
drive(6000)
fire("OnMainMenuEnter")
D.stop(0, "menu")
local n0 = #sent
pump(10000)
checkEq(#sent, n0, "nothing sent after main menu")
checkEq(U.pending(0), 0, "outbox empty")

-- 1002a 摘要 KPI：舊摘要只有限速理由的時間，車在直路跑到車輛極速時也記成 curve-coast，量不到「多少時間在
-- 最高速」與「慢在哪」。有效上限＝檔位／感知／沙盒／車輛極速／伺服器速限取小；≥0.9×有效上限算貼近上限，其餘依
-- 限速理由記損失（km/h×秒）；入弧次數、入弧超過彎帽 1.15 倍、弧內離期望線 >0.5m；帶內有殭屍時的撞擊；輔助毫秒。
-- 違規證明：有效上限漏取檔位（em 變 120、nm 0）＝nm／em 紅；損失不扣有效上限＝loss 紅；入弧不看上升緣（每筆都算）＝arc 紅。
scenario("1002a summary KPI: time near the effective cap, loss by reason, corners, zombie impacts, assists")
nowMs = nowMs + 3600000
start()
local function kp(extra)
    local t = { capReason = "curve-coast", frameMs = 16, capGear = 60, capPerception = 120, capMax = 120 }
    for k, v in pairs(extra or {}) do t[k] = v end
    return t
end
drive(2000, { speed = 55, target = 60, phys = kp() })                         -- ≥54＝貼近上限
-- 1005i：第一筆帶預計剩餘的取樣（2s 後）記成 eta0／eta0t；之後的估計不覆寫。違規證明：每筆都覆寫＝eta0 30 紅。
drive(1000, { speed = 40, target = 40, phys = kp({ etaSec = 42.5 }) })        -- 損失 20×1s
drive(400, { speed = 30, target = 25, phys = kp({ curveHardActive = true, curveCap = 25, etaSec = 30 }) }) -- 入弧 30>28.75
drive(400, { speed = 28, target = 25, phys = kp({ curveHardActive = true, curveCap = 25, latDev = 0.7 }) })
drive(400, { speed = 40, target = 60, phys = kp({ capReason = "visibility", accelAssist = 2 }) })
drive(400, { speed = 40, target = 30, phys = kp({ visAssistDecel = 3 }) })
-- 1004：impZ 改看最近一隻離車心（zombieNearS − rs ≤ halfL＋4），fixture 帶 zombieNearS（rs＝10，離 2m）
drive(200, { speed = 40, phys = kp(), sensor = { zombieN = 3, zombieNearS = 12 } })
drive(200, { speed = 20, phys = kp(), sensor = { zombieN = 3, zombieNearS = 12 } }) -- 40→20／200ms＝27.8 m/s²：撞擊
drive(3000, { speed = 0, mode = "unstick", phys = kp() })
D.stop(0, "arrive")
pump(120000)
sumAll = files[ROOT .. "summary-1.log"] or ""
for line in string.gmatch(sumAll, "[^\n]+") do lastSum = line end
local function num(key) return tonumber(string.match(lastSum, '"' .. key .. '":([%d%.%-]+)')) end
checkEq(num("em"), 60, "effective cap is the gear cap (60), not the 120 sandbox/perception")
check(num("nm") == 1800 or num("nm") == 2000, "near-cap time ≈ 2s of 55 km/h at cap 60 (got " .. tostring(num("nm")) .. ")")
check(num("fm") >= 4600 and num("fm") <= 5000, "follow time counted, unstick excluded (got " .. tostring(num("fm")) .. ")")
check(string.find(lastSum, '"loss":{', 1, true) ~= nil, "loss map present")
local lossCurve = tonumber(string.match(lastSum, '"loss":{[^}]*"curve%-coast":(%d+)'))
check(lossCurve ~= nil and lossCurve >= 50 and lossCurve <= 70,
    "curve-coast loss ≈ 20 km/h×1s + arc/assist segments (got " .. tostring(lossCurve) .. ")")
checkEq(num("arc"), 1, "one arc entry (rising edge only)")
checkEq(num("arcOver"), 1, "arc entered at 30 > 1.15×25")
checkEq(num("arcDev"), 1, "arc with |latDev| > 0.5")
checkEq(num("impZ"), 1, "impact with zombies in the band")
checkEq(num("aaMs"), 400, "accel assist time")
checkEq(num("daMs"), 400, "decel assist time")
check(#lastSum < U.CHUNK, "summary still fits one chunk (" .. #lastSum .. ")")
checkEq(num("eta0"), 42.5, "first ETA estimate kept for calibration, later ones do not overwrite it")
local eta0t = num("eta0t")
check(eta0t ~= nil and eta0t >= 2000 and eta0t <= 2200,
    "eta0t = ms from drive start to that first estimate (got " .. tostring(eta0t) .. ")")
check(string.find(sum, '"eta0":null', 1, true) ~= nil, "a drive without any estimate writes eta0 null, not 0")

-- 1004 撞擊誤報（正式服 1002y）：
--  (a) 讓位接手期間不取樣，恢復時拿 5.7 秒前的 90 km/h 跟 0 比、dt 夾成 1 秒＝24.9 m/s²（clip-29）；
--      間隔 1.2 秒、90→0 用原始間隔算是 20.8 m/s²：中間沒取樣就不比。
--  (b) blocked 一秒鎖輪＋本 MOD 中線減速輔助量到 22.9 m/s²，沒碰到東西（clip-11）：本筆或前一筆
--      鎖輪時門檻 25；(c) 沒鎖輪的 22 m/s² 仍是撞擊。
--  (d) impZ 只算車身附近有殭屍的撞擊（clip-01 最近一隻 25m 外也算）；殭屍快照最多舊一輪，撞擊那筆
--      或前一筆近就算（clip-28 撞上那筆的新快照已換成 31m 外的下一隻）。
-- 違規證明：拿掉間隔上限＝(a) 1.2s 紅；改回夾限 dt＝(a) 兩案紅；鎖輪門檻改回 18／拿掉本筆或前一筆的鎖輪判定＝(b) 紅；
-- 門檻抬到 25＝(c) 紅；impZ 改回 zombieN>0／拿掉本筆或前一筆的距離＝(d) 紅。
scenario("1004 impact false positives: sampling gap, locked wheels plus own assist, far zombies")
local function impactDrive(label, steps)
    nowMs = nowMs + 3600000
    start()
    local drive0 = nowMs
    steps()
    D.stop(0, "arrive")
    pump(120000)
    local found = nil
    for k, content in pairs(files) do
        if string.find(k, ROOT .. "summary-", 1, true) == 1 then
            for line in string.gmatch(content, "[^\n]+") do
                if string.find(line, '"drive":' .. string.format("%d", drive0) .. ",", 1, true) then found = line end
            end
        end
    end
    check(found ~= nil, label .. ": summary of this drive found")
    found = found or ""
    return tonumber(string.match(found, '"impact":(%d+)')), tonumber(string.match(found, '"impZ":(%d+)')),
        tonumber(string.match(found, '"tp":(%d+)')), found
end
local locked = { capReason = "blocked", frameMs = 16, forceBrakeLeft = 900, forceBrakeWhy = "blocked" }
local imp = impactDrive("(a) gap", function()
    drive(3000, { speed = 90 })
    pump(1000)                 -- 1.2 秒沒取樣
    drive(200, { speed = 0 })  -- 90→0 原始間隔 1.2s＝20.8 m/s²
    drive(3000, { speed = 90 })
    pump(5400)                 -- 讓位 5.6 秒
    drive(200, { speed = 0 })  -- 夾限 dt 會算成 25 m/s²
    drive(3000, { speed = 0 })
end)
checkEq(imp, 0, "(a) speed drop across a sampling gap is not an impact")
imp = impactDrive("(b) locked", function()
    drive(3000, { speed = 80 })
    drive(200, { speed = 64.2, phys = locked }) -- 本筆鎖輪：80→64.2／200ms＝21.9 m/s²
    drive(200, { speed = 48.4 })                -- 前一筆鎖輪：64.2→48.4＝21.9 m/s²
    drive(3000, { speed = 48.4 })
end)
checkEq(imp, 0, "(b) 22 m/s² while the wheels are locked (this or previous sample) is not an impact")
imp = impactDrive("(c) unlocked", function()
    drive(3000, { speed = 80 })
    drive(200, { speed = 64.2 })                -- 沒鎖輪 21.9 m/s²
    drive(3000, { speed = 64.2 })
end)
checkEq(imp, 1, "(c) 22 m/s² without locked wheels is still an impact")
local impZ
imp, impZ = impactDrive("(d) zombie distance", function()
    local far, near = { zombieN = 3, zombieNearS = 35 }, { zombieN = 3, zombieNearS = 12 } -- rs＝10：25m／2m
    drive(3000, { speed = 60, sensor = far })
    drive(200, { speed = 30, sensor = far })    -- 撞擊 1：前後兩筆都 25m 外＝不算
    drive(3000, { speed = 60, sensor = near })
    drive(200, { speed = 30, sensor = { zombieN = 3, zombieNearS = 41 } }) -- 撞擊 2：前一筆 2m、新快照 31m＝算
    drive(3000, { speed = 60, sensor = far })
    drive(200, { speed = 30, sensor = near })   -- 撞擊 3：本筆 2m＝算
    drive(3000, { speed = 30 })
end)
checkEq(imp, 3, "(d) three impacts")
checkEq(impZ, 2, "(d) impZ counts only impacts with a zombie within halfL+4 of the car (this or previous sample)")
-- 1006 伺服器拉回（瞬移）：41 km/h 時座標一筆跳 171m、速度掉到 10（1005j 正式服兩次 impact 都在跳點、帶內殭屍讓
-- impZ 也記 1）——位移遠超 |v|·間隔＋餘裕＝不是撞擊，另記瞬移（摘要 tp）；同樣掉速、位移正常的真撞照算。
-- 違規證明：impactLike 不看位移＝(tp) impact／impZ 紅；不數 tp＝(tp) tp 紅；瞬移門檻不加速度項（只看餘裕）＝(tp-fast) 紅。
local tp
imp, impZ, tp = impactDrive("(tp) teleport", function()
    drive(3000, { speed = 41 })
    x = x + 171
    drive(200, { speed = 10, sensor = { zombieN = 1, zombieNearS = 11 } }) -- rs＝10：殭屍貼著車
    drive(3000, { speed = 10 })
end)
checkEq(imp, 0, "(tp) a 171m jump with a speed drop is not an impact")
checkEq(impZ, 0, "(tp) nor a zombie impact")
checkEq(tp, 1, "(tp) the jump is counted as a teleport")
imp, impZ, tp = impactDrive("(tp-real) same drop without a jump", function()
    drive(3000, { speed = 41 })
    drive(200, { speed = 10, sensor = { zombieN = 1, zombieNearS = 11 } })
    drive(3000, { speed = 10 })
end)
checkEq(imp, 1, "(tp-real) the same drop with normal displacement is still an impact")
checkEq(impZ, 1, "(tp-real) with a zombie at the car")
checkEq(tp, 0, "(tp-real) no teleport")
imp, impZ, tp = impactDrive("(tp-fast) 120 km/h for one 1s gap", function()
    drive(3000, { speed = 120 })
    pump(800)                    -- 原始間隔 1.0s，120 km/h＝33m：正常位移
    x = x + 33
    drive(200, { speed = 120 })
    drive(3000, { speed = 120 })
end)
checkEq(tp, 0, "(tp-fast) 33m in 1s at 120 km/h is normal travel, not a teleport")

-- 1005：impact／contact 上升緣那一筆強制寫 near（快照 stamp 沒換也寫；正式服 0.18.2 clip-04 撞擊幀沒有點雲），
-- near 每顆點帶引擎形狀的橫向 lc（擋線判定用）。違規證明：拿掉 force＝(contact)(impact) 紅；impact 不看上升緣＝
-- (impact) 數到 2 紅；contact 不看上升緣＝(held) 紅；encodeNear 不寫 lc＝(lc) 紅。
scenario("1005 near: forced on the impact/contact rising edge, carries the shape lateral lc")
do
    nowMs = nowMs + 3600000
    start()
    local lines, orig = {}, U.sample
    U.sample = function(u, line, ...)
        lines[#lines + 1] = line
        return orig(u, line, ...)
    end
    local sen = { hardN = 1, hardS = { 20 }, hardL = { 3.91 }, hardLc = { 3.44 }, hardR = { 0.7 }, hardX = { 120 },
        hardY = { 203.44 }, stamp = 7, scanS = 10 }
    local function nearCount(from)
        local n = 0
        for i = from, #lines do
            if string.find(lines[i], '"near":', 1, true) then n = n + 1 end
        end
        return n
    end
    drive(1000, { speed = 40, sensor = sen })
    checkEq(nearCount(1), 1, "(stamp) same snapshot: near only on its first sample")
    check(string.find(lines[1] or "", '"l":3.91,"lc":3.44', 1, true) ~= nil, "(lc) near carries the shape lateral lc")
    local n0 = #lines
    drive(200, { speed = 40, sensor = sen, contact = true })
    checkEq(nearCount(n0 + 1), 1, "(contact) footprint rising edge writes near with an unchanged stamp")
    n0 = #lines
    drive(1000, { speed = 40, sensor = sen, contact = true })
    checkEq(nearCount(n0 + 1), 0, "(held) contact held on: no repeat")
    drive(1000, { speed = 40, sensor = sen })
    n0 = #lines
    drive(200, { speed = 20, sensor = sen }) -- 40→20／200ms＝27.8 m/s²：撞擊
    drive(200, { speed = 5, sensor = sen })  -- 20→5＝20.8 m/s²：仍達門檻，不是上升緣
    drive(1000, { speed = 5, sensor = sen })
    checkEq(nearCount(n0 + 1), 1, "(impact) impact rising edge writes near once with an unchanged stamp")
    U.sample = orig
    D.stop(0, "arrive")
    pump(120000)
end

-- 1006：impact 上升緣那一筆另寫不分感知帶的最近殭屍／動物／玩家／車各一筆（nb：[距離, 縱向（車頭正）, 橫向（右正）]，
-- 車再帶 km/h；範圍內都沒有＝"nb":{}）——正式服 9 次「高速、感知全空」的撞擊只有帶內點雲，定不了罪。只在上升緣掃一次。
-- 違規證明：拿掉 nb＝(nb) 紅；每筆都掃＝(once) 紅；橫向符號反了＝(fl) 紅；不排除自己這台／掛車＝(v) 紅；空時不寫＝(empty) 紅。
-- 1008 加最近屍體 c（同一個 8m 方框、getStaticMovingObjects 的 IsoDeadBody），讀屍體失敗只少 c、其他照寫。
-- 違規證明：不寫 c＝(c) 紅；屍體掃描併進整欄的 pcall＝(c-fail) 紅。
scenario("1006 nb: impact rising edge writes the nearest zombie/animal/player/vehicle/corpse regardless of band")
do
    nowMs = nowMs + 3600000
    local lines, orig = {}, U.sample
    U.sample = function(u, line, ...)
        lines[#lines + 1] = line
        return orig(u, line, ...)
    end
    local gridCalls = 0
    local function obj(cls, dx, dy, extra)
        local o = { cls = cls, getX = function() return x + dx end, getY = function() return 200 + dy end }
        for k, v in pairs(extra or {}) do o[k] = v end
        return o
    end
    -- heading 0＝朝 +x；世界 y 向南＝右手側 +y
    local placed = { obj("IsoZombie", 3, -1), obj("IsoZombie", -6, 0), obj("IsoAnimal", 0, 4), obj("IsoPlayer", -2, 0) }
    local bodies = { obj("IsoDeadBody", 0.5, -2.5), obj("IsoDeadBody", 6, 6) }
    local staticFails = false
    local trailerCar = obj("BaseVehicle", -5, 0)
    local ownCar = obj("BaseVehicle", 0, 0, {
        getZ = function() return 0 end,
        getVehicleTowing = function() return trailerCar end,
        getVehicleTowedBy = function() return nil end,
    })
    local otherCar = obj("BaseVehicle", 1, 3.5, { getCurrentSpeedKmHour = function() return -35 end })
    local vehicles = { ownCar, trailerCar, otherCar }
    local function list(items)
        return { size = function() return #items end, get = function(_, i) return items[i + 1] end }
    end
    local cell = {
        getGridSquare = function(_, gx, gy, gz)
            gridCalls = gridCalls + 1
            local here = {}
            for i = 1, #placed do
                local o = placed[i]
                if math.floor(o.getX()) == gx and math.floor(o.getY()) == gy and gz == 0 then here[#here + 1] = o end
            end
            local still = {}
            for i = 1, #bodies do
                local o = bodies[i]
                if math.floor(o.getX()) == gx and math.floor(o.getY()) == gy and gz == 0 then still[#still + 1] = o end
            end
            return {
                getMovingObjects = function() return list(here) end,
                getStaticMovingObjects = function()
                    if staticFails then error("static") end
                    return list(still)
                end,
            }
        end,
        getVehicles = function()
            local i = 0
            return { iterator = function()
                return { hasNext = function() return i < #vehicles end, next = function() i = i + 1; return vehicles[i] end }
            end }
        end,
    }
    local oldCell, oldInst, oldSensor, oldVeh = getCell, instanceof, MDADSensor, player0.getVehicle
    getCell = function() return cell end
    instanceof = function(o, c)
        return type(o) == "table" and (o.cls == c or (c == "IsoPlayer" and o.cls == "IsoAnimal"))
    end
    MDADSensor = { softKindOf = function(o)
        if o.cls == "IsoAnimal" then return "animal" elseif o.cls == "IsoPlayer" then return "player" end
    end }
    player0.getVehicle = function() return ownCar end
    start()
    drive(1000, { speed = 40 })
    checkEq(gridCalls, 0, "(once) no scan while driving without an impact")
    local n0 = #lines
    drive(200, { speed = 20 }) -- 40→20／200ms＝27.8 m/s²：撞擊上升緣
    local afterEdge = gridCalls
    drive(200, { speed = 5 })  -- 仍達門檻、不是上升緣
    drive(1000, { speed = 5 })
    checkEq(gridCalls, afterEdge, "(once) only the rising-edge sample scans")
    local nbN, nb = 0, nil
    for i = n0 + 1, #lines do
        local m = string.match(lines[i], '"nb":(%b{})')
        if m then nbN, nb = nbN + 1, m end
    end
    checkEq(nbN, 1, "(nb) exactly one sample carries nb")
    nb = nb or ""
    local function arr(k)
        local body = string.match(nb, '"' .. k .. '":%[([^%]]*)%]')
        local out = {}
        for v in string.gmatch(body or "", "[^,]+") do out[#out + 1] = tonumber(v) end
        return out
    end
    local function near3(a, d, f, l, label)
        check(a[1] and math.abs(a[1] - d) < 0.006 and math.abs(a[2] - f) < 0.006 and math.abs(a[3] - l) < 0.006,
            label .. " (" .. nb .. ")")
    end
    near3(arr("z"), math.sqrt(10), 3, -1, "(fl) nearest zombie: 3.16m, 3m ahead, 1m left")
    near3(arr("a"), 4, 0, 4, "(nb) nearest animal: 4m to the right")
    near3(arr("p"), 2, -2, 0, "(nb) nearest player: 2m behind")
    local v = arr("v")
    near3(v, math.sqrt(13.25), 1, 3.5, "(v) nearest other vehicle, not own car or trailer")
    checkEq(v[4], -35, "(v) vehicle carries its km/h")
    near3(arr("c"), math.sqrt(6.5), 0.5, -2.5, "(c) nearest corpse: 0.5m ahead, 2.5m left")
    -- 讀屍體失敗：只少 c，其他類照寫
    staticFails = true
    n0 = #lines
    drive(1000, { speed = 40 })
    drive(200, { speed = 20 })
    drive(1000, { speed = 20 })
    nb = nil
    for i = n0 + 1, #lines do nb = string.match(lines[i], '"nb":(%b{})') or nb end
    nb = nb or ""
    check(arr("z")[1] ~= nil and arr("c")[1] == nil, "(c-fail) corpse read failure drops only c (" .. nb .. ")")
    staticFails = false
    -- 範圍內沒有東西：寫 "nb":{}，區分「掃了、沒有」與「沒掃」
    placed, bodies, vehicles = {}, {}, { ownCar }
    n0 = #lines
    drive(1000, { speed = 40 })
    drive(200, { speed = 20 })
    drive(1000, { speed = 20 })
    local empty = 0
    for i = n0 + 1, #lines do
        if string.find(lines[i], '"nb":{}', 1, true) then empty = empty + 1 end
    end
    checkEq(empty, 1, "(empty) nothing in range writes an empty nb on the rising edge")
    U.sample = orig
    getCell, instanceof, MDADSensor, player0.getVehicle = oldCell, oldInst, oldSensor, oldVeh
    D.stop(0, "arrive")
    pump(120000)
end

-- 1008 凍結樣本：MP 伺服器拉回前一筆，車速與 vl／vt 三者精確為 0（正式服 0.23.0 片段兩例 71→0、64.8→0，
-- 下一筆跳 56／6 m）——不算 impact、不出片段，摘要另計 frz；同樣掉到 0 但 vl 還有殘值＝真撞照算。
-- 違規證明：impactClass 不分 frozen＝(fz) impact／clips 紅；不數 frz＝(fz) frz 紅；只看車速 0 不看 vl／vt＝(fz-real) 紅。
scenario("1008 frozen sample: exact zeros before a server pull-back are not an impact")
do
    local function ph(vl) return { capReason = "curve-coast", frameMs = 16, vLong = vl, vLat = vl == 0 and 0 or 0.01 } end
    local function n(sum, key) return tonumber(string.match(sum, '"' .. key .. '":(%d+)')) end
    local imp, _, tp, sum = impactDrive("(fz) frozen", function()
        drive(3000, { speed = 70, phys = ph(19.4) })
        drive(200, { speed = 0, phys = ph(0) }) -- 凍結：70→0／200ms
        x = x + 56
        drive(200, { speed = 0, phys = ph(0) }) -- 拉回：跳 56m
        drive(3000, { speed = 0, phys = ph(0) })
    end)
    checkEq(imp, 0, "(fz) a frozen sample is not an impact")
    checkEq(n(sum, "frz"), 1, "(fz) counted once as frozen")
    checkEq(n(sum, "clips"), 0, "(fz) no impact clip")
    checkEq(tp, 1, "(fz) the pull-back jump is still a teleport")
    check(#sum < U.CHUNK, "(fz) summary still fits one chunk (" .. #sum .. ")")
    imp, _, _, sum = impactDrive("(fz-real) same drop with a residual velocity", function()
        drive(3000, { speed = 70, phys = ph(19.4) })
        drive(200, { speed = 0, phys = ph(0.3) })
        drive(3000, { speed = 0, phys = ph(0) })
    end)
    checkEq(imp, 1, "(fz-real) a drop to 0 with vl 0.3 is an impact")
    checkEq(n(sum, "frz"), 0, "(fz-real) not frozen")
end

-- 1008 拖車同步拽動（tow-sync）：SemiTruckLite＋貨櫃在直路定速約每 3.2 秒掉 16–22 km/h，掉速前 0.2–0.4 s 掛車 tup 由
-- 0.9997 掉到 ~0.994、沒煞車、沒 footprint、nb 空（正式服 0.23.0 片段 6 例，其中一例連續兩筆都過門檻）——
-- 分類 tow-sync：不算 impact、不出片段，摘要另計 tws。反面：有 footprint、掛車沒先傾斜（SemiTruck＋Cartrailer 真撞）、
-- 方框內有殭屍、踩煞車，都仍算 impact。
-- 違規證明：impactClass 不分 tow-sync＝(ts) 紅；連續第二筆不沿用分類＝(ts) impact 紅；只在上升緣以外也數 tws＝(ts) tws 紅；
-- 不看 footprint＝(ts-fb) 紅；不看 tup 降幅＝(ts-flat) 紅；不看 nb 近物＝(ts-near) 紅；不看 ib＝(ts-brake) 紅；
-- tup 窗只看本筆（不往前）＝(ts) 紅。
scenario("1008 tow-sync: trailer pulled back by MP sync is not an impact; real towing hits still are")
do
    local placed = {}
    local function list(items)
        return { size = function() return #items end, get = function(_, i) return items[i + 1] end }
    end
    local cell = {
        getGridSquare = function(_, gx, gy)
            local here = {}
            for i = 1, #placed do
                local o = placed[i]
                if math.floor(o.getX()) == gx and math.floor(o.getY()) == gy then here[#here + 1] = o end
            end
            return { getMovingObjects = function() return list(here) end,
                getStaticMovingObjects = function() return list({}) end }
        end,
        getVehicles = function()
            return { iterator = function() return { hasNext = function() return false end } end }
        end,
    }
    local ownCar = { getZ = function() return 0 end, getVehicleTowing = function() return nil end,
        getVehicleTowedBy = function() return nil end }
    local oldCell, oldInst, oldVeh = getCell, instanceof, player0.getVehicle
    getCell = function() return cell end
    instanceof = function(o, c) return type(o) == "table" and o.cls == c end
    player0.getVehicle = function() return ownCar end
    local function tw(up, extra)
        local t = { capReason = "curve-coast", frameMs = 16, towUp = up, isBraking = false, vLong = 10, vLat = 0 }
        for k, v in pairs(extra or {}) do t[k] = v end
        return t
    end
    local function n(sum, key) return tonumber(string.match(sum, '"' .. key .. '":(%d+)')) end
    -- 正式服案例 A 的形狀：tup 0.9997→0.9988→0.9957→0.9946，車速 50→50→43.5→21.6（30 m/s²），下一筆 5（仍過門檻）
    local function jolt(hit, opts)
        opts = opts or {}
        local flat = opts.flat
        drive(3000, { speed = 50, phys = tw(0.9997) })
        drive(200, { speed = 50, phys = tw(flat and 0.9997 or 0.9988) })
        drive(200, { speed = 43.5, phys = tw(flat and 0.9997 or 0.9957) })
        drive(200, { speed = 21.6, phys = tw(flat and 0.9997 or 0.9946, hit), contact = opts.contact })
        drive(200, { speed = 5, phys = tw(0.995) })
        drive(3000, { speed = 5, phys = tw(0.9997) })
    end
    local evLines, origEvent = {}, U.event
    U.event = function(u, line, ...)
        if string.find(line, '"n":"impact"', 1, true) then evLines[#evLines + 1] = line end
        return origEvent(u, line, ...)
    end
    local imp, _, _, sum = impactDrive("(ts) tow-sync", function() jolt() end)
    U.event = origEvent
    checkEq(#evLines, 1, "(ts) one impact event on the rising edge")
    check(string.find(evLines[1] or "", '"cls":"tow-sync"', 1, true) ~= nil,
        "(ts) the impact event carries cls tow-sync (" .. tostring(evLines[1]) .. ")")
    checkEq(imp, 0, "(ts) trailer sync jolt is not an impact (nor its consecutive second sample)")
    checkEq(n(sum, "tws"), 1, "(ts) counted once as tow-sync")
    checkEq(n(sum, "clips"), 0, "(ts) no impact clip")
    check(#sum < U.CHUNK, "(ts) summary still fits one chunk (" .. #sum .. ")")
    imp, _, _, sum = impactDrive("(ts-fb) footprint", function() jolt(nil, { contact = true }) end)
    checkEq(imp, 1, "(ts-fb) same jolt with a footprint hit is an impact")
    checkEq(n(sum, "tws"), 0, "(ts-fb) not tow-sync")
    imp, _, _, sum = impactDrive("(ts-flat) no tilt first", function() jolt(nil, { flat = true }) end)
    checkEq(imp, 1, "(ts-flat) trailer not tilting before the drop (real hit) is an impact")
    checkEq(n(sum, "tws"), 0, "(ts-flat) not tow-sync")
    placed = { { cls = "IsoZombie", getX = function() return x + 3 end, getY = function() return 200 end } }
    imp = impactDrive("(ts-near) zombie in the box", function() jolt() end)
    checkEq(imp, 1, "(ts-near) a zombie within the nb box makes it an impact")
    placed = {}
    imp = impactDrive("(ts-brake) braking", function() jolt({ isBraking = true }) end)
    checkEq(imp, 1, "(ts-brake) braking at the drop makes it an impact")
    getCell, instanceof, player0.getVehicle = oldCell, oldInst, oldVeh
end

-- 1021 不算撞擊的再兩類（U.impactClass）：
--   small-animal＝nb 最近的動物貼車、<20 kg，殭屍／玩家沒貼車、他車不在兩車半長內、沒 footprint、車頭擋車 sprite 不在 halfW＋0.8 內
--     （E2E 1020 直路 70 km/h 撞兔子 dv 19.3；正式服 1012h–1019a 192 件真撞擊 30 件）；
--   tow-slack＝拖車時同一個間隔掛車 |km/h| 增加 ≥5、牽引車掉速（連結拉緊；E2E 1020 trailerfront 拖 SmallCar 起步 0.8 s 掛車 0→11）。
-- 兩類都不算 impact、不出片段，摘要另計 sma／tsl。反面：動物＋硬物（sprite 1 m）、動物＋殭屍貼車、動物＋footprint、20 kg 以上、
-- 沒貼車、他車貼著、起步後真撞（掛車同降）、拉緊同時 footprint 命中，都仍是 impact。
-- 違規證明：impactClass 不分 small-animal／tow-slack＝(sa)／(tsl) 紅；不看車頭 sprite＝(sa-hard) 紅；不看殭屍貼車＝(sa-z) 紅；
-- footprint 不擋＝(sa-fb)／(tsl-fb) 紅；不看體重＝(sa-big) 紅；不看貼車＝(sa-far) 紅；不看他車＝(sa-v) 紅；tkm 不取差（看本筆值）＝(tsl-real) 紅。
scenario("1021 small-animal and tow-slack: not impacts; animal plus hard object or a real towing hit still are")
do
    local placed, vehicles, hard = {}, {}, nil
    local function list(items)
        return { size = function() return #items end, get = function(_, i) return items[i + 1] end }
    end
    local cell = {
        getGridSquare = function(_, gx, gy)
            local here = {}
            for i = 1, #placed do
                local o = placed[i]
                if math.floor(o.getX()) == gx and math.floor(o.getY()) == gy then here[#here + 1] = o end
            end
            return { getMovingObjects = function() return list(here) end,
                getStaticMovingObjects = function() return list({}) end }
        end,
        getVehicles = function()
            local i = 0
            return { iterator = function()
                return { hasNext = function() return i < #vehicles end, next = function() i = i + 1; return vehicles[i] end }
            end }
        end,
    }
    local ownCar = { getZ = function() return 0 end, getVehicleTowing = function() return nil end,
        getVehicleTowedBy = function() return nil end }
    local oldCell, oldInst, oldVeh, oldSensor = getCell, instanceof, player0.getVehicle, MDADSensor
    getCell = function() return cell end
    instanceof = function(o, c) return type(o) == "table" and o.cls == c end
    player0.getVehicle = function() return ownCar end
    MDADSensor = {
        softKindOf = function(o) if o.cls == "IsoAnimal" then return "small" end end,
        hardSpriteNear = function() if hard then return "fencing_01_32", "hard", hard end end,
    }
    -- heading 0＝朝 +x、右手側 +y；profile halfL 2.3／halfW 0.9＝貼車 |縱向| ≤ 3.1、|橫向| ≤ 1.7
    local function animal(dx, dy, kg)
        return { cls = "IsoAnimal", getX = function() return x + dx end, getY = function() return 200 + dy end,
            isDead = function() return false end, getVehicle = function() return nil end,
            getAnimalType = function() return "rabdoe" end, getData = function() return { getWeight = function() return kg end } end }
    end
    local function n(sum, key) return tonumber(string.match(sum, '"' .. key .. '":(%d+)')) end
    local evLines, origEvent = {}, U.event
    U.event = function(u, line, ...)
        if string.find(line, '"n":"impact"', 1, true) then evLines[#evLines + 1] = line end
        return origEvent(u, line, ...)
    end
    local function bump(contact)
        drive(3000, { speed = 70 })
        drive(200, { speed = 50, contact = contact }) -- 70→50／200ms＝27.8 m/s²
        drive(3000, { speed = 50 })
    end
    local function one(label, setup, steps)
        placed, vehicles, hard = {}, {}, nil
        setup()
        local e0 = #evLines
        local imp, _, _, sum = impactDrive(label, steps or function() bump() end)
        return imp, sum, evLines[e0 + 1] or ""
    end
    local imp, sum, ev = one("(sa) rabbit", function() placed = { animal(1.0, 0.3, 3.6) } end)
    checkEq(imp, 0, "(sa) a touching 3.6 kg animal is not an impact")
    checkEq(n(sum, "sma"), 1, "(sa) counted once as small-animal")
    checkEq(n(sum, "clips"), 0, "(sa) no impact clip")
    check(string.find(ev, '"cls":"small-animal"', 1, true) ~= nil, "(sa) the impact event carries cls small-animal (" .. ev .. ")")
    check(#sum < U.CHUNK, "(sa) summary still fits one chunk (" .. #sum .. ")")
    check(string.find(ev, '"icv":1', 1, true) ~= nil and string.find(ev, '"akg":3.6', 1, true) ~= nil
        and string.find(ev, '"bz":false', 1, true) ~= nil,
        "(sa-keys) the event carries the classifier inputs icv 1, akg 3.6, bz false (" .. ev .. ")")
    imp, sum, ev = one("(sa-hard)", function() placed = { animal(1.0, 0.3, 3.6) }; hard = 1.0 end)
    checkEq(imp, 1, "(sa-hard) animal plus a hard sprite 1 m from the nose is an impact")
    checkEq(n(sum, "sma"), 0, "(sa-hard) not small-animal")
    check(string.find(ev, '"cls":"hit"', 1, true) ~= nil and string.find(ev, '"hardD":1', 1, true) ~= nil,
        "(sa-hard) event cls hit with the same hardD (" .. ev .. ")")
    imp = one("(sa-hard-far)", function() placed = { animal(1.0, 0.3, 3.6) }; hard = 2.4 end)
    checkEq(imp, 0, "(sa-hard-far) a hard sprite 2.4 m from the nose (beyond halfW+0.8) does not veto")
    imp = one("(sa-z)", function()
        placed = { animal(1.0, 0.3, 3.6), { cls = "IsoZombie", getX = function() return x + 1.5 end, getY = function() return 199.5 end } }
    end)
    checkEq(imp, 1, "(sa-z) animal plus a touching zombie is an impact")
    -- 1021h：最近那隻殭屍在車側 1.8 m（|橫向| 超出 halfW＋0.8＝1.7、沒貼車），較遠那隻在車頭 2.3 m 貼車——要看任一隻，不是最近那隻
    imp = one("(sa-z2) nearest zombie off to the side, farther one at the nose", function()
        placed = { animal(1.0, 0.3, 3.6),
            { cls = "IsoZombie", getX = function() return x end, getY = function() return 198.2 end },
            { cls = "IsoZombie", getX = function() return x + 2.3 end, getY = function() return 200 end } }
    end)
    checkEq(imp, 1, "(sa-z2) a touching zombie that is not the nearest one still makes it an impact")
    imp = one("(sa-big2) small animal nearest, a 60 kg one also touching", function()
        placed = { animal(1.0, 0.3, 3.6), animal(2.5, 0.2, 60) }
    end)
    checkEq(imp, 1, "(sa-big2) a second touching animal of 60 kg makes it an impact")
    imp = one("(sa-fb)", function() placed = { animal(1.0, 0.3, 3.6) } end, function() bump(true) end)
    checkEq(imp, 1, "(sa-fb) animal plus a footprint hit is an impact")
    imp = one("(sa-big)", function() placed = { animal(1.0, 0.3, 60) } end)
    checkEq(imp, 1, "(sa-big) a 60 kg animal is an impact")
    imp = one("(sa-far)", function() placed = { animal(5.0, 0.3, 3.6) } end)
    checkEq(imp, 1, "(sa-far) a small animal 5 m ahead (not touching) is an impact")
    imp = one("(sa-v)", function()
        placed = { animal(1.0, 0.3, 3.6) }
        vehicles = { { getX = function() return x + 4 end, getY = function() return 201 end,
            getCurrentSpeedKmHour = function() return 0 end } }
    end)
    checkEq(imp, 1, "(sa-v) animal plus another car 4.1 m away (within two half lengths) is an impact")
    -- 拖車：tkm＝掛車 km/h（樣本 phys.towKmh），tup 平穩（不是 tow-sync）
    local function tw(kmh) return { capReason = "profile", frameMs = 16, towUp = 1.0, towKmh = kmh, isBraking = false,
        vLong = 5, vLat = 0 } end
    local function pull(contact)
        drive(1000, { speed = 0, phys = tw(0) })
        drive(200, { speed = 15, phys = tw(0) })
        drive(200, { speed = 30, phys = tw(0) })
        drive(200, { speed = 15, phys = tw(13), contact = contact }) -- 30→15／200ms＝20.8 m/s²；掛車 0→13
        drive(3000, { speed = 20, phys = tw(20) })
    end
    imp, sum, ev = one("(tsl) slack", function() end, function() pull() end)
    checkEq(imp, 0, "(tsl) tractor drop while the trailer gains 13 km/h is not an impact")
    checkEq(n(sum, "tsl"), 1, "(tsl) counted once as tow-slack")
    checkEq(n(sum, "clips"), 0, "(tsl) no impact clip")
    check(string.find(ev, '"cls":"tow-slack"', 1, true) ~= nil, "(tsl) the impact event carries cls tow-slack (" .. ev .. ")")
    check(string.find(ev, '"tkg":13', 1, true) ~= nil, "(tsl-keys) the event carries the trailer gain tkg 13 (" .. ev .. ")")
    -- 1021h：掛車增速也要沒有別的碰撞反證（同 small-animal 的硬物、殭屍／玩家／他車、貼車動物）
    imp, sum = one("(tsl-hard)", function() hard = 1.0 end, function() pull() end)
    checkEq(imp, 1, "(tsl-hard) trailer gain plus a hard sprite 1 m from the nose is an impact")
    checkEq(n(sum, "tsl"), 0, "(tsl-hard) not tow-slack")
    imp = one("(tsl-z)", function()
        placed = { { cls = "IsoZombie", getX = function() return x + 2 end, getY = function() return 200 end } }
    end, function() pull() end)
    checkEq(imp, 1, "(tsl-z) trailer gain plus a touching zombie is an impact")
    imp = one("(tsl-a)", function() placed = { animal(1.5, 0.2, 60) } end, function() pull() end)
    checkEq(imp, 1, "(tsl-a) trailer gain plus a touching 60 kg animal is an impact")
    imp, sum = one("(tsl-fb)", function() end, function() pull(true) end)
    checkEq(imp, 1, "(tsl-fb) the same jerk with a footprint hit is an impact")
    checkEq(n(sum, "tsl"), 0, "(tsl-fb) not tow-slack")
    imp, sum = one("(tsl-real) hit after start", function() end, function()
        drive(1000, { speed = 0, phys = tw(0) })
        drive(3000, { speed = 30, phys = tw(30) })
        drive(200, { speed = 10, phys = tw(28) }) -- 牽引車撞停，掛車照走（沒有加速）
        drive(3000, { speed = 0, phys = tw(0) })
    end)
    checkEq(imp, 1, "(tsl-real) a towing hit after the start (trailer not gaining) is an impact")
    checkEq(n(sum, "tsl"), 0, "(tsl-real) not tow-slack")
    U.event = origEvent
    getCell, instanceof, player0.getVehicle, MDADSensor = oldCell, oldInst, oldVeh, oldSensor
end

-- 1008 伺服器滿槽先淘汰舊版（rev 與這段不同）的片段：舊版 pri 1–2 片段永久佔槽，正式服槽滿的玩家約八成是舊版片段、
-- 新版 takeover 72 段只收到 31。同版才照原規則（pri 數字最大中最舊）。
-- 違規證明：pickSlot 不看 rev＝(rev) 紅；舊版裡不照 pri／時間挑＝(rev-oldest) 紅；帶 rev 時同版片段不當候選（全同版就拒收）＝(same) 紅；
-- beginClip 沒把 rev 傳進 pickSlot＝(rev) 紅。
scenario("server: a full player folder evicts clips of other revs first")
do
    S._reset()
    for k in pairs(files) do if string.find(k, ROOT, 1, true) == 1 then files[k] = nil end end
    local rid = 7000
    local function msg(kind, pri, rev)
        rid = rid + 1
        nowMs = nowMs + 1000
        local data = kind .. "-" .. rev .. "-" .. rid
        return S.receive(player0, { id = rid, q = 1, n = 1, k = "clip", len = #data, kind = kind,
            pri = pri, rev = rev, data = data })
    end
    local function tally()
        local fo = S._stats().folders["玩家_One__"]
        local t = {}
        for slot = 1, 32 do
            local c = fo.slots[slot]
            local key = c and (c.kind .. "@" .. c.rev) or "empty"
            t[key] = (t[key] or 0) + 1
        end
        return t, fo
    end
    for _ = 1, 16 do msg("stuck", 1, "1006a") end
    for _ = 1, 16 do msg("brake", 4, "1008a") end
    check(msg("takeover", 3, "1008a"), "(rev) new-rev clip accepted when full")
    local t, fo = tally()
    checkEq(t["stuck@1006a"], 15, "(rev) one old-rev stuck clip replaced")
    checkEq(t["brake@1008a"], 16, "(rev) same-rev brake clips kept despite lower priority")
    local oldestGone = true
    for slot = 1, 32 do
        local c = fo.slots[slot]
        if c and string.find(files[folderPath() .. "clip-" .. string.format("%02d", slot) .. ".log"] or "", "stuck%-1006a%-7001") then
            oldestGone = false
        end
    end
    check(oldestGone, "(rev-oldest) the oldest old-rev clip went first")
    -- 全部同版：照原規則換掉 pri 數字最大中最舊的
    S._reset()
    for k in pairs(files) do if string.find(k, ROOT, 1, true) == 1 then files[k] = nil end end
    for _ = 1, 16 do msg("stuck", 1, "1008a") end
    for _ = 1, 16 do msg("brake", 4, "1008a") end
    msg("takeover", 3, "1008a")
    t = tally()
    checkEq(t["stuck@1008a"], 16, "(same) same rev everywhere: pri-1 clips kept")
    checkEq(t["brake@1008a"], 15, "(same) the lowest-priority clip is replaced")
    -- 1110e 槽滿而且同版裡最不重要的那段仍比新片段重要：不收、不扣每小時額度；同級照舊換掉最舊的。
    --   客戶端改成重要的片段先送之後，晚到的低優先片段原本會把剛收下的重要片段擠掉（審查抓到）。
    --   違規證明：拿掉這個判斷＝(keep) 紅；`<` 改 `<=`＝(keep-tie) 紅；先扣額度再判＝(keep-budget) 紅；不分版本＝上面 (rev) 紅。
    S._reset()
    for k in pairs(files) do if string.find(k, ROOT, 1, true) == 1 then files[k] = nil end end
    nowMs = nowMs + 3600000
    for _ = 1, 31 do msg("stuck", 1, "1110e") end
    msg("brake", 4, "1110e")
    check(msg("contact", 2, "1110e"), "(keep) the new contact clip takes the brake clip's slot")
    check(not msg("brake", 4, "1110e"), "(keep) a later, less important clip is refused when everything stored outranks it")
    t = tally()
    checkEq(t["contact@1110e"], 1, "(keep) the contact clip is still stored")
    checkEq(t["stuck@1110e"], 31, "(keep) no pri-1 clip was given up for it")
    check(msg("contact", 2, "1110e"), "(keep-tie) same priority still gets in")
    t = tally()
    checkEq(t["contact@1110e"], 1, "(keep-tie) it replaced the older clip of the same priority")
    checkEq(t["stuck@1110e"], 31, "(keep-tie) pri-1 clips untouched")
    -- 被拒的 22 段各宣告 1,000,000 字元（每小時額度 21,000,000）：有扣額度的話，下面那段同樣大小的 contact 就收不下
    local firstChunk = string.rep("x", S.CHUNK_MAX)
    local function big(kind, pri)
        rid = rid + 1
        nowMs = nowMs + 1000
        return S.receive(player0, { id = rid, q = 1, n = 100, k = "clip", len = 1000000, kind = kind, pri = pri,
            rev = "1110e", data = firstChunk })
    end
    for _ = 1, 22 do big("brake", 4) end
    check(big("contact", 2), "(keep-budget) refused clips do not use up the hourly budget")
    -- 1110f 伺服器每小時字元額度要裝得下客戶端一小時最多能送到的片段：兩本帳各 CLIPS_PER_HOUR 段，加上一小時積在 outbox
    -- 的（OUTBOX_MAX／CLIP_MAX＝4 段），再留 1 段餘裕（摘要、窗開始時還在擷取的那段），每段最多 CLIP_MAX。裝不下的話，後來的
    -- 重要片段過了客戶端額度卻被伺服器整段拒收（審查抓到；舊值 12,000,000＝8＋4 段）。超過仍然要拒收。
    --   違規證明：額度改回 12,000,000、只算 16 段的 17,000,000＝(budget) 紅；額度無上限＝(budget-cap) 紅。
    nowMs = nowMs + 3600000
    local fit, want = 0, 2 * U.CLIPS_PER_HOUR + math.ceil(U.OUTBOX_MAX / S.CLIP_MAX) + 1
    for _ = 1, want do
        if big("stuck", 1) then fit = fit + 1 end
    end
    checkEq(fit, want, "(budget) an hour of the client's maximum clip count plus a full outbox fits the server's hourly budget")
    check(not big("stuck", 1), "(budget-cap) the hourly budget still refuses what goes past it")
end

-- 1214 交錯上傳：進行中的片段完成前不算進 total。兩位玩家先後 begin 時各自都放得下，完成後合計卻超過總量上限，重啟後
-- 從 index 重建的 total 照樣超過。進行中的宣告長度要先預留；失敗、逾時（撤回分享或斷線後不再送）要放掉預留，否則容量一直
-- 被佔住。預留加新片段超過上限＝在清槽、扣額度之前拒收，已存的片段不為它白清。
--   違規證明：beginClip 不算別人的預留＝(interleave)(restart) 紅；預留不看逾時＝(stale) 紅；失敗不放掉預留＝(fail) 紅；
--   放不下仍照清＝(keep-stored) 紅。
scenario("server: interleaved uploads from two players stay within the global cap")
do
    S._reset()
    for k in pairs(files) do if string.find(k, ROOT, 1, true) == 1 then files[k] = nil end end
    nowMs = nowMs + 3600000
    S.capOverride = 100
    local A, B = "玩家/One:?", "Second"
    local function rx2(user, id, q, n, len, size)
        serverUser = user
        nowMs = nowMs + 1000
        return S.receive(player0, { id = id, q = q, n = n, k = "clip", len = len, kind = "contact", pri = 2,
            rev = "1214", data = string.rep("x", size) })
    end
    local function stored(folder, slot)
        local fo = S._stats().folders[folder]
        return fo ~= nil and fo.slots[slot] ~= nil
    end
    local function restart()
        S._reset()
        serverUser = A
        S.receive(player0, { id = 9999, q = 1, n = 1, k = "sum", data = '{"t":"sum"}' })
        return S._stats()
    end
    check(rx2("Third", 9100, 1, 1, 40, 40), "(interleave) an older clip from a third player is stored")
    check(not rx2(A, 9109, 1, 2, 40, 40), "(invalid) no space left for next chunk at begin")
    check(rx2(A, 9110, 1, 3, 40, 20) and not rx2(A, 9110, 2, 3, 40, 20), "(invalid) no space left for final chunk")
    check(rx2(B, 9111, 1, 2, 30, 29) and stored("Third", 1), "(invalid) impossible continuation releases its reservation")
    check(not rx2(B, 9111, 2, 2, 30, 2), "(invalid) too long final chunk")
    check(rx2(A, 9104, 1, 2, 40, 20), "(invalid) A reserves 40")
    check(not rx2(B, 9105, 1, 1, 30, 31), "(invalid) first chunk already exceeds its declaration")
    checkEq(files[ROOT .. "Third/clip-01.log"], string.rep("x", 40), "(invalid) refused first chunk preserves the existing file")
    check(not rx2(A, 9106, 2, 2, 40, 0), "(invalid) unrelated malformed continuation")
    check(not rx2(B, 9107, 1, 1, 70, 70), "(invalid) unrelated id cannot release A's reservation")
    check(not rx2(A, 9104, 2, 2, 40, 0), "(invalid) empty continuation cancels its own message")
    check(rx2(B, 9108, 1, 2, 30, 15), "(invalid) B can now reserve 30")
    check(not rx2(B, 9108, 2, 3, 30, 15), "(invalid) inconsistent chunk count aborts")
    check(not rx2(B, 9108, 2, 2, 30, 15), "(invalid) aborted reservation cannot resume with the original count")
    check(stored("Third", 1) and restart().total == 40, "(invalid) original slot and index survive restart")
    check(rx2(A, 9101, 1, 2, 50, 25), "(interleave) player A begins a 50-char clip")
    check(rx2(B, 9102, 1, 2, 50, 25), "(interleave) player B begins a 50-char clip while A is still sending")
    check(rx2(A, 9101, 2, 2, 50, 25), "(interleave) A completes")
    check(rx2(B, 9102, 2, 2, 50, 25), "(interleave) B completes")
    local st = S._stats()
    check(st.total <= 100, "(interleave) both completed clips fit the cap (total " .. st.total .. ")")
    check(stored("玩家_One__", 1) and stored("Second", 1), "(interleave) both new clips are kept")
    check(not stored("Third", 1), "(interleave) the oldest clip made room for the reservation")
    st = restart()
    check(st.total <= 100, "(restart) the total rebuilt from the index is still within the cap (total " .. st.total .. ")")
    checkEq(st.live, 2, "(restart) both clips survive the restart")
    -- 失敗：A 的第 3 塊跳號被拒，預留放掉；B 接著要 50，原本存的 B 那段不必讓位
    check(rx2(A, 9201, 1, 3, 30, 10), "(fail) A begins a 30-char clip")
    check(not rx2(A, 9201, 3, 3, 30, 10), "(fail) A's out-of-order chunk is refused")
    check(rx2(B, 9202, 1, 1, 50, 50), "(fail) B's 50-char clip is accepted")
    check(stored("Second", 1) and stored("Second", 2), "(fail) A's dead upload no longer holds room: B's earlier clip is kept")
    checkEq(S._stats().total, 100, "(fail) total")
    -- 撤回分享（或斷線）：A 開了一段之後就不再送。逾時前放不下＝拒收且不動已存的；逾時後預留不再算
    check(rx2(A, 9301, 1, 2, 40, 20), "(stale) A begins a 40-char clip and then stops sending")
    st = S._stats()
    local live0, total0 = st.live, st.total
    check(live0 == 1 and stored("Second", 2), "(keep-stored) B's newer clip is still stored")
    local used = st.budget[B].used
    check(not rx2(B, 9302, 1, 1, 70, 70), "(keep-stored) B's 70-char clip cannot fit next to A's live reservation: refused")
    st = S._stats()
    check(st.live == live0 and st.total == total0, "(keep-stored) nothing stored was cleared for the refused clip")
    checkEq(st.budget[B].used, used, "(keep-stored) reservation rejection did not spend B's hourly allowance")
    nowMs = nowMs + 300001
    check(rx2(B, 9303, 1, 1, 70, 70), "(stale) after A's upload went stale its reservation no longer counts")
    nowMs = nowMs - 5000
    check(not rx2(A, 9301, 2, 2, 40, 20), "(stale) a clock rollback cannot resurrect the expired message")
    check(S._stats().total <= 100, "(stale) total within cap")
    st = restart()
    check(st.total <= 100, "(restart) still within the cap after failures and a withdrawal (total " .. st.total .. ")")
    -- 前例有一段 70 字元的片段，時間戳還在回撥後的未來；先重建空庫才能填滿 32 槽。
    S._reset()
    for k in pairs(files) do if string.find(k, ROOT, 1, true) == 1 then files[k] = nil end end
    for i = 1, S.SLOTS do
        check(rx2(B, 9400 + i, 1, 1, 1, 1), "(full) fill each of B's slots")
    end
    checkEq(S._stats().live, S.SLOTS, "(full) B owns every slot before A begins")
    used = S._stats().budget[B].used
    check(not rx2(B, 9498, 1, 1, 46, 45) and S._stats().live == S.SLOTS and S._stats().budget[B].used == used,
        "(full) short single chunk cannot evict any stored clip or spend budget")
    S.capOverride = 30000
    check(not rx2(B, 9499, 1, 2, S.CHUNK_MAX + 2, 1) and S._stats().live == S.SLOTS,
        "(full) even a maximum-sized continuation could not finish the clip")
    check(rx2(A, 9497, 1, 3, S.CHUNK_MAX + 3, 1) and not rx2(A, 9497, 2, 3, S.CHUNK_MAX + 3, 1),
        "(full) impossible remaining length releases reservation before final chunk")
    S.capOverride = 100
    check(rx2(A, 9500, 1, 2, 60, 25) and rx2(A, 9501, 1, 2, 55, 25), "(full) A replaces its own reservation")
    check(not rx2(A, 9500, 2, 2, 60, 25), "(full) a late chunk from A's earlier message is refused")
    nowMs = nowMs + 298000
    used = S._stats().budget[B].used
    check(not rx2(B, 9502, 1, 1, 46, 46), "(full) at exactly 300000ms A still holds its reservation")
    checkEq(S._stats().budget[B].used, used, "(full) refused upload costs no quota")
    for i = 1, S.SLOTS do
        check(stored("Second", i), "(full) refused upload does not displace B's slot " .. i)
    end
    nowMs = nowMs - 999
    check(rx2(B, 9503, 1, 1, 46, 46), "(full) reservation released at 300001ms")
    S.capOverride = nil
    serverUser = A
end

-- 1004e 越野推力 KPI：推力夠不夠要看自己的紀錄。想加速＝目標−實速 ≥6、前進、沒強制煞車；相鄰兩筆都想加速且同地表才算一對。
-- 違規證明：門檻改成 >6＝oaMs 600 紅；不看同地表＝paMs／oaMs 紅；不排除煞車＝paMs 紅；不擋原始間隔＝paMs 紅；
-- 低加速看錯對＝olMs 紅；oMs 不濾跟線＝oMs 紅。
scenario("1004e offroad accel KPI: wanted-accel pairs per surface, low accel, assist and boost time")
nowMs = nowMs + 3600000
start()
local drive1 = nowMs
local function off(extra)
    local t = { capReason = "profile", frameMs = 16, physicalOffroad = true }
    for k, v in pairs(extra or {}) do t[k] = v end
    return t
end
drive(1000, { speed = 0, target = 0 })                                  -- 暖身：不想加速
drive(200, { speed = 10, target = 40, phys = off() })                   -- s1 起點
drive(200, { speed = 11, target = 40, phys = off({ assistForce = 500 }) }) -- 1.39 m/s²＝低加速、有輔助
drive(200, { speed = 13, target = 40, phys = off({ assistForce = 500, assistBoost = 3 }) }) -- 2.78、倍率頂
drive(200, { speed = 15, target = 40, phys = off({ accelAssist = 1, assistBoost = 2.5 }) }) -- 有輔助、倍率未頂
drive(200, { speed = 17, target = 23, phys = off() })                   -- 差剛好 6＝算
drive(200, { speed = 18, target = 23.9, phys = off() })                 -- 差 5.9＝不想加速，斷鏈
drive(200, { speed = 19, target = 40, phys = off() })                   -- 前一筆不想加速＝不成對
drive(200, { speed = 20, target = 40 })                                 -- 換鋪面＝不成對
drive(200, { speed = 22, target = 40 })                                 -- 鋪面對
drive(200, { speed = 24, target = 40 })                                 -- 鋪面對
drive(200, { speed = 26, target = 40, phys = { capReason = "blocked", frameMs = 16, forceBrakeLeft = 500 } }) -- 煞車＝排除
drive(200, { speed = 28, target = 40 })                                 -- 前一筆煞車＝不成對
drive(200, { speed = 30, target = 40 })                                 -- 鋪面對
pump(1000)                                                             -- 原始間隔 1.2s
drive(200, { speed = 32, target = 40 })                                 -- 跨間隔＝不成對
drive(400, { speed = 32, target = 32, phys = off() })                   -- 越野不想加速：只算 oMs
drive(400, { speed = 32, target = 40, mode = "unstick", phys = off() }) -- 非跟線：全不算
D.stop(0, "arrive")
pump(120000)
local sum1 = ""
for k, content in pairs(files) do
    if string.find(k, ROOT .. "summary-", 1, true) == 1 then
        for line in string.gmatch(content, "[^\n]+") do
            if string.find(line, '"drive":' .. string.format("%d", drive1) .. ",", 1, true) then sum1 = line end
        end
    end
end
local function num1(key) return tonumber(string.match(sum1, '"' .. key .. '":([%d%.%-]+)')) end
check(sum1 ~= "", "offroad KPI drive summary found")
checkEq(num1("oMs"), 1800, "offroad follow time: 7 wanted-segment + 2 cruise samples, unstick excluded")
checkEq(num1("oaMs"), 800, "offroad wanted pairs: 4 (exactly-6 counts, 5.9 breaks, surface change does not pair)")
checkEq(num1("oaDv"), 1.94, "offroad Δspeed 7 km/h = 1.94 m/s")
checkEq(num1("olMs"), 200, "offroad low-accel (<1.5 m/s²) pair time")
checkEq(num1("oasMs"), 600, "offroad pairs with forward assist (assistForce or accelAssist)")
checkEq(num1("obMs"), 200, "offroad pairs with assistBoost at 3")
checkEq(num1("paMs"), 600, "paved wanted pairs: 3 (braking and >1s gap excluded)")
checkEq(num1("paDv"), 1.67, "paved Δspeed 6 km/h = 1.67 m/s")
check(#sum1 < U.CHUNK, "summary still fits one chunk (" .. #sum1 .. ")")

-- 片段工具：依觸發時刻（index 第 9 欄）找片段列與檔案內容；片段內樣本的 ts 列表
local function clipByTrig(trig)
    local rows = indexRows("C")
    for i = #rows, 1, -1 do
        if tonumber(field(rows[i], 9)) == trig then
            local slot = tonumber(field(rows[i], 5))
            return rows[i], files[ROOT .. field(rows[i], 4) .. "/" .. string.format("clip-%02d.log", slot)] or ""
        end
    end
    return nil, ""
end
-- 1110c：片段裡的列是離觸發近的先送，這裡照 ts 排回時間順序（讀者一律這樣還原）
local function sampleTs(text)
    local out = {}
    for line in string.gmatch(text, "[^\n]+") do
        local ts = string.match(line, '^{"t":"s","ts":(%d+)')
        if ts then out[#out + 1] = tonumber(ts) end
    end
    table.sort(out)
    return out
end
-- [lo, hi) 內相鄰樣本的最小間隔與筆數
local function gapsIn(list, lo, hi)
    local minGap, n, prev = 1e9, 0, nil
    for i = 1, #list do
        local t = list[i]
        if t >= lo and t < hi then
            n = n + 1
            if prev and t - prev < minGap then minGap = t - prev end
            prev = t
        end
    end
    return minGap, n
end

-- 1010 片段容量：正式服 rev≥1005 片段約 600 段有 62 段 full、觸發後中位只剩 3.9 秒（事前窗佔預算八成七），29 段 unstick
-- 只有 13 段看得到 success／timeout。full 之後樣本不收、窗內事件照收到窗結束（首行 evx＝筆數），預算＝min(CLIP_EV_MAX,
-- 整段 CLIP_TOTAL_MAX 的剩額)；事前窗本身超過 CLIP_MAX 時捨最舊的。整段 ≤ CLIP_TOTAL_MAX：伺服器上限維持 0.27.x 的 1000000
-- （DoLuaChecksum=false，發版到重啟之間新客戶端會連上舊伺服器，超過整段拒收）。
-- 違規證明：full 仍收窗＝(full) success／timeout 紅；full 後事件不收＝同上；不夾整段＝(total) 紅；事件不設 CLIP_EV_MAX＝(evmax) 紅；
-- 首行不寫 evx＝(evx) 紅；事前窗不夾 CLIP_MAX＝(bound) 紅；固定列過長不捨舊列＝(total-fixed) 紅；伺服器加大＝(server) 紅。
scenario("1010 full clip: window events keep coming on their own budget until the window closes")
nowMs = nowMs + 3600000
start()
local fat = { capReason = string.rep("x", 6000), frameMs = 16 }
drive(31000, { phys = fat })                               -- 事前窗 ≈155 筆 × 6KB＞CLIP_MAX：觸發當下就 full
D.event(0, "unstick", { phase = "start" })
local fullTrig = nowMs
drive(8000, { phys = fat, mode = "unstick" })
D.event(0, "unstick", { phase = "timeout" })
for _ = 1, 30 do D.event(0, "progress", { phase = "suspect", detail = string.rep("d", 5000) }) end -- 150KB＞CLIP_EV_MAX
D.event(0, "unstick", { phase = "start" })
drive(6000, { phys = fat, mode = "unstick" })
D.event(0, "unstick", { phase = "success" })
drive(12000, { phys = fat })                               -- 安靜 QUIET_MS 後收窗
D.stop(0, "arrive")
pump(200000)
local fullRow, fullClip = clipByTrig(fullTrig)
check(fullRow ~= nil, "(server) the full clip with extra events is accepted and indexed")
local fullHead = string.match(fullClip, "^[^\n]*") or ""
check(string.find(fullHead, '"full":true', 1, true) ~= nil, "(full) clip head says full")
checkEq(count(fullClip, '"n":"unstick","phase":"timeout"'), 1, "(full) unstick timeout after full is in the clip")
checkEq(count(fullClip, '"n":"unstick","phase":"success"'), 1, "(full) unstick success after full is in the clip")
local progN = count(fullClip, '"n":"progress"')
check(progN >= 15 and progN < 30, "(bound) 5KB events beyond the event budget are dropped (" .. progN .. " of 30 kept)")
local evx = tonumber(string.match(fullHead, '"evx":(%d+)'))
checkEq(evx, progN + 3, "(evx) clip head counts the events kept after full (timeout, start, success + progress)")
local fullTs = sampleTs(fullClip)
check(#fullTs > 0 and fullTs[#fullTs] <= fullTrig, "(full) no samples after full")
check(#fullClip <= U.CLIP_TOTAL_MAX, "(total) the whole clip text stays <= CLIP_TOTAL_MAX (" .. #fullClip .. ")")
checkEq(S.CLIP_MAX, 1000000, "(server) server CLIP_MAX stays at the 0.27.x limit: old and new servers share one limit")
check(U.CLIP_TOTAL_MAX < 1000000, "(server) client total limit is below the old server's 1,000,000")
-- 樣本很大、full 時樣本才 84 萬：整段剩額比 CLIP_EV_MAX 大，事件由 CLIP_EV_MAX 限住
nowMs = nowMs + 3600000
start()
local wide = { capReason = "profile", frameMs = 16, controlState = string.rep("y", 60000) }
-- 窗前事件 75KB：整段剩額要先讓給 full 後的事件，窗前事件只拿剩下的（不讓＝(total) 紅）
for _ = 1, 15 do D.event(0, "dyn", { phase = "dirty", detail = string.rep("p", 5000) }) end
drive(4000, { phys = wide })
D.event(0, "unstick", { phase = "start" })
local evTrig = nowMs
drive(1000, { phys = wide, mode = "unstick" })
for _ = 1, 150 do D.event(0, "progress", { phase = "suspect", detail = string.rep("d", 1000) }) end -- 細粒度：吃滿 CLIP_EV_MAX
drive(12000, { phys = wide })
D.stop(0, "arrive")
pump(400000)
local _, evClip = clipByTrig(evTrig)
local evProg = count(evClip, '"n":"progress"')
check(evClip ~= "" and string.find(evClip, '"full":true', 1, true) ~= nil, "(evmax) the wide-sample clip is full")
check(evProg >= 80 and evProg <= math.floor(U.CLIP_EV_MAX / 1050),
    "(evmax) events after full are held to CLIP_EV_MAX when the total leaves more room (" .. evProg .. " of 150 kept)")
check(#evClip <= U.CLIP_TOTAL_MAX, "(total) pre-window events only get what full-window events leave (" .. #evClip .. ")")
-- 首行異常長（出事當下的 cap 字串 20 萬字元）：固定列＋滿樣本（4 筆 80 萬）超過整段上限，捨最舊的窗內列
nowMs = nowMs + 3600000
start()
local huge = { capReason = string.rep("z", 200000), frameMs = 16 }
drive(3000, { phys = huge })
D.event(0, "unstick", { phase = "start" })
local hugeTrig = nowMs
drive(6000, { phys = huge })
D.stop(0, "arrive")
pump(400000)
local hugeRow, hugeClip = clipByTrig(hugeTrig)
check(hugeRow ~= nil and #hugeClip > 0 and #hugeClip <= U.CLIP_TOTAL_MAX,
    "(total-fixed) an oversize head still fits CLIP_TOTAL_MAX by dropping the oldest window lines (" .. #hugeClip .. ")")
-- success 在預算內那一種：事件少時 full 之後的 success 也收到
nowMs = nowMs + 3600000
start()
drive(31000, { phys = fat })
D.event(0, "unstick", { phase = "start" })
local fullTrig2 = nowMs
drive(8000, { phys = fat, mode = "unstick" })
D.event(0, "unstick", { phase = "success" })
drive(12000, { phys = fat })
D.stop(0, "arrive")
pump(200000)
local _, fullClip2 = clipByTrig(fullTrig2)
checkEq(count(fullClip2, '"n":"unstick","phase":"success"'), 1, "(full) unstick success 8s after a full trigger is in the clip")
check(#fullClip2 > 0 and #fullClip2 <= U.CLIP_MAX + 20000, "(bound) pre-window alone is held to CLIP_MAX (" .. #fullClip2 .. ")")
-- full 的片段只剩事件在收：另一種事故（配額內）先收掉它、開自己的片段（帶事前窗與樣本），不併進去只升級優先級。
-- 違規證明：full 時照舊併入＝(yield) 紅。
nowMs = nowMs + 3600000
start()
drive(31000, { phys = fat })
D.event(0, "unstick", { phase = "start" })
local fullTrig3 = nowMs
drive(3000, { phys = fat, mode = "unstick" })
local contactTrig = nowMs + 200
drive(200, { phys = fat, contact = true })
drive(12000, { phys = fat })
D.stop(0, "arrive")
pump(200000)
local row3, clip3 = clipByTrig(fullTrig3)
local rowC = clipByTrig(contactTrig)
checkEq(field(rowC or "", 7), "contact", "(yield) a contact during a full unstick clip gets its own clip")
checkEq(field(row3 or "", 7), "unstick", "(yield) the full unstick clip keeps its kind")
checkEq(tonumber(string.match(clip3, '"end":(%d+)')), contactTrig, "(yield) the full clip closes when the new one opens")

-- 1010 上傳片段降頻（跳過已編好的列）：事前窗早於觸發 PRE_THIN_BEFORE_MS 的樣本、觸發 THIN_AFTER_MS 之後的樣本都降到 5Hz，
-- 觸發前最後 10 秒與觸發後 5 秒保留 10Hz；本機紀錄照 10Hz。
-- 違規證明：不降頻＝(thin) 紅；從觸發就降＝(early) 紅；事前窗不降＝(pre-thin) 紅；事前窗整段都降＝(pre-keep) 紅；
-- 降頻動到本機紀錄＝(local) 紅。
scenario("1010 upload clip thins samples to 5 Hz (pre-window before t0-10s, post after t0+5s); the local session keeps 10 Hz")
nowMs = nowMs + 3600000
MDAD.HUD.telemetryEnabled = function() return true end
start()
local function crit(ms, opts)
    local stop = nowMs + ms
    while nowMs < stop do
        nowMs = nowMs + 100
        U.tick()
        sample(opts)
    end
end
crit(25000, { mode = "unstick" })
D.event(0, "unstick", { phase = "start" })
local thinTrig = nowMs
crit(12000, { mode = "unstick" })
D.event(0, "unstick", { phase = "success" })
crit(8000)
D.stop(0, "arrive")
MDAD.HUD.telemetryEnabled = function() return false end
pump(120000)
local _, thinClip = clipByTrig(thinTrig)
local thinTs = sampleTs(thinClip)
local g0, n0 = gapsIn(thinTs, thinTrig + 1, thinTrig + U.THIN_AFTER_MS) -- 觸發那筆在事前窗裡，從下一筆量
local g1, n1 = gapsIn(thinTs, thinTrig + U.THIN_AFTER_MS, thinTrig + 12000)
check(g0 == 100 and n0 >= 45, "(early) the first 5 s after the trigger keep 10 Hz (min " .. g0 .. ", n " .. n0 .. ")")
check(g1 >= U.THIN_GAP_MS and n1 >= 30, "(thin) samples after 5 s are >= 200ms apart (min " .. g1 .. ", n " .. n1 .. ")")
local gp, np = gapsIn(thinTs, thinTrig - U.PRE_MS + 1, thinTrig - U.PRE_THIN_BEFORE_MS)
local gk, nk = gapsIn(thinTs, thinTrig - U.PRE_THIN_BEFORE_MS, thinTrig + 1)
check(gp >= U.THIN_GAP_MS and np >= 45, "(pre-thin) pre-window samples older than 10 s are >= 200ms apart (min " .. gp .. ", n " .. np .. ")")
check(gk == 100 and nk >= 95, "(pre-keep) the last 10 s before the trigger keep 10 Hz (min " .. gk .. ", n " .. nk .. ")")
local localText = ""
for k, content in pairs(files) do
    if string.find(k, "Telemetry/session%-%d+%.log$") and string.find(content, '"ts":' .. thinTrig, 1, true) then
        localText = content
    end
end
local localTs = sampleTs(localText)
local lg, ln = gapsIn(localTs, thinTrig + U.THIN_AFTER_MS, thinTrig + 12000)
check(lg == 100 and ln >= 65, "(local) the local session keeps 10 Hz after 5 s (min " .. lg .. ", n " .. ln .. ")")
local lpg, lpn = gapsIn(localTs, thinTrig - U.PRE_MS + 1, thinTrig - U.PRE_THIN_BEFORE_MS)
check(lpg == 100 and lpn >= 95, "(local) the local session keeps 10 Hz before t0-10s (min " .. lpg .. ", n " .. lpn .. ")")

-- 1010 偏離常駐線 KPI（摘要 offMs／offN／offMax）與 offset 片段：玩家回報「繞完一直走路邊」沒事故就完全沒錄到。
-- 有主的偏移不算：繞行 AVOID、RETURN、判堵 HOLD、殭屍軟縫 zln、調頭（|att| ≥ π/2）、接回保護 sg、起步越野接線（rs < apr）；
-- 鏈式停留（lc）量車身−夾過的常駐線 rsl（鏈著時 ld 對的是停留 lane；rsd 沒夾路寬）。連續 ≥2 秒才算一段，單段 OFF_CLIP_MS（1012 起
-- 5 秒，原 8 秒）觸發 offset（pri 4）。
-- 違規證明：拿掉任一項排除＝(owned) offN／offMs 紅；鏈式不改量＝(chain) 紅；鏈式量沒夾的 rsd＝(chain-rsd) 紅；
-- 短於 2 秒也算＝(short) 紅；不觸發片段／伺服器 KINDS 漏 offset＝(clip) 紅。
scenario("1010 offset KPI: unowned lateral offset > 1m for >= 2s; owned offsets excluded; OFF_CLIP_MS raises an offset clip")
nowMs = nowMs + 3600000
start()
local offDrive = nowMs
local function ln(extra)
    local t = { capReason = "profile", frameMs = 16, controlState = "TRACK", latDev = 0.2, expectedLane = 0,
        residentBias = 0 }
    for k, v in pairs(extra or {}) do t[k] = v end
    return t
end
D.event(0, "route", { phase = "ready", approach = 50 })
drive(4000, { rs = 20, lat = 2.5, phys = ln({ latDev = 2.5 }) })                    -- 起步越野接線
drive(1000, { rs = 100, phys = ln() })
drive(4000, { rs = 100, lat = 2.5, phys = ln({ latDev = 2.5, controlState = "AVOID" }) })
drive(1000, { rs = 100, phys = ln() })
drive(4000, { rs = 100, lat = 2.5, phys = ln({ latDev = 2.5, controlState = "RETURN" }) })
drive(1000, { rs = 100, phys = ln() })
drive(4000, { rs = 100, lat = 2.5, phys = ln({ latDev = 2.5, controlState = "HOLD" }) })
drive(1000, { rs = 100, phys = ln() })
drive(4000, { rs = 100, lat = 2.5, phys = ln({ latDev = 2.5, zombieLane = 2.5 }) })
drive(1000, { rs = 100, phys = ln() })
drive(4000, { rs = 100, lat = 2.5, phys = ln({ latDev = 2.5, routeHeadingError = 2.8 }) }) -- 調頭
drive(1000, { rs = 100, phys = ln() })
drive(4000, { rs = 100, lat = 2.5, phys = ln({ latDev = 2.5, startGuard = true }) })  -- 接回保護
drive(1000, { rs = 100, phys = ln() })
drive(4000, { rs = 100, lat = 2.5, mode = "unstick", phys = ln({ latDev = 2.5 }) })
drive(1000, { rs = 100, phys = ln() })
drive(1600, { rs = 100, lat = 1.6, phys = ln({ latDev = 1.6 }) })                    -- 8 筆＝1.4s：太短
drive(1000, { rs = 100, phys = ln() })
local offStart = nowMs + 200
drive(9000, { rs = 100, lat = -1.6, phys = ln({ latDev = -1.6 }) })                  -- 45 筆＝8.8s：一段＋片段
drive(1000, { rs = 100, phys = ln() })
drive(3000, { rs = 100, lat = 2.5, phys = ln({ latDev = 0.1, laneChained = true, residentLane = 0 }) }) -- 鏈著：離常駐線 2.5
-- 鏈著、離夾過的常駐線 0.6：不算（沒夾的 rsd 2.5＝彎內側／窄段的原值，量它會誤算）
drive(3000, { rs = 100, lat = 0.6, phys = ln({ latDev = 0.1, laneChained = true, residentLane = 0, residentBias = 2.5 }) })
drive(2000, { rs = 100, phys = ln() })
D.stop(0, "arrive")
pump(120000)
local offSum = ""
for k, content in pairs(files) do
    if string.find(k, ROOT .. "summary-", 1, true) == 1 then
        for line in string.gmatch(content, "[^\n]+") do
            if string.find(line, '"drive":' .. string.format("%d", offDrive) .. ",", 1, true) then offSum = line end
        end
    end
end
local function numO(key) return tonumber(string.match(offSum, '"' .. key .. '":([%d%.%-]+)')) end
check(offSum ~= "", "offset drive summary found")
checkEq(numO("offN"), 2, "(owned)(short)(chain) two segments: the 8.8s unowned one and the 2.8s chained one")
checkEq(numO("offMs"), 8800 + 2800, "(owned)(chain) offMs = 8.8s + 2.8s")
checkEq(numO("offMax"), 8800, "longest segment 8.8s")
check(#offSum < U.CHUNK, "summary still fits one chunk (" .. #offSum .. ")")
local offRow = clipByTrig(offStart + U.OFF_CLIP_MS)
check(offRow ~= nil, "(clip) an offset clip is raised OFF_CLIP_MS into the segment and indexed")
checkEq(field(offRow or "", 7), "offset", "(clip) kind offset")
checkEq(field(offRow or "", 8), "4", "(clip) offset priority 4")

-- 1010 新客戶端＋舊伺服器（正式服 DoLuaChecksum=false：發版到伺服器重啟之間新客戶端會連上 0.27.x 伺服器）。舊伺服器＝
-- 8063441 的 MDAD_UploadServer 常數：CLIP_MAX 1000000、KINDS 沒有 offset。非 offset 片段（含塞滿＋full 後事件的）全收；
-- offset 被拒（已知坑：佔用一個片段配額，伺服器重啟後恢復）。
-- 違規證明：客戶端不夾整段＝(old) full 片段被拒紅。
scenario("1010 new client + 0.27.x server: every non-offset clip accepted, offset rejected")
local OLD_SERVER_CLIP_MAX = 1000000
local srvSrc = io.open(MEDIA .. "server/MDAD_UploadServer.lua", "r"):read("*a")
local nClip, nKinds
srvSrc, nClip = string.gsub(srvSrc, "local CLIP_MAX = %d+", "local CLIP_MAX = " .. OLD_SERVER_CLIP_MAX)
srvSrc, nKinds = string.gsub(srvSrc, "detour = true, offset = true }", "detour = true }")
checkEq(nClip + nKinds, 2, "old-server constants patched (CLIP_MAX, KINDS)")
local newServer = MDADUploadServer
client = false
assert(load(srvSrc))()
client = true
local oldServer = MDADUploadServer
checkEq(oldServer.CLIP_MAX, OLD_SERVER_CLIP_MAX, "old server limit")
nowMs = nowMs + 3600000
start()
drive(31000, { phys = fat })
D.event(0, "unstick", { phase = "start" })
local oldTrig = nowMs
drive(8000, { phys = fat, mode = "unstick" })
D.event(0, "unstick", { phase = "timeout" })
for _ = 1, 30 do D.event(0, "progress", { phase = "suspect", detail = string.rep("d", 5000) }) end
drive(12000, { phys = fat })
D.stop(0, "arrive")
pump(400000)
local oldRow, oldClip = clipByTrig(oldTrig)
check(oldRow ~= nil and string.find(oldClip, '"full":true', 1, true) ~= nil,
    "(old) a full clip with events after full is accepted by the 0.27.x server (" .. #oldClip .. ")")
checkEq(count(oldClip, '"n":"unstick","phase":"timeout"'), 1, "(old) the unstick result reaches the 0.27.x server")
nowMs = nowMs + 3600000
start()
drive(1000, { rs = 100, phys = ln() })
local oldOffStart = nowMs + 200
drive(9000, { rs = 100, lat = -1.6, phys = ln({ latDev = -1.6 }) })
drive(6000, { rs = 100, phys = ln() })
D.stop(0, "arrive")
pump(400000)
checkEq(clipByTrig(oldOffStart + U.OFF_CLIP_MS), nil, "(old) the 0.27.x server rejects the offset kind")
MDADUploadServer = newServer
S._reset()

-- 1010c 掛車不在世界（tow lost alive=false）：Driver 把診斷收尾延後、脫開後 1s／5s 各記一筆 tow relook，之後才 D.stop(TrailerLost)。
--   (tl-trig) tow lost 事件當下就觸發 trailer 片段（trig＝脫開時間），兩筆 relook 落在同一段；延後的 finish 不再開一段。
--   (tl-sum)  摘要一份，end／dur 以脫開時間計（不含延後的回看）。
--   (tl-join) lost 併入已開著的 contact 片段（同 pri、kind 留 contact、不設 trailer 冷卻）：延後 finish 時那段已收，仍不得重開 trailer 段。
--   違規證明：拿掉 U.event 的 lost 觸發＝(tl-trig) 紅；摘要用 finish 時間＝(tl-sum) 紅；finish 照舊觸發 TrailerLost＝(tl-join) 紅。
scenario("1010c trailer lost with deferred relook: clip at lost time, relook inside, one summary, no duplicate clip")
local function sumLines(d0)
    local n, last = 0, nil
    for k, v in pairs(files) do
        if string.find(k, ROOT .. "summary-", 1, true) == 1 then
            for line in string.gmatch(v, "[^\n]+") do
                if string.find(line, '"drive":' .. tostring(d0) .. ",", 1, true) then n, last = n + 1, line end
            end
        end
    end
    return n, last or ""
end
-- 這趟（index 第 15 欄 drive）的片段列；伺服器槽滿會覆蓋舊列，不能拿總列數比
local function clipsOf(d0)
    local out = {}
    local rows = indexRows("C")
    for i = 1, #rows do if tonumber(field(rows[i], 15)) == d0 then out[#out + 1] = rows[i] end end
    return out
end
nowMs = nowMs + 3600000
start()
local tlDrive = nowMs
drive(3000)
local lostAt = nowMs
D.event(0, "tow", { phase = "lost", alive = false, vid = 42, rmw = true, ox = 10592, oy = 9800, od = 7.5 })
pump(1000)
D.event(0, "tow", { phase = "relook", dt = 1000, vid = 42, found = true, same = false, fsc = "Base.SmallCar", sn = 1, sd = 3,
    sv = 99, rmw = true })
pump(4000)
D.event(0, "tow", { phase = "relook", dt = 5000, vid = 42, found = false, sn = 0, rmw = true })
D.stop(0, "UI_MinidoracatAutoDrive_TrailerLost")
pump(120000)
local tlRow, tlText = clipByTrig(lostAt)
checkEq(#clipsOf(tlDrive), 1, "(tl-trig) one clip for the deferred trailer lost")
check(tlRow ~= nil and field(tlRow, 7) == "trailer", "(tl-trig) trailer clip triggered at the lost event (trig = lost time)")
checkEq(count(tlText, '"phase":"relook"'), 2, "(tl-trig) both relook events inside the clip")
check(string.find(tlText, '"ox":10592', 1, true) ~= nil, "(tl-trig) lost event keeps the new ox field")
check(string.find(tlText, '"fsc":"Base.SmallCar"', 1, true) ~= nil and string.find(tlText, '"sv":99', 1, true) ~= nil,
    "(tl-trig) relook event keeps fsc and sv (EK)")
local tlSumN, tlSum = sumLines(tlDrive)
checkEq(tlSumN, 1, "(tl-sum) one summary")
checkEq(tonumber(string.match(tlSum, '"end":(%d+)')), lostAt, "(tl-sum) summary end = lost time")
checkEq(tonumber(string.match(tlSum, '"dur":(%d+)')), lostAt - tlDrive, "(tl-sum) summary dur ends at lost time")
nowMs = nowMs + 3600000
start()
local tjDrive = nowMs
drive(3000)
drive(400, { contact = true })
drive(600)
D.event(0, "tow", { phase = "lost", alive = false, vid = 42 })
pump(1000)
D.event(0, "tow", { phase = "relook", dt = 1000, vid = 42, found = false })
pump(4000)
D.event(0, "tow", { phase = "relook", dt = 5000, vid = 42, found = false })
D.stop(0, "UI_MinidoracatAutoDrive_TrailerLost")
pump(120000)
local tjRows = clipsOf(tjDrive)
checkEq(#tjRows, 1, "(tl-join) lost joined the open contact clip; the deferred finish opens no second clip")
checkEq(field(tjRows[1] or "", 7), "contact", "(tl-join) the joined clip keeps kind contact")

-- 1011a 自動掛回：tow lost 觸發的 trailer 片段收到掛回結束（Driver rehitch 模式的樣本整段算異常，安靜 QUIET_MS 不收窗）；
--   掛回中的鎖輪（fbw=rehitch）不記急煞事故。違規證明：拿掉 mode rehitch 的異常＝(rh-win) 紅；拿掉 why ~= "rehitch"＝(rh-brake) 紅。
scenario("1011a rehitch: the trailer clip stays open through the rehitch and its brakes are not brake incidents")
nowMs = nowMs + 3600000
start()
local rhDrive = nowMs
drive(3000)
local rhAt = nowMs
D.event(0, "tow", { phase = "lost", alive = false, vid = 42 })
D.event(0, "tow", { phase = "rh-arm", vid = 42, attempt = 1 })
-- Driver sampleRecovery 的目標速度是 0（不會被「要走卻不動」的停滯規則撐開窗）
drive(4000, { speed = 20, target = 0, mode = "rehitch", phys = { capReason = "profile", frameMs = 16, forceBrakeLeft = 900,
    forceBrakeWhy = "rehitch" } })
drive(14000, { speed = 0, target = 0, mode = "rehitch" })
D.event(0, "tow", { phase = "rh-done", vid = 42, moved = 15 })
drive(8000)
D.stop(0, "arrive")
pump(120000)
local _, rhText = clipByTrig(rhAt)
checkEq(#clipsOf(rhDrive), 1, "(rh-win) one trailer clip for the whole rehitch")
check(string.find(rhText or "", '"phase":"rh-done"', 1, true) ~= nil, "(rh-win) rh-done 18 s after the lost is inside the clip")
local _, rhSum = sumLines(rhDrive)
check(string.find(rhSum, '["brake"', 1, true) == nil and string.find(rhSum, '["trailer"', 1, true) ~= nil,
    "(rh-brake) the rehitch lock-brake is not a brake incident")

-- 1012 EngineOff（引擎沒在轉／電瓶沒電）交還出 fault 片段（pri 1）；不在 STOP_KIND 的交還（NotDriver）照舊不出。
--   違規證明：STOP_KIND 拿掉 EngineOff＝(eng) 紅。
scenario("1012 EngineOff handback raises a fault clip; other unmapped stop keys still do not")
do
    nowMs = nowMs + 3600000
    start()
    local d0 = nowMs
    drive(3000)
    D.stop(0, "UI_MinidoracatAutoDrive_EngineOff")
    pump(60000)
    local rows = clipsOf(d0)
    checkEq(#rows, 1, "(eng) EngineOff handback: one clip")
    checkEq(field(rows[1] or "", 7), "fault", "(eng) kind fault (same as UnsupportedVehicle; server KINDS unchanged)")
    checkEq(field(rows[1] or "", 8), "1", "(eng) priority 1")
    nowMs = nowMs + 3600000
    start()
    d0 = nowMs
    drive(3000)
    D.stop(0, "UI_MinidoracatAutoDrive_NotDriver")
    pump(60000)
    checkEq(#clipsOf(d0), 0, "(eng-neg) an unmapped stop key raises no clip")
    -- 1224a 插著充電線的停止是玩家自己插的線，不是故障：不出片段。違規證明：STOP_KIND 加 PluggedIn＝紅。
    nowMs = nowMs + 3600000
    start()
    d0 = nowMs
    drive(3000)
    D.stop(0, "UI_MinidoracatAutoDrive_PluggedIn")
    pump(60000)
    checkEq(#clipsOf(d0), 0, "(plug-neg) a plugged-in stop raises no clip")
end

-- 1110c：自己的車低於地板／翻覆的交還出 fault 片段；片段首行 at 帶觸發當下的航向、物理高度（相對樓層）、車身朝上程度；
-- 固定列之後的列離觸發時刻由近到遠（首行 "ord":"near"），只收到第一塊也涵蓋觸發前後。
--   違規證明：STOP_KIND 拿掉 VehicleSunk＝(sunk) 紅；at 不帶 pz＝(at) 紅；encodePhys 不寫 pz／vup＝(at) 樣本那條紅；
--   照舊由舊到新送＝(near)(cut) 紅；只看一側（先送完觸發前或觸發後那一側）＝(both) 紅；觸發前那一側同 ts 的列倒著放＝
--   (same-ts) 紅；合併前不照 ts 排序＝(skew) 紅；升級不換基準（cap.near）或不換 at＝(merge) 紅。
scenario("1110c sunk/overturned handback clips; clip head carries heading, physics height, up; lines go out nearest the trigger first")
do
    nowMs = nowMs + 3600000
    start()
    local d0 = nowMs
    D.event(0, "route", { phase = "cutover", src = "7,8;9,10", srcW = "5", srcS = "asphalt" })
    D.event(0, "dyn", { phase = "dirty", why = "key" })
    drive(35000) -- 超過 PRE_MS：路線點列與 dyn 落在窗前（路線＝固定列，dyn＝離觸發最遠、最後才送）
    D.event(0, "dodge", { phase = "commit" })
    D.event(0, "dodge", { phase = "release" })
    local low = { phys = { capReason = "profile", frameMs = 16, physZ = -0.52, upDot = 0.36 }, heading = 1.234 }
    drive(4000, low)
    -- 同一幀裡事件用呼叫當下的時間、之後才寫的樣本用幀首的時間：追加順序是 e@N+1 → s@N（時間倒著）
    local skew = nowMs + 200
    nowMs = skew + 1
    D.event(0, "dodge", { phase = "skew" })
    nowMs = skew - 100
    drive(1900, low)
    local trig = nowMs
    D.stop(0, "UI_MinidoracatAutoDrive_VehicleSunk")
    pump(120000)
    local rows = clipsOf(d0)
    checkEq(#rows, 1, "(sunk) VehicleSunk handback: one clip")
    checkEq(field(rows[1] or "", 7), "fault", "(sunk) kind fault")
    local _, text = clipByTrig(trig)
    local lines = {}
    for line in string.gmatch(text, "[^\n]+") do lines[#lines + 1] = line end
    local head = lines[1] or ""
    check(string.find(head, '"h":1.23,"pz":-0.52,"vup":0.36}', 1, true) ~= nil, "(at) clip head carries heading, pz, vup (" .. head .. ")")
    check(string.find(head, '"ord":"near"', 1, true) ~= nil, "(near) clip head marks the line order")
    check(string.find(lines[2] or "", '"t":"h"', 1, true) ~= nil and string.find(lines[3] or "", '"src":"7,8;9,10"', 1, true) ~= nil,
        "(near) header and route source stay right after the head")
    local sPz = 0
    for i = 2, #lines do
        if string.find(lines[i], '"t":"s"', 1, true) and string.find(lines[i], '"pz":-0.52,"vup":0.36', 1, true) then sPz = sPz + 1 end
    end
    check(sPz >= 20, "(at) sample lines carry pz and vup (" .. sPz .. " of them)")
    local prevD, mono, posCommit, posRelease, posSkew, posSkewS = -1, true, nil, nil, nil, nil
    for i = 4, #lines do
        local ts = tonumber(string.match(lines[i], '"ts":(%d+)'))
        local d = ts and math.abs(ts - trig) or -1
        if d < prevD then mono = false end
        prevD = d
        if string.find(lines[i], '"phase":"commit"', 1, true) then posCommit = i end
        if string.find(lines[i], '"phase":"release"', 1, true) then posRelease = i end
        if string.find(lines[i], '"phase":"skew"', 1, true) then posSkew = i end
        if ts == skew and string.find(lines[i], '"t":"s"', 1, true) then posSkewS = i end
    end
    check(#lines > 40 and mono, "(near) after the fixed lines every line is no closer to the trigger than the one before")
    check(posCommit and posRelease and posCommit + 1 == posRelease, "(same-ts) two events with the same ts keep their order")
    check(posSkew and posSkewS and posSkew + 1 == posSkewS,
        "(skew) an event stamped 1 ms after the sample that follows it goes out first (it is nearer the trigger)")
    check(string.find(lines[#lines] or "", '"n":"dyn"', 1, true) ~= nil, "(near) the pre-window event is the farthest line and goes last")
    -- 只收到第一塊（玩家斷線）：收到的樣本是觸發前連續的一段，一筆不缺
    check(#text > 2 * U.CHUNK, "(cut) the clip spans more than two chunks (" .. #text .. ")")
    local cut = string.match(string.sub(text, 1, U.CHUNK), "^(.*)\n") or ""
    local got, all = sampleTs(cut), sampleTs(text)
    local inRange = 0
    for i = 1, #all do if got[1] and all[i] >= got[1] then inRange = inRange + 1 end end
    check(#got >= 5 and got[#got] == all[#all], "(cut) the first chunk reaches the last sample before the trigger")
    checkEq(inRange, #got, "(cut) the first chunk holds a gap-free run of samples up to the trigger")
    -- 觸發前後都有列（contact，窗在觸發後繼續）：兩側交錯，第一塊同時有觸發前與觸發後的樣本
    nowMs = nowMs + 3600000
    start()
    drive(20000)
    local t2 = nowMs + 200
    drive(200, { contact = true })
    drive(8000)
    D.stop(0, "arrive")
    pump(120000)
    local _, text2 = clipByTrig(t2)
    local n2, both = 0, true
    prevD = -1
    for line in string.gmatch(text2, "[^\n]+") do
        n2 = n2 + 1
        local ts = n2 > 2 and tonumber(string.match(line, '"ts":(%d+)')) or nil
        if ts then
            if math.abs(ts - t2) < prevD then both = false end
            prevD = math.abs(ts - t2)
        end
    end
    check(n2 > 60 and both, "(both) with lines on both sides of the trigger, each line is no closer than the one before")
    got = sampleTs(string.match(string.sub(text2, 1, U.CHUNK), "^(.*)\n") or "")
    check(#got >= 5 and got[1] < t2 and got[#got] > t2,
        "(both) the first chunk has samples before and after the trigger (" .. tostring(got[1] and got[1] - t2) .. ".."
        .. tostring(got[#got] and got[#got] - t2) .. ")")
    nowMs = nowMs + 3600000
    start()
    d0 = nowMs
    drive(3000)
    D.stop(0, "UI_MinidoracatAutoDrive_VehicleOverturned")
    pump(60000)
    checkEq(field(clipsOf(d0)[1] or "", 7), "fault", "(over) VehicleOverturned handback: a fault clip")
    nowMs = nowMs + 3600000
    start()
    d0 = nowMs
    drive(3000)
    D.stop(0, "UI_MinidoracatAutoDrive_BrakeFault")
    pump(60000)
    checkEq(field(clipsOf(d0)[1] or "", 7), "fault", "(brake) BrakeFault handback: a fault clip")
    -- 交還併進還開著的 contact 片段（升級成 fault）：kind 是 fault、trig 仍是 contact 那刻、trig2＝交還那刻；
    -- 首行 at 與送出順序都以交還那刻為準（先送出去的是交還前幾秒，不是 contact 前後）
    nowMs = nowMs + 3600000
    start()
    drive(20000)
    t2 = nowMs + 200
    drive(200, { contact = true })
    drive(3000, low)
    local t3 = nowMs
    D.stop(0, "UI_MinidoracatAutoDrive_VehicleSunk")
    pump(120000)
    _, text2 = clipByTrig(t2)
    head = string.match(text2, "^[^\n]+") or ""
    check(string.find(head, '"kind":"fault"', 1, true) ~= nil and string.find(head, '"trig2":' .. t3, 1, true) ~= nil
            and string.find(head, '"pz":-0.52,"vup":0.36}', 1, true) ~= nil,
        "(merge) a handback merged into an open contact clip: kind fault, trig2 and at are the handback's (" .. head .. ")")
    n2, both, prevD = 0, true, -1
    for line in string.gmatch(text2, "[^\n]+") do
        n2 = n2 + 1
        local ts = n2 > 2 and tonumber(string.match(line, '"ts":(%d+)')) or nil
        if ts then
            if math.abs(ts - t3) < prevD then both = false end
            prevD = math.abs(ts - t3)
        end
    end
    check(n2 > 60 and both, "(merge) lines go out nearest the handback first, not nearest the contact")
end

-- 1012 摘要 tko／tkoA：takeover yield／manual 那刻最近一筆取樣的狀態（key spd tgt mode rem cap ctl）與距上一個異常（同 takeover
-- 片段的 lastAnomaly；1012 起含 uturn probe=obstructed）的 ms；沒有異常不寫 tkoA；resume 清掉；沒接手的趟不寫。
--   違規證明：不記 tko＝(tko) 紅；tkoA 在 trigger 之後算（＝0）＝(tkoA) 紅；沒有異常也寫 tkoA＝(tko-calm) 紅；resume 不清＝(tko-resume) 紅；
--   uturn obstructed 不算異常＝(tko-uturn) 紅；uturn done 帶的首探也算＝(tko-uturn-done) 紅。
scenario("1012 summary tko/tkoA: state at the takeover moment and ms since the last anomaly")
do
    local function tr(extra)
        local t = { capReason = "profile", frameMs = 16, controlState = "TRACK" }
        for k, v in pairs(extra or {}) do t[k] = v end
        return t
    end
    local function tkoOf(sum) return string.match(sum, '"tko":(%b{})') end
    local function tkoA(sum) return tonumber(string.match(sum, '"tkoA":(%-?%d+)')) end
    -- (tko-calm) 平順行駛、玩家用方向盤接手：tko 帶狀態，沒有異常＝沒有 tkoA
    nowMs = nowMs + 3600000
    start()
    local d0 = nowMs
    drive(3000, { phys = tr() })
    D.event(0, "takeover", { phase = "yield", key = "steer" })
    D.stop(0, "takeover")
    pump(60000)
    local _, sum = sumLines(d0)
    local tko = tkoOf(sum) or ""
    check(string.find(tko, '"key":"steer"', 1, true) and string.find(tko, '"spd":30', 1, true)
            and string.find(tko, '"tgt":40', 1, true) and string.find(tko, '"mode":"follow"', 1, true)
            and string.find(tko, '"rem":500', 1, true) and string.find(tko, '"cap":"profile"', 1, true)
            and string.find(tko, '"ctl":"TRACK"', 1, true),
        "(tko) summary records the takeover state (" .. tko .. ")")
    checkEq(tkoA(sum), nil, "(tko-calm) no anomaly before the takeover: no tkoA")
    check(#sum < U.CHUNK, "(tko) summary still fits one chunk (" .. #sum .. ")")
    -- (tkoA) 判堵 2 秒後踩煞車（manual）：tkoA＝最後一筆判堵樣本到接手
    nowMs = nowMs + 3600000
    start()
    d0 = nowMs
    drive(3000, { phys = tr({ controlState = "HOLD" }), blocked = true })
    drive(2000, { phys = tr() })
    D.event(0, "takeover", { phase = "manual", key = "brake" })
    D.stop(0, "takeover")
    pump(60000)
    _, sum = sumLines(d0)
    check(string.find(tkoOf(sum) or "", '"key":"brake"', 1, true) ~= nil, "(tkoA) manual takeover recorded with its key")
    checkEq(tkoA(sum), 2000, "(tkoA) ms from the last blocked sample to the takeover")
    -- (tko-resume) 讓位後恢復自駕、之後到站：不寫 tko
    nowMs = nowMs + 3600000
    start()
    d0 = nowMs
    drive(2000, { phys = tr() })
    D.event(0, "takeover", { phase = "yield", key = "forward" })
    drive(2000, { phys = tr() })
    D.event(0, "takeover", { phase = "resume", ms = 2000 })
    drive(2000, { phys = tr() })
    D.stop(0, "arrive")
    pump(60000)
    _, sum = sumLines(d0)
    check(sum ~= "" and tkoOf(sum) == nil and tkoA(sum) == nil, "(tko-resume) a resumed yield leaves no tko")
    -- (tko-uturn) 調頭探到擋算異常：1.4 秒後接手＝tkoA 1400 且開 takeover 片段；done 帶的首探 obstructed 不算
    nowMs = nowMs + 3600000
    start()
    d0 = nowMs
    drive(2000, { phys = tr() })
    D.event(0, "uturn", { phase = "probe", why = "gentle", probe = "obstructed", speed = 3 })
    drive(1400, { phys = tr() })
    D.event(0, "takeover", { phase = "yield", key = "steer" })
    D.stop(0, "takeover")
    pump(60000)
    _, sum = sumLines(d0)
    checkEq(tkoA(sum), 1400, "(tko-uturn) uturn probe obstructed counts as the last anomaly")
    checkEq(field(clipsOf(d0)[1] or "", 7), "takeover", "(tko-uturn) and raises the takeover clip")
    nowMs = nowMs + 3600000
    start()
    d0 = nowMs
    drive(2000, { phys = tr() })
    D.event(0, "uturn", { phase = "done", why = "aligned", probe = "obstructed", ms = 4000 })
    drive(1400, { phys = tr() })
    D.event(0, "takeover", { phase = "yield", key = "steer" })
    D.stop(0, "takeover")
    pump(60000)
    _, sum = sumLines(d0)
    check(tkoOf(sum) ~= nil and tkoA(sum) == nil and #clipsOf(d0) == 0,
        "(tko-uturn-done) uturn done carrying the first probe is not an anomaly")
end

-- 1012 offset 片段門檻 OFF_CLIP_MS 8000→5000（KPI 門檻 OFF_MIN_MS 2000 不變）：4.8 秒一段只進 KPI、5.8 秒一段在第 5 秒開片段。
--   違規證明：OFF_CLIP_MS 改回 8000＝(off5-short) 片段數 0 紅；改 4000＝4.8 秒那段先開片段（同 kind 冷卻擋掉第二段）、(off5) 觸發時刻紅。
scenario("1012 offset clip threshold 5s: a 4.8s segment is KPI only, a 5.8s one raises the clip at 5s")
do
    local function ln(extra)
        local t = { capReason = "profile", frameMs = 16, controlState = "TRACK", latDev = 0.2, expectedLane = 0, residentBias = 0 }
        for k, v in pairs(extra or {}) do t[k] = v end
        return t
    end
    checkEq(U.OFF_MIN_MS, 2000, "(off5) KPI threshold unchanged")
    nowMs = nowMs + 3600000
    start()
    local d0 = nowMs
    drive(1000, { rs = 100, phys = ln() })
    drive(5000, { rs = 100, lat = 1.6, phys = ln({ latDev = 1.6 }) }) -- 25 筆＝4.8 s
    drive(1000, { rs = 100, phys = ln() })
    local segStart = nowMs + 200
    drive(6000, { rs = 100, lat = 1.6, phys = ln({ latDev = 1.6 }) }) -- 30 筆＝5.8 s
    drive(1000, { rs = 100, phys = ln() })
    D.stop(0, "arrive")
    pump(120000)
    local rows = clipsOf(d0)
    checkEq(#rows, 1, "(off5-short) only the 5.8 s segment raises a clip")
    checkEq(tonumber(field(rows[1] or "", 9)), segStart + 5000, "(off5) clip triggered 5 s into the segment")
    checkEq(field(rows[1] or "", 7), "offset", "(off5) kind offset")
    local _, sum = sumLines(d0)
    checkEq(tonumber(string.match(sum, '"offN":(%d+)')), 2, "(off5) both segments counted in the KPI")
end

-- 1013a 摘要拆帳：loss.none 依剖面綁速項（樣本 pw）分 lpw；ltr＝追蹤不足（min(目標,上限)−實速）、ltg＝其餘（目標不足）；
-- lph 依路段（arc＝弧上、pre＝前方 200m 內有弧（na）、post＝最後一筆弧上樣本後 100m 內、oth）；vsMs＝capReason visibility 時各帳 ms；
-- vfa＝前緣前進間隔分桶；vfP／vfM＝他車首見（停著／行進，跟線且 ≥10 km/h）分桶與最小；rotMs＝intent ROTATE；su＝第一次起步段調頭。
--   違規證明：none 不分 pw＝(lpw) 紅；追蹤不足不夾上限＝(ltr) 紅；出彎門檻 100 改 200＝(lph) 紅；首見不看車速＝(vf-slow) 紅；
--   首見停著／行進對調＝(vfP) 紅；分桶邊界 55 改 50＝(vfP) 紅；第二次（非起步）調頭覆蓋 su＝(su) 紅；rotMs 不算＝(rot) 紅。
scenario("1013a summary: none split by profile term, tracking vs target deficit, loss by road phase, visibility accounts, first-seen")
do
    local function tp(extra)
        local t = { frameMs = 16, capGear = 60, capPerception = 120, capMax = 120 }
        for k, v in pairs(extra or {}) do t[k] = v end
        return t
    end
    local cruise = { speed = 55, target = 60, phys = tp({ capReason = "curve-coast" }) }
    nowMs = nowMs + 3600000
    start()
    local d0 = nowMs
    drive(1000, cruise)
    drive(1000, { speed = 40, target = 50, phys = tp({ profileWhy = "coast", nextArc = 80 }) })       -- pre：none/coast 20、追蹤 10
    drive(400, { speed = 30, target = 30, phys = tp({ profileWhy = "arc", curveHardActive = true, curveCap = 30 }) }) -- arc 12
    drive(1000, { speed = 40, target = 70, phys = tp() })                                              -- post：accel 20、追蹤 20（目標 70 夾到上限 60）
    drive(8000, cruise)                                                                                -- 出彎 >100m
    drive(200, { speed = 55, target = 60, phys = tp({ capReason = "curve-coast", visAdvMs = 300 }) })
    drive(200, { speed = 55, target = 60, phys = tp({ capReason = "curve-coast", visAdvMs = 1700 }) })
    drive(200, { speed = 55, target = 60, phys = tp({ capReason = "curve-coast", firstSeen = "[[52.3,1],[71,0]]" }) })
    drive(600, { speed = 55, target = 60, phys = tp({ capReason = "curve-coast", intent = "ROTATE" }) })
    drive(200, { speed = 5, target = 5, phys = tp({ capReason = "blocked", firstSeen = "[[12,1]]" }) })  -- 慢速首見不算；oth 11
    drive(1000, { speed = 40, target = 40, phys = tp({ capReason = "visibility", visAcct = "hold" }) }) -- oth 20
    D.event(0, "uturn", { phase = "enter", start = true })
    D.event(0, "uturn", { phase = "room", probe = "clear" })
    D.event(0, "uturn", { phase = "done", why = "aligned", probe = "obstructed", ms = 3200, start = true })
    D.event(0, "uturn", { phase = "done", why = "loop", probe = "clear", ms = 999 })
    D.stop(0, "arrive")
    pump(120000)
    local _, sum = sumLines(d0)
    local function n(key) return tonumber(string.match(sum, '"' .. key .. '":([%d%.%-]+)')) end
    local function m(map, key) return tonumber(string.match(sum, '"' .. map .. '":{[^}]*"' .. key .. '":(%d+)')) end
    check(sum ~= "", "(1013a) summary found")
    checkEq(m("lpw", "coast"), 20, "(lpw) none bound by the coast envelope: 20 km/h x 1 s")
    checkEq(m("lpw", "arc"), 12, "(lpw) none bound by the arc cap: 30 km/h x 0.4 s")
    checkEq(m("loss", "none"), 32, "(lpw) loss.none unchanged = 20 + 12")
    checkEq(n("ltr"), 30, "(ltr) tracking deficit: 10 (target 50) + 20 (target 70 clipped to cap 60)")
    checkEq(n("ltg"), 53, "(ltg) target deficit: 10 + 12 + 11 + 20")
    checkEq(m("lph", "pre"), 20, "(lph) pre-corner")
    checkEq(m("lph", "arc"), 12, "(lph) on arc")
    checkEq(m("lph", "post"), 20, "(lph) within 100 m after the arc")
    checkEq(m("lph", "oth"), 31, "(lph) other: slow sample 11 + visibility 20")
    checkEq(m("vsMs", "hold"), 1000, "(vsMs) visibility bound by the hold account")
    check(string.find(sum, '"vfa":[0,1,0,0,1,0]', 1, true) ~= nil, "(vfa) advance intervals 300 and 1700 ms bucketed")
    check(string.find(sum, '"vfP":[0,0,1,0,0],"vfM":[0,0,0,0,1]', 1, true) ~= nil,
        "(vfP)(vf-slow) parked 52.3 m in 45-55, moving 71 m in >=70, the 12 m one at 5 km/h not counted")
    checkEq(n("vfMinP"), 52.3, "(vfP) parked minimum")
    checkEq(n("vfMinM"), 71, "(vfP) moving minimum")
    checkEq(n("rotMs"), 600, "(rot) rotate intent time")
    check(string.find(sum, '"su":{"probe":"obstructed","room":"clear","rn":1,"why":"aligned","ms":3200}', 1, true) ~= nil,
        "(su) first start-segment uturn: probe, room, why, ms (" .. sum .. ")")
    check(#sum < U.CHUNK, "(1013a) summary still fits one chunk (" .. #sum .. ")")
end

-- 1017 假撞：自動掛回（mode rehitch，或 tow rh-attach 後 REHITCH_SETTLE_MS 內）與下車煞車（撞擊那筆 tn 0、fbl 0，EXIT_BRAKE_MS
-- 內以 exit 結束）不算 impact、不出片段，摘要另計 rhi／xbk；同樣掉速在 rh-attach 3 秒後、或 tn 0 卻以別的原因結束／過了 2 秒才結束、
-- 或有檔位時以 exit 結束，都照算 impact（片段 trig＝撞擊那刻）。
--   違規證明：impactClass 不看 mode＝(rh-mode) 紅；不看 rhMs＝(rh-attach) 紅；rehitch 照算 impact＝(rh-*) 紅；不擱下車候選＝(xb) 紅；
--   finish 不看 reason＝(xb-other) 紅；不看 EXIT_BRAKE_MS 逾時＝(xb-late) 紅；不看 tn＝(xb-geared) 紅。
scenario("1017 rehitch pull and exit brake are not impacts; real hits around them still are")
do
    local function one(label, steps, reason)
        nowMs = nowMs + 3600000
        start()
        local d0 = nowMs
        local hitAt = steps()
        D.stop(0, reason or "arrive")
        pump(120000)
        local _, sum = sumLines(d0)
        local function n(key) return tonumber(string.match(sum, '"' .. key .. '":(%d+)')) end
        local rows = clipsOf(d0)
        local hasImpact = false
        for i = 1, #rows do
            if field(rows[i], 7) == "impact" and (hitAt == nil or tonumber(field(rows[i], 9)) == hitAt) then hasImpact = true end
        end
        check(sum ~= "", label .. " summary found")
        return n("impact"), n("rhi"), n("xbk"), hasImpact, sum
    end
    local gear = function(tn) return { capReason = "profile", frameMs = 16, transmissionNumber = tn, forceBrakeLeft = 0 } end
    -- (rh-mode) 掛回模式中引擎拉攏：30→0
    local imp, rhi, _, clip = one("(rh-mode)", function()
        drive(3000, { speed = 30 })
        drive(200, { speed = 30, mode = "rehitch" })
        drive(200, { speed = 0, mode = "rehitch" })
        drive(2000, { speed = 0, mode = "rehitch" })
    end)
    checkEq(imp, 0, "(rh-mode) the pull in rehitch mode is not an impact")
    checkEq(rhi, 1, "(rh-mode) counted once as rhi")
    check(not clip, "(rh-mode) no impact clip")
    -- (rh-attach) 掛上後 1 秒、已回 follow 的拉攏；(rh-late) 掛上 3 秒後＝真撞
    imp, rhi = one("(rh-attach)", function()
        drive(3000, { speed = 30 })
        D.event(0, "tow", { phase = "rh-attach", vid = 42 })
        drive(1000, { speed = 30 })
        drive(200, { speed = 5 })
        drive(2000, { speed = 5 })
    end)
    checkEq(imp, 0, "(rh-attach) 1 s after rh-attach the drop is not an impact")
    checkEq(rhi, 1, "(rh-attach) counted as rhi")
    imp, rhi = one("(rh-late)", function()
        drive(3000, { speed = 30 })
        D.event(0, "tow", { phase = "rh-attach", vid = 42 })
        drive(3000, { speed = 30 })
        drive(200, { speed = 5 })
        drive(2000, { speed = 5 })
    end)
    checkEq(imp, 1, "(rh-late) 3 s after rh-attach the same drop is an impact")
    checkEq(rhi, 0, "(rh-late) not rhi")
    -- (xb) 玩家下車：tn 4→0、ib、fbl 0，80→50／200ms，1 秒後以 exit 結束
    local xbk
    imp, _, xbk, clip = one("(xb)", function()
        drive(3000, { speed = 80, phys = gear(4) })
        drive(200, { speed = 50, phys = gear(0) })
        drive(1000, { speed = 20, phys = gear(0) })
    end, "exit")
    checkEq(imp, 0, "(xb) exit brake is not an impact")
    checkEq(xbk, 1, "(xb) counted as xbk")
    check(not clip, "(xb) no impact clip")
    local hit
    imp, _, xbk, clip = one("(xb-other)", function()
        drive(3000, { speed = 80, phys = gear(4) })
        drive(200, { speed = 50, phys = gear(0) })
        hit = nowMs
        drive(1000, { speed = 20, phys = gear(0) })
        return hit
    end, "takeover")
    checkEq(imp, 1, "(xb-other) same drop ending as takeover is an impact")
    checkEq(xbk, 0, "(xb-other) not xbk")
    check(clip, "(xb-other) impact clip triggered at the hit time")
    imp, _, xbk, clip = one("(xb-late)", function()
        drive(3000, { speed = 80, phys = gear(4) })
        drive(200, { speed = 50, phys = gear(0) })
        hit = nowMs
        drive(3000, { speed = 20, phys = gear(0) })
        return hit
    end, "exit")
    checkEq(imp, 1, "(xb-late) exit 3 s after the drop: the drop is an impact")
    checkEq(xbk, 0, "(xb-late) not xbk")
    check(clip, "(xb-late) impact clip trig = the hit time, not the 2 s confirmation")
    -- (xb-at) 1110d：延後確認的撞擊，片段首行的狀態是撞擊那一筆（50 km/h），不是兩秒後確認時的最新樣本（20 km/h）。
    --   違規證明：候選不存當下狀態（trigger 不收 at）＝紅。
    -- 數字格式不釘死：這支測試跑 Lua 5.4（整數值印成 50.0），遊戲的 Kahlua 印成 50——比對「50 後面不是數字」
    local _, xbText = clipByTrig(hit)
    check(string.match(string.match(xbText, "^[^\n]+") or "", '"at":{"spd":50[%.,]') ~= nil,
        "(xb-at) a late-confirmed impact: the clip head shows the state at the hit, not at the confirmation")
    -- (xb-merge) 同一件事併進還開著的 detour 片段：升級成 impact，trig2 與 at 都是撞擊那一筆。
    --   違規證明：U.upgrade 讀最新樣本（不讀候選存的那份）＝紅。
    nowMs = nowMs + 3600000
    start()
    drive(3000, { speed = 80, phys = gear(4) })
    local detourTs = nowMs
    D.event(0, "detour", { phase = "auto" })
    drive(1000, { speed = 80, phys = gear(4) })
    drive(200, { speed = 50, phys = gear(0) })
    hit = nowMs
    drive(3000, { speed = 20, phys = gear(0) })
    D.stop(0, "exit")
    pump(120000)
    _, xbText = clipByTrig(detourTs)
    xbText = string.match(xbText, "^[^\n]+") or ""
    check(string.find(xbText, '"kind":"impact"', 1, true) ~= nil and string.find(xbText, '"trig2":' .. hit, 1, true) ~= nil
            and string.match(xbText, '"at":{"spd":50[%.,]') ~= nil,
        "(xb-merge) a late-confirmed impact upgrading an open detour clip: trig2 and at are the hit's (" .. xbText .. ")")
    imp, _, xbk = one("(xb-geared)", function()
        drive(3000, { speed = 80, phys = gear(4) })
        drive(200, { speed = 50, phys = gear(4) })
        drive(1000, { speed = 20, phys = gear(4) })
    end, "exit")
    checkEq(imp, 1, "(xb-geared) in gear the drop is an impact even when the drive ends by exit")
    checkEq(xbk, 0, "(xb-geared) not xbk")
end

-- 1017 摘要新欄位：vfIn／vfInX（路中停車首見 <55 m、≥60 km/h、s>0、|l|<halfW+1；8 秒內鎖輪／接觸／vad 頂滿）、aoi（入彎超速明細最多 4）、
-- exN／exDev／exN50／exDev50（出弧後 60 m 內 |ld|>0.5，軟縫或期望車道跳 >1 m 的出口不算）、fu0／fu1／fuS（加油不算）、t40／t40k、
-- blr、eng；缺值（vfs 舊格式、讀不到的 s／l／車速）不算進 vfIn。
--   違規證明：vfIn 不看停著＝(vfIn) 紅；不看 l＝(vfIn) 紅；8 秒窗拿掉＝(vfInX) 紅；aoi 不設上限＝(aoi) 紅；出口不排除換道＝(ex) 紅；
--   出口門檻 0.5 改 0.3＝(ex) 紅；加油算油耗＝(fu) 紅；t40 用 0 起算的距離以外＝(t40) 紅；起步型優先序錯＝(t40k) 紅。
scenario("1017 summary: vfIn/vfInX, aoi, exit deviation, fuel by segment, t40, brake-learning rejects, EngineOff gate")
do
    local function tp(extra)
        local t = { frameMs = 16, capGear = 120, capPerception = 120, capMax = 120, capReason = "profile",
            controlState = "TRACK", expectedLane = 0, latDev = 0.1 }
        for k, v in pairs(extra or {}) do t[k] = v end
        return t
    end
    nowMs = nowMs + 3600000
    start()
    local d0 = nowMs
    D.event(0, "tow", { phase = "attach", L2 = 5 })
    D.event(0, "uturn", { phase = "enter", start = true })
    drive(4000, { speed = 50, phys = tp({ fuelPercent = 50 }) })     -- 55 m：t40 在這段
    -- 首見：只有第一筆合格；其餘依序 l 太大、在後方、太遠、本車太慢、行進、缺值、舊格式
    drive(200, { speed = 70, phys = tp({ firstSeen = "[[40,1,30,0.5,70],[40,1,30,3,70],[40,1,-5,0,70],[60,1,30,0,70],"
        .. "[40,1,30,0,50],[40,0,30,0,70],[40,1,null,null,null],[40,1]]" }) })
    drive(1000, { speed = 70, phys = tp() })
    drive(200, { speed = 70, phys = tp({ forceBrakeLeft = 900, forceBrakeWhy = "visibility" }) }) -- 1.2 s 後鎖輪＝vfInX
    drive(200, { speed = 70, phys = tp({ firstSeen = "[[45,1,40,-0.8,72]]" }) })                    -- 第二筆：8 秒內沒出事
    drive(9000, { speed = 70, phys = tp({ fuelPercent = 49.5 }) })
    drive(200, { speed = 70, phys = tp({ forceBrakeLeft = 900, forceBrakeWhy = "visibility" }) }) -- 9 秒後的鎖輪不算
    drive(1000, { speed = 70, phys = tp() })
    -- 5 個入彎超速的弧（彎帽 40、車速 60）；第 1 個出口 |ld| 0.7、60 km/h；第 2 個出口有殭屍軟縫；第 3 個期望車道跳 1.5 m；
    -- 第 4 個 30 km/h、|ld| 0.3；第 5 個之後直走離開
    local arcP = tp({ curveHardActive = true, curveCap = 40, curveKappa = 0.02, visAssistDecel = 3.5,
        visAssistWhy = "curve", priorBrake = 6.2, fuelPercent = 49 })
    local exits = {
        { speed = 60, phys = tp({ latDev = 0.7, fuelPercent = 48.9 }) },
        { speed = 60, phys = tp({ latDev = 0.9, zombieLane = 1.5 }) },
        { speed = 60, phys = tp({ latDev = 0.9 }) },
        { speed = 30, phys = tp({ latDev = 0.3 }) },
    }
    for i = 1, 5 do
        drive(400, { speed = 60, phys = arcP })
        if i == 3 then
            drive(200, { speed = 60, phys = tp({ expectedLane = 0 }) })
            drive(200, { speed = 60, phys = tp({ expectedLane = 1.5, latDev = 0.9 }) })
        end
        if exits[i] then drive(i == 4 and 8000 or 4000, exits[i]) end
    end
    drive(8000, { speed = 60, phys = tp() })                          -- 離開出彎 100 m
    drive(200, { speed = 60, phys = tp({ fuelPercent = 60 }) })       -- 加油：不算油耗
    drive(200, { speed = 60, phys = tp({ fuelPercent = 59.9, brakeReject = "unloaded" }) })
    drive(200, { speed = 60, phys = tp({ brakeReject = "unloaded" }) })
    drive(200, { speed = 60, phys = tp({ brakeReject = "heading" }) })
    D.event(0, "engine", { phase = "off", why = "battery", chg = 0, es = 2412.4, fu = 59.9 })
    D.stop(0, "UI_MinidoracatAutoDrive_EngineOff")
    pump(120000)
    local _, sum = sumLines(d0)
    local function n(key) return tonumber(string.match(sum, '"' .. key .. '":([%d%.%-]+)')) end
    check(sum ~= "", "(1017) summary found")
    checkEq(n("vfIn"), 2, "(vfIn) two qualifying parked first-seens (in path, ahead, <55 m, ego >=60 km/h)")
    checkEq(n("vfInX"), 1, "(vfInX) only the first is followed by a lock within 8 s")
    local aoi = string.match(sum, '"aoi":(%b[])') or ""
    checkEq(count(aoi, '"curve"'), 4, "(aoi) at most 4 overspeed entries (" .. aoi .. ")")
    checkEq(n("arcOver"), 5, "(aoi) all 5 still counted in arcOver")
    -- 數字照 Kahlua tostring（整數不帶 .0）；標準 Lua 5.3 的浮點會多 .0，兩種都認
    check(string.find(aoi, '^%[%[%d+,60[%.0]*,40[%.0]*,50[%.0]*,3%.5,"curve",6%.2,1,%d+') ~= nil,
        "(aoi) first entry: ts, spd, cap, R=1/kappa, vad, vaw, pb, first arc (" .. aoi .. ")")
    checkEq(n("exN"), 3, "(ex) zombie-lane and lane-jump exits excluded (exits 1, 4, 5 counted)")
    checkEq(n("exDev"), 1, "(ex) one exit beyond 0.5 m")
    checkEq(n("exN50"), 2, "(ex) two fast exits (1 and 5)")
    checkEq(n("exDev50"), 1, "(ex) the fast exit deviated")
    checkEq(n("fu0"), 50, "(fu) start fuel")
    checkEq(n("fu1"), 59.9, "(fu) end fuel")
    local fuS = string.match(sum, '"fuS":(%b{})') or ""
    check(string.find(fuS, '"arc":[0.5,', 1, true) ~= nil, "(fu) 49.5→49 on the arc (" .. fuS .. ")")
    check(string.find(fuS, '"post":[0.1,', 1, true) ~= nil, "(fu) 49→48.9 after the arc, refuel ignored (" .. fuS .. ")")
    check(string.find(fuS, '"oth":[0.6,', 1, true) ~= nil, "(fu) 50→49.5 and 60→59.9 elsewhere (" .. fuS .. ")")
    local t40 = n("t40")
    check(t40 ~= nil and t40 >= 3000 and t40 <= 3400, "(t40) 40 m at 50 km/h, first sample has no dt (" .. tostring(t40) .. ")")
    check(string.find(sum, '"t40k":"tow"', 1, true) ~= nil, "(t40k) tow outranks the start uturn")
    check(string.find(sum, '"blr":{', 1, true) ~= nil and string.match(sum, '"blr":{[^}]*"unloaded":2') ~= nil
        and string.match(sum, '"blr":{[^}]*"heading":1') ~= nil, "(blr) reject reasons counted")
    check(string.find(sum, '"eng":{"why":"battery","chg":0[%.0]*,"es":2412[%.0]*,"fu":59%.9}') ~= nil,
        "(eng) EngineOff gate in the summary")
    check(#sum < U.CHUNK, "(1017) summary still fits one chunk (" .. #sum .. ")")
end

scenario("1018a summary rpt: last route cutover's main MOD patchState; old API omits it")
do
    local pts = { 0, 0, 10, 0 }
    nowMs = nowMs + 3600000
    start()
    local d0 = nowMs
    D.event(0, "route", D.routeSource({ pts = pts, patchState = "raw" }, { phase = "cutover", why = "initial" }))
    drive(1000, { speed = 40 })
    D.event(0, "route", D.routeSource({ pts = pts, patchState = "applied" }, { phase = "cutover", why = "target" }))
    D.event(0, "route", D.routeSource({ pts = pts, patchState = "raw" }, { phase = "far", why = "gate" }))
    D.stop(0, "UI_MinidoracatAutoDrive_Arrived")
    pump(120000)
    local _, sum = sumLines(d0)
    check(string.find(sum, '"rpt":"applied"', 1, true) ~= nil, "(rpt) last cutover wins; rejected far line ignored")
    nowMs = nowMs + 3600000
    start()
    local d1 = nowMs
    D.event(0, "route", D.routeSource({ pts = pts }, { phase = "cutover", why = "initial" }))
    drive(1000, { speed = 40 })
    D.stop(0, "UI_MinidoracatAutoDrive_Arrived")
    pump(120000)
    _, sum = sumLines(d1)
    check(sum ~= "" and string.find(sum, '"rpt"', 1, true) == nil, "(rpt) route without patchState (nav API < v4) omits rpt")
end

-- 1020 摘要：
--   (T1)   有理由碼但目標 ≥ em−1（車在加速）的損失記 accel；目標 < em−1 照舊記理由碼。
--   (T3)   vfInX 只認可視帳（vaw=vis）輔助頂到 VIS_ASSIST_MAX、fbw ∈ visibility／moving／blocked 的鎖輪上升緣、或接觸；
--          vfInTs＝前 4 件首見時間。
--   (T4)   fuT＝各段 ms；fuE＝原版 GasTank 期望扣量 [held, fair]（held＝實際檔、fair＝MDAD.fairGear 換算檔；停車式 150、
--          轉速 0 不計）；沒有 vehicle（讀不到檔數）＝fuE {}，fuT 照寫。
--   (eng)  engine off 的 ecd／eq 有值才進摘要 eng；舊事件（沒這兩鍵）的 eng 字串與 1017 相同。
--   違規證明：T1 拿掉 elseif＝(T1) 紅；vfInX 不看 fbw＝(T3) arrive 紅；不看 vaw＝(T3) profile 紅；vfInTs 不設上限＝(T3) ts 紅；
--   fair 不換算＝(T4) fair 紅；停車式乘車重＝(T4) stop 紅；摘要 eng 不接 ecd／eq＝(eng) 紅。轉速 0 的筆期望本來就是 0，
--   (T4) es0 只守 fuT 照算、fuE 不多算。
scenario("1020 summary: loss accel with a cap reason, vfInX visibility-only, vfInTs, fuT/fuE vanilla fuel expectation, eng ecd/eq")
do
    -- 共用伺服器同一份公式（shared/MDAD.lua 的 gasGearTerm／fairGear）：在獨立環境載入，只取這兩支
    local env = setmetatable({ MDAD = {} }, { __index = _G })
    assert(loadfile(MEDIA .. "shared/MDAD.lua", "t", env))()
    MDAD.gasGearTerm, MDAD.fairGear = env.MDAD.gasGearTerm, env.MDAD.fairGear
    local function tp(extra)
        local t = { frameMs = 16, capGear = 120, capPerception = 120, capMax = 120, capReason = "curve-coast",
            controlState = "TRACK" }
        for k, v in pairs(extra or {}) do t[k] = v end
        return t
    end
    -- 5 檔、極速 100（每檔 20 km/h）、腳本質量 1300（車重倍率 2）
    local script = { getGearRatioCount = function() return 5 end, getMass = function() return 1300 end }
    local veh = { getScript = function() return script end, getMaxSpeed = function() return 100 end,
        getX = function() return x end, getY = function() return 200 end }
    nowMs = math.floor((nowMs + 3600000) / 200) * 200
    D.start(0, veh, profile)
    local d0 = nowMs
    -- (T1) em＝120：目標 119.5（≥119）＝加速；目標 100＝照舊 curve-coast
    drive(2000, { speed = 60, target = 119.5, phys = tp() })
    drive(2000, { speed = 60, target = 100, phys = tp() })
    -- (T3) 6 件首見；1：8 秒內只有 arrive 鎖輪＝不算；2：只有剖面帳 vad 5＝不算；3：可視帳 vad 4 算；4：moving 鎖輪算；
    -- 5：接觸算；6：沒事
    local seen = "[[40,1,30,0.5,70]]"
    drive(200, { speed = 70, phys = tp({ firstSeen = seen }) })
    drive(400, { speed = 70, phys = tp({ forceBrakeLeft = 900, forceBrakeWhy = "arrive" }) })
    drive(9000, { speed = 70, phys = tp() })
    drive(200, { speed = 70, phys = tp({ firstSeen = seen }) })
    drive(200, { speed = 70, phys = tp({ visAssistDecel = 5, visAssistWhy = "profile" }) })
    drive(9000, { speed = 70, phys = tp() })
    drive(200, { speed = 70, phys = tp({ firstSeen = seen }) })
    drive(200, { speed = 70, phys = tp({ visAssistDecel = 4, visAssistWhy = "vis" }) })
    drive(200, { speed = 70, phys = tp({ firstSeen = seen }) })
    drive(200, { speed = 70, phys = tp({ forceBrakeLeft = 900, forceBrakeWhy = "moving" }) })
    drive(200, { speed = 70, phys = tp({ firstSeen = seen }) })
    drive(200, { speed = 70, phys = tp(), contact = true })
    drive(200, { speed = 70, phys = tp({ firstSeen = seen }) })
    drive(9000, { speed = 70, phys = tp() })
    -- (T4) 換一趟：只看油量帳。oth：30 km/h、4 檔、轉速 2500；arc：同樣 2 秒＋轉速 0 的 2 秒；post：停車、轉速 1250
    D.event(0, "engine", { phase = "off", why = "engine", chg = 1, es = 4500, fu = 40, ecd = 38, eq = 61 })
    D.stop(0, "UI_MinidoracatAutoDrive_EngineOff")
    pump(120000)
    local _, sum = sumLines(d0)
    local function n(key) return tonumber(string.match(sum, '"' .. key .. '":([%d%.%-]+)')) end
    local function lossOf(k) return tonumber(string.match(sum, '"loss":{[^}]*"' .. k .. '":(%d+)')) end
    local acc, cc = lossOf("accel"), lossOf("curve%-coast")
    check(acc ~= nil and acc >= 100 and acc <= 130, "(T1) target at the cap with a reason: loss goes to accel (" .. tostring(acc) .. ")")
    check(cc ~= nil and cc >= 100, "(T1) target below em-1 keeps its reason (" .. tostring(cc) .. ")")
    checkEq(n("vfIn"), 6, "(T3) six qualifying first-seens")
    checkEq(n("vfInX"), 3, "(T3) arrive lock and profile assist do not count; vis assist, moving lock and contact do")
    local ts = string.match(sum, '"vfInTs":(%b[])') or ""
    checkEq(count(ts, ","), 3, "(T3) ts vfInTs keeps the first 4 (" .. ts .. ")")
    check(string.find(ts, "^%[" .. (d0 + 4200) .. ",") ~= nil, "(T3) first ts = first-seen sample time (" .. ts .. ")")
    check(string.find(sum, '"eng":{"why":"engine","chg":1[%.0]*,"es":4500[%.0]*,"fu":40[%.0]*,"ecd":38,"eq":61}') ~= nil,
        "(eng) ecd/eq appended to the summary eng")
    check(string.find(sum, '"fuT":{', 1, true) ~= nil, "(T4) fuT written")
    check(#sum < U.CHUNK, "(1020) summary still fits one chunk (" .. #sum .. ")")

    nowMs = math.floor((nowMs + 3600000) / 200) * 200
    D.start(0, veh, profile)
    local d1 = nowMs
    local g = { engineSpeed = 2500, transmissionNumber = 4 }
    drive(2000, { speed = 30, phys = tp(g) })
    drive(2000, { speed = 30, phys = tp({ engineSpeed = 2500, transmissionNumber = 4, curveHardActive = true }) })
    drive(2000, { speed = 30, phys = tp({ engineSpeed = 0, transmissionNumber = 4, curveHardActive = true }) })
    drive(2000, { speed = 0, phys = tp({ engineSpeed = 1250, transmissionNumber = 0 }) })
    D.stop(0, "UI_MinidoracatAutoDrive_Arrived")
    pump(120000)
    _, sum = sumLines(d1)
    local function pair(seg)
        local h, f = string.match(sum, '"fuE":{[^}]*"' .. seg .. '":%[([%d%.]+),([%d%.]+)%]')
        return tonumber(h), tonumber(f)
    end
    local function tms(seg) return tonumber(string.match(sum, '"fuT":{[^}]*"' .. seg .. '":(%d+)')) end
    -- 每筆 200 ms：held＝(20×0.71×4−30)×350×2×(2500/2500)×(200/60000)＝62.53；fair 換到 2 檔＝max(800, …)×2÷300＝5.33
    local h, f = pair("oth")
    local per = (tms("oth") or 0) / 200
    check(h ~= nil and math.abs(h - 62.533 * per) < 0.2, "(T4) held = vanilla term in the actual gear (" .. tostring(h) .. ", n " .. per .. ")")
    check(f ~= nil and math.abs(f - 5.333 * per) < 0.2, "(T4) fair = term in MDAD.fairGear's gear (" .. tostring(f) .. ")")
    h = pair("arc")
    checkEq(tms("arc"), 4000, "(T4) fuT counts the arc's 4 s including engine-off samples")
    check(h ~= nil and math.abs(h - 625.3) < 0.2, "(T4) es0 engine-off samples add no expectation (" .. tostring(h) .. ")")
    h, f = pair("post")
    check(h ~= nil and math.abs(h - 2.5) < 0.05 and h == f, "(T4) stop stopped: 150×es/2500, no mass, no conversion (" .. tostring(h) .. ")")

    -- 舊路徑：沒有 vehicle＝讀不到檔數，fuE 空、fuT 照寫；舊 engine off 事件（沒 ecd／eq）的 eng 不變
    nowMs = nowMs + 3600000
    start()
    local d2 = nowMs
    drive(1000, { speed = 30, phys = tp(g) })
    D.event(0, "engine", { phase = "off", why = "battery", chg = 0, es = 2400, fu = 41.5 })
    D.stop(0, "UI_MinidoracatAutoDrive_EngineOff")
    pump(120000)
    _, sum = sumLines(d2)
    check(string.find(sum, '"fuE":{}', 1, true) ~= nil and string.find(sum, '"fuT":{"oth":', 1, true) ~= nil,
        "(compat) no vehicle: fuE empty, fuT still written")
    check(string.find(sum, '"eng":{"why":"battery","chg":0[%.0]*,"es":2400[%.0]*,"fu":41%.5}') ~= nil,
        "(compat) old engine off event: eng unchanged")
    check(string.find(sum, '"vfInTs":[]', 1, true) ~= nil, "(compat) no first-seen: vfInTs empty")
    MDAD.gasGearTerm, MDAD.fairGear = nil, nil
end

-- 1026g 摘要（V5、T14）：
--   (V5)   vfIn／vfInX 舊語意不動；vfW＝首見落在沒開著的 8 秒窗才 +1（同一筆兩個停車條目、0.4 秒後重複首見都併進同窗）；
--          vfXk＝窗內 c（接觸）／vv／vm／vb（鎖輪 fbw）／va（可視帳輔助頂滿）各計一次；vfWX＝出現 c、vv 或 vm 的窗數（blocked 鎖輪、
--          vis 輔助不算失敗）；vfWs＝前 4 窗的 [首見 ts, 距離, 本車 km/h]。
--   (vh)   跟線、≥10 km/h 時 vehN 0→正那筆：vehNearS − rs − halfL＞0 才算進 vhN／vhMin，<15 m 另計 vhLt；持續看到、低速不算。
--   違規證明：vfW 每個首見都 +1＝(V5) vfW 紅；vfWX 收 vb＝(V5) vfWX 紅；同窗同種類重複計＝(V5) c 紅；vh 不看上升緣＝(vh) vhN 紅；
--   不扣半車長＝(vh) vhMin 紅。
scenario("1026g summary: windowed vfW/vfWX/vfXk/vfWs, vehicle first-seen distance vhN/vhMin/vhLt")
do
    local function tp(extra)
        local t = { frameMs = 16, capGear = 120, capPerception = 120, capMax = 120, capReason = "profile",
            controlState = "TRACK" }
        for k, v in pairs(extra or {}) do t[k] = v end
        return t
    end
    nowMs = nowMs + 3600000
    start()
    drive(1000, { speed = 70, phys = tp() }) -- 暖機：第一筆取樣沒有間隔，不進 KPI
    local d0, t1 = nowMs - 1000, nowMs + 200
    local seen1, seen2 = "[[40,1,30,0.5,70],[45,1,35,0.2,70]]", "[[50,1,48,0.1,72]]"
    -- 窗 1：同一筆兩個停車條目；blocked 鎖輪與可視帳輔助頂滿（參考，不算失敗）
    drive(200, { speed = 70, phys = tp({ firstSeen = seen1 }) })
    drive(400, { speed = 70, phys = tp({ forceBrakeLeft = 900, forceBrakeWhy = "blocked" }) })
    drive(200, { speed = 70, phys = tp({ visAssistDecel = 4, visAssistWhy = "vis" }) })
    drive(9000, { speed = 70, phys = tp() })
    -- 窗 2：首見、0.4 秒後同車重複首見；moving 鎖輪；接觸兩次（同窗只計一次）
    drive(200, { speed = 70, phys = tp({ firstSeen = seen2 }) })
    drive(200, { speed = 70, phys = tp() })
    drive(200, { speed = 70, phys = tp({ firstSeen = seen2 }) })
    drive(400, { speed = 70, phys = tp({ forceBrakeLeft = 900, forceBrakeWhy = "moving" }) })
    drive(200, { speed = 70, phys = tp(), contact = true })
    drive(200, { speed = 70, phys = tp() })
    drive(200, { speed = 70, phys = tp(), contact = true })
    drive(9000, { speed = 70, phys = tp() })
    -- 窗 3：visibility 鎖輪
    drive(200, { speed = 70, phys = tp({ firstSeen = seen2 }) })
    drive(400, { speed = 70, phys = tp({ forceBrakeLeft = 900, forceBrakeWhy = "visibility" }) })
    drive(9000, { speed = 70, phys = tp() })
    -- (vh) rs 10、halfL 2.3：近的 8 m（20.3）、遠的 40 m（52.3）；持續看到不再算；低速上升緣不算；車頭後方（d≤0）不算
    local function sen(n, s) return { vehN = n, vehNearS = s, stamp = 1, ready = true } end
    drive(200, { speed = 50, phys = tp(), sensor = sen(0) })
    drive(200, { speed = 50, phys = tp(), sensor = sen(2, 20.3) })
    drive(400, { speed = 50, phys = tp(), sensor = sen(3, 18) })
    drive(200, { speed = 50, phys = tp(), sensor = sen(0) })
    drive(200, { speed = 50, phys = tp(), sensor = sen(1, 52.3) })
    drive(200, { speed = 5, phys = tp(), sensor = sen(0) })
    drive(200, { speed = 5, phys = tp(), sensor = sen(1, 14) })
    drive(200, { speed = 50, phys = tp(), sensor = sen(0) })
    drive(200, { speed = 50, phys = tp(), sensor = sen(1, 11) })
    -- (eng-T9) engine off 的 est／kso／erm 進摘要 eng（有值才寫；舊事件不變由 1020 (compat) 守）
    D.event(0, "engine", { phase = "off", why = "engine", chg = 1, es = 3000, fu = 100, est = "ShuttingDown", kso = 209, erm = 16933 })
    D.stop(0, "UI_MinidoracatAutoDrive_Arrived")
    pump(120000)
    local _, sum = sumLines(d0)
    check(string.find(sum, '"est":"ShuttingDown","kso":209,"erm":16933}', 1, true) ~= nil,
        "(eng-T9) summary eng carries est/kso/erm (" .. tostring(string.match(sum, '"eng":%b{}')) .. ")")
    local function n(key) return tonumber(string.match(sum, '"' .. key .. '":([%d%.%-]+)')) end
    checkEq(n("vfIn"), 5, "(V5) old vfIn still counts every qualifying entry")
    checkEq(n("vfW"), 3, "(V5) vfW counts windows: same-sample and 0.4 s repeat entries fold in")
    checkEq(n("vfWX"), 2, "(V5) vfWX: windows with contact/moving/visibility; blocked lock and vis assist do not fail")
    check(string.find(sum, '"vfXk":{"c":1,"vv":1,"vm":1,"vb":1,"va":1}', 1, true) ~= nil,
        "(V5) c vfXk counts each kind once per window (" .. tostring(string.match(sum, '"vfXk":%b{}')) .. ")")
    local ws = string.match(sum, '"vfWs":(%b[])') or ""
    checkEq(count(ws, "],["), 2, "(V5) vfWs keeps one entry per window (" .. ws .. ")")
    check(string.find(ws, "^%[%[" .. t1 .. ",40[%.0]*,70[%.0]*%]") ~= nil, "(V5) vfWs entry = [ts, distance, ego km/h] (" .. ws .. ")")
    checkEq(n("vhN"), 2, "(vh) vhN: rising edges ahead of the nose while following >=10 km/h")
    checkEq(n("vhMin"), 8, "(vh) vhMin = vehNearS - rs - halfL")
    checkEq(n("vhLt"), 1, "(vh) vhLt counts first-seen closer than 15 m")
    check(#sum < U.CHUNK, "(1026g) summary still fits one chunk (" .. #sum .. ")")
end

-- 1110f 片段配額分兩本帳：pri ≤ 2（交還、撞擊、接觸、掛車）只和同樣重要的片段比；其餘和全部片段比。
--   舊制每趟 6 段、每小時 8 段不分種類：額度被 brake／offset 用完後，交還當下的 stuck／fault 片段整段不錄。
--   違規證明：重要片段照舊和全部比＝(quota-drive)(quota-hour) 紅；重要片段不設每趟上限＝(quota-hi-drive) 紅；
--   重要片段不設每小時上限＝(quota-hi-hour) 紅；重要片段不算進全部那本帳：每小時那一半＝(quota-low) 紅、
--   每趟那一半（u.clips 只算低優先）＝(quota-drive-all) 紅；門檻改 pri ≤ 1＝(quota-hour) 紅；改 pri ≤ 3＝(quota-pri3) 紅。
scenario("1110f clip quota: important clips are not crowded out by low-priority ones, and still have their own caps")
do
    local BRAKE = { forceBrakeLeft = 900, forceBrakeWhy = "return" }
    local function fresh()
        nowMs = nowMs + 3600000
        pump(900000)
        S._reset()
        for k in pairs(files) do if string.find(k, ROOT, 1, true) == 1 then files[k] = nil end end
    end
    local function kinds()
        local t, rows = {}, indexRows("C")
        for i = 1, #rows do
            local kind = field(rows[i], 7)
            t[kind] = (t[kind] or 0) + 1
        end
        return t, #rows
    end
    -- 每 70 秒一次（過同種 60 秒冷卻、前一段也收窗了）
    local function lowBrake() drive(1000, { phys = BRAKE }); drive(70000) end
    local function hiContact() drive(200, { contact = true }); drive(70000) end
    -- (quota-drive) 同一趟 6 段 brake 用完每趟額度，stuck 交還仍有片段
    fresh()
    start()
    for _ = 1, 7 do lowBrake() end
    -- pri 3（改道請求）不算重要片段：每趟額度用完後不開新片段
    D.event(0, "detour", { phase = "auto", why = "noroad", ms = 12000 })
    drive(70000)
    D.stop(0, "UI_MinidoracatAutoDrive_StopStuck")
    pump(900000)
    local t, n = kinds()
    checkEq(t.brake, 6, "(quota-drive) low-priority clips still stop at 6 per drive")
    checkEq(t.detour, nil, "(quota-pri3) a pri-3 clip is not exempt")
    checkEq(t.stuck, 1, "(quota-drive) the stuck handback still gets its clip after 6 brake clips")
    -- (quota-hour) 同一小時：全部那本帳已有 7 段（6 brake＋stuck），再 1 段 brake 就滿 8，第 2、3 段 brake 不收，contact 仍收
    start()
    for _ = 1, 3 do lowBrake() end
    drive(200, { contact = true })
    drive(8000)
    D.stop(0, "button")
    pump(900000)
    t, n = kinds()
    checkEq(t.brake, 7, "(quota-low) low-priority clips count every clip toward 8 per hour (6 brake + stuck, so one more)")
    checkEq(t.contact, 1, "(quota-hour) a contact clip is still recorded when the hour is used up by brake clips")
    -- (quota-hi-drive) 重要片段自己的每趟上限：7 次 contact 只有 6 段，之後 stuck 交還也沒有新片段
    fresh()
    start()
    for _ = 1, 7 do hiContact() end
    D.stop(0, "UI_MinidoracatAutoDrive_StopStuck")
    pump(900000)
    t, n = kinds()
    checkEq(n, 6, "(quota-hi-drive) important clips keep their own 6-per-drive cap (" .. tostring(t.contact) .. " contact, " .. tostring(t.stuck) .. " stuck)")
    -- (quota-hi-hour) 同一小時再一趟：重要片段最多再 2 段（每小時 8），brake 也不收（全部那本帳已滿 8）
    start()
    for _ = 1, 3 do hiContact() end
    lowBrake()
    D.stop(0, "button")
    pump(900000)
    t, n = kinds()
    checkEq(t.contact, 8, "(quota-hi-hour) important clips keep their own 8-per-hour cap")
    checkEq(t.brake, nil, "(quota-low) important clips also use up the all-clips hour, so no brake clip")
    -- (quota-drive-all) 重要片段也算進全部那本帳的每趟額度：同一趟 5 段 contact 之後，brake 只收 1 段（這小時還有空間）
    fresh()
    start()
    for _ = 1, 5 do hiContact() end
    for _ = 1, 2 do lowBrake() end
    D.stop(0, "button")
    pump(900000)
    t, n = kinds()
    checkEq(t.brake, 1, "(quota-drive-all) important clips count toward the all-clips 6 per drive")
    checkEq(count(files[ROOT .. "summary-1.log"] or "", '"clips":6'), 1, "(quota-drive-all) the summary counts every clip of the drive")
    -- (quota-late) 延後確認的撞擊用撞擊那刻當 now：每小時的帳要用確認當下記與修剪，否則撞擊之後、確認之前開的片段
    -- 會被當成時鐘倒退而從帳上刪掉，低優先片段就多開（審查抓到）。大樣本讓片段一開就 full，下一個事故才會各開一段。
    --   違規證明：帳照舊用撞擊時刻（qNow＝now）＝(quota-late) 紅。
    fresh()
    start()
    for _ = 1, 5 do lowBrake() end
    D.stop(0, "button")
    pump(300000)
    local FAT = string.rep("x", 6000)
    local function fat(tn) return { capReason = FAT, frameMs = 16, transmissionNumber = tn, forceBrakeLeft = 0 } end
    start()
    drive(31000, { speed = 80, phys = fat(4) })
    drive(200, { speed = 50, phys = fat(0) })          -- 撞擊候選（空檔掉速），2 秒後才確認
    drive(200, { speed = 50, phys = fat(0) })
    D.event(0, "detour", { phase = "auto", why = "noroad", ms = 12000 })
    drive(200, { speed = 50, phys = fat(0) })
    D.event(0, "unstick", { phase = "start" })
    drive(3000, { speed = 20, phys = fat(0) })         -- 過了 EXIT_BRAKE_MS：撞擊成立，全部那本帳＝5＋detour＋unstick＋impact＝8
    D.stop(0, "button")
    pump(300000)
    t, n = kinds()
    check(t.detour == 1 and t.unstick == 1 and t.impact == 1 and t.brake == 5,
        "(quota-late) setup: detour and unstick clips opened between the hit and its confirmation (" .. n .. " clips)")
    start()
    lowBrake()
    D.stop(0, "button")
    pump(300000)
    t, n = kinds()
    checkEq(t.brake, 5, "(quota-late) clips opened between a hit and its late confirmation stay on the hourly ledger")
end

-- 1110e 佇列依優先級排：還沒開始送的訊息 pri 小的先送、同 pri 先進先出；已經開始送的那一則不被插斷。
--   違規證明：照舊接在尾端＝(q-sum)(q-pri) 紅；插到進行中那一則前面＝(q-whole) 紅；同 pri 後到的排前面＝(q-fifo) 紅；
--   只讓摘要插隊（片段之間照舊先進先出）＝(q-pri) 紅；只和最後一則比一次（if 取代 while）＝(q-pri) 紅。
scenario("1110e outbox order: priority first among unsent messages, never interrupting the one in flight")
do
    nowMs = nowMs + 3600000
    pump(900000)
    checkEq(U.pending(0), 0, "(q) outbox empty before the scenario")
    S._reset()
    for k in pairs(files) do if string.find(k, ROOT, 1, true) == 1 then files[k] = nil end end
    local s0 = #sent
    -- 第一趟：接觸後 1 秒就下車 → 同一刻排進片段 A（contact，pri 2）與摘要 A（pri 0）
    start()
    drive(40000)
    drive(200, { contact = true })
    drive(1000)
    D.stop(0, "exit")
    local guard = 0
    while (#sent == s0 or sent[#sent].args.k ~= "clip") and guard < 100 do pump(100); guard = guard + 1 end
    checkEq(sent[s0 + 1].args.k, "sum", "(q-sum) the summary goes out before its own clip")
    local idA, nA = sent[#sent].args.id, sent[#sent].args.n
    check(sent[#sent].args.k == "clip" and sent[#sent].args.q == 1 and nA >= 3, "(q) clip A is in flight with chunks left (" .. tostring(nA) .. ")")
    -- 片段 A 送到一半（這段不跑 U.tick）再來三趟，交還原因的片段依序是 route（pri 3）、trailer（pri 2）、stuck（pri 1）：
    -- stuck 要越過兩則還沒送的片段，三份摘要要越過全部片段
    local sB = #sent
    local stops = { "UI_MinidoracatAutoDrive_LostRoute", "UI_MinidoracatAutoDrive_TrailerRotate", "UI_MinidoracatAutoDrive_StopStuck" }
    for i = 1, #stops do
        start()
        nowMs = nowMs + 200
        sample()
        D.stop(0, stops[i])
    end
    pump(900000)
    checkEq(U.pending(0), 0, "(q) everything sent")
    local order, ids, whole, seenOther, restA = {}, {}, true, false, 0
    local k = sB + 1
    while k <= #sent do
        local a = sent[k].args
        if a.id == idA then
            restA = restA + 1
            if seenOther then whole = false end
        else
            seenOther = true
            if a.q == 1 then
                order[#order + 1] = a.k .. (a.kind and (":" .. a.kind) or "")
                if a.k == "sum" then ids[#ids + 1] = a.id end
            end
        end
        k = k + 1
    end
    check(whole and sent[sB + 1].args.id == idA and restA == nA - 1,
        "(q-whole) the clip in flight is sent to its end before anything newer (" .. restA .. " of " .. (nA - 1) .. ")")
    checkEq(table.concat(order, " "), "sum sum sum clip:stuck clip:trailer clip:route",
        "(q-pri) then the summaries, then clips by priority")
    check(#ids == 3 and ids[1] < ids[2] and ids[2] < ids[3], "(q-fifo) same priority keeps arrival order")
    checkEq(#indexRows("C"), 4, "(q) the server stored all four clips")
end

-- 1212a M6：中途關掉「分享診斷」＝當下退出。這趟已排的片段、收尾的摘要都不送，再打開也不補送；下一趟照常。
-- 違規證明：拿掉 U.tick 的重讀＝(optout-queued)／(optout-sum) 紅；只清待送、不收 sink＝(optout-sink)／(optout-sum) 紅；
-- sendChunk 前不重檢 U.enabled＝(optout-pre-send) 紅。
scenario("1212a opt-out mid-drive: the drive in progress stops uploading within a second")
do
    nowMs = nowMs + 3600000
    pump(900000)
    checkEq(U.pending(0), 0, "(optout) outbox empty before the scenario")
    start()
    drive(40000)
    drive(200, { contact = true })
    drive(6000)
    check(U.pending(0) > 0, "(optout) the contact clip is still queued when the player opts out")
    local s0 = #sent
    share = false
    pump(1100)
    checkEq(#sent - s0, 0, "(optout-pre-send) nothing goes out after opting out, even before the 1 s poll")
    checkEq(U.pending(0), 0, "(optout-queued) the queued clip is dropped within a second")
    checkEq(sample(), false, "(optout-sink) the upload sink is gone: sampling reports no live diagnostics")
    D.stop(0, "arrive")
    share = true
    pump(900000)
    checkEq(#sent - s0, 0, "(optout-sum) nothing from the opted-out drive goes out, even after opting back in")
    checkEq(start(), true, "(optout-next) the next drive uploads again")
    nowMs = nowMs + 200
    sample()
    D.stop(0, "arrive")
    pump(900000)
    checkEq(sent[#sent].args.k, "sum", "(optout-next) its summary is sent")
end

-- 1212b A＋P：關掉分享立刻、完整生效（sendChunk 前、U.finish 入口、同步 U.optOut），且 D.dropUploads 真的丟掉東西時
-- 印 [MinidoracatAutoDriveFor42] log 並在本機 telemetry 記 upload-drop（why／clips）。
-- 違規證明：
--   sendChunk 前不檢 U.enabled＝(optout-500ms) 紅；
--   U.finish 入口不檢 U.enabled＝(optout-finish-stuck)／(optout-finish-sum) 紅；
--   U.optOut 不同步清 outbox 與 sink＝(optout-sync)／(optout-reopen) 紅；
--   dropUploads 不印 [MinidoracatAutoDriveFor42] log＝(drop-log-*) 紅；
--   dropUploads 不記 upload-drop 事件／不帶 why 或 clips＝(drop-ev-*) 紅；
--   空狀態也印 log 或記事件＝(drop-quiet) 紅。
scenario("1212b opt-out immediate (500ms chunk, finish, toggle-back) and dropUploads logging/event")
do
    local function latestLocalLog(d0)
        local found = ""
        for k, v in pairs(files) do
            if string.find(k, "Telemetry/session%-%d+%.log$") and string.find(v, '"drive":' .. tostring(d0) .. ',', 1, true) then
                found = v
            end
        end
        return found
    end
    local function capturePrint(fn)
        local logs = {}
        local orig = print
        print = function(...)
            logs[#logs + 1] = tostring((select(1, ...)))
        end
        local ok, err = pcall(fn)
        print = orig
        if not ok then error(err) end
        return logs
    end
    local function findDropLogs(logs)
        local out = {}
        for i = 1, #logs do
            if string.sub(logs[i], 1, 27) == "[MinidoracatAutoDriveFor42]" then
                out[#out + 1] = logs[i]
            end
        end
        return out
    end

    -- (optout-500ms) 500ms 閒置塊在 1 秒輪詢到期前就到期：關掉分享後就算還沒到 1000ms 輪詢也不得送出
    nowMs = nowMs + 3600000
    pump(900000)
    checkEq(U.pending(0), 0, "(optout-500ms) outbox empty before case")
    start()
    drive(40000)
    drive(200, { contact = true })
    drive(6000)
    nowMs = nowMs + 2000
    U.tick() -- 剛輪詢完（optCheckMs = now + 1000）並剛送出 1 塊（nextSendMs = now + 500）
    check(U.pending(0) > 0, "(optout-500ms) multi-chunk clip still has chunks pending")
    local s0 = #sent
    share = false
    pump(600) -- 越過 500ms 送出點，但仍在 1000ms 輪詢點之前
    checkEq(#sent - s0, 0, "(optout-500ms) chunk due at 500ms is NOT sent after share turns false")
    checkEq(U.pending(0), 0, "(optout-500ms) outbox cleared at the pre-send guard")
    checkEq(sample(), false, "(optout-500ms) upload sink dropped at the pre-send guard")
    D.stop(0, "arrive")
    share = true
    pump(60000)
    checkEq(#sent - s0, 0, "(optout-500ms) opted-out drive sends nothing even after share turns back on")

    -- (optout-finish-*) 關掉分享後不等輪詢立刻 D.stop：不送終局片段、不送摘要
    nowMs = nowMs + 3600000
    start()
    drive(5000)
    nowMs = nowMs + 2000
    U.tick() -- optCheckMs = now + 1000
    s0 = #sent
    share = false
    D.stop(0, "UI_MinidoracatAutoDrive_StopStuck")
    checkEq(U.pending(0), 0, "(optout-finish-stuck) immediate D.stop(StopStuck) queues no clip or summary")
    share = true
    pump(60000)
    checkEq(#sent - s0, 0, "(optout-finish-stuck) nothing sent even if share turns back on before the next poll")

    nowMs = nowMs + 3600000
    start()
    drive(5000)
    nowMs = nowMs + 2000
    U.tick() -- optCheckMs = now + 1000
    s0 = #sent
    share = false
    D.stop(0, "arrive")
    checkEq(U.pending(0), 0, "(optout-finish-sum) immediate D.stop(arrive) queues no summary")
    share = true
    pump(60000)
    checkEq(#sent - s0, 0, "(optout-finish-sum) nothing sent after immediate arrive stop")

    -- (optout-sync / optout-reopen) 1 秒內關掉（呼叫 U.optOut）再打開：當下同步生效，這一趟照樣丟掉、不補送；下一趟正常
    nowMs = nowMs + 3600000
    checkEq(type(U.optOut), "function", "(optout-sync) MDADUpload.optOut exists")
    start()
    drive(40000)
    drive(200, { contact = true })
    drive(6000)
    nowMs = nowMs + 2000
    U.tick() -- optCheckMs = now + 1000；片段還有剩餘塊
    check(U.pending(0) > 0, "(optout-sync) clip queued before optOut")
    s0 = #sent
    nowMs = nowMs + 200 -- 仍在同一個 1000ms 輪詢窗內
    share = false
    if type(U.optOut) == "function" then U.optOut() end
    -- 不跑 U.tick()，立刻驗證已經生效
    checkEq(U.pending(0), 0, "(optout-sync) optOut clears outbox synchronously without waiting for tick")
    checkEq(sample(), false, "(optout-sync) optOut drops upload sink synchronously without waiting for tick")
    -- 再過 200ms（仍在同一個 1000ms 輪詢窗內）重新打開分享
    nowMs = nowMs + 200
    share = true
    drive(3000)
    D.stop(0, "arrive")
    pump(60000)
    checkEq(#sent - s0, 0, "(optout-reopen) toggling off then on within 1 s still drops the whole drive")
    -- 重複呼叫不報錯
    if type(U.optOut) == "function" then
        local ok1 = pcall(U.optOut)
        local ok2 = pcall(U.optOut)
        check(ok1 and ok2, "(optout-repeat) calling optOut repeatedly is safe")
    end
    -- 下一趟正常上傳
    nowMs = nowMs + 3600000
    checkEq(start(), true, "(optout-reopen-next) next drive starts uploading again")
    drive(1000)
    D.stop(0, "arrive")
    pump(60000)
    checkEq(sent[#sent].args.k, "sum", "(optout-reopen-next) next drive summary is sent")

    -- (drop-*) 項目 P：真的丟掉東西時印 [MinidoracatAutoDriveFor42] log 並在本機 telemetry 記事件（why + clips）
    -- 子案 P1：optout 時同時有 1 個待送片段（outbox）＋1 個收集中的片段（u.cap）＝ clips 2
    MDAD.HUD.telemetryEnabled = function() return true end
    activeDrive = true -- 行駛中 2000ms 節奏，讓第一個片段在 outbox 留著
    nowMs = nowMs + 3600000
    start()
    local dP1 = nowMs
    drive(40000)
    drive(200, { contact = true })
    drive(6000) -- contact 收窗入 outbox
    check(U.pending(0) >= 1, "(drop-optout) setup: one clip queued in outbox")
    D.event(0, "detour", { phase = "auto", why = "noroad", ms = 12000 }) -- 開第二段收集中的片段（u.cap）
    s0 = #sent
    share = false
    local logs1 = capturePrint(function()
        if type(U.optOut) == "function" then U.optOut() end
    end)
    activeDrive = false
    D.stop(0, "arrive")
    share = true
    pump(60000)
    checkEq(#sent - s0, 0, "(drop-optout) nothing sent after optOut")
    local dLogs1 = findDropLogs(logs1)
    checkEq(#dLogs1, 1, "(drop-log-optout) prints one [MinidoracatAutoDriveFor42] log line on optout")
    check(string.find(dLogs1[1] or "", "optout", 1, true) ~= nil and string.find(dLogs1[1] or "", "clips=2", 1, true) ~= nil,
        "(drop-log-optout) log carries optout and clips=2 (" .. tostring(dLogs1[1]) .. ")")
    local loc1 = latestLocalLog(dP1)
    check(string.find(loc1, '"n":"upload-drop"', 1, true) ~= nil,
        "(drop-ev-optout) local telemetry records upload-drop event")
    check(string.find(loc1, '"n":"upload-drop","why":"optout","clips":2}', 1, true) ~= nil,
        "(drop-ev-optout) upload-drop carries why=optout and clips=2 (" .. tostring(string.match(loc1, '{"t":"e"[^\n]*"upload%-drop"[^\n]*}')) .. ")")

    -- 子案 P2：sandbox 瞬間關掉（行駛中沒開片段、outbox 空，但整趟上傳 sink 被永久丟掉）→ why=sandbox, clips=0；之後輪詢不再洗版
    nowMs = nowMs + 3600000
    start()
    local dP2 = nowMs
    drive(2000)
    sandbox.DiagnosticsUpload = false
    local logs2 = capturePrint(function()
        pump(1100)
    end)
    local logs2Quiet = capturePrint(function()
        pump(3000)
        if type(U.optOut) == "function" then U.optOut() end
        D.dropUploads()
    end)
    D.stop(0, "arrive")
    sandbox.DiagnosticsUpload = true
    local dLogs2 = findDropLogs(logs2)
    checkEq(#dLogs2, 1, "(drop-log-sandbox) prints one [MinidoracatAutoDriveFor42] log line when sandbox drops active upload")
    check(string.find(dLogs2[1] or "", "sandbox", 1, true) ~= nil and string.find(dLogs2[1] or "", "clips=0", 1, true) ~= nil,
        "(drop-log-sandbox) log carries sandbox and clips=0 (" .. tostring(dLogs2[1]) .. ")")
    checkEq(#findDropLogs(logs2Quiet), 0, "(drop-quiet) subsequent polls and repeat optOut with nothing to drop print no log")
    local loc2 = latestLocalLog(dP2)
    checkEq(count(loc2, '"n":"upload-drop"'), 1, "(drop-quiet) only one upload-drop event recorded (no repeat spam)")
    check(string.find(loc2, '"n":"upload-drop","why":"sandbox","clips":0}', 1, true) ~= nil,
        "(drop-ev-sandbox) upload-drop carries why=sandbox and clips=0 (" .. tostring(string.match(loc2, '{"t":"e"[^\n]*"upload%-drop"[^\n]*}')) .. ")")

    -- 子案 P3：U.finish 入口發現 sandbox 關掉（有一段收集中的片段 u.cap）→ 仍記 clips=1、why=sandbox 到 log 與本機 telemetry
    nowMs = nowMs + 3600000
    start()
    local dP3 = nowMs
    drive(2000)
    D.event(0, "detour", { phase = "auto", why = "noroad", ms = 12000 })
    nowMs = nowMs + 2000
    U.tick() -- optCheckMs = now + 1000
    s0 = #sent
    sandbox.DiagnosticsUpload = false
    local logs3 = capturePrint(function()
        D.stop(0, "arrive")
    end)
    sandbox.DiagnosticsUpload = true
    pump(60000)
    checkEq(#sent - s0, 0, "(drop-finish-sandbox) finish guard drops clip and summary when sandbox is off")
    local dLogs3 = findDropLogs(logs3)
    checkEq(#dLogs3, 1, "(drop-finish-sandbox) prints one [MinidoracatAutoDriveFor42] log line from finish guard")
    check(string.find(dLogs3[1] or "", "sandbox", 1, true) ~= nil and string.find(dLogs3[1] or "", "clips=1", 1, true) ~= nil,
        "(drop-finish-sandbox) log carries sandbox and clips=1 (" .. tostring(dLogs3[1]) .. ")")
    local loc3 = latestLocalLog(dP3)
    check(string.find(loc3, '"n":"upload-drop","why":"sandbox","clips":1}', 1, true) ~= nil,
        "(drop-finish-sandbox) local telemetry records upload-drop why=sandbox clips=1 (" .. tostring(string.match(loc3, '{"t":"e"[^\n]*"upload%-drop"[^\n]*}')) .. ")")

    -- 子案 P4：只有本機 telemetry 開著（沒有任何上傳 sink 也沒有待送資料）→ optOut／dropUploads 不印 log、不記事件
    nowMs = nowMs + 3600000
    share = false
    start()
    local dP4 = nowMs
    drive(1000)
    local logs4 = capturePrint(function()
        if type(U.optOut) == "function" then U.optOut() end
        D.dropUploads()
    end)
    D.stop(0, "arrive")
    share = true
    checkEq(#findDropLogs(logs4), 0, "(drop-quiet-local) no upload sink or outbox: no drop log")
    checkEq(count(latestLocalLog(dP4), '"n":"upload-drop"'), 0, "(drop-quiet-local) no upload sink or outbox: no upload-drop event")

    -- 子案 P5：已經 D.stop（沒有活躍上傳 sink），但 outbox 裡還有待送摘要 → optOut 仍算真的丟掉東西，印一行 log
    MDAD.HUD.telemetryEnabled = function() return false end
    nowMs = nowMs + 3600000
    start()
    drive(2000)
    D.stop(0, "arrive")
    check(U.pending(0) > 0, "(drop-queued-only) setup: summary queued in outbox after D.stop")
    s0 = #sent
    share = false
    local logs5 = capturePrint(function()
        if type(U.optOut) == "function" then U.optOut() end
    end)
    share = true
    pump(60000)
    checkEq(#sent - s0, 0, "(drop-queued-only) queued summary is dropped and not sent")
    local dLogs5 = findDropLogs(logs5)
    checkEq(#dLogs5, 1, "(drop-queued-only) dropping queued outbox with no active sink still logs")
    check(string.find(dLogs5[1] or "", "optout", 1, true) ~= nil and string.find(dLogs5[1] or "", "clips=0", 1, true) ~= nil,
        "(drop-queued-only) log carries optout and clips=0 (" .. tostring(dLogs5[1]) .. ")")
end

-- 1010 所有送出的片段整段 ≤ CLIP_TOTAL_MAX（第一塊宣告的 len＝全文長度；伺服器只看這個）
local maxLen = 0
for i = 1, #sent do
    local a = sent[i].args
    if a.k == "clip" and a.q == 1 and a.len > maxLen then maxLen = a.len end
end
check(maxLen > 900000 and maxLen <= U.CLIP_TOTAL_MAX, "(total) every clip sent is <= CLIP_TOTAL_MAX (max " .. maxLen .. ")")

scenario("RC4: migration, restart, conflicting roots, partial writes and rotation")
;(function()
    local fs = dofile("scripts/storage_fixture.lua")("C:/Zomboid")
    local idx, path, state = ROOT .. "index.txt", ROOT .. "summary-2.log", ROOT .. "storage-state.txt"
    local first = '{"srv":1,"u":"Synth","t":"sum","drive":1}\n'
    local history = first .. '{"srv":2,"u":"Synth","t":"sum","drive":2}\n'
    local function seed()
        S._reset()
        fs.old = { [idx] = "# type\tid\tserverTs\tfolder\tslot\tbytes\tkind\tpri\ttrig\trev\tveh\tx\ty\tuser\tdrive\nS\t2\n", [path] = history }
        fs.new, fs.filter, fs.refuse, fs.unreadable, fs.unknown = {}, nil, nil, nil, nil
        sandbox.DiagnosticsUpload, serverUser, nowMs = true, "Synth", 3
    end
    local function send(n)
        nowMs = n
        return S.receive(player0, { id = n, q = 1, n = 1, k = "sum", data = '{"t":"sum","drive":' .. n .. '}' })
    end
    seed()
    for i = 3, 5 do
        S._reset()
        check(send(i), "first append and two restarts accepted " .. i)
        check(fs.new[path] and fs.new[path]:sub(1, #history) == history and count(fs.new[path], '"drive":') == i,
            "old summary retained exactly once, new rows visible " .. i)
    end
    check(fs.old[path] == history and fs.new[state] == "ready\n", "old source unchanged after commit")
    check(send(5) and count(fs.new[path], '"drive":5') == 2, "duplicate receipt is preserved for report deduplication")
    fs.filter = function(p, text) return p == path and "" or text end
    check(not send(5), "silent drop is not mistaken for previous identical tail")
    seed()
    check(send(3), "migrate before short append")
    fs.filter = function(p, text) return p == path and text:sub(1, -2) or text end
    check(not send(4), "append must include the final LF even if readLine returns the entire row")
    seed()
    fs.filter = function(p, text) return p == path and first or text end
    check(not send(3) and fs.new[state] == "pending\n" and fs.new[path] == first, "partial prefix not committed")
    for i = 1, 2 do
        fs.filter = nil
        S._reset()
        check(not send(4) and fs.new[path] == first and fs.old[path] == history, "interrupted migration stays paused " .. i)
    end
    for _, invalid in ipairs({ "", "broken\n", first:sub(1, -2) }) do
        seed()
        fs.new[state], fs.new[idx], fs.new[path] = "ready\n", fs.old[idx], invalid
        check(not send(3) and fs.new[path] == invalid and fs.old[path] == history, "bad current file never revives old data")
        seed()
        fs.old[idx] = invalid
        check(not send(3) and next(fs.new) == nil, "invalid index is not compacted")
    end
    seed()
    fs.new[path] = first
    check(not send(3) and fs.new[path] == first and not fs.new[idx], "unconfirmed dual history is preserved")
    seed()
    fs.unreadable = path
    check(not send(3) and next(fs.new) == nil, "unreadable history or directory name collision stops writes")
    seed()
    fs.interrupt = path
    check(not send(3) and next(fs.new) == nil, "zero returns in the middle of legacy history are not EOF")
    fs.interrupt = nil
    seed()
    fs.unknown = true
    check(not send(3) and next(fs.new) == nil, "unknown root stops writes")
    seed()
    fs.refuse = state
    check(not send(3) and next(fs.new) == nil, "failed pending marker precedes all writes")
    seed()
    fs.filter = function(p, text) return p == idx and "" or text end
    check(not send(3) and fs.new[state] == "pending\n" and fs.old[path] == history, "failed compact blocks transition")
    seed()
    local full = first:sub(1, -3) .. ',"pad":"' .. string.rep("x", 1048576 - #first - 9) .. '"}\n'
    fs.old[path], fs.old[state], fs.old[ROOT .. "summary-3.log"] = full, "pending\n", first
    check(not send(3) and next(fs.new) == nil, "failed pre-upgrade rotation blocks the first private write")
    fs.old[state] = "ready\n"
    S._reset()
    check(send(3) and fs.new[path] == full and S._stats().sumIdx == 3 and fs.new[ROOT .. "summary-3.log"]:find('"drive":3'),
        "only a full slot rotates, first row written before switching")
    local nextPath = ROOT .. "summary-3.log"
    local rotated = fs.new[nextPath]
    fs.new[idx] = nil
    for i = 1, 2 do
        S._reset()
        check(not send(4) and fs.new[nextPath] == rotated and fs.new[idx] == nil, "lost private index cannot rewind a rotation " .. i)
    end
    seed()
    fs.old[path], fs.old[nextPath], fs.new[nextPath] = full, first, history
    check(not send(3) and fs.new[nextPath] == history and not fs.new[state], "conflicting inactive slot blocks first migration")
    seed()
    fs.old[path] = full
    fs.filter = function(p, text) return p == idx and text == "S\t3\n" and "" or text end
    check(not send(3) and fs.new[state] == "pending\n" and S._stats().sumIdx == 2, "dropped rotation S leaves a pending transition")
    S._reset()
    check(not send(4) and not fs.new[ROOT .. "summary-3.log"]:find('"drive":4'), "restart cannot overwrite pending new slot")
    seed()
    local function part(q, data)
        return S.receive(player0, { k = "clip", id = 1, q = q, n = 2, len = 6, kind = "stuck", pri = 1, data = data })
    end
    for _, orphan in ipairs({ false, true }) do
        seed()
        if orphan then fs.new[idx] = fs.old[idx]:gsub("S\t2", "S\t1") end
        local before = fs.new[idx]
        local clip = ROOT .. "Synth/clip-01.log"
        fs.old = { [state] = "ready\n", [clip] = "legacy" }
        for i = 1, 2 do
            S._reset()
            check(not part(1, "abc") and not fs.new[clip] and not fs.new[state] and fs.new[idx] == before,
                "legacy ready without its index never shadows old clips: " .. tostring(orphan) .. "/" .. i)
        end
    end
    seed()
    check(part(1, "abc") and not part(2, "d") and S._stats().live == 0, "short clip is not indexed")
    fs.filter = function(p, text) return text == "def" and "de" or text end
    check(part(1, "abc") and not part(2, "def") and not fs.new[idx]:find("C\t"), "short disk write has no C row")
    fs.filter = nil
    check(part(1, "abc") and part(2, "def") and S._stats().live == 1, "complete resend repairs interrupted slot")
    for i = 2, S.SLOTS do
        nowMs = i + 3
        check(part(1, "abc") and part(2, "def"), "fill slot for eviction " .. i)
    end
    fs.filter = function(p, text) return p == idx and text:sub(1, 2) == "X\t" and "" or text end
    check(not part(1, "abc") and fs.new[state] == "pending\n", "failed eviction X cannot leave a ready index")
    for i = 1, 2 do
        S._reset()
        check(not send(99) and fs.new[state] == "pending\n", "restart after failed eviction cannot resurrect stale C " .. i)
    end
    for _, user in ipairs({ "Con", "nul.old", "john.COM", "a.b.sh", "LPT9.js", "a.exe", "a.bat", "a.cmd",
            "a.msi", "a.scr", "a.pif", "a.lnk", "a.reg", "a.dll", "a.ps1", "a.vbs", "a.vbe", "a.js", "a.jse",
            "a.wsf", "a.wsh", "a.jar", "a.command", "a.app", "a.dylib", "a.so" }) do
        seed()
        serverUser = user
        local oldClip = ROOT .. user .. "/clip-01.log"
        fs.old[oldClip] = "legacy"
        fs.old[idx] = fs.old[idx] .. "C\t" .. user .. "/clip-01.log@1\t1\t" .. user
            .. "\t1\t6\tstuck\t1\t1\told\tCar\t\t\t" .. user .. "\t1\n"
        fs.forbidden = ROOT .. user .. "/"
        check(send(3) and part(1, "abc") and part(2, "def"), "unwritable old name does not block uploads: " .. user)
        S._reset()
        local ok = send(4)
        local stats = S._stats()
        check(ok and stats.live == 2 and stats.total == 12 and stats.folders[user] and stats.folders[user].slots[1]
            and fs.old[oldClip] == "legacy" and not fs.new[oldClip], "read-only history stays indexed after restart: " .. user)
        local safe
        for folder in pairs(stats.folders) do if folder ~= user then safe = folder end end
        check(safe and not safe:lower():match("%.(%w+)$") and fs.new[ROOT .. safe .. "/clip-01.log"] == "abcdef",
            "new clips use a writable folder: " .. user)
        if user == "Con" then
            local before = fs.new[idx]
            S.capOverride = 11
            check(not part(1, "abc") and fs.new[idx] == before and fs.new[ROOT .. safe .. "/clip-01.log"] == "abcdef",
                "reject impossible upload without erasing a writable clip")
            S.capOverride = 12
            check(part(1, "abc") and part(2, "def") and S._stats().total == 12,
                "exactly enough writable quota still allows replacement")
            S.capOverride = 18
            check(part(1, "abc"), "reserve six units alongside read-only and writable history")
            local pending = fs.new[idx]
            serverUser = "Other"
            local other = { k = "clip", id = 2, q = 1, n = 2, len = 7, kind = "stuck", pri = 1, data = "abc" }
            check(not S.receive(player0, other) and fs.new[idx] == pending and S._stats().total == 12,
                "read-only bytes and another upload's reservation must both fit before eviction")
            serverUser = user
            check(part(2, "def") and S._stats().total == 18, "original reservation survives rejected upload")
            S.capOverride = nil
        end
    end
    fs.close()
end)()

-- 1215（agy Neon）：私根只剩片段、沒有 index／summary／狀態檔時，舊根首搬會讓私檔遮住舊片段或被新片段蓋掉。
-- 引擎讀不到被遮住的舊檔（ModStorage.existingFile 私根優先），只能停寫交給 merge_upload_roots.py 核對。
scenario("1215: first migration stops when the private root already exists")
;(function()
    local fs = dofile("scripts/storage_fixture.lua")("C:/Zomboid")
    local idx, state = ROOT .. "index.txt", ROOT .. "storage-state.txt"
    local clip1, clip2 = ROOT .. "Synth/clip-01.log", ROOT .. "Synth/clip-02.log"
    local legacyIdx = "# type\tid\tserverTs\tfolder\tslot\tbytes\tkind\tpri\ttrig\trev\tveh\tx\ty\tuser\tdrive\n"
        .. "C\tSynth/clip-01.log@1\t1\tSynth\t1\t6\tstuck\t1\t1\told\tCar\t\t\tSynth\t1\nS\t1\n"
    local function upload(legacy, private, dir)
        S._reset()
        fs.old = legacy and { [idx] = legacyIdx, [clip1] = "legacy" } or {}
        fs.new, fs.emptyDirs = private, { [ROOT .. "Synth"] = dir }
        sandbox.DiagnosticsUpload, serverUser, nowMs = true, "Synth", 3
        return S.receive(player0, { k = "clip", id = 1, q = 1, n = 2, len = 6, kind = "stuck", pri = 1, data = "abc" })
    end
    for _, case in ipairs({ { clip1, "same name as an indexed legacy clip" }, { clip2, "slot absent from the legacy index" } }) do
        check(not upload(true, { [case[1]] = "resid" }) and fs.new[case[1]] == "resid" and not fs.new[idx]
            and not fs.new[state] and fs.old[clip1] == "legacy", "residual private clip stops migration: " .. case[2])
    end
    check(not upload(true, {}, true) and next(fs.new) == nil,
        "legacy first migration with an existing private root waits for the offline check")
    check(upload(false, {}, true) and fs.new[idx] and fs.new[state] == "ready\n",
        "new server with an empty private root still starts")
    check(upload(true, {}) and fs.new[idx]:find("Synth/clip-01.log@1", 1, true) and fs.new[state] == "ready\n",
        "legacy first migration without a private root still migrates")
    check(upload(true, { [idx] = legacyIdx, [state] = "ready\n", [clip1] = "legacy" })
        and fs.new[clip1] == "legacy" and fs.old[clip1] == "legacy" and fs.new[clip2] == "abc",
        "after offline first migration, preserve both copies of the indexed slot and receive into the next slot")
    fs.close()
end)()

-- 1223：42.22 收過、遊戲先更新到 42.23 時 MOD 還是 0.41.0 又收到件＝兩根都有索引、都沒有狀態檔。
-- 0.41.0 讀完舊索引才在私根整份改寫，所以私根那份就是目前的；以前一律 index-source 永久停收。
scenario("1223: resume after 0.41.0 wrote into the new root")
;(function()
    local fs = dofile("scripts/storage_fixture.lua")("C:/Zomboid")
    local idx, state = ROOT .. "index.txt", ROOT .. "storage-state.txt"
    local clip1, clip2 = ROOT .. "Synth/clip-01.log", ROOT .. "Synth/clip-02.log"
    local function sum(i) return ROOT .. "summary-" .. i .. ".log" end
    local function row(n) return '{"srv":' .. n .. ',"u":"Synth","t":"sum","drive":' .. n .. '}\n' end
    local head = "# type\tid\tserverTs\tfolder\tslot\tbytes\tkind\tpri\ttrig\trev\tveh\tx\ty\tuser\tdrive\n"
    local function c(slot) return "C\tSynth/clip-0" .. slot .. ".log@" .. slot .. "\t" .. slot .. "\tSynth\t" .. slot
        .. "\t6\tstuck\t1\t1\told\tCar\t\t\tSynth\t1\n" end
    local function set(old, new)
        fs.old, fs.new, fs.filter = old, new, nil
        S._reset()
        sandbox.DiagnosticsUpload, serverUser, nowMs = true, "Synth", 90
    end
    local function same(a, b)
        for k, v in pairs(a) do if b[k] ~= v then return false end end
        for k in pairs(b) do if a[k] == nil then return false end end
        return true
    end
    local function copy(t) local o = {}; for k, v in pairs(t) do o[k] = v end; return o end
    local function send(n)
        nowMs = nowMs + 1
        return S.receive(player0, { id = n, q = 1, n = 1, k = "sum", data = '{"t":"sum","drive":' .. n .. '}' })
    end
    -- 收一筆、重開再收一筆；兩筆都要在、舊根不能動。回傳接手那行印了幾次。
    local function resumes(label)
        local old, text, said = copy(fs.old), "", 0
        local rawPrint = print
        print = function(line) if tostring(line):find("upload storage resumed", 1, true) then said = said + 1 end end
        local first = send(901)
        S._reset()
        local second = send(902)
        print = rawPrint
        for i = 1, 8 do text = text .. (fs.new[sum(i)] or "") end
        check(first and second and fs.new[state] == "ready\n" and count(text, '"drive":901}') == 1
            and count(text, '"drive":902}') == 1, label .. ": both uploads are kept across a restart")
        check(same(old, fs.old), label .. ": legacy files are untouched")
        return said
    end
    local function paused(label, reason)
        local old, new, said, rawPrint = copy(fs.old), copy(fs.new), nil, print
        print = function(line) said = said or tostring(line):match("upload storage paused: (.*)") end
        local got = send(901)
        print = rawPrint
        check(not got and same(old, fs.old) and same(new, fs.new), label .. ": still paused, nothing written")
        checkEq(said, reason, label .. ": names the failure")
    end
    local function gap() -- 舊根 1 段＋摘要；空窗期再收 1 段＋1 筆摘要
        return { [idx] = head .. c(1) .. "S\t1\n", [clip1] = "legacy", [sum(1)] = row(1) .. row(2), [sum(2)] = row(3) },
            { [idx] = head .. c(1) .. "S\t1\n" .. c(2), [clip2] = "newer1", [sum(1)] = row(4) }
    end
    set(gap())
    checkEq(resumes("both roots"), 1, "resuming is announced exactly once")
    check(S._stats().live == 2 and fs.new[sum(1)]:sub(1, #row(4)) == row(4) and not fs.new[sum(1)]:find(row(1), 1, true)
        and not fs.new[sum(2)], "new root wins without merging; both clips stay indexed")
    local old, new = gap()
    new[sum(1)], old[idx], new[idx] = nil, head .. c(1) .. "S\t2\n", head .. c(1) .. "S\t2\n" .. c(2)
    set(old, new)
    resumes("only clips arrived in the gap")
    check(fs.new[sum(2)]:sub(1, #row(3)) == row(3), "current legacy summary is copied before appending")
    old, new = gap()
    old[idx], new[idx], old[sum(2)] = head .. c(1) .. c(2) .. "S\t2\n", head .. "S\t1\n", row(30)
    set(old, new)
    checkEq(resumes("legacy newer than the new root"), 1, "possible gap in older data is announced")
    old, new = gap()
    new[sum(2)] = row(2)
    set(old, new)
    resumes("next slot holds the previous cycle")
    old, new = gap()
    old[idx], new[idx], new[sum(1)] = nil, nil, nil
    old[sum(1)], old[sum(2)], old[clip1], new[clip2] = nil, nil, nil, nil
    set(old, new)
    checkEq(resumes("fresh server"), 0, "nothing to announce on a fresh server")

    for label, change in pairs({
        ["truncated new index"] = function(o, n) n[idx] = n[idx]:sub(1, -2) return "index-invalid" end,
        ["new index without a summary row"] = function(o, n) n[idx] = head .. c(1) return "index-invalid" end,
        ["damaged new summary"] = function(o, n) n[sum(1)], n[sum(2)] = row(4):sub(1, -2), row(2) return "summary-invalid" end,
        ["legacy already has a state file"] = function(o) o[state] = "ready\n" return "index-source" end,
        ["new index missing"] = function(o, n) n[idx] = nil return "private-root-exists" end,
        ["missing current summary"] = function(o, n)
            n[idx], n[sum(4)] = head .. c(1) .. "S\t3\n", row(2)
            return "summary-missing"
        end,
        ["empty first summary with nothing before it"] = function(o, n) n[sum(1)] = "" return "summary-missing" end,
        ["empty second summary with no first one"] = function(o, n)
            n[idx], n[sum(2)], n[sum(1)], o[sum(1)] = head .. c(1) .. "S\t2\n", "", nil, nil
            return "summary-missing"
        end,
        ["same before the first migration"] = function(o, n)
            o[idx], o[sum(2)], o[sum(1)] = head .. c(1) .. "S\t2\n", "", nil
            for k in pairs(copy(n)) do n[k] = nil end
            return "summary-missing"
        end,
        ["empty summary after a finished move"] = function(o, n)
            o[idx], o[sum(2)], o[state] = head .. c(1) .. "S\t2\n", "", "ready\n"
            for k in pairs(copy(n)) do n[k] = nil end
            return "summary-invalid"
        end,
        ["same in the new root"] = function(o, n)
            n[idx], n[sum(2)], n[state] = head .. c(1) .. "S\t2\n", "", "ready\n"
            return "summary-invalid"
        end,
        ["lost switch row, current in both roots"] = function(o, n) n[sum(2)] = row(50) return "summary-newer" end,
        ["lost switch row, current only in the legacy root"] = function(o, n)
            n[sum(1)], n[sum(2)] = nil, row(50)
            return "summary-newer"
        end,
        ["lost switch row, no current summary"] = function(o, n)
            o[sum(1)], n[sum(1)], n[sum(2)] = nil, nil, row(50)
            return "summary-newer"
        end,
        ["lost switch row in the same millisecond"] = function(o, n) n[sum(2)] = row(4) return "summary-newer" end,
        ["lost switch row and lost clearing"] = function(o, n) n[sum(2)] = row(2) .. row(50) return "summary-newer" end,
        ["lost switch row, clock went back later"] = function(o, n) n[sum(2)] = row(50) .. row(2) return "summary-newer" end,
        ["lost switch row, clock was ahead before"] = function(o, n)
            n[sum(1)], n[sum(2)] = row(60) .. row(4), row(50)
            return "summary-newer"
        end,
        ["lost switch row and a lost line feed"] = function(o, n)
            n[sum(2)] = row(2):sub(1, -2) .. row(50)
            return "summary-newer"
        end,
        ["next summary is too long"] = function(o, n) n[sum(2)] = row(2):rep(1048576 // #row(2) + 1) return "summary-next" end,
        ["next summary has a damaged start"] = function(o, n) n[sum(2)] = "broken\n" .. row(50) return "summary-next" end,
        ["next summary cannot be read"] = function(o, n)
            n[sum(2)], fs.unreadable = row(50), sum(2)
            return "summary-next"
        end,
    }) do
        old, new = gap()
        local reason = change(old, new)
        set(old, new)
        paused(label, reason)
        fs.unreadable = nil
    end

    -- 0.41.0 換摘要檔先寫空檔再追加；斷在中間留下空的目前檔，退回前一份接著收。
    for _, case in ipairs({ { 2, 1 }, { 1, 8 } }) do
        local cur, prev = case[1], case[2]
        old, new = gap()
        new[idx], new[sum(1)] = head .. c(1) .. "S\t" .. cur .. "\n", nil
        new[sum(prev)], new[sum(cur)], new[sum(cur + 1)] = row(5), "", row(2)
        set(old, new)
        resumes("interrupted rotation in the new root " .. cur)
        check(fs.new[sum(prev)]:sub(1, #row(5)) == row(5) and fs.new[idx]:find("S\t" .. prev .. "\n", 1, true)
            and fs.new[sum(cur)] == "", "continues in the previous summary " .. prev)
    end
    local full = row(6):sub(1, -3) .. ',"pad":"' .. string.rep("x", 1048576 - #row(6) - 9) .. '"}\n'
    set({ [idx] = head .. c(1) .. "S\t2\n", [clip1] = "legacy", [sum(1)] = full, [sum(2)] = "" }, {})
    checkEq(resumes("interrupted rotation before the first migration"), 0, "plain migration is not announced as resumed")
    check(fs.new[sum(1)] == full and S._stats().sumIdx == 2, "full previous summary is kept and rotation is redone")

    -- 第 k 次寫入時當機（沒寫到或只寫一半）再重開：只能接著收而且內容齊全，或停收而且不再動任何檔。
    local writer = fs.writer
    for label, change in pairs({
        ["append only"] = function() end,
        ["copy the current summary"] = function(o, n) n[sum(1)] = nil end,
        ["step back and copy"] = function(o, n)
            n[idx], n[sum(1)], n[sum(2)] = head .. c(1) .. "S\t2\n" .. c(2), nil, ""
        end,
    }) do
        for _, half in ipairs({ false, true }) do
            local done
            for k = 0, 9 do
                old, new = gap()
                change(old, new)
                set(old, new)
                local before, kept, left = copy(old), new[sum(1)] or old[sum(1)], k
                function fs:writer(path, append)
                    left = left - 1
                    if left < -1 or left == -1 and not half then error("crash") end
                    local w = writer(self, path, append)
                    if left >= 0 then return w end
                    return { write = function(_, text) w:write(text:sub(1, #text // 2)) error("crash") end, close = function() end }
                end
                done = send(901)
                fs.writer = writer
                S._reset()
                local crashed = copy(fs.new)
                local again = send(902)
                local text = fs.new[sum(1)] or ""
                local whole = text:sub(1, #kept) == kept
                check(same(before, fs.old) and fs.new[clip2] == "newer1" and (whole or before[sum(1)] == kept)
                    and (again and whole and fs.new[state] == "ready\n" and S._stats().live == 2 and S._stats().sumIdx == 1
                            and count(text, '"drive":902}') == 1 and count(text, '"drive":901}') == (done and 1 or 0)
                        or not again and same(crashed, fs.new)), label .. (half and ": torn" or ": lost") .. " write " .. k)
                if done then
                    check(k > 1 and again, label .. ": finishes after " .. k .. " writes")
                    break
                end
            end
            check(done, label .. ": reaches the end")
        end
    end
    fs.close()
end)()

print(string.format("情境 %d 個、斷言 %d 項、失敗 %d", scenarios, assertions, failures))
if failures > 0 then os.exit(1) end
