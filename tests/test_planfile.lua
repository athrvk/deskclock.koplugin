-- My day: reading the plan file and keeping the last good copy
-- (deskclock_planfile.lua). Run: cd tests && TZ=UTC luajit test_planfile.lua
package.path = "./?.lua;../?.lua;" .. package.path
local PF = require("deskclock_planfile")

local pass, fail = 0, 0
local function eq(a, b, msg)
    if a == b then pass = pass + 1 else
        fail = fail + 1
        print(("FAIL %s: got %s, want %s"):format(msg, tostring(a), tostring(b)))
    end
end
local p = io.popen("mktemp -d"); local dir = p:read("*l"); p:close()
local PATH, GOOD = dir .. "/plan.json", dir .. "/plan-good.json"
local times, clock, reads = {}, 100, 0
local function put(path, s)
    clock = clock + 1
    if s then local f = assert(io.open(path, "wb")); f:write(s); f:close(); times[path] = clock
    else os.remove(path); times[path] = nil end
end
local function get(path) local f = io.open(path, "rb"); local s = f and f:read("*a"); if f then f:close() end return s end
-- Stand-in for KOReader's JSON reader (Lua tables; a test only).
local function decode(s) reads = reads + 1; return assert(loadstring("return " .. s))() end
local function new() return PF.new{ path = PATH, good_path = GOOD, decode = decode, mtime = function(f) return times[f] end } end
local function plan(text) return '{ v = 1, items = { a = { at = "12:00", text = "' .. text .. '" } } }' end
local function shows(pf) return pf.plan and pf.plan.items.a.text end

local pf = new()
eq(pf:refresh(), "same", "no files"); eq(pf.plan, nil, "no files: no plan"); eq(pf.err, nil, "no files: no error")

put(PATH, plan("One")); eq(pf:refresh(), "new", "good file"); eq(shows(pf), "One", "good file: used")
eq(get(GOOD), plan("One"), "copied to the good file"); eq(get(GOOD .. ".tmp"), nil, "no leftovers")
reads = 0; eq(pf:refresh(), "same", "unchanged"); eq(reads, 0, "unchanged: not read again")

put(PATH, "{ v = 1, items = {"); eq(pf:refresh(), "bad", "cut off halfway"); eq(shows(pf), "One", "the old plan stays")
eq(type(pf.err), "string", "says why"); eq(pf.bad_mtime, clock, "which file"); eq(get(GOOD), plan("One"), "good copy untouched")
eq(pf:refresh(), "same", "said once")

-- KOReader restarts with the bad file still there
pf = new(); eq(pf:refresh(), "bad", "restart with a bad file"); eq(shows(pf), "One", "restart: the good copy is used")
put(PATH, plan(("x"):rep(41))); eq(pf:refresh(), "bad", "refused by the checker"); eq(pf.err:find("a:", 1, true) ~= nil, true, "names the item: " .. tostring(pf.err))
put(PATH, "nil"); eq(pf:refresh(), "bad", "decodes to nothing"); put(PATH, ""); eq(pf:refresh(), "bad", "empty file")
put(PATH, plan("One") .. (" "):rep(5 * 1024)); eq(pf:refresh(), "bad", "too big"); eq(pf.err:find("5 kB", 1, true) ~= nil, true, "too big: says so")

put(PATH, plan("Two")); eq(pf:refresh(), "new", "fixed"); eq(shows(pf), "Two", "fixed: used"); eq(pf.err, nil, "fixed: error gone"); eq(pf.bad_mtime, nil, "fixed: no bad file")
put(PATH, nil); eq(pf:refresh(), "new", "file deleted"); eq(pf.plan, nil, "deleted: the plan is gone"); eq(get(GOOD), nil, "deleted: its copy too")
eq(pf:refresh(), "same", "deleted: said once")
pf = new(); eq(pf:refresh(), "same", "restart after deleting"); eq(pf.plan, nil, "restart: still gone")
put(GOOD, plan("Old")); pf = new(); eq(pf:refresh(), "new", "deleted while KOReader was closed"); eq(pf.plan, nil, "gone as well")
put(PATH, plan("Two")); pf:refresh()

put(PATH, "also("); eq(pf:refresh(), "bad", "broken once more"); put(PATH, nil); eq(pf:refresh(), "new", "the broken file is deleted")
eq(pf.err, nil, "deleted: error gone"); eq(pf.plan, nil, "deleted: the plan is gone")
put(GOOD, "garbage("); put(PATH, "also("); pf = new(); eq(pf:refresh(), "bad", "both broken"); eq(pf.plan, nil, "both broken: no plan")

-- the good copy can't be written: the plan still works
put(GOOD, nil); put(PATH, plan("Three"))
pf = PF.new{ path = PATH, good_path = dir .. "/no-such-folder/x.json", decode = decode, mtime = function(f) return times[f] end }
eq(pf:refresh(), "new", "can't save a copy"); eq(shows(pf), "Three", "can't save: still used")

-- a plan from the internet goes the same way
put(GOOD, nil); put(PATH, plan("Mine")); pf = new(); pf:refresh()
local saved = 0
local function offer(s) local before = get(PATH); local ok, why = pf:offer(s); if get(PATH) ~= before then saved = saved + 1; clock = clock + 1; times[PATH] = clock end return ok, why end
times[PATH] = clock   -- the same second as the file it replaces
eq(offer(plan("New")), true, "offered"); eq(shows(pf), "New", "used at once"); eq(get(PATH), plan("New"), "saved"); eq(get(GOOD), plan("New"), "and copied"); eq(get(PATH .. ".tmp"), nil, "no leftovers")
pf:refresh(); saved = 0; eq(offer(plan("New")), true, "the same again"); eq(saved, 0, "not written again")
local ok, why = offer(plan(("x"):rep(41))); eq(ok, false, "one with a mistake"); eq(why:find("a:", 1, true) ~= nil, true, "says which: " .. tostring(why)); eq(shows(pf), "New", "the last good one stays"); eq(get(GOOD), plan("New"), "on the disk too")
pf:refresh(); local seen = pf.bad_mtime; saved = 0; ok, why = offer(plan(("x"):rep(41))); eq(ok, false, "the same mistake again"); eq(type(why), "string", "still says why"); eq(saved, 0, "not written again"); eq(pf.bad_mtime, seen, "so the clock says it once")
eq(offer(plan("Good")), true, "repaired"); eq(shows(pf), "Good", "and used"); eq(pf.err, nil, "error gone")
put(PATH, nil); pf:refresh(); times[PATH] = nil; eq(pf.plan, nil, "file deleted"); times[PATH] = clock; eq(pf:offer(plan("Back")), true, "offered without a file"); eq(shows(pf), "Back", "it's back")
pf = PF.new{ path = dir .. "/no-such-folder/plan.json", good_path = GOOD, decode = decode, mtime = function() return nil end }
ok, why = pf:offer(plan("X")); eq(ok, false, "can't be saved"); eq(why, "can't save the plan", "says so")

os.execute("rm -rf " .. dir)
print(("%d passed, %d failed"):format(pass, fail)); os.exit(fail == 0 and 0 or 1)
