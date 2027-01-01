--[[
Desk clock: every shell / sysfs / lipc call lives here, so it can be reviewed in
one place. No KOReader requires except the logger (optional).

Device facts (Kindle PW5 SE, fw 5.19.2, tested 2026-12-09):
  - only RTC is /dev/rtc0 (bd70528), wakeup-enabled
  - `rtcwake -d /dev/rtc0 -m mem -s N` suspends and self-wakes; ~0.3 s kernel time
  - a suspend can be refused (EBUSY) while a wakeup source is active (e.g. WLAN)
  - powerd ignores the power-button press that wakes a direct suspend

Device facts (Kindle KT3 / 8th gen, fw 5.13.3, tested 2027-01-01):
  - rtc0 is bd7181x-rtc, and its wakeup source is disabled at boot
  - rtcwake then exits at once with "not enabled for wakeup events" and
    never suspends; ensure_rtc_wakeup() enables it before each sleep
]]

local ok_logger, logger = pcall(require, "logger")
if not ok_logger then logger = { info = print, warn = print, dbg = function() end } end

local M = {}

M.RTC_DEV = "/dev/rtc0"
M.WAKEALARM = "/sys/class/rtc/rtc0/wakealarm"
M.RTC_WAKEUP = "/sys/class/rtc/rtc0/device/power/wakeup"
M.PAUSED_FILE = "/tmp/deskclock.paused"
M.MAX_SLEEP = 3600   -- never ask for more than an hour in one go

local function read_file(path)
    local f = io.open(path, "r")
    if not f then return nil end
    local s = f:read("*a")
    f:close()
    return s
end

local function write_file(path, s)
    local f = io.open(path, "w")
    if not f then return false end
    -- sysfs rejects a value at flush/close, so check both.
    local ok_w = f:write(s)
    local ok_c = f:close()
    return (ok_w and ok_c) and true or false
end

-- Run a command and return its trimmed stdout.
local function capture(cmd)
    local p = io.popen(cmd .. " 2>/dev/null")
    if not p then return nil end
    local out = p:read("*a")
    p:close()
    return (out:gsub("%s+$", ""))
end

-- The battery gauge path differs by device: bd71827_bat on the PW5,
-- max77696-battery on the KT3. Return the first power_supply folder under
-- base that has a capacity file.
local KNOWN_BATT = { "bd71827_bat", "max77696-battery", "max77696_battery", "battery" }
function M.battery_gauge(base)
    base = base or "/sys/class/power_supply"
    local function has_capacity(name)
        local f = io.open(base .. "/" .. name .. "/capacity", "r")
        if f then f:close(); return true end
        return false
    end
    for _, name in ipairs(KNOWN_BATT) do
        if has_capacity(name) then return base .. "/" .. name end
    end
    for name in (capture("ls " .. base) or ""):gmatch("%S+") do
        if has_capacity(name) then return base .. "/" .. name end
    end
    return base .. "/bd71827_bat"
end
M.BATT = M.battery_gauge()

-- ---------------------------------------------------------------- sleep

-- Some Kindles ship with the rtc0 wakeup source disabled (the KT3's
-- bd7181x-rtc does). rtcwake then exits at once with "not enabled for wakeup
-- events" and never suspends. Enable it before rtcwake runs; the kernel resets
-- the file at boot, so check on every sleep. Returns nil if the kernel has no
-- such file (nothing to do), true when enabled, false when the write failed.
function M.ensure_rtc_wakeup()
    local s = read_file(M.RTC_WAKEUP)
    if s == nil then return nil end
    if s:match("enabled") then return true end
    return write_file(M.RTC_WAKEUP, "enabled")
end

--[[
Deep-sleep for `seconds`, woken by the RTC alarm. Blocks until the device is
awake again (or the suspend was refused). The caller classifies the result
from wall time (logic.classify_wake); the exit status is only logged.
]]
function M.rtc_sleep(seconds)
    local s = math.floor(tonumber(seconds) or 0)
    if s < 1 then s = 1 end
    if s > M.MAX_SLEEP then s = M.MAX_SLEEP end
    logger.dbg("deskclock: rtc wakeup source", M.ensure_rtc_wakeup())
    local rc = os.execute(("rtcwake -d %s -m mem -s %d >/dev/null 2>%s"):format(M.RTC_DEV, s, M.RTCWAKE_ERR))
    logger.dbg("deskclock: rtcwake", s, "rc", rc)
    return rc
