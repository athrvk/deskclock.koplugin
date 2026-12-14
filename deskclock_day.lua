--[[
My day: what the clock shows right now, worked out from a checked plan
(deskclock_plan.lua). Pure: no files, no screen, no settings.

`st` is the day's memory, { day, dismissed = { [key] = true }, alerted =
{ [key] = true }, alerts = n }; main.lua keeps it in the clock's settings. A
reminder's key holds its start time, so a moved event reminds again.

opts = { quiet_from, quiet_to (hours), flash, blink = allowed, notice = bool }
]]

local logic = require("deskclock_logic")
local Plan = require("deskclock_plan")

local M = {}

M.MAX_ALERTS = 4     -- a day
M.NOTICE = "New list has a mistake"
M.FACE_H = 0.84     -- the part of the height left for the face by a line above or below it

local function quiet(now, opts)
    return opts.quiet_from ~= opts.quiet_to and logic.in_hours(now, opts.quiet_from, opts.quiet_to)
end

-- The saved memory if it is today's, otherwise a fresh one.
function M.state(saved, now)
    local day = Plan.day_of(now)
    if type(saved) == "table" and saved.day == day and type(saved.dismissed) == "table"
        and type(saved.alerted) == "table" and type(saved.alerts) == "number" then
        return saved
    end
    return { day = day, dismissed = {}, alerted = {}, alerts = 0 }
end

local function key_of(it) return it.name .. "@" .. it.remind.at end

-- The alert a reminder still has to give, without what is switched off. One that
-- appeared in quiet hours gives none, also not late, when they end.
local function alert(r, key, st, now, opts)
    local a = r.alert
    if not a or st.alerted[key] or st.alerts >= M.MAX_ALERTS or quiet(now, opts) or quiet(r.at, opts) then return nil end
    local flash, blink = opts.flash and a.flash or 0, opts.blink and a.blink or 0
    return flash + blink > 0 and { flash = flash, blink = blink, brightness = a.brightness } or nil
end

local function reminder(items, st, now, opts)
    for _, it in ipairs(items) do   -- in order, so the soonest event comes first
        local r = it.remind
        if r and now >= r.at and now < r.ends and not st.dismissed[key_of(it)] then
            local key = key_of(it)
            local min = tostring(math.ceil((it.at - now) / 60))
            return {
                key = key,
                text = (r.text:gsub("{min}", min)),
                alert = alert(r, key, st, now, opts),
            }
        end
    end
    return nil
end

-- "Run 6:10" (what's next), or "Work until 6:00" while an item with an end
-- lasts and nothing else starts before that end.
local function line(items, now)
    local running, nxt
    for _, it in ipairs(items) do
        if it.at > now then nxt = it; break end
        if it.ends and it.ends > now then running = it end   -- the newest one wins
    end
    if running and not (nxt and nxt.at < running.ends) then
        return { label = running.text .. " until", time = running.ends }
    end
    return nxt and { label = nxt.text, time = nxt.at } or nil
end

-- { reminder = nil|{ key, text, alert }, line = nil|{ label, time = nil|epoch } }
function M.view(plan, st, now, opts)
    local items = Plan.day_items(plan, Plan.day_of(now))
    local l
    if not quiet(now, opts) then
        if opts.notice then l = { label = M.NOTICE } else l = line(items, now) end
    end
    return { reminder = reminder(items, st, now, opts), line = l }
end

-- The next moment the clock's look changes, or nil.
local function next_of(times, now)
    local best
    for _, t in ipairs(times) do if t > now and (not best or t < best) then best = t end end
    return best
end
function M.next_look(plan, now) return next_of(Plan.look_changes(plan, now), now) end
-- ... and at which a TRMNL picture appears or goes.
function M.next_grid(plan, now) return next_of(Plan.grid_changes(plan, now), now) end

-- Where the face and the line (or a reminder's text) go on a W x H screen:
-- { face = { x, y, w, h }, text = nil|{ x, y, w, h, side = beside the face } }.
-- An upright screen is too narrow for two halves: the face gets the width.
-- box: the clock's place in a TRMNL picture; everything then goes in there.
function M.areas(look, W, H, reminding, box)
    if box then
        local h = look and look.line == "off" and box.h or math.floor(box.h * M.FACE_H)
        return { face = { x = box.x, y = box.y, w = box.w, h = h },
            text = h < box.h and { x = box.x, y = box.y + h, w = box.w, h = box.h - h } or nil }
    end
    local clock, line = look and look.clock or "full", look and look.line or "bottom"
    if W < H then
        clock = "full"
        if line == "left" or line == "right" then line = "bottom" end
    end
    local side = clock ~= "full"
    if line == "off" and reminding then line = side and "side" or "bottom" end
    local face = { x = 0, y = 0, w = W, h = H }
    local text
    if side then
        face.w = math.floor(W / 2)
        if clock == "right" then face.x = W - face.w end
    end
    if line == "top" or line == "bottom" then
        face.h = math.floor(H * M.FACE_H)
        text = { x = 0, y = face.h, w = W, h = H - face.h }
        if line == "top" then face.y, text.y = text.h, 0 end
    elseif line ~= "off" then
        text = { x = clock == "left" and face.w or 0, y = 0, w = W - face.w, h = H, side = true }
    end
    return { face = face, text = text }
end

function M.dismiss(st, key) st.dismissed[key] = true end

function M.mark_alerted(st, key)
    st.alerted[key] = true
    st.alerts = st.alerts + 1
end

-- "6:10" or "18:10" (the line has no room for AM/PM).
function M.clock_hm(t, twelve)
    local hh, mm = logic.clock_parts(t, twelve)
    return hh .. ":" .. mm
end

-- The next moment the view can change by itself (not counting a reminder's
-- minutes), so a thinned-out night can't sleep through it. nil if none.
function M.next_change(plan, _st, now, opts)
    local best
    local function consider(t) if t and t > now and (not best or t < best) then best = t end end
    for _, it in ipairs(Plan.day_items(plan, Plan.day_of(now))) do
        consider(it.at); consider(it.ends)
        if it.remind then consider(it.remind.at); consider(it.remind.ends) end
    end
    if opts.quiet_from ~= opts.quiet_to then
        local d = os.date("*t", now)
        for day = 0, 1 do
            for _, h in ipairs({ opts.quiet_from, opts.quiet_to }) do
                consider(os.time{ year = d.year, month = d.month, day = d.day + day, hour = h })
            end
        end
    end
    return best
end

return M
