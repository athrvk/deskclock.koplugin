--[[
My day: the plan. Checks a decoded plan file and lists one day's items.

Pure (no KOReader, no files), so it runs in the PC tests. A plan is data only:
nothing in it is ever run. Any mistake refuses the whole plan, with a reason
that names the culprit, so a typo can't quietly lose a reminder. Format: see
"My day" in README.md.

A plan day runs from 04:00 to 04:00: "Lights out" at 00:30 belongs to the
evening before it.
]]

local M = {}

M.MAX_BYTES = 5 * 1024
M.MAX_ITEMS = 30
M.MAX_TEXT = 40           -- characters
M.MAX_BEFORE = 120        -- minutes
M.MAX_SHOW = 30 * 60      -- a reminder shows for at most this long
M.MAX_TIMES = 5           -- flashes, and blinks, in one alert
M.MIN_BRIGHT = 10         -- %
M.MAX_LOOKS = 10          -- windows with their own look
M.MAX_GRIDS = 10
M.MAX_FETCH = 24          -- entries; deskclock_checks has the limits that count
M.MIN_EVERY = 15          -- minutes
M.MAX_EVERY = 12 * 60
M.DAY_START = 4           -- hour

-- The faces a plan can name: the names in the clock's menu, in lower case with
-- dashes, and their ids. Listed here (and checked against deskclock_screen in
-- the tests), so a face that fails to load can't refuse a plan.
M.FACES = {
    ["classic"] = "classic", ["classic-stacked"] = "classic_stack", ["serif"] = "serif", ["bold"] = "bold",
    ["handwritten"] = "hand", ["calligraphy"] = "callig", ["serif-left"] = "serif_left",
    ["calligraphy-right"] = "callig_right", ["handwritten-staggered"] = "hand_stagger",
    ["bold-corners"] = "bold_corners", ["words"] = "words",
    ["quiet"] = "d1_quiet", ["sixty"] = "d3_sixty", ["funhouse"] = "d6_funhouse",
    ["letter-grid"] = "e1_grid", ["fuzzy-time"] = "e2_fuzzy", ["poster"] = "e3_poster",
    ["desk-gazette"] = "e4_gazette", ["typewriter"] = "e5_typewriter", ["lanky"] = "e6_lanky",
    ["day-grid"] = "f1_daygrid", ["horizon"] = "f4_horizon", ["tally-wall"] = "f5_tally", ["chalkboard"] = "f6_chalk",
    ["field-watch"] = "f7_field",
}
-- Where the line goes if the plan only places the clock.
local LINE_FOR = { full = "bottom", left = "right", right = "left" }
local LINES = { top = true, bottom = true, left = true, right = true, off = true }

local WDAY = { sun = 1, mon = 2, tue = 3, wed = 4, thu = 5, fri = 6, sat = 7 }   -- as os.date("*t").wday

local PLAN_KEYS = { ["$schema"] = true, v = true, items = true, dates = true, look = true, looks = true, fetch = true, grid = true, layout = true }
local ITEM_KEYS = { at = true, ["until"] = true, text = true, days = true, remind = true }
local DATED_KEYS = { at = true, ["until"] = true, text = true, days = true, remind = true, off = true }
local REMIND_KEYS = { before = true, text = true, alert = true }
local ALERT_KEYS = { flash = true, blink = true, brightness = true }
local DATE_KEYS = { items = true, look = true, looks = true, fetch = true, grid = true }
local LOOK_KEYS = { face = true, clock = true, line = true, cover = true }
local WINDOW_KEYS = { from = true, to = true, days = true, face = true, clock = true, line = true, cover = true }
local GRID_KEYS = { from = true, to = true, days = true }
local REPEAT_KEYS = { from = true, to = true, every = true, days = true }

-- error() with a table: a mistake in the plan, not a bug in this code.
local function refuse(where, what) error({ plan_error = where .. ": " .. what }, 0) end

local function check_keys(where, t, allowed)
    for k in pairs(t) do
        if not allowed[k] then refuse(where, ('unknown key "%s"'):format(tostring(k))) end
    end
end

-- "HH:MM" -> minutes since the plan day's midnight; before 04:00 counts as
-- the end of the plan day (00:30 -> 1470), so items sort in the day's order.
local function minutes(where, key, v)
    local h, m = (type(v) == "string" and v or ""):match("^(%d%d):(%d%d)$")
    h, m = tonumber(h), tonumber(m)
    if not h or h > 23 or m > 59 then refuse(where, (key and key .. " " or "") .. "must be a time like 18:10") end
    return (h < M.DAY_START and h + 24 or h) * 60 + m
