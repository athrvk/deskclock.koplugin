-- The clock's icon in KOReader's top bar (deskclock_topbar.lua): the entry moves out of
-- the sorted menu into a tab of its own, or stays where it is.
-- Run: cd tests && TZ=UTC luajit test_topbar.lua
package.path = "./?.lua;../?.lua;" .. package.path
local Topbar = require("deskclock_topbar")
local pass, fail = 0, 0
local function eq(a, b, msg)
    if a == b then pass = pass + 1 else fail = fail + 1; print(("FAIL %s: got %s, want %s"):format(msg, tostring(a), tostring(b))) end
end

-- A KOReader menu after sorting: tabs are lists with an icon, entries have ids.
local function entry() return { id = "deskclock", text = "Desk clock", sub_item_table = { { text = "Start" }, { text = "More" } } } end
local function shape(tabs)
    local function list(l)
        local out = {}
        for _, it in ipairs(l) do out[#out + 1] = (it.id or it.text) .. (it.sub_item_table and "(" .. list(it.sub_item_table) .. ")" or "") .. (it.separator and "_" or "") end
        return table.concat(out, " ")
    end
    local out = {}
    for _, t in ipairs(tabs) do out[#out + 1] = t.icon .. ":" .. list(t) end
    return table.concat(out, " | ")
end
local function menu_of(...)
    local rows, Class = { ... }, {}
    Class.__index = Class
    function Class:setUpdateItemTable()
        self.built = (self.built or 0) + 1
        local t = { icon = "tools" }
        for i, r in ipairs(rows) do t[i] = type(r) == "function" and r() or { id = r } end
        self.tab_item_table = { { icon = "files", { id = "a" } }, t, { icon = "main", { id = "exit" } } }
    end
    return setmetatable({}, Class), Class
end
local function sep() local e = entry(); e.separator = true; return e end
local function deep() return { id = "more_tools", sub_item_table = { { id = "x" }, entry() } } end
local function greyed() local e = entry(); e.sub_item_table = nil; return e end

local TAB = "files:a | tools:%s | clock:Start More | main:exit"
for _, c in ipairs({
    { "last in Tools", { "x", entry }, TAB:format("x") },
    { "between others", { "x", entry, "y" }, TAB:format("x y") },
    { "with a line under it", { "x", sep, "y" }, TAB:format("x_ y") },
    { "first, with a line under it", { sep, "y" }, TAB:format("y") },
    { "the user put it deeper", { "y", deep }, TAB:format("y more_tools(x)") },
    { "the user took it out of the menu", { "x" }, "files:a | tools:x | main:exit" },
    { "nothing to open", { "x", greyed }, "files:a | tools:x deskclock | main:exit" },
    { "switched off", { "x", entry }, "files:a | tools:x deskclock(Start More) | main:exit", false },
    { "no icon file", { "x", entry }, "files:a | tools:x deskclock(Start More) | main:exit", true, "none" },
}) do
    local m = menu_of(unpack(c[2]))
    Topbar.attach(m, function() return c[4] ~= false end, c[5] == nil and function() return "clock" end or function() return nil end)
    m:setUpdateItemTable()
    eq(shape(m.tab_item_table), c[3], c[1])
end

-- switched in the menu: KOReader builds its menu once for a view, so the entry moves, and
-- a menu that is open keeps its list of tabs
local function icon() return "clock" end
local on, m, Class
for _, rows in ipairs({ { "x", entry }, { "x", entry, "y" }, { "x", sep, "y" }, { sep, "y" }, { "y", deep } }) do
    on = false; m, Class = menu_of(unpack(rows)); Topbar.attach(m, function() return on end, icon); m:setUpdateItemTable()
    local off, open = shape(m.tab_item_table), m.tab_item_table
    on = true; Topbar.update(m); local with = shape(m.tab_item_table); eq(with:find("clock:Start More", 1, true) ~= nil, true, off .. ": switched on"); eq(#open, 3, off .. ": the open menu keeps its tabs")
    Topbar.update(m); eq(shape(m.tab_item_table), with, off .. ": nothing to change")
    on = false; Topbar.update(m); eq(shape(m.tab_item_table), off, off .. ": off again, as it was"); eq(m.built, 1, off .. ": built once")
end
on = true; m, Class = menu_of("x", entry); Topbar.attach(m, function() return on end, icon); Topbar.attach(m, function() return on end, icon)
Topbar.update(m); eq(m.tab_item_table, nil, "not built yet: nothing to do")
m:setUpdateItemTable(); eq(shape(m.tab_item_table), TAB:format("x"), "attached twice: one icon"); eq(m.built, 1, "attached twice: built once"); eq(m.tab_item_table[3].id, "deskclock", "the tab has the entry's id")
-- a plugin that wraps the class later (SimpleUI) is still asked
local orig, asked = Class.setUpdateItemTable, 0
function Class:setUpdateItemTable() asked = asked + 1; return orig(self) end
m:setUpdateItemTable(); eq(asked, 1, "wrapped later: asked"); eq(shape(m.tab_item_table), TAB:format("x"), "wrapped later: the icon")
-- one that wrapped this menu before, too
m = menu_of("x", entry); local class_build, mine = m.setUpdateItemTable, 0
m.setUpdateItemTable = function(self) mine = mine + 1; return class_build(self) end
Topbar.attach(m, function() return true end, icon); m:setUpdateItemTable(); eq(mine, 1, "wrapped before: asked"); eq(shape(m.tab_item_table), TAB:format("x"), "wrapped before: the icon")
-- something else than a KOReader menu: left alone
for _, x in ipairs({ {}, { menu = 1 } }) do Topbar.attach(x, function() return true end, icon); eq(x.setUpdateItemTable, nil, "no such menu: left alone") end
Topbar.attach(nil, function() return true end, icon); Topbar.update(nil); Topbar.update({ tab_item_table = {} })

-- KOReader takes an icon by name from its own folder: ours is reached from there
for _, c in ipairs({
    { "/mnt/us/koreader/plugins/deskclock.koplugin", "/mnt/us/koreader", "mnt/us/koreader/plugins/deskclock.koplugin/icons/clock" },
    { "plugins/deskclock.koplugin", "/mnt/us/koreader", "mnt/us/koreader/plugins/deskclock.koplugin/icons/clock" },
    { "./plugins/deskclock.koplugin", "/opt/ko", "opt/ko/./plugins/deskclock.koplugin/icons/clock" },
}) do
    local seen
    local name = Topbar.icon_name(c[1], c[2], function(path) seen = path; return true end)
    eq(name:gsub("^[%./]+/", ""), c[3], "icon of " .. c[1]); eq(name:find("^%.%./") ~= nil, true, "icon of " .. c[1] .. ": up first")
    eq(seen, "resources/icons/mdlight/" .. name .. ".svg", "icon of " .. c[1] .. ": looked for as KOReader does")
end
eq(Topbar.icon_name("/x", "/", function() return false end), nil, "no such file: no icon")
local f = io.open("../icons/clock.svg", "rb"); eq(f ~= nil, true, "the icon is there"); if f then f:close() end

print(("%d passed, %d failed"):format(pass, fail)); os.exit(fail == 0 and 0 or 1)
