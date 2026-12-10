--[[
Desk clock: every shell / sysfs / lipc call lives here, so it can be reviewed in
one place. No KOReader requires except the logger (optional).

Device facts (Kindle PW5 SE, fw 5.19.2, tested 2026-12-09):
  - only RTC is /dev/rtc0 (bd70528), wakeup-enabled
  - `rtcwake -d /dev/rtc0 -m mem -s N` suspends and self-wakes; ~0.3 s kernel time
  - a suspend can be refused (EBUSY) while a wakeup source is active (e.g. WLAN)
  - powerd ignores the power-button press that wakes a direct suspend
]]

local ok_logger, logger = pcall(require, "logger")
if not ok_logger then logger = { info = print, warn = print, dbg = function() end } end

local M = {}

M.RTC_DEV = "/dev/rtc0"
M.WAKEALARM = "/sys/class/rtc/rtc0/wakealarm"
M.BATT = "/sys/class/power_supply/bd71827_bat"
M.PAUSED_FILE = "/tmp/deskclock.paused"
M.MAX_SLEEP = 3600   -- never ask for more than an hour in one go

-- Never pause these, whatever the settings say.
M.NEVER_PAUSE = {
    powerd = true, ["dbus-daemon"] = true, wifid = true, ["init.exe"] = true,
    init = true, luajit = true, ["reader.lua"] = true, dropbear = true, sshd = true,
}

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

local function safe_name(n)
    return type(n) == "string" and n:match("^[%w%._%-]+$") ~= nil
end

-- ---------------------------------------------------------------- sleep

--[[
Deep-sleep for `seconds`, woken by the RTC alarm. Blocks until the device is
awake again (or the suspend was refused). The caller classifies the result
from wall time (logic.classify_wake); the exit status is only logged.
]]
function M.rtc_sleep(seconds)
    local s = math.floor(tonumber(seconds) or 0)
    if s < 1 then s = 1 end
    if s > M.MAX_SLEEP then s = M.MAX_SLEEP end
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
                or low:find("error") or low:find("pm: ") then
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
-- what the state file lists, so the stock UI isn't left with Wi-Fi off,
-- the screensaver blocked, charging paused or apps frozen. stop() kills it.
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
# Charging back on, but never over one of Amazon's thermal cut-offs.
CS=1
for d in /sys/class/thermal/cooling_device*; do
  [ "$(cat "$d/type" 2>/dev/null)" = bd71827_cooling_dev ] && CS=$(cat "$d/cur_state" 2>/dev/null)
done
[ "$(v chg)" = 1 ] && [ "$CS" != 0 ] && { echo 1 > /sys/class/power_supply/bd71827_bat/charging; } 2>/dev/null
TL=$(cat /sys/class/power_supply/bd71827_bat/thermal_input_power_limit 2>/dev/null)
if [ "$(v wpc)" = 1 ] && ! { [ "$TL" = 0 ] && [ "$(v tlnz)" = 1 ]; }; then
  { echo 1 > /sys/class/power_supply/Wireless/input_current_limit; } 2>/dev/null
fi
P=$(v pss); [ -n "$P" ] && lipc-set-prop com.lab126.powerd preventScreenSaver "$P" >/dev/null 2>&1
[ "$(v wifi)" = 1 ] && lipc-set-prop com.lab126.wifid enable 1 >/dev/null 2>&1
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

function M.wifi_enabled()
    return tonumber(lipc_get("com.lab126.wifid", "enable"))
end

function M.set_wifi(on)
    lipc_set_int("com.lab126.wifid", "enable", on and 1 or 0)
end

function M.prevent_screensaver()
    return tonumber(lipc_get("com.lab126.powerd", "preventScreenSaver"))
end

function M.set_prevent_screensaver(v)
    lipc_set_int("com.lab126.powerd", "preventScreenSaver", v and v ~= 0 and 1 or 0)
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

