--[[
My day: one online check from start to finish. Wait for the connection, or ask
the Kindle for one (see HELP), download the plan, then a picture if one is
wanted, and tell the server how the Kindle is if it wants to know. Without an
address for a plan it's the picture alone. Wi-Fi's switches are never touched.

Pure (no KOReader, no device access), so it runs in the PC tests: everything
outside comes in through `env` (the real one is in deskclock_net). Whatever
goes wrong, also a Lua error in env or in a handler, a check ends with no
download left, and one done().

    local o = Online.new(env, handlers)
    o:busy()      true from begin() until done(): the clock must not deep-sleep
    o:begin()     start a check; false if one is running
    o:step()      one poll; asks for the next one with env.schedule(seconds)
    o:suspend()   the Kindle itself goes to sleep: stop, no more polls
    o:resume()    after that sleep: done() at the next poll
    o:abort()     the clock closes: stop, no more polls, no done()

    env: now() (seconds, never jumps), connected(), ask(), scan(),
        spawn(what, result) -> child | nil, reason   (what = "plan", "picture" or "status";
            result = what done() would get so far)
        poll(child) -> false | true, answer; kill(child); schedule(seconds); unschedule()
    answer: { ok = true, body = } (plan), { ok = true, bytes =, body = its name, same =, upright = } (picture),
        { ok = true } (status) or { ok = false, why =, final = no use trying again }
    handlers: want_plan() -> false: pictures only (optional); plan(body) -> true | false, reason;
        want_picture() -> bool; want_status() -> bool (optional);
        done{ ok =, why =, picture = nil|true|false, picture_why =, got = { name, bytes, same, upright } (the picture),
        pictures_only = nil|true, interrupted =, status = nil|true (the server was told),
        connect_s = (seconds until connected) }
        (ok is about the plan alone, or about the picture if that's all there is; interrupted: the Kindle went to sleep before the
        downloads were finished)
]]

local M = {}
M.__index = M

-- Numbers proven on the device, 2026-12-12.
M.CONNECT_MAX = 35                      -- give up connecting after this long
-- Deep sleep may have made the Kindle give its network up (see deskclock_wifi).
-- { step, pause after it }: requests close together disturb each other.
M.HELP = { { "ask", 10 }, { "scan", 7 }, { "ask", 0 } }
M.ASK_AGAIN = 3                         -- the last one found no network to ask for: a slow scan
M.MAX = { plan = 25, picture = 45, status = 10 }   -- all tries together; a server may need 10 s to draw
M.TRIES = 3                             -- downloads of each, on the same connection
M.RETRY_AFTER = 2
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

-- The check is over: done() at the next poll. Can't fail.
function M:wrap_up()
    if self.child then pcall(self.env.kill, self.child); self.child = nil end
    self.phase = "closing"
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
    if self.phase ~= "closing" and self.phase ~= "status" then
        if self.planned or self.result.pictures_only then self:missed(why) else self.result.why = why end
    end
    self:wrap_up()
end

-- The next poll, and never two of them. Without polls the check would never
-- end, so if this fails it ends at once.
function M:again()
    pcall(self.env.unschedule)
    if pcall(self.env.schedule, 1) then return end
    self:cut("no more polls")
    self:finish()
end

function M:finish()
    self.phase = "idle"
    self.on.done(self.result)   -- last: it may begin the next check
end

function M:begin()
    if self:busy() then return false end
    self.result = { ok = false, interrupted = false }
    self.phase, self.since = "connecting", self:now()
    self.suspended = false
    self.planned = false   -- is it known what result.ok has to be?
    local ok, err = pcall(self.on.want_plan or function() end)
    if ok and err == false then self.result.pictures_only = true end
    self.helped, self.help_at = 0, self.clock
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
    if ok and want then self:fetch("status") else self:wrap_up() end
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
                r.picture, r.got = true, { name = a.body, bytes = a.bytes, same = a.same, upright = a.upright }
                r.ok, self.planned = r.ok or r.pictures_only or false, true
                return self:downloaded()
            elseif a.ok and what == "status" then
                self.result.status = true
                return self:wrap_up()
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
    if self.phase == "closing" then return true end
    if self.phase ~= "connecting" then return self:downloading() end
    if self.env.connected() then
        self.result.connect_s = self.clock - self.since
        return self:fetch(self.result.pictures_only and "picture" or "plan")
    end
    if self.clock - self.since >= M.CONNECT_MAX then return self:cut("no Wi-Fi connection") end
    self.helped, self.help_at = M.help(self.env, self.clock, self.helped, self.help_at)
end

function M:step()
    if not self:busy() or self.suspended then return end
    self:now()
    local ok, res = pcall(self.work, self)
    if not self:busy() or self.suspended then return end   -- a handler did that
    if not ok then self:cut(where(res)) end
    if ok and res then return self:finish() end
    self:again()
end

function M:suspend()
    if not self:busy() or self.suspended then return end
    self.suspended = true
    pcall(self.env.unschedule)
    if self.phase ~= "closing" and self.phase ~= "status" then self.result.interrupted = true end
    self:cut("the Kindle went to sleep")
end

function M:resume()
    if not self:busy() or not self.suspended then return end
    self.suspended = false
    self:wrap_up()
    self:again()
end

function M:abort()
    if not self:busy() then return end
    pcall(self.env.unschedule)
    self:wrap_up()
    self.phase = "idle"
end

return M
