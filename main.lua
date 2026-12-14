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
local T = require("ffi/util").template

local logic = require("deskclock_logic")
local sleeper = require("deskclock_sleeper")
local Location = require("deskclock_location")
local Reading = require("deskclock_reading")
local Weather = require("deskclock_weather")
local ClockScreen = require("deskclock_screen")

local IS_KINDLE = Device:isKindle()
local SETTINGS_KEY = "deskclock"
local MAX_FAILS = 5
local FAIL_BACKOFF = 5 * 60   -- after MAX_FAILS refused suspends, stay awake this long
local CONTROLS_SECS = 10      -- tap-revealed controls auto-hide after this
local BATTERY_LOG = "/mnt/us/deskclock-battery.csv"
local LOG_EVERY = 10 * 60
local LOG_HEADER = "time,event,pct,charge_uah,current_ua,current_avg_ua,voltage_uv,temp,status,"
    .. "pmic_cc,pmic_curr,wakes,early,failed,slept_s,awake_s,face,timer_running"

local DEFAULTS = {
    deep_sleep = true,        -- rtcwake between updates (Kindle only)
    wifi_off = true,          -- turn Wi-Fi off while the clock runs
    frontlight_off = false,   -- turn the frontlight off while the clock runs
    thin_night = false,       -- 01:00-06:00: update every 10 min
    pause_apps = false,       -- SIGSTOP background apps (measured: no gain, off)
    pause_list = { "KPPMainApp", "cvm", "phd" },
    touch_window = 60,        -- seconds touch stays live after a wake/tap
    refresh_mode = "ui",      -- minute refresh: "ui" (clean) or "fast" (A2/DU)
    face = "classic",         -- clock face id (see deskclock_screen FACES)
    show_date = false,        -- small date line under the time
    battery_log = false,      -- append a battery line to BATTERY_LOG every 10 min (kept 30 days)
    -- charge_limit / charge_stop / charge_resume: the 1.3.0 charge limit. No
    -- longer used here (no default written), but kept in saved settings: the
    -- Smart charge limit plugin takes them over on its first start.
    auto_location = false,    -- weekly IP-based location lookup for real sun times
    weather = false,          -- fetch a forecast at clock start (needs auto_location)
    fahrenheit = false,       -- show the temperature in F instead of C
    idle_clock = false,       -- show the clock instead of KOReader's idle sleep
    -- location = { lat, lon, city, at } once found; location_tried = last attempt
    -- forecast = { from, temp, code, at, lat, lon } once fetched
}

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
    return s
end

local function save_settings(s)
    G_reader_settings:saveSetting(SETTINGS_KEY, s)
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
    return math.max(60, t - 15)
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
    fails = 0,
    paused_apps = false,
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

function Ctl:faceId() return self.s and self.s.face or DEFAULTS.face end
function Ctl:showDate() return self.s and self.s.show_date or false end
function Ctl:fontOverride() return self.s and self.s.font_path or nil end
-- Saved location for the sun faces, or nil (they then show an estimate).
function Ctl:location()
    local l = self.s and self.s.auto_location and self.s.location
    if type(l) == "table" and type(l.lat) == "number" and type(l.lon) == "number" then return l end
    return nil
end
-- KOReader's own 12/24-hour setting (Settings > Time and date > 12-hour clock).
function Ctl:twelveHour() return G_reader_settings:isTrue("twelve_hour_clock") end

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
        pcall(function() self:stop() end)
    end
end

-- ------------------------------------------------------------------ start / stop

function Ctl:start()
    if self.active then return end
    local s = settings()
    local now = self:now()

    -- Optional location lookup (weekly; at most one try a day), while Wi-Fi
    -- is still on: the clock turns it off below and never turns it on for this.
    if s.auto_location and Location.stale(s.location, now)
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
    if s.auto_location and s.weather and type(s.location) == "table"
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
        -- nil if lipc didn't answer (twice): then exit leaves it alone.
        saved.pss = sleeper.prevent_screensaver() or sleeper.prevent_screensaver()
        if s.wifi_off then saved.wifi = sleeper.wifi_enabled() end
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
        if saved.wifi == 1 then sleeper.set_wifi(false) end
        if s.pause_apps then
            sleeper.pause_apps(s.pause_list)
            self.paused_apps = true
        end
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
    self.last_draw = now      -- show() already does the full refresh
    self.touch_until = now + s.touch_window
    self.stats = new_stats(now)
    self:trimBatteryLog(now)
    self:logBattery("start", now)
    self.next_log = math.floor(now / LOG_EVERY) * LOG_EVERY + LOG_EVERY
    logger.info("deskclock: started, touch irqs", IS_KINDLE and sleeper.touch_irqs() or "-")
    UIManager:nextTick(self.tick_fn)
