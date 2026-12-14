-- 內容一律用本 MOD 的相對路徑。實體路徑只用於定位、核實落盤與剪貼簿，不交給 reader／writer。
MDADStorage = {}
local M = MDADStorage

-- Java 讀取失敗回零個值，正常 EOF 則回一個 nil。呼叫端用 pcall 收到中斷，不能把前半檔寫回。
function M.line(...)
    if select("#", ...) ~= 1 then error("diagnostic read interrupted") end
    return (...)
end

-- 42.23 起只走 ModStorage：reader 先讀私根、缺檔才回讀 <cache>/Lua/；寫入只落私根。
function M.reader(path)
    return getModStorage(MDAD.MOD_ID):reader(path)
end

function M.writer(path, append)
    local store = getModStorage(MDAD.MOD_ID)
    if append then return store:appender(path) end
    return store:writer(path)
end

-- 本 MOD 沒有 renamedFromId。exists／list 合併兩根，不能拿來判定舊檔可否直接追加。
function M.path(rel, legacy)
    local ok, cache = pcall(getMyDocumentFolder)
    local sepOk, sep = pcall(getFileSeparator)
    if not (ok and sepOk and type(cache) == "string" and cache ~= "" and type(sep) == "string") then return nil end
    local root = legacy and "Lua" or ("mod_storage/" .. string.lower(MDAD.MOD_ID))
    return cache .. sep .. string.gsub(root .. "/" .. rel, "/", sep)
end

-- nil 表示定位失敗，不是「檔案不存在」。
function M.exists(rel, legacy)
    local path = M.path(rel, legacy)
    if not path then return nil end
    local ok, exists = pcall(fileExists, path)
    if ok and type(exists) == "boolean" then return exists end
end
