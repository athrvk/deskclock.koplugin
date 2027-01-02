--[[
My day: the menu "TRMNL": Connect or Disconnect, Show TRMNL screen, and under Advanced
a key typed by hand, the server, the plugin with the list, and the upright screen: a
second device on the same server, for the Kindle upright. The steps of connecting are
in deskclock_pair, the requests and the account file in deskclock_net. Nothing is
replaced before the new key has worked, and no key or plan address is ever shown again.
(The upright screen replaces nothing: its key is saved as soon as it comes, because some
servers give it only once. It goes again if the server then refuses it.)

    local c = Connect.new(host)
    c:menu{ title = function, screen =, more = } -> the entry for the menu. screen: the
                  one that switches the TRMNL screen; more: a list of others to go with it
    c:drop()      stop connecting: the clock starts, the Kindle goes to sleep, ...
    c:busy()

    host: settings(), save(settings), account() -> account | nil, reason,
        account_path(), decode(json), picture = where today's is, upright_picture = the
        same for the Kindle upright (see Net.upright), new_picture = one not yet put in its
        place (see Net.as_drawn), plan() -> the plan | nil,
        has_box(path, turn, up) -> does that picture have a place for the clock (up: as it
            shows upright, never turned), upright() -> does the Kindle stand upright,
        before() = stop "Sync with TRMNL",
        with_wifi(go) = go() once the Kindle is connected, or say why not
]]

local UIManager = require("ui/uimanager")
local _ = require("gettext")
local T = require("ffi/util").template

local Checks = require("deskclock_checks")
local Net = require("deskclock_net")
local Pair = require("deskclock_pair")
local Plan = require("deskclock_plan")

local M = {}
M.__index = M

function M.new(host) return setmetatable({ host = host }, M) end

local function say(text) UIManager:show(require("ui/widget/infomessage"):new{ text = text }) end
local function refresh(menu) if menu then menu:updateItems() end end

-- The server to connect to: the one picked in the menu, or the one in use.
function M:server()
    local s = self.host.settings().trmnl_server
    if type(s) == "string" and Net.server_address(s) == s then return s end
    local account = self.host.account()
    return account and account.server or Net.SERVER
end

-- An account file that can't be used: what is wrong with it.
function M:mistake()
    local account, why, unreadable = self.host.account()
    local f = not account and io.open(self.host.account_path(), "rb")
    if not f then return nil end
    f:close()
    return why, unreadable
end

-- ---------------------------------------------------------------- connecting

function M:busy() return self.pair ~= nil end

function M:drop()
    local pair, box = self.pair, self.box
    self.pair, self.box, self.if_closed = nil, nil, nil
    if pair then
        pair:stop()
        os.remove(self.host.picture .. ".test")
    end
    if box then UIManager:close(box) end
end

-- The user closed the box.
function M:closed()
    local after = self.if_closed
    self:drop()
    if after then UIManager:nextTick(after) end
end

-- Calls go(), after a question if that would replace something.
function M:replace(go)
    local account, text = self.host.account(), nil
    local wrong, unreadable = self:mistake()
    if unreadable then
        text = T(_("The account file can't be read: %1.\n\nConnect, and write it anew? Anything else in it, such as a plugin's address, is lost: write that down first."), wrong)
    elseif wrong then
        text = T(_("The account file has a mistake: %1.\n\nConnect, and write it anew? What is right in it stays."), wrong)
    elseif account and account.server then
        local old, new = Net.host(account.server), Net.host(self:server())
        text = Net.same_server(account.server, self:server()) and T(_("The clock is connected to %1 already. Connect again?"), old)
            or T(_("The clock is connected to %1. Connect to %2 instead?"), old, new)
    else
        return go()
    end
    UIManager:show(require("ui/widget/confirmbox"):new{
        text = text .. "\n\n" .. _("Until that has worked, nothing changes."),
        ok_text = _("Connect"), ok_callback = go,
    })
end

