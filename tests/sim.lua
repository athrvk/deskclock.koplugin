--[[
A pretend Kindle with virtual time for testing main.lua: the real main.lua,
deskclock_screen.lua (without painting) and My day modules run against
stand-ins for KOReader and the hardware.

Sim.run{
  start = epoch, hours = n,
  settings = { ... },            -- the clock's settings
  store = table,                 -- or: KOReader's settings, kept between runs
  plan = "text",                 -- plan file at the start (Lua syntax, see decode)
  files = D.files,               -- or: the files an earlier run left
  light = 5,                     -- it has a front light (0-24), at this level
  left = { blink = 5 },          -- the state a crashed run left behind
  not_kindle = true,             -- some other device
  light_sticks = true,           -- its first way back down is lost, without an error
  idle = true,                   -- started by the idle clock, not by hand
  at = { { epoch, "press" | "tap" | function(D) end }, ... },
  before = function(modules),    -- change a module before the clock starts
  wifi = 0,                      -- Wi-Fi is off when the clock starts
  stale = 13,                    -- after a deep sleep it still says "connected" for so long
  gives_up = true,               -- its first deep sleep cuts the connection, and it only
                                 -- comes back when asked (as on 2026-12-14), 2 s later
  net = {                        -- it is set up to go online (see below)
    plan = function(D) end,      -- the server's answer: the plan's text, or nil and why
    picture = function(D) end,   -- true, or nil and why; a box is found unless no_box
                                 -- (any of these can also return a whole answer, a table)
    connect = 10, sticks = bool, -- seconds until connected; the radio never goes off
    no_plan = true,              -- the account file has a server and its key only
  },
  connect = { setup = , picture = }, -- it isn't set up yet, but this server answers "Connect"
  upright = true,                -- the Kindle stands upright
  cover = true,                  -- there is a book with a cover (or a function: load)
}
returns D: frames { t, view, mode, inverted }, flashes, wakes, errors, warnings,
active, ctl, store, put(text) (write the plan file), online = { { t, what, key } }
(downloads), account (what the account file holds), message, confirm, dialog and
boxes (what was shown last, and is open now), pictures and covers (held in memory now), covers_loaded (for the
clock on which side), slept_online (deep sleep with Wi-Fi on), asks (when the
Kindle was asked to connect), linked() (is it connected).
]]
local Sim = {}
local real_time = os.time
local dirs = {}

-- Remove the plan folders of every run.
function Sim.clean() for _, d in ipairs(dirs) do os.execute("rm -rf '" .. d .. "'") end end

