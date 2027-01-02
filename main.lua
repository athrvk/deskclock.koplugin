--[[
Desk clock + simple timer for KOReader on Kindle (PW5 SE, fw 5.19.2).

Battery strategy: draw, wait for the e-ink update to finish, give KOReader one
input poll, then deep-sleep with an RTC alarm until the next minute (or the
timer's end). See DESIGN.md. The Focus timer runs the pomodoro engine in deskclock_logic.

The controller (Ctl) is a module-level singleton: KOReader creates one plugin
instance per UI (file manager, reader), but there is only ever one clock.
]]

local Device = require("device")
local PluginShare = require("pluginshare")
local UIManager = require("ui/uimanager")
local WidgetContainer = require("ui/widget/container/widgetcontainer")
local logger = require("logger")
local lfs = require("libs/libkoreader-lfs")
local _ = require("gettext")
local ffiUtil = require("ffi/util")
local T = ffiUtil.template

local logic = require("deskclock_logic")
local sleeper = require("deskclock_sleeper")
local Location = require("deskclock_location")
local Day = require("deskclock_day")
local Plan = require("deskclock_plan")
local PlanFile = require("deskclock_planfile")
local Checks = require("deskclock_checks")
local Online = require("deskclock_online")
local Wifi = require("deskclock_wifi")
local Net = require("deskclock_net")
local Status = require("deskclock_status")
local Picture = require("deskclock_picture")
local Connect = require("deskclock_connect")
local Cover = require("deskclock_cover")
local Reading = require("deskclock_reading")
local Weather = require("deskclock_weather")
local Battery = require("deskclock_battery")
local ClockScreen = require("deskclock_screen")
local Topbar = require("deskclock_topbar")

local IS_KINDLE = Device:isKindle()
local SETTINGS_KEY = "deskclock"
local MAX_FAILS = 5
local FAIL_BACKOFF = 5 * 60   -- after MAX_FAILS refused suspends, stay awake this long
local CONTROLS_SECS = 10      -- tap-revealed controls auto-hide after this
local CHECK_SECS = 180        -- longer than any check takes
local BATTERY_LOG = "/mnt/us/deskclock-battery.csv"
local NOTICE_SECS = 10 * 60   -- My day: how long "New list has a mistake" shows
local TIMER_FLASHES = 3
local FLASH_EVERY = 6 * 3600 - 60   -- a real full refresh at least this often; a soft clean each hour
local PICTURE = "/tmp/deskclock-picture.png"
local PICTURE_UP = "/tmp/deskclock-picture-upright.png"   -- with the server's upright entry, or one entry drawn either way
local PICTURE_NEW = "/tmp/deskclock-picture-new.png"       -- one entry drawn either way: until its shape is known
local LOW_BATTERY = 15        -- %: below it only one online check a day
local BLINK_US = 400 * 1000   -- half a front light blink without a flash
local LOG_EVERY = 10 * 60
local LOG_HEADER = "time,event,pct,charge_uah,current_ua,current_avg_ua,voltage_uv,temp,status,"
    .. "pmic_cc,pmic_curr,wakes,early,failed,slept_s,awake_s,face,timer_running"

local DEFAULTS = {
    deep_sleep = true,        -- rtcwake between updates (Kindle only)
    frontlight_off = false,   -- turn the frontlight off while the clock runs
    touch_window = 60,        -- seconds touch stays live after a wake/tap
    refresh_mode = "ui",      -- minute refresh: "ui" (clean) or "fast" (A2/DU)
    face = "classic",         -- clock face id (see deskclock_screen FACES)
    show_date = false,        -- small date line under the time
    show_battery = false,     -- the battery on the face, drawn to match it
    top_icon = true,          -- an icon in KOReader's top bar opens the menu; off: it is under Tools
    battery_log = false,      -- append a battery line to BATTERY_LOG every 10 min (kept 30 days)
    -- charge_limit / charge_stop / charge_resume: the 1.3.0 charge limit. No
    -- longer used here (no default written), but kept in saved settings: the
    -- Smart charge limit plugin takes them over on its first start.
    auto_location = false,    -- weekly IP-based location lookup for real sun times
    weather = false,          -- fetch a forecast at clock start (needs auto_location)
    fahrenheit = false,       -- show the temperature in F instead of C
    idle_clock = false,       -- "Use as lock screen": the clock instead of KOReader's idle sleep and of its screensaver on the power button
    quiet_from = 0,           -- no line and no alert between these hours
    quiet_to = 7,             -- (the same hour twice: no quiet hours)
    -- myday_state = today's dismissed reminders and given alerts (see deskclock_day)
    -- face_hold = set while a face picked by hand beats the plan's: the plan's
    --   face at that moment ("" = none, "?" = not looked up yet)
    -- myday_checks = when it last went online (see deskclock_checks)
    -- myday_unsent = failed checks the server hasn't heard of (see deskclock_status)
    -- myday_picture = the day PICTURE was downloaded (or was still the newest)
    -- myday_picture_is = { name, bytes } of PICTURE: the same one isn't downloaded again
    -- myday_upright_picture, myday_upright_picture_is = the same for PICTURE_UP
    -- trmnl_on = show the TRMNL screen whenever it isn't quiet at night; nil until
    --   it's switched in the menu, or Connect decides (see deskclock_connect)
    -- trmnl_whole = show screens without a place for the clock, too, in its place
    -- trmnl_server = the server to connect to, if it's not the one in use
    -- myday_cover = { key, state, at } of the last book looked at for its cover; pages = which page each file holds
    -- myday_bad = file time of the last refused plan we told the user about
    -- location = { lat, lon, city, at } once found; location_tried = last attempt
    -- forecast = { from, temp, code, at, lat, lon } once fetched
}

-- Settings of older versions that nothing reads any more.
local GONE = { "my_day", "myday_flash", "myday_blink", "myday_look", "wifi_off", "thin_night", "pause_apps", "pause_list", "airplane",
    "trmnl_from", "trmnl_to" }   -- the TRMNL screen's hours, only in builds that were never released

local function settings()
    local s = G_reader_settings:readSetting(SETTINGS_KEY) or {}
    for k, v in pairs(DEFAULTS) do
        if s[k] == nil then s[k] = v end
    end
    -- 1.1.x had a "Classic: hours above minutes" toggle; it is now its own face.
    if s.classic_stacked ~= nil then
        if s.classic_stacked == true and s.face == "classic" then s.face = "classic_stack" end
        s.classic_stacked = nil
    end
    for _, k in ipairs(GONE) do s[k] = nil end
    return s
end

local function save_settings(s)
    G_reader_settings:saveSetting(SETTINGS_KEY, s)
end

-- Switched off or deleted in KOReader's Plugin management? KOReader keeps loading the plugin
-- for every view until it restarts. The setting alone, if there was no instance to tell.
local stopped = false   -- see DeskClock:stopPlugin
local function switched_off()
    return stopped or (G_reader_settings:readSetting("plugins_disabled") or {}).deskclock == true
end

-- ===================================================================== idle clock

-- "Clock instead of idle sleep": shared by every DeskClock instance (the
-- file browser and the reader each get one). `last` is the wall-clock time
-- of the last user input KOReader saw.
local Idle = { last = os.time() }

-- Seconds of no input before the clock takes over: just before KOReader's own
-- auto-suspend would fire (so the clock wins), or 10 min if that's off.
local function idle_after()
    local t = G_reader_settings:readSetting("auto_suspend_timeout_seconds", 15 * 60)
    if type(t) ~= "number" or t <= 0 then t = 10 * 60 end
    return math.max(30, t - 15)   -- KOReader's shortest is 60
end

-- A Kindle goes to sleep by itself after 5 minutes (its "t1" timer), also on the
-- charger, unless it's told that it's in use. KOReader's auto-suspend plugin does that
-- every 4 minutes, but gives up for good once it finds the clock running or the Kindle
-- charging. So this does it, too, while the idle clock waits for its turn, and after a
-- clock started by hand until KOReader's own sleep.
-- KOReader skips it while charging because its own timer then ran in circles and froze
-- KOReader (koreader#16194). This schedules nothing, so it can't. Never while something
-- keeps the Kindle awake, though.
local function say_in_use()
    local now = os.time()
    if not IS_KINDLE or math.abs(now - (Idle.told or 0)) < 210 then return end
    if PluginShare.keepalive or sleeper.prevent_screensaver() ~= 0 then return end   -- nil: no answer
    Device:getPowerDevice():resetT1Timeout()
    Idle.told = now
end

-- Leaving the clock is a touch for KOReader's auto-suspend, too, however it was left.
-- Otherwise that counts from before the clock: it sleeps too early, or, with its time long
-- over, its timer runs in circles and KOReader freezes.
local function touch_koreader()
    for _, app in ipairs({ "apps/reader/readerui", "apps/filemanager/filemanager" }) do
        local ui = package.loaded[app]
        ui = type(ui) == "table" and ui.instance
        if ui and ui.autosuspend then ui.autosuspend:onInputEvent() end
    end
end

-- True while a full-screen tool that takes its own input is open (the USB
-- tablet consumes touches before KOReader sees them, so "idle" would lie).
local function busy_window()
    local ok, busy = pcall(function()
        for _, w in ipairs(UIManager._window_stack or {}) do
            local name = w.widget and w.widget.name
            if type(name) == "string" and name:find("^usbtablet") then return true end
        end
        return false
    end)
    return ok and busy
end

-- ===================================================================== My day's plan

-- One reader for the clock and the menu; it opens the file only when it changed.
local plan_file
local function decode_json(s) return require("json").decode(s) end
local function read_plan()
    if not plan_file then
        local dir = require("datastorage"):getSettingsDir()
        plan_file = PlanFile.new{
            path = dir .. "/deskclock-plan.json",
            good_path = dir .. "/deskclock-plan-good.json",
            decode = decode_json,
            mtime = function(path) return lfs.attributes(path, "modification") end,
        }
    end
    plan_file:refresh()
    return plan_file
end

-- The server's address and key, in a file of their own: an update of the plugin
-- can't wipe them, and they never end up in a log. nil and why if not set up.
local function account_path() return require("datastorage"):getSettingsDir() .. "/deskclock-account.json" end
local function read_account() return Net.account(account_path(), decode_json) end

-- Each direction has its own picture, day and record: only the key that fetched a
-- picture says which way it is for (on some servers both come in the same size).
local SLOTS = {
    [false] = { path = PICTURE, day = "myday_picture", is = "myday_picture_is" },
    [true] = { path = PICTURE_UP, day = "myday_upright_picture", is = "myday_upright_picture_is" },
}

-- The picture in storage, if there's one to compare with.
local function picture_is(s, slot)
    local p = s[(slot or SLOTS[false]).is]
    return type(p) == "table" and type(p.name) == "string" and type(p.bytes) == "number" and p or nil
end

-- One entry that the server draws either way (turn 0): only the picture's shape says
-- which way up it is for. It comes into a file of its own first, so today's picture
-- of the other way isn't lost, then goes where its shape says: wider than high is
-- for the Kindle on its side, higher than wide upright, square the way it stands now.
-- A picture we have already, in either place, isn't downloaded again.
local function one_entry_env(account, o, up)
    local function order() local u = up() == true; return { SLOTS[u], SLOTS[not u] } end
    local function stored(name, bytes)
        for _, slot in ipairs(order()) do
            local p = picture_is(o.settings(), slot)
            if p and p.name == name and (bytes == nil or p.bytes == bytes) then return p, slot end
        end
    end
    local e = Net.env(account, { picture_path = PICTURE_NEW, account_path = account_path(),
        have = function(name)
            local p, slot = stored(name)
            return p and { name = p.name, bytes = p.bytes, path = slot.path }
        end,
        schedule = o.schedule, unschedule = o.unschedule, unsent = o.unsent })
    local function fail(a, why) a.ok, a.why, a.same, a.body, a.bytes = false, why, nil, nil, nil; return a end
    -- Put the picture in its place; never a day or a name for a place it isn't in.
    local function place(a)
        if a.same then
            local _, slot = stored(a.body, a.bytes)
            if not slot then return fail(a, "the picture can't be found") end
            a.upright = slot == SLOTS[true] or nil
            return a
        end
        local w, h = Net.picture_size(PICTURE_NEW)
        local u = w and (h > w or w == h and up() == true) or false
        if w and os.rename(PICTURE_NEW, SLOTS[u].path) then a.upright = u or nil; return a end
        os.remove(PICTURE_NEW)
        return fail(a, w and "the picture can't be saved" or "the picture is not a PNG")
    end
    return setmetatable({
        spawn = function(what, result)
            local child, why = e.spawn(what, result)
            return child and { what = what, child = child }, why
        end,
        poll = function(c)
            local done, a = e.poll(c.child)
            if done and c.what == "picture" and type(a) == "table" and a.ok then a = place(a) end
            return done, a
        end,
        -- A picture saved aside but not yet put in its place goes, too.
        kill = function(c) e.kill(c.child); os.remove(PICTURE_NEW) end,
    }, { __index = e })
end

-- The downloads for `account`, as Net.env. With the server's upright entry, a picture
-- asked for while up() comes with that key, into its own file, and its answer says
-- upright = true. With one entry drawn either way, see one_entry_env.
-- o: settings() and Net.env's schedule, unschedule, unsent.
local function net_env(account, o, up)
    local function env(acc, slot)
        return Net.env(acc, { picture_path = slot.path, account_path = account_path(),
            have = function() return picture_is(o.settings(), slot) end,
            schedule = o.schedule, unschedule = o.unschedule, unsent = o.unsent })
    end
    local tall = Net.upright(account)
    if not tall and Net.as_drawn(account) then return one_entry_env(account, o, up) end
    local side = env(account, SLOTS[false])
    if not tall then return side end
    tall = env(tall, SLOTS[true])
    return setmetatable({
        spawn = function(what, result)
            local e = what == "picture" and up() and tall or side
            local child, why = e.spawn(what, result)
            return child and { env = e, child = child }, why
        end,
        poll = function(c)
            local done, a = c.env.poll(c.child)
            if done and type(a) == "table" then a.upright = c.env == tall or nil end
            return done, a
        end,
        kill = function(c) return c.env.kill(c.child) end,
    }, { __index = side })
end

-- "Sync with TRMNL" in the menu while it runs: { env, child, wait = its message }.
-- The clock drops it when it starts: it does its own checks.
local checking
local function drop_check()
    local c = checking
    checking = nil
    if not c then return end
    if c.child then pcall(c.env.kill, c.child) end
    UIManager:close(c.wait)
end

-- "8:00", or "8:00 PM" on a 12-hour clock.
local function hour_text(h)
    if not G_reader_settings:isTrue("twelve_hour_clock") then return h .. ":00" end
    return ((h + 11) % 12 + 1) .. ":00 " .. (h < 12 and "AM" or "PM")
end

-- "8:00 to 9:00" for two settings, or nil if they're off.
local function hours_text(from, to)
    local function hour(h) return type(h) == "number" and h % 1 == 0 and h >= 0 and h <= 23 end
    return hour(from) and hour(to) and from ~= to and T(_("%1 to %2"), hour_text(from), hour_text(to)) or nil
end

-- The plan with the TRMNL screen's hours, if it's switched on.
local function with_screen(plan, s)
    if s.trmnl_on ~= true then return plan end
    return Plan.with_screen(plan, s.quiet_from, s.quiet_to)
end

-- Does the picture at `path` have a place for the clock? Looked for as the clock
-- shows it, on its side (or upright, if `up`: never turned), whichever way the
-- Kindle stands now.
local function has_box(path, turn, up)
    local w, h = Device.screen:getWidth(), Device.screen:getHeight()
    local pic
    if up then pic = Picture.load(path, math.min(w, h), math.max(w, h))
    else pic = Picture.load(path, math.max(w, h), math.min(w, h), turn) end
    local box = pic and pic.box ~= nil or false
    Picture.free(pic)
    return box
end

-- A screen is made for a Kindle on its side, so upright it doesn't show, unless the
-- server has an entry for upright, too, or draws its one entry either way.
local function upright() return Device.screen:getWidth() < Device.screen:getHeight() end
local function both_ways(account) return account ~= nil and (account.upright_key ~= nil or Net.as_drawn(account)) end
local function no_pictures(account) return upright() and not both_ways(account) end

local with_wifi   -- see "Sync with TRMNL"

-- The menu's "TRMNL", and connecting while it runs. The clock drops that, too,
-- when it starts.
local connect = Connect.new{
    settings = settings, save = function(s) save_settings(s); pcall(function() G_reader_settings:flush() end) end,
    account = read_account, account_path = account_path, decode = decode_json, picture = PICTURE, upright_picture = PICTURE_UP, new_picture = PICTURE_NEW, before = drop_check,
    with_wifi = function(go) drop_check(); with_wifi(go) end,
    plan = function() local ok, pf = pcall(read_plan); return ok and pf.plan or nil end,
    has_box = has_box,
    upright = function() return upright() end,
}

-- ===================================================================== controller

local Ctl = {
    active = false,
    host_suspended = false,
    screen = nil,
    timer = nil,
    s = nil,             -- settings table
    saved = nil,         -- device state to restore on stop
    touch_until = 0,
    controls_until = 0,
    no_sleep_until = 0,
    last_draw = nil,
    last_flash = 0,           -- time of the last full refresh
    traces = false,           -- faces were browsed without cleaning
    fails = 0,
    stats = nil,         -- wake counters since the last log line
    next_log = 0,
}

local function new_stats(now)
    return { since = now, wakes = 0, early = 0, failed = 0, slept = 0 }
end

-- One CSV line: battery gauge + what the clock did since the previous line.
function Ctl:logBattery(event, now)
    if not (IS_KINDLE and self.s and self.s.battery_log) then return end
    local ok, err = pcall(function()
        local f = io.open(BATTERY_LOG, "r")
        if f then f:close() else sleeper.append_line(BATTERY_LOG, LOG_HEADER) end
        local b = sleeper.battery_snapshot()
        local st = self.stats or new_stats(now)
        local span = math.max(0, now - st.since)
        local function v(x) return x == nil and "" or tostring(x) end
        sleeper.append_line(BATTERY_LOG, table.concat({
            os.date("%Y-%m-%d %H:%M:%S", now), event, v(b.pct), v(b.charge_uah), v(b.current_ua),
            v(b.current_avg_ua), v(b.voltage_uv), v(b.temp), v(b.status), v(b.cc), v(b.pmic_curr),
            st.wakes, st.early, st.failed, st.slept, math.max(0, span - st.slept),
            self:faceId(), logic.timer_running(self.timer or {}) and 1 or 0,
        }, ","))
        self.stats = new_stats(now)
    end)
    if not ok then logger.warn("deskclock: battery log failed:", err) end
end

-- Drop battery-log rows older than 30 days (runs at clock start, log on or off).
function Ctl:trimBatteryLog(now)
    if not IS_KINDLE then return end
    local ok, err = pcall(function()
        local f = io.open(BATTERY_LOG, "r")
        if not f then return end
        local lines = {}
        for line in f:lines() do lines[#lines + 1] = line end
        f:close()
        local keep, dropped = logic.log_trim(lines, now)
        if dropped > 0 then
            sleeper.rewrite_lines(BATTERY_LOG, keep)
            logger.info("deskclock: battery log trimmed,", dropped, "old rows dropped")
        end
    end)
    if not ok then logger.warn("deskclock: battery log trim failed:", err) end
end

function Ctl:now() return os.time() end

function Ctl:faceId()
    local s = self.s
    if not s then return DEFAULTS.face end
    return not s.face_hold and self:planFace(self:now()) or s.face
end
function Ctl:showDate() return self.s and self.s.show_date or false end
function Ctl:showBattery() return self.s and self.s.show_battery or false end
-- What the face shows: { pct, charging }, or nil when it isn't known. A Kindle's
-- own gauge first (KOReader's number can be a minute old), else KOReader's.
function Ctl:battery()
    return Battery.read(IS_KINDLE and sleeper or nil, Device:getPowerDevice())
end
function Ctl:fontOverride() return self.s and self.s.font_path or nil end
-- Saved location for the sun faces, or nil (they then show an estimate).
function Ctl:location()
    local l = self.s and self.s.auto_location and self.s.location
    if type(l) == "table" and type(l.lat) == "number" and type(l.lon) == "number" then return l end
    return nil
end
-- KOReader's own 12/24-hour setting (Settings > Time and date > 12-hour clock).
function Ctl:twelveHour() return G_reader_settings:isTrue("twelve_hour_clock") end

-- ------------------------------------------------------------------ My day
-- deskclock_day decides what to show; this only connects it to the clock. It
-- all runs through daySafe: a bug here turns My day off until the clock is
-- started again, and the clock itself goes on.

function Ctl:daySafe(fn)
    if not self.s or self.day_broken then return nil end
    local ok, res = pcall(fn)
    if ok then return res end
    self:dayFailed(res)
    return nil
end

-- Turn My day off until the clock is started again. False if it wasn't on.
function Ctl:dayFailed(err)
    if not self.s or self.day_broken then return false end
    self.day_broken = true
    logger.err("deskclock: My day failed, off for now:", err)
    return true
end

function Ctl:dayState(now)
    self.s.myday_state = Day.state(self.s.myday_state, now)
    return self.s.myday_state
end

function Ctl:dayOpts(now)
    local s = self.s
    return { quiet_from = s.quiet_from, quiet_to = s.quiet_to, flash = true, blink = true, notice = now < self.notice_until }
end

-- How the plan wants the clock to look (see Plan.look), or nil.
function Ctl:planLook(now)
    return self:lookSafe(function() return Plan.look(self.day_plan, now) end)
end

-- The look has its own guard: a bug there must not take the reminders along.
function Ctl:lookOn()
    local s = self.s
    return s and self.day_plan and not self.day_broken and not self.look_broken
end

function Ctl:lookSafe(fn)
    if not self:lookOn() then return nil end
    local ok, res = pcall(fn)
    if ok then return res end
    self:lookFailed(res)
    return nil
end

-- Leave the plan's look out until the clock is started again. False if there
-- was none to leave out.
function Ctl:lookFailed(err)
    if not self:lookOn() then return false end
    self.look_broken = true
    logger.err("deskclock: the plan's look failed, off for now:", err)
    return true
end

-- The same for a TRMNL picture: without it, the calm view is left.
function Ctl:gridOn()
    local s = self.s
    return s and self.grid_plan and not self.day_broken and not self.grid_broken
end

-- loading: it failed before there was a picture to blame.
function Ctl:gridFailed(err, loading)
    if not self:gridOn() or not (self.pic or loading) then return false end
    self.grid_broken = true
    logger.err("deskclock: the TRMNL picture failed, off for now:", err)
    return true
end

function Ctl:dropPicture()
    if self.pic then Picture.free(self.pic) end
    self.pic = nil
end

-- The TRMNL picture to show now and the clock's box in it: { bb, box }, or nil.
-- Only today's, and only with a box, so the clock is never hidden; one without
-- ({ bb, why }) only if the user switched that on. Upright only
-- the one fetched upright (the server's upright entry), or drawn upright (one entry
-- drawn either way): never turned. With turn 0 none is ever turned. It stays in
-- memory until its window ends.
function Ctl:picture(now)
    if not self:gridOn() then return nil end
    local ok, res = pcall(function()
        local W, H = Device.screen:getWidth(), Device.screen:getHeight()
        local up = W < H
        local slot = SLOTS[up]
        local kind = self.s[slot.day] == Plan.day_of(now) and Plan.grid_at(self.grid_plan, now) or nil
        -- One made sideways has a box that may pass upright, too: never that one.
        if up and not both_ways(self.account) then kind = nil end
        if kind == "plan" and W == H then kind = nil end   -- a square screen: as before
        local pic_for = kind and kind .. W   -- the screen may have been turned
        if pic_for ~= self.pic_for then self:dropPicture(); self.pic_for = pic_for end
        if kind and self.pic == nil then
            local why, no_box
            self.pic, why, no_box = Picture.load(slot.path, W, H, not up and (self.account and self.account.turn or 90) or nil, self.s.trmnl_whole == true)
            if not self.pic then
                logger.warn("deskclock: no TRMNL picture:", why)
                self.pic = false   -- don't read it again every minute
                -- A broken file is downloaded again; one without a box would only come back the same.
                if not no_box then self.s[slot.is] = nil end
            end
        end
        return self.pic or nil
    end)
    if ok then return res end
    self:gridFailed(res, true)
    return nil
end

-- The book's cover, with a guard of its own too: without it, the look is left.
function Ctl:coverOn() return self:lookOn() and not self.cover_broken end

function Ctl:coverFailed(err, loading)
    if not self:coverOn() or not (self.cov or loading) then return false end
    self.cover_broken = true
    self:dropCover()
    logger.err("deskclock: the book's cover failed, off for now:", err)
    return true
end

function Ctl:dropCover()
    if self.cov then Cover.free(self.cov) end
    self.cov = nil
end

-- The page with the book's cover and the clock's half: { bb, box }, or nil.
-- Only when the plan's look asks for it; upright the clock's half is the top
-- ("left") or the bottom one. Made once and kept in memory until that look ends.
function Ctl:cover(now)
    if not self:coverOn() then self:dropCover(); return nil end
    local ok, res = pcall(function()
        local W, H = Device.screen:getWidth(), Device.screen:getHeight()
        local look = self:planLook(now)
        local side = look and look.cover and look.clock
        local cov_for = side and side .. W   -- the screen may have been turned
        if cov_for ~= self.cov_side then self:dropCover(); self.cov_side = cov_for end
        if side and self.cov == nil then
            local s, why = self.s, nil
            s.myday_cover = s.myday_cover or {}
            self.cov, why = Cover.load{ W = W, H = H, side = side, memory = s.myday_cover, now = now,
                file = require("datastorage"):getSettingsDir() .. (W < H and "/deskclock-cover-upright.png" or "/deskclock-cover.png"),   -- one for each way
                save = function() save_settings(s); G_reader_settings:flush() end }
            if not self.cov then
                logger.info("deskclock: no cover:", why)
                self.cov = false   -- don't look again every minute
            end
        end
        return self.cov or nil
    end)
    if ok then return res end
    self:coverFailed(res, true)
    return nil
end

-- The look as it is shown: the clock doesn't make room for a cover that isn't
-- there, or that a whole picture hides.
function Ctl:shownLook(now)
    local l = self:planLook(now)
    if not (l and l.without) then return l end
    local pic = self:picture(now)
    if pic and not pic.box or not pic and not self:cover(now) then return l.without end
    return l
end

-- The face the plan names now, or nil. One that didn't load doesn't count.
function Ctl:planFace(now)
    local look = self:planLook(now)
    return look and ClockScreen.FACE_BY_ID[look.face or ""] and look.face
end

-- A face picked by hand stays until the plan asks for another one.
function Ctl:holdFace(now)
    local s = self.s
    if not s.face_hold then return end
    local face = self:planFace(now) or ""
    if s.face_hold == face then return end
    s.face_hold = s.face_hold == "?" and face or nil
    save_settings(s)
end

-- Read the plan file if it changed; say so once when a new one is refused.
function Ctl:dayRefresh(now)
    self:daySafe(function()
        local pf = read_plan()
        self.day_plan = pf.plan
        self.grid_plan = with_screen(pf.plan, self.s)
        if not pf.err then
            self.notice_until = 0
        elseif pf.bad_mtime ~= self.s.myday_bad then
            logger.warn("deskclock: My day plan refused:", pf.err)
            self.notice_until = now + NOTICE_SECS
            self.s.myday_bad = pf.bad_mtime
            save_settings(self.s)
        end
        self:holdFace(now)
    end)
end

-- What to show with the face (see Day.view); nil = the plain face.
function Ctl:dayView(now)
    return self:daySafe(function()
        local plan, opts = self.day_plan, self:dayOpts(now)
        if not plan then
            local l, pic = opts.notice and { label = Day.NOTICE } or nil, self:picture(now)
            return (l or pic) and { line = l, picture = pic, look = pic and { clock = "full", line = l and "bottom" or "off" } } or nil
        end
        local view = Day.view(plan, self:dayState(now), now, opts)
        view.look = self:shownLook(now)
        view.picture = not view.reminder and (self:picture(now) or self:cover(now)) or nil
        return view
    end)
end

function Ctl:reminder(now)
    local view = self:dayView(now)
    return view and view.reminder
end

function Ctl:lookKey(now)
    local l = self:shownLook(now)
    local pic = self:picture(now)
    return (l and table.concat({ l.face or "", l.clock, l.line }, " ") or "")
        -- A whole picture and the clock that shows with the buttons: a full refresh each way.
        .. (pic and (pic.box and " grid" or self:controlsVisible() and not logic.timer_running(self.timer) and " clock" or " whole") or self:cover(now) and " cover" or "")
end

-- Once per tick, before drawing. Returns the alert a reminder has to give now.
function Ctl:dayTick(now)
    self:dayRefresh(now)
    local rem = self:reminder(now)
    if (rem and rem.key) ~= self.reminder_key then   -- one appeared or went
        self.reminder_key = rem and rem.key
        self.controls_until = 0
        self.last_draw = nil                         -- one full refresh
    end
    local key = self:lookKey(now)
    if key ~= self.look_key then self.look_key, self.last_draw = key, nil end
    return rem and rem.alert and self:daySafe(function()
        Day.mark_alerted(self:dayState(now), rem.key)
        save_settings(self.s)
        return rem.alert
    end)
end

function Ctl:dayNextChange(now)
    return self:daySafe(function()
        local plan = self.day_plan
        local t = logic.earliest(math.huge, now,
            plan and Day.next_change(plan, self:dayState(now), now, self:dayOpts(now)),
            self:lookSafe(function() return Day.next_look(plan, now) end),
            self.grid_plan and Day.next_grid(self.grid_plan, now), self:nextCheck(now))
        return t < math.huge and t + logic.WAKE_OFFSET or nil   -- together with that minute's update
    end)
end

-- ------------------------------------------------------------------ going online
-- deskclock_checks says when, deskclock_online does one check, deskclock_net is
-- the real Wi-Fi and server. Only on a Kindle that is set up for it, and only
-- if Wi-Fi was on when the clock started: off was the user's choice.

function Ctl:onlineStart(wifi)
    if not self.account or wifi ~= 1 then return end
    -- Which way the Kindle stands is looked at when the picture's download starts.
    local env = net_env(self.account, { settings = function() return self.s end,
        schedule = function(s) UIManager:scheduleIn(s, self.online_fn) end,
        unschedule = function() UIManager:unschedule(self.online_fn) end,
        unsent = function() return self.s.myday_unsent end }, upright)
    self.online = Online.new(env, {
        want_plan = function() return self.account.plan ~= nil end,
        plan = function(body)
            local text, why = Net.plan_text(body, decode_json)
            if not text then return false, why end
            local ok, err = read_plan():offer(text)
            self:dayRefresh(self:now())
            return ok, err
        end,
        want_picture = function() return self:wantPicture(self:now()) end,
        want_status = function() return self.account.log end,
        done = function(result) self:onlineDone(result) end,
    })
end

local function battery_low()
    local pct = sleeper.battery_percent()
    return pct ~= nil and pct < LOW_BATTERY and not sleeper.charging()
end

function Ctl:checkOpts()
    local s = self.s
    return { quiet_from = s.quiet_from, quiet_to = s.quiet_to, pictures_only = not self.account.plan, pictures = self.account.server ~= nil,
        low = battery_low(), upright = no_pictures(self.account) }
end

-- nil while one runs, and if there are none.
function Ctl:nextCheck(now)
    if not self.online or self.online:busy() then return nil end
    return Checks.next(self.grid_plan, self.s.myday_checks, now, self:checkOpts())
end

-- A grid window runs, or starts before the next check could get its picture.
-- Upright without the server's upright entry, the plan's own windows don't count (see picture).
function Ctl:wantPicture(now)
    if no_pictures(self.account) or not (self:gridOn() and self.account.server) then return false end
    return Plan.grid_between(self.grid_plan, now, Checks.next(self.grid_plan, self.s.myday_checks, now, self:checkOpts()) or math.huge)
end

-- "Sync" on the clock: its text, and whether a check runs; nil if there's
-- nothing to offer.
function Ctl:checkButton()
    if not self.online then return nil end
    local text, busy
    self:daySafe(function()
        if self.online:busy() then text, busy = _("Syncing…"), true; return end
        local now = self:now()
        -- Upright, without a list or the server's upright entry, there's nothing to get.
        if battery_low() or not (self.account.plan or self:wantPicture(now)) then return end
        text = _("Sync")
    end)
    return text, busy
end

-- Not counted: the day's limit is only for the clock's own checks.
function Ctl:checkNow()
    local text, busy = self:checkButton()
    if not text or busy then return end
    self:daySafe(function()
        self.by_hand, self.said = true, nil
        self.online:begin()
    end)
    self:touched(true)
end

-- Once per tick, after drawing.
function Ctl:onlineTick(now)
    self:daySafe(function()
        local t = self:nextCheck(now)
        if not t or t > now then return end
        self.s.myday_checks = Checks.began(self.s.myday_checks, now)
        save_settings(self.s)
        -- On disk now: if KOReader dies in this check, it isn't made up for at
        -- the next start, again and again.
        pcall(function() G_reader_settings:flush() end)
        self.online:begin()
    end)
end

function Ctl:onlineDone(r)
    local now = self:now()
    local ok = r.ok
    if r.interrupted and not ok then ok = nil end
    logger.info("deskclock: online check:", r.ok and (r.pictures_only and "no plan to get" or "plan ok") or r.why or "cut short",
        r.picture ~= nil and (r.picture and (r.got.same and "same picture" or "picture ok") or r.picture_why) or "",
        r.connect_s and ("connected after %d s"):format(r.connect_s) or "")
    self:daySafe(function()
        if not self.by_hand then
            self.s.myday_checks = Checks.ended(self.s.myday_checks, now, ok, r.no_screen and r.pictures_only)
        elseif ok then
            self.s.myday_checks = Checks.ended(self.s.myday_checks, now, true)
            self.s.myday_checks.again = nil
        end
        self.s.myday_unsent = self.account.log and Status.remember(self.s.myday_unsent, r, now) or nil
        if r.picture then
            local slot = SLOTS[r.got.upright == true]   -- the way it was fetched for, not how it stands now
            self.s[slot.day] = Plan.day_of(now)
            if not r.got.same then   -- otherwise it stays on the screen, without a flash
                self.s[slot.is] = { name = r.got.name, bytes = r.got.bytes }
                -- One for the other way (one entry drawn either way) waits for the turn: the
                -- one that shows stays, without a flash. Else a full refresh, if it shows.
                if slot == SLOTS[upright()] then
                    self:dropPicture()
                    if self.grid_plan and Plan.grid_on(self.grid_plan, now) and self:picture(now) then self.last_draw = nil end
                end
            end
        end
        save_settings(self.s)
    end)
    if self.by_hand then   -- say on the strip what came, if it's still there
        local good = r.ok and r.picture ~= false
        self.said = good and T(_("Updated %1"), Day.clock_hm(now, self:twelveHour())) or r.ok and _("Screen not updated") or _("Not updated")
        local shown = self:controlsVisible()
        self.by_hand = nil
        if shown then self:touched(true) end
    end
    self:logBattery(r.ok and "online_ok" or "online_failed", now)
    UIManager:nextTick(self.tick_fn)   -- show what's new, and sleep again
end

-- For the control strip; nil if all is well.
function Ctl:onlineText(now)
    if not self.account then return nil end
    if not self.online then return "no updates: Wi-Fi was off" end
    if self.said then return self.said end
    local st = self.s.myday_checks
    if Checks.paused(st, now, {}) then return "next check tomorrow" end
    if type(st) ~= "table" or (tonumber(st.fails) or 0) < 3 then return nil end
    local what = self.account.plan and "list " or "screen "
    if not st.ok_at then return what .. "not updated" end
    return what .. "from " .. (Plan.day_of(st.ok_at) == Plan.day_of(now) and "" or os.date("%d %b ", st.ok_at)) .. Day.clock_hm(st.ok_at, self:twelveHour())
end

-- The power button while a reminder shows: the first press keeps the clock
-- open so it can be tapped away. True if this was that press.
function Ctl:lightReminder(now)
    local rem = self:reminder(now)
    if not rem or rem.key == self.lit_key then return false end
    self.lit_key = rem.key
    self.controls_until = 0
    self.touch_until = now + self.s.touch_window
    return true
end

function Ctl:dismissReminder()
    local now = self:now()
    local rem = self:reminder(now)
    if rem then
        self:daySafe(function()
            Day.dismiss(self:dayState(now), rem.key)
            save_settings(self.s)
        end)
    end
    self:touched(false)   -- the tick sees the reminder go: one full refresh
end

function Ctl:controlsVisible() return self:now() < self.controls_until end

-- Book progress and reading streak (see deskclock_reading), read when a face
-- first asks and again after midnight.
function Ctl.reading(now)
    local day = os.date("%Y-%m-%d", now)
    if Ctl.reading_day ~= day then
        Ctl.reading_day, Ctl.reading_data = day, Reading.load(now)
    end
    return Ctl.reading_data
end

-- Temperature in the user's unit and the kind of weather; nil when it is
-- switched off or the last forecast has run out.
function Ctl.weather(now)
    local s = Ctl.s
    if not (s and s.auto_location and s.weather) then return nil end
    local c, kind = Weather.at(s.forecast, now)
    if not c then return nil end
    return math.floor((s.fahrenheit and c * 1.8 + 32 or c) + 0.5), kind
end

function Ctl:batteryText()
    if not IS_KINDLE then return nil end
    local p = sleeper.battery_percent()
    if not p then return nil end
    return (sleeper.charging() and "charging " or "battery ") .. p .. "%"
end

function Ctl:saveTimer()
    self.s.timer_state = self.timer
    save_settings(self.s)
end

-- Run fn; on any Lua error, log it and stop the clock (restoring Wi-Fi etc.)
-- instead of letting KOReader crash with our changes still applied.
function Ctl:guard(fn)
    local ok, err = pcall(fn)
    if not ok then
        logger.err("deskclock: error, stopping:", err)
        pcall(function() self:stop(true) end)
    end
end

-- ------------------------------------------------------------------ start / stop

-- opts.lock: as the lock screen (idle or power button): a power press, or a wake from sleep,
-- goes back to where the user was (see Ctl:unlock). opts.quick: shown for a power press, so
-- no location or weather lookup first (they show a message and take seconds).
function Ctl:start(opts)
    if self.active or switched_off() then return end
    opts = opts or {}
    self.rejoin = false
    UIManager:unschedule(self.rejoin_fn)
    local s = settings()
    local now = self:now()

    -- Optional location lookup (weekly; at most one try a day), if Wi-Fi is
    -- connected: the clock never turns it on for this.
    if s.auto_location and not opts.quick and Location.stale(s.location, now)
        and not (s.location_tried and now >= s.location_tried and now - s.location_tried < 24 * 3600)
        and Location.online() then
        s.location_tried = now
        local InfoMessage = require("ui/widget/infomessage")
        local msg = InfoMessage:new{ text = _("Finding your location…") }
        UIManager:show(msg)
        UIManager:forceRePaint()
        local loc = Location.lookup()
        UIManager:close(msg)
        if loc then loc.at = now; s.location = loc end
        save_settings(s)
    end
    -- Optional forecast, on the same terms: only while Wi-Fi is already on.
    if s.auto_location and s.weather and not opts.quick and type(s.location) == "table"
        and Weather.stale(s.forecast, s.location, now) and Location.online() then
        local InfoMessage = require("ui/widget/infomessage")
        local msg = InfoMessage:new{ text = _("Getting the weather…") }
        UIManager:show(msg)
        UIManager:forceRePaint()
        local w = Weather.fetch(s.location, now)
        UIManager:close(msg)
        if w then s.forecast = w; save_settings(s) end   -- else keep the old one
    end
    self.reading_day, self.reading_data = nil, nil

    -- Build the widget first: if that fails, nothing on the device has changed.
    self.s = s
    self.timer = logic.timer_sanitize(s.timer_state, now)
    self.grid_plan, self.pic_for = nil, nil
    self.day_plan, self.day_broken, self.look_broken, self.notice_until, self.lit_key = nil, false, false, 0, nil
    self.grid_broken, self.online, self.account = false, nil, nil
    self.by_hand, self.said = nil, nil
    self.cover_broken = false
    drop_check()
    connect:drop()
    self:dropPicture()
    self:dropCover()
    if IS_KINDLE then
        local why
        self.account, why = read_account()
        if not self.account then logger.info("deskclock: not going online:", why) end
    end
    self:dayRefresh(now)
    local rem = self:reminder(now)
    self.reminder_key = rem and rem.key   -- in the first picture already
    self.look_key = self:lookKey(now)     -- the look is, too
    local screen = ClockScreen:new{ controller = self }

    self.screen = screen
    self.active, self.host_suspended, self.fails, self.last_draw = true, false, 0, nil
    self.no_sleep_until, self.controls_until = 0, 0

    local saved = {
        keepalive = PluginShare.keepalive,
        pause_auto_suspend = PluginShare.pause_auto_suspend,
    }
    self.saved = saved

    -- Minute ticks aren't user input, so AutoSuspend would otherwise fire after
    -- its timeout counted in *awake* seconds (monotonic time stops in sleep).
    PluginShare.pause_auto_suspend = true

    self.fail_logs = 0
    if IS_KINDLE then
        sleeper.restore_leftovers()   -- an earlier crashed run, if any
        -- No answer, twice: take the normal 0. Closing the clock must not leave it at 1,
        -- or the Kindle would never sleep and ignore the power button.
        saved.pss = sleeper.prevent_screensaver() or sleeper.prevent_screensaver() or 0
        local wifi = sleeper.wifi_enabled()
        self.rejoin = wifi == 1
        if self.rejoin then pcall(Wifi.connected) end   -- learns which network to ask for later
        sleeper.save_state(saved)     -- before changing anything
        local okp, pid = pcall(function()
            local ffi = require("ffi")
            pcall(ffi.cdef, "int getpid(void);")
            return ffi.C.getpid()
        end)
        sleeper.start_watchdog(okp and tonumber(pid) or nil)
        -- Same as the KeepAlive plugin: stop powerd's screensaver timeout, and
        -- tell AutoSuspend not to reset powerd's t1 timer (crashes otherwise).
        sleeper.set_prevent_screensaver(1)
        PluginShare.keepalive = true
        self:onlineStart(wifi)
    end
    local powerd = Device:getPowerDevice()
    if s.frontlight_off and Device:hasFrontlight() and powerd:isFrontlightOn() then
        saved.frontlight_was_on = true
        if IS_KINDLE then
            -- the user's level, so a crash restore isn't "level 1"
            local okl, lvl = pcall(powerd.frontlightIntensity, powerd)
            saved.fl = okl and tonumber(lvl) and lvl > 0 and lvl or 1
            sleeper.save_state(saved)
        end
        powerd:turnOffFrontlight()
    end

    UIManager:show(screen, "full")
    self.last_draw, self.last_flash, self.traces = now, now, false   -- show() already does the full refresh
    self.touch_until = now + s.touch_window
    self.stats = new_stats(now)
    self:trimBatteryLog(now)
    self:logBattery("start", now)
    self.next_log = math.floor(now / LOG_EVERY) * LOG_EVERY + LOG_EVERY
    logger.info("deskclock: started, touch irqs", IS_KINDLE and sleeper.touch_irqs() or "-")
    if opts.lock then
        self.idle_started = true
        self:listenPowerKey()
        self.cover_open = IS_KINDLE and sleeper.cover_state(self:hallFile()) or nil   -- open now
    end
    UIManager:nextTick(self.tick_fn)
end

-- The lock screen clock. While it runs, powerd ignores the power button (preventScreenSaver),
-- so the clock reads the key itself: KOReader opens only the touch screen. A press then goes
-- back to where the user was, whether the clock is awake or (sleepUntil) asleep.
local KEY_POWER, POWER_KEY_NAME = 116, "DeskClockPower"
function Ctl:listenPowerKey()
    local input = Device.input
    if not IS_KINDLE or self.power_key or not input or type(input.open) ~= "function"
        or type(input.event_map) ~= "table" then return end
    local path = sleeper.power_key_device()
    if not path then return end
    local owned = not (input.opened_devices and input.opened_devices[path])
    if owned then
        local ok, err = pcall(function() input:open(path) end)
        if not ok then logger.warn("deskclock: couldn't open the power key:", path, err); return end
    end
    input.event_map_adapter = input.event_map_adapter or {}
    self.power_key = { path = path, owned = owned, prev = input.event_map[KEY_POWER] }
    input.event_map[KEY_POWER] = POWER_KEY_NAME
    -- KOReader hands the event here and sends nothing on (nil).
    input.event_map_adapter[POWER_KEY_NAME] = function(ev)
        -- pressed (0 released, 2 held); not the press that just woke it from sleep (sleepUntil)
        if ev.value == 1 and not (self.key_skip_until and self:now() <= self.key_skip_until) then
            UIManager:nextTick(function() self:guard(function()
                local did = self:unlock("power button")
                if did == "reminder" then UIManager:nextTick(self.tick_fn)
                elseif not did then self:touched(true) end   -- a timer runs: show its controls
            end) end)
        end
    end
end

function Ctl:unlistenPowerKey()
    local pk, input = self.power_key, Device.input
    if not pk then return end
    self.power_key = nil
    input.event_map[KEY_POWER] = pk.prev
    input.event_map_adapter[POWER_KEY_NAME] = nil
    if pk.owned then input:close(pk.path) end
end

-- KOReader's hall sensor file on this Kindle (nil elsewhere).
function Ctl:hallFile()
    local ok, pd = pcall(function() return Device:getPowerDevice() end)
    return ok and pd and pd.hall_file or nil
end

-- The cover was closed while the lock screen clock runs. powerd ignores the cover then (the
-- clock sets preventScreenSaver; "Ignoring mag sensor" in its log), so the clock would go on
-- under it: close the clock and let KOReader put the Kindle to sleep for real, as the cover
-- would have. Opening the cover then wakes it on the page.
function Ctl:coverClosed()
    if not (self.active and self.idle_started and self.cover_open) or self:timerBusy() then return false end
    local ok, on = pcall(function() return Device:getPowerDevice():isHallSensorEnabled() end)
    if ok and on == false then return false end   -- switched off in KOReader (a magnetic stand, ...)
    local now = sleeper.cover_state(self:hallFile())
    return now ~= nil and now ~= self.cover_open
end

function Ctl:sleepForReal()
    logger.info("deskclock: cover closed, closing the lock screen clock and sleeping")
    self:stop()
    self.real_sleep_until = os.time() + 10   -- the power hook lets this one through
    UIManager:suspend()
end

-- Leave the lock screen clock, back to the page: a power press, or a wake from sleep. Not while a
-- reminder waits (this press shows it: "reminder") or a timer runs (the user started it: nil).
-- "closed" when it closes (next tick). The caller ticks if it doesn't.
function Ctl:unlock(why)
    if not (self.active and self.idle_started) or self:timerBusy() then return nil end
    if self:lightReminder(self:now()) then return "reminder" end
    logger.info("deskclock: " .. why .. ", closing the lock screen clock")
    UIManager:nextTick(function() self:guard(function() self:stop() end) end)
    return "closed"
end

-- failed: after an error. Then the idle clock stays away until the next touch: one that
-- fails each time would keep the Kindle awake for good.
function Ctl:stop(failed)
    if not self.active then return end
    self.active = false
    self.idle_started = false
    local okk, errk = pcall(function() self:unlistenPowerKey() end)
    if not okk then logger.err("deskclock: restore step failed: power key", errk) end
    Idle.last = os.time()   -- leaving the clock counts as activity
    Idle.failed = failed
    -- Each undo step runs on its own (pcall): one failing step must never
    -- leave the others (Wi-Fi, screensaver, alarm) undone.
    local function try(what, fn)
        local ok, err = pcall(fn)
        if not ok then logger.err("deskclock: restore step failed:", what, err) end
    end
    try("unschedule", function()
        UIManager:unschedule(self.tick_fn)
        UIManager:unschedule(self.sleep_fn)
        UIManager:unschedule(self.retry_fn)
    end)
    local was_busy = false
    try("online", function()
        if self.online and self.online:busy() then
            was_busy = true
            local o, ok = self.online, nil
            if o.planned then ok = o.result.ok end   -- the plan had come already
            o:abort()
            -- One asked for on the strip leaves the planned ones as they were.
            if not self.by_hand then self.s.myday_checks = Checks.ended(self.s.myday_checks, self:now(), ok) end
        end
    end)
    try("picture", function() self:dropPicture() end)
    try("cover", function() self:dropCover() end)
    local saved = self.saved or {}
    if IS_KINDLE then
        try("alarm", function()                       -- no RTC self-wake after exit
            sleeper.clear_alarm()
            if sleeper.alarm_armed() then
                sleeper.clear_alarm()
                logger.warn("deskclock: wake alarm needed a second clear; armed now:", sleeper.alarm_armed())
            end
        end)
        try("wifi", function()
            -- Deep sleep cut the connection, and the Kindle may have given it up.
            -- A check that was running may have asked just now: keep the distance.
            if self.rejoin then self.rejoin = 2; UIManager:scheduleIn(was_busy and 10 or 2, self.rejoin_fn) end
        end)
        try("screensaver", function()
            local want = saved.pss
            sleeper.set_prevent_screensaver(want)
            if sleeper.prevent_screensaver() ~= want then sleeper.set_prevent_screensaver(want) end
        end)
        try("state", sleeper.clear_state)
        -- Last: it exits by itself once the state file is gone.
        try("watchdog", sleeper.stop_watchdog)
    end
    try("keepalive", function()
        PluginShare.keepalive = saved.keepalive
        PluginShare.pause_auto_suspend = saved.pause_auto_suspend
    end)
    try("touch", touch_koreader)
    try("frontlight", function()
        if saved.frontlight_was_on then Device:getPowerDevice():turnOnFrontlight() end
    end)
    try("log", function() self:logBattery("stop", self:now()) end)
    try("timer", function() if self.s then self:saveTimer() end end)
    local screen = self.screen
    self.screen, self.saved = nil, nil
    if screen then try("close", function() UIManager:close(screen, "full") end) end
    logger.info("deskclock: stopped, everything restored; touch irqs", IS_KINDLE and sleeper.touch_irqs() or "-")
end

-- ------------------------------------------------------------------ the loop

-- Draw now and block until the e-ink update has finished, so the display's
-- wakelock is released before we try to suspend.
function Ctl:draw(now, mode)
    mode = mode or self.s.refresh_mode
    local hour = logic.hour_changed(self.last_draw, now)
    if not self.last_draw or (hour and math.abs(now - self.last_flash) >= FLASH_EVERY) then
        mode, self.last_flash = "full", now
    elseif hour or (self.traces and not self:controlsVisible()) then
        mode = "clean"
    end
    if not self:controlsVisible() then self.traces, self.said = false, nil end
    self.screen:refresh(mode)
    UIManager:forceRePaint()
    UIManager:waitForVSync()
    self.last_draw = now
end

-- The front light for an alert's blinks: KOReader's power object, the level now
-- and the level to blink to. nil without a light, or if it can't get brighter.
-- Kindle only: there setIntensityHW leaves KOReader's own setting alone, and the
-- watchdog can undo a crash.
local function blink_light(percent)
    if not IS_KINDLE or not Device:hasFrontlight() then return nil end
    local pd = Device:getPowerDevice()
    local was = pd:frontlightIntensityHW()
    local up = logic.blink_level(was, pd.fl_min, pd.fl_max, percent)
    if up then return pd, was, up end
end

-- The alert (no speaker): invert the whole screen `flash` times, and raise the
-- front light `blink` times with it. The light always goes back to the level
-- it had: after every blink, after an error, and after a crash (state file).
function Ctl:alert(a)
    local pd, was, up
    if a.blink > 0 then
        local ok
        ok, pd, was, up = pcall(blink_light, a.brightness)
        if not ok then
            logger.warn("deskclock: no front light for the alert:", pd)
            pd = nil
        end
    end
    local blinks = pd and a.blink or 0
    if blinks > 0 then
        -- powerd's own steps: one lower where KOReader adds an "off" step
        local extra = Device.canTurnFrontlightOff and not Device:canTurnFrontlightOff()
        self.saved.blink = extra and math.max(0, was - 1) or was
        self.saved.level = pd.fl_intensity
        sleeper.save_state(self.saved)
    end
    local bright = false
    local function half(i, on)   -- first half of a flash/blink: on; second: back
        if i <= blinks then
            bright = true
            pd:setIntensityHW(on and up or was)
            bright = on
        end
        if i <= a.flash then
            self.screen.inverted = on
            self.screen:refresh("full")
            UIManager:forceRePaint()
            UIManager:waitForVSync()
        else
            ffiUtil.usleep(BLINK_US)
        end
    end
    local ok, err = pcall(function()
        for i = 1, math.max(a.flash, blinks) do half(i, true); half(i, false) end
    end)
    if blinks > 0 then
        -- Believe the hardware, not the writes: one can fail without an error.
        local function is_back() return not bright and pd:frontlightIntensityHW() == was end
        for _ = 1, 3 do
            local okb, back = pcall(is_back)
            if okb and back then break end
            bright = not pcall(pd.setIntensityHW, pd, was)
        end
        self.saved.blink, self.saved.level = nil, nil
        sleeper.save_state(self.saved)
    end
    if not ok then error(err, 0) end
end

-- Next time we must be awake for, and whether deep sleep is allowed now.
function Ctl:plan(now)
    local target = logic.wake_target(now, self.timer)
    local awake_until = math.max(self.touch_until, self.controls_until)
    -- Also wake to hide the controls, end the touch window, or drop "Done".
    target = logic.earliest(target, now, self.controls_until, self.touch_until,
        self.timer.done_until, logic.timer_next_change(self.timer, now), self:dayNextChange(now))
    local may_sleep = IS_KINDLE and self.s.deep_sleep
        and now >= awake_until and now >= self.no_sleep_until
        and not (self.online and self.online:busy())
        and target - now >= logic.MIN_SLEEP
    return target, may_sleep
end

function Ctl:tick()
    if not self.active or self.host_suspended then return end
    UIManager:unschedule(self.tick_fn)
    UIManager:unschedule(self.sleep_fn)
    UIManager:unschedule(self.retry_fn)
    if self:coverClosed() then return self:sleepForReal() end

    local now = self:now()
    local alert = self:dayTick(now)
    local ev = logic.timer_check(self.timer, now)
    if ev == "ended" or ev == "phase" then   -- timer done / focus phase change or cycle done
        self:saveTimer()
        self.controls_until = 0
        alert = { flash = math.max(TIMER_FLASHES, alert and alert.flash or 0), blink = alert and alert.blink or 0, brightness = alert and alert.brightness }
    elseif ev then             -- "late" / "expired" / "phase_late": whole screen changes
        self:saveTimer()
        self.last_draw = nil
    end
    if alert then              -- once, also when a timer and a reminder meet
        -- A reminder is drawn before its first flash, so every flash shows.
        if not self.last_draw then self:draw(now) end
        self:alert(alert)
        self.last_draw = now   -- a flash ends on a full refresh
        if alert.flash > 0 then self.last_flash = now end
    end
    self:draw(now)
    self:chargeCheck()
    if now >= self.next_log then
        self:logBattery("row", now)
        self.next_log = math.floor(now / LOG_EVERY) * LOG_EVERY + LOG_EVERY
    end

    self:onlineTick(now)

    local target, may_sleep = self:plan(now)
    if may_sleep then
        -- Let KOReader poll input once first (a power press / tap during the
        -- draw must be seen before we suspend).
        self.sleep_target = target
        UIManager:nextTick(self.sleep_fn)
    else
        UIManager:scheduleIn(math.max(1, target - now), self.tick_fn)
    end
end

-- Runs one UI tick after tick(): re-check everything, then suspend.
function Ctl:sleepStep()
    if not self.active or self.host_suspended then return end
    local now = self:now()
    local target, may_sleep = self:plan(now)
    if not may_sleep then
        return UIManager:scheduleIn(math.max(1, target - now), self.tick_fn)
    end
    -- powerd must be idle: if it is entering its own suspend, stand aside.
    local pst = sleeper.powerd_state()
    if pst and pst ~= "" and pst ~= "active" then
        logger.dbg("deskclock: powerd busy:", pst)
        return UIManager:scheduleIn(2, self.tick_fn)
    end
    self:sleepUntil(target)
end

function Ctl:sleepUntil(target)
    local t_call = self:now()
    local irq_before = sleeper.irq_snapshot()
    sleeper.rtc_sleep(logic.sleep_seconds(target, t_call))
    local t_ret = self:now()
    local kind = logic.classify_wake(t_call, t_ret, target)
    logger.dbg("deskclock: wake", kind, t_ret - t_call, "s")
    local st = self.stats
    if st then
        st.wakes = st.wakes + 1
        if kind == "failed" then st.failed = st.failed + 1
        else st.slept = st.slept + math.max(0, t_ret - t_call) end
        if kind == "early" then st.early = st.early + 1 end
    end

    if kind == "normal" then
        self.fails = 0
        UIManager:nextTick(self.tick_fn)
    elseif kind == "failed" then
        -- Suspend refused (a wakeup source was busy): retry a few times, then
        -- back off and stay awake for a while. rtcwake may leave its alarm set.
        sleeper.clear_alarm()
        self.fails = self.fails + 1
        -- Log why, first 3 per run only: reading dmesg costs awake time.
        -- (On a PW5 SE: rtcwake gets EBUSY about 2 s after an RTC wake, with
        -- no wakeup source active; the 0.5 s retry always succeeds.)
        self.fail_logs = (self.fail_logs or 0) + 1
        if self.fail_logs <= 3 then
            local ok, err, kern, active = pcall(sleeper.suspend_failure_info)
            if ok then logger.warn("deskclock: suspend refused; active:", active, "rtcwake:", err, "kernel:", kern) end
        end
        if self.fails <= MAX_FAILS then
            -- The busy spell right after a resume is short: retry soon.
            UIManager:scheduleIn(self.fails == 1 and 0.5 or 2, self.retry_fn)
        else
            self.fails = 0
            self.no_sleep_until = t_ret + FAIL_BACKOFF
            logger.warn("deskclock: suspend keeps failing, staying awake for", FAIL_BACKOFF, "s")
            UIManager:scheduleIn(math.max(1, target - t_ret), self.tick_fn)
        end
    else -- early: power button (or another wake source)
        self.fails = 0
        sleeper.clear_alarm()
        -- Debug aid: which interrupt line woke us (power key vs Qi vs hall).
        local irq_after = sleeper.irq_snapshot()
        for k, v in pairs(irq_after) do
            if irq_before[k] and v > irq_before[k] then logger.info("deskclock: early wake irq", k, v - irq_before[k]) end
        end
        logger.info("deskclock: touch irqs after early wake", sleeper.touch_irqs())
        -- The lock screen clock stands in for sleep: the power key or the cover goes back to
        -- where the user was. Anything else (a charger, a Qi stand) leaves it asleep.
        if self.idle_started and not self:timerBusy() then
            self.key_skip_until = t_ret + 2   -- this press may still come in as a key event
            local cause = sleeper.wake_cause(irq_before, irq_after)
            if self:coverClosed() then return UIManager:nextTick(function() self:guard(function() self:sleepForReal() end) end) end
            if cause == "other" and self.power_key then
                logger.info("deskclock: woken by something else, the lock screen clock sleeps on")
                return UIManager:nextTick(self.tick_fn)
            end
            if self:unlock(cause == "cover" and "cover" or "woken by hand") == "closed" then return end
            return UIManager:nextTick(self.tick_fn)   -- a reminder shows
        end
        if self:lightReminder(t_ret) then return UIManager:nextTick(self.tick_fn) end
        self.touch_until = t_ret + self.s.touch_window
        -- Woken by hand: show the controls straight away.
        self.controls_until = t_ret + CONTROLS_SECS
        UIManager:nextTick(self.tick_fn)
    end
end

function Ctl:retry()
    if not self.active or self.host_suspended then return end
    self:tick()   -- re-plans from now; tick sleeps again if still allowed
end

-- ------------------------------------------------------------------ input / events

-- Any tap: keep touch alive and re-plan. With show_controls, reveal them.
function Ctl:touched(show_controls)
    if not self.active then return end
    local now = self:now()
    self.touch_until = now + self.s.touch_window
    -- While a check asked for on the strip runs, the strip stays.
    if show_controls then self.controls_until = now + (self.by_hand and CHECK_SECS or CONTROLS_SECS) end
    UIManager:nextTick(self.tick_fn)
end

function Ctl:showControls() self:touched(true) end

function Ctl:hideControls()
    self.controls_until = 0
    self:touched(false)
end

function Ctl:dismissDone()
    self.timer.done_until = nil
    self:saveTimer()
    self.last_draw = nil          -- whole screen changes: one full refresh
    self:touched(false)
end

-- Step through the faces (delta = +1 / -1), keeping the controls up.
function Ctl:stepFace(delta)
    local faces = ClockScreen.FACES
    local cur = (ClockScreen.FACE_BY_ID[self:faceId()] or faces[1]).index
    local nxt = (cur - 1 + delta) % #faces + 1
    self.s.face = faces[nxt].id
    self.s.face_hold = self.day_plan and "?" or nil   -- without a list there's nothing to hold off
    save_settings(self.s)
    -- "ui" refresh (no flash) while browsing; cleaned once the buttons are gone.
    self.traces = true
    self:touched(true)
end

-- A control-strip button (see deskclock_screen paintControls).
function Ctl:action(id, arg)
    if not self.active then return end
    local now = self:now()
    if id == "exit" then return self:stop() end
    if id == "face" then return self:stepFace(arg) end
    if id == "check" then return self:checkNow() end
    if id == "timer_start" then
        logic.timer_start(self.timer, now, arg)
        self.controls_until = 0   -- show the countdown right away
        self.last_draw = nil
    elseif id == "focus_start" then
        logic.focus_start(self.timer, now)
        self.controls_until = 0
        self.last_draw = nil
    elseif id == "focus_pause" then
        logic.focus_toggle_pause(self.timer, now)
        self.controls_until = 0
        self.last_draw = nil
    elseif id == "timer_add" then
        logic.timer_add(self.timer, now, arg)
    elseif id == "timer_cancel" then
        logic.timer_cancel(self.timer)
        self.controls_until = 0
        self.last_draw = nil
    end
    self:saveTimer()
    self:touched(self.controls_until > now)
end

-- ------------------------------------------------------------------ charge limit
-- The charge limit lives in the Smart charge limit plugin (smartchargelimit.koplugin).
-- KOReader's timers don't run while the clock deep-sleeps, so ask it to check
-- at every wake. Looked up each time: never rely on the plugin load order.

local function smartcharge()
    local sc = PluginShare.smartcharge
    if type(sc) == "table" and sc.api == 1 then return sc end
    return nil
end

function Ctl:chargeCheck()
    if not IS_KINDLE then return end
    local sc = smartcharge()
    if sc and type(sc.check) == "function" then pcall(sc.check, "deskclock") end
end

-- A timer or Focus session runs (or shows "Done"): the user started it on
-- purpose, so the idle clock stays open for it.
function Ctl:timerBusy()
    local t = self.timer
    return t ~= nil and (logic.timer_running(t) or t.done_until ~= nil)
end

-- KOReader is entering its own (powerd) suspend: never call rtcwake now.
function Ctl:onHostSuspend()
    if not self.active then return end
    self.host_suspended = true
    UIManager:unschedule(self.tick_fn)
    UIManager:unschedule(self.sleep_fn)
    UIManager:unschedule(self.retry_fn)
    if self.online and self.online:busy() then self.online:suspend() end
    -- No stray self-wake from an alarm a refused rtcwake left behind.
    if IS_KINDLE then sleeper.clear_alarm() end
    -- Don't leave Amazon's apps frozen through powerd's suspend handshake.
    -- (The Smart charge limit plugin switches charging on for this sleep itself.)
end

function Ctl:onHostResume()
    if not self.active then return end
    self.host_suspended = false
    if self.online and self.online:busy() then self.online:resume() end
    -- The idle clock stood in for sleep. After a real sleep (power button or
    -- cover), waking goes back to where the user was: close the clock. Next
    -- tick, so the Resume event finishes going round the windows first.
    -- (Not while a reminder waits: the first wake shows it.)
    if self:unlock("woke from a real sleep") == "closed" then return end
    -- KOReader already queues a full refresh on resume: don't add a second one.
    self.last_draw, self.last_flash = self:now(), self:now()
    self.touch_until = self:now() + self.s.touch_window
    UIManager:nextTick(self.tick_fn)
end

-- Stable function references (unschedule() matches by reference), each
-- wrapped so a Lua error stops the clock cleanly.
Ctl.tick_fn = function() Ctl:guard(function() Ctl:tick() end) end
Ctl.sleep_fn = function() Ctl:guard(function() Ctl:sleepStep() end) end
Ctl.retry_fn = function() Ctl:guard(function() Ctl:retry() end) end
-- After the clock was closed: ask for the connection it had, twice at most. The
-- second time also if there seemed to be one: right after a wake-up that can be old.
Ctl.rejoin_fn = function()
    if Ctl.active or not Ctl.rejoin then return end
    Ctl.rejoin = Ctl.rejoin > 1 and Ctl.rejoin - 1
    pcall(Wifi.ask)
    if Ctl.rejoin then UIManager:scheduleIn(10, Ctl.rejoin_fn) end
end
-- KOReader itself closes: there is no later.
function Ctl:quit()
    self:stop()
    if self.rejoin then pcall(Wifi.ask) end
end
Ctl.online_fn = function() Ctl:guard(function() if Ctl.active and Ctl.online then Ctl.online:step() end end) end

-- ===================================================================== plugin

local DeskClock = WidgetContainer:extend{
    name = "deskclock",
    is_doc_only = false,
}

-- Idle clock: every tap, swipe or key press resets the countdown.
function DeskClock:onInputEvent()
    Idle.last, Idle.failed = os.time(), nil
end

-- KOReader is going to sleep: no idle clock over the screensaver.
-- (onResume schedules the check again.)
function DeskClock:onSuspend()
    connect:drop()
    if self.idle_task then UIManager:unschedule(self.idle_task) end
end

function DeskClock:onResume()
    Idle.last, Idle.failed = os.time(), nil   -- back from KOReader's own sleep: start counting afresh
    if not Ctl.active then Idle.ran = nil end
    self:scheduleIdle()
end

-- From the Smart charge limit plugin: note pauses/resumes in the battery log.
function DeskClock:onChargeLimitChanged(st)
    if Ctl.active and type(st) == "table" then
        pcall(function() Ctl:logBattery(st.paused and "charge_paused" or "charge_resumed", Ctl:now()) end)
    end
end

function DeskClock:onCloseWidget()
    connect:drop()
    if self.idle_task then UIManager:unschedule(self.idle_task) end
end

function DeskClock:scheduleIdle(delay)
    if not self.idle_task then return end
    UIManager:unschedule(self.idle_task)
    if not settings().idle_clock and not Idle.ran then return end
    -- Check at least every 30 s, so a changed sleep timeout is picked up.
    UIManager:scheduleIn(math.min(30, math.max(5, delay or idle_after())), self.idle_task)
end

function DeskClock:idleCheck()
    if switched_off() then return end
    local on, t = settings().idle_clock, G_reader_settings:readSetting("auto_suspend_timeout_seconds", 15 * 60)
    -- Switched off: only if KOReader's auto-suspend is on, and until it wakes up again.
    if not on and not (Idle.ran and type(t) == "number" and t > 0) then return end
    local after = idle_after()
    if Ctl.active then return self:scheduleIdle(after) end   -- rescheduled again on stop (input)
    if Device.screen_saver_mode then return end              -- asleep: onResume reschedules
    local idle = os.time() - Idle.last
    if idle < after then
        local ok, err = pcall(say_in_use)
        if not ok then logger.warn("deskclock: couldn't tell the Kindle it's in use:", err) end
        return self:scheduleIdle(after - idle)
    end
    if not on or Idle.failed then return self:scheduleIdle(after) end   -- KOReader's sleep comes next
    -- Without deep sleep the clock would keep the Kindle fully awake: KOReader's own sleep instead.
    if IS_KINDLE and settings().deep_sleep == false then return self:scheduleIdle(after) end
    -- Something asked KOReader to stay awake (Keep-alive, USB tablet, ...): respect it.
    if PluginShare.keepalive or PluginShare.pause_auto_suspend or busy_window() or connect:busy() then
        return self:scheduleIdle(after)
    end
    logger.info("deskclock: idle for", idle, "s, starting the clock instead of sleeping")
    Ctl:guard(function() Ctl:start{ lock = true } end)
    self:scheduleIdle(after)
end

-- The power button on a Kindle. A press makes powerd leave "active" for "screenSaver" and send
-- "IntoSS": KOReader draws its screensaver (Device:intoScreenSaver) and sends its Suspend event.
-- About 2 min later powerd suspends the Kindle by itself, whatever KOReader does. With "Use as
-- lock screen" (idle_clock) on, the clock takes the screensaver's place instead:
--   * it starts as the lock screen, then asks powerd to wake up again ("wakeUp"). Back in
--     "active", with preventScreenSaver set by the clock, powerd stays out of the way and the
--     clock runs its own loop: a minute tick, then deep sleep on a timer. Left in "screenSaver",
--     powerd would suspend the Kindle and freeze the clock (seen on the device, 2026-12-20).
--   * powerd answers with "OutOfSS". There was no Suspend event, so there is no Resume either:
--     that answer is skipped (expect_out).
--   * the next press closes it (Ctl:listenPowerKey, Ctl:unlock).
-- If powerd doesn't come back to "active" within HANDOFF_SECS, the clock gives up and KOReader's
-- own screensaver and sleep follow, as with the setting off. Without deep sleep the clock would
-- keep the Kindle fully awake: then too KOReader's own sleep.
local BUTTON_SUSPEND = 2   -- powerd's source for the power button (cover and hall sensor differ)
local HANDOFF_SECS = 5
local function hook_power_button()
    if not IS_KINDLE or type(Device.intoScreenSaver) ~= "function" or type(Device.outofScreenSaver) ~= "function"
        or Device.deskclock_power_hook then return end
    local orig_in, orig_out = Device.intoScreenSaver, Device.outofScreenSaver
    Device.deskclock_power_hook = true
    local expect_out = false   -- we asked powerd to wake up: its OutOfSS is ours to skip
    local pending              -- { dev, source } for the fallback

    local function fallback()
        local p = pending
        pending = nil
        if not p or p.dev.screen_saver_mode then return end
        local st = sleeper.powerd_state()
        if not (st and st ~= "" and st ~= "active") then return end   -- back (or unknown: as sleepStep)
        logger.warn("deskclock: powerd stayed in", st, "- KOReader's own screensaver instead")
        if Ctl.active then Ctl:guard(function() Ctl:stop() end) end
        expect_out = false
        orig_in(p.dev, p.source)
    end

    -- powerd has left "active" for our press: ask it back.
    local function back_to_active(dev, source)
        expect_out = true
        pending = { dev = dev, source = source }
        sleeper.powerd_wake()
        UIManager:unschedule(fallback)
        UIManager:scheduleIn(HANDOFF_SECS, fallback)
    end

    Device.intoScreenSaver = function(dev, source, ...)
        local real = Ctl.real_sleep_until and os.time() <= Ctl.real_sleep_until
        Ctl.real_sleep_until = nil
        if source == BUTTON_SUSPEND and not dev.screen_saver_mode and not real then
            if Ctl.active and Ctl.idle_started and not Ctl:timerBusy() then
                -- powerd passed a press on while the lock screen clock runs (not seen on a PW5 SE,
                -- which ignores the button then): back to the page.
                Ctl:guard(function() Ctl:unlock("power button") end)
                back_to_active(dev, source)
                return
            elseif not Ctl.active and settings().idle_clock and settings().deep_sleep ~= false
                and not PluginShare.keepalive and not Idle.failed then
                Ctl:guard(function() Ctl:start{ lock = true, quick = true } end)
                if Ctl.active then
                    logger.info("deskclock: power button, showing the clock instead of the screensaver")
                    UIManager:forceRePaint()
                    back_to_active(dev, source)
                    return
                end
            end
        end
        -- KOReader takes this one: its own OutOfSS follows, and no fallback of ours.
        expect_out, pending = false, nil
        UIManager:unschedule(fallback)
        return orig_in(dev, source, ...)
    end

    Device.outofScreenSaver = function(dev, source, ...)
        if expect_out and not dev.screen_saver_mode then
            expect_out = false
            logger.dbg("deskclock: powerd is back to active")
            -- No Resume: KOReader never got a Suspend. Without the clock up (a press closed it),
            -- powerd's screensaver timer may have run out meanwhile: start it again, and redraw
            -- in case the framework painted on the way out.
            if not Ctl.active then
                pcall(function() Device:getPowerDevice():resetT1Timeout() end)
                UIManager:scheduleIn(1, function() UIManager:setDirty("all", "full") end)
            end
            return
        end
        return orig_out(dev, source, ...)
    end
end

local function top_icon()
    return Topbar.icon_name(Topbar.DIR, lfs.currentdir(), function(path) return lfs.attributes(path, "mode") == "file" end)
end

function DeskClock:init()
    hook_power_button()
    -- An earlier run that crashed may have left the light blinking or apps paused,
    -- and one of an earlier version Wi-Fi off.
    if IS_KINDLE and not Ctl.active then
        local ok, left = pcall(sleeper.restore_leftovers)
        if ok and left and left.level then
            -- It crashed in a blink, and KOReader may have started with that level.
            pcall(function()
                local p = Device:getPowerDevice()
                p.fl_intensity = left.level
                p:_decideFrontlightState()
            end)
        end
        if ok and left and left.fl and left.fl > 0 then
            pcall(function()
                local p = Device:getPowerDevice()
                p:setIntensity(left.fl)
                p:turnOnFrontlight()
            end)
        end
    end
    self.ui.menu:registerToMainMenu(self)
    Topbar.attach(self.ui.menu, function() return settings().top_icon and not switched_off() end, top_icon)
    -- Idle clock: hear every input event (registerWidget also unhooks us on close).
    self.idle_task = function() self:idleCheck() end
    UIManager.event_hook:registerWidget("InputEvent", self)
    self:scheduleIdle()
end

local function toggle_item(text, key, help)
    return {
        text = text,
        help_text = help,
        checked_func = function() return settings()[key] end,
        callback = function()
            local s = settings()
            s[key] = not s[key]
            save_settings(s)
        end,
    }
end

-- An entry for hours of the day: from, to = { setting, hour to suggest }. The
-- same hour twice means off.
local function hours_item(title, help, from, to)
    local function item(label, this, other, step)
        return {
            text_func = function()
                local h = settings()[this[1]]
                return label .. ": " .. (type(h) == "number" and hour_text(h) or _("not set"))
            end,
            keep_menu_open = true,
            callback = function(touchmenu_instance)
                local h = settings()[this[1]]
                UIManager:show(require("ui/widget/spinwidget"):new{
                    title_text = title .. ": " .. label,
                    value = type(h) == "number" and h or this[2], value_min = 0, value_max = 23,
                    ok_text = _("Set"), ok_always_enabled = type(h) ~= "number",   -- the suggestion may be right
                    callback = function(spin)
                        local s = settings()
                        s[this[1]] = spin.value
                        if type(s[other[1]]) ~= "number" then s[other[1]] = (spin.value + step) % 24 end   -- one hour
                        save_settings(s)
                        if touchmenu_instance then touchmenu_instance:updateItems() end
                    end,
                })
            end,
        }
    end
    return {
        text_func = function() local s = settings(); return title .. ": " .. (hours_text(s[from[1]], s[to[1]]) or _("off")) end,
        help_text = help,
        sub_item_table = { item(_("From"), from, to, 1), item(_("To"), to, from, -1) },
    }
end

-- The entry for the quiet hours.
local function quiet_item()
    return hours_item(_("Quiet at night"), _("Between these hours the clock leaves you alone: no line with what's next, no flashing or blinking, and it doesn't go online. A reminder's text still shows. The same hour twice turns this off."),
        { "quiet_from", 0 }, { "quiet_to", 7 })
end

-- The menu's "What's next: ..." where there's no TRMNL.
local function list_text()
    local ok, pf = pcall(read_plan)
    if ok and pf.err then return _("What's next: your list has a mistake") end
    if not (ok and pf.plan) then return _("What's next: no list yet") end
    local n = 0
    for _ in pairs(pf.plan.items) do n = n + 1 end
    return T(_("What's next: %1 items"), n)
end

-- Where the list goes, and what is wrong with it.
local function list_info()
    local ok, pf = pcall(read_plan)
    if not ok then return tostring(pf) end
    local text = T(_("Your list is this file. The clock reads it again when it changes.\n\n%1"), pf.path)
    if pf.err then
        text = text .. "\n\n" .. T(_("Mistake: %1"), pf.err)
        if pf.plan then text = text .. "\n\n" .. _("Until it's fixed, the last good list is used.") end
    elseif not pf.plan then
        text = text .. "\n\n" .. _("There's no list there yet. The README shows an example.")
    end
    return text
end

-- What is wrong with it, in a line, or nil. own: it's a file the user writes, so
-- say which.
local function list_mistake(own)
    local ok, pf = pcall(read_plan)
    if not (ok and pf.err) then return nil end
    local text = T(_("Your list has a mistake: %1."), pf.err)
    return own and text .. "\n" .. T(_("The file: %1"), pf.path) or text
end

-- The menu's "TRMNL: ..." line. What's wrong is explained by "Sync with TRMNL".
local function trmnl_text()
    local ok, pf = pcall(read_plan)
    if ok and pf.err then return _("TRMNL: your list has a mistake") end
    local account = read_account()
    if account then return account.server and _("TRMNL: connected") or _("TRMNL: only what's next") end
    return connect:mistake() and _("TRMNL: the account file has a mistake") or _("TRMNL: not connected")
end

local function say(text) UIManager:show(require("ui/widget/infomessage"):new{ text = text }) end

-- Does the list say itself when the TRMNL screen shows today? Then the switch in
-- the menu doesn't count.
local function by_list()
    local ok, pf = pcall(read_plan)
    return ok and pf.plan and Plan.sets_grid(pf.plan, os.time()) or false
end

-- The menu's "Show TRMNL screen": a checkbox, or, while the list decides, a
-- line without one that says where to change it.
local function screen_item()
    local function checked() return settings().trmnl_on == true end
    return setmetatable({
        text_func = function() return by_list() and _("Show TRMNL screen: when your list says") or _("Show TRMNL screen") end,
        help_text = _("Shows your TRMNL screen all day, with the clock in it. A screen without a place for the clock is never shown. At night you see only the clock; Quiet at night says when night is."),
        callback = function()
            if by_list() then return say(_("Your list says when the TRMNL screen shows. Change it there.")) end
            local s = settings()
            s.trmnl_on = s.trmnl_on ~= true
            save_settings(s)
        end,
    }, { __index = function(_, k)   -- KOReader draws a checkbox for an entry that has this
        if k == "checked_func" and not by_list() then return checked end
    end })
end

-- Off unless the user wants it: a server's welcome page would hide the clock, too.
local function whole_item()
    return {
        text = _("Show screens without the clock"),
        help_text = _("Also shows a TRMNL screen that has no place for the clock, such as a plugin that fills the screen. It takes the place of the clock: press the power button to see the clock for a few seconds. Timers and reminders still show."),
        checked_func = function() return settings().trmnl_whole == true end,
        callback = function()
            local s = settings()
            s.trmnl_whole = s.trmnl_whole ~= true or nil
            save_settings(s)
        end,
    }
end

-- Why the clock doesn't go online by itself any more today, or nil.
local function paused() return Checks.paused(settings().myday_checks, os.time(), { low = battery_low() }) end

-- The menu's "Sync with TRMNL", with how the checks are going.
local function check_text()
    if not read_account() then return _("Sync with TRMNL") end
    local why, st = paused(), settings().myday_checks
    if why == "limit" then return T(_("Sync with TRMNL (%1 checks today, the limit)"), Checks.MAX_A_DAY) end
    if why then return _("Sync with TRMNL (battery low: once a day)") end
    local t = type(st) == "table" and tonumber(st.ok_at)
    if not t then return _("Sync with TRMNL") end
    return T(_("Sync with TRMNL (last: %1)"), (Plan.day_of(t) == Plan.day_of(os.time()) and "" or os.date("%d %b ", t))
        .. Day.clock_hm(t, G_reader_settings:isTrue("twelve_hour_clock")))
end

local function paused_info()
    local why = paused()
    if why == "limit" then return _("The clock won't check by itself again today, to save battery. It starts again tomorrow. You can still sync by hand.") end
    return why and T(_("Battery below %1 %, so the clock checks once a day. Charge the Kindle for more."), LOW_BATTERY) or nil
end

-- Runs go() once the Kindle is connected: at once, or after asking it to connect,
-- as a check in the clock does. Never switches Wi-Fi on: off is the user's choice.
-- also: what to say besides if that fails, or nil.
with_wifi = function(go, also)
    also = also and "\n\n" .. also or ""
    if checking then return UIManager:show(checking.wait) end   -- tapped away, still running
    if Location.online() then return go() end
    if sleeper.wifi_enabled() ~= 1 then return say(_("Turn on Wi-Fi first.") .. also) end
    local c = { wait = require("ui/widget/infomessage"):new{ text = _("Connecting to Wi-Fi…") } }
    checking = c
    UIManager:show(c.wait)
    local waited, helped, due = 0, 0, 0
    local function poll()
        if checking ~= c then return end
        if Location.online() then drop_check(); return go() end
        if waited >= Online.CONNECT_MAX then
            drop_check()
            return say(_("Couldn't connect to Wi-Fi. Connect in KOReader's or the Kindle's Wi-Fi settings, then try again.") .. also)
        end
        helped, due = Online.help(Wifi, waited, helped, due)
        waited = waited + 1
        UIManager:scheduleIn(1, poll)
    end
    poll()
end

-- One download outside the clock, for c = checking. cb gets the answer (see
-- deskclock_online), or is never called if the check was dropped.
local function download(c, what, limit, cb)
    local env, why = c.env, nil
    c.child, why = env.spawn(what)
    if not c.child then return cb{ ok = false, why = why } end
    local till = env.now() + limit
    local function poll()
        if checking ~= c then return end
        local ok, err = pcall(function()
            local done, answer = env.poll(c.child)
            if not done and env.now() < till then return UIManager:scheduleIn(0.5, poll) end
            if not done then env.kill(c.child) end
            c.child = nil
            cb(done and answer or { ok = false, why = _("no answer") })
        end)
        if not ok then
            logger.err("deskclock: check now:", err)
            drop_check()
        end
    end
    UIManager:scheduleIn(0.5, poll)
end

-- "Sync with TRMNL": the same downloads, with Wi-Fi as it is, and what came of them:
-- "Up to date." if all is well, else a line for each thing that isn't.
local function check_online(account, touchmenu_instance)
    local wait = require("ui/widget/infomessage"):new{ text = _("Syncing…") }
    UIManager:show(wait)
    local up = upright() and both_ways(account)   -- the picture for the way it stands now
    local one = not Net.upright(account) and Net.as_drawn(account)   -- then its shape says which way
    local c = { wait = wait, env = net_env(account, { settings = settings }, function() return up end) }
    checking = c
    local worked, problems, refused, note = {}, {}, false, nil
    local function finish()
        drop_check()
        if not refused then problems[#problems + 1] = list_mistake(not account.plan) end   -- no new list came: what's wrong with the old one
        local lines = {}
        if not problems[1] then
            lines[1] = _("Up to date.") .. (note and " " .. note or "")
        else
            if worked.list then lines[#lines + 1] = _("Your list is up to date.") end
            if worked.screen then lines[#lines + 1] = _("Your TRMNL screen is up to date.") .. (note and " " .. note or "")
            else lines[#lines + 1] = note end
            for _, p in ipairs(problems) do lines[#lines + 1] = p end
        end
        lines[#lines + 1] = paused_info()
        say(table.concat(lines, "\n\n"))
        if touchmenu_instance then touchmenu_instance:updateItems() end
    end
    local function got_picture(answer)
        local s, pic, why, no_box = settings(), nil, nil, nil
        local on, plan = s.trmnl_on == true, read_plan().plan
        local grid = plan and Plan.sets_grid(plan, os.time())
        local for_up = answer.upright == true   -- the way it was fetched for (or drawn for)
        local slot = SLOTS[for_up]
        if answer.ok then
            local w, h = Device.screen:getWidth(), Device.screen:getHeight()
            if for_up then pic, why, no_box = Picture.load(slot.path, math.min(w, h), math.max(w, h), nil, s.trmnl_whole == true)   -- upright even if turned meanwhile; never turned itself
            else pic, why, no_box = Picture.load(slot.path, math.max(w, h), math.min(w, h), account.turn, s.trmnl_whole == true) end
            local fine = pic ~= nil or no_box ~= nil   -- the download itself worked
            s[slot.is] = fine and { name = answer.body, bytes = answer.bytes } or nil
            if fine then
                s[slot.day] = Plan.day_of(os.time())
                if not account.plan then s.myday_checks = Checks.ended(s.myday_checks, os.time(), true) end
            end
            save_settings(s)
        end
        if pic then
            worked.screen = true
            if not grid and not on then note = _("To see your TRMNL screen, tap Show TRMNL screen.")
            elseif no_pictures(account) or one and not for_up and upright() then note = _("Turn the Kindle on its side to see your TRMNL screen.")
            elseif one and for_up and not upright() then note = _("Stand the Kindle upright to see your TRMNL screen.") end
        elseif no_box == true then
            note = _("Your TRMNL screen has no space for the clock, so it isn't shown. The README shows how to add it. To see the screen without the clock, tick Show screens without the clock.")
        elseif not answer.ok and answer.no_screen then
            problems[#problems + 1] = Connect.no_screen(account.server, true)
        else
            problems[#problems + 1] = T(_("Couldn't get your TRMNL screen: %1."), why or answer.why)
        end
        if pic then Picture.free(pic) end
        finish()
    end
    if not account.plan then return download(c, "picture", 60, got_picture) end
    download(c, "plan", 30, function(answer)
        local pf, text, why = read_plan(), nil, answer.why
        local old, ok = pf.plan, false
        if answer.ok then text, why = Net.plan_text(answer.body, decode_json) end
        if text then ok, why = pf:offer(text); refused = not ok end
        if ok then
            local s = settings()
            s.myday_checks = Checks.ended(s.myday_checks, os.time(), true)
            save_settings(s)
        end
        if ok then
            worked.list = true
        elseif text then   -- it came, and was refused
            problems[#problems + 1] = T(old and _("Your new list has a mistake, so the last one is still used: %1.") or _("Your new list has a mistake: %1."), why)
        else
            problems[#problems + 1] = T(_("Couldn't get your list: %1."), why) .. (old and " " .. _("The last one is still used.") or "")
        end
        if account.server then download(c, "picture", 60, got_picture) else finish() end
    end)
end

local function check_now(touchmenu_instance)
    local account = read_account()
    if not account then
        local lines, wrong = { list_mistake(true) }, connect:mistake()
        if wrong then lines[#lines + 1] = T(_("The account file has a mistake: %1.\n\n%2"), wrong, account_path()) end
        return say(lines[1] and table.concat(lines, "\n\n") or _("To see your TRMNL screen on the clock, tap Connect."))
    end
    with_wifi(function() check_online(account, touchmenu_instance) end, list_mistake(not account.plan))
end

-- The last entry of a section of the menu: a line under it.
local function section_end(item)
    item.separator = true
    return item
end

function DeskClock:addToMainMenu(menu_items)
    menu_items.deskclock = {
        text = _("Desk clock"),
        sorting_hint = "tools",
        enabled_func = function() return not switched_off() end,
        sub_item_table = {
            {
                text = _("Start desk clock"),
                callback = function(touchmenu_instance)
                    if touchmenu_instance then touchmenu_instance:closeMenu() end
                    UIManager:nextTick(function()
                        Ctl:guard(function() Ctl:start() end)
                        Idle.ran = IS_KINDLE   -- only a Kindle needs telling that it is in use
                        self:scheduleIdle()
                    end)
                end,
            },
            section_end({
                text = _("Use as lock screen"),
                help_text = IS_KINDLE
                    and _("The desk clock takes the place of the screensaver: when KOReader would go to sleep because you stopped using it, and when you press the power button.\n\nPress the power button again to go straight back to where you were. While a timer runs, the clock stays.\n\nIt uses a little battery, about 4 % a day. The cover still puts the Kindle fully to sleep. Skipped while Keep-alive is on or Deep sleep is off.")
                    or _("The desk clock takes the place of the screensaver when KOReader would go to sleep because you stopped using it.\n\nIt keeps the screen awake, so it is best on a charger. Skipped while Keep-alive is on."),
                checked_func = function() return settings().idle_clock end,
                callback = function()
                    local s = settings()
                    s.idle_clock = not s.idle_clock
                    save_settings(s)
                    Idle.last = os.time()
                    self:scheduleIdle()
                end,
            }),
            {
                text_func = function()
                    local f = ClockScreen.FACE_BY_ID[settings().face] or ClockScreen.FACES[1]
                    return _("Clock face") .. ": " .. f.name
                end,
                help_text = _("25 faces in four families. Each entry is shown in the face's own font. You can also switch faces on the clock itself with ‹ face ›."),
                -- One submenu per family (Digits, Dials, Type, Ambient).
                sub_item_table_func = function()
                    local items, by_family = {}, {}
                    for _, f in ipairs(ClockScreen.FACES) do
                        local fam = f.family or "Digits"
                        if not by_family[fam] then
                            by_family[fam] = {}
                            local list = by_family[fam]
                            items[#items + 1] = {
                                text_func = function()
                                    local cur = ClockScreen.FACE_BY_ID[settings().face]
                                    return fam .. ((cur and cur.family == fam) and "  ✓" or "")
                                end,
                                sub_item_table = list,
                            }
                        end
                        local list = by_family[fam]
                        list[#list + 1] = {
                            text = f.name .. "   21:45",
                            -- draw this entry in the face's own font
                            font_func = function(size) return ClockScreen.menuFaceFor(f, size) end,
                            radio = true,
                            checked_func = function() return settings().face == f.id end,
                            callback = function()
                                local s = settings()
                                s.face = f.id
                                local ok, pf = pcall(read_plan)
                                s.face_hold = ok and pf.plan and "?" or nil
                                save_settings(s)
                            end,
                        }
                    end
                    return items
                end,
            },
            {
                text_func = function()
                    local p = settings().font_path
                    local f = p and io.open(p, "rb")
                    if f then f:close() else p = nil end
                    return _("Font") .. ": " .. (p and p:match("([^/]+)$") or _("face default"))
                end,
                help_text = _("Each face comes with its own font. Pick another font here to use it on every face instead (each entry is shown in its own font)."),
                sub_item_table_func = function()
                    local items = { {
                        text = _("Face default"),
                        radio = true,
                        checked_func = function() return settings().font_path == nil end,
                        callback = function() local s = settings(); s.font_path = nil; save_settings(s) end,
                        separator = true,
                    } }
                    local ok, FontList = pcall(require, "fontlist")
                    local list = ok and FontList:getFontList() or {}
                    local seen = {}
                    for _, path in ipairs(list) do
                        local base = path:match("([^/]+)$") or path
                        if not seen[base] and base:lower():match("%.[ot]t[fc]$") then
                            seen[base] = true
                            items[#items + 1] = {
                                text = base:gsub("%.[^.]+$", "") .. "   21:45",
                                -- draw this entry in the font itself
                                font_func = function(size) return ClockScreen.menuFaceForPath(path, size) end,
                                radio = true,
                                checked_func = function() return settings().font_path == path end,
                                callback = function() local s = settings(); s.font_path = path; save_settings(s) end,
                            }
                        end
                    end
                    return items
                end,
            },
            toggle_item(_("Show the date"), "show_date",
                _("Show the day and date with the time. (On the 12-hour clock, AM or PM is always shown.)")),
            section_end(toggle_item(_("Show the battery"), "show_battery",
                _("Show how full the battery is, drawn to match each face. A lightning bolt means it is charging."))),
            IS_KINDLE and connect:menu{
                title = trmnl_text,
                screen = screen_item(),
                more = { whole_item(), {
                    text_func = check_text,
                    help_text = _("Gets your TRMNL screen and what's next from the server now, and says what came. While it runs, the clock does that by itself, if Wi-Fi was on when you started it."),
                    keep_menu_open = true,
                    callback = check_now,
                } },
            } or {
                text_func = list_text,
                help_text = _("The next thing in your day, in one line under the clock face, and reminders. They come from a small file."),
                sub_item_table = { {
                    text = _("About your list"),
                    keep_menu_open = true,
                    callback = function() say(list_info()) end,
                } },
            },
            {
                text = _("Weather and sun"),
                help_text = _("For the faces that show them: Horizon and Field Watch. With your location they use real sunrise and sunset times; without it, an estimate marked ~."),
                sub_item_table = {
                    {
                        text = _("Find my location automatically"),
                        help_text = _("Once a week, when the clock starts while Wi-Fi is connected, it asks ipinfo.io for the approximate location (city level) of your internet address. This sends your public IP address to ipinfo.io.\n\nWhen off, the faces show an estimate marked ~, and the saved location is forgotten."),
                        checked_func = function() return settings().auto_location end,
                        callback = function()
                            local s = settings()
                            s.auto_location = not s.auto_location
                            if not s.auto_location then s.location, s.location_tried, s.forecast = nil, nil, nil end
                            save_settings(s)
                        end,
                    },
                    {
                        text_func = function()
                            local l = settings().location
                            if type(l) == "table" and type(l.lat) == "number" and type(l.lon) == "number" then
                                return T(_("Location: %1 (look up again)"), l.city or ("%.2f, %.2f"):format(l.lat, l.lon))
                            end
                            return _("Location: not set (look up now)")
                        end,
                        help_text = _("Look up the location now (needs Wi-Fi)."),
                        enabled_func = function() return settings().auto_location end,
                        keep_menu_open = true,
                        callback = function(touchmenu_instance)
                            drop_check()
                            with_wifi(function()
                                local loc, why = Location.lookup()
                                local s = settings()
                                s.location_tried = os.time()
                                if loc then
                                    loc.at = s.location_tried
                                    s.location = loc
                                end
                                save_settings(s)
                                say(loc and T(_("Found: %1 (%2, %3)"), loc.city or "?", ("%.2f"):format(loc.lat), ("%.2f"):format(loc.lon))
                                    or T(_("Couldn't look it up: %1"), why or "?"))
                                if touchmenu_instance then touchmenu_instance:updateItems() end
                            end)
                        end,
                    },
                    {
                        text = _("Show the weather"),
                        help_text = _("When the clock starts while Wi-Fi is connected, it fetches a four-day hourly forecast from open-meteo.com, at most every three hours. This sends your approximate location (to about 10 km) and your public IP address to open-meteo.com.\n\nThe clock then shows each hour's forecast. When the forecast runs out (after three to four days without a new start), it shows sunset and sunrise again.\n\nNeeds Weather and sun › Find my location automatically.\n\nWeather data by Open-Meteo.com (CC BY 4.0)."),
                        enabled_func = function() return settings().auto_location end,
                        checked_func = function() local s = settings(); return s.auto_location and s.weather end,
                        callback = function()
                            local s = settings()
                            s.weather = not s.weather
                            if not s.weather then s.forecast = nil end
                            save_settings(s)
                        end,
                    },
                    toggle_item(_("Temperature in °F"), "fahrenheit"),
                },
            },
            quiet_item(),
            {
                text = _("More"),
                help_text = _("How the clock saves battery while it runs, and the icon in the top bar. The defaults are the measured best; you rarely need to change them."),
                sub_item_table = {
                    toggle_item(_("Turn the frontlight off while running"), "frontlight_off",
                        _("The frontlight is switched off while the clock runs and restored when you exit. The light uses a lot of battery.")),
                    {
                        -- The limit itself is in the Smart charge limit plugin.
                        text_func = function()
                            local sc = smartcharge()
                            if not sc then return _("Charge limit: install Smart charge limit") end
                            local st = type(sc.status) == "function" and sc.status()
                            if type(st) ~= "table" then return _("Charge limit: unknown") end
                            if not st.enabled then return _("Charge limit: off") end
                            return T(_("Charge limit: %1 % / %2 %"), st.stop, st.resume)
                        end,
                        keep_menu_open = true,
                        callback = function()
                            local InfoMessage = require("ui/widget/infomessage")
                            local text
                            if smartcharge() then
                                text = _("The charge limit is set in the Smart charge limit plugin: Settings › Device › Smart charge limit. It keeps working while the clock runs and deep-sleeps.")
                            else
                                text = _("To protect the battery on a charger (pause charging at 80 %, switch back on at 40 %, on USB and Qi), install the Smart charge limit plugin from github.com/athrvk/smartchargelimit.koplugin, then turn it on in Settings › Device › Smart charge limit.")
                            end
                            UIManager:show(InfoMessage:new{ text = text })
                        end,
                    },
                    section_end({
                        text = _("Icon in the top bar"),
                        help_text = _("Opens this menu with one tap. Without the icon, Desk clock is under Tools."),
                        checked_func = function() return settings().top_icon end,
                        callback = function()
                            local s = settings()
                            s.top_icon = not s.top_icon
                            save_settings(s)
                            Topbar.update(self.ui.menu)
                            say(s.top_icon and _("Next time you open the menu, Desk clock has an icon in the top bar.")
                                or _("Next time you open the menu, Desk clock is under Tools."))
                        end,
                    }),
                    toggle_item(_("Deep sleep between minutes"), "deep_sleep",
                        _("Between minute updates the Kindle deep-sleeps and wakes itself on a timer. This is what makes the clock last weeks on one charge.\n\nWhile it sleeps, touch doesn't work: press the power button first. When off, the clock stays awake: touch always works, but it uses much more battery. Only turn it off if something misbehaves.")),
                    toggle_item(_("Keep a battery log"), "battery_log",
                        _("While the clock runs, every 10 minutes add a line with the battery level and how often the clock slept and woke to /mnt/us/deskclock-battery.csv. Rows older than 30 days are removed when the clock starts.")),
                    {
                        text = _("Clear battery log"),
                        enabled_func = function() return lfs.attributes(BATTERY_LOG, "mode") == "file" end,
                        keep_menu_open = true,
                        callback = function(touchmenu_instance)
                            local ConfirmBox = require("ui/widget/confirmbox")
                            UIManager:show(ConfirmBox:new{
                                text = _("Delete the battery log?\n\n/mnt/us/deskclock-battery.csv\n\nThis can't be undone."),
                                ok_text = _("Delete"),
                                ok_callback = function()
                                    os.remove(BATTERY_LOG)
                                    if touchmenu_instance then touchmenu_instance:updateItems() end
                                end,
                            })
                        end,
                    },
                },
            },
        },
    }
end

-- KOReader exiting / restarting: these are broadcast before UIManager:quit()
-- empties the window stack, so restore everything here.
function DeskClock:onExit() connect:drop(); Ctl:quit() end
function DeskClock:onRestart() connect:drop(); Ctl:quit() end

-- Plugin management switches the plugin off (or deleted its files already). A power press that
-- is being handed over finishes: hook_power_button passes everything after it on to KOReader,
-- because no clock starts any more.
function DeskClock:stopPlugin()
    stopped = true
    Topbar.update(self.ui.menu)
    Ctl:stop()
    connect:drop()
    drop_check()
end

return DeskClock
