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
    connect = 10,              -- seconds a check waits for its connection (unset: there at once)
    no_plan = true,              -- the account file has a server and its key only
    upright_key = "UP",          -- and a second entry for the Kindle upright (upright_id too)
    wide = true,                 -- its pictures are wider than high (else tall, as LaraPaper's);
                                 -- one answer can say shape = "wide", "tall" or "square" for itself,
                                 -- or raw = true: a file without a PNG header
    turn = 0,                    -- the account's turn (else 90); 0: the server draws it as it shows
  },
  connect = { setup = , picture = }, -- it isn't set up yet, but this server answers "Connect"
  upright = true,                -- the Kindle stands upright; D.upright turns it while it runs
  square = true,                 -- its screen is square (1236 x 1236)
  cover = true,                  -- there is a book with a cover (or a function: load)
}
returns D: frames { t, view, mode, inverted }, flashes, wakes, errors, warnings,
active, ctl, store, put(text) (write the plan file), online = { { t, what, key } }
(downloads; key = the one sent, path = where it went, have = what have(name) said for the
last picture's name; a picture file holds a PNG header of its
shape, then "|" and the key), kills (the files of killed downloads), when(f) (f on the pretend clock), account (what the account file holds), message, confirm, dialog and
boxes (what was shown last, and is open now), pictures and covers (held in memory now), covers_loaded (for the
clock on which side), slept_busy (deep sleep with a download running), switched
(the clock turned a Wi-Fi switch, which it must not), asks (when the
Kindle was asked to connect), linked() (is it connected).
]]
local Sim = {}
local real_time = os.time
local dirs = {}

-- Remove the plan folders of every run.
-- A PNG's first 24 bytes, for a picture of w x h.
function Sim.png(w, h)
    local function u32(n) return string.char(math.floor(n / 16777216) % 256, math.floor(n / 65536) % 256, math.floor(n / 256) % 256, n % 256) end
    return "\137PNG\r\n\26\n\0\0\0\13IHDR" .. u32(w) .. u32(h)
end

function Sim.clean() for _, d in ipairs(dirs) do os.execute("rm -rf '" .. d .. "'") end end

