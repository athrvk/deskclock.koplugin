-- Switched off in KOReader's Plugin management (its real one): the clock stops at once and stays
-- away, though KOReader keeps loading the plugin for every view until it restarts.
-- Run: cd tests && TZ=UTC luajit test_off.lua
-- Needs KOReader's files: KOREADER_DIR, or ~/koreader-emu/app/lib/koreader.
package.path = "./?.lua;../?.lua;" .. package.path
local Sim = require("sim")
local dir = os.getenv("KOREADER_DIR") or (os.getenv("HOME") or "") .. "/koreader-emu/app/lib/koreader"
local file = dir .. "/frontend/pluginloader.lua"
local f = io.open(file, "rb")
if not f then print("skipped: no KOReader in " .. dir) return end
f:close()

local pass, fail = 0, 0
local function eq(a, b, msg)
    if a == b then pass = pass + 1 else fail = fail + 1; print(("FAIL %s: got %s, want %s"):format(msg, tostring(a), tostring(b))) end
end
local START = os.time{ year = 2026, month = 12, day = 14, hour = 12 }
local LATER = START + 1700   -- long after the idle clock would have come

-- KOReader's Plugin management with our plugin in it.
local function manage(D)
    package.loaded.dbg = package.loaded.dbg or {}
    local Loader = assert(loadfile(file))()
    Loader.show_info = false   -- no question about restarting
    Loader.enabled_plugins, Loader.disabled_plugins = { { name = "deskclock", fullname = "Desk clock", description = "", path = "x" } }, {}
    Loader.loaded_plugins = { deskclock = D.plugin }
    return Loader
end
local off = {}   -- the ways to switch it off
function off.untick(D) manage(D):genPluginManagerSubItem()[2].sub_item_table[1].callback() end
-- No instance to tell.
function off.untold(D) local L = manage(D); L.loaded_plugins = {}; L:genPluginManagerSubItem()[2].sub_item_table[1].callback() end
-- Its dialog; "Delete plugin" leaves no setting behind.
local function dialog(button) return function(D)
    local L = manage(D)
    D.store.plugins_disabled = D.store.plugins_disabled or {}
    package.loaded["ffi/util"].purgeDir = function() return true end
    L:showPluginDialog(L:genPluginManagerSubItem() and L.all_plugins[1], { updateItems = function() end })
    D.confirm = nil; D.tap(button)
    if D.confirm then D.confirm.ok_callback() end
end end
off.disable, off.delete = dialog("Disable plugin"), dialog("Delete plugin")

-- KOReader opens a book or the file browser: a new instance.
local function next_view(D)
    D.plugin:onCloseWidget()
    D.plugin = setmetatable({ ui = D.plugin.ui }, getmetatable(D.plugin)); D.plugin:init()
end
local function press(D) D.dev:intoScreenSaver(2) end
local function running(D) return D.ctl ~= nil and D.ctl.active end

