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
    charge_limit = false,     -- pause charging at charge_stop %, resume at charge_resume % (Kindle)
    charge_stop = 80,
    charge_resume = 40,
    auto_location = false,    -- weekly IP-based location lookup for real sun times
    idle_clock = false,       -- show the clock instead of KOReader's idle sleep
    -- location = { lat, lon, city, at } once found; location_tried = last attempt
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

    self.chg_paused, self.chg_relatch, self.chg_plan, self.chg_qi_check = false, false, nil, false
    self.fail_logs = 0
    self.chg_ok = IS_KINDLE and s.charge_limit and sleeper.charge_switch_supported() or false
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
        try("charging", function()
            local plan = self.chg_plan or saved
            if plan.chg == 1 or plan.wpc == 1 then sleeper.resume_charging(plan) end
            self.chg_paused, self.chg_plan = false, nil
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
    self:chargeStep(now)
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
-- While the clock runs: pause charging at charge_stop % when on a charger (USB
-- or Qi), and switch it back on only at charge_resume %. USB: the battery's
-- charge switch. Qi: the receiver's off switch as well (see sleeper), so the
-- puck idles with its light off and restarts by itself on resume. Exit,
-- KOReader's own suspend, crash recovery and a reboot switch both back on.

function Ctl:setChargePaused(paused, why)
    local saved = self.saved
    if paused then
        local was_qi = sleeper.on_qi()
        -- before(): record what we're about to switch off, before switching.
        self.chg_plan = sleeper.pause_charging(self.chg_plan, function(plan)
            if saved then
                saved.chg, saved.wpc, saved.tlnz = plan.chg, plan.wpc, plan.tlnz
                sleeper.save_state(saved)
            end
        end)
        -- Next tick: the puck must really have gone off (finding: the switch
        -- file only reflects a software flag, not the pin).
        self.chg_qi_check = was_qi
    else
        sleeper.resume_charging(self.chg_plan or saved)
        self.chg_plan, self.chg_qi_check = nil, false
        if saved then
            saved.chg, saved.wpc, saved.tlnz = nil, nil, nil
            sleeper.save_state(saved)
        end
    end
    self.chg_paused = paused
    logger.info("deskclock: charging", paused and "paused" or "resumed", why or "")
    self:logBattery(paused and "charge_paused" or "charge_resumed", self:now())
end

function Ctl:chargeStep(now)
    if not self.chg_ok then return end
    local pct = sleeper.battery_percent()
    if not pct then return end
    if self.chg_qi_check and self.chg_paused then
        self.chg_qi_check = false
        if sleeper.on_qi() then
            logger.warn("deskclock: Qi charger still on after switching the receiver off; charge limit off")
            self:setChargePaused(false, "qi switch had no effect")
            self.chg_ok = false
            return
        end
    end
    local stop_at = self.s.charge_stop
    local resume_at = math.min(self.s.charge_resume, stop_at - 5)
    -- chg_relatch: a pause interrupted by KOReader's own suspend continues.
    local want = self.chg_paused or self.chg_relatch or false
    self.chg_relatch = false
    if pct <= resume_at then
        want = false
    elseif pct >= stop_at and sleeper.charger_online() then
        -- On Qi only with the receiver switch: the battery switch alone
        -- leaves the puck powering an idle receiver (link drops, chip heats).
        want = not sleeper.on_qi() or sleeper.wireless_switch_supported()
    end
    if want ~= self.chg_paused then
        self:setChargePaused(want, ("at %d%%"):format(pct))
    elseif want and sleeper.charging_allowed() == true then
        -- Something else switched it back on (battstressd, or a charger
        -- change while paused, e.g. lifted off the puck onto USB).
        self:setChargePaused(true, "re-pause: charging was on again")
    end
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
    -- Nor charging paused while the clock isn't ticking: re-checked on resume.
    if self.chg_paused then
        self:setChargePaused(false, "host suspend")
        self.chg_relatch = true
    end
end

function Ctl:onHostResume()
    if not self.active then return end
    self.host_suspended = false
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

function DeskClock:onResume()
    Idle.last = os.time()   -- back from KOReader's own sleep: start counting afresh
    self:scheduleIdle()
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
            {
                text = _("Show the clock instead of sleeping"),
                help_text = _("When KOReader would go to sleep because it wasn't used, it starts the desk clock instead, so you always see the right time. Press the power button or tap, then Exit, to get back to where you were. Pressing the power button or closing the cover still puts the Kindle to sleep as usual. Also works on a charger. Skipped while Keep-alive is on."),
                checked_func = function() return settings().idle_clock end,
                callback = function()
                    local s = settings()
                    s.idle_clock = not s.idle_clock
                    save_settings(s)
                    Idle.last = os.time()
                    self:scheduleIdle()
                end,
            },
            toggle_item(_("Show the date"), "show_date"),
            toggle_item(_("Battery log"), "battery_log",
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
            {
                text_func = function()
                    local s = settings()
                    return T(_("Charge limit: pause at %1 %, resume at %2 %"), s.charge_stop, s.charge_resume)
                end,
                help_text = _("Kindle only, while the clock runs. On a charger (USB or Qi), charging pauses at the first level and switches back on at the second, so the battery doesn't sit full all day. On Qi the Kindle's wireless receiver is switched off, so the charger idles with its light off, and starts again by itself when charging resumes. Exiting the clock, KOReader's own sleep, a restart and a reboot always switch charging back on."),
                checked_func = function() return settings().charge_limit end,
                callback = function()
                    local s = settings()
                    s.charge_limit = not s.charge_limit
                    save_settings(s)
                end,
            },
            {
                text = _("Find my location automatically"),
                help_text = _("For real sunrise and sunset times on the Daylight and Horizon faces. Once a week, when the clock starts while Wi-Fi is connected, it asks ipinfo.io for the approximate location (city level) of your internet address. This sends your public IP address to ipinfo.io. When off, those faces show an estimate marked ~, and the saved location is forgotten."),
                checked_func = function() return settings().auto_location end,
                callback = function()
                    local s = settings()
                    s.auto_location = not s.auto_location
                    if not s.auto_location then s.location, s.location_tried = nil, nil end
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
            {
                text = _("About face fonts"),
                keep_menu_open = true,
                callback = function()
                    UIManager:show(require("ui/widget/infomessage"):new{
                        text = _("Each face has its own open-licence font. Put the .ttf files in deskclock.koplugin/fonts/. Until then the faces use KOReader's built-in fonts. \"Font\" above overrides the face's font."),
                    })
                end,
                separator = true,
            },
            toggle_item(_("Deep sleep between updates"), "deep_sleep",
                _("Sleep between minute updates and wake on a timer. Uses far less battery. Press the power button to use touch.")),
            toggle_item(_("Turn Wi-Fi off while running"), "wifi_off"),
            toggle_item(_("Turn frontlight off while running"), "frontlight_off"),
            toggle_item(_("Update every 10 min at night (1-6 am)"), "thin_night"),
            toggle_item(_("Pause background apps (experimental)"), "pause_apps",
                _("Pauses Amazon's background apps while the clock runs and resumes them on exit. Measured on a Paperwhite 5: no battery gain, so leave it off.")),
        },
    }
end

-- KOReader exiting / restarting: these are broadcast before UIManager:quit()
-- empties the window stack, so restore everything here.
function DeskClock:onExit() Ctl:stop() end
function DeskClock:onRestart() Ctl:stop() end

return DeskClock