end

local function text(where, key, v)
    if type(v) ~= "string" or v == "" then refuse(where, key .. " is missing") end
    if v:find("%c") then refuse(where, key .. " must be one line") end
    local _, chars = v:gsub("[^\128-\191]", "")   -- UTF-8: count lead bytes
    if chars > M.MAX_TEXT then refuse(where, ("%s is longer than %d characters"):format(key, M.MAX_TEXT)) end
    return v
end

local function boolean(where, key, v)
    if v ~= nil and type(v) ~= "boolean" then refuse(where, key .. " must be true or false") end
    return v or false
end

-- "mon-fri", "sat,sun", "fri-mon" -> set of weekdays; nil = every day.
local function weekdays(where, v)
    if v == nil then return nil end
    local bad = 'days must look like "mon-fri" or "sat,sun"'
    if type(v) ~= "string" then refuse(where, bad) end
    local set = {}
    for part in (v .. ","):gmatch("([^,]*),") do
        local a, b = part:match("^%s*(%a+)%s*%-%s*(%a+)%s*$")
        if not a then a = part:match("^%s*(%a+)%s*$"); b = a end
        local from, to = WDAY[a], WDAY[b]
        if not (from and to) then refuse(where, bad) end
        set[to] = true
        while from ~= to do set[from] = true; from = from % 7 + 1 end
    end
    return set
end

local function whole(where, key, v, from, to)
    if type(v) ~= "number" or v % 1 ~= 0 or v < from or v > to then
        refuse(where, ("%s must be a whole number from %d to %d"):format(key, from, to))
    end
    return v
end

-- What a reminder does when it appears: { flash = times, blink = times,
-- brightness = % }, or nil for nothing.
local function alert(name, t)
    if t == nil then return nil end
    local where = name .. " alert"
    if type(t) ~= "table" then refuse(where, 'must be an object like {"flash": 3, "blink": 3}') end
    check_keys(where, t, ALERT_KEYS)
    local a = { flash = whole(where, "flash", t.flash or 0, 0, M.MAX_TIMES), blink = whole(where, "blink", t.blink or 0, 0, M.MAX_TIMES) }
    if t.brightness ~= nil and t.blink == nil then refuse(where, "brightness needs blink") end
    a.brightness = whole(where, "brightness", t.brightness or 100, M.MIN_BRIGHT, 100)
    return a.flash + a.blink > 0 and a or nil
end

-- A look: { face = id, clock = "full"|"left"|"right", line = "top"|...,
-- cover = true|false }, each nil if the plan doesn't say.
local function look(where, t, allowed)
    if type(t) ~= "table" then refuse(where, 'must be an object like {"face": "serif", "clock": "left"}') end
    check_keys(where, t, allowed)
    local l = { clock = t.clock, line = t.line, cover = t.cover }
    if t.face ~= nil then
        l.face = M.FACES[t.face]
        if not l.face then refuse(where, ('there is no face "%s"'):format(tostring(t.face))) end
    end
    if t.clock ~= nil and not LINE_FOR[t.clock] then refuse(where, 'clock must be "full", "left" or "right"') end
    if t.line ~= nil and not LINES[t.line] then refuse(where, 'line must be "top", "bottom", "left", "right" or "off"') end
    if (t.line == "left" or t.line == "right") and t.line ~= LINE_FOR[t.clock] then
        refuse(where, ('line "%s" needs clock "%s"'):format(t.line, LINE_FOR[t.line]))
    end
    if t.cover ~= nil and type(t.cover) ~= "boolean" then refuse(where, "cover must be true or false") end
    if t.cover and t.clock == "full" then refuse(where, 'cover needs clock "left" or "right"') end
    return l
end

local function check_list(where, t, most)
    local n = 0
    for _ in pairs(type(t) == "table" and t or { x = 1 }) do n = n + 1 end
    if type(t) ~= "table" or n ~= #t then refuse(where, "must be a list") end
    if n > most then refuse(where, ("more than %d"):format(most)) end
end

-- from, to and days of a window, added to `into`.
local function window(at, v, into)
    into.from, into.to, into.days = minutes(at, "from", v.from), minutes(at, "to", v.to), weekdays(at, v.days)
    if into.from == into.to then refuse(at, "from and to are the same") end
    if into.to < into.from then into.to = into.to + 24 * 60 end   -- runs past 4 am
    return into
end

-- Windows with their own look, in order: the first that fits counts.
local function looks(where, t)
    check_list(where, t, M.MAX_LOOKS)
    local out = {}
    for i, v in ipairs(t) do
        local at = where .. " " .. i
        out[i] = window(at, v, look(at, v, WINDOW_KEYS))
    end
    return out