-- What the box says while there's no key yet. why: not just an unknown Kindle.
-- up: the address of the upright screen's device, if that is what we connect.
local function waiting_text(server, why, up)
    local host, address = Net.host(server), up or Net.own_address()
    if why then
        return T(up and _("No luck yet with %1: %2.\n\nThe address for upright:\n%3\n\nTrying again for a few minutes.")
            or _("No luck yet with %1: %2.\n\nThis Kindle's address:\n%3\n\nTrying again for a few minutes."), host, why, address)
    end
    if up then
        return T(Net.official(server)
            and _("On %1, open a second device (not the one you have here), then Developer Perks, and enter this address:\n\n%2\n\nLeave this open. The clock asks every 10 seconds and connects by itself. It gives up after 5 minutes.")
            or _("On %1, let new devices join. In LaraPaper that's Permit Auto-Join.\n\nThe address for upright:\n%2\n\nLeave this open. The clock asks every 10 seconds and connects by itself. It gives up after 5 minutes."),
            host, address)
    end
    return T(Net.official(server)
        and _("On %1, open your device, then Developer Perks, and enter this Kindle's address:\n\n%2\n\nLeave this open. The clock asks every 10 seconds and connects by itself. It gives up after 5 minutes.")
        or _("On %1, let new devices join. In LaraPaper that's Permit Auto-Join.\n\nThis Kindle's address:\n%2\n\nLeave this open. The clock asks every 10 seconds and connects by itself. It gives up after 5 minutes."),
        host, address)
end

-- no_typing: a key was typed already, or it would be the wrong device's.
function M:show_box(menu, server, no_typing)
    local row = { { text = _("Cancel"), callback = function() self:closed() end } }
    if not no_typing then
        table.insert(row, 1, { text = _("Type the key instead"), callback = function() self:drop(); self:type_key(menu, true) end })
    end
    local box = require("ui/widget/buttondialog"):new{
        title = T(_("Connecting to %1…"), Net.host(server)), buttons = { row } }
    local close = box.onCloseWidget
    box.onCloseWidget = function(...)   -- closed in any way: stop
        if self.box == box then self.box = nil; self:closed() end
        if close then return close(...) end
    end
    self.box = box
    UIManager:show(box)
end

-- key: one somebody typed; nil: ask the server for one. up: connect the upright
-- screen instead: { server =, address = the one that device has }.
function M:begin(menu, key, up)
    self:drop()
    self.host.before()
    local server, old, test = up and up.server or self:server(), self.host.account() or {}, self.host.picture .. ".test"
    -- Connect is for this Kindle's own address, whatever the file says.
    -- turn 0 is a promise about the old server's pictures: not for another one.
    local turn = old.turn == 0 and not (old.server and Net.same_server(old.server, server)) and 90 or old.turn or 90
    local draft = { server = server, turn = turn, id = up and up.address or key and old.id or nil }
    local pair, saved
    local function step() pair:step() end
    local env = Net.env(draft, { picture_path = test,
        schedule = function(s) UIManager:scheduleIn(s, step) end,
        unschedule = function() UIManager:unschedule(step) end })
    pair = Pair.new({
        now = env.now, poll = env.poll, kill = env.kill, schedule = env.schedule, unschedule = env.unschedule,
        spawn = function(what, k) draft.key = k; return env.spawn(what) end,
    }, {
        waiting = function(why) if self.box then self.box:setTitle(waiting_text(server, why, up and up.address)) end end,
        key = up and function(k)
            local ok, why = self:save_upright(draft, k)
            saved = ok
            if ok then self.if_closed = function() say(self:upright_text(server, {})); refresh(menu) end end
            return ok, why
        end or nil,
        accepted = function(k, answer)
            if up then return self:upright_answer(answer) end
            return self:accepted(draft, k, not key, answer)
        end,
        done = function(r)
            self:drop()
            if saved and r.bad_key and self:unsave_upright(draft) then saved = false end
            say(saved and self:upright_text(server, r) or r.ok and self:connected_text(server, r)
                or up and r.no_key and T(_("%1 didn't connect the upright screen. If it lists an old one for this Kindle, delete that there and try again."), Net.host(server))
                or up and r.bad_key and T(_("%1 didn't connect the upright screen. Nothing was changed."), Net.host(server))
                or T(_("Couldn't connect to %1: %2.\n\nNothing was changed."), Net.host(server), r.why))
            refresh(menu)
        end,
    })
    self:show_box(menu, server, key ~= nil or up ~= nil)
    self.pair = pair
    pair:begin(key)
