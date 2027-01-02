--[[
The clock's icon in KOReader's top bar: its menu as a tab of its own, in the file
browser and in a book.

KOReader builds and sorts its menu first, with Desk clock in it as any plugin has
it. Then the entry moves out into a tab. So a menu the user arranged stays as it
is, other plugins find the entry as before, and whenever the icon isn't wanted or
can't be had, Desk clock simply stays where KOReader put it.

    Topbar.attach(menu, wanted, icon)   menu: KOReader's (ui.menu); wanted() -> true for the icon;
                                        icon() -> its name, or nil
    Topbar.update(menu)                 after a change: counts when the menu opens next (KOReader
                                        builds it only once for each view, so the entry is moved)
    Topbar.icon_name(plugin_dir, cwd, exists) -> the name KOReader finds icons/clock.svg by, or nil
]]
local Topbar = { DIR = (debug.getinfo(1, "S").source or ""):match("^@(.*)/[^/]*$") or "plugins/deskclock.koplugin" }

local ID = "deskclock"

-- Takes the entry out of the menu, wherever it is: { entry, list and place it was in }.
-- The line under it goes to the one above.
local function take(list)
    for i, it in ipairs(list) do
        if it.id == ID then
            if not it.sub_item_table then return nil end
            table.remove(list, i)
            local above = it.separator and list[i - 1]
            if above and above.separator then above = nil end
            if above then above.separator = true end
            return { entry = it, list = list, place = i, above = above }
        end
        local found = it.sub_item_table and take(it.sub_item_table)
        if found then return found end
    end
end

local function put_back(from)
    if from.above then from.above.separator = nil end
    table.insert(from.list, math.min(from.place, #from.list + 1), from.entry)
end

-- Brings KOReader's finished menu in line with what is wanted now. The list of tabs is
-- a new one each time: a menu that is open keeps the one it was drawn with.
function Topbar.update(menu)
    local bar = menu and menu.deskclock_topbar
    if not bar or not menu.tab_item_table then return end
    local name = bar.wanted() and bar.icon() or nil
    local tabs, has = {}, false
    for _, tab in ipairs(menu.tab_item_table) do
        if tab.id ~= ID then tabs[#tabs + 1] = tab else has = true end
    end
    if has == (name ~= nil) then return end
    if has then
        put_back(bar.from)
    else
        local from
        for _, tab in ipairs(tabs) do from = from or take(tab) end
        if not from then return end
        bar.from = from
        local own = from.entry.sub_item_table
        own.id, own.icon = ID, name
        table.insert(tabs, math.max(#tabs, 1), own)   -- the main menu stays last
    end
    menu.tab_item_table = tabs
end

function Topbar.attach(menu, wanted, icon)
    if not menu or type(menu.setUpdateItemTable) ~= "function" or menu.deskclock_topbar then return end
    menu.deskclock_topbar = { wanted = wanted, icon = icon }
    local own = rawget(menu, "setUpdateItemTable")
    menu.setUpdateItemTable = function(m, ...)
        -- The class is asked each time: another plugin may change it later.
        local build = own or getmetatable(m).__index.setUpdateItemTable
        build(m, ...)
        Topbar.update(m)
    end
end

-- KOReader takes icons by name, from its own folders. This name leads from there up to
-- the root and down to the plugin, so nothing has to be copied into KOReader.
function Topbar.icon_name(plugin_dir, cwd, exists)
    local dir = plugin_dir:sub(1, 1) == "/" and plugin_dir or cwd:gsub("/$", "") .. "/" .. plugin_dir
    local name = ("../"):rep(20) .. dir:gsub("^/+", "") .. "/icons/clock"
    return exists("resources/icons/mdlight/" .. name .. ".svg") and name or nil
end

return Topbar