end

-- Windows in which the clock sits in a TRMNL picture.
local function grids(where, t)
    check_list(where, t, M.MAX_GRIDS)
    local out = {}
    for i, v in ipairs(t) do
        local at = where .. " " .. i
        if type(v) ~= "table" then refuse(at, "must be an object") end
        check_keys(at, v, GRID_KEYS)
        out[i] = window(at, v, {})
    end
    return out
end

-- When to go online: "07:50", or every so many minutes from one time to another.
local function fetches(where, t)
    check_list(where, t, M.MAX_FETCH)
    local out = {}
    for i, v in ipairs(t) do
        local at = where .. " " .. i
        if type(v) == "table" then
            check_keys(at, v, REPEAT_KEYS)
            local f = { from = minutes(at, "from", v.from), to = minutes(at, "to", v.to), days = weekdays(at, v.days),
                every = whole(at, "every", v.every, M.MIN_EVERY, M.MAX_EVERY) }
            if f.to <= f.from then refuse(at, "to must be later than from (a day ends at 4 am)") end
            out[i] = f
        else
            local m = minutes(at, nil, v)
            out[i] = { from = m, to = m, every = 1 }
        end
    end
    -- Said here, or the clock would leave out the later ones without a word.
    for wday = 1, 7 do
        local seen, n = {}, 0
        for _, f in ipairs(out) do
            if not f.days or f.days[wday] then
                for m = f.from, f.to, f.every do
                    if not seen[m] then seen[m] = true; n = n + 1 end
                end
            end
        end
        if n > M.MAX_FETCH then refuse(where, ("more than %d times in a day"):format(M.MAX_FETCH)) end
    end
    return out
end

local function item(name, t)
    local it = {
        at = minutes(name, "at", t.at),
        text = text(name, "text", t.text),
        days = weekdays(name, t.days),
    }
    if t["until"] ~= nil then
        it.ends = minutes(name, "until", t["until"])
        if it.ends <= it.at then refuse(name, "until must be later than at (a day ends at 4 am)") end
    end
    local r = t.remind
    if r ~= nil then
        if type(r) ~= "table" then refuse(name, "remind must be an object") end
        check_keys(name .. " remind", r, REMIND_KEYS)
        it.remind = {
            before = whole(name, "remind: before", r.before, 1, M.MAX_BEFORE),
            text = text(name, "remind: text", r.text),
            alert = alert(name, r.alert),
        }
    end
    return it
end

local function check_named(where, t)
    if type(t) ~= "table" then refuse(where, "items is missing") end
    for name, v in pairs(t) do
        if type(name) ~= "string" then refuse(where, "every item needs a name") end
        if type(v) ~= "table" then refuse(name, "must be an object") end
    end
end

local function check_count(where, set)
    local n = 0
    for _ in pairs(set) do n = n + 1 end
    if n > M.MAX_ITEMS then refuse(where, ("more than %d items"):format(M.MAX_ITEMS)) end
end

-- The items of one changed date: the normal ones with its changes on top.
local function dated_items(date, normal, changes)
    local out = {}
    for name, t in pairs(normal) do out[name] = item(name, t) end
    for name, change in pairs(changes) do
        local where = date .. " " .. name
        check_keys(where, change, DATED_KEYS)
        if boolean(where, "off", change.off) then
            out[name] = nil
        else
            local merged = {}
            for k, v in pairs(normal[name] or {}) do merged[k] = v end
            for k, v in pairs(change) do merged[k] = v end
            out[name] = item(where, merged)
            out[name].days = nil   -- named for this date: it runs, whatever the weekday
        end
    end
    check_count(date, out)
    return out
end

local function check_date(date)
    local y, m, d = tostring(date):match("^(%d%d%d%d)%-(%d%d)%-(%d%d)$")
    if y and os.date("%Y-%m-%d", os.time{ year = tonumber(y), month = tonumber(m), day = tonumber(d), hour = 12 }) == date then return end
    refuse(tostring(date), "is not a date like 2026-12-16")
end

