-- My day: checking a plan and listing one day's items (deskclock_plan.lua).
-- Run: cd tests && TZ=UTC luajit test_plan.lua
package.path = "./?.lua;../?.lua;" .. package.path
local F = require("myday_fixture")
local P = require("deskclock_plan")
local base, at = F.base, F.at

local pass, fail = 0, 0
local function eq(a, b, msg)
    if a == b then pass = pass + 1 else
        fail = fail + 1
        print(("FAIL %s: got %s, want %s"):format(msg, tostring(a), tostring(b)))
    end
end
local function names(list) local t = {}; for i, it in ipairs(list) do t[i] = it.name end; return table.concat(t, " ") end
local function items(change, date)
    local t = base(); if change then change(t) end
    local plan, err = P.check(t, 700)
    if not plan then error("plan refused: " .. tostring(err), 2) end
    return P.day_items(plan, date)
end

-- an ordinary Monday
local d = items(nil, "2026-12-14")
eq(names(d), "lunch run supper free tea sleep", "Monday")
eq(d[2].at, at("2026-12-14", "18:10"), "run at"); eq(d[2].text, "Run", "run text")
eq(d[2].remind.at, at("2026-12-14", "17:50"), "run reminder")
eq(d[2].remind.ends, at("2026-12-14", "18:10"), "reminder ends at the event")
local al = d[2].remind.alert; eq(("%d %d %d"):format(al.flash, al.blink, al.brightness), "3 2 80", "run's alert"); eq(d[6].remind.alert, nil, "sleep has none")
eq(d[4].ends, at("2026-12-14", "22:30"), "free time ends"); eq(d[1].ends, nil, "lunch has no end")
eq(d[6].at, at("2026-12-15", "00:30"), "lights out belongs to the evening before")
eq(d[6].remind.at, at("2026-12-15", "00:15"), "its reminder too")
eq(names(items(nil, "2026-12-13")), "lunch supper free tea sleep", "Sunday: no run")

-- one changed date
d = items(nil, "2026-12-16")
eq(names(d), "lunch run free tea sleep", "supper off, the rest stays")
eq(d[2].at, at("2026-12-16", "17:30"), "run moved"); eq(d[2].remind.at, at("2026-12-16", "17:10"), "reminder moved too")
eq(d[2].remind.text, "Pack up. Run in {min} min", "reminder text kept")
eq(names(items(function(t) t.dates = { ["2026-12-19"] = { items = { run = { at = "11:00" } } } } end, "2026-12-19")),
    "run lunch supper free tea sleep", "run named on a Saturday runs although days = mon-fri")
d = items(function(t) t.dates = { ["2026-12-14"] = { items = { call = { at = "15:00", text = "Call" } } } } end, "2026-12-14")
eq(names(d), "lunch call run supper free tea sleep", "a new item on one date")
eq(names(items(function(t) t.dates = { ["2026-12-14"] = { items = { call = { at = "15:00", text = "Call" } } } } end, "2026-12-15")),
    "lunch run supper free tea sleep", "and only on that date")
eq(names(items(function(t) t.dates = nil end, "2026-12-14")), "lunch run supper free tea sleep", "no dates at all")

-- which weekdays
local function runs(days)
    local s = ""
    for i = 13, 19 do   -- 2026-12-13 is a Sunday
        local n = names(items(function(t) t.items.run.days = days; t.dates = nil end, "2026-12-" .. i))
        s = s .. (n:find("run") and "x" or ".")
    end
    return s
end
eq(runs("mon-fri"), ".xxxxx.", "mon-fri"); eq(runs("sat,sun"), "x.....x", "sat,sun")
eq(runs("fri-mon"), "xx...xx", "a range that wraps"); eq(runs("tue, thu-fri"), "..x.xx.", "a mix, with a space")
eq(runs(nil), "xxxxxxx", "no days = every day")

-- day change at 04:00
eq(P.day_of(at("2026-12-15", "03:59")), "2026-12-14", "03:59 is still the evening before")
eq(P.day_of(at("2026-12-15", "04:00")), "2026-12-15", "04:00 is the new day")
eq(P.day_of(at("2027-01-01", "00:30")), "2026-12-31", "year end")
d = items(function(t) t.items.night = { at = "23:30", ["until"] = "01:00", text = "Night" } end, "2026-12-31")
eq(d[6].name .. " " .. d[6].ends, "night " .. at("2027-01-01", "01:00"), "until after midnight, at year end")

