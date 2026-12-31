--[[
My day: when the clock goes online to look for a new plan. Pure: no Wi-Fi here
(see deskclock_online.lua). The plan names the times; the limits below always
win, so no plan can drain the battery or lock itself out.

`st` is the memory, kept in the clock's settings: { day, checks = today's,
last = the last one's minute, again = when a failed one gets its second try,
second = that was the second try, fails = in a row, ok_at = last success }.

opts = { quiet_from, quiet_to (hours), low = battery low and not charging,
pictures_only = there's no address to get a plan from, pictures = there's a server
to get pictures from, upright = no pictures now: the Kindle stands upright and the
server has no entry for that }

Without a plan's address only a TRMNL picture is fetched: then, unless a plan
file names times, shortly before each window for one and every half hour in it.
The TRMNL screen switched on in the menu always gets such checks, next to the
plan's own times.

A check costs about as much battery as 15 minutes of clock. So while the server
stays away (switched off, or the Kindle is somewhere else) there are fewer, until
one works, or "Sync" does.
]]

local logic = require("deskclock_logic")
local Plan = require("deskclock_plan")

local M = {}

M.USUAL = { "07:50", "12:30", "16:50", "20:30" }   -- if the plan doesn't say
M.MIN_GAP = 15 * 60
M.MAX_A_DAY = 24     -- with second tries; the plan itself has at most 24 times
M.AGAIN = 5 * 60       -- a failed check gets one more try after this
M.AWAY = 4             -- so many failures in a row (two checks with their second tries): the server is away
M.AWAY_GAP = 3 * 3600  -- then planned times sooner than this after the last check are left out; no second tries
M.BEFORE = 10 * 60     -- a picture is fetched this long before its window

local USUAL = assert(Plan.check({ v = 1, items = {}, fetch = M.USUAL }, 0))

local function quiet(t, opts) return logic.in_hours(t, opts.quiet_from, opts.quiet_to) end

-- When to fetch pictures on a plan day. A window that runs past 4 am counts as
-- two, because a picture is only good for the day it was fetched on.
-- kind: only windows of that kind (see Plan.grid_between). others: the day's other checks.
local function picture_times(plan, date, opts, kind, others)
    if opts.upright then return {} end   -- the screen doesn't show then
    local parts, length, first, last = {}, 0, Plan.day_span(date)
    for _, w in ipairs(Plan.grid_windows(plan, first)) do
        local t, to = math.max(w.from - M.BEFORE, first), math.min(w.to, last)
        if kind and w.w.kind ~= kind then to = t end
        while t < to and quiet(t, opts) do t = t + 10 * 60 end   -- starts in quiet hours: when they end
        if t < to then parts[#parts + 1] = { t, to }; length = length + to - t end
    end
    local out, every = {}, length / 1800 + others > 22 and 3600 or 1800   -- every half hour, the day's 24 wouldn't last
    for _, p in ipairs(parts) do for t = p[1], p[2] - 1, every do out[#out + 1] = t end end
    return out
end

-- A plan day's check times, sorted. At least one: a bad plan can be repaired.
-- (Not if there's no plan to fetch: then maybe none.) The second result says
-- they are only for pictures.
function M.times(plan, date, opts)
    local all = plan and Plan.fetch_times(plan, date)
    local pictures = not all and opts.pictures_only
    if not all then all = pictures and (plan and picture_times(plan, date, opts, nil, 0) or {}) or Plan.fetch_times(USUAL, date) end
    table.sort(all)
    local out = {}
    for _, t in ipairs(all) do
        if not quiet(t, opts) and (#out == 0 or t - out[#out] >= M.MIN_GAP) then out[#out + 1] = t end
    end
    if #out == 0 and not opts.pictures_only then
        local t = Plan.fetch_times(USUAL, date)[1]   -- in quiet hours: the first hour after them
        while quiet(t, opts) do t = t + 3600 end
        out[1] = t
    end
    if plan and not pictures and (opts.pictures or opts.pictures_only) then   -- the others stay exact
        local function free(t)
            for _, o in ipairs(out) do if math.abs(t - o) < M.MIN_GAP then return false end end
            return not quiet(t, opts) and #out < M.MAX_A_DAY
        end
        for _, t in ipairs(picture_times(plan, date, opts, "hours", #out)) do
            if free(t) then out[#out + 1] = t end
        end
        table.sort(out)
    end
    return out, pictures
end

local function memory(st, now)
    if type(st) ~= "table" or type(st.day) ~= "string" or type(st.checks) ~= "number" then st = {} end
    local day = Plan.day_of(now)
    local function time(v) return type(v) == "number" and v <= now and v or nil end
    return {
        day = day, checks = st.day == day and st.checks or 0, last = time(st.last), second = st.second == true,
        again = st.day == day and type(st.again) == "number" and st.again or nil,
        fails = type(st.fails) == "number" and st.fails or 0, ok_at = time(st.ok_at),
    }
end

-- The next check's time. One that is past is due now: it was missed while the
-- clock was closed. Those of an earlier day are not made up for, nor is a
-- picture whose window is over. nil if there's nothing to go online for.
function M.next(plan, st, now, opts)
    st = memory(st, now)
    local last = st.last or 0
    local away = st.fails >= M.AWAY and last + M.AWAY_GAP or 0
    local function ahead(t) return math.max(t, last + M.MIN_GAP) end
    if st.checks < (opts.low and 1 or M.MAX_A_DAY) then
        local best = not opts.low and st.again or nil
        if best and quiet(math.max(best, now), opts) then best = nil end
        local times, pictures = M.times(plan, st.day, opts)
        local late = not quiet(now, opts) and (not pictures or plan and Plan.grid_between(plan, now, now + M.BEFORE))
        for _, t in ipairs(times) do
            if t > last and t >= away and (t > now or late) then
                best = math.min(best or math.huge, ahead(t))
                break
            end
        end
        if best then return best end
    end
    local times = M.times(plan, Plan.day_after(st.day, 1), opts)
    for _, t in ipairs(times) do if t >= away then return ahead(t) end end
    return times[1] and ahead(times[1])
end

-- Why there's no check left today: "limit", "low" (the battery), or nil.
function M.paused(st, now, opts)
    local checks = memory(st, now).checks
    return checks >= M.MAX_A_DAY and "limit" or opts.low and checks >= 1 and "low" or nil
end

-- A check starts. Saved before anything goes out, so a crash in the middle can't
-- make the clock try again and again. Returns the new memory.
function M.began(st, now)
    st = memory(st, now)
    st.second = st.again ~= nil and st.again <= now
    st.checks, st.last, st.again = st.checks + 1, now - now % 60, nil
    return st
end

-- A check asked for on the clock. It counts toward the day's limit and nothing
-- else: if it fails, the planned ones go on as before.
function M.by_hand(st, now)
    st = memory(st, now)
    st.checks = st.checks + 1
    return st
end

-- ok = nil: it was cut short, which says nothing about the server.
-- final: the server answered, so there's no second try. It still counts as a
-- failure: a server with nothing for the clock isn't asked as often either.
function M.ended(st, now, ok, final)
    st = memory(st, now)
    if ok then
        st.fails, st.ok_at = 0, now
    else
        if ok == false then st.fails = st.fails + 1 end
        local away = ok == false and st.fails >= M.AWAY
        if not (st.second or final or away) then st.again = (st.last or now) + M.AGAIN end
    end
    return st
end

return M
