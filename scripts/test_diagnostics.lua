--[[
MDAD_Diagnostics.lua offline tests: load production module with an in-memory
fake filesystem. Covers allocation-off, retention and slot reuse failures,
size and I/O caps, one-file/session, manifest/index recovery and checkpoints,
escaping/privacy, collision evidence, clipboard paths, Toast, and Halo fallback.
]]

local MEDIA = "MOD/MinidoracatAutoDriveFor42/Contents/mods/MinidoracatAutoDriveFor42/42/media/lua"
local ROOTS = { "", "../" }

local function findProd()
    local rel = MEDIA .. "/client/MDAD_Diagnostics.lua"
    local i = 1
    while i <= #ROOTS do
        local path = ROOTS[i] .. rel
        local f = io.open(path, "rb")
        if f then
            f:close()
            return path
        end
        i = i + 1
    end
    error("missing MDAD_Diagnostics.lua")
end

local PROD = findProd()

local failures, assertions, scenarios = 0, 0, 0
local scenarioBase, scenarioTitle = 0, nil

local function show(v)
    if type(v) == "string" then return '"' .. v .. '"' end
    return tostring(v)
end

local function check(ok, label)
    assertions = assertions + 1
    if not ok then
        failures = failures + 1
        print("  FAIL " .. label)
    end
    return ok
end

local function checkEq(actual, expected, label)
    return check(actual == expected,
        label .. " (expected " .. show(expected) .. ", got " .. show(actual) .. ")")
end

local function closeScenario()
    if not scenarioTitle then return end
    local n = assertions - scenarioBase
    print("  " .. n .. " asserts")
end

local function scenario(title)
    closeScenario()
    scenarios = scenarios + 1
    scenarioBase = assertions
    scenarioTitle = title
    print("scenario " .. scenarios .. ": " .. title)
end

local files = {}
local writerCalls = 0
local readerCalls = 0
local listCalls = 0
local writerCloses = 0
local writerOpens = {}
local openWriters = {}
local failWriter = false
local failOpenAt = nil
-- 只讓某一個路徑的 writer 開不起來：管理檔（索引）與紀錄檔的失敗要能分開驗
local failPath = nil
local throwWrite = false
local silentDrop = false
local dropPath = nil
local lockLiveReads = false
local nowMs = 1000000
local enabled = true
local days = 7
local clipText = nil
local clipFail = false
local halos = {}
local player0 = { id = 0 }
local DAY_MS = 86400000
local menuHandlers = {}

local function resetFs()
    files = {}
    writerCalls = 0
    readerCalls = 0
    listCalls = 0
    writerCloses = 0
    writerOpens = {}
    openWriters = {}
    failWriter = false
    failOpenAt = nil
    failPath = nil
    throwWrite = false
    silentDrop = false
    dropPath = nil
    lockLiveReads = false
    clipText = nil
    clipFail = false
    halos = {}
end

function getTimestampMs() return nowMs end
function getMyDocumentFolder() return "C:/Zomboid" end
function getFileSeparator() return "/" end
function getSpecificPlayer(pn)
    if pn == 0 then return player0 end
    return nil
end
function getText(key) return key end

Clipboard = {
    setClipboard = function(text)
        if clipFail then error("clip") end
        clipText = text
    end,
}