function Sim.run(o)
    for k in pairs(package.loaded) do
        if k:find("^deskclock") then package.loaded[k] = nil end
    end
    local D = { wall = o.start, mono = 0, q = {}, seq = 0, frames = {}, wakes = {}, errors = {}, warnings = {}, inverted = 0, alarm = false, saves = 0 }
    local events = {}
    for _, e in ipairs(o.at or {}) do events[#events + 1] = e end
    table.sort(events, function(a, b) return a[1] < b[1] end)
    os.time = function(t) if t then return real_time(t) end return math.floor(D.wall) end

    -- files
    local times, texts = o.files and o.files.times or {}, o.files and o.files.texts or {}
    if o.files then D.dir = o.files.dir else
        local p = io.popen("mktemp -d"); D.dir = p:read("*l"); p:close()
        dirs[#dirs + 1] = D.dir
    end
    D.files = { dir = D.dir, times = times, texts = texts }
    function D.put(text)
        local path = D.dir .. "/deskclock-plan.json"
        local f = assert(io.open(path, "wb")); f:write(text); f:close()
        times[path], texts[path] = math.floor(D.wall), text
    end
    if o.plan then D.put(o.plan) end

    -- KOReader
    local UI = { event_hook = { registerWidget = function() end }, _window_stack = {} }
    function UI:scheduleIn(s, f) D.seq = D.seq + 1; D.q[#D.q + 1] = { at = D.mono + s, n = D.seq, f = f } end
    function UI:nextTick(f) self:scheduleIn(0, f) end
    function UI:unschedule(f) for i = #D.q, 1, -1 do if D.q[i].f == f then table.remove(D.q, i) end end end
    D.boxes = {}
    function UI:show(w)
        if w == D.screen then return D.record("show") end
        D.boxes[w] = true
        if w.ok_callback then D.confirm = w elseif w.buttons then D.dialog = w end
        if w.text then D.message = w.text end
    end
    function UI:close(w) if D.boxes[w] then D.boxes[w] = nil; if w.onCloseWidget then w:onCloseWidget() end end end
    function D.open(w) return w ~= nil and D.boxes[w] or false end
    -- What somebody typed, and the button they tapped.
    function D.type(text, button) local w = D.dialog; w.typed = text; D.tap(button) end
    function D.tap(button) for _, row in ipairs(D.dialog.buttons) do for _, b in ipairs(row) do if b.text == button then return b.callback() end end end error("no button " .. button) end
    function UI:setDirty() end
    function UI:forceRePaint() if D.screen then D.record(D.mode) end end
    function UI:waitForVSync() D.wall = D.wall + 0.4; D.mono = D.mono + 0.4 end
    function D.record(mode)
        local inv = D.screen.inverted
        if inv then D.inverted = D.inverted + 1 end
        D.frames[#D.frames + 1] = { t = math.floor(D.wall), mode = mode, inverted = inv,
            view = D.ctl:dayView(os.time()), controls = D.ctl:controlsVisible(), face = D.ctl:faceId() }
    end
    local function new(_, w) return w end
    local face = { ftsize = { getHeightAndAscender = function() return 100, 80 end, hasGlyph = function() return false end }, size = 10, orig_size = 10 }
    local function log(list) return function(...)
        local t = { ... }; for i = 1, select("#", ...) do t[i] = tostring(t[i]) end
        list[#list + 1] = table.concat(t, " ")
    end end
    D.light, D.lights, D.states = o.light, {}, {}
    D.powerd = { fl_min = 0, fl_max = 24, fl_intensity = o.light,
        _decideFrontlightState = function(pd) pd.is_fl_on = D.light > 0 end,
        isFrontlightOn = function() return D.light > 0 end,
        frontlightIntensityHW = function() return D.light end,
        setIntensityHW = function(_, v)
            D.lights[#D.lights + 1] = v
            if v == o.light and D.light ~= v and not D.stuck and o.light_sticks then D.stuck = true else D.light = v end
            D.states[#D.states + 1] = D.state and D.state.blink or "-"   -- what a crash now would restore
        end }
    local store = o.store or {}
    store.deskclock = store.deskclock or {}
    for k, v in pairs(o.settings or {}) do store.deskclock[k] = v end
    -- The old way, on its way out: the clock switches Wi-Fi itself. Only where a test asks for it.
    store.deskclock.airplane = o.airplane or nil
    if o.idle then store.deskclock.idle_clock = true; store.auto_suspend_timeout_seconds = o.suspend_after or 75 end   -- takes over 15 s before
    D.store = store
    _G.G_reader_settings = {
        readSetting = function(_, k, d) if store[k] == nil then return d end return store[k] end,
        saveSetting = function(_, k, v) store[k] = v; D.saves = D.saves + 1 end,
        isTrue = function(_, k) return store[k] == true end,
        -- what a crash now would leave of the checks' memory
        flush = function() D.on_disk = (store.deskclock.myday_checks or {}).last; D.flushes = (D.flushes or 0) + 1 end,
    }
    for name, v in pairs({
        ["ffi/blitbuffer"] = setmetatable({ gray = function(g) return g end }, { __index = function() return 0 end }),
        device = { isKindle = function() return not o.not_kindle end, hasFrontlight = function() return o.light ~= nil end,
            getPowerDevice = function() return D.powerd end,
            screen = { getWidth = function() return o.upright and 1236 or 1648 end, getHeight = function() return o.upright and 1648 or 1236 end } },
        pluginshare = {}, ["ui/uimanager"] = UI, ["ui/font"] = { getFace = function() return face end },
        ["ui/geometry"] = { new = new }, ["ui/gesturerange"] = { new = new }, ["ui/rendertext"] = {},
        ["ui/widget/textwidget"] = { new = new }, ["ui/widget/infomessage"] = { new = new },
        ["ui/widget/confirmbox"] = { new = new }, ["ui/widget/inputdialog"] = { new = function(_, w) w.getInputText = function() return w.typed or w.input or "" end; w.onShowKeyboard = function() end; return w end },
        ["ui/widget/buttondialog"] = { new = function(_, w) w.setTitle = function(b, s) b.title = s; D.titles = (D.titles or 0) + 1 end; return w end },
        ["ui/widget/spinwidget"] = { new = function(_, w) D.spin = w; return w end },
        ["ui/widget/container/widgetcontainer"] = { extend = function(_, t) t.__index = t; return t end },
        ["ui/widget/container/inputcontainer"] = { extend = function(base, t) t.__index = t; return setmetatable(t, { __index = base }) end },
        logger = { info = function() end, dbg = function() end, warn = log(D.warnings), err = log(D.errors) },
        -- A file the plugin wrote itself gets its time here, when it is looked at.
        ["libs/libkoreader-lfs"] = { attributes = function(path, what)
            local f = what == "modification" and io.open(path, "rb")
            if not f then return nil end
            local text = f:read("*a"); f:close()
            if texts[path] ~= text then texts[path] = text; times[path] = math.floor(D.wall) end
            return times[path]
        end },
        datastorage = { getSettingsDir = function() return D.dir end },
        -- Stand-in for KOReader's JSON reader: plans in these tests are Lua tables.
        json = { decode = function(s) return assert(loadstring("return " .. s))() end },
        gettext = setmetatable({}, { __call = function(_, s) return s end }),
        ["ffi/util"] = { usleep = function(us) D.wall = D.wall + us / 1e6; D.mono = D.mono + us / 1e6 end, template = function(s, ...) local a = { ... }; return (s:gsub("%%(%d)", function(i) return tostring(a[tonumber(i)]) end)) end },
        deskclock_sleeper = {
            BATT = "x", save_state = function(t) D.state = {}; for k, v in pairs(t) do D.state[k] = v end end, clear_state = function() D.state = nil end,
            wifi_enabled = function() return D.wifi end,
            set_wifi = function(on) on = on and 1 or 0; D.switched = (D.switched or 0) + 1; if on == 0 then D.offs = (D.offs or 0) + 1 end; if on ~= D.wifi then D.wifi, D.wifi_at = on, D.mono end end,
            prevent_screensaver = function() return D.pss or 0 end, set_prevent_screensaver = function(v) D.pss = v end,
            powerd_state = function() return "active" end, restore_leftovers = function() return o.left end,
            start_watchdog = function() end, stop_watchdog = function() end, clear_alarm = function() end,
            alarm_armed = function() return false end, touch_irqs = function() return 0 end, irq_snapshot = function() return {} end,
            resume_paused = function() end, pause_apps = function() end, suspend_failure_info = function() return "", "", "" end,
            battery_percent = function() return o.battery or 70 end, charging = function() return false end,
            battery_snapshot = function() return {} end, append_line = function() return true end,
            rtc_sleep = function(s)
                if o.gives_up then D.stale, D.link = o.stale and D.mono + o.stale, false end
                if D.wifi == 1 and store.deskclock.airplane then D.slept_online = true end
                if D.wifi == 0 and D.wifi_at > 0 and D.mono - D.wifi_at < 21 then D.slept_early = math.floor(D.wall) end
                local e = events[1]
                local wake = D.wall + s
                if e and e[1] < wake then                   -- something happens while it sleeps
                    if e[2] == "press" then
                        table.remove(events, 1); D.wall = math.max(D.wall + 4, e[1]); return
                    elseif type(e[2]) == "function" then
                        table.remove(events, 1); D.wall = math.max(D.wall, e[1]); e[2](D)
                    else error("a tap while asleep at " .. os.date("%H:%M:%S", e[1])) end
                end
                D.wall = wake; D.wakes[#D.wakes + 1] = math.floor(wake)
            end,
        },
    }) do package.loaded[name] = v end

    -- Wi-Fi's connection, when the clock leaves the switch alone
    D.link, D.asks, D.knows = true, {}, false
    function D.linked() return D.wifi == 1 and (D.link == true or type(D.link) == "number" and D.mono >= D.link) end
    package.loaded.deskclock_wifi = {
        connected = function() if D.linked() or D.stale and D.mono < D.stale then D.knows = true; return true end return false end,
        ask = function()
            if D.wifi ~= 1 or D.linked() or D.stale and D.mono < D.stale or not D.knows then return false end
            D.asks[#D.asks + 1] = math.floor(D.wall); if not o.no_network then D.link = D.mono + 2 end
            return true
        end,
        scan = function() end,
    }

    -- the internet
    D.wifi, D.wifi_at, D.online, D.pictures = o.wifi or 1, 0, {}, 0
    if o.net then D.account = { server = "http://old.example", key = "OLD", plan = not o.net.no_plan and "http://old.example/plan" or nil, log = o.net.log, id = o.net.id, paired = o.net.paired } end
    if o.files and o.files.account then D.account = o.files.account end
    package.loaded.deskclock_net = setmetatable({
        account = function()
            local a = D.account
            return a and { server = a.server, key = a.key, plan = a.plan, id = a.id, paired = a.paired, turn = 90, log = a.log } or nil, "not set up", D.unreadable
        end,
        change_account = function(path, _, change)
            assert(path:find("/deskclock%-account%.json$"))
            if o.cant_save then return nil, "the account file can't be saved" end
            local t = {}; for k, v in pairs(D.account or {}) do t[k] = v end
            if change(t) == false then return true end
            if not t.server then t.log, t.paired = nil, nil end
            D.account, D.writes = (t.plan or t.server) and t or nil, (D.writes or 0) + 1; D.files.account = D.account
            return true
        end,
        own_address = function() return not o.no_address and "AA:BB:CC:00:11:22" or nil end,
        plan_text = function(body) return body end,
        env = function(account, opts)
            local net, sl = o.net, package.loaded.deskclock_sleeper
            if o.connect and not (net and account.key == "OLD") then net = o.connect end
            return {
                now = function() return D.mono end, set_wifi = function(on) sl.set_wifi(on) end,
                leave_on = opts.leave_on,
                ask = package.loaded.deskclock_wifi.ask, scan = package.loaded.deskclock_wifi.scan,
                connected = function() if o.gives_up then return package.loaded.deskclock_wifi.connected() end return D.wifi == 1 and D.mono - D.wifi_at >= (net.connect or 10) end,
                radio_off = function() return D.wifi == 0 and not (net.sticks == true or net.sticks and D.wall < net.sticks) and D.mono - D.wifi_at >= 1 end,
                spawn = function(what, result) D.online[#D.online + 1] = { t = math.floor(D.wall), what = what, on_disk = D.on_disk, key = account.key, id = account.id, server = account.server, have = opts.have and opts.have(), result = result, unsent = opts.unsent and opts.unsent() }; D.twice = D.twice or D.child ~= nil; D.child = what; return { what = what, at = D.mono + 4 } end,
                poll = function(c)
                    if D.mono < c.at then return false end
                    D.child = nil
                    local body, why = (net[c.what] or function() return nil, "no answer" end)(D)
                    local a = type(body) == "table" and body or { ok = body ~= nil, body = body, why = why }
                    if c.what == "picture" and a.ok and not a.same then local f = assert(io.open(opts.picture_path, "wb")); f:write(tostring(account.key)); f:close() end
                    return true, a
                end,
                kill = function() D.child = nil end,
                schedule = opts.schedule, unschedule = opts.unschedule,
            }
        end,
    }, { __index = dofile("../deskclock_net.lua") })
    package.loaded.deskclock_picture = {
        load = function(path, W, H, turn)
            D.loads = (D.loads or 0) + 1
            local net = o.net or o.connect
            if not net then return nil, "no picture" end
            if net.damaged then return nil, "the picture is damaged" end
            assert(turn == 90)
            -- Upright, a picture made for a Kindle on its side has no good box.
            if W < H then assert(o.upright and W == 1236 and H == 1648); return nil, "no box", true end
            assert(W == 1648 and H == 1236)
            if net.no_box then return nil, "no box", true end
            local f = io.open(path, "rb"); D.shown_of = f and f:read("*a"); if f then f:close() end   -- whose picture it is
            D.pictures = D.pictures + 1
            return { bb = {}, box = { x = 12, y = 12, w = 806, h = 1212 } }
        end,
        free = function(p) assert(p.bb, "freed twice"); p.bb = nil; D.pictures = D.pictures - 1 end,
    }

    D.covers, D.covers_loaded = 0, ""
    package.loaded.deskclock_cover = {
        load = function(c)
            D.covers_loaded = D.covers_loaded .. c.side .. " "
            assert(c.W == 1648 and c.H == 1236 and c.memory == store.deskclock.myday_cover and c.file:match("%.png$"))
            c.save()
            if not o.cover then return nil, "no book was read yet" end
            if type(o.cover) == "function" then o.cover() end
            D.covers = D.covers + 1
            return { bb = {}, cover = true, box = { x = c.side == "left" and 0 or 824, y = 0, w = 824, h = 1236 } }
        end,
        free = function(p) assert(p.bb, "freed twice"); p.bb = nil; D.covers = D.covers - 1 end,
    }

    local CS = require("deskclock_screen")
    CS.new = function(cls, w)
        D.ctl = w.controller
        D.screen = setmetatable(w, { __index = cls }); D.screen:init()
        D.screen.refresh = function(_, mode) D.mode = mode end
        return D.screen
    end
    if o.before then o.before(package.loaded, D) end

    local Plugin = dofile("../main.lua")
    local plugin = setmetatable({ ui = { menu = { registerToMainMenu = function() end } } }, Plugin)
    D.plugin = plugin
    function D.menu() local items = {}; plugin:addToMainMenu(items); return items.deskclock.sub_item_table end
    function D.start() for _, it in ipairs(D.menu()) do if it.text == "Start desk clock" then it.callback() end end end
    if o.idle then plugin:init() else D.start() end

    local limit = o.start + (o.hours or 1) * 3600
    while D.wall < limit and (#D.q > 0 or #events > 0) do
        table.sort(D.q, function(a, b) if a.at ~= b.at then return a.at < b.at end return a.n < b.n end)
        local q, e = D.q[1], events[1]
        if e and (not q or e[1] <= D.wall + math.max(0, q.at - D.mono)) then
            local gap = math.max(0, e[1] - D.wall)
            D.wall, D.mono = D.wall + gap, D.mono + gap
            table.remove(events, 1)
            if e[2] == "tap" then D.screen:onTap(nil, { pos = { x = 800, y = 600 } })
            elseif e[2] == "press" then plugin:onInputEvent(); D.awake_press = true
            else e[2](D) end
        else
            table.remove(D.q, 1)
            if q.at > D.mono then D.wall, D.mono = D.wall + q.at - D.mono, q.at end
            q.f()
        end
    end
    os.time = real_time
    os.remove("/tmp/deskclock-picture.png"); D.test_left = os.remove("/tmp/deskclock-picture.png.test") and true or false
    D.active = D.ctl and D.ctl.active or false
    D.flashes = D.inverted / 3      -- one alert inverts the screen three times
    return D
end

return Sim