-- Persist what must be restored (wifi, pss) so a KOReader crash can be undone
-- at the next plugin init. Values are small integers.
function M.save_state(t)
    local lines = {}
    for _, k in ipairs({ "wifi", "pss", "fl", "chg", "wpc", "tlnz" }) do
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

-- Restore a state saved by an earlier run that never reached stop().
-- After a crash (KOReader restarted without our stop()): undo what the state
-- file says we changed. Every step on its own, so one failure can't skip the
-- rest. Returns the state table (nil if there was none).
function M.restore_leftovers()
    local t = M.load_state()
    if t then
        logger.warn("deskclock: restoring state left by an earlier run")
        if t.wifi == 1 then pcall(M.set_wifi, true) end
        if t.pss then pcall(M.set_prevent_screensaver, t.pss) end
        if t.chg == 1 or t.wpc == 1 then pcall(M.resume_charging, t) end
        pcall(M.clear_alarm)
        pcall(M.clear_state)
    end
    pcall(M.resume_paused)
    return t
end

-- ---------------------------------------------------------------- charge limit
-- The charger driver's own on/off switch (the same file Amazon's battstressd
-- uses; it sets it back to 1 at every boot). We only ever write "0"/"1" here,
-- and always "1" again on exit, on KOReader's suspend and after a crash.
M.CHARGE_SWITCH = M.BATT .. "/charging"

function M.charge_switch_supported()
    local f = io.open(M.CHARGE_SWITCH, "r+")
    if f then f:close(); return true end
    return false
end

-- The Qi receiver's own off switch (its /EN pin, via Amazon's idtp922x
-- driver; the same switch Amazon's thermal protection uses). Off: the
-- receiver stops answering the charger, so the charger idles with its light
-- off. On: the charger starts again by itself at its next check, no lifting.
-- Pausing with only the battery switch on Qi is NOT safe: the charger keeps
-- powering an idle receiver, which drops the link and runs the chip hot.
M.WPC_SWITCH = "/sys/class/power_supply/Wireless/input_current_limit"

function M.wireless_switch_supported()
    local f = io.open(M.WPC_SWITCH, "r+")
    if f then f:close(); return true end
    return false
end

-- true = receiver on, false = off, nil = no such switch
function M.wireless_enabled()
    local v = tonumber((read_file(M.WPC_SWITCH) or ""):match("%d+"))
    if v == nil then return nil end
    return v ~= 0
end

-- Qi charger connected and powering the receiver right now.
M.WPC_ONLINE = "/sys/class/power_supply/Wireless/online"
function M.on_qi()
    local v = tonumber((read_file(M.WPC_ONLINE) or ""):match("%d+"))
    return v ~= nil and v > 0
end

-- true = charging allowed (battery switch on with a charger, or the Qi
-- receiver on), false = paused, nil = unknown
function M.charging_allowed()
    local v = tonumber((read_file(M.CHARGE_SWITCH) or ""):match("%d+"))
    if v == nil then return nil end
    return v ~= 0 or M.wireless_enabled() == true
end

-- Amazon's own thermal cut-offs, which a resume must never override:
--  * battery charging: cooling device "bd71827_cooling_dev", cur_state 0 = cut
--  * Qi receiver: bd71827_bat/thermal_input_power_limit 0 = cut. It also reads
--    0 if Amazon never set it, so it only counts as a cut if it was non-zero
--    when we paused (state key tlnz).
local cdev_state_path
function M.thermal_charge_cut()
    if cdev_state_path == nil then
        cdev_state_path = false
        for i = 0, 127 do   -- it's cooling_device49 on a PW5 SE
            local p = "/sys/class/thermal/cooling_device" .. i
            local ty = read_file(p .. "/type")
            if ty and ty:match("^%s*(.-)%s*$") == "bd71827_cooling_dev" then
                cdev_state_path = p .. "/cur_state"
                break
            end
        end
    end
    if not cdev_state_path then return false end
    return tonumber((read_file(cdev_state_path) or ""):match("%d+")) == 0
