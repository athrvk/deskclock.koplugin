-- My day: connecting to a TRMNL server (deskclock_pair.lua), with pretend
-- requests and virtual time.
-- Run: cd tests && luajit test_pair.lua
package.path = "./?.lua;../?.lua;" .. package.path
local Pair = require("deskclock_pair")

local pass, fail = 0, 0
local function eq(a, b, msg)
    if a == b then pass = pass + 1 else
        fail = fail + 1
        print(("FAIL %s: got %s, want %s"):format(msg, tostring(a), tostring(b)))
    end
end

local KEY, UNKNOWN = { ok = true, body = "SECRET" }, { ok = false, unknown = true, why = "not known yet" }
local AWAY, WAIT, REDIRECT = { ok = false, why = "can't be reached" }, { ok = false, wait = true, why = "wait a little" }, { ok = false, final = true, why = "a redirect" }
local PICTURE, EMPTY, SILENT = { ok = true, bytes = 9, body = "p.png" }, { ok = false, accepted = true, why = "no picture link" }, "silent"

-- o: setup, picture = lists of answers, one per request (the last one repeats);
-- takes = seconds each; saves = what accepted() returns; throw = { name, nth }.
local function kindle(o)
    local k = { t = 1000, children = 0, asked = { setup = {}, picture = {} }, waits = {}, saved = {}, dones = {} }
    local calls = 0
    local function hit(name)
        if o.throw and o.throw[1] == name then calls = calls + 1; if calls >= o.throw[2] then error("SECRET") end end
    end
    local function bury(c) if c.alive then c.alive = false; k.children = k.children - 1 end end
    k.p = Pair.new({
        now = function() hit("now"); return k.t end,
        spawn = function(what, key)
            hit("spawn"); eq(k.children, 0, "never two requests at once")
            if o.no_process then return nil, "no process" end
            local n = #k.asked[what] + 1; k.asked[what][n] = k.t; k.key = key
            k.children = k.children + 1
            local list = o[what] or { what == "setup" and KEY or PICTURE }
            return { alive = true, answer = list[n] or list[#list], at = k.t + (o.takes or 1) }
        end,
        poll = function(c) hit("poll"); if c.answer == SILENT or k.t < c.at then return false end bury(c); return true, c.answer end,
        kill = function(c) bury(c); hit("kill") end,
        schedule = function(s) hit("schedule"); eq(k.due, nil, "never two polls"); k.due = k.t + s end,
        unschedule = function() k.due = nil; hit("unschedule") end,
    }, {
        waiting = function(why) hit("waiting"); k.waits[#k.waits + 1] = why or "-"; if o.waiting then o.waiting(k) end end,
        key = o.key and function(key) k.given = key; return o.key(k) end,
        accepted = function(key, a) hit("accepted"); k.saved[#k.saved + 1] = key; k.answer = a; if o.accepted then o.accepted(k) end if o.saves ~= nil then return o.saves, "disk full" end return true end,
        done = function(r) eq(k.children, 0, "no request left in done()"); eq(k.p:busy(), false, "not busy in done()"); k.dones[#k.dones + 1] = r end,
    })
    function k.run(stop)
        local till = k.t + 900
        while k.due and k.t < till and not (stop and stop()) do k.t = math.max(k.t, k.due); k.due = nil; k.p:step() end
        return k.dones[1]
    end
    return k
end
local function clean(k, name, dones)
    eq(#k.dones, dones or 1, name .. ": done() calls"); eq(k.children, 0, name .. ": no request left"); eq(k.due, nil, name .. ": no poll left"); eq(k.p:busy(), false, name .. ": not busy"); eq(k.p.key, nil, name .. ": the key is forgotten")
    for _, r in ipairs(k.dones) do for f, v in pairs(r) do eq(tostring(v):find("SECRET"), nil, name .. ": " .. f .. " keeps quiet") end end
    for _, w in ipairs(k.waits) do eq(w:find("SECRET"), nil, name .. ": keeps quiet while waiting") end
    local n = #k.dones; k.p:step(); k.p:stop(); eq(#k.dones, n, name .. ": late calls do nothing"); eq(k.due, nil, name .. ": and schedule nothing")
end
local function case(name, o, typed)
    local k = kindle(o); eq(k.p:begin(typed), true, name .. ": starts"); eq(k.p:begin(typed), false, name .. ": not twice")
    local r = k.run() or {}; clean(k, name); return r, k
end

-- the server knows this Kindle already
local r, k = case("at once", {}); eq(r.ok, true, "at once: connected"); eq(r.picture, true, "at once: a test picture"); eq(#k.asked.setup, 1, "at once: one question"); eq(k.asked.setup[1], 1000, "at once: without waiting"); eq(k.key, "SECRET", "at once: the picture is asked for with the new key"); eq(k.saved[1], "SECRET", "at once: saved"); eq(#k.waits, 0, "at once: nothing to do for the user"); eq(k.answer, PICTURE, "at once: with what came")
-- not yet: every 10 seconds
r, k = case("third time", { setup = { UNKNOWN, UNKNOWN, KEY } }); eq(r.ok, true, "third time: connected"); eq(#k.asked.setup, 3, "third time: three questions"); eq(k.asked.setup[2] - k.asked.setup[1], 11, "third time: 10 s after the answer"); eq(table.concat(k.waits, "|"), "-", "third time: the user is told once what to do")
r, k = case("never", { setup = { UNKNOWN } }); eq(r.ok, false, "never: failed"); eq(r.why, "not known yet", "never: why"); eq(k.t - 1000 > 280 and k.t - 1000 <= 300, true, "never: ends after 5 minutes: " .. k.t - 1000); eq(#k.asked.setup, 28, "never: that many questions"); eq(#k.saved, 0, "never: nothing saved"); eq(#k.asked.picture, 0, "never: no picture"); eq(r.late, true, "never: time's up")
-- the server goes away in the middle and comes back
r, k = case("away for a while", { setup = { UNKNOWN, AWAY, AWAY, UNKNOWN, KEY } }); eq(r.ok, true, "away: goes on"); eq(table.concat(k.waits, "|"), "-|can't be reached|-", "away: says so, once"); r, k = case("away", { setup = { AWAY } }); eq(r.why, "can't be reached", "away all the time: why"); eq(r.ok, false, "away: failed")
r, k = case("silent", { setup = { SILENT, KEY } }); eq(r.ok, true, "silent: asks again"); eq(k.asked.setup[2] - 1000, 25, "silent: after 15 s and 10 s"); eq(k.waits[1], "the server took too long", "silent: says so")
r, k = case("wait", { setup = { WAIT, KEY } }); eq(k.asked.setup[2] - k.asked.setup[1], 61, "asked to wait: a minute"); eq(k.waits[1], "wait a little", "asked to wait: says so")
r, k = case("redirect", { setup = { UNKNOWN, REDIRECT } }); eq(r.ok, false, "redirect: the end"); eq(r.why, "a redirect", "redirect: why"); eq(#k.asked.setup, 2, "redirect: not asked again"); eq(r.late, nil, "redirect: not for the time")
r = case("no key", { setup = { { ok = false, final = true, no_key = true, why = "no key" } } }); eq(r.no_key, true, "no key: passed on")
r = case("broken key", { setup = { { ok = false, final = true, bad_key = true, why = "broken" } } }); eq(r.bad_key, true, "broken key: passed on")
-- told about the key before the picture: that can end it, or stop it
r, k = case("key told", { key = function() return true end, picture = { AWAY } }); eq(k.given, "SECRET", "key told: which"); eq(#k.asked.picture, 3, "key told: the picture is asked for as always")
r, k = case("key not wanted", { key = function() return false, "not wanted" end }); eq(r.why, "not wanted", "key not wanted: why"); eq(#k.asked.picture, 0, "key not wanted: no picture")
k = kindle({ key = function(x) x.p:stop(); return true end }); k.p:begin(); k.run(); clean(k, "stopped from key()", 0); eq(#k.asked.picture, 0, "stopped from key(): no picture")
r = case("odd answer", { setup = { "junk", KEY } }); eq(r.ok, true, "an odd answer: goes on"); r = case("no process", { no_process = true }); eq(r.why, "no process", "no process: why")
-- the key is there: does the server accept it?
r, k = case("no screen yet", { picture = { EMPTY } }); eq(r.ok, true, "no screen yet: connected all the same"); eq(r.picture, false, "no screen yet: says so"); eq(r.picture_why, "no picture link", "no screen yet: why"); eq(#k.asked.picture, 1, "no screen yet: one try"); eq(#k.saved, 1, "no screen yet: saved")
r, k = case("key refused", { picture = { UNKNOWN } }); eq(r.ok, false, "key refused: failed"); eq(r.why, "the server doesn't accept the key", "key refused: why"); eq(r.bad_key, true, "key refused: marked"); eq(#k.saved, 0, "key refused: nothing saved"); eq(#k.asked.picture, 1, "key refused: one try")
r, k = case("accepted, but with the status for unknown", { picture = { { ok = false, unknown = true, accepted = true, why = "nobody has claimed it" } } }); eq(r.ok, true, "known, not claimed: connected")
r, k = case("trouble with the picture", { picture = { AWAY, AWAY, PICTURE } }); eq(r.ok, true, "trouble: third try"); eq(k.asked.picture[2] - k.asked.picture[1], 3, "trouble: 2 s between tries")
r, k = case("no picture server", { picture = { AWAY } }); eq(r.ok, false, "never accepted: failed"); eq(r.why, "can't be reached", "never accepted: why"); eq(r.bad_key, nil, "never accepted: says nothing about the key"); eq(#k.asked.picture, 3, "never accepted: 3 tries"); eq(#k.saved, 0, "never accepted: nothing saved")
r, k = case("picture silent", { picture = { SILENT } }); eq(r.ok, false, "picture silent: failed"); eq(k.t - 1001, 45, "picture silent: 45 s in all")
r = case("can't save", { saves = false }); eq(r.ok, false, "can't save: failed"); eq(r.why, "disk full", "can't save: why")
-- a key typed by hand
r, k = case("typed", {}, "TYPED"); eq(r.ok, true, "typed: connected"); eq(#k.asked.setup, 0, "typed: no question"); eq(k.key, "TYPED", "typed: tried"); eq(k.saved[1], "TYPED", "typed: saved")
r, k = case("typed wrong", { picture = { UNKNOWN } }, "TYPED"); eq(r.why, "the server doesn't accept the key", "typed wrong: why"); eq(#k.saved, 0, "typed wrong: nothing saved")

-- stopped: the box was closed, the Kindle went to sleep, the clock started
for _, when in ipairs({ 1000, 1000.5, 1005, 1011.5, 1100 }) do
    k = kindle({ setup = { UNKNOWN } }); k.p:begin(); k.run(function() return k.due and k.due > when end); k.p:stop(); k.run(); clean(k, "stopped at " .. when, 0); eq(#k.saved, 0, "stopped: nothing saved")
    eq(k.p:begin(), true, "usable again"); k.p:stop(); clean(k, "stopped again", 0)
end
k = kindle({ takes = 3 }); k.p:begin(); k.run(function() return #k.asked.picture > 0 end); k.p:stop(); k.run(); clean(k, "stopped while the key is tried", 0); eq(#k.saved, 0, "stopped while the key is tried: nothing saved")
k = kindle({ setup = { UNKNOWN }, waiting = function(x) x.p:stop() end }); k.p:begin(); k.run(); clean(k, "stopped from waiting()", 0)
k = kindle({ accepted = function(x) x.p:stop() end }); k.p:begin(); k.run(); clean(k, "stopped from accepted()", 0)

-- anything may throw: it ends, with nothing left and no key in the reason
for _, name in ipairs({ "now", "spawn", "poll", "kill", "schedule", "unschedule", "waiting", "accepted" }) do
    for n = 1, 6 do
        for _, o in ipairs({ {}, { setup = { UNKNOWN, KEY } }, { setup = { SILENT } }, { picture = { SILENT } } }) do
            o.throw = { name, n }; k = kindle(o); k.p:begin(); k.run(); clean(k, name .. " throws at call " .. n)
        end
    end
end
r = case("accepted throws", { throw = { "accepted", 1 } }); eq(r.ok, false, "throws: failed"); eq(r.why:match("^error in test_pair%.lua:%d+$") ~= nil, true, "throws: names the line only: " .. r.why)

print(("%d passed, %d failed"):format(pass, fail)); os.exit(fail == 0 and 0 or 1)