HaloTextHelper = {
    addGoodText = function(_, text)
        halos[#halos + 1] = { kind = "good", text = text }
    end,
    addBadText = function(_, text)
        halos[#halos + 1] = { kind = "bad", text = text }
    end,
}

MDAD = {
    MOD_ID = "MinidoracatAutoDriveFor42",
    BUILD = "m57-test",
    HUD = {
        telemetryEnabled = function() return enabled end,
        telemetryRetentionDays = function() return days end,
    },
}

Events = {
    OnMainMenuEnter = {
        Add = function(fn) menuHandlers[#menuHandlers + 1] = fn end,
    },
}

local function fireMainMenu()
    local i = 1
    while i <= #menuHandlers do
        menuHandlers[i]()
        i = i + 1
    end
end

local function splitLines(content)
    local lines, n = {}, 0
    local start = 1
    while true do
        local i = string.find(content, "\n", start, true)
        if not i then
            if start <= #content then
                n = n + 1
                lines[n] = string.sub(content, start)
            end
            break
        end
        n = n + 1
        lines[n] = string.sub(content, start, i - 1)
        if string.sub(lines[n], -1) == "\r" then
            lines[n] = string.sub(lines[n], 1, #lines[n] - 1)
        end
        start = i + 1
    end
    return lines
end

local fakeIO = {}
function fakeIO.writer(path, append)
    writerCalls = writerCalls + 1
    writerOpens[#writerOpens + 1] = { path = path, append = append == true }
    if failWriter or writerCalls == failOpenAt or (failPath and path == failPath) then
        return nil
    end
    if not append or files[path] == nil then files[path] = "" end
    openWriters[path] = (openWriters[path] or 0) + 1
    local closed = false
    return {
        write = function(_, s)
            if throwWrite then error("io") end
            if not silentDrop and path ~= dropPath then
                files[path] = files[path] .. (s or "")
            end
        end,
        close = function()
            if closed then return end
            closed = true
            writerCloses = writerCloses + 1
            openWriters[path] = (openWriters[path] or 1) - 1
        end,
    }
end

function fakeIO.reader(path)
    readerCalls = readerCalls + 1
    if lockLiveReads and (openWriters[path] or 0) > 0 then return nil end
    local content = files[path]
    if content == nil then return nil end
    local lines = splitLines(content)
    local idx = 0
    return {
        readLine = function()
            idx = idx + 1
            return lines[idx]
        end,
        close = function() end,
    }
end

-- 42.23 起只走 ModStorage。一般情境＝沒有舊根的乾淨安裝；雙根案例另用 storage_fixture。
function fileExists(path)
    local private = "C:/Zomboid/mod_storage/minidoracatautodrivefor42/"
    if path:sub(1, #private) ~= private then return false end
    local rel = path:sub(#private + 1)
    if files[rel] ~= nil then return true end
    for name in pairs(files) do
        if name:sub(1, #rel + 1) == rel .. "/" then return true end
    end
    return false
end
function getModStorage(id)
    assert(id == "MinidoracatAutoDriveFor42")
    return {
        reader = function(_, path) return fakeIO.reader(path) end,
        writer = function(_, path) return fakeIO.writer(path, false) end,
        appender = function(_, path) return fakeIO.writer(path, true) end,
    }
end

function listFilesInZomboidLuaDirectory(directory)
    listCalls = listCalls + 1
    local names = {}
    local prefix = directory .. "/"
    local path
    for path in pairs(files) do
        if string.sub(path, 1, #prefix) == prefix then
            names[#names + 1] = string.sub(path, #prefix + 1)
        end
    end
    return {
        size = function() return #names end,
        get = function(_, i) return names[i + 1] end,
    }
end

dofile((PROD:gsub("client/MDAD_Diagnostics.lua$", "shared/MDAD_Storage.lua")))
local function loadProd()
    MDADDiagnostics = nil
    menuHandlers = {}
    local fn, err = loadfile(PROD)
    if not fn then error(err) end
    fn()
end

local function countNeedle(s, needle)
    if type(s) ~= "string" then return 0 end
    local n, pos = 0, 1
    while true do
        local i = string.find(s, needle, pos, true)
        if not i then return n end
        n = n + 1
        pos = i + 1
    end
end

-- 只數 session-NNN.log：管理檔 session-index.txt 也含 "session-"，用寬鬆的
-- 前綴比對會把索引算成一份紀錄檔，「固定 64 槽」的斷言就變成 65。
local function sessionFiles()
    local n = 0
    local path
    for path in pairs(files) do
        if string.find(path, "session%-%d%d%d%.log$") then n = n + 1 end
    end
    return n
end

local INDEX_PATH = "MinidoracatAutoDrive/Telemetry/session-index.txt"
local MANIFEST_PATH = "MinidoracatAutoDrive/Telemetry/manifest.txt"

-- 索引列 → { slot, startTs, endTs, bytes, reason, file, drive, part } 的陣列（順序保留）
-- （0904d 起 8 欄：drive＝同趟 id、part＝第幾檔）
local function indexRows()
    local rows = {}
    local content = files[INDEX_PATH]
    if type(content) ~= "string" then return rows end
    local lines = splitLines(content)
    local i = 1
    while i <= #lines do
        local slot, st, en, bytes, reason, file, drive, part = string.match(lines[i],
            "^(%d+)\t([%-%d%.]+)\t([%-%d%.]+)\t([%-%d%.]+)\t([^\t]*)\t([^\t]+)\t([%d%.]+)\t(%d+)$")
        if slot then
            rows[#rows + 1] = {
                slot = tonumber(slot), startTs = tonumber(st), endTs = tonumber(en),
                bytes = tonumber(bytes), reason = reason, file = file,
                drive = tonumber(drive), part = tonumber(part),
                raw = lines[i],
            }
        else
            rows[#rows + 1] = { raw = lines[i], malformed = true }
        end
        i = i + 1
    end
    return rows
end

local function indexRow(slot)
    local rows = indexRows()
    local i = 1
    while i <= #rows do
        if rows[i].slot == slot then return rows[i] end
        i = i + 1
    end
    return nil
end

local function sessionPath(i)
    local name
    if i < 10 then name = "session-00" .. i .. ".log"
    else name = "session-0" .. i .. ".log" end
    return "MinidoracatAutoDrive/Telemetry/" .. name
end

local profile = {
    valid = true, fallback = false, geometryValid = true, scriptName = 'Base.Car"X',
    bodyW = 1.8, bodyL = 4.5, halfW = 0.9, halfL = 2.25,
    centerOfMassX = 0.1, centerOfMassY = 0.55, centerOfMassZ = -0.2,
    mass = 1200, maxSpeed = 70, wheelbase = 2.6, track = 1.5,
    clamp0 = 0.9, clamp30 = 0.64, clampMax = 0.3,
    wheelFriction = 1.2, delta0Safe = 0.72, deltaVSafe = 0.24,
    rMin = 3.2, lookScale = 1.3, rearArm = 2.9, needHalf = 1.4, probeR = 3.5,
    enginePower = 4000, brakingForce = 80, offroadEfficiency = 1.1,
    rollInfluence = 0.7,
    tireFrictionMin = 1.4, tireFrictionAvg = 1.5, tireFrictionCount = 4,
    isAnyTireMissing = false,
}

loadProd()

--------------------------------------------------------------------------------
scenario("allocation-off: telemetry disabled does no file IO")
resetFs()
enabled = false
nowMs = 1000000
local w0, r0, l0 = writerCalls, readerCalls, listCalls
checkEq(MDADDiagnostics.start(0, nil, profile), false, "disabled start reports inactive")
MDADDiagnostics.sample(0, nowMs, 10, 20, 0, 30, 30, 100, 0, 0, 0, 0, "follow", 2, true, nil)
MDADDiagnostics.event(0, "x")
MDADDiagnostics.stop(0, "end")
checkEq(writerCalls, w0, "no writer open")
checkEq(readerCalls, r0, "no reader open")
checkEq(listCalls, l0, "no listFiles")
checkEq(sessionFiles(), 0, "no session files")
enabled = true

--------------------------------------------------------------------------------
scenario("sample gates 200ms normal / 100ms critical; events skip the gate")
resetFs()
nowMs = 5000
checkEq(MDADDiagnostics.start(0, nil, profile), true, "enabled start reports active")
MDADDiagnostics.sample(0, 5000, 1, 2, 0, 10, 10, 50, 0, 0, 0, 0, "follow", 1, false, nil)
MDADDiagnostics.sample(0, 5100, 1, 2, 0, 10, 10, 50, 0, 0, 0, 0, "follow", 1, false, nil)
MDADDiagnostics.event(0, "ping")
MDADDiagnostics.sample(0, 5200, 1, 2, 0, 10, 10, 50, 0, 0, 0, 0, "follow", 1, false, nil)
MDADDiagnostics.sample(0, 5300, 1, 2, 0, 10, 10, 50, 0, 0, 0, 0, "follow", 1, false, nil, true)
MDADDiagnostics.sample(0, 5400, 1, 2, 0, 10, 10, 50, 0, 1.6, 0, 0, "follow", 1, false, nil)
nowMs = 7000
MDADDiagnostics.stop(0, "end")
local body = files[sessionPath(1)] or ""
checkEq(countNeedle(body, '"t":"s"'), 4, "two normal + two critical samples")
checkEq(countNeedle(body, '"t":"e"'), 1, "event recorded between gated samples")
check(string.find(body, '"n":"ping"', 1, true) ~= nil, "event payload present")

--------------------------------------------------------------------------------
scenario("shouldSample shares the 200/100ms gate and does not mutate it")
resetFs()
loadProd()
nowMs = 5000
checkEq(MDADDiagnostics.shouldSample(0, 5000, "follow", 0, false), false,
    "no session → shouldSample false")
checkEq(MDADDiagnostics.start(0, nil, profile), true, "start for shouldSample")
checkEq(MDADDiagnostics.shouldSample(0, 5000, "follow", 0, false), true,
    "first sample would enqueue")
checkEq(MDADDiagnostics.shouldSample(0, 5000, "follow", 0, false), true,
    "shouldSample is pure: still true before sample")
MDADDiagnostics.sample(0, 5000, 1, 2, 0, 10, 10, 50, 0, 0, 0, 0, "follow", 1, false, nil)
checkEq(MDADDiagnostics.shouldSample(0, 5100, "follow", 0, false), false,
    "100ms later normal gate still closed")
checkEq(MDADDiagnostics.shouldSample(0, 5200, "follow", 0, false), true,
    "200ms later normal gate opens")
MDADDiagnostics.sample(0, 5200, 1, 2, 0, 10, 10, 50, 0, 0, 0, 0, "follow", 1, false, nil)
checkEq(MDADDiagnostics.shouldSample(0, 5250, "follow", 0, true), false,
    "critical 50ms still gated")
checkEq(MDADDiagnostics.shouldSample(0, 5300, "follow", 0, true), true,
    "critical 100ms opens")
checkEq(MDADDiagnostics.shouldSample(0, 0 / 0, "follow", 0, false), false,
    "non-finite now → shouldSample false")
nowMs = 7000
MDADDiagnostics.stop(0, "end")
local gateBody = files[sessionPath(1)] or ""
checkEq(countNeedle(gateBody, '"t":"s"'), 2, "shouldSample queries did not enqueue extra samples")
--------------------------------------------------------------------------------
scenario("batching 1s/8KiB/64 and 60s checkpoint reopen")
resetFs()
nowMs = 20000
MDADDiagnostics.start(0, nil, profile)
local opensAfterStart = #writerOpens
local headerOnly = files[sessionPath(1)] or ""
check(countNeedle(headerOnly, '"t":"s"') == 0, "header flushed, samples still buffered")
MDADDiagnostics.sample(0, 20000, 3, 4, 0, 5, 5, 9, 0, 0, 0, 0, "follow", 1, false, nil)
MDADDiagnostics.sample(0, 20200, 3, 4, 0, 5, 5, 9, 0, 0, 0, 0, "follow", 1, false, nil)
checkEq(countNeedle(files[sessionPath(1)] or "", '"t":"s"'), 0, "under 1s stays in buffer")
MDADDiagnostics.sample(0, 21000, 3, 4, 0, 5, 5, 9, 0, 0, 0, 0, "follow", 1, false, nil)
check(countNeedle(files[sessionPath(1)] or "", '"t":"s"') >= 1, "1s batch flush")
MDADDiagnostics.sample(0, 81000, 3, 4, 0, 5, 5, 9, 0, 0, 0, 0, "follow", 1, false, nil)
local sawAppend = false
local oi = opensAfterStart + 1
while oi <= #writerOpens do
    if writerOpens[oi].append and writerOpens[oi].path == sessionPath(1) then
        sawAppend = true
    end
    oi = oi + 1
end
check(sawAppend, "60s checkpoint reopens append")
nowMs = 82000
MDADDiagnostics.stop(0, "end")
checkEq(sessionFiles(), 1, "checkpoint does not create a part file")

--------------------------------------------------------------------------------
scenario("one file per session, no parts")
resetFs()
nowMs = 30000
MDADDiagnostics.start(0, nil, profile)
local k = 0
while k < 20 do
    nowMs = 30000 + k * 1000
    MDADDiagnostics.sample(0, nowMs, 8, 9, 0.2, 40, 40, 80, 0.1, 2, 0.1, 0, "follow", 2, true, nil)
    k = k + 1
end
MDADDiagnostics.stop(0, "arrive")
checkEq(sessionFiles(), 1, "single session log")
local path
for path in pairs(files) do
    check(string.find(path, ".part", 1, true) == nil, "no part suffix " .. path)
end

--------------------------------------------------------------------------------
scenario("split-screen sessions keep distinct live slots during recovery")
resetFs()
nowMs = 35000
checkEq(MDADDiagnostics.start(0, nil, profile), true, "slot 0 diagnostics starts")
nowMs = 35100
checkEq(MDADDiagnostics.start(1, nil, profile), true, "slot 1 diagnostics starts concurrently")
MDADDiagnostics.sample(0, 35200, 1, 1, 0, 1, 1, 1, 0, 0, 0, 0,
    "follow", 1, false, nil)
MDADDiagnostics.sample(1, 35200, 2, 2, 0, 1, 1, 1, 0, 0, 0, 0,
    "follow", 1, false, nil)
nowMs = 36000
MDADDiagnostics.stop(0, "end")
MDADDiagnostics.stop(1, "end")
checkEq(sessionFiles(), 2, "concurrent players use two files")
check(string.find(files[sessionPath(1)] or "", '"slot":1', 1, true) ~= nil,
    "first live slot survives second start recovery")
check(string.find(files[sessionPath(2)] or "", '"slot":2', 1, true) ~= nil,
    "second player receives next slot")

--------------------------------------------------------------------------------
scenario("escaping, privacy exclusions, sensor aggregate/near-8")
resetFs()
nowMs = 40000
MDADDiagnostics.start(0, nil, profile)
local hardS, hardL = {}, {}
local hi = 1
while hi <= 12 do
    hardS[hi] = 10 + hi
    hardL[hi] = hi - 6
    hi = hi + 1
end
local sen = {
    hardN = 12, hardS = hardS, hardL = hardL, hardX = { 9999 }, hardY = { 8888 },
    softN = 1, zombieN = 2, corpseN = 3, vehN = 0, movingVeh = false,
    unloaded = false, ready = true, sig = 7, stamp = 11, scanS = 10, roadN = 4,
    roadC = 0.5, rain = false, actualSurfaceId = 2, roundStartedAt = 39950,
    completedBandBias = 1.25, wideDoneLevel = 2, vehTiltN = 1, vehTiltM = 3.42,
}
MDADDiagnostics.sample(0, 40000, 10700.25, 9800.5, 1.2, 33, 30, 12, 0.4, 8, 0.2, 1,
    "follow", 2, true, sen)
MDADDiagnostics.sample(0, 40200, 10700.25, 9800.5, 1.2, 33, 30, 12, 0.4, 8, 0.2, 1,
    "follow", 2, true, sen)
MDADDiagnostics.event(0, 'a"b\\c' .. string.char(1))
nowMs = 42000
MDADDiagnostics.stop(0, "end")
body = files[sessionPath(1)] or ""
check(string.find(body, 'a\\"b\\\\c', 1, true) ~= nil, "event name escaped")
check(string.find(body, "\\u0001", 1, true) ~= nil, "control byte escaped")
check(string.find(body, 'Base.Car\\"X', 1, true) ~= nil, "profile scriptName escaped")
check(string.find(body, '"delta0Safe":0.72', 1, true) ~= nil,
    "approved steering envelope serialized")
check(string.find(body, '"maxSpeed":70', 1, true) ~= nil,
    "runtime max speed serialized")
check(string.find(body, '"enginePower":4000', 1, true) ~= nil,
    "runtime enginePower serialized")
check(string.find(body, '"isAnyTireMissing":false', 1, true) ~= nil,
    "isAnyTireMissing explicit false")
check(string.find(body, '"geometryValid":true', 1, true) ~= nil,
    "control geometry validity serialized")
check(string.find(body, '"centerOfMassX":0.1', 1, true) ~= nil,
    "COM x serialized")
check(string.find(body, '"centerOfMassZ":-0.2', 1, true) ~= nil,
    "COM z serialized")
check(string.find(body, '"x":10700.25', 1, true) ~= nil, "opt-in absolute x allowed")
check(string.find(body, "username", 1, true) == nil, "no username")
check(string.find(body, "steamId", 1, true) == nil, "no steamId")
check(string.find(body, "SteamID", 1, true) == nil, "no SteamID")
check(string.find(body, "chat", 1, true) == nil, "no chat")
check(string.find(body, "modlist", 1, true) == nil, "no modlist")
check(string.find(body, '"hardX"', 1, true) == nil, "no full sensor world X")
check(string.find(body, '"hardY"', 1, true) == nil, "no full sensor world Y")
check(string.find(body, '"rain":false', 1, true) ~= nil, "sensor rain false explicit")
check(string.find(body, '"actualSurfaceId":2', 1, true) ~= nil,
    "sensor actual surface id recorded")
check(string.find(body, '"roundStartedAt":39950', 1, true) ~= nil,
    "sensor round start timestamp recorded")
check(string.find(body, '"scanS":10', 1, true) ~= nil,
    "sensor round start arc length recorded (1222a)")
check(string.find(body, '"completedBandBias":1.25', 1, true) ~= nil,
    "sensor completed band bias recorded")
check(string.find(body, '"wideDoneLevel":2', 1, true) ~= nil,
    "sensor wide-band level recorded (1006)")
check(string.find(body, '"vehTiltN":1,"vehTiltM":3.42', 1, true) ~= nil,
    "sensor tilted vehicle outline count and max overhang recorded (1026i)")
check(string.find(body, '"hardS"', 1, true) == nil, "no full sensor S array")
check(countNeedle(body, '"near":') == 1, "near list only when stamp changes")
check(countNeedle(body, '{"s":') <= 8, "at most 8 near records")
check(string.find(body, '"hardN":12', 1, true) ~= nil, "sensor aggregate kept")
--------------------------------------------------------------------------------
scenario("unknown optional profile fields are omitted, not serialized as safe values")
do
    resetFs()
    loadProd()
    nowMs = 45000
    local unknown = {}
    for k, v in pairs(profile) do unknown[k] = v end
    unknown.enginePower = nil
    unknown.brakingForce = nil
    unknown.offroadEfficiency = nil
    unknown.rollInfluence = nil
    unknown.centerOfMassY = nil
    unknown.tireFrictionMin = nil
    unknown.tireFrictionAvg = nil
    unknown.tireFrictionCount = nil
    unknown.isAnyTireMissing = nil
    checkEq(MDADDiagnostics.start(0, nil, unknown), true, "unknown profile starts")
    nowMs = 45100
    MDADDiagnostics.stop(0, "end")
    local unknownBody = files[sessionPath(1)] or ""
    check(string.find(unknownBody, '"valid":true', 1, true) ~= nil,
        "legacy valid semantics remain serialized")
    check(string.find(unknownBody, '"fallback":false', 1, true) ~= nil,
        "legacy fallback semantics remain serialized")
    check(string.find(unknownBody, '"enginePower"', 1, true) == nil,
        "unknown enginePower omitted")
    check(string.find(unknownBody, '"tireFrictionCount"', 1, true) == nil,
        "unknown tire aggregate omitted")
    check(string.find(unknownBody, '"isAnyTireMissing"', 1, true) == nil,
        "unknown tire state omitted instead of false")
end


--------------------------------------------------------------------------------
scenario("copy latest/folder absolute paths and Halo")
resetFs()
nowMs = 50000
check(MDADDiagnostics.copyLatestPath(0) == false, "copy latest fails")
checkEq(halos[#halos] and halos[#halos].kind, "bad", "latest miss is Halo bad")
check(MDADDiagnostics.copyFolderPath(0) == true, "folder copy works empty")
checkEq(clipText, "C:/Zomboid/mod_storage/minidoracatautodrivefor42/MinidoracatAutoDrive/Telemetry", "folder abs path")
lockLiveReads = true
checkEq(MDADDiagnostics.start(0, nil, profile), true, "active copy session starts")
local readsBeforeLiveCopy = readerCalls
halos = {}
check(MDADDiagnostics.copyLatestPath(0) == true, "copy latest works while writer is active")
checkEq(readerCalls, readsBeforeLiveCopy, "live copy bypasses locked file reader")
checkEq(clipText, "C:/Zomboid/mod_storage/minidoracatautodrivefor42/MinidoracatAutoDrive/Telemetry/session-001.log",
    "active latest abs path")
checkEq(halos[#halos] and halos[#halos].kind, "good", "active copy Halo good")
nowMs = 51000
MDADDiagnostics.stop(0, "end")
lockLiveReads = false
check(MDADDiagnostics.copyLatestPath(0) == true, "copy latest still works after close")

--------------------------------------------------------------------------------
scenario("main menu closes writer, flushes tail, and frees runtime session")
resetFs()
nowMs = 55000
checkEq(MDADDiagnostics.start(0, nil, profile), true, "menu scenario starts")
nowMs = 55100
MDADDiagnostics.sample(0, nowMs, 5, 6, 0, 10, 10, 20, 0, 0, 0, 0,
    "follow", 1, false, nil)
local closesBeforeMenu = writerCloses
fireMainMenu()
body = files[sessionPath(1)] or ""
check(string.find(body, '"r":"menu"', 1, true) ~= nil, "menu writes end reason")
check(writerCloses > closesBeforeMenu, "menu closes active writer")
checkEq(MDADDiagnostics.sample(0, nowMs + 100, 1, 1, 0, 0, 0, 0,
    0, 0, 0, 0, "follow", 1, false, nil), false,
    "menu removes runtime diagnostics session")
nowMs = 56000
checkEq(MDADDiagnostics.start(0, nil, profile), true, "new session starts after menu cleanup")
MDADDiagnostics.stop(0, "end")
--------------------------------------------------------------------------------
scenario("explicit diagnostics failure records error reason, log, and Halo")
do
    resetFs()
    loadProd()
    nowMs = 56500
    checkEq(MDADDiagnostics.start(0, nil, profile), true, "failure scenario starts")
    halos = {}
    local originalPrint = print
    local logged = {}
    print = function(...)
        logged[#logged + 1] = tostring((select(1, ...)))
    end
    local okFail, handled = pcall(MDADDiagnostics.fail, 0,
        "physics collection failed: velocity-read")
    print = originalPrint
    check(okFail and handled == true, "failure boundary handles the active session")
    local failBody = files[sessionPath(1)] or ""
    check(string.find(failBody, '"r":"error"', 1, true) ~= nil,
        "session footer records error")
    checkEq(indexRow(1) and indexRow(1).reason, "error",
        "session index records error")
    checkEq(halos[#halos] and halos[#halos].kind, "bad",
        "diagnostics failure is visible through Halo")
    check(string.find(table.concat(logged, "\n"), "velocity-read", 1, true) ~= nil,
        "console log preserves actionable failure detail")
    checkEq(MDADDiagnostics.sample(0, nowMs + 100, 1, 1, 0, 0, 0, 0,
        0, 0, 0, 0, "follow", 1, false, nil), false,
        "failed diagnostics session is no longer live")
end


--------------------------------------------------------------------------------
scenario("start handshake is transactional and detects silent PrintWriter loss")
resetFs()
loadProd()
nowMs = 57000
failOpenAt = 2
checkEq(MDADDiagnostics.start(0, nil, profile), false,
    "append reopen failure rejects start")
checkEq(files[sessionPath(1)], "", "failed start truncates uncommitted header")
failOpenAt = nil
checkEq(MDADDiagnostics.start(0, nil, profile), true,
    "recovered writer immediately reuses slot 1")
check(string.find(files[sessionPath(1)] or "", '"slot":1', 1, true) ~= nil,
    "reused slot has committed header")
MDADDiagnostics.stop(0, "end")

writerCalls = 0
writerOpens = {}
nowMs = 57500
failOpenAt = 3
checkEq(MDADDiagnostics.start(0, nil, profile), false,
    "manifest writer failure rejects otherwise durable start")
failOpenAt = nil
writerCalls = 0
writerOpens = {}
loadProd()
nowMs = 57600
checkEq(MDADDiagnostics.start(0, nil, profile), true,
    "valid old manifest keeps aborted slot reusable after reload")
check(string.find(files[sessionPath(2)] or "", '"slot":2', 1, true) ~= nil,
    "recovered start commits into the same free slot")
MDADDiagnostics.stop(0, "end")

resetFs()
loadProd()
nowMs = 58000
silentDrop = true
checkEq(MDADDiagnostics.start(0, nil, profile), false,
    "non-throwing lost write fails durability readback")
checkEq(halos[#halos] and halos[#halos].kind, "bad",
    "silent durability failure is visible")
silentDrop = false
checkEq(MDADDiagnostics.start(0, nil, profile), true,
    "slot remains reusable after silent start failure")
MDADDiagnostics.stop(0, "end")

resetFs()
loadProd()
nowMs = 59000
local badProfile = setmetatable({}, {
    __index = function() error("profile-read") end,
})
checkEq(MDADDiagnostics.start(0, nil, badProfile), false,
    "profile encoding failure rejects start without escaping")
checkEq(MDADDiagnostics.start(0, nil, profile), true,
    "profile encoding failure leaves slot reusable")
MDADDiagnostics.stop(0, "end")

--------------------------------------------------------------------------------
scenario("manifest recovery by scanning fixed headers")
resetFs()
nowMs = 60000
files["MinidoracatAutoDrive/Telemetry/manifest.txt"] = "not\ta\tmanifest\n"
files[sessionPath(3)] = '{"v":1,"t":"h","slot":3,"ts":60000,"ret":7,"build":"","profile":null}\n'
MDADDiagnostics.start(0, nil, profile)
nowMs = 61000
MDADDiagnostics.stop(0, "end")
check(files[sessionPath(1)] ~= nil and files[sessionPath(1)] ~= "", "allocates free slot 1")
check(string.find(files[sessionPath(3)], '"slot":3', 1, true) ~= nil,
    "occupied slot 3 header kept")
local man = files["MinidoracatAutoDrive/Telemetry/manifest.txt"] or ""
check(string.find(man, "1\t", 1, true) ~= nil, "rewrote manifest TSV")

--------------------------------------------------------------------------------
scenario("slot reuse: retention, clock rollback; full ring overwrites oldest")
resetFs()
days = 1
nowMs = 100000
local n = 1
while n <= 64 do
    nowMs = 100000 + n
    MDADDiagnostics.start(0, nil, profile)
    MDADDiagnostics.stop(0, "end")
    n = n + 1
end
checkEq(sessionFiles(), 64, "64 fixed slots filled")
local first = files[sessionPath(1)]
nowMs = 100000 + 65
-- 2026-09-02 使用者裁定「滿了照樣寫」：全槽都在保留期內時覆蓋 started 最舊
-- 的槽（slot 1），不再拒寫。truncate 驗證與 fail-closed 家規不變。
checkEq(MDADDiagnostics.start(0, nil, profile), true,
    "full ring overwrites the oldest slot instead of refusing")
MDADDiagnostics.sample(0, nowMs, 1, 1, 0, 0, 0, 0, 0, 0, 0, 0, "follow", 1, false, nil)
MDADDiagnostics.stop(0, "end")
check(files[sessionPath(1)] ~= first, "oldest slot content replaced")
check(string.find(files[sessionPath(1)] or "", '"t":"h"', 1, true) ~= nil,
    "overwritten slot starts with a fresh header")
checkEq(sessionFiles(), 64, "overwrite never grows past 64 files")
nowMs = 100000 + DAY_MS + 10000
MDADDiagnostics.start(0, nil, profile)
nowMs = nowMs + 1000
MDADDiagnostics.stop(0, "end")
checkEq(sessionFiles(), 64, "reuse never grows past 64 files")


resetFs()
days = 7
nowMs = 9e12
MDADDiagnostics.start(0, nil, profile)
MDADDiagnostics.stop(0, "end")
local future = files[sessionPath(1)]
nowMs = 2000
MDADDiagnostics.start(0, nil, profile)
MDADDiagnostics.stop(0, "end")
check(files[sessionPath(1)] ~= future, "clock rollback treats future stamp as expired")
check(string.find(files[sessionPath(1)] or "", '"ts":2000', 1, true) ~= nil,
    "rollback reuses slot 1 at the rolled-back clock")

--------------------------------------------------------------------------------
scenario("size cap 2MiB, writer nil/errors stop diagnostics only")
resetFs()
days = 7
nowMs = 70000
MDADDiagnostics.start(0, nil, profile)
local big = string.rep("x", 8000)
local ei = 1
while ei <= 400 do
    nowMs = 70000 + ei * 1000
    MDADDiagnostics.event(0, big)
    ei = ei + 1
end
local capBody = files[sessionPath(1)] or ""
check(#capBody <= 2097152, "session file stays within 2MiB")
local capLen = #capBody
-- 2026-09-04 使用者裁定：寫滿自動接續下一槽（長路線 2MiB 只錄得到前兩分鐘）。
-- 契約：① 第 1 檔封尾 reason=continued、大小不再變；② 第 2 檔 header 帶同一 drive、
-- part=2、cont=第 1 檔名；③ 溢出的那一列落在第 2 檔（不丟）；④ sample 回 true（還在錄）；
-- ⑤ index 兩列同 drive、part 1／2；⑥ stop 落在第 2 檔。
check(string.find(capBody, '"r":"continued"', 1, true) ~= nil,
    "full file ends with a continued footer")
local body2 = files[sessionPath(2)] or ""
check(string.find(body2, '"t":"h"', 1, true) ~= nil, "continuation opens a new slot with a header")
check(string.find(body2, '"drive":70000', 1, true) ~= nil
    and string.find(body2, '"part":2', 1, true) ~= nil
    and string.find(body2, '"cont":"session-001.log"', 1, true) ~= nil,
    "continuation header chains drive/part/cont")
check(string.find(files[sessionPath(1)] or "", '"drive":70000,"part":1', 1, true) ~= nil,
    "first file header carries drive/part 1")
check(string.find(body2, big, 1, true) ~= nil, "the overflowing record lands in the continuation")
nowMs = nowMs + 1000
MDADDiagnostics.event(0, big)
checkEq(MDADDiagnostics.sample(0, nowMs, 1, 1, 0, 0, 0, 0, 0, 0, 0, 0,
    "follow", 1, false, nil), true, "recording continues after the size cap")
checkEq(#(files[sessionPath(1)] or ""), capLen, "sealed first file no longer grows")
check(#(files[sessionPath(2)] or "") > #body2, "continuation keeps appending")
local r1, r2 = indexRow(1), indexRow(2)
check(r1 ~= nil and r2 ~= nil, "index lists both parts")
if r1 and r2 then
    checkEq(r1.reason, "continued", "index marks part 1 as continued")
    checkEq(r2.reason, "active", "index marks part 2 active")
    checkEq(r1.drive, 70000, "part 1 drive id = first start")
    checkEq(r2.drive, 70000, "part 2 shares the drive id")
    checkEq(r1.part, 1, "part 1 numbered 1")
    checkEq(r2.part, 2, "part 2 numbered 2")
end
MDADDiagnostics.stop(0, "end")
check(string.find(files[sessionPath(2)] or "", '"r":"end"', 1, true) ~= nil,
    "stop footer lands in the continuation")
r2 = indexRow(2)
checkEq(r2 and r2.reason, "end", "index closes part 2 with the stop reason")

resetFs()
loadProd()
failWriter = true
nowMs = 80000
checkEq(MDADDiagnostics.start(0, nil, profile), false, "nil writer rejects start")
checkEq(halos[#halos] and halos[#halos].kind, "bad", "nil writer failure is visible")
checkEq(sessionFiles(), 0, "nil writer does not keep a session file")
failWriter = false
throwWrite = true
checkEq(MDADDiagnostics.start(0, nil, profile), false, "throwing writer rejects start")
checkEq(MDADDiagnostics.sample(0, 80100, 1, 1, 0, 0, 0, 0, 0, 0, 0, 0,
    "follow", 1, false, nil), false, "failed writer leaves no live session")
throwWrite = false

--------------------------------------------------------------------------------
scenario("session index: raw epoch rows, occupied-only, bounded 64, retention clears")
resetFs()
loadProd()
days = 7
nowMs = 1788113696982
checkEq(MDADDiagnostics.start(0, nil, profile), true, "index scenario starts")
local irow = indexRow(1)
check(irow ~= nil, "index carries a row for the committed slot")
if irow then
    checkEq(irow.startTs, 1788113696982, "startTs is raw epoch ms")
    checkEq(irow.endTs, 0, "a live session has endTs 0")
    checkEq(irow.reason, "active", "committed start records active")
    checkEq(irow.file, "session-001.log", "row names its session file")
    check(irow.bytes > 0, "row carries the committed header bytes")
    check(string.find(irow.raw, ":", 1, true) == nil, "no clock formatting in the index")
    check(string.find(irow.raw, "+", 1, true) == nil, "no timezone offset in the index")
end
checkEq(#indexRows(), 1, "index lists occupied slots only")
nowMs = 1788113900123
MDADDiagnostics.stop(0, "arrive")
irow = indexRow(1)
check(irow ~= nil, "a stopped slot stays in the index")
if irow then
    checkEq(irow.endTs, 1788113900123, "stop writes the raw epoch endTs")
    checkEq(irow.reason, "arrive", "stop reason lands in the index")
    check(irow.bytes > 0, "stop refreshes the byte count")
end

resetFs()
loadProd()
days = 1
local idxN = 1
while idxN <= 64 do
    nowMs = 2000000 + idxN
    MDADDiagnostics.start(0, nil, profile)
    MDADDiagnostics.stop(0, "end")
    idxN = idxN + 1
end
checkEq(#indexRows(), 64, "index never grows past the 64 fixed slots")
nowMs = 2000000 + DAY_MS + 5000
MDADDiagnostics.start(0, nil, profile)
MDADDiagnostics.stop(0, "end")
checkEq(#indexRows(), 1, "retention cleanup drops expired rows from the index")
checkEq(indexRows()[1] and indexRows()[1].slot, 1, "the reused slot is the only row left")

resetFs()
loadProd()
days = 1
nowMs = 3000000
MDADDiagnostics.start(0, nil, profile)
MDADDiagnostics.stop(0, "end")
checkEq(#indexRows(), 1, "one recorded session before expiry")
nowMs = 3000000 + DAY_MS + 1000
failPath = sessionPath(1)
checkEq(MDADDiagnostics.start(0, nil, profile), true,
    "unwritable expired slot is skipped for the next free slot")
failPath = nil
MDADDiagnostics.stop(0, "end")
checkEq(#indexRows(), 2, "failed retention keeps the old row visible and adds slot 2")
check(indexRow(1) ~= nil and #(files[sessionPath(1)] or "") > 0,
    "untruncated coordinate log remains indexed")
checkEq(indexRow(2) and indexRow(2).slot, 2, "new session uses slot 2")

--------------------------------------------------------------------------------
scenario("index recovery: reason survives reload; stale active becomes interrupted")
resetFs()
loadProd()
days = 7
nowMs = 4000000
checkEq(MDADDiagnostics.start(0, nil, profile), true, "reason recovery scenario starts")
nowMs = 4001000
MDADDiagnostics.stop(0, "UI_MinidoracatAutoDrive_Stuck")
checkEq(indexRow(1) and indexRow(1).reason, "UI_MinidoracatAutoDrive_Stuck",
    "translation-key reasons survive the TSV")
local stoppedEnd = indexRow(1) and indexRow(1).endTs
local stoppedBytes = indexRow(1) and indexRow(1).bytes
files[MANIFEST_PATH] = "corrupt\n"
loadProd()
nowMs = 4002000
checkEq(MDADDiagnostics.start(0, nil, profile), true,
    "index restores a stopped slot when manifest is corrupt")
checkEq(indexRow(1) and indexRow(1).reason, "UI_MinidoracatAutoDrive_Stuck",
    "recovery preserves the old reason")
checkEq(indexRow(1) and indexRow(1).endTs, stoppedEnd,
    "recovery preserves the old endTs")
checkEq(indexRow(1) and indexRow(1).bytes, stoppedBytes,
    "recovery preserves the old durable bytes")
checkEq(indexRow(2) and indexRow(2).reason, "active", "the new session is the active row")
nowMs = 4003000
MDADDiagnostics.stop(0, "end")

resetFs()
loadProd()
nowMs = 5000000
checkEq(MDADDiagnostics.start(0, nil, profile), true, "crash simulation starts")
local headerBytes = indexRow(1) and indexRow(1).bytes or 0
nowMs = 5061000
checkEq(MDADDiagnostics.sample(0, nowMs, 1, 1, 0, 5, 5, 9, 0, 0, 0, 0,
    "follow", 1, false, nil), true, "60s sample checkpoint remains live")
local checkpointBytes = indexRow(1) and indexRow(1).bytes or 0
check(checkpointBytes > headerBytes, "periodic checkpoint persists newer durable bytes")
loadProd() -- 沒有 stop：模擬當掉／強制關閉
nowMs = 5062000
checkEq(MDADDiagnostics.start(0, nil, profile), true, "session after a crash starts")
checkEq(indexRow(1) and indexRow(1).reason, "interrupted",
    "an active row with no live session recovers as interrupted")
checkEq(indexRow(1) and indexRow(1).bytes, checkpointBytes,
    "crash recovery keeps the last durable checkpoint bytes")
MDADDiagnostics.stop(0, "end")

resetFs()
loadProd()
nowMs = 6000000
MDADDiagnostics.start(0, nil, profile)
nowMs = 6001000
MDADDiagnostics.stop(0, "menu")
files[INDEX_PATH] = nil
loadProd()
nowMs = 6002000
checkEq(MDADDiagnostics.start(0, nil, profile), true, "start works without an index file")
checkEq(indexRow(1) and indexRow(1).reason, "menu",
    "a missing index falls back to the last end record of the newest slot")
MDADDiagnostics.stop(0, "end")

--------------------------------------------------------------------------------
scenario("index write failure never takes down a durable session")
resetFs()
loadProd()
nowMs = 7000000
failPath = INDEX_PATH
checkEq(MDADDiagnostics.start(0, nil, profile), true,
    "index failure does not reject an otherwise durable start")
checkEq(MDADDiagnostics.sample(0, 7000000, 1, 1, 0, 5, 5, 9, 0, 0, 0, 0,
    "follow", 1, false, nil), true, "the session keeps recording without an index")
nowMs = 7001000
MDADDiagnostics.stop(0, "end")
check(string.find(files[sessionPath(1)] or "", '"r":"end"', 1, true) ~= nil,
    "session data still ends durably")
checkEq(files[INDEX_PATH], nil, "no index file was produced")
failPath = nil

resetFs()
loadProd()
nowMs = 7020000
checkEq(MDADDiagnostics.start(0, nil, profile), true,
    "stale-active index scenario starts with a durable index")
checkEq(indexRow(1) and indexRow(1).reason, "active",
    "the initial index row records an active session")
failPath = INDEX_PATH
nowMs = 7021000
MDADDiagnostics.stop(0, "arrive")
checkEq(indexRow(1) and indexRow(1).reason, "active",
    "failed index finalization leaves the earlier active row on disk")
check(string.find(files[sessionPath(1)] or "", '"r":"arrive"', 1, true) ~= nil,
    "the session footer still records the true final reason")
failPath = nil
loadProd()
nowMs = 7022000
checkEq(MDADDiagnostics.start(0, nil, profile), true,
    "reload repairs a stale active index from manifest and footer")
checkEq(indexRow(1) and indexRow(1).reason, "arrive",
    "a normally closed session is not mislabeled interrupted")
checkEq(indexRow(1) and indexRow(1).endTs, 7021000,
    "repair preserves the manifest final timestamp")
MDADDiagnostics.stop(0, "end")

--------------------------------------------------------------------------------
scenario("final manifest failure stays indexed and self-heals on reload")
resetFs()
loadProd()
nowMs = 7050000
checkEq(MDADDiagnostics.start(0, nil, profile), true, "manifest-finalization scenario starts")
failPath = MANIFEST_PATH
nowMs = 7051000
MDADDiagnostics.stop(0, "arrive")
failPath = nil
local finalizationRow = indexRow(1)
checkEq(finalizationRow and finalizationRow.reason, "arrive",
    "index still commits the final reason when manifest finalization fails")
check(finalizationRow and finalizationRow.bytes > 0,
    "index still commits durable bytes when manifest finalization fails")
local finalizationBytes = finalizationRow and finalizationRow.bytes
loadProd()
nowMs = 7052000
checkEq(MDADDiagnostics.start(0, nil, profile), true,
    "a later start recovers from the newer index row")
checkEq(indexRow(1) and indexRow(1).reason, "arrive",
    "recovery repairs the stale active manifest without losing the reason")
checkEq(indexRow(1) and indexRow(1).bytes, finalizationBytes,
    "recovery repairs the stale active manifest without losing durable bytes")
MDADDiagnostics.stop(0, "end")

--------------------------------------------------------------------------------
scenario("I/O failure reason outranks normal stop and size; durable bytes survive reload")
resetFs()
loadProd()
nowMs = 7100000
checkEq(MDADDiagnostics.start(0, nil, profile), true, "checkpoint failure scenario starts")
local beforeFailureBytes = indexRow(1) and indexRow(1).bytes or 0
failPath = sessionPath(1)
nowMs = 7161000
checkEq(MDADDiagnostics.sample(0, nowMs, 1, 1, 0, 5, 5, 9, 0, 0, 0, 0,
    "follow", 1, false, nil), false, "append reopen failure stops diagnostics")
failPath = nil
local errorRow = indexRow(1)
checkEq(errorRow and errorRow.reason, "error", "checkpoint I/O failure persists error")
checkEq(errorRow and errorRow.endTs, 7161000, "error row records failure timestamp")
check(errorRow and errorRow.bytes > beforeFailureBytes,
    "error row records the last verified durable bytes")
local errorBytes = errorRow and errorRow.bytes
loadProd()
nowMs = 7162000
checkEq(MDADDiagnostics.start(0, nil, profile), true, "reload after I/O failure starts")
checkEq(indexRow(1) and indexRow(1).reason, "error", "error survives reload")
checkEq(indexRow(1) and indexRow(1).bytes, errorBytes, "durable error bytes survive reload")
MDADDiagnostics.stop(0, "end")

resetFs()
loadProd()
nowMs = 7200000
MDADDiagnostics.start(0, nil, profile)
dropPath = sessionPath(1)
nowMs = 7201000
MDADDiagnostics.stop(0, "arrive")
dropPath = nil
checkEq(indexRow(1) and indexRow(1).reason, "error",
    "stop durability failure cannot be mislabeled arrive")

resetFs()
loadProd()
nowMs = 7300000
MDADDiagnostics.start(0, nil, profile)
dropPath = sessionPath(1)
local bigDrop = string.rep("z", 8000)
local dropN = 1
while dropN <= 400 do
    MDADDiagnostics.event(0, bigDrop)
    dropN = dropN + 1
end
dropPath = nil
checkEq(indexRow(1) and indexRow(1).reason, "error",
    "size-full durability failure cannot be mislabeled size")

--------------------------------------------------------------------------------
scenario("copy success uses the shared framework Toast; Halo is the fallback")
resetFs()
loadProd()
nowMs = 8000000
local toasts = {}
MinidoracatUI = { v1 = {
    API_MAJOR = 1,
    CAPABILITIES = { toast = true },
    Toast = { show = function(opts)
        toasts[#toasts + 1] = opts
        return opts
    end },
} }
MDADDiagnostics.start(0, nil, profile)
nowMs = 8001000
MDADDiagnostics.stop(0, "end")
halos = {}
check(MDADDiagnostics.copyLatestPath(0) == true, "copy latest works with the framework")
checkEq(#toasts, 1, "copy latest raises exactly one Toast")
checkEq(toasts[1] and toasts[1].title, "UI_MinidoracatAutoDrive_Section",
    "Toast title resolves through the short section-name key (not the prefixed ESC page title)")
checkEq(toasts[1] and toasts[1].message, "UI_MinidoracatAutoDrive_TelemetryCopied",
    "Toast message resolves through the copied translation key")
checkEq(#halos, 0, "the shared Toast replaces the good Halo")
check(MDADDiagnostics.copyFolderPath(0) == true, "copy folder works with the framework")
checkEq(#toasts, 2, "the folder button raises a Toast too")

MinidoracatUI.v1.CAPABILITIES.toast = false
halos = {}
check(MDADDiagnostics.copyFolderPath(0) == true, "capability off still copies")
checkEq(#halos, 1, "capability off falls back to exactly one Halo")
checkEq(halos[1] and halos[1].kind, "good", "the capability-off fallback Halo is good")

MinidoracatUI.v1.CAPABILITIES.toast = true
MinidoracatUI.v1.Toast.show = function() error("toast") end
halos = {}
check(MDADDiagnostics.copyFolderPath(0) == true, "a throwing Toast still reports success")
checkEq(#halos, 1, "a throwing Toast falls back to one Halo")
checkEq(halos[1] and halos[1].kind, "good", "the throwing-Toast fallback Halo is good")

MinidoracatUI.v1.Toast.show = function() return nil end
halos = {}
check(MDADDiagnostics.copyFolderPath(0) == true, "a pending or dropped Toast still reports success")
checkEq(#halos, 1, "a nil Toast result falls back to one immediate Halo")
checkEq(halos[1] and halos[1].kind, "good", "the nil-Toast fallback Halo is good")

clipFail = true
halos = {}
check(MDADDiagnostics.copyFolderPath(0) == false, "clipboard failure still reports false")
checkEq(halos[#halos] and halos[#halos].kind, "bad", "failures stay on the bad Halo")
check(MDADDiagnostics.copyReportLink(0) == false, "report link clipboard failure reports false")
checkEq(halos[#halos] and halos[#halos].kind, "bad", "report link failure is a bad Halo")
clipFail = false

-- 回報導航問題：複製固定的 GitHub 表單網址，Toast 走專屬的 ReportLinkCopied 鍵。
MinidoracatUI.v1.Toast.show = function(opts)
    toasts[#toasts + 1] = opts
    return opts
end
toasts = {}
halos = {}
clipText = nil
check(MDADDiagnostics.copyReportLink(0) == true, "report link copies")
checkEq(clipText, "https://github.com/Minidoracat/MinidoracatAutoDriveFor42/issues/new/choose",
    "report link is the GitHub issue chooser")
checkEq(clipText, MDADDiagnostics.REPORT_URL, "REPORT_URL is what gets copied")
checkEq(#toasts, 1, "report link raises one Toast")
checkEq(toasts[1] and toasts[1].message, "UI_MinidoracatAutoDrive_ReportLinkCopied",
    "report Toast uses the report-link translation key, not the path one")
checkEq(#halos, 0, "report Toast replaces the Halo")
MinidoracatUI.v1.CAPABILITIES.toast = false
halos = {}
check(MDADDiagnostics.copyReportLink(0) == true, "report link without Toast still copies")
checkEq(halos[1] and halos[1].kind, "good", "report link falls back to a good Halo")
check(halos[1] and halos[1].text == "UI_MinidoracatAutoDrive_ReportLinkCopied",
    "report fallback Halo resolves the report-link key")

-- 頭上提示同步 Toast：停留隨字數、夾 3–12 秒；失敗提示＝紅框；good 退路不重打 Toast。
MinidoracatUI.v1.CAPABILITIES.toast = true
toasts, halos = {}, {}
clipFail = true
check(MDADDiagnostics.copyReportLink(0) == false, "copy failure still reports false")
clipFail = false
checkEq(#halos, 1, "copy failure keeps its Halo")
checkEq(#toasts, 1, "copy failure also raises one Toast")
checkEq(toasts[1] and toasts[1].colors and toasts[1].colors.border.r, 0.85, "failure Toast uses the red border")
checkEq(toasts[1] and toasts[1].maxLines, 4, "failure Toast wraps instead of truncating")
checkEq(MDADDiagnostics.toastHoldMs("hi"), 3000, "short text holds the 3 s floor")
checkEq(MDADDiagnostics.toastHoldMs(string.rep("x", 50)), 6500, "hold grows 80 ms per character")
checkEq(MDADDiagnostics.toastHoldMs(string.rep("x", 500)), 12000, "long text caps at 12 s")
-- 提前提示（卡 #693）：自訂停留、回傳 Toast 物件、可以提前收掉；框架沒有 dismiss 也不出錯。
do
    local t = MDADDiagnostics.toastHold("hint", "bad", 9400)
    checkEq(t and t.holdMs, 9400, "toastHold takes a custom hold and returns the handle")
    local dismissed = nil
    MDADDiagnostics.toastDismiss(t)
    MinidoracatUI.v1.Toast.dismiss = function(x) dismissed = x end
    MDADDiagnostics.toastDismiss(t)
    check(dismissed ~= nil and dismissed == t, "toastDismiss hands the same object to the framework")
    MinidoracatUI.v1.Toast.dismiss = nil
    local n = #toasts
    MinidoracatUI.v1.Toast.active = { 1, 2, 3 }
    check(MDADDiagnostics.toastNow("hint", "bad", 9400) == nil and #toasts == n, "toastNow does not queue behind three toasts")
    MinidoracatUI.v1.Toast.active = { 1, 2 }
    check(MDADDiagnostics.toastNow("hint", "bad", 9400) ~= nil and #toasts == n + 1, "toastNow shows when a slot is free")
    MinidoracatUI.v1.Toast.active = nil
end
MinidoracatUI.v1.Toast.show = function(opts) toasts[#toasts + 1] = opts return nil end
toasts, halos = {}, {}
check(MDADDiagnostics.copyReportLink(0) == true, "pending Toast copy still succeeds")
checkEq(#toasts, 1, "a pending Toast is not re-queued by the good Halo fallback")
MinidoracatUI = nil

--------------------------------------------------------------------------------
scenario("nearest hard points carry r/x/y for collision analysis")
resetFs()
loadProd()
nowMs = 9000000
MDADDiagnostics.start(0, nil, profile)
local nhS, nhL, nhR, nhX, nhY = {}, {}, {}, {}, {}
local nhi = 1
while nhi <= 3 do
    nhS[nhi] = 10 + nhi
    nhL[nhi] = nhi * 0.125
    nhR[nhi] = 0.6
    nhX[nhi] = 3724 + nhi
    nhY[nhi] = 8388 + nhi
    nhi = nhi + 1
end
-- 第 4 顆只有 x 沒有 y：半個世界座標比沒有更容易誤讀，整組不寫
nhS[4] = 14
nhL[4] = 0.5
nhR[4] = 0.25
nhX[4] = 1
local nsen = {
    hardN = 4, hardS = nhS, hardL = nhL, hardR = nhR, hardX = nhX, hardY = nhY,
    softN = 0, zombieN = 0, corpseN = 0, vehN = 12, movingVeh = true,
    unloaded = false, ready = true, sig = 3, stamp = 21, scanS = 10, roadN = 2,
}
MDADDiagnostics.sample(0, 9000000, 3724, 8388, 0.5, 0.2, 15, 40,
    5.57, 0.1, 0.2, 900, "follow", 2, true, nsen)
nowMs = 9001000
MDADDiagnostics.stop(0, "end")
local nearBody = files[sessionPath(1)] or ""
check(string.find(nearBody, '{"s":1,"l":0.125,"r":0.6,"x":3725,"y":8389}', 1, true) ~= nil,
    "the nearest point serializes s/l/r/x/y together")
checkEq(countNeedle(nearBody, '"r":0.6'), 3, "every point with a radius reports it")
check(string.find(nearBody, '{"s":4,"l":0.5,"r":0.25}', 1, true) ~= nil,
    "half a world coordinate is dropped, radius kept")
check(string.find(nearBody, '"hardR"', 1, true) == nil, "no full sensor R array")
check(string.find(nearBody, '"hardX"', 1, true) == nil, "no full sensor X array")

--------------------------------------------------------------------------------
-- 1006：本機紀錄也要有撞擊事件（impactLike 原本只觸發上傳片段，E2E／campaign 的本機 session 看不到撞擊）；
-- 伺服器拉回（相鄰兩筆位移遠超 |v|·間隔＋餘裕；1005j 正式服 41 km/h 時跳 171m）不算撞擊、記 teleport 事件。
-- 違規證明：拿掉本機 impact 事件＝(impact) 紅；不看上升緣＝(edge) 紅；拿掉 teleport 事件＝(tp) 紅；瞬移仍算撞擊＝(tp-imp) 紅。
scenario("local session records impact and teleport events (shared impactLike threshold)")
resetFs()
loadProd()
MDADUpload = nil
assert(loadfile((string.gsub(PROD, "MDAD_Diagnostics%.lua$", "MDAD_Upload.lua"))))()
nowMs = 9050000
MDADDiagnostics.start(0, nil, profile)
local function impSample(t, px, spd)
    MDADDiagnostics.sample(0, t, px, 500, 0, spd, 60, 400, 0, 0, 0, 0, "follow", 3, true, nil)
end
impSample(9050000, 100, 60)
impSample(9050200, 103.3, 60)
impSample(9050400, 104, 20)   -- 60→20／200ms＝55 m/s²：撞擊上升緣
impSample(9050600, 104.5, 5)  -- 20→5＝20.8 m/s² 仍達門檻、不是上升緣
impSample(9050800, 104.8, 5)
impSample(9051000, 107, 41)
impSample(9051200, 278, 10)   -- 跳 171m 且掉速：瞬移，不是撞擊
impSample(9051400, 278.5, 10)
nowMs = 9052000
MDADDiagnostics.stop(0, "end")
local impBody = files[sessionPath(1)] or ""
local function evField(name, key)
    local line = string.match(impBody, '{"t":"e","ts":[%d%.]+,"n":"' .. name .. '"[^\n]*') or ""
    return tonumber(string.match(line, '"' .. key .. '":([%-%d%.]+)'))
end
checkEq(countNeedle(impBody, '"n":"impact"'), 1, "(impact)(edge)(tp-imp) one impact event: the rising edge only, not the jump")
checkEq(evField("impact", "speed"), 60, "(impact) speed before the hit")
checkEq(evField("impact", "dv"), 40, "(impact) speed drop km/h")
checkEq(evField("impact", "ms"), 200, "(impact) raw sample gap")
checkEq(evField("impact", "x"), 104, "(impact) where")
checkEq(countNeedle(impBody, '"n":"teleport"'), 1, "(tp) one teleport event")
checkEq(evField("teleport", "d"), 171, "(tp) jump distance")
checkEq(evField("teleport", "oldX"), 107, "(tp) from")
checkEq(evField("teleport", "x"), 278, "(tp) to")
checkEq(evField("teleport", "speed"), 41, "(tp) speed before the jump")
MDADUpload = nil

--------------------------------------------------------------------------------
-- 1008：impact 事件帶分類 cls 與有號掉速 dvs。被頂退時車速反號，|速度| 相減會低估（正式服 0.23.0 會車被頂退一例實際約 54 記成
-- 9.6）；凍結樣本（車速與 vl／vt 三者精確為 0，MP 伺服器拉回前一筆）本機事件也標 frozen。
-- 違規證明：dvs 用 |速度| 相減＝(dvs) 紅；事件不帶 cls＝(cls) 紅；impactClass 不分 frozen＝(frozen) 紅。
scenario("1008 impact event carries cls and the signed speed drop")
resetFs()
loadProd()
MDADUpload = nil
assert(loadfile((string.gsub(PROD, "MDAD_Diagnostics%.lua$", "MDAD_Upload.lua"))))()
nowMs = 9060000
MDADDiagnostics.start(0, nil, profile)
local function clsSample(t, px, spd, vl)
    MDADDiagnostics.sample(0, t, px, 500, 0, spd, 60, 400, 0, 0, 0, 0, "follow", 3, true, nil, false,
        nil, nil, nil, nil, nil, nil, nil, nil, nil, false, false, false, false, false,
        { vLong = vl, vLat = vl == 0 and 0 or 0.01 })
end
clsSample(9060000, 100, 40, 11)
clsSample(9060200, 102.2, 40, 11)
clsSample(9060400, 103, -20, -5.5)  -- 被頂退：40→−20，|速度| 只掉 20、有號掉 60
clsSample(9060600, 102, -20, -5.5)
clsSample(9060800, 101, -17, -4.7)
clsSample(9061000, 102, 70, 19.4)
clsSample(9061200, 106, 70, 19.4)
clsSample(9061400, 106, 0, 0)       -- 凍結：70→0、vl／vt 精確為 0
nowMs = 9062000
MDADDiagnostics.stop(0, "end")
local clsBody = files[sessionPath(1)] or ""
local clsEv = {}
for line in string.gmatch(clsBody, '{"t":"e","ts":[%d%.]+,"n":"impact"[^\n]*') do clsEv[#clsEv + 1] = line end
checkEq(#clsEv, 2, "two impact rising edges")
local function ev(i, key) return string.match(clsEv[i] or "", '"' .. key .. '":"?([%-%w%.]+)') end
checkEq(ev(1, "cls"), "hit", "(cls) a real hit is cls hit")
checkEq(tonumber(ev(1, "dv")), 20, "|speed| drop stays as before")
checkEq(tonumber(ev(1, "dvs")), 60, "(dvs) signed drop 40 − (−20) = 60")
checkEq(ev(2, "cls"), "frozen", "(frozen) exact zeros are cls frozen")
checkEq(tonumber(ev(2, "dvs")), 70, "(dvs) frozen drop 70")
MDADUpload = nil

--------------------------------------------------------------------------------
scenario("sample records plan mode, route/block anchors and control-state flags")
resetFs()
loadProd()
nowMs = 9100000
MDADDiagnostics.start(0, nil, profile)
MDADDiagnostics.sample(0, 9100000, 100, 200, 0.25, 12, 15, 40, 1.5, 0.2, 0.3, 1200,
    "offroad", 2, true, nil, false,
    "offroad-suppress", 123.5, 140.25, 0.8, 1.3, -0.75, 3724, 8388, 17,
    false, true, true, false, true)
MDADDiagnostics.sample(0, 9100500, 101, 201, 0.25, 12, 15, 39, 1.4, 0.1, 0.3, 1200,
    "follow", 2, true, nil, false,
    nil, 124, nil, nil, nil, nil, nil, nil, 18,
    false, false, false, false, false)
nowMs = 9101000
MDADDiagnostics.stop(0, "end")
local exBody = files[sessionPath(1)] or ""
check(string.find(exBody, '"pm":"offroad-suppress"', 1, true) ~= nil, "plan mode recorded")
check(string.find(exBody, '"pm":null', 1, true) ~= nil, "absent plan mode is explicit null")
check(string.find(exBody, '"rs":123.5', 1, true) ~= nil, "route arc length recorded")
check(string.find(exBody, '"bs":140.25', 1, true) ~= nil, "block anchor recorded")
check(string.find(exBody, '"dm":0.8', 1, true) ~= nil, "dodge margin recorded")
check(string.find(exBody, '"dn":1.3', 1, true) ~= nil, "dodge sweep clearance recorded")
check(string.find(exBody, '"rb":-0.75', 1, true) ~= nil, "road-centring bias recorded")
check(string.find(exBody, '"bhx":3724,"bhy":8388', 1, true) ~= nil,
    "sweep hit world point recorded as a pair")
check(string.find(exBody, '"fi":17', 1, true) ~= nil, "follower cursor recorded")
checkEq(countNeedle(exBody, '"bs":'), 1, "an absent block anchor omits the field, not writes 0")
checkEq(countNeedle(exBody, '"dm":'), 1, "an absent margin omits the field")
checkEq(countNeedle(exBody, '"bhx":'), 1, "an absent sweep hit omits the pair")
check(string.find(exBody, '"cr":true', 1, true) ~= nil,
    "the effective 10Hz decision is recorded, not the caller flag")
check(string.find(exBody, '"cr":false', 1, true) ~= nil, "a normal frame records cr false")
check(string.find(exBody, '"bl":false', 1, true) ~= nil, "blocked is written even when false")
check(string.find(exBody, '"dg":true', 1, true) ~= nil, "dodging flag written")
check(string.find(exBody, '"or":true', 1, true) ~= nil, "offroad flag written")
check(string.find(exBody, '"cn":false', 1, true) ~= nil, "corner-latch flag written")
check(string.find(exBody, '"cp":true', 1, true) ~= nil, "coupled-rotation flag written")
check(string.find(exBody, '"cp":false', 1, true) ~= nil,
    "a lateral-push frame records coupled false")

--------------------------------------------------------------------------------
scenario("sample records physical state; missing values omit, bools explicit")
resetFs()
loadProd()
nowMs = 9200000
MDADDiagnostics.start(0, nil, profile)
MDADDiagnostics.sample(0, 9200000, 100, 200, 0.25, 12, 15, 40, 1.5, 0.2, 0.3, 1200,
    "follow", 2, true, nil, false,
    "clear", 10, nil, nil, nil, nil, nil, nil, 1,
    false, false, false, false, false, {
        physicalOffroad = true,
        isBraking = false,
        minWheelSkid = 0.4,
        vLong = 3.2,
        vLat = -0.1,
        engineSpeed = 2200,
        transmissionNumber = 3,
        regulatorSpeed = 15,
        expectedLane = 1.0,
        latDev = 0.5,
        roadState = "band",
        roadLo = -3,
        roadHi = 3,
        unloadedS = 40,
        activeCapReason = "gear",
        capGear = 50,
        capPerception = 85,
        navVersion = 4,
        currentSurfaceId = 1,
        currentSurface = "paved",
        currentSegWidth = 6,
        controlState = "TRACK",
        adaptive = true,
        raining = false,
        returnActive = false,
        returnUnsafe = false,
        returnHold = false,
        returnCapacityFault = false,
        followHold = true,
        surfaceMismatch = false,
        tractionKey = 1,
        runtimeMass = 1200,
        priorAccel = 2.5, priorBrake = 6, priorLat = 3.5, priorCoast = 0.6,
        coastConfidence = 0.2, coastLower = 0.4,
        safeAccel = 2.2, safeBrake = 5.5, safeLat = 3.1,
        accelConfidence = 0.5, accelLower = 1.9,
        brakeConfidence = 0.25, brakeLower = 4.0,
        yawConfidence = 0.1, yawLower = 2.5,
        steeringKappa = 0.12,
        assistForce = 1234,
        capReturn = 15,
        fullGate = true, gateReason = "clear",
        cmdV = 11.1, cmdA = 0.4, jerkBypass = "visibility",
        curveValid = true, curveKappa = 0.02, curveHardActive = true,
        curveCap = 47, visibilityCap = 52,
        curveVerifiedUntilS = 88, filletN = 2, filletFallbackN = 1,
        dodgeKappa = 0.03, dodgeClearance = 1.2,
        dodgeCurveCap = 38, dodgeClearanceCap = 42,
        dodgeVisibilityCap = 50,
        dodgeSpaceCap = 35, dodgeDesignSpeed = 22,
        dodgeBaseCap = 36, dodgeCapPending = false,
        dodgeSpeedCap = 34, dodgeClass = 1,
        verifyLineReason = "band", proofKappa = 0.04, proofCurveCap = 31,
        laneCurveEnvelope = 26, envelopeBuildLat = 1.2, envelopeBuildCoast = 0.35,
        dodgeBuildReason = "capacity", dodgeBlockReason = "dodge-cap",
        dodgeCommittedLength = 18, stateError = "full-target", invalid = true,
        replanMs = 37, replanSweeps = 9, replanHn = 581,
        loopK = 2.5, loopTicks = 2, loopRatio = 1.02, loopOpu = 3, loopWake = 4, -- 1130b／1201b 主迴圈後備（只在後備中有值）
        towLon = -8.5, towLat = 0.25, towKmh = 41.5, towHd = 0.12, -- 1008 拖車樣本
    }, 7, 9, 3, "verify", 2, -1.5, 2.75, "clear", 450, 120,
    0.25, 1.5, true, 123, 456)
MDADDiagnostics.sample(0, 9200500, 101, 201, 0.25, 12, 15, 39, 1.4, 0.1, 0.3, 1200,
    "follow", 2, true, nil, false,
    "clear", 11, nil, nil, nil, nil, nil, nil, 2,
    false, false, false, false, false, {
        physicalOffroad = false,
        expectedLane = 1.0,
        activeCapReason = "sensor",
        capSensor = 15,
    })
MDADDiagnostics.event(0, "target", {
    phase = "change", oldX = 1, oldY = 2, x = 3, y = 4,
    why = "user", tg = 7, navVersion = 4, currentSurface = "paved",
    currentSegWidth = 6, cost = 123.5, avoidPenalty = 0,
})
-- route cutover 原始路線快照＋ready 的 fillet 結果（2026-09-02 玩家 telemetry 定罪缺口）
local srcRoute = {
    pts = { 7426.5, 8275, 7277, 8275, 7277, 8372 },
    segWidth = { 6, 8 }, segSurface = { "paved", "unknown" }, patchState = "applied",
}
MDADDiagnostics.event(0, "route", MDADDiagnostics.routeSource(srcRoute, {
    phase = "cutover", why = "initial", tg = 7, rg = 9, len = 246.5, pts = 3,
}))
MDADDiagnostics.event(0, "route", {
    phase = "ready", why = "initial", tg = 7, rg = 9, len = 240, pts = 40,
    filletN = 1, filletFallbackN = 0, filletBandValid = true,
})
MDADDiagnostics.event(0, "route", {
    phase = "ready", why = "target", tg = 8, rg = 10, len = 7400, pts = 62,
    filletN = 0, filletFallbackN = 60, filletBandValid = true, filletReason = "capacity",
})
local noPts = MDADDiagnostics.routeSource({ len = 5, patchState = "raw" }, { phase = "cutover" })
local bigRoute = { pts = {}, segWidth = {}, segSurface = {} }
for i = 1, 600 do
    bigRoute.pts[i * 2 - 1], bigRoute.pts[i * 2] = i, 0
    if i < 600 then bigRoute.segWidth[i], bigRoute.segSurface[i] = 8, "paved" end
end
local bigPayload = MDADDiagnostics.routeSource(bigRoute, {})
-- 1023a rcu：主 MOD route.segCustom 是表＝數 1..n-1 中 true 的段數（截斷前的整條線；n 以後與非 true 不算）；
-- 空表＝0（新主 MOD、這條線沒走自訂道路）；沒這欄（舊主 MOD）＝不寫。
do
    local cu = MDADDiagnostics.routeSource({ pts = { 0, 0, 10, 0, 20, 0, 30, 0 },
        segCustom = { [1] = true, [2] = false, [3] = true, [4] = true } }, { phase = "cutover", why = "custom" })
    checkEq(cu.rcu, 2, "(1023a) rcu counts true custom segments within 1..n-1")
    MDADDiagnostics.event(0, "route", cu)
    checkEq(MDADDiagnostics.routeSource({ pts = { 0, 0, 10, 0 }, segCustom = {} }, {}).rcu, 0,
        "(1023a) segCustom present but empty writes rcu=0")
    checkEq(bigPayload.rcu, nil, "(1023a) route without segCustom (old main MOD) adds no rcu")
    bigRoute.segCustom = { [1] = true, [550] = true, [599] = true, [600] = true }
    local bigC = MDADDiagnostics.routeSource(bigRoute, {})
    checkEq(bigC.rcu, 3, "(1023a) rcu counts the whole route, not the truncated snapshot")
    bigRoute.segCustom = nil
    -- 1026g T14 srcC：逐段自訂道路旗標，與 srcW 同長、同樣截斷；true 才是 1；沒 segCustom（舊主 MOD）＝不寫。
    -- 違規證明：srcC 不截斷（用 rcu 的 n-1）＝(srcC-trunc) 紅；EK 少 srcC＝(srcC-ek) 紅。
    checkEq(cu.srcC, "1;0;1", "(1026g) srcC flags each segment, only true counts as 1")
    checkEq(MDADDiagnostics.routeSource({ pts = { 0, 0, 10, 0 }, segCustom = {} }, {}).srcC, "0",
        "(1026g) segCustom present but empty writes all-zero srcC")
    checkEq(bigPayload.srcC, nil, "(1026g) route without segCustom adds no srcC")
    checkEq(select(2, string.gsub(bigC.srcC or "", ";", "")), 510, "(srcC-trunc) srcC truncates with srcW (511 segments)")
    checkEq(string.sub(bigC.srcC or "", 1, 2), "1;", "(1026g) srcC first segment flagged")
end
MDADDiagnostics.event(0, "unstick", {
    phase = "success", eid = 3, attempt = 2, x = 10, y = 20,
    s = 30, d = 3.1, duration = 850, speed = -0.5, rear = "clear",
})
MDADDiagnostics.event(0, "blocked", { why = "plan", hn = 581, wms = 41, sweeps = 12,
    sp0 = "fencing_01_37", sc0 = "thin", sd0 = 0.4 })
MDADDiagnostics.event(0, "tickdrive", { phase = "on", miss = 6, ms = 200, opuW = true })
nowMs = 9201000
MDADDiagnostics.stop(0, "end")
local physBody = files[sessionPath(1)] or ""
check(string.find(physBody, '"po":true', 1, true) ~= nil, "physicalOffroad true")
check(string.find(physBody, '"po":false', 1, true) ~= nil, "physicalOffroad false written")
check(string.find(physBody, '"ib":false', 1, true) ~= nil, "isBraking explicit false")
check(string.find(physBody, '"sk":0.4', 1, true) ~= nil, "minWheelSkid recorded")
check(string.find(physBody, '"vl":3.2', 1, true) ~= nil, "vLong recorded")
check(string.find(physBody, '"vt":-0.1', 1, true) ~= nil, "vLat recorded")
check(string.find(physBody, '"es":2200', 1, true) ~= nil, "engineSpeed recorded")
check(string.find(physBody, '"tn":3', 1, true) ~= nil, "transmissionNumber recorded")
check(string.find(physBody, '"rgs":15', 1, true) ~= nil, "regulatorSpeed recorded")
check(string.find(physBody, '"el":1', 1, true) ~= nil, "expectedLane recorded")
check(string.find(physBody, '"ld":0.5', 1, true) ~= nil, "latDev recorded")
check(string.find(physBody, '"rst":"band"', 1, true) ~= nil, "roadState recorded")
check(string.find(physBody, '"rlo":-3', 1, true) ~= nil, "roadLo recorded")
check(string.find(physBody, '"rhi":3', 1, true) ~= nil, "roadHi recorded")
check(string.find(physBody, '"us":40', 1, true) ~= nil, "unloadedS recorded")
check(string.find(physBody, '"acr":"gear"', 1, true) ~= nil, "activeCapReason recorded")
check(string.find(physBody, '"cg":50', 1, true) ~= nil, "capGear recorded")
checkEq(countNeedle(physBody, '"sk":'), 1, "absent skid omits the field, not 0")
checkEq(countNeedle(physBody, '"vl":'), 1, "absent vLong omits the field")
checkEq(countNeedle(physBody, '"ib":'), 1, "absent isBraking omits rather than false")
check(string.find(physBody, '"acr":"sensor"', 1, true) ~= nil, "second sample reason")
check(string.find(physBody, '"csen":15', 1, true) ~= nil, "capSensor recorded")
check(string.find(physBody, '"nv":4', 1, true) ~= nil, "nav version recorded")
check(string.find(physBody, '"surf":"paved"', 1, true) ~= nil, "declared surface recorded")
check(string.find(physBody, '"sw":6', 1, true) ~= nil, "segment width recorded")
check(string.find(physBody, '"tlo":-8.5,"tla":0.25,"tkm":41.5,"thd":0.12', 1, true) ~= nil,
    "1008 tow sample: trailer relative position, km/h, hitch distance")
checkEq(countNeedle(physBody, '"tlo":'), 1, "absent tow sample omits the fields")
check(string.find(physBody, '"ctl":"TRACK"', 1, true) ~= nil, "derived control state recorded")
check(string.find(physBody, '"ad":true', 1, true) ~= nil, "adaptive gate recorded")
check(string.find(physBody, '"rn":false', 1, true) ~= nil, "dry snapshot explicit")
check(string.find(physBody, '"ra":false', 1, true) ~= nil, "RETURN false explicit")
check(string.find(physBody, '"tk":1', 1, true) ~= nil, "traction key recorded")
check(string.find(physBody, '"rh":false', 1, true) ~= nil, "RETURN HOLD false explicit")
check(string.find(physBody, '"rcf":false', 1, true) ~= nil, "RETURN capacity fault false explicit")
check(string.find(physBody, '"fh":true', 1, true) ~= nil, "1013b follow/traffic hold recorded")
check(string.find(physBody, '"rm":1200', 1, true) ~= nil, "runtime mass recorded")
check(string.find(physBody, '"pa":2.5', 1, true) ~= nil, "drive prior recorded")
check(string.find(physBody, '"pco":0.6', 1, true) ~= nil, "coast prior recorded")
check(string.find(physBody, '"ccf":0.2', 1, true) ~= nil, "coast confidence recorded")
check(string.find(physBody, '"sb":5.5', 1, true) ~= nil, "safe brake recorded")
check(string.find(physBody, '"acf":0.5', 1, true) ~= nil, "accel confidence recorded")
check(string.find(physBody, '"bal":4', 1, true) ~= nil, "brake lower bound recorded")
check(string.find(physBody, '"kap":0.12', 1, true) ~= nil, "steering kappa recorded")
check(string.find(physBody, '"af":1234', 1, true) ~= nil,
    "longitudinal assist force recorded")
check(string.find(physBody, '"crt":15', 1, true) ~= nil, "RETURN cap recorded")
check(string.find(physBody, '"rpm":37', 1, true) ~= nil and string.find(physBody, '"rpw":9', 1, true) ~= nil
    and string.find(physBody, '"rph":581', 1, true) ~= nil, "replan wall-clock sample fields recorded")
checkEq(countNeedle(physBody, '"rpm":'), 1, "absent replan wall-clock omits the field")
-- 1130b 主迴圈後備（Driver Drive.watchdog）：五個樣本欄位有值才寫；tickdrive 事件的 miss／opuW 過 EK。
-- 違規證明：encodePhys 拿掉任一 addNum＝對應那條紅；EK 拿掉 miss＝事件那條紅。
check(string.find(physBody, '"lk":2.5', 1, true) ~= nil and string.find(physBody, '"ltk":2', 1, true) ~= nil
    and string.find(physBody, '"lgr":1.02', 1, true) ~= nil and string.find(physBody, '"lon":3', 1, true) ~= nil
    and string.find(physBody, '"lwk":4', 1, true) ~= nil,
    "loop fallback sample fields recorded")
checkEq(countNeedle(physBody, '"lk":'), 1, "normal path (no loopK) omits the loop fields")
check(string.find(physBody, '"miss":6', 1, true) ~= nil and string.find(physBody, '"opuW":true', 1, true) ~= nil,
    "tickdrive event carries miss and opuW (EK)")
check(string.find(physBody, '"wms":41', 1, true) ~= nil and string.find(physBody, '"sweeps":12', 1, true) ~= nil,
    "blocked event carries replan wall ms and sweep count (EK)")
-- 1012 blocked 主擋物（Driver Drive.blockSprite）：sp0 sc0 sd0 過 EK。違規證明：EK 拿掉 sp0＝紅。
check(string.find(physBody, '"sp0":"fencing_01_37","sc0":"thin","sd0":0.4', 1, true) ~= nil,
    "blocked event carries the primary blocker sprite sp0/sc0/sd0 (EK)")
check(string.find(physBody, '"fullGate":true', 1, true) ~= nil, "full-speed gate recorded")
check(string.find(physBody, '"gateReason":"clear"', 1, true) ~= nil, "gate reason recorded")
check(string.find(physBody, '"cmdV":11.1', 1, true) ~= nil, "jerk command speed recorded")
check(string.find(physBody, '"cmdA":0.4', 1, true) ~= nil, "jerk command acceleration recorded")
check(string.find(physBody, '"jerkBypass":"visibility"', 1, true) ~= nil, "named jerk bypass recorded")
check(string.find(physBody, '"curveKappa":0.02', 1, true) ~= nil, "curve kappa recorded")
check(string.find(physBody, '"curveValid":true', 1, true) ~= nil,
    "fresh curve-state validity recorded")
check(string.find(physBody, '"curveHardActive":true', 1, true) ~= nil,
    "current-segment curve hard flag recorded")
check(string.find(physBody, '"visibilityCap":52', 1, true) ~= nil, "visibility cap recorded")
check(string.find(physBody, '"filletN":2', 1, true) ~= nil, "fillet count recorded")
check(string.find(physBody, '"dodgeCurveCap":38', 1, true) ~= nil, "dodge curve cap recorded")
check(string.find(physBody, '"dodgeClearanceCap":42', 1, true) ~= nil,
    "dodge clearance cap recorded")
check(string.find(physBody, '"dodgeVisibilityCap":50', 1, true) ~= nil,
    "dodge visibility cap recorded")
check(string.find(physBody, '"laneCurveEnvelope":26', 1, true) ~= nil,
    "actual-lane future curve envelope（brake 反推）recorded")
check(string.find(physBody, '"envelopeBuildCoast":0.35', 1, true) ~= nil,
    "lane envelope snapshot decel（欄名 envelopeBuildCoast 沿用）recorded")
check(string.find(physBody, '"dodgeSpaceCap":35', 1, true) ~= nil, "dodge space cap recorded")
check(string.find(physBody, '"dodgeDesignSpeed":22', 1, true) ~= nil,
    "dodge intended design speed recorded")
check(string.find(physBody, '"dodgeBaseCap":36', 1, true) ~= nil,
    "dodge base cap（telemetry 鏡像）recorded")
check(string.find(physBody, '"dodgeCapPending":false', 1, true) ~= nil,
    "transient dodge cap pending state recorded")
check(string.find(physBody, '"dodgeSpeedCap":34', 1, true) ~= nil, "dodge final cap recorded")
check(string.find(physBody, '"verifyLineReason":"band"', 1, true) ~= nil,
    "proof-line reason recorded")
check(string.find(physBody, '"stateError":"full-target"', 1, true) ~= nil,
    "control invariant stateError recorded")
check(string.find(physBody, '"invalid":true', 1, true) ~= nil,
    "invalid control invariant is explicit, never omitted")
check(string.find(physBody, '"navVersion":4', 1, true) ~= nil,
    "route event additive nav version")
check(string.find(physBody, '"currentSurface":"paved"', 1, true) ~= nil,
    "route event additive surface")
check(string.find(physBody, '"avoidPenalty":0', 1, true) ~= nil,
    "route event additive numeric avoidPenalty zero")
check(string.find(physBody,
    '"src":"7426.5,8275;7277,8275;7277,8372","srcW":"6;8","srcS":"paved;unknown"',
    1, true) ~= nil, "route cutover carries raw points, widths and surfaces")
check(string.find(physBody, '"filletN":1,"filletFallbackN":0,"filletBandValid":true}',
    1, true) ~= nil, "route ready carries fillet result; absent reason omitted")
check(string.find(physBody,
    '"filletN":0,"filletFallbackN":60,"filletBandValid":true,"filletReason":"capacity"',
    1, true) ~= nil, "route ready names capacity fallback")
checkEq(noPts.src, nil, "route without points adds no src field")
checkEq(noPts.phase, "cutover", "routeSource returns the same payload table")
-- 1018a rpt：主 MOD route.patchState（v4 起）；舊 API 沒這欄（bigRoute）＝不寫、不出錯
check(string.find(physBody, '"srcS":"paved;unknown","rpt":"applied"}', 1, true) ~= nil,
    "(1018a) route cutover carries main MOD patchState applied")
checkEq(noPts.rpt, "raw", "(1018a) patchState raw recorded even without points")
checkEq(bigPayload.rpt, nil, "(1018a) route without patchState (nav API < v4) adds no rpt")
check(string.find(physBody, '"why":"custom"[^\n]*"rcu":2,"srcC":"1;0;1"}') ~= nil,
    "(1023a)(srcC-ek) route event keeps rcu and srcC through the EK whitelist")
checkEq(select(2, string.gsub(bigPayload.src, ";", "")), 511,
    "oversize route snapshot truncates to 512 points")
checkEq(select(2, string.gsub(bigPayload.srcW, ";", "")), 510,
    "oversize route widths truncate with the points")
check(string.find(physBody, '"tg":7', 1, true) ~= nil, "target generation recorded")
check(string.find(physBody, '"rg":9', 1, true) ~= nil, "route generation recorded")
check(string.find(physBody, '"eid":3', 1, true) ~= nil, "episode id recorded")
check(string.find(physBody, '"ps":"verify"', 1, true) ~= nil, "progress state recorded")
check(string.find(physBody, '"ua":2', 1, true) ~= nil, "attempt recorded")
check(string.find(physBody, '"ban":-1.5', 1, true) ~= nil, "episode ban lane recorded")
check(string.find(physBody, '"ud":2.75', 1, true) ~= nil, "unstick distance recorded")
check(string.find(physBody, '"rear":"clear"', 1, true) ~= nil, "rear status recorded")
check(string.find(physBody, '"rf":450', 1, true) ~= nil, "reverse force recorded")
check(string.find(physBody, '"rms":120', 1, true) ~= nil, "remaining recovery time recorded")
check(string.find(physBody, '"ac":0.25', 1, true) ~= nil, "actual clearance recorded")
check(string.find(physBody, '"pc":1.5', 1, true) ~= nil, "planned clearance recorded")
check(string.find(physBody, '"fb":true', 1, true) ~= nil, "footprint block explicit")
check(string.find(physBody, '"fhx":123', 1, true) ~= nil
    and string.find(physBody, '"fhy":456', 1, true) ~= nil, "footprint hit XY recorded")
check(string.find(physBody,
    '"n":"target","phase":"change","oldX":1,"oldY":2,"x":3,"y":4,"why":"user","tg":7',
    1, true) ~= nil, "named event fields use fixed order")
check(string.find(physBody,
    '"n":"unstick","phase":"success","x":10,"y":20,"eid":3,"attempt":2,"s":30,"d":3.1,"duration":850,"speed":-0.5,"rear":"clear"',
    1, true) ~= nil, "settle completion event records final speed in fixed order")

--------------------------------------------------------------------------------
scenario("header carries game version and activated mods; absent APIs omit the fields")
-- 2026-09-02 玩家 log 復盤：車型 script 名推不出是哪個 MOD／哪一版，主 MOD 與
-- 依賴庫版本只有 console.txt 才有——header 帶 game／mods 一次。
resetFs()
loadProd()
nowMs = 9300000
MDADDiagnostics.start(0, nil, profile)
MDADDiagnostics.stop(0, "end")
local bareHeader = files[sessionPath(1)] or ""
checkEq(countNeedle(bareHeader, '"game":'), 0, "no getCore stub: game field omitted")
checkEq(countNeedle(bareHeader, '"mode":'), 0, "no isClient stub: mode field omitted")
checkEq(countNeedle(bareHeader, '"mods":'), 0, "no getActivatedMods stub: mods field omitted")
checkEq(countNeedle(bareHeader, '"opts":'), 0, "no option/sandbox getters: opts field omitted")
check(string.find(bareHeader, '"build":"m57-test","rev":', 1, true) ~= nil,
    "build/rev keep their schema v1 position")

local function javaList(items)
    return {
        size = function() return #items end,
        get = function(_, i) return items[i + 1] end,
    }
end
-- getVersion（Core.java:2871）＝"42.20.4 <git rev>"，修訂號在裡面；getVersionNumber 只有 "42.20"
function getCore() return { getVersion = function() return "42.20.4 a1b2c3d" end } end
function isClient() return true end
function getActivatedMods() return javaList({ "MinidoracatUIFor42", "89volvo200", "MinidoracatAutoDriveFor42" }) end
local modVersions = { MinidoracatUIFor42 = "42.20.4-1.3.0", MinidoracatAutoDriveFor42 = "42.20.4-0.2.1" }
function getModInfoByID(id)
    local v = modVersions[id]
    if v == nil then return nil end
    return { getModVersion = function() return v end }
end
resetFs()
nowMs = 9301000
MDADDiagnostics.start(0, nil, profile)
MDADDiagnostics.stop(0, "end")
local envHeader = files[sessionPath(1)] or ""
check(string.find(envHeader, '"game":"42.20.4 a1b2c3d"', 1, true) ~= nil, "full game version (with revision) recorded")
check(string.find(envHeader, '"mode":"mp"', 1, true) ~= nil, "isClient()=true records mode mp")
check(string.find(envHeader,
    '"mods":"MinidoracatUIFor42@42.20.4-1.3.0;89volvo200@;MinidoracatAutoDriveFor42@42.20.4-0.2.1"',
    1, true) ~= nil, "activated mods recorded in load order; unknown mod info keeps empty version")
check(string.find(envHeader, '"rev":', 1, true) < string.find(envHeader, '"game":', 1, true)
    and string.find(envHeader, '"mods":', 1, true) < string.find(envHeader, '"profile":', 1, true),
    "env stamp sits between rev and profile")
-- opts（0904i）：自動改道／語音／沙盒三值；任一 getter 拋錯只省略該項，其餘照記。
-- 0906a 加 resume（手動介入後恢復 ms；0＝介入即關閉），排在 voice 之後、沙盒之前。
-- 1006 加 zslow／cslow（殭屍／屍體減速：政策×偏好合成，Drive.hudState 第 4／5 值），排在 driver 段。
-- 1006 加 side（側向脫困選項，預設關），排在 detour 之後。1227q 加 readheal（沙盒 AllowReadAndHeal），排在最後。
-- 違規證明：不寫 zslow／cslow＝這條紅；不寫 side＝這條紅；不寫 readheal＝這條紅。
MDAD.HUD.autoDetour = function() return false end
MDAD.HUD.sideEscape = function() return true end
MDAD.HUD.voiceEnabled = function() error("voice boom") end
MDAD.HUD.manualResumeMs = function() return 0 end
MDAD.HUD.uturnMode = function() return "gentle" end
MDAD.Drive = { hudState = function(pn) if pn == 0 then return "follow", 2, 60, true, false end end }
MDAD.sandbox = function(name)
    return ({ ObstaclePolicy = 1, AutoDriveMaxSpeed = 70, RightLaneBias = 1.5, AllowReadAndHeal = false })[name]
end
resetFs()
nowMs = 9301500
MDADDiagnostics.start(0, nil, profile)
MDADDiagnostics.stop(0, "end")
local optsHeader = files[sessionPath(1)] or ""
check(string.find(optsHeader,
    '"opts":"detour=false;side=true;resume=0;uturn=gentle;zslow=true;cslow=false;policy=1;maxKmh=70;laneBias=1.5;readheal=false"', 1, true) ~= nil,
    "opts records detour/side/resume/uturn/zombie-corpse slowdown/sandbox values; throwing voice getter omits only itself")
MDAD.HUD.autoDetour, MDAD.HUD.sideEscape, MDAD.HUD.voiceEnabled, MDAD.HUD.manualResumeMs, MDAD.HUD.uturnMode, MDAD.sandbox =
    nil, nil, nil, nil, nil, nil
MDAD.Drive = nil
function getActivatedMods() error("boom") end
resetFs()
nowMs = 9302000
checkEq(MDADDiagnostics.start(0, nil, profile), true, "throwing mod API never blocks session start")
MDADDiagnostics.stop(0, "end")
local throwHeader = files[sessionPath(1)] or ""
check(string.find(throwHeader, '"game":"42.20.4 a1b2c3d"', 1, true) ~= nil, "game survives a throwing mods API")
function isClient() return false end
resetFs()
nowMs = 9302500
MDADDiagnostics.start(0, nil, profile)
MDADDiagnostics.stop(0, "end")
check(string.find(files[sessionPath(1)] or "", '"mode":"sp"', 1, true) ~= nil, "isClient()=false records mode sp")
checkEq(countNeedle(throwHeader, '"mods":'), 0, "throwing mods API omits the field")
getCore, getActivatedMods, getModInfoByID, isClient = nil, nil, nil, nil

--------------------------------------------------------------------------------
-- 1010：新樣本短碼（取樣間閂鎖 yrp／hbp、跟車 lead tlg／tlv、殭屍軟縫逐輪 zwh／zwt、鏈式停留夾過的常駐線 rsl）有值才寫。
-- 違規證明：encodePhys 拿掉任一行＝(codes) 紅；缺值寫 0／null＝(omit) 紅。
scenario("1010 sample short codes yrp/hbp/tlg/tlv/tlvd/zwh/zwt/rsl: written when present, omitted when absent")
do
    resetFs()
    loadProd()
    nowMs = 9400000
    MDADDiagnostics.start(0, nil, profile)
    local function s(t, phys)
        MDADDiagnostics.sample(0, t, 100, 200, 0, 30, 40, 400, 0, 0, 0, 0, "follow", 3, true, nil, false,
            nil, nil, nil, nil, nil, nil, nil, nil, nil, false, false, false, false, false, phys)
    end
    s(9400000, { yawPeak = 2.5, hardBrakeLatch = "blocked-approach", trfLeadGap = 12.5, trfLeadV = 3, trfLeadVd = 2.5,
        zombieWhy = "gap", zombieWant = 1.25, residentLane = 1.5, guardWhy = "new" })
    s(9400300, {})
    nowMs = 9401000
    MDADDiagnostics.stop(0, "end")
    local body = files[sessionPath(1)] or ""
    local first, second = nil, nil
    for line in string.gmatch(body, '{"t":"s"[^\n]*') do
        if not first then first = line else second = line end
    end
    first, second = first or "", second or ""
    for _, kv in ipairs({ '"yrp":2.5', '"hbp":"blocked-approach"', '"tlg":12.5', '"tlv":3', '"tlvd":2.5', '"zwh":"gap"',
            '"zwt":1.25', '"rsl":1.5', '"gw":"new"' }) do
        check(string.find(first, kv, 1, true) ~= nil, "(codes) sample writes " .. kv)
    end
    for _, k in ipairs({ "yrp", "hbp", "tlg", "tlv", "tlvd", "zwh", "zwt", "rsl", "gw" }) do
        checkEq(countNeedle(second, '"' .. k .. '":'), 0, "(omit) absent " .. k .. " is not written")
    end
end

--------------------------------------------------------------------------------
-- 1013a：速度損失拆帳與 MP 首見的樣本短碼（pw／pv／vac／vfi／na／sce／vfs）有值才寫；route ready 的越野接線拒接原因（apw／aph／apd）過 EK。
-- 違規證明：encodePhys 拿掉任一行＝(codes) 紅；vfs 不寫原樣陣列＝(vfs) 紅；EK 少 apw＝(ek) 紅。
scenario("1013a sample codes pw/pv/vac/vfi/na/sce/vfs and route ready apw/aph/apd")
do
    resetFs()
    loadProd()
    nowMs = 9450000
    MDADDiagnostics.start(0, nil, profile)
    local function s(t, phys)
        MDADDiagnostics.sample(0, t, 100, 200, 0, 30, 40, 400, 0, 0, 0, 0, "follow", 3, true, nil, false,
            nil, nil, nil, nil, nil, nil, nil, nil, nil, false, false, false, false, false, phys)
    end
    s(9450000, { profileWhy = "coast", profileKmh = 61.5, visAcct = "hold", visAdvMs = 1700, nextArc = 84.5,
        scanEndS = 152.3, firstSeen = "[[52.3,1],[71,0]]" })
    s(9450300, {})
    MDADDiagnostics.event(0, "route", { phase = "ready", apw = "side", aph = 1.57, apd = 6.5 })
    nowMs = 9451000
    MDADDiagnostics.stop(0, "end")
    local body = files[sessionPath(1)] or ""
    local first, second = nil, nil
    for line in string.gmatch(body, '{"t":"s"[^\n]*') do
        if not first then first = line else second = line end
    end
    first, second = first or "", second or ""
    for _, kv in ipairs({ '"pw":"coast"', '"pv":61.5', '"vac":"hold"', '"vfi":1700', '"na":84.5', '"sce":152.3' }) do
        check(string.find(first, kv, 1, true) ~= nil, "(codes) sample writes " .. kv)
    end
    check(string.find(first, '"vfs":[[52.3,1],[71,0]]', 1, true) ~= nil, "(vfs) first-seen array written verbatim")
    for _, k in ipairs({ "pw", "pv", "vac", "vfi", "na", "sce", "vfs" }) do
        checkEq(countNeedle(second, '"' .. k .. '":'), 0, "(omit) absent " .. k .. " is not written")
    end
    local ready = string.match(body, '{"t":"e"[^\n]*"n":"route"[^\n]*') or ""
    check(string.find(ready, '"apw":"side","aph":1.57,"apd":6.5', 1, true) ~= nil,
        "(ek) route ready keeps apw/aph/apd (" .. ready .. ")")
end

--------------------------------------------------------------------------------
-- 1014c：弧出口後車道 ramp 續追切線（MDADFollower.laneRampHold）的樣本短碼 lth，只在續追中寫 true。
-- 違規證明：encodePhys 拿掉 lth 那行＝(code) 紅。
scenario("1014c sample code lth: written while the post-exit lane ramp hold is on, omitted otherwise")
do
    resetFs()
    loadProd()
    nowMs = 9460000
    MDADDiagnostics.start(0, nil, profile)
    local function s(t, phys)
        MDADDiagnostics.sample(0, t, 100, 200, 0, 30, 40, 400, 0, 0, 0, 0, "follow", 3, true, nil, false,
            nil, nil, nil, nil, nil, nil, nil, nil, nil, false, false, false, false, false, phys)
    end
    s(9460000, { laneHold = true })
    s(9460300, {})
    nowMs = 9461000
    MDADDiagnostics.stop(0, "end")
    local body = files[sessionPath(1)] or ""
    local first, second = nil, nil
    for line in string.gmatch(body, '{"t":"s"[^\n]*') do
        if not first then first = line else second = line end
    end
    check(string.find(first or "", '"lth":true', 1, true) ~= nil, "(code) sample writes lth while the hold is on")
    checkEq(countNeedle(second or "", '"lth":'), 0, "(omit) no hold, no lth")
end

--------------------------------------------------------------------------------
-- 1017：油量 %（儀表 getRemainingFuelPercentage）樣本短碼 fu，有值才寫；油耗回報直接看每段扣多少。
-- 違規證明：encodePhys 拿掉 fu 那行＝(code) 紅。
scenario("1017 sample code fu: fuel percent written when present, omitted when absent")
do
    resetFs()
    loadProd()
    nowMs = 9470000
    MDADDiagnostics.start(0, nil, profile)
    local function s(t, phys)
        MDADDiagnostics.sample(0, t, 100, 200, 0, 30, 40, 400, 0, 0, 0, 0, "follow", 3, true, nil, false,
            nil, nil, nil, nil, nil, nil, nil, nil, nil, false, false, false, false, false, phys)
    end
    s(9470000, { fuelPercent = 63.46 })
    s(9470300, {})
    nowMs = 9471000
    MDADDiagnostics.stop(0, "end")
    local body = files[sessionPath(1)] or ""
    local first, second = nil, nil
    for line in string.gmatch(body, '{"t":"s"[^\n]*') do
        if not first then first = line else second = line end
    end
    check(string.find(first or "", '"fu":63.46', 1, true) ~= nil, "(code) sample writes fu")
    checkEq(countNeedle(second or "", '"fu":'), 0, "(omit) no fuel reading, no fu")
end

--------------------------------------------------------------------------------
-- 1010：impact 上升緣的事件另帶 awt（區域等待引擎煞車同幀）與車頭附近最近靜態硬物（MDADSensor.hardSpriteNear 在車頭點
-- ＝車心沿航向 halfL 處查一次）；nb 的動物多物種／kg、他車多 vehicle id／有人駕駛。只在上升緣查、讀不到只缺該欄。
-- 違規證明：事件不帶 awt＝(awt) 紅；awt=false 也寫＝(awt-omit) 紅；不在上升緣才查（每筆都查）＝(once) 紅；用車心不用車頭＝(nose) 紅；
-- 事件不帶 sprite＝(sprite) 紅；nb 動物不寫物種／kg＝(nb-a) 紅；車不寫 id／driven＝(nb-v) 紅；讀不到 id 時整欄消失＝(nb-null) 紅。
scenario("1010 impact event carries awt and the nearest hard sprite at the nose; nb identifies animals and vehicles")
do
    resetFs()
    loadProd()
    MDADUpload = nil
    assert(loadfile((string.gsub(PROD, "MDAD_Diagnostics%.lua$", "MDAD_Upload.lua"))))()
    local oldInst, oldCell, oldSensor = instanceof, getCell, MDADSensor
    local own = { getZ = function() return 0 end, getVehicleTowing = function() return nil end,
        getVehicleTowedBy = function() return nil end }
    player0.getVehicle = function() return own end
    local deer = { _kind = "animal", getX = function() return 104 end, getY = function() return 503 end,
        getAnimalType = function() return "deer" end, getData = function() return { getWeight = function() return 55.5 end } end }
    local other = { getX = function() return 110 end, getY = function() return 500 end,
        getCurrentSpeedKmHour = function() return 12 end, getId = function() return 7 end, getDriver = function() return {} end }
    local square = { getMovingObjects = function() return { size = function() return 1 end, get = function() return deer end } end,
        getStaticMovingObjects = function() return { size = function() return 0 end } end }
    local ground = { getMovingObjects = square.getStaticMovingObjects, getStaticMovingObjects = square.getStaticMovingObjects,
        getFloor = function() return { getSpriteName = function() return "gravel" end } end,
        getObjects = function() return { size = function() return 1 end, get = function()
            return { getSpriteName = function() return "slow_tile" end, getSprite = function() return {
                getProperties = function() return { has = function(_, k) return k == "CarSlowFactor" end,
                    get = function() return "10" end } end } end }
        end } end }
    local vehicles = { own, other }
    getCell = function()
        return {
            getGridSquare = function(_, x, y) if x == 104 and y == 503 then return square end
                if x == 104 and y == 500 then return ground end end,
            getVehicles = function()
                local i = 0
                return { iterator = function() return {
                    hasNext = function() return i < #vehicles end,
                    next = function() i = i + 1 return vehicles[i] end } end }
            end,
        }
    end
    instanceof = function(o, cls) return cls == "IsoZombie" and o._kind == "zombie" end
    local probes = {}
    MDADSensor = {
        -- issue #14：帶自己這台車，車廂裡走動的隊友才不會被記成撞擊時貼車的人
        softKindOf = function(mo, veh) return veh == own and mo._kind or nil end,
        hardSpriteNear = function(state, cell, wx, wy, z, r)
            probes[#probes + 1] = { wx = wx, wy = wy, r = r, state = state }
            return "fencing_01_37", "thin", 0.4249
        end,
    }
    nowMs = 9500000
    MDADDiagnostics.start(0, nil, profile)
    local function hit(t, px, spd, phys)
        MDADDiagnostics.sample(0, t, px, 500, 0, spd, 60, 400, 0, 0, 0, 0, "follow", 3, true, nil, false,
            nil, nil, nil, nil, nil, nil, nil, nil, nil, false, false, false, false, false, phys)
    end
    hit(9500000, 100, 60, {})
    hit(9500200, 103.3, 60, {})
    hit(9500400, 104, 20, { areaWait = true }) -- 上升緣：在等區域載入
    hit(9500600, 104.5, 5, { areaWait = true }) -- 同一段撞擊，不是上升緣
    hit(9500800, 104.8, 5, {})
    -- 第二次撞擊：動物讀不到物種／體重、他車讀不到 id，沒在等區域載入
    deer.getAnimalType, deer.getData = nil, nil
    other.getId = function() error("gone") end
    MDADSensor.hardSpriteNear = function(_, _, wx, wy, _, r)
        probes[#probes + 1] = { wx = wx, wy = wy, r = r }
        return nil
    end
    hit(9501000, 107, 41, {})
    hit(9501200, 109, 41, {})
    hit(9501400, 109.5, 5, { areaWait = false })
    nowMs = 9502000
    MDADDiagnostics.stop(0, "end")
    local body = files[sessionPath(1)] or ""
    local evs = {}
    for line in string.gmatch(body, '{"t":"e","ts":[%d%.]+,"n":"impact"[^\n]*') do evs[#evs + 1] = line end
    checkEq(#evs, 2, "two impact rising edges")
    local e1, e2 = evs[1] or "", evs[2] or ""
    check(e1:find('"floor":"gravel"', 1, true) and e1:find('"slowSprite":"slow_tile"', 1, true)
        and e1:find('"slowFactor":10', 1, true) and e1:find('"moved":0.7', 1, true),
        "(impact-ground) 地板、極慢格與位移獨立於車頭硬物")
    check(not e2:find('"slowSprite"', 1, true) and not e2:find('"floor"', 1, true), "(impact-ground) 未載入的格不沿用前次結果")
    check(string.find(e1, '"awt":true', 1, true) ~= nil, "(awt) impact during an area wait carries awt=true")
    checkEq(countNeedle(e2, '"awt"'), 0, "(awt-omit) awt is only written when true")
    checkEq(#probes, 2, "(once) the hard-sprite probe runs once per rising edge")
    local p1 = probes[1] or {}
    check(p1.wx and math.abs(p1.wx - (104 + 2.25)) < 1e-9 and math.abs(p1.wy - 500) < 1e-9 and p1.r == 3 and p1.state == nil,
        "(nose) probe at the nose (x + halfL along heading), radius 3, no sensor cache (got " .. tostring(p1.wx) .. ")")
    check(string.find(e1, '"sprite":"fencing_01_37","scost":"thin","hardD":0.4', 1, true) ~= nil,
        "(sprite) impact carries sprite/scost/hardD (" .. e1 .. ")")
    checkEq(countNeedle(e2, '"sprite"'), 0, "nothing found: sprite keys omitted")
    local nbs = {}
    for m in string.gmatch(body, '"nb":(%b{})') do nbs[#nbs + 1] = m end
    checkEq(#nbs, 2, "nb on both rising edges only")
    local nb1, nb2 = nbs[1] or "", nbs[2] or ""
    check(string.find(nb1, '"a":%[[^%]]*,"deer",55%.5%]') ~= nil, "(nb-a) animal carries species and kg (" .. nb1 .. ")")
    check(string.find(nb1, '"v":%[[^%]]*,12[%.0]*,7,1%]') ~= nil, "(nb-v) vehicle carries km/h, id and driven=1 (" .. nb1 .. ")")
    check(string.find(nb2, '"a":%[[%-%d%.]+,[%-%d%.]+,[%-%d%.]+%]') ~= nil, "unreadable species/kg: animal keeps 3 items (" .. nb2 .. ")")
    check(string.find(nb2, '"v":%[[^%]]*,12[%.0]*,null,1%]') ~= nil, "(nb-null) unreadable id writes null in place (" .. nb2 .. ")")
    instanceof, getCell, MDADSensor = oldInst, oldCell, oldSensor
    player0.getVehicle = nil
    MDADUpload = nil
end

--------------------------------------------------------------------------------
-- 1013f：撞擊上升緣的 nb 也收剛死的動物（正式服 226 次撞擊 65 次 nb={}：撞死的母雞當幀被 softKindOf 的 isDead 排掉）。
--   (dying)  死亡動畫中的 IsoAnimal（isDead、不在車上）：a＝[d,lon,lat,物種,kg,1]。
--   (corpse) 剛 becomeCorpse 的動物屍體（IsoDeadBody isAnimal、死亡 ≤ NB_DEAD_H 遊戲小時）：a 同上、c 照舊收。
--   (old)    死亡超過 NB_DEAD_H 的動物屍體不進 a（只在 c）。
--   (null)   剛死但物種／體重讀不到：第 4、5 項寫 null 佔位、第 6 項仍是 1。
--   (live)   活的動物格式不變（5 項、不帶死亡旗標）。
--   規劃語意不動：Sensor softKindOf 對死亡動物照樣回 nil（本情境用真函式）。
-- 違規證明：不收 isDead 的 IsoAnimal＝(dying) 紅；屍體不看死亡時間＝(old) 紅；不收動物屍體＝(corpse) 紅；死亡旗標不寫＝(dying) 紅；
--   讀不到時不補 null＝(null) 紅；活的也寫旗標＝(live) 紅。
scenario("1013f nb keeps freshly dead animals (dying IsoAnimal or fresh animal corpse) with a dead flag")
do
    resetFs()
    loadProd()
    MDADUpload = nil
    assert(loadfile((string.gsub(PROD, "MDAD_Diagnostics%.lua$", "MDAD_Upload.lua"))))()
    local sensorPath = string.gsub(PROD, "MDAD_Diagnostics%.lua$", "MDAD_Sensor.lua")
    local oldInst, oldCell, oldSensor, oldGT = instanceof, getCell, MDADSensor, getGameTime
    MDADSensor = nil
    local oldDyn = MDADDynamics
    if not MDADDynamics then
        assert(loadfile((string.gsub(PROD, "client/MDAD_Diagnostics%.lua$", "shared/MDAD_Dynamics.lua"))))()
    end
    assert(loadfile(sensorPath))()
    local own = { getZ = function() return 0 end, getVehicleTowing = function() return nil end,
        getVehicleTowedBy = function() return nil end }
    player0.getVehicle = function() return own end
    local function animal(x, y, typ, kg, dead)
        return { _cls = "IsoAnimal", _dead = dead, getX = function() return x end, getY = function() return y end,
            isDead = function(self) return self._dead end, getVehicle = function() return nil end,
            isHeld = function() return false end,
            getAnimalType = typ and function() return typ end or nil,
            getData = kg and function() return { getWeight = function() return kg end } end or nil }
    end
    local function body(x, y, typ, kg, deathH)
        return { _cls = "IsoDeadBody", getX = function() return x end, getY = function() return y end,
            isAnimal = function() return typ ~= nil end, getAnimalType = function() return typ end,
            getWeight = function() return kg end, getDeathTime = function() return deathH end }
    end
    local movs, smovs = {}, {}
    local square = {
        getMovingObjects = function() return { size = function() return #movs end, get = function(_, i) return movs[i + 1] end } end,
        getStaticMovingObjects = function() return { size = function() return #smovs end, get = function(_, i) return smovs[i + 1] end } end }
    getCell = function()
        return {
            getGridSquare = function(_, x, y) if x == 104 and y == 501 then return square end end,
            getVehicles = function() return { iterator = function() return { hasNext = function() return false end } end } end,
        }
    end
    instanceof = function(o, cls)
        if cls == "IsoPlayer" then return o._cls == "IsoAnimal" end -- IsoAnimal extends IsoPlayer
        return o._cls == cls
    end
    getGameTime = function() return { getWorldAgeHours = function() return 100 end } end
    local hen = animal(104.2, 501.3, "hen", 2.4, true)
    check(MDADSensor.softKindOf(hen) == nil, "planning semantics kept: softKindOf(dead animal) is nil")
    local nowT = 9600000
    MDADDiagnostics.start(0, nil, profile)
    local px = 100
    local function bump(step)
        -- 60 → 60 → 20 km/h：第三筆是撞擊上升緣，之後拉開間隔讓下一次重新武裝
        for _, spd in ipairs({ 60, 60, 20 }) do
            nowT, px = nowT + 200, px + 3
            MDADDiagnostics.sample(0, nowT, px, 500, 0, spd, 60, 400, 0, 0, 0, 0, "follow", 3, true, nil, false,
                nil, nil, nil, nil, nil, nil, nil, nil, nil, false, false, false, false, false, {})
        end
        nowT = nowT + 6000
        step()
    end
    -- 每次撞擊都在 (104,501) 那一格擺物件；車位 px 在 8m 方框內
    local cases = {}
    local function case(label, setup)
        cases[#cases + 1] = label
        movs, smovs = {}, {}
        setup()
        px = 100
        bump(function() end)
    end
    case("dying", function() movs = { hen } end)
    case("corpse", function() smovs = { body(104.5, 501.5, "chick", 0.3, 99.99) } end)
    case("old", function() smovs = { body(104.5, 501.5, "chick", 0.3, 99.5) } end)
    case("null", function() movs = { animal(104.2, 501.3, nil, nil, true) } end)
    case("live", function() movs = { animal(104.2, 501.3, "cow", 600, false) } end)
    nowMs = nowT + 1000
    MDADDiagnostics.stop(0, "end")
    local nbs = {}
    for m in string.gmatch(files[sessionPath(1)] or "", '"nb":(%b{})') do nbs[#nbs + 1] = m end
    checkEq(#nbs, #cases, "one nb per impact rising edge")
    local nb = {}
    for i, label in ipairs(cases) do nb[label] = nbs[i] or "" end
    check(string.find(nb.dying, '"a":%[[^%]]*,"hen",2%.4,1%]') ~= nil, "(dying) dying hen kept with species, kg, dead flag (" .. nb.dying .. ")")
    check(string.find(nb.corpse, '"a":%[[^%]]*,"chick",0%.3,1%]') ~= nil and string.find(nb.corpse, '"c":%[', 1) ~= nil,
        "(corpse) fresh animal corpse is a dead animal and still a corpse (" .. nb.corpse .. ")")
    check(string.find(nb.old, '"a":', 1, true) == nil and string.find(nb.old, '"c":%[', 1) ~= nil,
        "(old) corpse older than NB_DEAD_H is only a corpse (" .. nb.old .. ")")
    check(string.find(nb.null, '"a":%[[%-%d%.]+,[%-%d%.]+,[%-%d%.]+,null,null,1%]') ~= nil,
        "(null) unreadable species/kg keep null placeholders and the flag (" .. nb.null .. ")")
    check(string.find(nb.live, '"a":%[[^%]]*,"cow",600[%.0]*%]') ~= nil, "(live) live animal format unchanged (" .. nb.live .. ")")
    instanceof, getCell, MDADSensor, getGameTime, MDADDynamics = oldInst, oldCell, oldSensor, oldGT, oldDyn
    player0.getVehicle = nil
    MDADUpload = nil
end

--------------------------------------------------------------------------------
-- 1017 遙測：樣本 vcc／vhc／blr 與新格式 vfs 有值才寫、ac／pc 缺值不寫；impact 事件帶 m／tn／ib（false 也寫）／rhMs／tlg／tlv，
-- rh-attach 後 REHITCH_SETTLE_MS 內或 mode rehitch 的撞擊 cls＝rehitch；engine off／unstick settle／dodge／uturn over 新鍵過 EK。
-- 違規證明：encodePhys 拿掉 vcc＝(codes) 紅；impactClass 不看 rhMs＝(rh-attach) 紅；不看 mode＝(rh-mode) 紅；
-- emitEvent 不記 rhAt＝(rh-attach)(rhMs) 紅；ib 用 and/or 寫法（false 變 nil）＝(ib-false) 紅；EK 少 chg／bh／zc0／ecd／eq＝(ek) 紅。
-- 1020：engine off 加 ecd（引擎零件狀況）／eq（引擎品質）。
scenario("1017 sample codes vcc/vhc/blr/vfs, impact m/tn/ib/rhMs/tlg/tlv and cls rehitch, new event keys")
do
    resetFs()
    loadProd()
    MDADUpload = nil
    assert(loadfile((string.gsub(PROD, "MDAD_Diagnostics%.lua$", "MDAD_Upload.lua"))))()
    nowMs = 9480000
    MDADDiagnostics.start(0, nil, profile)
    local function s(t, px, spd, mode, phys, ac)
        MDADDiagnostics.sample(0, t, px, 200, 0, spd, 40, 400, 0, 0, 0, 0, mode or "follow", 3, true, nil, false,
            nil, nil, nil, nil, nil, nil, nil, nil, nil, false, false, false, false, false, phys,
            nil, nil, nil, nil, nil, nil, nil, nil, nil, nil, ac, ac)
    end
    s(9480000, 100, 30, nil, { visCruiseCap = 71.5, visHoldCap = 64.2, brakeReject = "unloaded",
        firstSeen = "[[40.3,1,38.2,-0.4,72.1],[66,0,null,null,null]]" }, 0.42)
    s(9480300, 101.6, 30, nil, {}, nil)
    -- (rh-attach) 引擎掛上（事件 ts＝nowMs）後 1.4 秒的拉攏
    nowMs = 9480300
    MDADDiagnostics.event(0, "tow", { phase = "rh-attach", vid = 7 })
    s(9481300, 102, 0, nil, { transmissionNumber = 1, isBraking = false })
    s(9481500, 103, 20, nil, { transmissionNumber = 1, isBraking = false })
    s(9481700, 103.5, 0, nil, { transmissionNumber = 1, isBraking = false }) -- 20→0／200ms
    -- 掛上 4.9 秒後（> REHITCH_SETTLE_MS）的同樣掉速＝真撞（hit），帶 lead
    s(9485000, 110, 40, nil, { transmissionNumber = 4, isBraking = false, trfLeadGap = 3.46, trfLeadV = 20.04 })
    s(9485200, 112, 10, nil, { transmissionNumber = 4, isBraking = false, trfLeadGap = 3.46, trfLeadV = 20.04 })
    -- (rh-mode) 掛回模式中
    s(9490000, 120, 25, "rehitch", {})
    s(9490200, 121, 5, "rehitch", {})
    MDADDiagnostics.event(0, "engine", { phase = "off", why = "battery", chg = 0, es = 2400, fu = 41.5 })
    MDADDiagnostics.event(0, "engine", { phase = "off", why = "engine", chg = 1, es = 4500, fu = 40, ecd = 38, eq = 61 })
    MDADDiagnostics.event(0, "unstick", { phase = "settle", bh = 4.25 })
    MDADDiagnostics.event(0, "dodge", { phase = "commit", zc0 = 18.5, chain = "clear-stay" })
    MDADDiagnostics.event(0, "dodge", { phase = "release", why = "next-group", offL = 1.5, dbl = 0, nxB = 66.2, nxC = "dodge" })
    MDADDiagnostics.event(0, "uturn", { phase = "over", ov = 0.2, why = "cutover" })
    nowMs = 9491000
    MDADDiagnostics.stop(0, "end")
    local body = files[sessionPath(1)] or ""
    local smp = {}
    for line in string.gmatch(body, '{"t":"s"[^\n]*') do smp[#smp + 1] = line end
    local first, second = smp[1] or "", smp[2] or ""
    for _, kv in ipairs({ '"vcc":71.5', '"vhc":64.2', '"blr":"unloaded"', '"ac":0.42', '"pc":0.42',
            '"vfs":[[40.3,1,38.2,-0.4,72.1],[66,0,null,null,null]]' }) do
        check(string.find(first, kv, 1, true) ~= nil, "(codes) sample writes " .. kv)
    end
    for _, k in ipairs({ "vcc", "vhc", "blr", "vfs", "ac", "pc" }) do
        checkEq(countNeedle(second, '"' .. k .. '":'), 0, "(omit) absent " .. k .. " is not written")
    end
    local evs = {}
    for line in string.gmatch(body, '{"t":"e","ts":[%d%.]+,"n":"impact"[^\n]*') do evs[#evs + 1] = line end
    checkEq(#evs, 3, "three impact rising edges")
    local function ev(i, key) return string.match(evs[i] or "", '"' .. key .. '":"?([%-%w%.]+)') end
    checkEq(ev(1, "cls"), "rehitch", "(rh-attach) 1 s after rh-attach the drop is cls rehitch")
    checkEq(tonumber(ev(1, "rhMs")), 1400, "(rhMs) impact carries ms since rh-attach")
    checkEq(ev(1, "m"), "follow", "impact carries the mode")
    checkEq(tonumber(ev(1, "tn")), 1, "impact carries the gear")
    checkEq(ev(1, "ib"), "false", "(ib-false) isBraking=false is written")
    checkEq(ev(2, "cls"), "hit", "(rh-late) 3.5 s after rh-attach it is a hit again")
    checkEq(tonumber(ev(2, "tlg")), 3.5, "impact carries the lead gap")
    checkEq(tonumber(ev(2, "tlv")), 20, "impact carries the lead speed")
    checkEq(ev(3, "cls"), "rehitch", "(rh-mode) a drop in mode rehitch is cls rehitch")
    checkEq(ev(3, "m"), "rehitch", "(rh-mode) mode written")
    for _, kv in ipairs({ '"why":"battery","chg":0,"es":2400,"fu":41.5', '"bh":4.25', '"zc0":18.5', '"chain":"clear-stay"',
            '"nxB":66.2', '"nxC":"dodge"', '"why":"cutover"', '"why":"engine","chg":1,"es":4500,"fu":40,"ecd":38,"eq":61' }) do
        check(string.find(body, kv, 1, true) ~= nil, "(ek) event key passes EK: " .. kv)
    end
    MDADUpload = nil
end

--------------------------------------------------------------------------------
-- 1026g 遙測（T9／T10／T12／T13／T14）：新事件鍵過 EK（engine off est／kso／erm、tow lost tj／tps、dodge commit dbs、
-- blocked guard gsl／gcs、route lost tx／ty、impact dms／tw（false 也寫））、樣本 sen.vehNearS 有值才寫，以及撞擊車損 damage：
-- 撞前 1 秒內的零件耐久量測、撞擊上升緣凍結、DMG_POST_MS 後再量，dmg＝掉量合計（含等待中的再撞）、dmx／dpt＝最大掉量與零件 id、
-- ms＝前後量測間隔、cls＝撞擊分類；撞擊時沒有有效的撞前量測（讀不到車）＝不記 damage（反面）。
-- 違規證明：EK 少任一新鍵＝(ek) 紅；tw 用 and/or 寫（false 變 nil）＝(tw-false) 紅；damageTick 上升緣不凍結（撞後才量撞前）＝(dmg) 紅；
-- 沒有撞前量測也照記＝(dmg-none) 紅。
scenario("1026g telemetry: new event keys, impact dms/tw, sen.vehNearS, damage after impact")
do
    resetFs()
    loadProd()
    MDADUpload = nil
    assert(loadfile((string.gsub(PROD, "MDAD_Diagnostics%.lua$", "MDAD_Upload.lua"))))()
    local conds, ids = { 100, 100, 80 }, { "Engine", "FrontBumper", "TireFrontLeft" }
    local car = {
        getZ = function() return 0 end, getVehicleTowing = function() return nil end,
        getVehicleTowedBy = function() return nil end,
        getPartCount = function() return #conds end,
        getPartByIndex = function(_, i)
            return { getCondition = function() return conds[i + 1] end, getId = function() return ids[i + 1] end }
        end,
    }
    local hasCar = true
    player0.getVehicle = function() return hasCar and car or nil end
    local function s(t, px, spd, phys, sensor)
        MDADDiagnostics.sample(0, t, px, 200, 0, spd, 40, 400, 0, 0, 0, 0, "follow", 3, true, sensor, false,
            nil, nil, nil, nil, nil, nil, nil, nil, nil, false, false, false, false, false, phys)
    end
    local t0 = 9600000
    nowMs = t0
    MDADDiagnostics.start(0, nil, profile)
    local ph = { startedMs = t0 - 5000, towing = false }
    s(t0, 100, 40, ph, { vehN = 1, vehNearS = 55.5, rampNearS = 109.5, slowX = 2, stamp = 1, ready = true })
    s(t0 + 300, 102, 40, ph, { slowX = 4, slowY = 5, stamp = 2, ready = true })
    conds[2] = 73 -- 撞擊（SP：物理幀直接扣車損，比上升緣那筆樣本早）
    s(t0 + 500, 103, 10, ph) -- 40→10／200ms＝撞擊上升緣
    conds[3] = 78 -- 等待中再掉一點（MP 同步晚到也算進同一筆）
    s(t0 + 1200, 104, 10, ph)
    s(t0 + 2100, 105, 10, ph) -- 上升緣後 1.6 秒＞DMG_POST_MS
    nowMs = t0 + 2200
    MDADDiagnostics.event(0, "engine", { phase = "off", why = "engine", est = "ShuttingDown", kso = 420, erm = 65000 })
    MDADDiagnostics.event(0, "tow", { phase = "lost", alive = true, tj = 0.912, tps = 3200 })
    MDADDiagnostics.event(0, "dodge", { phase = "commit", dbl = 0, dbs = "tow" })
    MDADDiagnostics.event(0, "blocked", { why = "guard", tier = "crawl-stretch", cap = 5, b = 60, rs = 40, gsl = 12.5, gcs = 9 })
    MDADDiagnostics.event(0, "route", { phase = "lost", why = "noroad", kind = "trip", x = 1, y = 2, tx = 10, ty = 20, d = 20.1 })
    nowMs = t0 + 3000
    MDADDiagnostics.event(0, "leg", { phase = "end", why = "road_end", kind = "road_end",
        x = 153, y = 0, tx = 156, ty = 40, d = 40.1, ex = 156, ey = 0 })
    MDADDiagnostics.stop(0, "arrive")
    local body = files[sessionPath(1)] or ""
    local leg = string.match(body, '"n":"leg"[^\n]*') or ""
    for _, kv in ipairs({ '"why":"road_end"', '"tx":156', '"ty":40', '"ex":156', '"ey":0' }) do
        checkEq(countNeedle(leg, kv), 1, "(leg) unique field in exported event: " .. kv)
    end
    check(string.find(body, '"r":"arrive"', 1, true) ~= nil, "(leg) road_end keeps the arrival footer")
    local imp = string.match(body, '{"t":"e","ts":[%d%.]+,"n":"impact"[^\n]*') or ""
    check(string.find(imp, '"dms":5500', 1, true) ~= nil, "(dms) impact carries ms since drive start")
    check(string.find(imp, '"tw":false', 1, true) ~= nil, "(tw-false) impact writes tw=false when not towing")
    local dmg = string.match(body, '{"t":"e","ts":[%d%.]+,"n":"damage"[^\n]*') or ""
    check(string.find(dmg, '"ms":2100', 1, true) ~= nil, "(dmg) damage window spans pre snapshot (t0) to post read (" .. dmg .. ")")
    check(string.find(dmg, '"dmg":29,"dmx":27,"dpt":"FrontBumper"', 1, true) ~= nil,
        "(dmg) damage sums both drops (27+2) and names the biggest part")
    check(string.find(dmg, '"cls":"hit"', 1, true) ~= nil, "(dmg) damage carries the impact class")
    checkEq(countNeedle(body, '"n":"damage"'), 1, "(dmg) one damage event per impact")
    local smp1 = string.match(body, '{"t":"s"[^\n]*') or ""
    check(string.find(smp1, '"vehNearS":55.5', 1, true) ~= nil, "(vehNearS) sensor block writes vehNearS when present")
    checkEq(countNeedle(body, '"vehNearS"'), 1, "(vehNearS) absent vehNearS is not written")
    check(string.find(smp1, '"rampNearS":109.5', 1, true) ~= nil, "(ramp) nearest ramp is recorded")
    check(countNeedle(body, '"slowX"') == 1 and string.find(body, '"slowX":4,"slowY":5', 1, true) ~= nil,
        "(slow) slow tile needs a complete coordinate pair")
    for _, kv in ipairs({ '"why":"engine","est":"ShuttingDown","kso":420,"erm":65000', '"alive":true,"tj":0.912,"tps":3200',
            '"dbl":0,"dbs":"tow"', '"gsl":12.5,"gcs":9', '"tier":"crawl-stretch"', '"why":"noroad"', '"tx":10,"ty":20' }) do
        check(string.find(body, kv, 1, true) ~= nil, "(ek) 1026g event key passes EK: " .. kv)
    end
    -- (dmg-none) 撞擊當下沒有有效的撞前量測（讀不到車）：不記 damage
    resetFs()
    nowMs = t0
    hasCar = false
    MDADDiagnostics.start(0, nil, profile)
    s(t0, 100, 40, ph)
    s(t0 + 200, 102, 10, ph)
    hasCar = true
    s(t0 + 2000, 103, 10, ph)
    nowMs = t0 + 2500
    MDADDiagnostics.stop(0, "end")
    body = files[sessionPath(1)] or ""
    checkEq(countNeedle(body, '"n":"impact"'), 1, "(dmg-none) the impact itself is recorded")
    checkEq(countNeedle(body, '"n":"damage"'), 0, "(dmg-none) no pre-impact snapshot: no damage event")
    player0.getVehicle = nil
    MDADUpload = nil
end

closeScenario()
print()
scenario("RC4: latest session, not the pointer or directory, decides the path")
do
    resetFs()
    local fs = dofile("scripts/storage_fixture.lua")("C:/Zomboid")
    local dir, name = "MinidoracatAutoDrive/Telemetry", "session-001.log"
    local p = dir .. "/" .. name
    local row = '{"v":1,"t":"h","slot":1,"ts":100,"drive":100,"part":1}\n'
    fs.old[p], fs.new[dir .. "/latest.txt"] = row, name .. "\n"
    loadProd()
    local D = MDADDiagnostics
    check(D.copyLatestPath(0) and clipText == fs.legacy .. p, "new pointer, old file")
    check(D.copyFolderPath(0) and clipText == fs.legacy .. dir, "folder follows latest physical record")
    fs.old[p] = nil
    check(not D.copyLatestPath(0) and halos[#halos] and halos[#halos].text == "UI_MinidoracatAutoDrive_TelemetryNoFile",
        "stale pointer with no session reports no file, not a clipboard error")
    fs.old[p] = row
    fs.new[p] = row:gsub("100", "200")
    check(D.copyLatestPath(0) and clipText == fs.private .. p, "same name: new body takes precedence")
    fs.new[p] = ""
    check(not D.copyLatestPath(0), "empty new session does not revive old body")
    fs.new[p] = "corrupt"
    check(not D.copyLatestPath(0), "bad new header cannot be copied as a valid session")
    fs.new[p] = nil
    local manifest = {}
    for i = 1, 64 do manifest[i] = i .. "\t0\t0\t0\n" end
    fs.old[MANIFEST_PATH] = table.concat(manifest)
    fs.new[sessionPath(2)] = "damaged"
    nowMs, enabled, days = 300, true, 7
    fs.interrupt = MANIFEST_PATH
    check(not D.start(0, nil, profile) and not fs.new[MANIFEST_PATH], "interrupted manifest cannot be written back")
    fs.interrupt = nil
    check(D.start(0, nil, profile) and D.copyLatestPath(0) and clipText == fs.private .. sessionPath(3),
        "stale empty manifest cannot erase old or damaged slots; live session uses new root")
    for _, path in ipairs({ INDEX_PATH, MANIFEST_PATH }) do
        fs.interrupt = path
        check(not D.start(1, nil, profile), "second player's metadata read interrupted: " .. path)
    end
    fs.interrupt = nil
    D.stop(0, "arrive")
    check(fs.new[INDEX_PATH]:find("session-001.log", 1, true) and fs.new[INDEX_PATH]:find("session-003.log", 1, true),
        "first player's stop after an interrupted second start retains history and active session")
    check(not fs.new[p] and fs.old[p] == row and fs.new[sessionPath(2)] == "damaged", "originals remain intact")
    fs.new[INDEX_PATH] = nil
    fs.old[p] = row:gsub('"drive":100,"part":1', '"drive":50,"part":2')
    nowMs = 400
    check(D.start(0, nil, profile) and fs.new[INDEX_PATH]:find("session-001.log\t50\t2\n", 1, true),
        "missing session index recovers continuation drive and part from the file itself")
    D.stop(0, "end")
    dofile((PROD:gsub("MDAD_Diagnostics.lua$", "MDAD_DiagExport.lua")))
    local export = MDADDiagExport
    check(export.start(0), "start export after index recovery")
    for i = 1, 20 do if export.busy() then export.pump() end end
    local body = fs.new["MinidoracatAutoDrive/Export/diag-export.txt"] or ""
    check(not export.busy() and body:find("== file session-001.log drive=50 part=2", 1, true)
        and body:find(fs.old[p], 1, true), "export includes continuation under its original drive")
    fs.close()
end
closeScenario()
-- 1215（agy Neon）：讀回私根缺檔會落到舊根，末列巧合（manifest 空槽 64\t0\t0\t0）不能當寫入成功。
scenario("1215: a vanished private write is not confirmed by a matching legacy tail")
do
    resetFs()
    local fs = dofile("scripts/storage_fixture.lua")("C:/Zomboid")
    local manifest = {}
    for i = 1, 64 do manifest[i] = i .. "\t0\t0\t0\n" end
    fs.old[MANIFEST_PATH] = table.concat(manifest)
    local writer = fs.writer
    function fs:writer(path, append)
        if path == MANIFEST_PATH then return { write = function() end, close = function() end } end
        return writer(self, path, append)
    end
    loadProd()
    nowMs, enabled, days = 300, true, 7
    check(not MDADDiagnostics.start(0, nil, profile) and not fs.new[MANIFEST_PATH],
        "vanished private manifest is a failed write even if the legacy tail matches")
    fs.close()
end
scenario("a private truncate with unknown existence cannot hand off an expired slot")
do
    resetFs()
    local fs = dofile("scripts/storage_fixture.lua")("C:/Zomboid")
    local expired = sessionPath(1)
    fs.old[expired] = '{"v":1,"t":"h","slot":1,"ts":100,"drive":100,"part":1}\n'
    local exists = fileExists
    function fileExists(path)
        if path == fs.private .. expired and fs.new[expired] == "" then error("unavailable") end
        return exists(path)
    end
    loadProd()
    nowMs, enabled, days = DAY_MS + 1000, true, 1
    check(MDADDiagnostics.start(0, nil, profile) and fs.new[expired] == "" and fs.new[sessionPath(2)]
        and fs.new[INDEX_PATH]:find("session-001.log", 1, true), "uncertain truncate preserves history and uses next slot")
    MDADDiagnostics.stop(0, "arrive")
    fs.close()
end
closeScenario()
print("scenarios " .. scenarios .. ", asserts " .. assertions)
if failures > 0 then
    print(failures .. " failed")
    os.exit(1)
end
print("all passed")