end

-- The picture that came with a new key is today's: put it in its place.
-- up: the one for the Kindle upright.
function M:keep_picture(s, up, answer, now, turn)
    local host = self.host
    local path = up and host.upright_picture or host.picture
    if not os.rename(host.picture .. ".test", path) then return end
    s[up and "myday_upright_picture" or "myday_picture"] = Plan.day_of(now)
    s[up and "myday_upright_picture_is" or "myday_picture_is"] = { name = answer.body, bytes = answer.bytes }
    local ok, box = pcall(host.has_box, path, turn, up)
    self.box_found, self.box_up = ok and box == true, up
end

-- The server took the key: from here on it's the one in use. The first time,
-- this switches the TRMNL screen on. It shows only once its picture has a place
-- for the clock.
function M:accepted(draft, key, paired, answer)
    local host, now = self.host, os.time()
    self.list_was_on = nil
    local ok, why = Net.change_account(host.account_path(), host.decode, function(t)
        -- The upright entry's key is the old server's: it never goes to another one.
        -- So is turn 0: it says how that server draws.
        local old = type(t.server) == "string" and t.server:gsub("/+$", "") or nil
        local same = old and Net.same_server(old, draft.server)
        if not same then
            t.upright_key, t.upright_id = nil, nil
            if t.turn == 0 then t.turn = nil end
        end
        -- And so is a list from a plugin there. If it's the same server written another way,
        -- a list we made from the plugin's ID gets the new way, too; an address typed whole
        -- stays as it is. One at any other address is the user's own.
        local plugin = old and t.plan and Net.plugin_path(t.plan, old)
        if plugin and not same then t.plan, self.list_was_on = nil, old
        elseif plugin and t.plan == old .. plugin then t.plan = draft.server .. plugin end
        t.server, t.key, t.paired = draft.server, key, paired or nil
        if paired then t.id = nil end
    end)
    if not ok then return false, why end
    local s = host.settings()
    s.trmnl_server = nil
    s.myday_picture, s.myday_picture_is, s.myday_unsent = nil, nil, nil   -- those were the old one's
    s.myday_upright_picture, s.myday_upright_picture_is = nil, nil
    self.box_found, self.box_up = nil, nil
    if answer.ok then
        s.myday_checks = Checks.ended(s.myday_checks, now, true)
        -- One entry drawn either way (turn 0): the picture's shape says which way it is for.
        local account, test = host.account(), host.picture .. ".test"
        local up = false
        if account and Net.as_drawn(account) and not Net.upright(account) and host.upright_picture then
            local w, h = Net.picture_size(test)
            up = w ~= nil and (h > w or w == h and host.upright() == true)
        end
        self:keep_picture(s, up, answer, now, draft.turn)
    end
    -- On: a picture without a place for the clock is never shown, so it can't hide the clock.
    if s.trmnl_on == nil then s.trmnl_on = true end
    host.save(s)
    return true
end

-- The server gave a key for the upright screen: only that one's key and id are new.
-- Saved before it is tried: a server that gives it only once would leave us without.
function M:save_upright(draft, key)
    local host, wrong = self.host, nil
    local ok, why = Net.change_account(host.account_path(), host.decode, function(t)
        if type(t.server) ~= "string" or t.server:gsub("/+$", "") ~= draft.server then
            wrong = _("the clock isn't connected to it any more")
        elseif t.key == key then   -- no second device: the account would leave it out
            wrong = _("it doesn't tell the upright screen from the first one")
        end
        if wrong then return false end
        t.upright_key, t.upright_id = key, draft.id
    end)
    if not ok or wrong then return false, wrong or why end
    local s = host.settings()
    s.myday_upright_picture, s.myday_upright_picture_is = nil, nil   -- those were another device's
    self.box_found, self.box_up = nil, nil
    host.save(s)
    return true