end

M.RTCWAKE_ERR = "/tmp/deskclock-rtcwake.err"

-- Why the last suspend was refused: rtcwake's own error plus the kernel's
-- recent suspend messages (e.g. "PM: Device x failed to suspend"). Read-only;
-- only called after a refused suspend.
function M.suspend_failure_info()
    local err = (read_file(M.RTCWAKE_ERR) or ""):gsub("%s+$", "")
    local lines = {}
    local p = io.popen("dmesg 2>/dev/null | tail -n 80")
    if p then
        for l in p:lines() do
            local low = l:lower()
            if low:find("fail") or low:find("abort") or low:find("busy")
                or low:find("error") or low:find("pm: ")
                or low:find("active wakeup source") then   -- who kept it awake
                table.insert(lines, (l:gsub("^%[%s*[%d%.]+%]%s*", "")))
            end
        end
        p:close()
    end
    while #lines > 6 do table.remove(lines, 1) end
    -- Wakeup sources active right now (active_since > 0): the likely holder.
    local active = {}
    local ws = read_file("/sys/kernel/debug/wakeup_sources") or ""
    for l in ws:gmatch("[^\n]+") do
        local name, rest = l:match("^(.-)%s%s+(%d.*)$")
        if name and rest then
            local f = {}
            for n in rest:gmatch("%-?%d+") do f[#f + 1] = tonumber(n) end
            -- columns: active events wakeups expires active_since total max last prevent
            if f[5] and f[5] > 0 then active[#active + 1] = name .. "(" .. f[5] .. "ms)" end
        end
    end
    return err, table.concat(lines, " | "), table.concat(active, ", ")
end

-- Disarm any pending RTC alarm (after an early wake, and on exit).
function M.clear_alarm()
    return write_file(M.WAKEALARM, "0")
end

-- true if an RTC wake alarm is still set (wakealarm holds a time).
function M.alarm_armed()
    local s = read_file(M.WAKEALARM)
    return s ~= nil and s:match("%d") ~= nil
end

-- ---------------------------------------------------------------- watchdog
-- A small shell in /tmp that waits for KOReader's process to end. If KOReader
-- dies without the clock's own exit (crash, kill, out of memory) it undoes
-- what the state file lists, so the stock UI isn't left with the screensaver
-- blocked, the light blinking or apps frozen. stop() kills it. (Charging is the
-- Smart charge limit plugin's job, with its own watchdog.)
M.WATCHDOG = "/tmp/deskclock-watchdog.sh"
M.WATCHDOG_PID = "/tmp/deskclock-watchdog.pid"
local WATCHDOG_SH = [[
#!/bin/sh
# deskclock.koplugin crash watchdog (started and stopped by the plugin).
KO=$1; STATE=$2; PAUSED=$3
echo $$ > /tmp/deskclock-watchdog.pid
while kill -0 "$KO" 2>/dev/null; do sleep 10; done
rm -f /tmp/deskclock-watchdog.pid
[ -f "$STATE" ] || exit 0
v() { sed -n "s/^$1=//p" "$STATE" | head -n 1; }
{ echo 0 > /sys/class/rtc/rtc0/wakealarm; } 2>/dev/null
P=$(v pss); [ -n "$P" ] && lipc-set-prop com.lab126.powerd preventScreenSaver "$P" >/dev/null 2>&1
L=$(v blink); [ -n "$L" ] && lipc-set-prop com.lab126.powerd flIntensity "$L" >/dev/null 2>&1
[ -f "$PAUSED" ] && kill -CONT $(cat "$PAUSED") 2>/dev/null
rm -f "$PAUSED" "$STATE"
]]

function M.start_watchdog(ko_pid)
    if not ko_pid then return false end
    M.stop_watchdog()
    if not write_file(M.WATCHDOG, WATCHDOG_SH) then return false end
    -- setsid (if present) so a process-group kill of KOReader spares it.
    os.execute(("S=$(command -v setsid); $S sh %s %d '%s' '%s' </dev/null >/dev/null 2>&1 &"):format(
        M.WATCHDOG, ko_pid, M.STATE_FILE, M.PAUSED_FILE))
    return true
end

function M.stop_watchdog()
    local pid = tonumber((read_file(M.WATCHDOG_PID) or ""):match("%d+"))
    if pid then os.execute("kill " .. pid .. " >/dev/null 2>&1") end
    os.remove(M.WATCHDOG_PID)
end

-- ---------------------------------------------------------------- lipc

local function lipc_get(publisher, prop)
    return capture(("lipc-get-prop %s %s"):format(publisher, prop))
end

local function lipc_set_int(publisher, prop, value)
    os.execute(("lipc-set-prop %s %s %d >/dev/null 2>&1"):format(publisher, prop, value))
end

-- There are two switches: wifid's own, and cmd's wirelessEnable (flight mode).
-- The clock turns neither: it only reads them.

-- 1 on, 0 off (either switch), nil if wifid doesn't answer.
function M.wifi_enabled()
    local wifid = tonumber(lipc_get("com.lab126.wifid", "enable"))
    if wifid == 1 and tonumber(lipc_get("com.lab126.cmd", "wirelessEnable")) == 0 then return 0 end
    return wifid
end

-- Versions up to 1.8.0 switched Wi-Fi off while the clock ran, and builds after
-- it used flight mode too. This undoes both, for one of those that never did
-- (see restore_leftovers). Same calls and order as KOReader's kindleEnableWifi().
function M.wifi_back_on()
    lipc_set_int("com.lab126.cmd", "wirelessEnable", 1)
    lipc_set_int("com.lab126.wifid", "enable", 1)
end

function M.prevent_screensaver()
    return tonumber(lipc_get("com.lab126.powerd", "preventScreenSaver"))
end

function M.set_prevent_screensaver(v)
    lipc_set_int("com.lab126.powerd", "preventScreenSaver", v and v ~= 0 and 1 or 0)
end

-- Ask powerd to leave its screensaver state for "active" (it answers with
-- outOfScreenSaver). Used when the clock takes the screensaver's place.
function M.powerd_wake()
    lipc_set_int("com.lab126.powerd", "wakeUp", 1)
end

-- powerd's state string: "active" when it is safe for us to suspend; anything
-- else (screenSaver, readyToSuspend, suspended...) means powerd is busy.
function M.powerd_state()
    return capture("lipc-get-prop -s com.lab126.powerd state")
end

-- ---------------------------------------------------------------- crash-safe restore

-- Kept in KOReader's settings folder (not /tmp), so it survives a reboot or
-- a kernel panic while the clock runs: the next KOReader start undoes it.
local ok_ds, DataStorage = pcall(require, "datastorage")
M.STATE_FILE = (ok_ds and DataStorage and DataStorage:getSettingsDir() or "/tmp") .. "/deskclock.state"

-- Persist what must be restored (pss; blink = the light's level while an
-- alert blinks it, in powerd's own steps, level = KOReader's own setting) so a KOReader crash can be undone
-- at the next plugin init. Values are small integers.
function M.save_state(t)
    local lines = {}
    for _, k in ipairs({ "pss", "fl", "blink", "level" }) do
        if tonumber(t[k]) then table.insert(lines, k .. "=" .. math.floor(t[k])) end
    end
    write_file(M.STATE_FILE, table.concat(lines, "\n") .. "\n")
end

function M.load_state()
    local s = read_file(M.STATE_FILE)
    if not s then return nil end
    local t = {}
    for k, v in s:gmatch("(%a+)=(%d+)") do t[k] = tonumber(v) end
    return t
end

function M.clear_state()
    os.remove(M.STATE_FILE)
end

-- ---------------------------------------------------------------- legacy charging restore
-- The charge limit now lives in the Smart charge limit plugin. Desk clock
-- 1.3.0 and older paused charging themselves and noted it in the state file
-- (chg / wpc / tlnz). If such a run ended in a crash or a reboot, switch
-- charging back on once, here: only ever "1", never over one of Amazon's
-- thermal cut-offs (same rules as 1.3.0). This version never writes these.
local function legacy_resume_charging(t)
    local function num(path) return tonumber((read_file(path) or ""):match("%-?%d+")) end
    if t.chg == 1 then
        local cut = false
        for i = 0, 127 do   -- it's cooling_device49 on a PW5 SE
            local d = "/sys/class/thermal/cooling_device" .. i
            local ty = read_file(d .. "/type")
            if ty and ty:match("^%s*(.-)%s*$") == "bd71827_cooling_dev" then
                cut = num(d .. "/cur_state") == 0
                break
            end
        end
        if cut then logger.warn("deskclock: battery charging is cut by Amazon's thermal control; left off")
        else write_file(M.BATT .. "/charging", "1") end
    end
    local wpc = "/sys/class/power_supply/Wireless/input_current_limit"
    local f = t.wpc == 1 and io.open(wpc, "r+")
    if f then
        f:close()
        if num(M.BATT .. "/thermal_input_power_limit") == 0 and t.tlnz == 1 then
            logger.warn("deskclock: Qi receiver is cut by Amazon's thermal control; left off")
        else
            write_file(wpc, "1")
        end
    end
end

-- Restore a state saved by an earlier run that never reached stop().
-- After a crash (KOReader restarted without our stop()): undo what the state
-- file says we changed. Every step on its own, so one failure can't skip the
-- rest. Returns the state table (nil if there was none).
function M.restore_leftovers()
    local t = M.load_state()
    if t then
        logger.warn("deskclock: restoring state left by an earlier run")
        if t.wifi == 1 then pcall(M.wifi_back_on) end   -- an earlier version's
        if t.pss then pcall(M.set_prevent_screensaver, t.pss) end
        if t.blink then pcall(lipc_set_int, "com.lab126.powerd", "flIntensity", t.blink) end
        if t.chg == 1 or t.wpc == 1 then pcall(legacy_resume_charging, t) end
        pcall(M.clear_alarm)
        pcall(M.clear_state)
    end
    pcall(M.resume_paused)
    return t
end

-- Touch controller interrupt count (from /proc/interrupts only; never the
-- chip's own sysfs, where some reads send commands to it). Logged at start,
-- after each wake and at stop, so a dead touch screen can be told apart from
-- "no taps". nil if the line isn't found.
function M.touch_irqs()
    local s = read_file("/proc/interrupts") or ""
    for line in s:gmatch("[^\n]+") do
        local l = line:lower()
        if l:find("2%-0024") or l:find("pt_mt") or l:find("pt_i2c") then
            local c0, c1 = line:match("^%s*%d+:%s+(%d+)%s+(%d+)")
            if c0 then return tonumber(c0) + tonumber(c1) end
        end
    end
    return nil
end

-- Interrupt counters of PMIC-related lines, to learn (from logs) which source
-- caused an early wake: power key vs Qi/charger vs hall. Debug aid only.
function M.irq_snapshot()
    local s = read_file("/proc/interrupts") or ""
    local out = {}
    for line in s:gmatch("[^\n]+") do
        local l = line:lower()
        if l:find("bd7") or l:find("pwr") or l:find("key") or l:find("rtc")
            or l:find("hall") or l:find("idt") or l:find("wireless") then
            local irq, c0, c1 = line:match("^%s*(%d+):%s+(%d+)%s+(%d+)")
            local name = line:match("(%S+)%s*$")
            if irq then out[irq .. ":" .. (name or "?")] = tonumber(c0) + tonumber(c1) end
        end
    end
    return out
end

-- What woke an early wake, from two irq_snapshot()s: "power" (the power key),
-- "cover" (hall sensor), "other" (charger, Qi, ...), or nil when it can't tell.
-- Names seen on a PW5 SE: 196:gpio_keys and 199:bd71828-pwr-shortpush for the key,
-- 90:bd71828_irq for the PMIC (fires with the key and with the charger).
function M.wake_cause(before, after)
    local seen, any = {}, false
    for k, v in pairs(after or {}) do
        local b = (before or {})[k]
        if b and v > b then
            any = true
            local l = k:lower()
            if l:find("pwrkey") or l:find("pwr%-") or l:find("power") or l:find("key") then seen.power = true
            elseif l:find("hall") then seen.cover = true end
        end
    end
    if seen.power then return "power" elseif seen.cover then return "cover" end
    return any and "other" or nil
end

-- The cover's hall sensor, as one string (e.g. "0/0" on a PW5 SE with the cover open), from the
-- folder of KOReader's hall_file: compare it with what it read when the cover was open.
-- nil if there is nothing to read.
function M.cover_state(hall_file)
    local dir = type(hall_file) == "string" and hall_file:match("^(.*)/[^/]+$")
    if not dir then return nil end
    local a, b = read_file(dir .. "/hall_detect"), read_file(dir .. "/hall_hw_state")
    if not a and not b then return nil end
    return ((a or ""):gsub("%s+", "")) .. "/" .. ((b or ""):gsub("%s+", ""))
end

-- Does a sysfs key bitmap (hex words, most significant first) have this key? Hex digit by
-- digit, for words of word_bits bits (the kernel's long, not ours: try 32 and 64).
function M.has_key(caps, key, word_bits)
    local words = {}
    for w in (caps or ""):gmatch("%x+") do words[#words + 1] = w end
    local word = words[#words - math.floor(key / word_bits)]
    if not word then return false end
    local bit = key % word_bits
    local pos = math.floor(bit / 4)          -- hex digits from the right
    if #word <= pos then return false end
    local digit = tonumber(word:sub(#word - pos, #word - pos), 16)
    return math.floor(digit / 2 ^ (bit % 4)) % 2 == 1
end

-- The input device with the power key (KEY_POWER, 116), e.g. "/dev/input/event0"
-- ("bd71828-pwrkey" on a PW5 SE), or nil. A name with "pwr" or "power" wins over another
-- device that also has the key.
function M.power_key_device()
    local KEY_POWER, found = 116, nil
    for n = 0, 15 do
        local caps = read_file("/sys/class/input/event" .. n .. "/device/capabilities/key")
        if caps and (M.has_key(caps, KEY_POWER, 32) or M.has_key(caps, KEY_POWER, 64)) then
            local name = (read_file("/sys/class/input/event" .. n .. "/device/name") or ""):lower()
            if name:find("pwr") or name:find("power") then return "/dev/input/event" .. n end
            found = found or "/dev/input/event" .. n
        end
    end
    return found
end

-- ---------------------------------------------------------------- battery

function M.battery_percent()
    return tonumber(read_file(M.BATT .. "/capacity"))
end

function M.charging()
    local s = read_file(M.BATT .. "/status") or ""
    return s:match("Charging") ~= nil or s:match("Full") ~= nil
end

-- One reading of the battery gauge (bd71827). Missing values come back nil.
local function num(name)
    local s = read_file(M.BATT .. "/" .. name)
    return s and tonumber((s:gsub("%s+", ""))) or nil
end

function M.battery_snapshot()
    local st = (read_file(M.BATT .. "/status") or "?"):gsub("%s+", "")
    -- Finer coulomb counter: the PMIC driver logs "... curr: X ... cc:0x..." lines.
    local cc_line = capture("dmesg | grep clamp_soc | tail -n 1") or ""
    return {
        pct = num("capacity"),
        charge_uah = num("charge_now"),
        current_ua = num("current_now"),
        current_avg_ua = num("current_avg"),
        voltage_uv = num("voltage_now"),
        temp = num("temp"),
        status = st,
        cc = cc_line:match("cc:(0x%x+)"),
        pmic_curr = cc_line:match("curr:%s*(-?%d+)"),
    }
end

-- Append one line to a log file (created if missing). Returns true on success.
function M.append_line(path, line)
    local f = io.open(path, "a")
    if not f then return false end
    f:write(line, "\n")
    f:close()
    return true
end

-- Rewrite a text file through a temporary file and a rename, so a crash
-- midway leaves either the old file or the new one, never half of it.
function M.rewrite_lines(path, lines)
    local tmp = path .. ".tmp"
    local f = io.open(tmp, "w")
    if not f then return false end
    for _, line in ipairs(lines) do f:write(line, "\n") end
    f:close()
    return os.rename(tmp, path) and true or false
end

-- 1.8.0 and older could pause background apps. If one crashed meanwhile, this
-- lets them go on.
function M.resume_paused()
    local s = read_file(M.PAUSED_FILE)
    if not s then return 0 end
    local pids = {}
    for pid in s:gmatch("%d+") do table.insert(pids, pid) end
    if #pids > 0 then
        os.execute("kill -CONT " .. table.concat(pids, " ") .. " >/dev/null 2>&1")
        logger.info("deskclock: resumed", table.concat(pids, ","))
    end
    os.remove(M.PAUSED_FILE)
    return #pids
end

return M