-- a long reminder shows for 30 minutes only
d = items(function(t) t.items.run.remind.before = 60 end, "2026-12-14")
eq(d[2].remind.at, at("2026-12-14", "17:10"), "60 min before"); eq(d[2].remind.ends - d[2].remind.at, 30 * 60, "shows 30 min")

-- same time: by name, so the order never changes
eq(names(items(function(t) t.items.b = { at = "12:45", text = "B" } end, "2026-12-14")):sub(1, 7), "b lunch", "ties by name")

-- refused plans: nil and a reason that names the culprit
local function refused(what, word, change, bytes)
    local t = base(); local r = change and change(t); if r ~= nil then t = r end
    local ok, plan, err = pcall(P.check, t, bytes or 700)
    eq(ok, true, what .. ": no Lua error " .. tostring(plan)); eq(ok and plan or nil, nil, what .. ": refused")
    eq(type(err) == "string" and err:find(word, 1, true) ~= nil, true, what .. ": reason names " .. word .. ", says " .. tostring(err))
end
for _, v in ipairs({ "25:00", "9:5", "12:60", "noon", 1245, "12:45 " }) do
    refused("at = " .. tostring(v), "lunch", function(t) t.items.lunch.at = v end)
end
refused("no at", "lunch", function(t) t.items.lunch.at = nil end)
refused("no text", "lunch", function(t) t.items.lunch.text = nil end)
refused("empty text", "lunch", function(t) t.items.lunch.text = "" end)
refused("line break in text", "lunch", function(t) t.items.lunch.text = "a\nb" end)
refused("41 characters", "lunch", function(t) t.items.lunch.text = ("x"):rep(41) end)
refused("misspelled key", "remnid", function(t) t.items.run.remnid = {} end)
refused("misspelled key in remind", "flsh", function(t) t.items.run.remind.flsh = true end)
refused("misspelled plan key", "itmes", function(t) t.itmes = {} end)
refused("misspelled date key", "itms", function(t) t.dates["2026-12-16"].itms = {} end)
refused("off in the normal rhythm", "off", function(t) t.items.lunch.off = true end)
for _, v in ipairs({ 0, 121, "25", 2.5 }) do
    refused("before = " .. tostring(v), "run", function(t) t.items.run.remind.before = v end)
end
refused("no before", "run", function(t) t.items.run.remind.before = nil end)
local function alert(a) return function(t) t.items.run.remind.alert = a end end
for _, v in ipairs({ -1, 6, 1.5, "3", true }) do
    refused("alert flash " .. tostring(v), "flash must be a whole number from 0 to 5", alert{ flash = v })
    refused("alert blink " .. tostring(v), "blink must be a whole number from 0 to 5", alert{ blink = v })
end
for _, v in ipairs({ 0, 9, 101, "80" }) do refused("alert brightness " .. v, "brightness must be", alert{ blink = 1, brightness = v }) end
refused("brightness without blink", "blink", alert{ flash = 1, brightness = 50 })
refused("alert is true", "run", alert(true)); refused("misspelled alert key", "blnk", alert{ blnk = 1 })
refused("flash outside alert", "flash", function(t) t.items.run.remind.flash = true end)
do
    local t = F.base(); alert{ blink = 1 }(t)
    local a = P.day_items(assert(P.check(t, 700)), "2026-12-14")[2].remind.alert
    eq(a.flash, 0, "no flash named: none"); eq(a.brightness, 100, "no brightness named: full")
    alert{ flash = 1, blink = 0, brightness = 80 }(t); eq(P.check(t, 700) ~= nil, true, "blinks turned off with 0")
    t["$schema"] = "x"; eq(P.check(t, 700) ~= nil, true, "a $schema line is fine")
end
refused("remind is text", "run", function(t) t.items.run.remind = "yes" end)
refused("reminder text too long", "run", function(t) t.items.run.remind.text = ("x"):rep(41) end)
refused("until before at", "free", function(t) t.items.free["until"] = "20:00" end)
refused("until = at", "free", function(t) t.items.free["until"] = "20:15" end)
for _, v in ipairs({ "moon", "", "mon-", "mon-fri-sun", 5 }) do
    refused("days = " .. tostring(v), "run", function(t) t.items.run.days = v end)
