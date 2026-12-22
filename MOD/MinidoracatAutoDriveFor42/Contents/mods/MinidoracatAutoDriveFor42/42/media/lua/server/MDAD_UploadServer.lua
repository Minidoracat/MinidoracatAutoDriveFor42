-- MDAD_UploadServer.lua — 伺服器端收診斷上傳（client/MDAD_Upload.lua 送）。
--
-- 伺服器快取的私根 mod_storage/minidoracatautodrivefor42/（42.22 寫在 Lua/，只回讀、不再寫）：
--   MinidoracatAutoDrive/Uploads/storage-state.txt    搬移、清槽、整理與輪替未完成就停寫
--   MinidoracatAutoDrive/Uploads/index.txt            全部片段一列一筆（追加；啟動時整理）
--   MinidoracatAutoDrive/Uploads/<玩家名>/clip-NN.log  每人 32 槽，滿了先覆蓋優先級低、較舊的
--   MinidoracatAutoDrive/Uploads/summary-N.log         行程摘要，8 檔 × 1MB 輪流（每列伺服器補 srv／u）
--
-- 信任邊界：玩家身分只取 OnClientCommand actor（GameServer.java:2264）；資料夾、檔名、
-- index 欄位都由伺服器產生或清理。客戶端只能寫進自己的資料夾。收到就寫、不在記憶體累積
-- 內容（每位玩家只記一筆進行中的中繼資料）。
-- 清除＝寫空檔遮住舊根；刪私檔會復活舊片段。writeLog 不用：ZLogger 超過 10MB 以同名重開
-- 等於清空（ZLogger.java:95-101）。
if isClient() then return end

require "MDAD"
require "MDAD_Storage"

local S = {}
MDADUploadServer = S

local ROOT = "MinidoracatAutoDrive/Uploads"
local INDEX = ROOT .. "/index.txt"
local SLOTS = 32
local CHUNK_MAX = 10000
-- 片段宣告長度上限：與 0.27.x 以前的伺服器相同（客戶端整段夾在 MDAD_Upload CLIP_TOTAL_MAX 995000；發版到伺服器重啟
-- 之間新客戶端會連上舊伺服器，上限只能一個）。不要加大：客戶端加預算時改客戶端的分配。
local CLIP_MAX = 1000000
local SUM_FILES = 8
local SUM_FILE_MAX = 1048576
local HOUR_MS = 3600000
-- 每人每小時字元額度：要裝得下客戶端一小時最多能送到的片段，否則後來的重要片段過了客戶端額度卻被這裡整段拒收。
-- ＝一小時最多開的段數（1110f 起兩本帳各 CLIPS_PER_HOUR 8 段＝16 段）＋上一小時積在 outbox 的（OUTBOX_MAX 4,000,000≈4 段）
-- ＋1 段餘裕（摘要也扣這份額度、每趟一則最多 10,000 字元；窗開始時還在擷取的那一段），每段最多 CLIP_MAX。舊值 12,000,000
-- 是 8＋4 段、沒有餘裕。客戶端的段數上限或 OUTBOX_MAX 再放寬時這裡要跟著算（test_upload (budget) 會紅）。
local HOUR_BUDGET = 21000000
local STALE_MS = 300000
local MB = 1048576
local KINDS = { stuck = true, fault = true, contact = true, impact = true, takeover = true,
    unstick = true, route = true, brake = true, trailer = true, detour = true, offset = true }
S.SLOTS, S.CHUNK_MAX, S.CLIP_MAX = SLOTS, CHUNK_MAX, CLIP_MAX

local loaded = false
local folders = {}      -- folder → { user = , slots = { [i] = clip } }
local userFolder = {}   -- username → folder
local total = 0         -- 現存片段字元數
local readOnlyBytes = 0
local rows = 0          -- index 列數（整理門檻）
local live = 0
local sumIdx, sumBytes = 1, 0
local inprog = {}       -- username → 進行中訊息
local budget = {}       -- username → { start, used }

local function finite(n)
    return type(n) == "number" and n * 0 == 0
end

local function isInt(n, lo, hi)
    return finite(n) and math.floor(n) == n and n >= lo and n <= hi
end

local function now()
    return getTimestampMs()
