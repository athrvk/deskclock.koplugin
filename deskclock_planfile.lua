--[[
My day: the plan file on the Kindle. Reads it when it changes, and keeps a copy
of the last good one, so a broken or half-written file never takes the plan
away. Deleting the file removes the plan and the copy. The JSON reader and the file-time function come from main.lua.

    local pf = PF.new{ path = , good_path = , decode = , mtime = }
    pf:refresh() -> "same" | "new" | "bad"
    pf:offer(text) -> true, or false and why: save a downloaded plan and use it
    pf.plan       checked plan, or nil
    pf.err        why the newest file was refused, or nil
    pf.bad_mtime  that file's time, or nil
]]

local Plan = require("deskclock_plan")

local PF = {}
PF.__index = PF

function PF.new(o) return setmetatable(o, PF) end

-- Returns the checked plan and the text, or nil and the reason.
local function read(self, path)
    local f = io.open(path, "rb")
    if not f then return nil, "can't read the file" end
    local s = f:read(Plan.MAX_BYTES + 1) or ""
    f:close()
    if #s > Plan.MAX_BYTES then return nil, "plan: bigger than 5 kB" end
    local ok, t = pcall(self.decode, s)
    if not ok or t == nil then return nil, "plan: not valid JSON" end
    local plan, err = Plan.check(t, #s)
    if not plan then return nil, err end
    return plan, s
end

local function save(path, s)
    local tmp = path .. ".tmp"
    local f = io.open(tmp, "wb")
    if not f then return false end
    local ok = f:write(s)
    ok = f:close() and ok
    if ok and os.rename(tmp, path) then return true end
    os.remove(tmp)
    return false
end

local function holds(path, s)
    local f = io.open(path, "rb")
    if not f then return false end
    local old = f:read(#s + 1)
    f:close()
    return old == s
end

function PF:refresh()
    if not self.started then
        self.started = true
        self.plan = read(self, self.good_path)   -- nil if there is none
    end
    local t = self.mtime(self.path)
    if not t then
        local had = self.plan or self.err
        self.plan, self.seen, self.err, self.bad_mtime = nil, nil, nil, nil
        if had then os.remove(self.good_path) end
        return had and "new" or "same"
    end
    if t == self.seen then return "same" end
    self.seen = t
    local plan, s = read(self, self.path)
    if not plan then
        self.err, self.bad_mtime = s, t
        return "bad"
    end
    self.plan, self.err, self.bad_mtime = plan, nil, nil
    save(self.good_path, s)
    return "new"
end

-- A plan from the internet. One that is refused is saved too: the menu then
-- names the mistake, and the last good plan goes on. The same text again
-- changes nothing, so a mistake is told once.
function PF:offer(s)
    if not (self.started and holds(self.path, s)) then
        if not save(self.path, s) then return false, "can't save the plan" end
        self.seen = nil   -- the file time can be the same second as before
    end
    self:refresh()
    if self.err then return false, self.err end
    return true
end

return PF