end

function Ctl:stop()
    if not self.active then return end
    self.active = false
    self.idle_started = false
    Idle.last = os.time()   -- leaving the clock counts as activity
    -- Each undo step runs on its own (pcall): one failing step must never
    -- leave the others (Wi-Fi, screensaver, alarm, paused apps) undone.
    local function try(what, fn)
        local ok, err = pcall(fn)
        if not ok then logger.err("deskclock: restore step failed:", what, err) end
    end
    try("unschedule", function()
        UIManager:unschedule(self.tick_fn)
        UIManager:unschedule(self.sleep_fn)
        UIManager:unschedule(self.retry_fn)
    end)
    local saved = self.saved or {}
    if IS_KINDLE then
        try("alarm", function()                       -- no RTC self-wake after exit
            sleeper.clear_alarm()
            if sleeper.alarm_armed() then
                sleeper.clear_alarm()
                logger.warn("deskclock: wake alarm needed a second clear; armed now:", sleeper.alarm_armed())
            end
        end)
        try("apps", sleeper.resume_paused)
        self.paused_apps = false
        try("wifi", function() if saved.wifi == 1 then sleeper.set_wifi(true) end end)
        try("screensaver", function()
            local want = saved.pss
            if want == nil then return end           -- unknown at start: leave as is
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
    if not self.last_draw or logic.hour_changed(self.last_draw, now) then mode = "full" end
    self.screen:refresh(mode)
    UIManager:forceRePaint()
    UIManager:waitForVSync()
    self.last_draw = now
end

-- Invert the whole screen a few times: the timer alert (no speaker).
function Ctl:flash()
    for _ = 1, 3 do
        for _, inv in ipairs({ true, false }) do
            self.screen.inverted = inv
            self.screen:refresh("full")
            UIManager:forceRePaint()
            UIManager:waitForVSync()
        end
    end
end

-- Next time we must be awake for, and whether deep sleep is allowed now.
function Ctl:plan(now)
    -- No night thinning while a timer runs or "Done" shows.
    local busy = (logic.timer_running(self.timer) and not logic.focus_paused(self.timer))
        or self.timer.done_until
    local target = logic.wake_target(now, self.timer, { thin = {
        enabled = self.s.thin_night and not busy, from_h = 1, to_h = 6, step_min = 10 } })
    local awake_until = math.max(self.touch_until, self.controls_until)
    -- Also wake to hide the controls, end the touch window, or drop "Done".
    target = logic.earliest(target, now, self.controls_until, self.touch_until,
        self.timer.done_until, logic.timer_next_change(self.timer, now))
    local may_sleep = IS_KINDLE and self.s.deep_sleep
        and now >= awake_until and now >= self.no_sleep_until
        and target - now >= logic.MIN_SLEEP
    return target, may_sleep
end

function Ctl:tick()
    if not self.active or self.host_suspended then return end
    UIManager:unschedule(self.tick_fn)
    UIManager:unschedule(self.sleep_fn)
    UIManager:unschedule(self.retry_fn)

    local now = self:now()
    local ev = logic.timer_check(self.timer, now)
    if ev == "ended" or ev == "phase" then   -- timer done / focus phase change or cycle done
        self:saveTimer()
        self.controls_until = 0
        self:flash()
        self.last_draw = now   -- the flash ended on a full refresh
    elseif ev then             -- "late" / "expired" / "phase_late": whole screen changes
        self:saveTimer()
        self.last_draw = nil
    end
    self:draw(now)
    self:chargeCheck()
    if now >= self.next_log then
        self:logBattery("row", now)
        self.next_log = math.floor(now / LOG_EVERY) * LOG_EVERY + LOG_EVERY
    end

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
        -- The idle clock stands in for sleep: waking it (power button, cover)
        -- goes straight back to where the user was, like waking from sleep.
        if self.idle_started and not self:timerBusy() then
            logger.info("deskclock: idle clock woken by hand, closing it")
            UIManager:nextTick(function() self:guard(function() self:stop() end) end)
            return
        end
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
    if show_controls then self.controls_until = now + CONTROLS_SECS end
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
    save_settings(self.s)
    -- "ui" refresh (no flash) while browsing; the hourly full refresh cleans up.
    self:touched(true)
end

-- A control-strip button (see deskclock_screen paintControls).
function Ctl:action(id, arg)
    if not self.active then return end
    local now = self:now()
    if id == "exit" then return self:stop() end
    if id == "face" then return self:stepFace(arg) end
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
    -- No stray self-wake from an alarm a refused rtcwake left behind.
    if IS_KINDLE then sleeper.clear_alarm() end
    -- Don't leave Amazon's apps frozen through powerd's suspend handshake.
    if IS_KINDLE and self.paused_apps then sleeper.resume_paused() end
    -- (The Smart charge limit plugin switches charging on for this sleep itself.)
end

function Ctl:onHostResume()
    if not self.active then return end
    self.host_suspended = false
    -- The idle clock stood in for sleep. After a real sleep (power button or
    -- cover), waking goes back to where the user was: close the clock. Next
    -- tick, so the Resume event finishes going round the windows first.
    if self.idle_started and not self:timerBusy() then
        logger.info("deskclock: woke from a real sleep, closing the idle clock")
        UIManager:nextTick(function() self:guard(function() self:stop() end) end)
        return
    end
    if IS_KINDLE and self.paused_apps then sleeper.pause_apps(self.s.pause_list) end
    -- KOReader already queues a full refresh on resume: don't add a second one.
    self.last_draw = self:now()
    self.touch_until = self:now() + self.s.touch_window
    UIManager:nextTick(self.tick_fn)
end

-- Stable function references (unschedule() matches by reference), each
-- wrapped so a Lua error stops the clock cleanly.
Ctl.tick_fn = function() Ctl:guard(function() Ctl:tick() end) end
Ctl.sleep_fn = function() Ctl:guard(function() Ctl:sleepStep() end) end
Ctl.retry_fn = function() Ctl:guard(function() Ctl:retry() end) end

-- ===================================================================== plugin

local DeskClock = WidgetContainer:extend{
    name = "deskclock",
    is_doc_only = false,
}

-- Idle clock: every tap, swipe or key press resets the countdown.
function DeskClock:onInputEvent()
    Idle.last = os.time()
end

-- KOReader is going to sleep: no idle clock over the screensaver.
-- (onResume schedules the check again.)
function DeskClock:onSuspend()
    if self.idle_task then UIManager:unschedule(self.idle_task) end
end

function DeskClock:onResume()
    Idle.last = os.time()   -- back from KOReader's own sleep: start counting afresh
    self:scheduleIdle()
end

-- From the Smart charge limit plugin: note pauses/resumes in the battery log.
function DeskClock:onChargeLimitChanged(st)
    if Ctl.active and type(st) == "table" then
        pcall(function() Ctl:logBattery(st.paused and "charge_paused" or "charge_resumed", Ctl:now()) end)
    end
end

function DeskClock:onCloseWidget()
    if self.idle_task then UIManager:unschedule(self.idle_task) end
end

function DeskClock:scheduleIdle(delay)
    if not self.idle_task then return end
    UIManager:unschedule(self.idle_task)
    if not settings().idle_clock then return end
    -- Check at least every 30 s, so a changed sleep timeout is picked up.
    UIManager:scheduleIn(math.min(30, math.max(5, delay or idle_after())), self.idle_task)
end

function DeskClock:idleCheck()
    if not settings().idle_clock then return end
    local after = idle_after()
    if Ctl.active then return self:scheduleIdle(after) end   -- rescheduled again on stop (input)
    if Device.screen_saver_mode then return end              -- asleep: onResume reschedules
    local idle = os.time() - Idle.last
    if idle < after then return self:scheduleIdle(after - idle) end
    -- Something asked KOReader to stay awake (Keep-alive, USB tablet, ...): respect it.
    if PluginShare.keepalive or PluginShare.pause_auto_suspend or busy_window() then
        return self:scheduleIdle(after)
    end
    logger.info("deskclock: idle for", idle, "s, starting the clock instead of sleeping")
    Ctl:guard(function() Ctl:start() end)
    Ctl.idle_started = Ctl.active or false
    self:scheduleIdle(after)
end

function DeskClock:init()
    -- An earlier run that crashed may have left Wi-Fi off / apps paused.
    if IS_KINDLE and not Ctl.active then
        local ok, left = pcall(sleeper.restore_leftovers)
        if ok and left and left.fl and left.fl > 0 then
            pcall(function()
                local p = Device:getPowerDevice()
                p:setIntensity(left.fl)
                p:turnOnFrontlight()
            end)
        end
    end
    self.ui.menu:registerToMainMenu(self)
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

function DeskClock:addToMainMenu(menu_items)
    menu_items.deskclock = {
        text = _("Desk clock"),
        sorting_hint = "tools",
        sub_item_table = {
            {
                text = _("Start desk clock"),
                callback = function(touchmenu_instance)
                    if touchmenu_instance then touchmenu_instance:closeMenu() end
                    UIManager:nextTick(function() Ctl:guard(function() Ctl:start() end) end)
                end,
                separator = true,
            },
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
                                local s = settings(); s.face = f.id; save_settings(s)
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
            {
                text = _("Show the clock instead of sleeping"),
                help_text = _("When KOReader would go to sleep because you stopped using it, the desk clock appears instead, like a lock screen that always shows the right time.\n\nPress the power button to go straight back to where you were. In the clock's first minute you can also tap it, e.g. to start a timer; it then stays open until you exit.\n\nThe power button and the cover still put the Kindle to sleep as usual. Skipped while Keep-alive is on."),
                checked_func = function() return settings().idle_clock end,
                callback = function()
                    local s = settings()
                    s.idle_clock = not s.idle_clock
                    save_settings(s)
                    Idle.last = os.time()
                    self:scheduleIdle()
                end,
                separator = true,
            },
            {
                text_func = function()
                    local s = settings()
                    local l = s.location
                    if s.auto_location and type(l) == "table" and l.city then
                        return T(_("Sunrise and sunset: %1"), l.city)
                    end
                    return s.auto_location and _("Sunrise and sunset: location not found yet")
                        or _("Sunrise and sunset: estimated")
                end,
                help_text = _("The Horizon and Field Watch faces show the sun. With your location it uses real sunrise and sunset times; without it, an estimate marked ~."),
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
                            local InfoMessage = require("ui/widget/infomessage")
                            if not Location.online() then
                                UIManager:show(InfoMessage:new{ text = _("Connect to Wi-Fi first.") })
                                return
                            end
                            local loc, why = Location.lookup()
                            local s = settings()
                            local msg
                            if loc then
                                loc.at = os.time()
                                s.location, s.location_tried = loc, loc.at
                                save_settings(s)
                                msg = T(_("Found: %1 (%2, %3)"), loc.city or "?", ("%.2f"):format(loc.lat), ("%.2f"):format(loc.lon))
                            else
                                s.location_tried = os.time()
                                save_settings(s)
                                msg = T(_("Couldn't look it up: %1"), why or "?")
                            end
                            UIManager:show(InfoMessage:new{ text = msg })
                            if touchmenu_instance then touchmenu_instance:updateItems() end
                        end,
                    },
                },
            },
            {
                text = _("Weather"),
                help_text = _("The Field Watch face can show the temperature and the sky, like a watch. Without it, it shows the next sunset or sunrise instead."),
                sub_item_table = {
                    {
                        text = _("Show the weather"),
                        help_text = _("When the clock starts while Wi-Fi is connected, it fetches a four-day hourly forecast from open-meteo.com, at most every three hours. This sends your approximate location (to about 10 km) and your public IP address to open-meteo.com.\n\nThe clock then shows each hour's forecast with Wi-Fi off. When the forecast runs out (after three to four days without a new start), it shows sunset and sunrise again.\n\nNeeds Sunrise and sunset › Find my location automatically.\n\nWeather data by Open-Meteo.com (CC BY 4.0)."),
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
            {
                text = _("Battery and power"),
                help_text = _("How the clock saves battery while it runs. The defaults are the measured best; you rarely need to change them."),
                sub_item_table = {
                    toggle_item(_("Deep sleep between minutes"), "deep_sleep",
                        _("Between minute updates the Kindle deep-sleeps and wakes itself on a timer. This is what makes the clock last weeks on one charge.\n\nWhile it sleeps, touch doesn't work: press the power button first. When off, the clock stays awake: touch always works, but it uses much more battery.")),
                    toggle_item(_("Turn Wi-Fi off while running"), "wifi_off",
                        _("Wi-Fi is switched off while the clock runs and back on when you exit. Saves battery; leave it on unless something needs Wi-Fi meanwhile.")),
                    toggle_item(_("Turn the frontlight off while running"), "frontlight_off",
                        _("The frontlight is switched off while the clock runs and restored when you exit. The light uses a lot of battery.")),
                    toggle_item(_("Update every 10 minutes at night"), "thin_night",
                        _("Between 1 and 6 am, redraw only every 10 minutes instead of every minute, to save a little battery while you sleep.")),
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
                    toggle_item(_("Pause background apps (experimental)"), "pause_apps",
                        _("Pauses Amazon's background apps while the clock runs and resumes them on exit. Measured on a Paperwhite 5: no battery gain, so leave it off.")),
                },
            },
            {
                text_func = function()
                    return settings().battery_log and _("Battery log: on") or _("Battery log: off")
                end,
                help_text = _("A record of the battery level while the clock runs, for checking how long a charge lasts."),
                sub_item_table = {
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
function DeskClock:onExit() Ctl:stop() end
function DeskClock:onRestart() Ctl:stop() end

return DeskClock