local function check(t, bytes)
    if bytes > M.MAX_BYTES then refuse("plan", "bigger than 5 kB") end
    if type(t) ~= "table" then refuse("plan", "must be an object") end
    check_keys("plan", t, PLAN_KEYS)
    if t.v ~= 1 then refuse("v", "must be 1") end
    check_named("plan", t.items)
    local plan = { items = {}, dates = {}, looks = {}, date_looks = {}, date_grid = {}, date_fetch = {} }
    if t.look ~= nil then plan.look = look("look", t.look, LOOK_KEYS) end
    if t.looks ~= nil then plan.looks = looks("looks", t.looks) end
    if t.grid ~= nil then plan.grid = grids("grid", t.grid) end
    if t.fetch ~= nil then plan.fetch = fetches("fetch", t.fetch) end
    for name, v in pairs(t.items) do
        check_keys(name, v, ITEM_KEYS)
        plan.items[name] = item(name, v)
    end
    check_count("plan", plan.items)
    if t.dates ~= nil and type(t.dates) ~= "table" then refuse("dates", "must be an object") end
    for date, v in pairs(t.dates or {}) do
        check_date(date)
        if type(v) ~= "table" then refuse(date, "must be an object") end
        check_keys(date, v, DATE_KEYS)
        if v.items ~= nil then
            check_named(date, v.items)
            plan.dates[date] = dated_items(date, t.items, v.items)
        end
        plan.date_looks[date] = {
            look = v.look ~= nil and look(date .. " look", v.look, LOOK_KEYS) or nil,
            looks = v.looks ~= nil and looks(date .. " looks", v.looks) or nil,
        }
        if v.grid ~= nil then plan.date_grid[date] = grids(date .. " grid", v.grid) end
        if v.fetch ~= nil then plan.date_fetch[date] = fetches(date .. " fetch", v.fetch) end
    end
    return plan
end

-- t: the decoded plan file; bytes: its size. Returns the checked plan, or
-- nil and the reason it was refused.
function M.check(t, bytes)
    local ok, res = pcall(check, t, bytes)
    if ok then return res end
    if type(res) == "table" and res.plan_error then return nil, res.plan_error end
    return nil, "plan: " .. tostring(res)
end

local EMPTY = assert(M.check({ v = 1, items = {} }, 0))

-- The plan together with hours for the TRMNL screen (see with_screen): a
-- window on every day the plan has no grid for. `plan` may be nil; nil if there
-- are no hours either.
function M.with_hours(plan, from, to)
    local function hour(h) return type(h) == "number" and h % 1 == 0 and h >= 0 and h <= 23 end
    if not (hour(from) and hour(to)) or from == to then return plan end
    local w = window("hours", { from = ("%02d:00"):format(from), to = ("%02d:00"):format(to) }, { kind = "hours" })
    return setmetatable({ hours = { w } }, { __index = plan or EMPTY })
end

-- The plan with the TRMNL screen switched on in the menu: from the end of the
-- quiet hours to their start. Without quiet hours (the same hour twice, or
-- damaged ones) all day, from 4 am to 4 am.
function M.with_screen(plan, quiet_from, quiet_to)
    local function hour(h) return type(h) == "number" and h % 1 == 0 and h >= 0 and h <= 23 end
    if hour(quiet_from) and hour(quiet_to) and quiet_from ~= quiet_to then return M.with_hours(plan, quiet_to, quiet_from) end
    local w = { from = M.DAY_START * 60, to = (24 + M.DAY_START) * 60, kind = "hours" }
    return setmetatable({ hours = { w } }, { __index = plan or EMPTY })
end

-- The plan day `now` belongs to, as "YYYY-MM-DD".
function M.day_of(now)
    local t = os.date("*t", now)
    if t.hour < M.DAY_START then t = os.date("*t", os.time{ year = t.year, month = t.month, day = t.day - 1, hour = 12 }) end
    return ("%04d-%02d-%02d"):format(t.year, t.month, t.day)
end

-- minute -> epoch, for one plan day. os.time sorts out minute 1470 (00:30 the
-- next day), month ends and clock changes.
local function day_time(date)
    local y, m, d = date:match("(%d+)-(%d+)-(%d+)")
    y, m, d = tonumber(y), tonumber(m), tonumber(d)
    return function(min) return os.time{ year = y, month = m, day = d, hour = 0, min = min, sec = 0 } end
end

-- The plan day n days after `date` (or before, if negative).
function M.day_after(date, n) return M.day_of(day_time(date)((n * 24 + 12) * 60)) end

-- When a plan day starts and ends.
function M.day_span(date) return day_time(date)(M.DAY_START * 60), day_time(date)((24 + M.DAY_START) * 60) end

