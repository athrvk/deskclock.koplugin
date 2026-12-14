-- My day: one online check from start to finish (deskclock_online.lua), with a
-- pretend Wi-Fi, pretend downloads and virtual time.
-- Run: cd tests && luajit test_online.lua
package.path = "./?.lua;../?.lua;" .. package.path
local Online = require("deskclock_online")

local pass, fail = 0, 0
local function eq(a, b, msg)
    if a == b then pass = pass + 1 else
        fail = fail + 1
        print(("FAIL %s: got %s, want %s"):format(msg, tostring(a), tostring(b)))
    end
end

local PLAN, PICTURE = { ok = true, body = "{}" }, { ok = true, bytes = 9 }
local SILENT = "silent"

-- A pretend Kindle. Options: connect_s (nil = never), asks = which request to connect works,
-- answers = { plan = { ... }, picture = { ... } } one per try (the last one
-- repeats), status = true (tell the server afterwards), want, plan = handler, spawn_fails, throw = { name, nth call }.
local function kindle(o)
    local k = { opts = o, t = 1000, on_at = 1000, children = 0, spawned = { plan = 0, picture = 0, status = 0 }, dones = {}, plans = 0 }
    local calls = 0
    local function hit(name)
        if not o.throw or o.throw[1] ~= name then return end
        calls = calls + 1
        if calls == o.throw[2] or o.throw.always then error("secret") end
    end
    local env = {}
    function env.now() hit("now") return k.t end
    -- A tripwire: a check never turns a Wi-Fi switch.
    function env.set_wifi() k.switched = true end
    -- Asking the Kindle to connect: o.asks = which of them works, 2 s later.
    k.help = {}
    function env.ask() k.help[#k.help + 1] = "ask" .. k.t - 1000; hit("ask"); k.asks = (k.asks or 0) + 1; if o.asks == k.asks then k.on_at, o.connect_s = k.t, 2 end; return not (o.unseen and k.asks <= o.unseen) end
    function env.scan() k.help[#k.help + 1] = "scan" .. k.t - 1000; hit("scan") end
    function env.connected() hit("connected") return o.connect_s and k.t - k.on_at >= o.connect_s end
    function env.spawn(what, result)
        hit("spawn"); if what == "status" then hit("spawn_status"); k.told = result end
        if o.spawn_fails then return nil, "no process" end
        local n = k.spawned[what] + 1
        k.spawned[what] = n; k.children = k.children + 1
        local list = (o.answers or {})[what] or { what == "plan" and PLAN or PICTURE }
        return { answer = list[n] or list[#list], at = k.t + (o.takes or 1), alive = true }
    end
    local function bury(c) if c.alive then c.alive = false; k.children = k.children - 1 end end
    function env.poll(c)
        hit("poll")
        if c.answer == SILENT or k.t < c.at then return false end
        bury(c); return true, c.answer
    end
    function env.kill(c) bury(c); hit("kill") end
    function env.schedule(s) hit("schedule"); k.double = k.double or k.due; k.due = k.t + s end
    function env.unschedule() k.due = nil; hit("unschedule") end
    k.o = Online.new(env, {
        plan = function(body) k.plans = k.plans + 1; hit("plan"); if o.plan then return o.plan(k, body) end return true end,
        want_picture = function()
            hit("want_picture")
            if type(o.want) == "function" then return o.want(k) end
            return o.want or false
        end,
        want_plan = o.only and function() hit("want_plan") return false end or nil,
        want_status = function() hit("want_status") return o.status end,
        done = function(r)
            r.busy, r.children, r.due, r.t = k.o:busy(), k.children, k.due, k.t
            k.dones[#k.dones + 1] = r
            if o.done then o.done(k) end
        end,
    })
    -- Run the polls, until `stop` says so, nothing is scheduled, or 10 minutes passed.
    function k.run(stop)
        local till = k.t + 600
        while k.due and k.t < till and not (stop and stop()) do
            k.t = math.max(k.t, k.due); k.due = nil; k.o:step()
        end
        return k.dones[1]
    end
    return k
end

-- What must hold after every case.
local function clean(k, name, dones)
    eq(#k.dones, dones or 1, name .. ": done() calls"); eq(k.o:busy(), false, name .. ": not busy")
    eq(k.children, 0, name .. ": no download left"); eq(k.due, nil, name .. ": nothing scheduled")
    eq(k.switched, nil, name .. ": no Wi-Fi switch turned"); eq(k.double, nil, name .. ": never two polls scheduled")
    local r = k.dones[1]
    if r then
        eq(r.busy, false, name .. ": not busy in done()")
        eq(r.children, 0, name .. ": no download in done()")
        for _, f in ipairs({ "why", "picture_why" }) do eq(tostring(r[f]):find("secret"), nil, name .. ": " .. f .. " keeps quiet") end
    end
    k.o:step(); k.o:suspend(); k.o:resume(); k.o:abort()
    eq(#k.dones, dones or 1, name .. ": late calls do nothing"); eq(k.due, nil, name .. ": late calls schedule nothing")
end
local function case(name, o)
    local k = kindle(o)
    eq(k.o:begin(), true, name .. ": starts"); eq(k.o:busy(), true, name .. ": busy"); eq(k.o:begin(), false, name .. ": not twice")
    local r = k.run() or {}
    clean(k, name)
    return r, k
end

local r, k = case("normal", { connect_s = 8 })
eq(r.ok, true, "normal: ok"); eq(r.why, nil, "normal: no reason"); eq(r.picture, nil, "normal: no picture asked")
eq(r.interrupted, false, "normal: not interrupted"); eq(k.plans, 1, "normal: plan handed over once")
eq(r.t - 1000, 10, "normal: done at the poll after the download")
r, k = case("with picture", { connect_s = 8, want = true })
eq(r.ok, true, "picture: ok"); eq(r.picture, true, "picture: there"); eq(k.spawned.picture, 1, "picture: one download")

r, k = case("no connection", {})
eq(r.ok, false, "no connection: failed"); eq(r.why, "no Wi-Fi connection", "no connection: why"); eq(r.t - 1000, 36, "no connection: gives up after 35 s")
r, k = case("silent server", { connect_s = 5, answers = { plan = { SILENT } } })
eq(r.ok, false, "silent: failed"); eq(r.why, "the server took too long", "silent: why"); eq(r.t - 1005, 26, "silent: 25 s")
r, k = case("second try", { connect_s = 5, answers = { plan = { { ok = false, why = "HTTP 500" }, PLAN } } })
eq(r.ok, true, "second try: ok"); eq(r.why, nil, "second try: no reason left"); eq(k.spawned.plan, 2, "second try: two downloads"); eq(k.plans, 1, "second try: handed over once")
r, k = case("three tries", { connect_s = 5, want = true, answers = { plan = { { ok = false, why = "HTTP 500" } } } })
eq(r.ok, false, "three tries: failed"); eq(r.why, "HTTP 500", "three tries: why"); eq(k.spawned.plan, 3, "three tries: no more"); eq(k.plans, 0, "three tries: nothing handed over")
eq(r.picture, nil, "three tries: no picture after a failed download"); eq(r.t - 1005, 3 * 1 + 2 * 2 + 1, "three tries: 2 s apart")
r = case("odd answer", { connect_s = 5, answers = { plan = { "junk" } } }); eq(r.ok, false, "odd answer: failed"); eq(r.why, "the download stopped", "odd answer: why")
r = case("no body", { connect_s = 5, answers = { plan = { { ok = true } } } }); eq(r.ok, false, "no body: failed")
r, k = case("refused plan", { connect_s = 5, plan = function() return false, "gym: at must be a time" end })
eq(r.ok, false, "refused: failed"); eq(r.why, "gym: at must be a time", "refused: why"); eq(k.spawned.plan, 1, "refused: no other try")
r = case("refused, old plan wants a picture", { connect_s = 5, want = true, plan = function() return false, "bad" end })
eq(r.ok, false, "refused + picture: failed"); eq(r.why, "bad", "refused + picture: why"); eq(r.picture, true, "refused + picture: still fetched")

r = case("refused, and no picture", { connect_s = 5, want = true, plan = function() return false, "bad" end, answers = { picture = { { ok = false, why = "not a PNG" } } } })
eq(r.why, "bad", "refused, no picture: the plan's reason stays"); eq(r.picture, false, "refused, no picture: says so"); eq(r.picture_why, "not a PNG", "refused, no picture: why")
r, k = case("picture fails", { connect_s = 5, want = true, answers = { picture = { { ok = false, why = "not a PNG" } } } })
eq(r.ok, true, "picture fails: ok"); eq(r.why, nil, "picture fails: plan has no reason"); eq(r.picture, false, "picture fails: says so")
eq(r.picture_why, "not a PNG", "picture fails: why"); eq(k.spawned.picture, 3, "picture fails: 3 tries")
r, k = case("picture silent", { connect_s = 5, want = true, answers = { picture = { SILENT } } })
eq(r.ok, true, "picture silent: ok"); eq(r.picture, false, "picture silent: failed"); eq(r.t - 1006, 46, "picture silent: 45 s")
r = case("new plan wants a picture", { connect_s = 5, plan = function(d) d.new = true; return true end, want = function(d) return d.new end })
eq(r.picture, true, "new plan: picture fetched")

-- Connected already, or again by itself
r, k = case("already connected", { connect_s = 0, want = true }); eq(r.ok, true, "already connected: ok"); eq(r.picture, true, "already connected: picture"); eq(r.t - 1000 <= 5, true, "already connected: quick")
r, k = case("reconnects", { connect_s = 12 }); eq(r.ok, true, "reconnects: ok"); eq(r.connect_s >= 12 and r.connect_s <= 13, true, "reconnects: how long connecting took")
k = kindle({ connect_s = 0, answers = { plan = { SILENT } } }); k.o:begin(); k.run(function() return k.children > 0 end); k.o:abort(); eq(k.switched, nil, "clock closed: not switched"); eq(k.children, 0, "clock closed: no download left")
k = kindle({ connect_s = 0, answers = { plan = { SILENT } } }); k.o:begin(); k.run(function() return k.children > 0 end); k.o:suspend(); k.o:resume(); r = k.run(); eq(k.switched, nil, "sleep: not switched"); eq(r.interrupted, true, "sleep: interrupted")

-- No connection: ask the Kindle for it, look around, ask once more
local function helped(d) return table.concat(d.help, " ") end
r, k = case("ask", { asks = 1 }); eq(r.ok, true, "ask: ok"); eq(helped(k), "ask1", "ask: at once, and only once"); eq(r.connect_s, 3, "ask: connected soon")
r, k = case("ask twice", { asks = 2 }); eq(r.ok, true, "ask twice: ok"); eq(helped(k), "ask1 scan11 ask18", "ask twice: with a look around in between")
r, k = case("ask, no network", {}); eq(r.why, "no Wi-Fi connection", "ask, no network: why"); eq(helped(k), "ask1 scan11 ask18", "ask, no network: no more than that"); eq(r.t - 1000, 36, "ask, no network: gives up after 35 s, and is done at the next poll")
r, k = case("ask, is connected", { connect_s = 0 }); eq(helped(k), "", "connected already: nothing to ask")
r, k = case("ask fails", { asks = 1, throw = { "ask", 1 } }); eq(r.ok, true, "ask fails: goes on"); eq(helped(k), "ask1 scan11 ask18", "ask fails: the next steps come")
r, k = case("no network to ask for yet", { asks = 4, unseen = 3 }); eq(r.ok, true, "slow scan: ok"); eq(helped(k), "ask1 scan11 ask18 ask21 ask24", "slow scan: the last one is repeated until there's a network to ask for")
r, k = case("never a network to ask for", { unseen = 99 }); eq(r.why, "no Wi-Fi connection", "never one: why"); eq(r.t - 1000, 36, "never one: gives up in time")
r, k = case("scan fails", { asks = 2, throw = { "scan", 1 } }); eq(r.ok, true, "scan fails: goes on")
do  -- a late poll does one step, and the next ones keep their distance
    local d = kindle({}); d.o:begin(); d.t = 1012; d.due = 1012; d.run(); eq(helped(d), "ask12 scan22 ask29", "a late poll: one step, then the same pauses")
end
r, k = case("ask in every check", { asks = 1 }, true); k.opts.connect_s, k.asks, k.help = nil, 0, {}; k.o:begin(); k.run(); eq(#k.help, 1, "the next check asks again"); eq(k.dones[2].ok, true, "the next check: ok")

r = case("no process", { connect_s = 5, spawn_fails = true }); eq(r.ok, false, "no process: failed"); eq(r.why, "no process", "no process: why")

-- Telling the server how the Kindle is: after the downloads, once, and it can't spoil them
r, k = case("status", { connect_s = 5, status = true }); eq(r.ok, true, "status: ok"); eq(r.status, true, "status: told"); eq(k.spawned.status, 1, "status: once"); eq(k.told and k.told.ok, true, "status: knows the plan came"); eq(k.told and k.told.connect_s, r.connect_s, "status: and how long connecting took")
r, k = case("status after a picture", { connect_s = 5, status = true, want = true }); eq(r.picture, true, "status, picture: there"); eq(k.told and k.told.picture, true, "status, picture: knows"); eq(r.status, true, "status, picture: told")
r, k = case("status, refused plan", { connect_s = 5, status = true, plan = function() return false, "bad" end }); eq(r.status, true, "status, refused: told"); eq(k.told and k.told.why, "bad", "status, refused: says why"); eq(r.why, "bad", "status, refused: why stays")
r, k = case("status, no picture", { connect_s = 5, status = true, want = true, answers = { picture = { { ok = false, why = "not a PNG" } } } }); eq(r.status, true, "status, no picture: told"); eq(k.told and k.told.picture_why, "not a PNG", "status, no picture: says why"); eq(k.spawned.picture, 3, "status, no picture: after 3 tries")
r, k = case("status, silent picture", { connect_s = 5, status = true, want = true, answers = { picture = { SILENT } } }); eq(r.status, true, "status, silent picture: told"); eq(r.picture, false, "status, silent picture: failed")
r, k = case("status, no plan", { connect_s = 5, status = true, answers = { plan = { { ok = false, why = "x" } } } }); eq(k.spawned.status, 0, "status, no plan: the server can't be reached, so no more waiting"); eq(r.status, nil, "status, no plan: not told")
r, k = case("status fails", { connect_s = 5, status = true, want = true, answers = { status = { { ok = false, why = "HTTP 500" } } } }); eq(r.ok, true, "status fails: plan ok"); eq(r.why, nil, "status fails: no reason on the plan"); eq(r.picture, true, "status fails: picture ok"); eq(r.status, nil, "status fails: not told"); eq(k.spawned.status, 1, "status fails: no second try")
r, k = case("status silent", { connect_s = 5, status = true, answers = { status = { SILENT } } }); eq(r.ok, true, "status silent: plan ok"); eq(r.t - 1006, 11, "status silent: 10 s at most")
r, k = case("want_status throws", { connect_s = 5, status = true, want = true, throw = { "want_status", 1 } }); eq(r.ok and r.picture, true, "want_status throws: no harm"); eq(r.picture_why, nil, "want_status throws: no reason")
r, k = case("status can't start", { connect_s = 5, status = true, want = true, throw = { "spawn_status", 1 } }); eq(r.ok and r.picture, true, "status can't start: no harm"); eq(r.picture_why, nil, "status can't start: no reason")

-- Set up for pictures alone: no plan is asked for, and ok is about the picture
local ONLY = { connect_s = 5, only = true, status = true, want = true }
local function only(name, o) for key, v in pairs(ONLY) do if o[key] == nil then o[key] = v end end return case("only pictures, " .. name, o) end
r, k = only("ok", { answers = { picture = { { ok = true, bytes = 9, body = "p-1.png", same = true } } } }); eq(r.ok, true, "only pictures: ok"); eq(r.pictures_only, true, "only pictures: says what it is"); eq(k.spawned.plan, 0, "only pictures: no plan"); eq(k.plans, 0, "only pictures: none handed over"); eq(r.picture, true, "only pictures: there"); eq(r.status, true, "only pictures: told"); eq(k.told.ok, true, "only pictures: that it worked")
eq(r.got and r.got.name, "p-1.png", "the picture's name"); eq(r.got and r.got.bytes, 9, "its size"); eq(r.got and r.got.same, true, "it's the one we have")
r = only("not wanted", { want = false }); eq(r.picture, true, "only pictures: always one")
r, k = only("fails", { answers = { picture = { { ok = false, why = "not a PNG" } } } }); eq(r.ok, false, "only pictures fails: failed"); eq(r.why, "not a PNG", "only pictures fails: why"); eq(r.picture, false, "only pictures fails: no picture"); eq(k.spawned.picture, 3, "only pictures fails: 3 tries"); eq(k.told.ok, false, "only pictures fails: told")
r = only("silent", { answers = { picture = { SILENT } } }); eq(r.ok, false, "only pictures silent: failed"); eq(r.why, "the server took too long", "only pictures silent: why")
r = only("no connection", { connect_s = false }); eq(r.why, "no Wi-Fi connection", "only pictures, no connection: why"); eq(r.picture, false, "only pictures, no connection: no picture")
r = only("want_plan throws", { throw = { "want_plan", 1 } }); eq(r.pictures_only, nil, "want_plan throws: a plan is asked for")
k = kindle({ connect_s = 5, only = true, takes = 3 }); k.o:begin(); k.run(function() return k.children > 0 end); k.o:suspend(); k.o:resume(); r = k.run(); clean(k, "only pictures, sleep"); eq(r.interrupted, true, "only pictures, sleep: interrupted"); eq(r.ok, false, "only pictures, sleep: not ok"); eq(k.o.planned, false, "only pictures, sleep: nothing known yet")
-- No use asking again: the server forgot this Kindle, and a new key didn't help
r, k = case("final", { connect_s = 5, want = true, answers = { picture = { { ok = false, why = "unknown", final = true }, PICTURE } } }); eq(k.spawned.picture, 1, "final: one try"); eq(r.picture_why, "unknown", "final: why"); eq(r.ok, true, "final: the plan is fine")

-- One object, check after check; also from inside done()
k = kindle({ connect_s = 3, done = function(d) if #d.dones < 3 then d.o:begin() end end }); k.o:begin(); k.run()
clean(k, "again from done()", 3); eq(k.plans, 3, "again: three plans")

-- Suspend and abort in every phase
local function at(phase, o)
    o.connect_s = 5; o.want = true; o.status = true; o.takes = 3
    local d = kindle(o); d.o:begin(); d.run(function() return d.o.phase == phase end)
    eq(d.o.phase, phase, phase .. ": reached"); return d
end
for _, phase in ipairs({ "connecting", "plan", "picture", "status", "closing" }) do
    local n = "suspend in " .. phase
    k = at(phase, {}); k.o:suspend()
    eq(k.children, 0, n .. ": download stopped"); eq(k.due, nil, n .. ": no polls"); eq(k.o:busy(), true, n .. ": still busy")
    eq(#k.dones, 0, n .. ": not done yet"); k.o:step(); k.o:suspend(); eq(k.due, nil, n .. ": a late poll is ignored"); eq(k.o:begin(), false, n .. ": no new check")
    k.t = k.t + 3000
    k.o:resume(); k.o:resume()
    r = k.run(); clean(k, n)
    local late = phase == "status" or phase == "closing"
    eq(r.interrupted, not late, n .. ": interrupted"); eq(r.ok, phase == "picture" or late, n .. ": ok is about the plan"); if late then eq(r.picture, true, n .. ": the picture stays"); eq(r.picture_why, nil, n .. ": no reason") end
    if phase == "picture" then eq(r.picture, false, n .. ": no picture"); eq(type(r.picture_why), "string", n .. ": picture why") end
    k = at(phase, {}); k.o:suspend(); k.o:resume(); k.run(function() return k.t > 1030 end); k.o:suspend(); k.o:resume(); k.run(); clean(k, n .. ", twice")
    k = at(phase, {}); k.o:suspend(); k.o:abort(); k.run(); clean(k, n .. ", then closed", 0)
    k = at(phase, {}); k.o:resume(); r = k.run(); clean(k, "stray resume in " .. phase); eq(r.ok and r.picture and not r.interrupted, true, "stray resume in " .. phase .. ": no harm")
    n = "abort in " .. phase
    k = at(phase, {}); k.o:abort(); eq(k.due, nil, n .. ": no polls"); k.run(); clean(k, n, 0)
    eq(k.o:begin(), true, n .. ": usable again"); k.run(); clean(k, n .. " and again")
end

-- The handlers may close the clock or see the Kindle go to sleep
for _, h in ipairs({ "plan", "want" }) do
    k = kindle({ connect_s = 5, [h] = function(d) d.o:abort(); return true end }); k.o:begin(); k.run(); clean(k, "abort in " .. h, 0)
    k = kindle({ connect_s = 5, [h] = function(d) d.o:suspend(); return true end }); k.o:begin(); k.run()
    eq(#k.dones, 0, "suspend in " .. h .. ": waits"); k.o:resume(); k.run(); clean(k, "suspend in " .. h)
end

-- Anything may throw, at any call: still done() once, nothing left behind
for _, name in ipairs({ "now", "connected", "ask", "spawn", "poll", "kill", "schedule", "unschedule", "plan", "want_picture", "want_status", "spawn_status" }) do
    for n = 1, 20 do
        for _, always in ipairs({ false, true }) do
            for _, answers in ipairs({ {}, { plan = { SILENT } }, { picture = { SILENT } }, { status = { SILENT } } }) do
                local what = ("%s throws at call %d%s"):format(name, n, always and " and on" or "")
                k = kindle({ connect_s = 3, want = true, status = true, answers = answers, throw = { name, n, always = always and n == 1 } })
                eq(k.o:begin(), true, what .. ": begins"); k.run(); clean(k, what)
            end
        end
    end
end
for _, phase in ipairs({ "connecting", "plan", "picture", "status", "closing" }) do
    for _, name in ipairs({ "now", "connected", "kill", "unschedule", "schedule" }) do
        local o = {}; k = at(phase, o); o.throw = { name, 1, always = true }
        k.o:suspend(); k.o:resume(); k.run(); clean(k, name .. " throws at a suspend in " .. phase)
        o = {}; k = at(phase, o); o.throw = { name, 1, always = true }; k.o:abort(); k.run(); clean(k, name .. " throws at an abort in " .. phase, 0)
    end
end
r = case("plan handler throws", { connect_s = 5, throw = { "plan", 1 } }); eq(r.ok, false, "handler throws: failed"); eq(r.why:match("^error in test_online%.lua:%d+$") ~= nil, true, "handler throws: names the line only: " .. r.why)
r = case("want_picture throws", { connect_s = 5, throw = { "want_picture", 1 } }); eq(r.ok, true, "want_picture throws: the plan stays ok"); eq(r.picture, false, "want_picture throws: no picture")
-- A mistake in done() itself reaches the caller, but the check is over.
k = kindle({ connect_s = 5, done = function() error("oops") end }); k.o:begin(); eq(pcall(k.run), false, "done() throws: not hidden"); clean(k, "done() throws")

print(("%d passed, %d failed"):format(pass, fail)); os.exit(fail == 0 and 0 or 1)
