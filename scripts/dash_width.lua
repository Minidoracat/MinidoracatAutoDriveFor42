-- 新儀表 16 語字寬閘門（test_hud.lua 新儀表段 dofile 後呼叫）。
-- 用遊戲 .fnt 的 xadvance（1x 字級）與各語系 UI.json 換掉假字型與假 getText，七款 × 展開／收合（E 另有抽屜收著）
-- × 1366／1920 畫面寬各排一次：熱區都在面板內、不重疊，面板不超出畫面；復古鍵上的字（主鈕、接續、改道、速度檔）
-- 每種狀態的字都要在縮到 0.8 倍內放下，不得被截成 "..."；復古顯示幕的巡航上限、行車時間、預計剩餘照常見的值排，
-- 標籤不被拿掉，檔位標籤不被拿掉、不截成 "..."（R.texts 的 0.8 倍縮字與短標籤）。
-- 假字型（字寬＝半個字高）量不出德、俄、波蘭文比中文寬多少；找不到遊戲字型時印 SKIP、不算失敗。
local LANGS = { "AR", "CH", "CN", "DE", "EN", "ES", "ES_CL", "ES_MX", "FR", "JP", "KO", "PL", "PT", "PTBR", "RU", "TR" }
local TR = "MOD/MinidoracatAutoDriveFor42/Contents/mods/MinidoracatAutoDriveFor42/42/media/lua/shared/Translate/"
local P = "UI_MinidoracatAutoDrive_"
-- 復古鍵上的字保證放得下的那一個（完整字放不下時 R.KEYSHORT 改用的短字；「自動」沒有短字，本身要放得下）
local KEY_CANDS = {
    main = { "HUDActionStart", "HUDActionStop", "HUDActionCancel", "HUDActionWalk", "HUDActionContinue" },
    chain = { "HUDContAuto", "DashKeyStep" },
    detour = { "DashKeyDetour" },
}

local function readFile(p)
    local f = io.open(p, "rb")
    if not f then return nil end
    local s = f:read("*a")
    f:close()
    return s
end

local function utf8Width(m, s)
    local w, i, n = 0, 1, #s
    while i <= n do
        local c, cp, len = string.byte(s, i), 0, 1
        if c < 0x80 then
            cp = c
        elseif c < 0xE0 then
            cp, len = (c % 0x20) * 64 + string.byte(s, i + 1) % 64, 2
        elseif c < 0xF0 then
            cp, len = ((c % 0x10) * 64 + string.byte(s, i + 1) % 64) * 64 + string.byte(s, i + 2) % 64, 3
        else
            cp, len = (((c % 8) * 64 + string.byte(s, i + 1) % 64) * 64 + string.byte(s, i + 2) % 64) * 64
                + string.byte(s, i + 3) % 64, 4
        end
        w = w + (m.adv[cp] or 0)
        i = i + len
    end
    return w
end

local M = { LANGS = LANGS }
local FONTS = (os.getenv("PZ_PATH") or "D:/SteamLibrary/steamapps/common/ProjectZomboid") .. "/media/fonts/"
local cache = {}

-- 該語系的遊戲字型（1x 字級）與 UI.json：回傳 TextManager 用的 measure／height 與 getText 用的 text；找不到遊戲字型回 nil。
-- TextManager 的找法：EN/fonts.txt 疊上該語言的 fonts.txt；字級資料夾沒有就退回語言根目錄、再退回 EN
function M.lang(lang)
    if not readFile(FONTS .. "EN/fonts.txt") then return nil end
    local names = {}
    for _, code in ipairs(lang == "EN" and { "EN" } or { "EN", lang }) do
        local s = readFile(FONTS .. code .. "/fonts.txt")
        for name, body in (s or ""):gmatch("font%s+(%w+)%s*(%b{})") do
            local fn = body:match("fnt%s*=%s*([^,%s]+)")
            if fn then names[name] = fn end
        end
    end
    local f, small = {}, nil
    for _, name in ipairs({ "Small", "Medium", "Large" }) do
        local fn = names[name]
        for _, c in ipairs(fn and { lang .. "/1x/" .. fn, lang .. "/" .. fn, "EN/1x/" .. fn, "EN/" .. fn, fn } or {}) do
            if not cache[c] then
                local s = readFile(FONTS .. c)
                if s then
                    local m = { h = tonumber(s:match("lineHeight=(%d+)")), adv = {} }
                    for id, adv in s:gmatch("char id=(%d+)[^\n]-xadvance=(%-?%d+)") do
                        m.adv[tonumber(id)] = tonumber(adv)
                    end
                    cache[c] = m
                end
            end
            if cache[c] then
                if UIFont[name] ~= nil then f[UIFont[name]] = cache[c] end
                if name == "Small" then small = cache[c] end
                break
            end
        end
    end
    local texts = {}
    for line in (readFile(TR .. lang .. "/UI.json") or ""):gmatch("[^\n]+") do
        local k, v = line:match('^%s*"([^"]+)"%s*:%s*"(.*)",?%s*$')
        if k then
            texts[k] = v:gsub('\\(.)', { n = "\n", t = "\t", ['"'] = '"', ["\\"] = "\\", ["/"] = "/" })
        end
    end
    return {
        measure = function(_, font, s) return utf8Width(f[font] or small, s) end,
        height = function(_, font) return (f[font] or small).h end,
        text = function(key, ...)
            local v = texts[key] or key
            for i = 1, select("#", ...) do
                local a = tostring((select(i, ...)))
                v = v:gsub("%%" .. i, function() return a end)
            end
            return (v:gsub("%%%%", "%%"))
        end,
    }