-- A pretend Kindle (or not) that locks to the clock; the events in `at`. o.by_hand: a clock started from the menu.
local function run(name, o)
    o.start, o.hours, o.power_hook, o.light = START, 0.5, true, 5
    o.idle, o.suspend_after, o.settings = true, 1200, { frontlight_off = true }
    o.before = function(m, D)
        D.dev, D.share, D.told = m.device, m.pluginshare, 0
        D.powerd.resetT1Timeout = function() D.told = D.told + 1 end
        D.powerd.turnOffFrontlight = function() D.light = 0 end
        D.powerd.turnOnFrontlight = function() D.light = 5 end
        D.powerd.frontlightIntensity = function() return 5 end
        if o.online then m.deskclock_location = { online = function() return true end, stale = function() return false end } end
        local leftovers = m.deskclock_sleeper.restore_leftovers
        m.deskclock_sleeper.restore_leftovers = function() D.cleaned = (D.cleaned or 0) + 1; return leftovers() end
    end
    local D = Sim.run(o)
    eq(#D.errors, 0, name .. ": no errors " .. tostring(D.errors[1]))
    return D
end
local function restored(D, name)
    eq(running(D), false, name .. ": no clock"); eq(D.pss or 0, 0, name .. ": screensaver restored"); eq(D.state, nil, name .. ": nothing left to restore")
    eq(D.share.keepalive, nil, name .. ": keep-alive restored"); eq(D.share.pause_auto_suspend, nil, name .. ": auto-suspend restored")
    eq(D.light, 5, name .. ": light restored"); eq(D.dev.input.event_map[116], nil, name .. ": power key given back"); eq(D.key_opens or 0, D.key_closes or 0, name .. ": its device closed")
end

-- Nothing runs: from then on the idle time, the power button and the menu are KOReader's.
for _, c in ipairs({ { "untick" }, { "untold" }, { "disable" }, { "delete" }, { "untick", not_kindle = true } }) do
    local name = c[1] .. (c.not_kindle and ", not a Kindle" or "")
    for _, view in ipairs({ "same view", "next view" }) do
        local told
        local D = run(name .. ", " .. view, { not_kindle = c.not_kindle, at = {
            { START + 60, function(D) off[c[1]](D); told, D.cleaned = D.told, 0; if view == "next view" then next_view(D) end end },
            { START + 70, function(D) D.start() end },
            { LATER, function(D) D.idle_shown = #D.frames; press(D) end },
            { LATER + 20, function(D) D.dev:outofScreenSaver(1) end } } })
        name = c[1] .. (c.not_kindle and ", not a Kindle" or "") .. ", " .. view
        eq(D.idle_shown, 0, name .. ": no clock by itself or from the menu"); eq(#D.frames, 0, name .. ": none on the power button")
        eq(D.screensaver, 1, name .. ": KOReader's screensaver"); eq(D.resumes, 1, name .. ": and its way back"); eq(D.wake_asks, nil, name .. ": powerd left alone")
        eq(D.told, told, name .. ": the Kindle isn't told it's in use")
        local items = {}; D.plugin:addToMainMenu(items); local on = items.deskclock.enabled_func
        eq(on and on(), false, name .. ": its menu is grey")
        if view == "next view" and not c.not_kindle then eq(D.cleaned, 1, name .. ": still cleans up after a crash") end
    end
end

-- A clock runs: it closes the way it always does.
local net = { plan = function() return nil, "no answer" end }
for _, c in ipairs({
    { "the lock screen", at = 2 },
    { "started by hand", by_hand = true, at = 2 },
    { "a check runs", by_hand = true, net = net, at = 2 },
    { "waits for powerd", at = 0.1 },
    { "powerd is late", late = 3, at = 1 },
    { "powerd doesn't come back", wake_fails = true, at = 1, screensaver = 1 },
}) do
    local D = run(c[1], { late = c.late, wake_fails = c.wake_fails, net = c.net, gives_up = c.net and true, at = {
        { START + 60, function(D) if c.by_hand then D.start() else D.pst = "screenSaver"; press(D) end end },
        { START + 60 + c.at, function(D)
            D.was = running(D) and (not c.net or D.child ~= nil); D.link = not c.net
            off.untick(D); restored(D, c[1])
        end } } })
    eq(D.was, true, c[1] .. ": it ran"); restored(D, c[1] .. ", later")
    eq(D.screensaver or 0, c.screensaver or 0, c[1] .. ": KOReader's screensaver only if powerd stays there"); eq(D.resumes, nil, c[1] .. ": no Resume without a Suspend")
    if c.net then eq(D.child, nil, c[1] .. ": the download ended"); eq(#D.asks, 1, c[1] .. ": asks for the connection it had") end
end
-- The menu's own work with the server ends, too.
for _, c in ipairs({ { "Sync with TRMNL", net = net }, { "Connect", connect = { setup = net.plan } } }) do
    local was
    local D = run(c[1], { net = c.net, connect = c.connect, online = true, at = { { START + 60, function(D)
        for _, top in ipairs(D.menu()) do if top.text_func and top.text_func():find("^TRMNL") then
            for _, it in ipairs(top.sub_item_table) do if (it.text or it.text_func()) == c[1] then it.callback() end end
        end end
    end }, { START + 63, function(D) was = D.child ~= nil; off.untick(D); left = D.child end } } })
    eq(was, true, c[1] .. ": it ran"); eq(left, nil, c[1] .. ": its download ended"); eq(D.open(D.dialog), false, c[1] .. ": no box left")
end
Sim.clean()

print(("%d passed, %d failed"):format(pass, fail))
os.exit(fail == 0 and 0 or 1)
