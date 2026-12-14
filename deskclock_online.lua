--[[
My day: one online check from start to finish. Wi-Fi on, download the plan,
then a picture if one is wanted, tell the server how the Kindle is if it wants to
know, Wi-Fi off, and wait until it really is. Without an address for a plan it's
the picture alone.

Pure (no KOReader, no device access), so it runs in the PC tests: everything
outside comes in through `env` (the real one is in deskclock_net). Whatever
goes wrong, also a Lua error in env or in a handler, a check ends with Wi-Fi
switched off, no download left, and one done().

    local o = Online.new(env, handlers)
    o:busy()      true from begin() until done(): the clock must not deep-sleep
    o:begin()     start a check; false if one is running or o.stuck
    o:step()      one poll; asks for the next one with env.schedule(seconds)
    o:suspend()   the Kindle itself goes to sleep: stop, Wi-Fi off, no more polls
    o:resume()    after that sleep: Wi-Fi off again, wait until it is, then done()
    o:abort()     the clock closes: stop, Wi-Fi off, no more polls, no done()
    o.stuck       Wi-Fi didn't go off: no more checks until recover()
    o:recover()   if it is off by now: wait until the chip is down, too, then done()
                  with recovered = true. False if it isn't stuck or still on.

If env.leave_on() says so, Wi-Fi isn't ours to switch: a check uses the connection
that is there, or asks the Kindle for one (see HELP), downloads, and is done.

    env: now() (seconds, never jumps), set_wifi(on), leave_on(), connected(), ask(), scan(), radio_off(),
        spawn(what, result) -> child | nil, reason   (what = "plan", "picture" or "status";
            result = what done() would get so far)
        poll(child) -> false | true, answer; kill(child); schedule(seconds); unschedule()
    answer: { ok = true, body = } (plan), { ok = true, bytes =, body = its name, same = } (picture),
        { ok = true } (status) or { ok = false, why =, final = no use trying again }
    handlers: want_plan() -> false: pictures only (optional); plan(body) -> true | false, reason;
        want_picture() -> bool; want_status() -> bool (optional);
        done{ ok =, why =, picture = nil|true|false, picture_why =, got = { name, bytes, same } (the picture),
        pictures_only = nil|true, interrupted =, stuck =, status = nil|true (the server was told),
        connect_s = (seconds until connected) }
        (ok is about the plan alone, or about the picture if that's all there is; interrupted: the Kindle went to sleep before the
        downloads were finished)
]]

local M = {}
M.__index = M

-- Numbers proven on the device, 2026-12-12.
M.CONNECT_MAX = 35                      -- give up connecting after this long
-- With Wi-Fi left on, the Kindle may have given its network up (see deskclock_wifi).
-- { step, pause after it }: requests close together disturb each other.
M.HELP = { { "ask", 10 }, { "scan", 7 }, { "ask", 0 } }
M.ASK_AGAIN = 3                         -- the last one found no network to ask for: a slow scan
M.MAX = { plan = 25, picture = 45, status = 10 }   -- all tries together; a server may need 10 s to draw
M.TRIES = 3                             -- downloads of each, on the same connection
M.RETRY_AFTER = 2
-- "Off" must hold this many polls, about 25 s. After 20 s awake the Kindle's Wi-Fi
-- service powers the chip down. If the Kindle deep-sleeps sooner, that lands in a
-- later wake-up, where the chip is just starting, and the next "on" can hang until
-- a reboot (2026-12-13: 2 of 3 times; with the 20 s awake, never in 9).
M.OFF_POLLS = 25
M.OFF_AGAIN = 10                        -- ask a second time
M.OFF_MAX = 45                          -- still on (or on again) after this: it's stuck

function M.new(env, handlers)
    return setmetatable({ env = env, on = handlers, phase = "idle", clock = 0 }, M)
end

function M:busy() return self.phase ~= "idle" end