end
refused("impossible date", "2026-02-30", function(t) t.dates["2026-02-30"] = { items = {} } end)
refused("date key not a date", "tomorrow", function(t) t.dates.tomorrow = { items = {} } end)
refused("a date that isn't a table", "2026-12-16", function(t) t.dates["2026-12-16"] = "off" end)
refused("dated item without text", "call", function(t) t.dates["2026-12-16"].items.call = { at = "15:00" } end)
refused("dated item turned bad by merging", "free", function(t) t.dates["2026-12-16"].items.free = { at = "23:00" } end)
refused("off = 1", "supper", function(t) t.dates["2026-12-16"].items.supper = { off = 1 } end)
refused("31 items", "30", function(t) for i = 1, 25 do t.items["x" .. i] = { at = "10:00", text = "X" } end end)
refused("31 items on one date", "30", function(t)
    for i = 1, 24 do t.items["x" .. i] = { at = "10:00", text = "X" } end
    t.dates["2026-12-16"].items = { extra = { at = "15:00", text = "X" } }
end)
refused("5121 bytes", "5", nil, 5121)
refused("v = 2", "v", function(t) t.v = 2 end); refused("no v", "v", function(t) t.v = nil end)
refused("no items", "items", function(t) t.items = nil end)
refused("items is text", "items", function(t) t.items = "none" end)
refused("an item is text", "lunch", function(t) t.items.lunch = "12:45" end)
refused("items as a list", "name", function(t) t.items = { { at = "12:45", text = "Lunch" } } end)
refused("the plan is text", "plan", function() return "hello" end)

-- accepted at the edges
eq(P.check((function() local t = base(); t.items.lunch.text = ("अ"):rep(40); return t end)(), 5120) ~= nil, true, "40 Hindi characters, 5120 bytes")
eq(P.check((function() local t = base(); for i = 1, 24 do t.items["x" .. i] = { at = "10:00", text = "X" } end; return t end)(), 700) ~= nil, true, "30 items")
eq(P.check((function() local t = base(); t.fetch = { "07:50" }; t.grid = {}; t.layout = "1Lx2R"; return t end)(), 700) ~= nil, true, "later stages' keys")
eq(names(items(function(t) t.items = {}; t.dates = nil end, "2026-12-14")), "", "an empty plan")

-- Overnight items can't work (a day ends at 4 am), so the mistake must say why.
do
    local _, err = P.check({ v = 1, items = { sleep = { at = "23:30", ["until"] = "07:00", text = "Sleep" } } }, 100)
    eq(err, "sleep: until must be later than at (a day ends at 4 am)", "overnight item")
end

