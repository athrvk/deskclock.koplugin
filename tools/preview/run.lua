-- usage (from the plugin folder, via render.py):
--   DC_METRICS=metrics.lua luajit tools/preview/run.lua OUTDIR FACE_IDS TIMES [date] [12h]
--   FACE_IDS: comma list or "all";  TIMES: comma list of HH:MM
local here = debug.getinfo(1, "S").source:match("^@(.*)/[^/]*$") or "."
package.path = here .. "/?.lua;" .. here .. "/../../?.lua;" .. package.path
local mock = require("mock")
local D = require("deskclock_draw")
local logic = require("deskclock_logic")

local outdir, ids, times, opt1, opt2 = arg[1], arg[2] or "all", arg[3] or "10:08,21:45", arg[4], arg[5]
local show_date = opt1 == "date" or opt2 == "date"
local twelve = opt1 == "12h" or opt2 == "12h"
-- optional "loc=LAT,LON" (any position): real sun times on the sun faces
local loc
for _, o in ipairs({ arg[4] or "", arg[5] or "", arg[6] or "" }) do
    local la, lo = o:match("^loc=(%-?[%d%.]+),(%-?[%d%.]+)$")
    if la then loc = { lat = tonumber(la), lon = tonumber(lo) } end
end
local W, H = 1236, 1648
-- optional "land": landscape screen (the Kindle rotated)
for _, o in ipairs({ arg[4] or "", arg[5] or "", arg[6] or "", arg[7] or "" }) do
    if o == "land" then W, H = H, W end
end
-- optional, any position: "size=WxH" (a TRMNL box); "font=fonts/X.ttf" (a font the
-- user picked); "batt=72", "batt=72+" (charging), "batt=none" (shown, not known)
local font, show_battery, battery
for i = 4, #arg do
    local w, h = arg[i]:match("^size=(%d+)x(%d+)$")
    if w then W, H = tonumber(w), tonumber(h) end
    font = arg[i]:match("^font=(.+)$") or font
    local b, plus = arg[i]:match("^batt=(%w+)(%+?)$")
    if b then
        show_battery = true
        battery = tonumber(b) and { pct = tonumber(b), charging = plus == "+" } or nil
    end
end