-- Where an error happened. Never its text: that could hold anything.
local function where(err)
    local at = tostring(err):match("([%w_]+%.lua:%d+)")
    return at and "error in " .. at or "error"
end

-- A poll comes about once a second, so a broken clock can't stop the time limits.
function M:now()
    local ok, t = pcall(self.env.now)
    self.clock = ok and tonumber(t) or self.clock + 1
    return self.clock
end

-- Ask for "off" and wait for it. Can't fail: each step on its own.
function M:disable()
    if self.child then pcall(self.env.kill, self.child); self.child = nil end
    if not self.leave then pcall(self.env.set_wifi, false) end
    self.phase, self.since, self.off_polls, self.asked_again = "disabling", self:now(), 0, false
end

-- No picture, with a reason.
function M:missed(why)
    local r = self.result
    r.picture, r.picture_why = false, why
    if r.pictures_only then r.why = why end
end

-- The downloads end here, with a reason. Once the plan was handled, it's the
-- picture that failed, and after that nothing is left that could.
function M:cut(why)
    if self.phase ~= "disabling" and self.phase ~= "status" then
        if self.planned or self.result.pictures_only then self:missed(why) else self.result.why = why end
    end
    self:disable()
end

-- The next poll, and never two of them. Without polls nobody could see Wi-Fi
-- go off, so if this fails the check ends as stuck.
function M:again()
    pcall(self.env.unschedule)
    if pcall(self.env.schedule, 1) then return end
    self:cut("no more polls")
    self:finish(true)
end

function M:finish(stuck)
    self.phase, self.stuck = "idle", stuck
    self.result.stuck = stuck
    self.on.done(self.result)   -- last: it may begin the next check
end

function M:begin()
    if self:busy() or self.stuck then return false end
    self.result = { ok = false, interrupted = false, stuck = false }
    self.phase, self.since, self.suspended = "connecting", self:now(), false
    self.planned = false   -- is it known what result.ok has to be?
    local ok, err = pcall(self.on.want_plan or function() end)
    if ok and err == false then self.result.pictures_only = true end
    ok, err = pcall(self.env.leave_on)
    self.leave = ok and err or false   -- for this whole check
    self.helped, self.help_at = 0, self.clock
    if not self.leave then ok, err = pcall(self.env.set_wifi, true) end
    if not ok then self:cut(where(err)) end
    self:again()
    return true
end

function M:recover()
    if not self.stuck or self:busy() then return false end
    local ok, off = pcall(self.env.radio_off)
    if not (ok and off) then return false end
    self.result = { ok = false, interrupted = false, stuck = false, recovered = true }
    self.stuck, self.suspended, self.planned, self.leave = false, false, false, false
    self:disable()
    self:again()
    return true
end

-- Start on the plan or the picture.
function M:fetch(what)
    self.phase, self.since, self.tries = what, self.clock, 0
    self:try()
end

function M:try()
    self.tries, self.retry_at = self.tries + 1, nil
    local child, why = self.env.spawn(self.phase, self.result)
    if child then self.child = child else self:failed(why) end
end

-- The downloads are over: one try to tell the server.
function M:downloaded()
    local ok, want = pcall(self.on.want_status or function() end)
    if ok and want then self:fetch("status") else self:disable() end
end

function M:give_up(why)
    if self.phase ~= "picture" then return self:cut(why) end
    if self.child then pcall(self.env.kill, self.child); self.child = nil end
    self:missed(why)
    self.planned = true
    self:downloaded()
end

function M:failed(why, final)
    if final or self.phase == "status" or self.tries >= M.TRIES then return self:give_up(type(why) == "string" and why or "the download stopped") end
    self.retry_at = self.clock + M.RETRY_AFTER
end