end

function M.gate(ctx)
    if not M.lang("EN") then
        print("[SKIP] (dash-width) game fonts not found under " .. FONTS .. " (set PZ_PATH)")
        return
    end
    local panel, D, tm, check = ctx.panel, ctx.D, ctx.tm, ctx.check
    local R = D.Retro
    local savedMS, savedFH, savedGT = tm.MeasureStringX, tm.getFontHeight, getText
    local bad, widths = {}, {}
    for _, lang in ipairs(LANGS) do
        local L = M.lang(lang)
        tm.MeasureStringX, tm.getFontHeight, getText = L.measure, L.height, L.text
        for style = D.FIRST, D.FIRST + #D.IDS - 1 do
            local id = D.idOf(style)
            ctx.useTheme(style)
            for _, mode in ipairs(id == "E" and { "full", "fold", "shut" } or { "full", "fold" }) do
                panel._collapsed, panel._dDrawer = mode == "fold", mode ~= "shut"
                for _, w in ipairs({ 1366, 1920 }) do
                    ctx.setViewport(w)
                    panel:applyLayout()
                    ctx.tick()
                    ctx.tick()
                    -- 放不下時版面會整體縮小（字跟著變小）；1366 寬、1 倍字級就要縮，表示某段字太長
                    local ok, why = ctx.zonesOk()
                    local base = tm:getFontHeight(UIFont.Small) / D.LINE
                    if not ok or panel.width > w or panel._dS < base - 1e-6 then
                        bad[#bad + 1] = lang .. " " .. id .. " " .. tostring(panel._dVar) .. "@" .. w .. ": " .. why
                            .. " w=" .. panel.width .. " S=" .. string.format("%.3f", panel._dS)
                    end
                    if w == 1920 and mode == "full" then
                        widths[id] = widths[id] or {}
                        widths[id][lang] = panel.width
                    end
                    -- 復古顯示幕：照常見的值排字，標籤不被拿掉，值與檔位標籤不截成 "..."
                    if D.SPEC[id].atlas then
                        panel._capText, panel._clockText = "120", "00:00"
                        panel._etaText = getText(P .. "HUDEtaMinutes", "15")
                        R.texts(panel, panel._rVar, D.state(panel))
                        for i, x in ipairs(panel._rVar.texts) do
                            local e = panel._rTx[i]
                            local named = x.labelInk or x.id == "tag"
                            local cut = e.str and e.str:sub(-3) == "..."
                            if named and (not e.str or cut or (x.labelInk and not e.lbl)) then
                                bad[#bad + 1] = lang .. " " .. id .. " " .. tostring(panel._dVar) .. "@" .. w .. " text "
                                    .. x.id .. ": '" .. tostring(e.lbl) .. "' '" .. tostring(e.str) .. "'"
                            end
                        end
                    end
                end
            end
            -- 復古鍵上的字：每個版面（展開、收合）的每種狀態的字都放得下（只縮字、不截尾）
            if D.SPEC[id].atlas then
                local fh, S = tm:getFontHeight(UIFont.Small), panel._dS
                for _, var in pairs(D.SPEC[id].variants) do
                    for _, t in ipairs(var.targets or {}) do
                        local lb = t.label
                        local cands = {}
                        for _, k in ipairs(lb and KEY_CANDS[t.id] or {}) do cands[#cands + 1] = getText(P .. k) end
                        if lb and R.GEAR[t.id] then cands[#cands + 1] = panel._gearShort[R.GEAR[t.id]] end
                        for _, str in ipairs(cands) do
                            local got = R.fit(tm, UIFont.Small, str, lb.rect[3] * S, lb.size * D.LINE / 14 * S / fh)
                            if got ~= str then
                                bad[#bad + 1] = lang .. " " .. id .. " key " .. t.id .. ": '" .. str .. "' -> '"
                                    .. tostring(got) .. "'"
                            end
                        end
                    end
                end
            end
        end
    end
    tm.MeasureStringX, tm.getFontHeight, getText = savedMS, savedFH, savedGT
    panel._collapsed, panel._dDrawer = false, nil
    ctx.setViewport(1920)
    for _, id in ipairs(D.IDS) do
        local row = {}
        for _, lang in ipairs(LANGS) do row[#row + 1] = lang .. "=" .. tostring(widths[id] and widths[id][lang]) end
        print("  (dash-width) " .. id .. " full@1920: " .. table.concat(row, " "))
    end
    local shown = {}
    for i = 1, math.min(#bad, 12) do shown[i] = bad[i] end
    check(#bad == 0, "(dash-width) 16 languages with the game's fonts: every dashboard fits its screen without"
        .. " overlap, retro key labels fit without '...', and retro screen labels stay (" .. #bad .. " problems: "
        .. table.concat(shown, "; ") .. ")")
end

return M