end

-- The server refused that key at once: it is no use keeping. True if it's gone.
function M:unsave_upright(draft)
    return (Net.change_account(self.host.account_path(), self.host.decode, function(t)
        if t.upright_key ~= draft.key then return false end
        t.upright_key, t.upright_id = nil, nil
    end))
end

-- Its first picture, or why there is none.
function M:upright_answer(answer)
    if not answer.ok then return true end
    local s, now = self.host.settings(), os.time()
    -- As in "Sync with TRMNL": with a list, a picture alone is no sync.
    if not (self.host.account() or {}).plan then s.myday_checks = Checks.ended(s.myday_checks, now, true) end
    self:keep_picture(s, true, answer, now)
    self.host.save(s)
    return true
end

-- What to say when the server has no screen for this Kindle yet.
-- checking: said by "Sync with TRMNL" itself, so it doesn't ask for one.
function M.no_screen(server, checking)
    local text = checking and _("%1 has no screen for this Kindle yet. Add one to its playlist there.")
        or _("%1 has no screen for this Kindle yet. Add one to its playlist there, then tap Sync with TRMNL.")
    return T(text, Net.host(server))
end

function M:connected_text(server, r)
    local on, plan, box = self.host.settings().trmnl_on == true, self.host.plan(), self.box_found
    local whole = box == false and self.host.settings().trmnl_whole == true   -- shows all the same, in place of the clock
    local lines = { T(_("Connected to %1."), Net.host(server)) }
    if not r.picture then lines[#lines + 1] = r.no_screen and M.no_screen(server) or T(_("It has no screen for you yet: %1."), r.picture_why) end
    if self.list_was_on then lines[#lines + 1] = T(_("Your list was on %1. Set the Plugin ID again, under Advanced."), Net.host(self.list_was_on)) end
    local grid = plan and Plan.sets_grid(plan, os.time())
    lines[#lines + 1] = box == false and not whole and (on and not grid and _("Your TRMNL screen has no place for the clock yet, so you see only the clock. It shows by itself once it has one.")
            or _("Your TRMNL screen has no place for the clock yet, so you see only the clock."))
        or grid and _("Your list says when the TRMNL screen shows.")
        or on and box and _("Your TRMNL screen shows all day, with the clock in it. At night you see only the clock.")
        or on and whole and _("Your TRMNL screen shows all day, in place of the clock: press the power button to see the clock. At night you see only the clock.")
        or box and _("Your TRMNL screen has a place for the clock. To see it, tap Show TRMNL screen.")
        or whole and _("To see your TRMNL screen, tap Show TRMNL screen.")
        or nil
    local account = self.host.account()
    if (box or whole) and not (account and account.upright_key) and (self.host.upright() == true) ~= (self.box_up == true) then
        lines[#lines + 1] = self.box_up and _("It shows with the Kindle upright.") or _("It shows with the Kindle on its side.")
    end
    return table.concat(lines, "\n\n")
end

function M:upright_text(server, r)
    local on, plan = self.host.settings().trmnl_on == true, self.host.plan()
    local whole = self.box_found == false and self.host.settings().trmnl_whole == true
    local off = not on and not (plan and Plan.sets_grid(plan, os.time()))   -- then no check gets one either
    local lines = { T(_("Connected to %1 for upright."), Net.host(server)) }
    if not r.picture then
        lines[2] = r.no_screen and _("It has no upright screen yet. Add one to that device's playlist there.")
            or off and _("Its screen didn't come yet. To see your TRMNL screen, tap Show TRMNL screen.")
            or _("Its screen didn't come yet. The clock asks again at its next check with the Kindle upright.")
    elseif self.box_found == false and not whole then
        lines[2] = _("That screen has no place for the clock yet, so upright you see only the clock.")
    elseif (self.box_found or whole) and off then
        lines[2] = _("To see your TRMNL screen, tap Show TRMNL screen.")
    elseif (self.box_found or whole) and self.host.upright() ~= true then
        lines[2] = _("It shows with the Kindle upright.")
    end
    return table.concat(lines, "\n\n")
end

function M:connect(menu)
    self.host.with_wifi(function()
        if not Net.own_address() then return say(_("The Kindle's Wi-Fi address can't be read.")) end
        self:replace(function() self:begin(menu) end)
    end)
end

-- The upright screen: connect it, or remove the one there is.
function M:upright_screen(menu)
    local account = self.host.account()
    if not (account and account.server) then return end
    if account.upright_key then return self:remove_upright(menu, account) end
    self.host.with_wifi(function()   -- this can take a while: is it still the same connection?
        local now = self.host.account() or {}
        if now.server ~= account.server or now.key ~= account.key or now.upright_key then
            return say(_("The clock's connection changed meanwhile, so nothing was sent."))
        end
        local own = Net.own_address() or ""
        local address = Net.upright_address(account.id or own) or Net.upright_address(own)
        if not address then return say(_("The Kindle's Wi-Fi address can't be read.")) end
        self:begin(menu, nil, { server = account.server, address = address })
    end)
end

function M:remove_upright(menu, account)
    UIManager:show(require("ui/widget/confirmbox"):new{
        text = T(_("Remove the upright screen?\n\nIts device stays on %1."), Net.host(account.server)),
        ok_text = _("Remove"),
        ok_callback = function()
            self.host.before()
            local ok, why = Net.change_account(self.host.account_path(), self.host.decode, function(t) t.upright_key, t.upright_id = nil, nil end)
            if not ok then return say(T(_("That didn't work: %1."), why)) end
            local s = self.host.settings()
            self:forget_upright(s)
            self.host.save(s)
            refresh(menu)
        end,
    })
end

function M:forget_upright(s)
    s.myday_upright_picture, s.myday_upright_picture_is = nil, nil
    if self.host.upright_picture then os.remove(self.host.upright_picture) end
end

-- ---------------------------------------------------------------- what is typed in

-- o: title, text, input, hidden, button, check(text) -> value | nil, what's wrong.
-- The keyboard stays until the text is right; then use(value).
local function ask(o, use)
    local dialog
    local function close() UIManager:close(dialog) end
    dialog = require("ui/widget/inputdialog"):new{
        title = o.title, description = o.text, input = o.input, text_type = o.hidden and "password" or nil,
        buttons = { {
            { text = _("Cancel"), id = "close", callback = close },
            { text = o.button, is_enter_default = true, callback = function()
                local value, wrong = o.check(dialog:getInputText())
                if not value then return say(wrong) end
                close()
                use(value)
            end },
        } },
    }
    UIManager:show(dialog)
    dialog:onShowKeyboard()
end

-- asked: the question about replacing something has been answered.
function M:type_key(menu, asked)
    local function go()
        ask({ title = _("Type the key"), button = _("Connect"), hidden = true,
            text = T(_("The API key of your device on %1. It's one long word."), Net.host(self:server())),
            check = function(text)
                local key = text:match("^%s*(.-)%s*$")
                if Net.is_key(key) then return key end
                return nil, _("That isn't a key: it's one word, without spaces.")
            end,
        }, function(key) self:begin(menu, key) end)
    end
    self.host.with_wifi(function() if asked then go() else self:replace(go) end end)
end

function M:type_server(menu)
    ask({ title = _("Server"), button = _("Save"), input = self:server(), check = Net.server_address,
        text = _("Change this only if you use your own TRMNL server. Empty means trmnl.com."),
    }, function(address)
        local s, account = self.host.settings(), self.host.account()
        local used = account and account.server
        s.trmnl_server = address ~= (used or Net.SERVER) and address or nil
        self.host.save(s)
        -- The key belongs to the old server: never send it to another one.
        if used and used ~= address then say(T(_("Tap Connect to use it. Until then the clock stays with %1."), Net.host(used))) end
        refresh(menu)
    end)
end

function M:type_plan(menu)
    local wrong = self:mistake()
    if wrong then return say(T(_("The account file has a mistake: %1."), wrong)) end
    local old = (self.host.account() or {}).plan
    ask({ title = _("Plugin ID"), button = _("Save"),
        text = _("Only if the list for what's next comes from a TRMNL plugin: the plugin's ID, or its whole address.")
            .. (old and " " .. _("One is set. To remove it, save it empty.") or ""),
        check = function(text) return Net.plan_address(text, self:server()) end,
    }, function(address)
        if address ~= "" or old then
            local ok, why = Net.change_account(self.host.account_path(), self.host.decode, function(t)
                t.plan = address ~= "" and address or nil
            end)
            if not ok then say(T(_("That didn't work: %1."), why)) end
        end
        refresh(menu)
    end)
end

function M:disconnect(menu)
    local account = self.host.account()
    if not (account and account.server) then return end
    UIManager:show(require("ui/widget/confirmbox"):new{
        text = T(_("Disconnect from %1?\n\nThe clock forgets its key and today's screen. What's next stays."), Net.host(account.server)),
        ok_text = _("Disconnect"),
        ok_callback = function()
            self.host.before()
            local ok, why = Net.change_account(self.host.account_path(), self.host.decode, function(t) t.server, t.key = nil, nil end)
            if not ok then return say(T(_("That didn't work: %1."), why)) end
            local s = self.host.settings()
            s.trmnl_server = account.server ~= Net.SERVER and account.server or nil
            s.myday_picture, s.myday_picture_is, s.myday_unsent = nil, nil, nil
            self:forget_upright(s)
            self.host.save(s)
            os.remove(self.host.picture)
            if self.host.new_picture then os.remove(self.host.new_picture) end
            refresh(menu)
        end,
    })
end

-- ---------------------------------------------------------------- the menu

function M:menu(o)
    local function account() return self.host.account() or {} end
    -- Another server was typed: that one has to be connected first.
    local function connected() local used = account().server; return used ~= nil and used == self:server() end
    local items = {
        {
            text_func = function() return connected() and _("Disconnect") or _("Connect") end,
            keep_menu_open = true,
            callback = function(menu) if connected() then self:disconnect(menu) else self:connect(menu) end end,
            help_text = _("Shows your TRMNL screen on the clock. The clock asks the server for a key with this Kindle's Wi-Fi address. If the server doesn't know it yet, you see what to do there."),
        },
        o.screen,
    }
    for _, it in ipairs(o.more) do items[#items + 1] = it end
    items[#items + 1] = {
        text = _("Advanced"),
        sub_item_table = {
            {
                text = _("Type the API key"), keep_menu_open = true, callback = function(menu) self:type_key(menu) end,
                help_text = _("If you have the API key of your device at hand."),
            },
            {
                text_func = function() return T(_("Server: %1"), Net.host(self:server())) end,
                help_text = _("For your own TRMNL server, such as LaraPaper."),
                keep_menu_open = true, callback = function(menu) self:type_server(menu) end,
            },
            {
                text_func = function() return account().plan and _("Plugin ID: set") or _("Plugin ID: none") end,
                help_text = _("For what's next: the TRMNL plugin that holds the list of your day. The README shows how to make one."),
                keep_menu_open = true, callback = function(menu) self:type_plan(menu) end,
            },
            {
                text_func = function() return account().upright_key and _("Upright screen: set") or _("Upright screen: none") end,
                help_text = _("For a Kindle that stands upright: a second device on the same server, with screens drawn upright. Without it, you see only the clock."),
                enabled_func = connected,
                keep_menu_open = true, callback = function(menu) self:upright_screen(menu) end,
            },
        },
    }
    return {
        text_func = o.title,
        help_text = _("Your TRMNL screen on the clock, from trmnl.com or your own server. And what's next: the next thing in your day under the clock, and reminders."),
        sub_item_table = items,
    }
end

return M