end

-- TSV 欄位：去 tab／換行、限長。
local function cell(v, maxLen)
    local s = tostring(v == nil and "" or v)
    s = string.gsub(s, "[%z\1-\31]", " ")
    if #s > maxLen then s = string.sub(s, 1, maxLen) end
    return s
end

local function numCell(v)
    if not finite(v) then return "" end
    return tostring(v)
end

local function clipName(i)
    if i < 10 then return "clip-0" .. i .. ".log" end
    return "clip-" .. i .. ".log"
end

local FS = MDADStorage
local STATE = ROOT .. "/storage-state.txt"
local blocked, indexBytes = false, 0

local function pause(reason)
    if not blocked then print("[MinidoracatAutoDriveFor42] upload storage paused: " .. reason) end
    blocked = true
    return false
end

local function writeFile(path, text, append)
    local opened, w = pcall(FS.writer, path, append)
    if not opened or not w then return false end
    local ok = pcall(function() w:write(text) end)
    local closed = pcall(function() w:close() end)
    return ok and closed
end

local function readFile(path, check)
    local opened, r = pcall(FS.reader, path)
    if not opened or not r then return false end
    local ok, result = pcall(check, r)
    local closed = pcall(function() r:close() end)
    return ok and closed and result
end

-- BufferedReader.skip 與 Kahlua # 都數 UTF-16 單位。readLine 分不出最後的換行有沒有落盤。
local function lengthIs(path, size, newline)
    return readFile(path, function(r)
        local skip = newline and size - 1 or size
        return r:skip(skip) == skip and (not newline or r:read() == 10) and r:read() == -1
    end)
end