-- The windows that can cover `now`: this plan day's, then those of the day
-- before (one may still be running), as { w, from, to } with real times.
-- list_of(date) gives a day's windows.
local function windows(list_of, now)
    local today = M.day_of(now)
    local out = {}
    for _, date in ipairs({ today, M.day_after(today, -1) }) do
        local time = day_time(date)
        local wday = os.date("*t", time(12 * 60)).wday
        for _, w in ipairs(list_of(date)) do
            if not w.days or w.days[wday] then out[#out + 1] = { w = w, from = time(w.from), to = time(w.to) } end
        end
    end
    return out
end

local function changes(list)
    local out = {}
    for _, w in ipairs(list) do out[#out + 1] = w.from; out[#out + 1] = w.to end
    return out
end

local function look_windows(plan, now)
    return windows(function(date) return (plan.date_looks[date] or {}).looks or plan.looks end, now)
end

-- Does the list itself say when the screen shows on the plan day of `now`? Then
-- the hours in the menu don't count, also if it says never (an empty list).
function M.sets_grid(plan, now) return (plan.date_grid[M.day_of(now)] or plan.grid) ~= nil end

function M.grid_windows(plan, now)
    return windows(function(date) return plan.date_grid[date] or plan.grid or plan.hours or {} end, now)
end

-- Does a grid window cover a moment from `now` up to (not including) `till`?
-- kind: only "plan" (the plan's own) or "hours" (from the menu, see with_hours).
function M.grid_between(plan, now, till, kind)
    for _, w in ipairs(M.grid_windows(plan, now)) do
        if w.from < till and w.to > now and (not kind or kind == (w.w.kind or "plan")) then return true end
    end
    return false
end

function M.grid_on(plan, now) return M.grid_between(plan, now, now + 1) end

-- "plan", "hours" or nil: whose window it is now.
function M.grid_at(plan, now)
    return M.grid_between(plan, now, now + 1, "plan") and "plan" or M.grid_on(plan, now) and "hours" or nil
end

-- The times around `now` at which a grid window starts or ends.
function M.grid_changes(plan, now) return changes(M.grid_windows(plan, now)) end

-- The times the plan wants to go online on one plan day, as real times and not
-- sorted; nil if it doesn't say.
function M.fetch_times(plan, date)
    local list = plan.date_fetch[date] or plan.fetch
    if not list then return nil end
    local time = day_time(date)
    local wday = os.date("*t", time(12 * 60)).wday
    local out = {}
    for _, f in ipairs(list) do
        if not f.days or f.days[wday] then
            for m = f.from, f.to, f.every do out[#out + 1] = time(m) end
        end
    end
    return out
end

-- How the clock looks now: { face = id or nil (the one picked on the device),
-- clock = "full"|"left"|"right", line = "bottom"|"top"|"left"|"right"|"off",
-- cover = true to show the book's cover beside the clock, or nil,
-- without = the look if there is no cover and the clock only made room for it }
function M.look(plan, now)
    local face, clock, line, cover, room = nil, "full", nil, nil, nil
    local function lay(l)
        if not l then return end
        face, clock, line = l.face or face, l.clock or clock, l.line or line
        if l.cover ~= nil then cover = l.cover or nil end
        if l.cover ~= nil or l.clock then room = l.cover and not l.clock end   -- a full-screen clock makes room
    end
    lay(plan.look)
    lay((plan.date_looks[M.day_of(now)] or {}).look)
    for _, w in ipairs(look_windows(plan, now)) do
        if now >= w.from and now < w.to then lay(w.w); break end
    end
    local function at(where)
        local l = line
        -- Not said, or a side that fits another clock place: where it goes by itself.
        if not l or (LINE_FOR[l] and l ~= LINE_FOR[where]) then l = LINE_FOR[where] end
        return { face = face, clock = where, line = l }
    end
    if not cover or clock == "full" and not room then return at(clock) end
    local out = at(clock == "full" and "left" or clock)
    out.cover = true
    if clock == "full" then out.without = at("full") end
    return out
end

-- The times around `now` at which a window starts or ends.
function M.look_changes(plan, now) return changes(look_windows(plan, now)) end

-- One plan day's items in order, with real times:
-- { name, at, ends = nil|time, text, remind = nil|{ at, ends, text, alert } }
function M.day_items(plan, date)
    local time = day_time(date)
    local wday = os.date("*t", time(12 * 60)).wday
    local out = {}
    for name, it in pairs(plan.dates[date] or plan.items) do
        if not it.days or it.days[wday] then
            local e = { name = name, at = time(it.at), ends = it.ends and time(it.ends), text = it.text }
            local r = it.remind
            if r then
                local from = e.at - r.before * 60
                e.remind = { at = from, ends = math.min(e.at, from + M.MAX_SHOW), text = r.text, alert = r.alert }
            end
            out[#out + 1] = e
        end
    end
    table.sort(out, function(a, b) if a.at ~= b.at then return a.at < b.at end return a.name < b.name end)
    return out
end

return M