-- how the clock looks
do
    local MON, TUE, WED, SUN = "2026-12-14", "2026-12-15", "2026-12-16", "2026-12-13"
    local plan
    local function set(look, looks, dates)
        local t = base(); t.look, t.looks, t.dates = look, looks, dates
        local err; plan, err = P.check(t, 700)
        return err
    end
    local function look(hm, date) local l = P.look(plan, at(date or MON, hm)); return ("%s %s %s"):format(l.face or "-", l.clock, l.line) end
    set(); eq(look("12:00"), "- full bottom", "no look: as before")
    set({ face = "serif" }); eq(look("12:00"), "serif full bottom", "only a face")
    set({ face = "desk-gazette", clock = "left" }); eq(look("12:00"), "e4_gazette left right", "left: the line goes on the other side")
    set({ clock = "right" }); eq(look("12:00"), "- right left", "right: the line goes on the left")
    set({ clock = "left", line = "top" }); eq(look("12:00"), "- left top", "left, line on top")
    set({ line = "off" }); eq(look("12:00"), "- full off", "no line")

    set({ face = "serif", clock = "left", line = "right" }, { { from = "20:45", to = "23:00", face = "calligraphy", clock = "full" } })
    eq(look("20:44:59"), "serif left right", "before the window"); eq(look("20:45"), "callig full bottom", "in it: a new clock place brings its own line place")
    eq(look("22:59:59"), "callig full bottom", "until its end"); eq(look("23:00"), "serif left right", "and back")
    set({ face = "serif", clock = "left" }, { { from = "20:45", to = "23:00", line = "off" } }); eq(look("21:00"), "serif left off", "only what it names changes")
    set({ face = "serif", line = "off" }, { { from = "20:45", to = "23:00", clock = "left" } }); eq(look("21:00"), "serif left off", "a new clock place keeps a hidden line hidden")
    set({ line = "top" }, { { from = "20:45", to = "23:00", clock = "left" } }); eq(look("21:00"), "- left top", "and a line on top on top")
    set({ clock = "left", line = "right" }, { { from = "20:45", to = "23:00", clock = "right" } }); eq(look("21:00"), "- right left", "but a line never ends up under the clock")

    -- night windows, across midnight and across 4 am
    set(nil, { { from = "22:00", to = "07:00", face = "quiet" } })
    for hm, want in pairs({ ["21:59"] = "-", ["22:00"] = "d1_quiet", ["00:10"] = "d1_quiet", ["03:59"] = "d1_quiet", ["04:00"] = "d1_quiet", ["06:59"] = "d1_quiet", ["07:00"] = "-" }) do
        eq(look(hm), want .. " full bottom", "night " .. hm)
    end
    set(nil, { { from = "00:30", to = "02:00", face = "quiet" } }); eq(look("01:00"), "d1_quiet full bottom", "after midnight"); eq(look("00:29"), "- full bottom", "not before")
    set(nil, { { from = "22:00", to = "07:00", days = "mon", face = "quiet" } })
    eq(look("23:00"), "d1_quiet full bottom", "Monday night"); eq(look("06:00", TUE), "d1_quiet full bottom", "runs on into Tuesday morning")
    eq(look("06:00"), "- full bottom", "but not Sunday's night"); eq(look("23:00", TUE), "- full bottom", "nor Tuesday's")

    -- overlaps: the first one in the list
    set(nil, { { from = "12:00", to = "13:00", face = "bold" }, { from = "08:00", to = "20:00", face = "serif", clock = "left" } })
    eq(look("12:30"), "bold full bottom", "the first that fits counts, alone"); eq(look("14:00"), "serif left right", "then the second")

    -- one date
    set({ face = "serif", clock = "left" }, { { from = "20:00", to = "22:00", face = "bold" } }, { [WED] = { look = { face = "words" } }, [TUE] = { looks = { { from = "09:00", to = "10:00", face = "lanky" } } } })
    eq(look("12:00", WED), "words left right", "date: its look goes on top"); eq(look("21:00", WED), "bold left right", "date: the usual windows stay")
    eq(look("21:00", TUE), "serif left right", "date: its windows replace the usual ones"); eq(look("09:30", TUE), "e6_lanky left right", "date: its window")
    eq(look("12:00"), "serif left right", "other dates are unchanged"); eq(look("02:00", "2026-12-17"), "words left right", "a date lasts until 4 am")
    set(nil, nil, { [TUE] = { look = { face = "bold" } } }); eq(look("12:00", TUE), "bold full bottom", "date: without a usual look")
    eq(#P.day_items(plan, TUE), 6, "date: a look alone keeps the items")

    set({ face = "serif" }, { { from = "20:00", to = "22:00", face = "bold" } }, { [WED] = { look = { face = "words" }, looks = {} } }); eq(look("21:00", WED), "words full bottom", "date: an empty list, no windows")

    -- the cover of the book being read
    local function cover(hm, date) local l = P.look(plan, at(date or MON, hm)); return ("%s %s %s"):format(l.clock, l.line, tostring(l.cover)) end
    set(); eq(cover("12:00"), "full bottom nil", "cover: not asked for")
    set({ clock = "right", cover = true }); eq(cover("12:00"), "right left true", "cover: beside the clock")
    set({ cover = true }); eq(cover("12:00"), "left right true", "cover: makes room for itself")
    set({ clock = "left", line = "off", cover = true }); eq(cover("12:00"), "left off true", "cover: without a line")
    set(nil, { { from = "20:45", to = "23:00", cover = true } }); eq(cover("20:44"), "full bottom nil", "cover: before its window"); eq(cover("20:45"), "left right true", "cover: in it"); eq(cover("23:00"), "full bottom nil", "cover: after it")
    set({ clock = "full" }, { { from = "20:45", to = "23:00", cover = true } }); eq(cover("21:00"), "left right true", "cover: a window makes room for it")
    set({ clock = "right", cover = true }, { { from = "09:00", to = "10:00", cover = false }, { from = "10:00", to = "11:00", clock = "full" }, { from = "11:00", to = "12:00", face = "bold" } })
    eq(cover("09:30"), "right left nil", "cover: a window turns it off"); eq(cover("10:30"), "full bottom nil", "cover: none beside a full-screen clock"); eq(cover("11:30"), "right left true", "cover: stays if the window doesn't say")
    set({ cover = true }, { { from = "20:00", to = "21:00", clock = "right" } }, { [TUE] = { look = { clock = "full" } } }); eq(cover("20:30", TUE), "right left true", "cover: a full-screen day in between doesn't lose it"); eq(cover("12:00", TUE), "full bottom nil", "cover: but has none itself")
    -- what to show if there is no cover: the same as if it wasn't asked for
    local function without(hm) local l = P.look(plan, at(MON, hm)); l = l.without; return l and ("%s %s %s %s"):format(l.face or "-", l.clock, l.line, tostring(l.cover)) end
    set({ face = "serif", cover = true }); eq(without("12:00"), "serif full bottom nil", "no cover: no need to make room"); set({ line = "off", cover = true }); eq(without("12:00"), "- full off nil", "no cover: the line stays off")
    set({ clock = "left", cover = true }); eq(without("12:00"), nil, "no cover: a place the plan chose stays"); set({ clock = "left" }); eq(without("12:00"), nil, "nothing made room")
    set({ face = "serif" }, { { from = "20:45", to = "23:00", cover = true } }); eq(without("21:00"), "serif full bottom nil", "no cover in its window: as outside it")
    set(nil, nil, { [TUE] = { look = { cover = true } } }); eq(cover("12:00", TUE), "left right true", "cover: on one date"); eq(cover("12:00"), "full bottom nil", "cover: not on others")

    -- when the look can change
    set(nil, { { from = "22:00", to = "07:00", face = "quiet" } })
    local ch = {}; for _, t in ipairs(P.look_changes(plan, at(MON, "12:00"))) do ch[os.date("%d %H:%M", t)] = true end
    eq(ch["14 22:00"] and ch["15 07:00"] and ch["14 07:00"], true, "its changes, also of the night before")

    -- mistakes
    local function bad(want, ...) local err = set(...); eq(plan, nil, "refused: " .. want); eq(tostring(err):find(want, 1, true) ~= nil, true, want .. " <- " .. tostring(err)) end
    bad("look: cover must be true or false", { cover = "yes" }); bad("looks 1: cover must be true or false", nil, { { from = "20:00", to = "21:00", cover = 1 } })
    bad('look: cover needs clock "left" or "right"', { clock = "full", cover = true }); set({ clock = "full", cover = false }); eq(cover("12:00"), "full bottom nil", "cover: off and full is fine")
    bad("look: must be an object", "left"); bad('look: unknown key "fase"', { fase = "serif" })
    bad('look: there is no face "serf"', { face = "serf" }); bad("look: there is no face", { face = 3 }); bad("look: there is no face", { face = "e6_lanky" })
    bad("look: clock must be", { clock = "top" }); bad("look: line must be", { line = "beside" }); bad("look: line must be", { line = true })
    bad('line "left" needs', { clock = "left", line = "left" }); bad('line "right" needs', { line = "right" }); bad('line "left" needs', { clock = "full", line = "left" })
    bad("looks: must be a list", nil, "x"); bad("looks: must be a list", nil, { from = "20:00", to = "21:00" }); bad("looks 1: must be an object", nil, { "20:00" })
    bad("looks 2: from must be a time", nil, { { from = "20:00", to = "21:00" }, { to = "21:00" } }); bad("looks 1: to must be a time", nil, { { from = "20:00", to = "9pm" } })
    bad("from and to are the same", nil, { { from = "20:00", to = "20:00" } }); bad("looks 1: days must", nil, { { from = "20:00", to = "21:00", days = "x" } })
    bad('looks 1: unknown key "at"', nil, { { from = "20:00", to = "21:00", at = "20:00" } })
    local many = {}; for i = 1, 11 do many[i] = { from = "20:00", to = "21:00" } end; bad("more than 10", nil, many)
    bad("2026-12-16 look: there is no face", nil, nil, { [WED] = { look = { face = "x" } } }); bad("2026-12-16 looks 1: to", nil, nil, { [WED] = { looks = { { from = "20:00" } } } })
    many[11] = nil; eq(set(nil, many), nil, "10 are fine")
end

-- The example in docs/ (the README points to it) is a good plan. Its JSON is
-- plain enough to turn into a Lua table by hand.
do
    local f = assert(io.open(os.getenv("PLAN_FILE") or "../docs/my-day-example.json", "rb")); local s = f:read("*a"); f:close()
    local t = assert(loadstring("return " .. s:gsub("%[", "{"):gsub("%]", "}"):gsub('("[^"]*")%s*:', "[%1]=")))()
    local plan, err = P.check(t, #s)
    eq(err, nil, "example plan: no mistake"); eq(plan ~= nil, true, "example plan: accepted")
end

print(("%d passed, %d failed"):format(pass, fail)); os.exit(fail == 0 and 0 or 1)
