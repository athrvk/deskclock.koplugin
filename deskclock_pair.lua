--[[
My day: connecting to a TRMNL server. Ask which key this Kindle gets; if the
server doesn't know it yet, ask again every 10 seconds while the user enters the
Kindle's address there. Then fetch a picture with the key: only a key that the
server accepts is handed over to be saved.

Pure, like deskclock_online: everything outside comes in through `env` (the real
one is in deskclock_net). Whatever goes wrong, it ends with one done() and
nothing left running, and no reason ever holds the key.

    local p = Pair.new(env, handlers)
    p:begin(key)  start; with a key somebody typed, only that one is tried.
                  False if it runs already
    p:step()      one poll; asks for the next one with env.schedule(seconds)
    p:stop()      the box was closed, or the Kindle has something else to do:
                  stop at once, no done()
    p:busy()

    env: now() (seconds, never jumps), spawn("setup" | "picture", key) -> child | nil, reason;
        poll(child) -> false | true, answer (see deskclock_net); kill(child);
        schedule(seconds); unschedule()
    handlers: waiting(why): still nothing; why = nil if the server just doesn't know this
            Kindle yet. Called when that changes, not for each question;
        key(key) -> true | false, reason: optional, the server just gave this key and it
            isn't tried yet. false ends it;
        accepted(key, answer) -> true | false, reason: save it. answer: the picture's;
        done{ ok =, why =, late = it took too long, picture = bool, picture_why =,
            no_screen = the server has no screen for this Kindle yet,
            no_key = the server answered, but gave no key, bad_key = it gave one that is
            no use, or refused the one we tried }
]]

local M = {}
M.__index = M

M.EVERY = 10                           -- seconds from an answer to the next question
M.PAUSE = 60                           -- the same, if the server asks us to wait
M.FOR = 5 * 60                         -- then give up
M.MAX = { setup = 15, picture = 45 }   -- one question; all tries for the picture
M.TRIES = 3                            -- for the picture
M.RETRY_AFTER = 2

function M.new(env, handlers) return setmetatable({ env = env, on = handlers }, M) end

function M:busy() return self.what ~= nil end

function M:stop()
    if self.child then pcall(self.env.kill, self.child) end
    pcall(self.env.unschedule)
    self.what, self.child, self.key = nil, nil, nil
end

-- Start on the key or the picture.
function M:turn_to(what)
    self.what, self.since, self.tries = what, self.env.now(), 0
    return self:ask()
end

function M:ask()
    self.tries, self.asked = self.tries + 1, self.env.now()
    local child, why = self.env.spawn(self.what, self.key)
    self.child = child or nil
    if not child then return self:answered{ ok = false, why = why } end
    self.env.schedule(1)
end

-- Nothing yet: try again in a while. Returns how it ended if there's no time.
function M:later(why, seconds, limit)
    if self.env.now() + seconds > self.since + limit then return { ok = false, why = why, late = true } end
    self.env.schedule(seconds)
end

-- Each of these returns how it ended, or nil if it goes on.
function M:answered(a)
    local why = type(a.why) == "string" and a.why or "the download stopped"
    if self.what == "picture" then
        if a.ok or a.accepted then
            local ok, problem = self.on.accepted(self.key, a)
            return { ok = ok and true or false, why = not ok and problem or nil, picture = a.ok or false, picture_why = not a.ok and why or nil, no_screen = not a.ok and a.no_screen or nil }
        end
        if a.unknown then return { ok = false, why = "the server doesn't accept the key", bad_key = true } end
        if self.tries >= M.TRIES then return { ok = false, why = why } end
        return self:later(why, M.RETRY_AFTER, M.MAX.picture)
    end
    if a.ok and type(a.body) == "string" then
        self.key = a.body
        if self.on.key then
            local ok, problem = self.on.key(a.body)
            if not self.what then return end   -- that stopped it
            if not ok then return { ok = false, why = problem } end
        end
        return self:turn_to("picture")
    end
    if a.final then return { ok = false, why = why, no_key = a.no_key, bad_key = a.bad_key } end
    local said = a.unknown and "" or why
    if said ~= self.said then
        self.said = said
        self.on.waiting(not a.unknown and why or nil)
        if not self.what then return end   -- that stopped it
    end
    return self:later(why, a.wait and M.PAUSE or M.EVERY, M.FOR)
end

function M:work()
    if not self.child then return self:ask() end
    local done, a = self.env.poll(self.child)
    if not done then
        if self.env.now() - (self.what == "picture" and self.since or self.asked) < M.MAX[self.what] then return self.env.schedule(1) end
        local child = self.child
        self.child = nil
        self.env.kill(child)
        if self.what == "picture" then return { ok = false, why = "the server took too long" } end
        a = { ok = false, why = "the server took too long" }
    end
    self.child = nil
    return self:answered(type(a) == "table" and a or {})
end

-- fn starts or goes on. Where an error happened may be told, never its text:
-- that could hold anything.
function M:go(fn, ...)
    local ok, res = pcall(fn, self, ...)
    if not ok then
        local at = tostring(res):match("([%w_]+%.lua:%d+)")
        res = { ok = false, why = at and "error in " .. at or "error" }
    end
    if not res or not self.what then return end   -- it goes on, or a handler stopped it
    self:stop()
    self.on.done(res)
end

function M:begin(key)
    if self:busy() then return false end
    self.what, self.key, self.said = key and "picture" or "setup", key, nil
    self:go(self.turn_to, self.what)
    return true
end

function M:step()
    if self:busy() then self:go(self.work) end
end

return M
