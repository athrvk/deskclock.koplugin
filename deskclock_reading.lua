--[[
Optional data for faces: how far you are in the book you read last, and how
many days in a row you have read. Both come from the database that KOReader's
own Reading statistics plugin keeps; it is opened read-only here, and nothing
is sent anywhere. The numbers can't change while the clock is on screen, so the
clock asks once per start and once after midnight.
]]
local M = {}

M.LOOK_BACK = 400 * 24 * 3600     -- longest streak looked for

-- A day counter for "YYYY-MM-DD" (noon, so a clock change can't shift it).
local function day_number(s)
    local y, m, d = tostring(s):match("^(%d+)-(%d+)-(%d+)$")
    if not y then return nil end
    -- days since a fixed date (civil calendar, no time zone involved)
    y, m, d = tonumber(y), tonumber(m), tonumber(d)
    if m <= 2 then y, m = y - 1, m + 12 end
    return 365 * y + math.floor(y / 4) - math.floor(y / 100) + math.floor(y / 400)
        + math.floor((153 * (m - 3) + 2) / 5) + d
end

-- Days in a row up to today. `days`: "YYYY-MM-DD" strings, newest first, no
-- repeats. A streak that reached yesterday still counts: today isn't over.
function M.streak(days, today)
    local want = day_number(today)
    local n = 0
    for i, s in ipairs(days) do
        local d = day_number(s)
        if not d then return n end
        if i == 1 and d == want - 1 then want = d end
        if d > want then            -- dated after today (the clock was changed): skip
        elseif d == want then n, want = n + 1, want - 1
        else break end
    end
    return n
end

-- { percent = 0..100 or nil, streak = days or nil }; empty without statistics.
function M.load(now)
    local out = {}
    -- An open book keeps its latest pages in memory: have the plugin save them,
    -- as it does itself before showing its numbers.
    pcall(function()
        local ui = require("apps/reader/readerui").instance
        if ui and ui.statistics then ui.statistics:insertDB() end
    end)
    local conn
    local ok, err = pcall(function()
        local path = require("datastorage"):getSettingsDir() .. "/statistics.sqlite3"
        if require("libs/libkoreader-lfs").attributes(path, "mode") ~= "file" then return end
        conn = require("lua-ljsqlite3/init").open(path, "ro")
        local page, total = conn:rowexec(
            "SELECT page, total_pages FROM page_stat_data ORDER BY start_time DESC LIMIT 1;")
        page, total = tonumber(page), tonumber(total)
        if not page or not total or total < 1 then return end      -- nothing read yet
        out.percent = math.max(0, math.min(100, math.floor(100 * page / total + 0.5)))
        local rows = conn:exec(("SELECT DISTINCT date(start_time, 'unixepoch', 'localtime') FROM page_stat_data"
            .. " WHERE start_time > %d ORDER BY 1 DESC;"):format(now - M.LOOK_BACK))
        out.streak = M.streak(rows and rows[1] or {}, os.date("%Y-%m-%d", now))
    end)
    if conn then pcall(conn.close, conn) end
    if not ok then require("logger").warn("deskclock: reading statistics:", err) end
    return out
end

return M