function M:downloading()
    local what = self.phase
    if self.child then
        local done, a = self.env.poll(self.child)
        if done then
            self.child = nil
            a = type(a) == "table" and a or {}
            if a.ok and what == "picture" then
                local r = self.result
                r.picture, r.got = true, { name = a.body, bytes = a.bytes, same = a.same }
                r.ok, self.planned = r.ok or r.pictures_only or false, true
                return self:downloaded()
            elseif a.ok and what == "status" then
                self.result.status = true
                return self:disable()
            elseif a.ok and type(a.body) == "string" then
                return self:got_plan(a.body)
            end
            -- "No screen for you yet" is an answer: asking again wouldn't change it.
            if what == "picture" and a.no_screen then self.result.no_screen = true end
            return self:failed(a.why, a.final or self.result.no_screen)
        end
    end
    if self.clock - self.since >= M.MAX[what] then return self:give_up("the server took too long") end
    if self.retry_at and self.clock >= self.retry_at then self:try() end
end

-- A refused plan isn't downloaded again (the same one would come), but the old
-- plan may still want its picture. The handlers may suspend or abort us.
function M:got_plan(body)
    local ok, why = self.on.plan(body)
    if self.phase ~= "plan" then return end
    self.planned, self.result.ok = true, ok and true or false
    if not ok then self.result.why = type(why) == "string" and why or "the plan was refused" end
    local want = self.on.want_picture()
    if self.phase ~= "plan" then return end
    if want then self:fetch("picture") else self:downloaded() end
end

-- Returns "off", "stuck" or nil (keep waiting).
function M:switching_off()
    if self.leave then return "off" end
    local spent = self.clock - self.since
    local ok, off = pcall(self.env.radio_off)
    if ok and off then
        self.off_polls = self.off_polls + 1
        return self.off_polls >= M.OFF_POLLS and "off" or nil
    end
    if spent >= M.OFF_MAX then return "stuck" end
    -- It came back on, or it takes long.
    if self.off_polls > 0 or (spent >= M.OFF_AGAIN and not self.asked_again) then
        self.asked_again = self.asked_again or spent >= M.OFF_AGAIN
        pcall(self.env.set_wifi, false)
    end
    self.off_polls = 0
end

-- No connection yet: the next step that is due, if any. One that fails changes nothing.
-- env: ask() -> false if there was no network to ask for; scan(). done = steps
-- so far, at = when the next one is due. Returns the new done and at.
function M.help(env, now, done, at)
    local step = M.HELP[done + 1]
    if not step or now < at then return done, at end
    local ok, asked = pcall(env[step[1]])
    if ok and asked == false and done + 1 == #M.HELP then return done, now + M.ASK_AGAIN end
    return done + 1, now + step[2]
end

function M:work()
    if self.phase == "disabling" then return self:switching_off() end
    if self.phase ~= "connecting" then return self:downloading() end
    if self.env.connected() then
        self.result.connect_s = self.clock - self.since
        return self:fetch(self.result.pictures_only and "picture" or "plan")
    end
    if self.clock - self.since >= M.CONNECT_MAX then return self:cut("no Wi-Fi connection") end
    if self.leave then self.helped, self.help_at = M.help(self.env, self.clock, self.helped, self.help_at) end
end

function M:step()
    if not self:busy() or self.suspended then return end
    self:now()
    local ok, res = pcall(self.work, self)
    if not self:busy() or self.suspended then return end   -- a handler did that
    if not ok then self:cut(where(res)) end
    if ok and res then return self:finish(res == "stuck") end
    self:again()
end

function M:suspend()
    if not self:busy() or self.suspended then return end
    self.suspended = true
    pcall(self.env.unschedule)
    if self.phase ~= "disabling" and self.phase ~= "status" then self.result.interrupted = true end
    self:cut("the Kindle went to sleep")
end

function M:resume()
    if not self:busy() or not self.suspended then return end
    self.suspended = false
    self:disable()
    self:again()
end

function M:abort()
    if not self:busy() then return end
    pcall(self.env.unschedule)
    self:disable()
    self.phase = "idle"
end

return M
