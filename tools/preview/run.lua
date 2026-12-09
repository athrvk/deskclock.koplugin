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
local W, H = 1236, 1648

local faces = {}
for _, mod in ipairs({ "deskclock_faces_dials", "deskclock_faces_type", "deskclock_faces_ambient" }) do
    local ok, list = pcall(require, mod)
    if ok then
        for _, f in ipairs(list) do faces[#faces + 1] = f end
    elseif not tostring(list):find("not found") then
        io.stderr:write("LOAD ERROR ", mod, ": ", tostring(list), "\n")
    end
end

local want = {}
for id in ids:gmatch("[^,]+") do want[id] = true end

local failures = 0
for _, f in ipairs(faces) do
    if want.all or want[f.id] then
        local store = {}
        if times == "sweep" then
            -- every minute of a day (and a leap-day / year-end date): errors + timing only
            local worst, worst_at, n_err = 0, "", 0
            for _, day in ipairs({ { 2026, 12, 10 }, { 2028, 2, 29 }, { 2026, 12, 31 } }) do
                for minute = 0, 1439 do
                    local now = os.time{ year = day[1], month = day[2], day = day[3], hour = math.floor(minute / 60), min = minute % 60, sec = 0 }
                    for _, opt in ipairs({ { false, false }, { true, true } }) do
                        local ctx = { D = D, logic = logic, W = W, H = H, now = now, t = os.date("*t", now),
                            twelve = opt[1], show_date = opt[2], font = nil, store = store }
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
                twelve = twelve, show_date = show_date, font = nil, store = store }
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
os.exit(failures == 0 and 0 or 1)