-- PrintWriter 會吞錯。整寫比對每列；追加只比較本次尾段及總長，不能只看最後一列（可能是重送）。
local function writeRows(path, text, offset)
    if not writeFile(path, text, offset ~= nil) or not FS.exists(path, false) then return false end
    return readFile(path, function(r)
        if offset then
            -- 追加只有一列。只暫存這列，核對 LF 和內容不必重讀整份歷史。
            if r:skip(offset) ~= offset then return false end
            r:mark(#text + 1)
            if r:skip(#text - 1) ~= #text - 1 or r:read() ~= 10 or r:read() ~= -1 then return false end
            r:reset()
            return r:readLine() == string.sub(text, 1, -2)
        end
        local pos = 1
        while pos <= #text do
            local stop = string.find(text, "\n", pos, true)
            if r:readLine() ~= string.sub(text, pos, stop - 1) then return false end
            pos = stop + 1
        end
        return r:read() == -1
    end) and (offset ~= nil or lengthIs(path, #text, true))
end

-- 只有舊根可讀時不能直接 append。兩根都有時，只有 ready 或 load() 認定可接手才用私根那份，否則不猜。
local function source(path, dual)
    local here = FS.exists(path, false)
    if here == nil then return nil end
    local old = FS.exists(path, true)
    if old == nil or (here and old and not dual) then return nil end
    if not here and old then return "legacy" end
    return here and "current" or "missing"
end

local function summaryPath(i)
    return ROOT .. "/summary-" .. i .. ".log"
end

-- 逐列核對一份摘要，回傳長度、最早和最晚的伺服器時間；空檔長度是 0。讀不到、格式不對或過長回 false。
local function scan(i, keep)
    local size, oldest, newest = 0, nil, nil
    local ok = readFile(summaryPath(i), function(r)
        while true do
            local line = FS.line(r:readLine())
            if not line then return r:read() == -1 end
            size = size + #line + 1
            if size > SUM_FILE_MAX or not string.match(line, '^%{"srv":%d+,"u":"')
                    or not string.find(line, '","t":"sum"', 1, true) or string.sub(line, -1) ~= "}" then return false end
            local at = 1
            while at do -- 換行沒寫進去時兩筆會黏成一列，每一筆的時間都要看
                local t = tonumber(string.match(string.sub(line, at), '^%{"srv":(%d+)') or 0)
                oldest, newest = math.min(oldest or t, t), math.max(newest or t, t)
                at = string.find(line, '{"srv":', at + 1, true)
            end
            if keep then keep[#keep + 1] = line end
        end
    end)
    if not ok or not lengthIs(summaryPath(i), size, size > 0) then return false end
    return size, oldest, newest
end

-- ModStorage.validName 逐段檢查，資料夾也受副檔名限制。
local forbidden = { exe=true, com=true, bat=true, cmd=true, msi=true, scr=true, pif=true, lnk=true,
    reg=true, dll=true, ps1=true, vbs=true, vbe=true, js=true, jse=true, wsf=true, wsh=true,
    jar=true, sh=true, command=true, app=true, dylib=true, so=true }
local function reserved(folder)
    local ext = string.match(folder, "%.([^.]+)$")
    local stem = string.upper(string.match(folder, "^[^.]*"))
    return (ext and forbidden[string.lower(ext)]) or string.find(folder, "[%.%s]$")
        or stem == "CON" or stem == "NUL" or stem == "AUX" or stem == "PRN"
        or string.match(stem, "^COM[1-9]$") or string.match(stem, "^LPT[1-9]$")
end

local function jstr(s)
    s = string.gsub(tostring(s or ""), "\\", "\\\\")
    s = string.gsub(s, "\"", "\\\"")
    s = string.gsub(s, "[%z\1-\31]", " ")
    return '"' .. s .. '"'
end

-- 玩家名 → 資料夾名：保留可讀（含中文），只換掉路徑危險字元；撞名加 ~N。
local function folderFor(user)
    local f = userFolder[user]
    if f then return f end
    local base = string.gsub(user, '[%z\1-\31/\\:%*%?"<>|]', "_")
    base = string.gsub(base, "%.%.+", "_")
    base = string.gsub(base, "^[%.%s]+", "_")
    base = string.gsub(base, "[%.%s]+$", "_")
    if #base > 48 then base = string.gsub(string.sub(base, 1, 48), "[%.%s]+$", "_") end
    if base == "" then base = "player" end
    if reserved(base) then base = "_" .. string.gsub(base, "%.", "_") end
    f = base
    local n = 2
    while folders[f] and folders[f].user ~= user do
        f = base .. "~" .. n
        n = n + 1
    end
    if not folders[f] then folders[f] = { user = user, slots = {} } end
    userFolder[user] = f
    return f
end

local function indexRow(c)
    return table.concat({ "C", c.id, numCell(c.ts), c.folder, tostring(c.slot),
        tostring(c.bytes), c.kind, tostring(c.pri), numCell(c.trig), c.rev, c.veh,
        numCell(c.x), numCell(c.y), c.user, numCell(c.drive) }, "\t")
end

local HEADER = "# type\tid\tserverTs\tfolder\tslot\tbytes\tkind\tpri\ttrig\trev\tveh\tx\ty\tuser\tdrive"

-- 整理：只留現存片段（依伺服器接收時間）＋目前摘要檔。
local function compact()
    local list, n = {}, 0
    for _, fo in pairs(folders) do
        for _, c in pairs(fo.slots) do
            n = n + 1
            list[n] = c
        end
    end
    -- 插入排序（Kahlua table.sort 在已排序輸入會堆疊溢位；此處僅啟動／整理時跑）
    local i = 2
    while i <= n do
        local c = list[i]
        local j = i - 1
        while j >= 1 and list[j].ts > c.ts do
            list[j + 1] = list[j]
            j = j - 1
        end
        list[j + 1] = c
        i = i + 1
    end
    local out, m = { HEADER }, 1
    i = 1
    while i <= n do
        m = m + 1
        out[m] = indexRow(list[i])
        i = i + 1
    end
    m = m + 1
    out[m] = "S\t" .. sumIdx
    local text = table.concat(out, "\n", 1, m) .. "\n"
    if not writeRows(INDEX, text, nil) then return pause("index-compact") end
    rows, live, indexBytes = m, n, #text
    return true
end

-- 直到完整回讀才標 ready；中斷後停寫留證，取回端也拒收未完成的批次。
local function transition(state)
    return writeRows(STATE, state .. "\n", nil) or pause("state-" .. state)
end

local function appendRow(line)
    local text = line .. "\n"
    if not writeRows(INDEX, text, indexBytes) then return pause("index-append") end
    rows, indexBytes = rows + 1, indexBytes + #text
    return true
end

local function split(line)
    local t, n = {}, 0
    local start = 1
    while true do
        local i = string.find(line, "\t", start, true)
        n = n + 1
        if not i then t[n] = string.sub(line, start); break end
        t[n] = string.sub(line, start, i - 1)
        start = i + 1
    end
    return t, n
end

local function replay(r)
    local hasSlot = false
    while true do
        local line = FS.line(r:readLine())
        if line == nil then break end
        rows, indexBytes = rows + 1, indexBytes + #line + 1
        local t, n = split(line)
        if rows == 1 then
            if line ~= HEADER then return false end
        elseif t[1] == "C" and n == 15 then
            local slot, folder, bytes, pri = tonumber(t[5]), t[4], tonumber(t[6]), tonumber(t[8])
            if not isInt(slot, 1, SLOTS) or not isInt(bytes, 1, CLIP_MAX) or not isInt(pri, 1, 9)
                    or not finite(tonumber(t[3])) or folder == ""
                    or string.find(folder, '[%z\1-\31/\\:%*%?"<>|]') or string.find(folder, "..", 1, true)
                    or string.find(folder, "^[%.%s]") then return false end
            local fo = folders[folder]
            if not fo then
                -- Linux 舊檔可能取了新版不允許的名字。保留索引與用量，不再選它寫入或清槽。
                fo = { user = t[14], slots = {}, readOnly = reserved(folder) }
                folders[folder] = fo
            end
            local old = fo.slots[slot]
            if old then total = total - old.bytes else live = live + 1 end
            fo.slots[slot] = { id = t[2], ts = tonumber(t[3]), folder = folder, slot = slot,
                bytes = bytes, kind = t[7], pri = pri, trig = tonumber(t[9]), rev = t[10], veh = t[11],
                x = tonumber(t[12]), y = tonumber(t[13]), user = t[14], drive = tonumber(t[15]) }
            total = total + bytes
            if not fo.readOnly and t[14] ~= "" then userFolder[t[14]] = folder end
        elseif t[1] == "X" and n == 3 then
            local fo, slot = folders[t[2]], tonumber(t[3])
            if not isInt(slot, 1, SLOTS) then return false end
            if fo and fo.slots[slot] then
                total, live = total - fo.slots[slot].bytes, live - 1
                fo.slots[slot] = nil
            end
        elseif t[1] == "S" and n == 2 and isInt(tonumber(t[2]), 1, SUM_FILES) then
            sumIdx, hasSlot = tonumber(t[2]), true
        else
            return false
        end
    end
    return hasSlot and r:read() == -1
end

local function load()
    local marker = FS.exists(STATE, false)
    -- 舊根留下的 pending（RC 測試版）也必須擋下；但舊根的 ready 不能證明私根搬完了。
    local state = marker
    if marker == false then state = FS.exists(STATE, true) end
    if state == nil or (state and not (readFile(STATE, function(r) return r:readLine() == "ready" end)
            and lengthIs(STATE, 6, true))) then return pause("incomplete-transition") end
    -- 0.41.0 在 42.23 收過件：它讀完舊索引才在私根整份改寫，又不寫狀態檔（0.41.1 起一定先寫），所以兩根都有索引、
    -- 都沒有狀態檔時，私根那份就是目前的，下面核對合格就接著用；同名摘要也以私根為準，舊根原封不動。
    -- 退回 42.22 又升級、或當時讀不到舊索引，舊根會有私根沒列到的資料：不合併，收件時印一行。
    local adopt = state == false and FS.exists(INDEX, false) == true and FS.exists(INDEX, true) == true
    local idx = source(INDEX, marker or adopt)
    if not idx then return pause("index-source") end
    if marker and idx ~= "current" then return pause("index-not-current") end
    -- 首搬前私根應該還不存在（STATE 是第一個寫入的檔）。已存在＝殘留片段或空資料夾，引擎讀不到被遮住的舊檔，
    -- 也分不出是否和舊索引同一份，交給 merge_upload_roots.py 核對。新服（兩根都沒有 index）不受影響。
    if idx == "legacy" and FS.exists(ROOT, false) ~= false then return pause("private-root-exists") end
    if state and not marker and idx ~= "legacy" then return pause("index-legacy-missing") end
    if idx ~= "missing" and not (readFile(INDEX, replay) and lengthIs(INDEX, indexBytes, true)) then
        return pause("index-invalid")
    end
    -- 其餘 7 份只認在哪一根；索引說它們是上一輪的，輪到時會覆寫私根那份。
    local roots = {}
    for i = 1, SUM_FILES do
        local root = source(summaryPath(i), marker or adopt)
        if not root then return pause("summary-source") end
        if idx == "missing" and root ~= "missing" then return pause("index-missing") end
        roots[i] = root
    end
    local src = roots[sumIdx]
    local nxt = sumIdx % SUM_FILES + 1
    -- 0.41.0 換摘要檔是先寫空檔、追加 S 列、再追加摘要，三步都不核對（只有兩根都沒狀態檔才可能是它留下的）。
    -- 斷在空檔就退回前一份，下一列放不下時照新順序再換。前一份必須在，不能當成新服的第 1 份。
    local back = state == false and src ~= "missing" and lengthIs(summaryPath(sumIdx), 0, false)
    if back then
        sumIdx = (sumIdx + SUM_FILES - 2) % SUM_FILES + 1
        src = roots[sumIdx]
    end
    if marker and src == "legacy" then return pause("summary-legacy-only") end
    if (back or sumIdx ~= 1) and src == "missing" then return pause("summary-missing") end
    local path = summaryPath(sumIdx)
    local history = src == "legacy" and {} or nil
    local size, oldest = 0, 0
    if src ~= "missing" then
        size, oldest = scan(sumIdx, history)
        if not size or size == 0 then return pause("summary-invalid") end
    end
    -- S 列沒寫進去時，新摘要會落在私根的下一份（連清空都失敗就接在上一輪後面），照索引接手會在下次輪替蓋掉它。
    -- 上一輪留下的每一筆都該早於目前這份的每一筆；不是或讀不懂就停收，留給人工。
    if state == false and roots[nxt] == "current" then
        local nextSize, _, newest = scan(nxt, nil)
        if not nextSize then return pause("summary-next") end
        if nextSize > 0 and newest >= oldest then return pause("summary-newer") end
    end
    sumBytes = size
    local rewrite = idx ~= "current" or rows > live + 2 or back
    if rewrite or history or not marker then
        if not transition("pending") then return false end
        if history and not writeRows(path, table.concat(history, "\n") .. "\n", nil) then return pause("summary-migrate") end
        if rewrite and not compact() then return false end
        if not transition("ready") then return false end
    end
    -- 重播完才加總，舊索引中同一槽可能有多次替換或清除。
    readOnlyBytes = 0
    for _, fo in pairs(folders) do
        if fo.readOnly then
            for _, c in pairs(fo.slots) do readOnlyBytes = readOnlyBytes + c.bytes end
        end
    end
    if readOnlyBytes > 0 then
        print("[MinidoracatAutoDriveFor42] upload storage: read-only clip bytes=" .. readOnlyBytes)
    end
    if adopt then
        print("[MinidoracatAutoDriveFor42] upload storage resumed: using mod_storage; older data stays in Lua/" .. ROOT)
    end
    loaded = true
    return true
end

local function clearSlot(fo, folder, slot)
    local c = fo.slots[slot]
    local path = ROOT .. "/" .. folder .. "/" .. clipName(slot)
    if not transition("pending") then return false end
    if not writeFile(path, "", false) or not lengthIs(path, 0, false) then return pause("clip-clear") end
    if not appendRow("X\t" .. folder .. "\t" .. slot) or not transition("ready") then return false end
    total = total - c.bytes
    fo.slots[slot] = nil
    live = live - 1
    return true
end

-- 全伺服器最舊的片段（總量上限用）。
local function evictOldest(skipFolder, skipSlot)
    local vf, vs, vc = nil, nil, nil
    for folder, fo in pairs(folders) do
        for slot, c in pairs(fo.slots) do
            if not fo.readOnly and not (folder == skipFolder and slot == skipSlot)
                    and (not vc or c.ts < vc.ts) then
                vf, vs, vc = folder, slot, c
            end
        end
    end
    if not vc then return false end
    return clearSlot(folders[vf], vf, vs)
end

-- 選槽：空槽優先；滿了先覆蓋 rev 與這段不同的片段（1008：舊版的 pri 1–2 片段永久佔槽，正式服槽滿的玩家約八成是
-- 舊版片段，新版的 takeover 72 段只收到 31），沒有才照原規則：優先級最低（pri 數字最大）中最舊的。rev 空（客戶端
-- 沒帶）不分版本。
local function pickSlot(fo, folder, busy, rev)
    local i = 1
    while i <= SLOTS do
        if not fo.slots[i] and i ~= busy then return i end
        i = i + 1
    end
    local byRev = rev ~= nil and rev ~= ""
    local vs, vc, vStale = nil, nil, false
    i = 1
    while i <= SLOTS do
        local c = fo.slots[i]
        if c and i ~= busy then
            local stale = byRev and c.rev ~= rev
            if not vc or (stale and not vStale)
                    or (stale == vStale and (c.pri > vc.pri or (c.pri == vc.pri and c.ts < vc.ts))) then
                vs, vc, vStale = i, c, stale
            end
        end
        i = i + 1
    end
    return vs
end

local function capBytes()
    if finite(S.capOverride) then return S.capOverride end
    local mb = MDAD.sandbox("DiagnosticsUploadMaxMB", 2048)
    if not finite(mb) or mb < 128 then mb = 128 end
    return mb * MB
end

local function budgetOk(user, t, len)
    local b = budget[user]
    if not b or t < b.start or t - b.start >= HOUR_MS then
        b = { start = t, used = 0 }
        budget[user] = b
    end
    if b.used + len > HOUR_BUDGET then return false end
    b.used = b.used + len
    return true
end

local function writeSummary(user, data, t)
    if string.sub(data, 1, 10) ~= '{"t":"sum"' or string.sub(data, -1) ~= "}" then return false end
    data = string.gsub(data, "[\r\n]", " ")
    local text = '{"srv":' .. tostring(t) .. ',"u":' .. jstr(user) .. ',' .. string.sub(data, 2) .. "\n"
    if sumBytes + #text > SUM_FILE_MAX then
        local slot = sumIdx % SUM_FILES + 1
        if not transition("pending") then return false end
        if not writeRows(summaryPath(slot), text, nil) then return pause("summary-rotate") end
        if not appendRow("S\t" .. slot) or not transition("ready") then return false end
        sumIdx, sumBytes = slot, 0
    elseif not writeRows(summaryPath(sumIdx), text, sumBytes) then
        return pause("summary-append")
    end
    sumBytes = sumBytes + #text
    return true
end

-- 別的玩家還在傳的片段（宣告長度）：完成時才算進 total，begin 時不預留的話，交錯的兩段各自放得下、完成後合計超過上限。
-- 放掉預留就終止訊息，避免時鐘回撥後又能續傳。走訪完才刪，避免改動 Kahlua 的 iterator。
local function reservedBy(skipUser, t)
    local n, expired = 0, nil
    for u, p in pairs(inprog) do
        if t - p.at > STALE_MS then
            expired = expired or {}
            expired[#expired + 1] = u
        elseif u ~= skipUser then
            n = n + p.len
        end
    end
    if expired then
        for i = 1, #expired do inprog[expired[i]] = nil end
    end
    return n
end

-- 每個續塊必須有 1 到 CHUNK_MAX 個字元；首塊先驗，避免清槽後才發現放不完。
local function canFinish(left, chunks)
    return left >= chunks and left <= chunks * CHUNK_MAX
end

local function beginClip(user, args, t)
    local len = args.len
    if not isInt(len, 1, CLIP_MAX) or not canFinish(len - #args.data, args.n - 1) then return nil end
    if not KINDS[args.kind] or not isInt(args.pri, 1, 9) then return nil end
    local folder = folderFor(user)
    local fo = folders[folder]
    local rev = cell(args.rev, 32)
    local slot = pickSlot(fo, folder, nil, rev)
    if not slot then return nil end
    -- 槽滿而且同版裡最不重要的那段仍比這段重要：不收（1110e）。原本照樣覆蓋；客戶端改成重要的片段先送之後，晚到的
    -- 低優先片段會把剛收下的重要片段擠掉。別版的片段照舊先被覆蓋；不收的不扣每小時額度。
    local old = fo.slots[slot]
    if old and old.pri < args.pri and (rev == "" or old.rev == rev) then return nil end
    -- 唯讀舊檔和別人的預留都不能淘汰；一定放不下就不清槽、不扣額度。
    local cap = capBytes()
    local need = reservedBy(user, t) + len
    if readOnlyBytes + need > cap or not budgetOk(user, t, len) then return nil end
    if old and not clearSlot(fo, folder, slot) then return nil end
    while total + need > cap do
        if not evictOldest(folder, slot) then return nil end
    end
    local p = {
        id = args.id, n = args.n, len = len, q = 0, got = 0, folder = folder, slot = slot,
        path = ROOT .. "/" .. folder .. "/" .. clipName(slot), at = t,
        kind = args.kind, pri = args.pri,
        trig = finite(args.trig) and args.trig or nil,
        drive = finite(args.drive) and args.drive or nil,
        x = finite(args.x) and args.x or nil, y = finite(args.y) and args.y or nil,
        rev = cell(args.rev, 32), veh = cell(args.veh, 64),
    }
    return p
end

-- 一塊資料：q=1 開新訊息（檔頭中繼資料只在第一塊），之後依序接續；亂序／逾時即放棄。
function S.receive(player, args)
    if MDAD.sandbox("DiagnosticsUpload", false) ~= true then return false end
    if type(args) ~= "table" then return false end
    local user = player:getUsername()
    if type(user) ~= "string" or user == "" then return false end
    local data = args.data
    if type(data) ~= "string" or #data < 1 or #data > CHUNK_MAX
            or not isInt(args.id, 1, 1e12) or not isInt(args.n, 1, CLIP_MAX / CHUNK_MAX + 1)
            or not isInt(args.q, 1, args.n) then
        local p = inprog[user]
        if args.k == "clip" and p and p.id == args.id then inprog[user] = nil end
        return false
    end
    if blocked or (not loaded and not load()) then return false end
    if rows > live * 2 + 200 and not (transition("pending") and compact() and transition("ready")) then return false end
    local t = now()
    if args.k == "sum" then
        if args.n ~= 1 or not budgetOk(user, t, #data) then return false end
        return writeSummary(user, data, t)
    end
    if args.k ~= "clip" then return false end
    local p = inprog[user]
    if args.q == 1 then
        p = beginClip(user, args, t)
        inprog[user] = p
        if not p then return false end
    elseif not p or p.id ~= args.id then
        return false
    elseif args.n ~= p.n or args.q ~= p.q + 1 or t - p.at > STALE_MS
            or not canFinish(p.len - p.got - #data, p.n - args.q) then
        inprog[user] = nil
        return false
    end
    if not writeFile(p.path, data, args.q > 1) then
        inprog[user] = nil
        return false
    end
    p.q, p.got, p.at = args.q, p.got + #data, t
    if p.q < p.n then return true end
    inprog[user] = nil
    if not lengthIs(p.path, p.len, false) then return false end
    local fo = folders[p.folder]
    local c = { id = p.folder .. "/" .. clipName(p.slot) .. "@" .. tostring(t), ts = t,
        folder = p.folder, slot = p.slot, bytes = p.got, kind = p.kind, pri = p.pri,
        trig = p.trig, rev = p.rev, veh = p.veh, x = p.x, y = p.y,
        user = cell(user, 64), drive = p.drive }
    if not appendRow(indexRow(c)) then return false end
    if fo.slots[p.slot] then total = total - fo.slots[p.slot].bytes else live = live + 1 end
    fo.slots[p.slot] = c
    total = total + c.bytes
    return true
end

-- 測試用：清記憶體狀態（重開伺服器）
function S._reset()
    loaded, folders, userFolder, total, rows, live = false, {}, {}, 0, 0, 0
    sumIdx, sumBytes, inprog, budget = 1, 0, {}, {}
    blocked, indexBytes = false, 0
end

function S._stats()
    return { total = total, live = live, rows = rows, sumIdx = sumIdx, folders = folders, budget = budget }
end