function Sim.run(o)
    for k in pairs(package.loaded) do
        if k:find("^deskclock") then package.loaded[k] = nil end
    end
    local D = { upright = o.upright, wall = o.start, mono = 0, q = {}, seq = 0, frames = {}, wakes = {}, errors = {}, warnings = {}, inverted = 0, alarm = false, saves = 0 }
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
    D.files = { dir = D.dir, times = times, texts = texts, pictures = {} }
    -- /tmp stays as an earlier run left it: the same boot
    for path, text in pairs(o.files and o.files.pictures or {}) do local f = assert(io.open(path, "wb")); f:write(text); f:close() end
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
    -- KOReader's own sleep: on a Kindle it presses the power button for powerd (powerButton 1).
    function UI:suspend() D.suspends = (D.suspends or 0) + 1
        self:scheduleIn(0.1, function() local dev = package.loaded.device; if dev.intoScreenSaver then D.pst = "screenSaver"; dev:intoScreenSaver(2) end end)
    end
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
        beforeSuspend = function() D.before_suspend = (D.before_suspend or 0) + 1 end,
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
            -- KOReader's Kindle: the power button's way to its screensaver (see hook_power_button in main.lua)
            intoScreenSaver = o.power_hook and function(dev) D.screensaver = (D.screensaver or 0) + 1; dev.screen_saver_mode = true end or nil,
            outofScreenSaver = o.power_hook and function(dev) D.resumes = (D.resumes or 0) + 1; dev.screen_saver_mode = false end or nil,
            -- KOReader's input: it opened the touch screen only (D.key_opens/D.key_closes count the rest)
            input = { event_map = {}, event_map_adapter = {}, opened_devices = { ["/dev/input/event1"] = 3 },
                open = function(inp, path) if o.open_fails then error("open failed") end D.key_opens = (D.key_opens or 0) + 1; inp.opened_devices[path] = 4 end,
                close = function(inp, path) D.key_closes = (D.key_closes or 0) + 1; inp.opened_devices[path] = nil end },
            screen = { getWidth = function() return (D.upright or o.square) and 1236 or 1648 end, getHeight = function() return D.upright and 1648 or 1236 end } },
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
            wifi_back_on = function() D.switched = true end,   -- only for what a crashed run of an earlier version left
            prevent_screensaver = function() return D.pss or 0 end, set_prevent_screensaver = function(v) D.pss = v end,
            -- powerd: D.pst is its state ("active" unless a test sets it). Asked to wake up, it
            -- goes back to "active" and sends OutOfSS (o.late s later, default 0.2), unless o.wake_fails.
            powerd_state = function() return D.pst or "active" end, restore_leftovers = function() return o.left end,
            powerd_wake = function()
                D.wake_asks = (D.wake_asks or 0) + 1
                if o.wake_fails then return end
                D.pst = nil
                UI:scheduleIn(o.late or 0.2, function() local dev = package.loaded.device; if dev.outofScreenSaver then dev:outofScreenSaver(1) end end)
            end,
            start_watchdog = function() end, stop_watchdog = function() end, clear_alarm = function() end,
            alarm_armed = function() return false end, touch_irqs = function() return 0 end, irq_snapshot = function() return {} end,
            -- an early wake: "press" was the power key, "charge" a charger (D.cause)
            wake_cause = function() return D.cause end,
            power_key_device = function() return not o.no_power_key and "/dev/input/event0" or nil end,
            -- the cover: D.cover = "closed" (a "cover" event while it sleeps closes it and wakes it)
            cover_state = function() return D.cover == "closed" and "1/1" or "0/0" end,
            resume_paused = function() end, pause_apps = function() end, suspend_failure_info = function() return "", "", "" end,
            battery_percent = function() return o.battery or 70 end, charging = function() return false end,
            battery_snapshot = function() return {} end, append_line = function() return true end,
            rtc_sleep = function(s)
                if o.gives_up then D.stale, D.link = o.stale and D.mono + o.stale, false end
                if D.child then D.slept_busy = math.floor(D.wall) end
                local wake = D.wall + s
                while events[1] and events[1][1] < wake do  -- things happen while it sleeps
                    local e = events[1]
                    if e[2] == "press" or e[2] == "charge" or e[2] == "cover" then
                        D.cause = e[2] == "press" and "power" or e[2] == "cover" and "cover" or "other"
                        if e[2] == "cover" then D.cover = "closed" end
                        -- the press that woke it can come in as a key event too, once awake
                        if e[2] == "press" and o.key_after_wake then UI:scheduleIn(0.1, function() D.power_key() end) end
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
    D.wifi, D.online, D.pictures = o.wifi or 1, {}, 0
    if o.net then D.account = { server = "http://old.example", key = "OLD", plan = not o.net.no_plan and "http://old.example/plan" or nil, log = o.net.log, id = o.net.id, paired = o.net.paired,
        upright_key = o.net.upright_key, upright_id = o.net.upright_id, turn = o.net.turn } end
    if o.files and o.files.account then D.account = o.files.account end
    package.loaded.deskclock_net = setmetatable({
        account = function()
            local a = D.account
            return a and { server = a.server and (a.server:gsub("/+$", "")), key = a.key, plan = a.plan, id = a.id, paired = a.paired, turn = a.turn or 90, log = a.log, upright_key = a.upright_key, upright_id = a.upright_id } or nil, "not set up", D.unreadable
        end,
        change_account = function(path, _, change)
            assert(path:find("/deskclock%-account%.json$"))
            if o.cant_save then return nil, "the account file can't be saved" end
            local t = {}; for k, v in pairs(D.account or {}) do t[k] = v end
            if change(t) == false then return true end
            if not t.server then t.log, t.paired, t.upright_key, t.upright_id = nil, nil, nil, nil; if t.turn == 0 then t.turn = nil end end
            D.account, D.writes = (t.plan or t.server) and t or nil, (D.writes or 0) + 1; D.files.account = D.account
            return true
        end,
        own_address = function() return not o.no_address and "AA:BB:CC:00:11:22" or nil end,
        plan_text = function(body) return body end,
        env = function(account, opts)
            local net = o.net
            if o.connect and not (net and account.key == "OLD") then net = o.connect end
            local began   -- when this check started to wait for its connection
            return {
                now = function() return D.mono end,
                ask = package.loaded.deskclock_wifi.ask, scan = package.loaded.deskclock_wifi.scan,
                connected = function() if o.gives_up then return package.loaded.deskclock_wifi.connected() end if net.connect then began = began or D.mono end; return D.wifi == 1 and D.mono - (net.connect and began or 0) >= (net.connect or 10) end,
                spawn = function(what, result) began = nil; D.online[#D.online + 1] = { t = math.floor(D.wall), what = what, on_disk = D.on_disk, key = account.key, id = account.id, server = account.server, path = opts.picture_path, have = opts.have and opts.have(D.last_name), result = result, unsent = opts.unsent and opts.unsent() }; D.twice = D.twice or D.child ~= nil; D.child = what; return { what = what, at = D.mono + 4, path = opts.picture_path } end,
                poll = function(c)
                    if D.mono < c.at then return false end
                    D.child = nil
                    local body, why = (net[c.what] or function() return nil, "no answer" end)(D)
                    local a = type(body) == "table" and body or { ok = body ~= nil, body = body, why = why }
                    if c.what == "picture" and a.ok then
                        D.last_name = a.body   -- the name the next check is asked about, as the server's reply would say
                        -- As the real child: "the same" only if have(name) knows that picture; else it is downloaded.
                        local h = a.same and opts.have and opts.have(a.body)
                        if a.same and not (h and h.name == a.body) then a.same = nil end
                    end
                    if c.what == "picture" and a.ok and not a.same then
                        local shape = a.shape or net.wide and "wide" or "tall"
                        local w, h = shape == "tall" and 1236 or 1648, shape == "wide" and 1236 or 1648
                        local f = assert(io.open(opts.picture_path, "wb")); f:write((a.raw and "" or Sim.png(w, h)) .. tostring(account.key)); f:close()
                    end
                    return true, a
                end,
                kill = function(c)
                    assert(c and c.path == opts.picture_path, "killed by the env that didn't start it")
                    D.child = nil; D.kills = (D.kills or "") .. tostring(opts.picture_path) .. " "
                end,
                schedule = opts.schedule, unschedule = opts.unschedule,
            }
        end,
    }, { __index = dofile("../deskclock_net.lua") })
    package.loaded.deskclock_picture = {
        load = function(path, W, H, turn, whole)
            D.loads = (D.loads or 0) + 1
            local net = o.net or o.connect
            if not net then return nil, "no picture" end
            if net.damaged then return nil, "the picture is damaged" end
            assert(W == 1648 and H == 1236 or W == 1236 and H == 1648 or o.square and W == 1236 and H == 1236, "the screen, either way")
            if W > H then assert(turn == 90 or turn == 0, "turned as the account says") end
            -- As on LaraPaper both directions come as tall pictures, and one made for a
            -- Kindle on its side has a box that passes upright, too: only whose it is tells.
            local f = io.open(path, "rb"); local whose = f and f:read("*a"); if f then f:close() end   -- whose picture it is
            if not whose then return nil, "no picture" end
            local w, h = package.loaded.deskclock_net.picture_size(path)
            if w then whose = whose:sub(25) elseif net.wide then w, h = 1648, 1236 else w, h = 1236, 1648 end   -- a file written by a test itself
            if w ~= h and (w > h) ~= (W > H) and turn ~= 90 and turn ~= 270 then return nil, "the picture has the wrong size", "size" end
            if net.no_box and not whole then return nil, "no box", true end
            D.shown_of = whose
            D.pictures = D.pictures + 1
            return { bb = {}, whose = whose, shape = w > h and "wide" or w < h and "tall" or "square", why = net.no_box and "no box" or nil, box = not net.no_box and (W > H and { x = 12, y = 12, w = 806, h = 1212 } or { x = 12, y = 12, w = 1212, h = 806 }) or nil }
        end,
        free = function(p) assert(p.bb, "freed twice"); p.bb = nil; D.pictures = D.pictures - 1 end,
    }

    D.covers, D.covers_loaded, D.cover_files = 0, "", {}
    package.loaded.deskclock_cover = {
        load = function(c)
            D.covers_loaded = D.covers_loaded .. c.side .. " "; D.cover_files[c.W < c.H and "up" or "side"] = c.file
            local up = c.W < c.H   -- then "left" is the top half
            assert((up and c.W == 1236 and c.H == 1648 or c.W == 1648 and c.H == 1236) and c.memory == store.deskclock.myday_cover and c.file:match("%.png$"))
            c.save()
            if not o.cover then return nil, "no book was read yet" end
            if type(o.cover) == "function" then o.cover() end
            D.covers = D.covers + 1
            local near = c.side == "left" and 0 or 824
            return { bb = {}, cover = true, box = up and { x = 0, y = near, w = 1236, h = 824 } or { x = near, y = 0, w = 824, h = 1236 } }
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
    -- The power key, as KOReader's input reads it while the Kindle is awake: only from a
    -- device KOReader opened, and only to whoever mapped key 116.
    function D.power_key()
        local inp = package.loaded.device.input
        local name = inp.event_map[116]
        if inp.opened_devices["/dev/input/event0"] and name and inp.event_map_adapter[name] then
            D.keys_read = (D.keys_read or 0) + 1
            inp.event_map_adapter[name]({ type = 1, code = 116, value = 1 })
            inp.event_map_adapter[name]({ type = 1, code = 116, value = 0 })
        end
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
            elseif e[2] == "press" then plugin:onInputEvent(); D.awake_press = true; D.power_key()
            elseif e[2] == "charge" then D.awake_charge = true
            elseif e[2] == "cover" then D.cover = "closed"
            else e[2](D) end
        else
            table.remove(D.q, 1)
            if q.at > D.mono then D.wall, D.mono = D.wall + q.at - D.mono, q.at end
            q.f()
        end
    end
    os.time = real_time
    -- f() as if the pretend clock still ran, at the time the run ended: what the menu says then.
    function D.when(f)
        os.time = function(t) if t then return real_time(t) end return math.floor(D.wall) end
        local ok, res = pcall(f)
        os.time = real_time
        assert(ok, res)
        return res
    end
    for _, path in ipairs({ "/tmp/deskclock-picture.png", "/tmp/deskclock-picture-upright.png", "/tmp/deskclock-picture-new.png" }) do
        local f = io.open(path, "rb"); if f then D.files.pictures[path] = f:read("*a"); f:close() end
        os.remove(path)
    end
    D.test_left = os.remove("/tmp/deskclock-picture.png.test") and true or false
    D.active = D.ctl and D.ctl.active or false
    D.flashes = D.inverted / 3      -- one alert inverts the screen three times
    return D
end

return Sim