-- made-up data for the faces that show some; "bare": none of it is available
local KINDS = { "clear", "partly", "overcast", "fog", "drizzle", "rain", "snow", "storm" }
local fake = {
    reading = function() return { percent = 68, streak = 12 } end,
    weather = function(now)
        local h = math.floor(now / 3600)
        return (h * 7) % 55 - 15, KINDS[h % #KINDS + 1]
    end,
}
for _, o in ipairs({ arg[4] or "", arg[5] or "", arg[6] or "", arg[7] or "" }) do
    if o == "bare" then fake = {} end
    local k = o:match("^sky=(%a+)$")
    if k then fake.weather = function() return 31, k end end
end

local faces = {}
for _, mod in ipairs({ "deskclock_faces_dials", "deskclock_faces_type", "deskclock_faces_ambient" }) do
    local ok, list = pcall(require, mod)
    if ok then
        for _, f in ipairs(list) do faces[#faces + 1] = f end
    elseif not tostring(list):find("not found") then
        io.stderr:write("LOAD ERROR ", mod, ": ", tostring(list), "\n")
    end
end

-- The Digits faces live in deskclock_screen.lua: stub the KOReader UI modules
-- it needs, and wrap each face in a paint(bb, ctx) like the module faces.
do
    local function stub(name, v) if package.loaded[name] == nil then package.loaded[name] = v end end
    stub("device", { screen = { getWidth = function() return W end, getHeight = function() return H end } })
    stub("ui/geometry", { new = function(_, o) return o end })
    stub("ui/gesturerange", { new = function(_, o) return o end })
    stub("ui/uimanager", {})
    local IC = {}
    function IC.extend(base, o) o = o or {}; o.__index = o; return setmetatable(o, { __index = base }) end
    stub("ui/widget/container/inputcontainer", IC)
    local ok, CS = pcall(require, "deskclock_screen")
    if ok then
        for _, f in ipairs(CS.FACES) do
            if f.layout ~= "module" then
                local face = f
                face.paint = function(bb, ctx)
                    local scr = setmetatable({ W = ctx.W, H = ctx.H, cache = {},
                        controller = { twelveHour = function() return ctx.twelve end,
                            showBattery = function() return ctx.show_battery end, battery = function() return ctx.battery end } }, { __index = CS })
                    scr:paintClock(bb, scr:layout(face, ctx.show_date, ctx.font), face, ctx.now)
                end
                faces[#faces + 1] = face
            end
        end
        -- Countdown screens (timer / focus), drawn with a Digits face:
        -- ids countdown_focus, countdown_paused, countdown_break, countdown_timer.
        local states = {
            focus = function(now) local t = logic.new_timer(); logic.focus_start(t, now - 7 * 60); return t end,
            paused = function(now) local t = logic.new_timer(); logic.focus_start(t, now - 7 * 60); logic.focus_toggle_pause(t, now); return t end,
            ["break"] = function(now) local t = logic.new_timer(); logic.focus_start(t, now - 27 * 60); logic.timer_check(t, now - 2 * 60 + 1); return t end,
            timer = function(now) local t = logic.new_timer(); logic.timer_start(t, now - 3 * 60, 10); return t end,
        }
        for _, name in ipairs({ "focus", "paused", "break", "timer" }) do
            faces[#faces + 1] = { id = "countdown_" .. name, name = "Countdown " .. name, paint = function(bb, ctx)
                local face_id = os.getenv("DC_FACE") or "classic_stack"
                local ctl = { timer = states[name](ctx.now) }
                function ctl.now() return ctx.now end
                function ctl.faceId() return face_id end
                function ctl.showDate() return false end
                function ctl.showBattery() return false end
                function ctl.fontOverride() return nil end
                function ctl.controlsVisible() return false end
                function ctl.twelveHour() return ctx.twelve end
                function ctl.location() return nil end
                function ctl.dayView() return nil end
                local scr = setmetatable({ controller = ctl }, { __index = CS })
                scr:init()
                scr:paintUnsafe(bb, 0, 0)
            end }
        end
        -- My day screens, drawn with the face in DC_FACE (not part of "all"):
        -- ids myday_calm, myday_reminder, myday_long (40 characters).
        local views = {
            calm = function(now) return { line = { label = "Supper", time = now + 2 * 3600 } } end,
            reminder = function() return { reminder = { key = "x", text = "Pack up. Run in 20 min" } } end,
            long = function(now) return { line = { label = "Water the plants and the long tall hedge", time = now + 2 * 3600 } } end,
        }
        for _, name in ipairs({ "calm", "reminder", "long" }) do
            faces[#faces + 1] = { id = "myday_" .. name, name = "My day " .. name, extra = true, paint = function(bb, ctx)
                local ctl = { timer = logic.new_timer() }
                function ctl.now() return ctx.now end
                function ctl.faceId() return os.getenv("DC_FACE") or "classic" end
                function ctl.showDate() return ctx.show_date end
                function ctl.showBattery() return ctx.show_battery end
                function ctl.battery() return ctx.battery end
                function ctl.fontOverride() return nil end
                function ctl.controlsVisible() return false end
                function ctl.twelveHour() return ctx.twelve end
                function ctl.location() return nil end
                function ctl.dayView() return views[name](ctx.now) end
                local scr = setmetatable({ controller = ctl }, { __index = CS })
                scr:init()
                scr:paintUnsafe(bb, 0, 0)
            end }
        end
    else
        io.stderr:write("LOAD ERROR deskclock_screen: ", tostring(CS), "\n")
    end
end

local want = {}
for id in ids:gmatch("[^,]+") do want[id] = true end

if times ~= "sweep" then mock.mask_dir = outdir end
local failures = 0
for _, f in ipairs(faces) do
    if (want.all and not f.extra) or want[f.id] then
        local store = {}
        if times == "sweep" then
            -- every minute of a day (and a leap-day / year-end date): errors + timing only
            local worst, worst_at, n_err = 0, "", 0
            for _, day in ipairs({ { 2026, 12, 10 }, { 2028, 2, 29 }, { 2026, 12, 31 } }) do
                for minute = 0, 1439 do
                    local now = os.time{ year = day[1], month = day[2], day = day[3], hour = math.floor(minute / 60), min = minute % 60, sec = 0 }
                    for _, opt in ipairs({ { false, false }, { true, true } }) do
                        local ctx = { D = D, logic = logic, W = W, H = H, now = now, t = os.date("*t", now),
                            twelve = opt[1], show_date = opt[2], font = font, store = store, loc = loc,
                            show_battery = show_battery, battery = battery and { pct = minute % 100 + 1, charging = minute % 3 == 0 },
                reading = fake.reading, weather = fake.weather }
                        local t0 = os.clock()
                        local ok, err = xpcall(f.paint, debug.traceback, mock.new_bb(W, H), ctx)
                        local ms = (os.clock() - t0) * 1000
                        if ms > worst then worst, worst_at = ms, os.date("%Y-%m-%d %H:%M", now) end
                        if not ok then
                            n_err = n_err + 1
                            if n_err <= 3 then io.stderr:write("PAINT ERROR ", f.id, " ", os.date("%Y-%m-%d %H:%M", now), ": ", tostring(err), "\n") end
                        end
                        mock.discard()
                    end
                end
            end
            failures = failures + n_err
            print(("%s\tsweep\t%d errors\tworst %.1f ms at %s"):format(f.id, n_err, worst, worst_at))
        end
        for hhmm in (times == "sweep" and "" or times):gmatch("[^,]+") do
            local h, m = hhmm:match("(%d+):(%d+)")
            local now = os.time{ year = 2026, month = 12, day = 10, hour = tonumber(h), min = tonumber(m), sec = 0 }
            local bb = mock.new_bb(W, H)
            bb:paintRect(0, 0, W, H, mock.Blitbuffer.COLOR_WHITE)
            local ctx = { D = D, logic = logic, W = W, H = H, now = now, t = os.date("*t", now),
                twelve = twelve, show_date = show_date, font = font, store = store, loc = loc,
                show_battery = show_battery, battery = battery,
                reading = fake.reading, weather = fake.weather }
            local t0 = os.clock()
            local ok, err = xpcall(f.paint, debug.traceback, bb, ctx)
            local ms = (os.clock() - t0) * 1000
            if not ok then
                failures = failures + 1
                io.stderr:write("PAINT ERROR ", f.id, " ", hhmm, ": ", tostring(err), "\n")
            end
            mock.flush(("%s/%s_%s.ops"):format(outdir, f.id, hhmm:gsub(":", "")))
            print(("%s\t%s\t%s\t%.1f ms\t%s"):format(f.id, f.name or "?", hhmm, ms, ok and "ok" or "ERROR"))
        end
    end
end
mock.flush_need(outdir .. "/need.txt")
os.exit(failures == 0 and 0 or 1)
