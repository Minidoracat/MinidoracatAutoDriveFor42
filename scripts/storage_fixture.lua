-- RC4 的兩個實體目錄。與產品分開決定讀寫位置，讓錯誤根、空檔遮蔽與靜默短寫都跑得到。
return function(cache)
    local oldStorage, oldExists = getModStorage, fileExists
    local fs = { old = {}, new = {} }
    fs.private = cache .. "/mod_storage/minidoracatautodrivefor42/"
    fs.legacy = cache .. "/Lua/"
    fs.emptyDirs = {} -- 私根只剩資料夾（ModStorage.open 先 ensureFolderExists 才開檔）
    -- java.io.File.exists 對資料夾也回 true：路徑本身或其下任一檔存在即可。
    local function has(files, rel, dirs)
        if files[rel] ~= nil or (dirs and dirs[rel]) then return true end
        for name in pairs(files) do
            if name:sub(1, #rel + 1) == rel .. "/" then return true end
        end
        if dirs then
            for name, exists in pairs(dirs) do
                if exists and name:sub(1, #rel + 1) == rel .. "/" then return true end
            end
        end
        return false
    end
    function fileExists(path)
        if fs.unknown then error("unavailable") end
        if path:sub(1, #fs.private) == fs.private then return has(fs.new, path:sub(#fs.private + 1), fs.emptyDirs) end
        if path:sub(1, #fs.legacy) == fs.legacy then return has(fs.old, path:sub(#fs.legacy + 1)) end
        error("unexpected path: " .. path)
    end
    function getModStorage(id)
        assert(id == "MinidoracatAutoDriveFor42")
        return fs
    end
    local function validate(path)
        if fs.forbidden and path:sub(1, #fs.forbidden) == fs.forbidden then error("Forbidden storage file name") end
    end
    function fs:reader(path)
        validate(path)
        local data = self.new[path] or self.old[path]
        if not data or self.unreadable == path then return nil end
        local pos, mark = 1
        return {
            mark = function() mark = pos end,
            reset = function() pos = mark end,
            readLine = function()
                if self.interrupt == path and pos > 1 then return end
                if pos > #data then return nil end
                local i = data:find("\n", pos, true) or #data + 1
                local line = data:sub(pos, i - 1)
                pos = i + 1
                return line
            end,
            read = function() local c = data:byte(pos); pos = pos + 1; return c or -1 end,
            skip = function(_, n) local len = math.min(n, #data - pos + 1); pos = pos + len; return len end,
            close = function() end,
        }
    end
    function fs:writer(path, append)
        validate(path)
        if path == self.refuse then return nil end
        if not append then self.new[path] = "" end
        return { write = function(_, text)
            if self.filter then text = self.filter(path, text) end
            self.new[path] = (self.new[path] or "") .. text
        end, close = function() end }
    end
    function fs:appender(path) return self:writer(path, true) end
    function fs.close() getModStorage, fileExists = oldStorage, oldExists end
    return fs
end
