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
    f:write(s)
    f:close()
    return true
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
    local rc = os.execute(("rtcwake -d %s -m mem -s %d >/dev/null 2>&1"):format(M.RTC_DEV, s))
    logger.dbg("deskclock: rtcwake", s, "rc", rc)
    return rc
end

-- Disarm any pending RTC alarm (after an early wake, and on exit).
function M.clear_alarm()
    write_file(M.WAKEALARM, "0")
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

M.STATE_FILE = "/tmp/deskclock.state"

-- Persist what must be restored (wifi, pss) so a KOReader crash can be undone
-- at the next plugin init. Values are small integers.
function M.save_state(t)
    local lines = {}
    for _, k in ipairs({ "wifi", "pss" }) do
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
function M.restore_leftovers()
    local t = M.load_state()
    if t then
        logger.warn("deskclock: restoring state left by an earlier run")
        if t.wifi == 1 then M.set_wifi(true) end
        if t.pss then M.set_prevent_screensaver(t.pss) end
        M.clear_alarm()
        M.clear_state()
    end
    M.resume_paused()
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