end

M.WPC_LIMIT = M.BATT .. "/thermal_input_power_limit"
function M.wpc_thermal_limit()
    return tonumber((read_file(M.WPC_LIMIT) or ""):match("%-?%d+"))
end

-- Pause charging. On Qi: only the receiver goes off (battery switch stays on,
-- so nobody re-enabling the receiver can make the bad "receiver on, battery
-- off" state). Elsewhere (USB): receiver off too if it's on, then battery
-- switch off. `prev` = what an earlier pause switched off (merged in);
-- `before(plan)` is called before any switch moves, so the state file is
-- written first. Returns the plan: chg / wpc / tlnz = 1 for what we turned off.
function M.pause_charging(prev, before)
    local plan = {}
    for k, v in pairs(prev or {}) do plan[k] = v end
    local qi = M.on_qi()
    local wpc_now = M.wireless_switch_supported() and M.wireless_enabled() == true
    if wpc_now then
        local l = M.wpc_thermal_limit()
        plan.wpc = 1
        plan.tlnz = (l ~= nil and l ~= 0) and 1 or nil
    end
    if not qi then plan.chg = 1 end
    if before then before(plan) end
    if wpc_now then write_file(M.WPC_SWITCH, "0") end
    if not qi then write_file(M.CHARGE_SWITCH, "0") end
    return plan
end

-- Undo a pause: battery switch first, then the receiver; each only if we
-- switched it off and Amazon's thermal code hasn't cut it since.
function M.resume_charging(plan)
    plan = plan or {}
    if plan.chg == 1 then
        if M.thermal_charge_cut() then
            logger.warn("deskclock: battery charging is cut by Amazon's thermal control; left off")
        else
            write_file(M.CHARGE_SWITCH, "1")
        end
    end
    if plan.wpc == 1 and M.wireless_switch_supported() then
        if M.wpc_thermal_limit() == 0 and plan.tlnz == 1 then
            logger.warn("deskclock: Qi receiver is cut by Amazon's thermal control; left off")
        else
            write_file(M.WPC_SWITCH, "1")
        end
    end
end

-- A charger (USB or Qi) is connected: some non-battery supply reports online=1.
local SUPPLY_DIR = "/sys/class/power_supply/"
local SUPPLIES = { "bd71827_ac", "Wireless", "bd71827_usb", "idt_wireless_power", "usb", "ac", "wireless" }
function M.charger_online()
    for _, name in ipairs(SUPPLIES) do
        local v = tonumber((read_file(SUPPLY_DIR .. name .. "/online") or ""):match("%d+"))
        if v and v > 0 then return true end
    end
    return false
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

-- ---------------------------------------------------------------- pausing

local function pids_of(name)
    local out = capture("pidof " .. name) or ""
    local pids = {}
    for pid in out:gmatch("%d+") do table.insert(pids, pid) end
    return pids
end

--[[
SIGSTOP the named background apps and record their PIDs, so they can be
resumed even after a crash (resume_paused() runs at plugin init).
Returns the number of processes paused.
]]
function M.pause_apps(names)
    local recorded = {}
    for _, name in ipairs(names or {}) do
        if safe_name(name) and not M.NEVER_PAUSE[name] then
            for _, pid in ipairs(pids_of(name)) do
                table.insert(recorded, pid)
            end
        else
            logger.warn("deskclock: refusing to pause", tostring(name))
        end
    end
    if #recorded == 0 then return 0 end
    -- Record first, then stop: a crash in between leaves nothing stopped.
    local prev = read_file(M.PAUSED_FILE) or ""
    write_file(M.PAUSED_FILE, prev .. table.concat(recorded, "\n") .. "\n")
    os.execute("kill -STOP " .. table.concat(recorded, " ") .. " >/dev/null 2>&1")
    logger.info("deskclock: paused", table.concat(recorded, ","))
    return #recorded
end

-- SIGCONT everything we recorded. Safe to call any time, any number of times.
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
