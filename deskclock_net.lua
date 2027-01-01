--[[
My day: the real device behind deskclock_online and deskclock_pair. The account
file, the plan's text, and the downloads, which run in a child process so the
screen never freezes.

The addresses, the key and the device id are never logged, shown or returned:
every reason here is a fixed phrase, also for errors that come out of a library
(those can quote an address or the reply).

    Net.account(path, decode)        -> { plan, server, key, id, turn, log, paired } | nil, reason
        it has a plan, or a server with its key, or both. paired: Connect set it up,
        so a key the server forgot may be replaced by a new one
    Net.upright(account)             -> the account for pictures of the Kindle upright | nil
    Net.as_drawn(account)            -> true if pictures are never turned (turn 0): then,
        with one entry, a picture's shape says which way up it is for
    Net.picture_size(path)           -> width, height of the PNG at path | nil
    Net.change_account(path, decode, change) -> true | nil, reason
        change(t) edits the file's values, or returns false to leave it alone; nothing
        is written that account() refuses
    Net.env(account, opts)           -> env for deskclock_online
        opts: picture_path, schedule(seconds), unschedule(),
              unsent() -> failures the server hasn't heard of (see deskclock_status)
              have(name) -> { name, bytes, path = where it is (default picture_path) }
                  of the picture we have by that name, or nil
              account_path: where a new key is saved (see renew)
    Net.fetch(account, what, opts, result) -> answer; blocks, so run it in a child
        what: "plan", "picture", "status" or "setup" (which key does this Kindle get?)
    Net.plan_text(body, decode)      -> the plan as JSON | nil, reason
    Net.setup_reply, Net.display_reply: what the server's answers mean
    Net.server_address(text), Net.plan_address(text, server) -> address | nil, reason
    Net.same_server(a, b)            -> true if two addresses differ only in how they are written
    Net.plugin_path(plan, server)    -> "/api/custom_plugins/..." if the plan is a plugin there | nil
    Net.own_address()                -> the Kindle's Wi-Fi address | nil
    Net.upright_address(address)     -> the one the entry for upright asks with | nil

An answer is { ok = true, body =, bytes =, same = the picture we had already } or
{ ok = false, why = }, also with: unknown = the server doesn't know this device;
accepted = it knows the key; wait = it asks for a pause; final = no use trying again;
no_key = it answered a question for a key without one we can use;
no_screen = it knows the key, but has no screen for this device yet (no picture
link, or its setup picture, a BMP).
]]

-- KOReader's modules are loaded where they're used, so the first half runs in
-- the PC tests.
local Status = require("deskclock_status")

local M = {}

M.MAX_PLAN = 32 * 1024           -- bytes; must fit a pipe's buffer (64 kB)
M.MAX_PICTURE = 2 * 1024 * 1024
M.MAX_DEPTH = 10                 -- objects inside each other
M.MAX_HOPS = 3                   -- redirects
M.TIMEOUT = { plan = 10, picture = 20, status = 5, setup = 10 }   -- seconds without a byte; a server may need 10 s to draw
M.CHILD_MAX = 60                 -- a download never outlives this, even if KOReader is gone
M.AGENT = "deskclock"
M.SERVER = "https://trmnl.com"
M.WLAN = "/sys/class/net/wlan0/address"

-- ---------------------------------------------------------------- account

-- Also keeps line breaks out, which could smuggle in a request header.
local function is_address(v)
    return type(v) == "string" and v:find("^https?://[^/?#]") ~= nil and not v:find("[%s%c]")
end
local function is_line(v) return type(v) == "string" and v ~= "" and not v:find("%c") end
local function is_boolean(v) return type(v) == "boolean" end

-- The file's names, in the order they are checked and written.
local ACCOUNT = {
    { "plan", is_address, "an http or https address" }, { "server", is_address, "an http or https address" },
    { "key", is_line, "one line of text" }, { "id", is_line, "one line of text" },
    { "paired", is_boolean, "true or false" }, { "log", is_boolean, "true or false" },
    -- 0: the server draws each picture the way it shows, so none is ever turned.
    { "turn", function(v) return v == 0 or v == 90 or v == 270 end, "0, 90 or 270" },
    -- A second entry on the server, for the Kindle upright.
    { "upright_key", is_line, "one line of text" }, { "upright_id", is_line, "one line of text" },
}

local function read_account(path, decode)
    local f = io.open(path, "rb")
    if not f then return nil, "there is no account file" end
    local s = f:read(8193) or ""
    f:close()
    if #s > 8192 then return nil, "the account file is too big", "unreadable" end
    local ok, t = pcall(decode, s)
    if not ok or type(t) ~= "table" then return nil, "the account file is not valid JSON", "unreadable" end
    return t
end

function M.account(path, decode)
    local t, why, unreadable = read_account(path, decode)
    if not t then return nil, why, unreadable end
    local known = {}
    for _, rule in ipairs(ACCOUNT) do known[rule[1]] = true end
    for k in pairs(t) do
        if not known[k] then
            -- Someone may have pasted an address or a key here: only show a plain word.
            local word = type(k) == "string" and #k <= 16 and k:match("^[%a_]+$")
            return nil, "the account file has an unknown name" .. (word and ' "' .. word .. '"' or "")
        end
    end
    for _, rule in ipairs(ACCOUNT) do
        local name, fits, what = unpack(rule)
        if t[name] ~= nil and not fits(t[name]) then return nil, ("account: %s must be %s"):format(name, what) end
    end
    if t.server and not t.key then return nil, "account: server needs a key" end
    for _, name in ipairs({ "key", "log", "paired" }) do
        if t[name] and not t.server then return nil, ("account: %s needs a server"):format(name) end
    end
    if t.upright_key and not (t.server and t.key) then return nil, "account: upright_key needs a server and its key" end
    if t.upright_id and not t.upright_key then return nil, "account: upright_id needs an upright_key" end
    if not t.plan and not t.server then return nil, "account: it needs a plan, or a server and its key" end
    -- The main key twice is no second entry: it is left out, not refused.
    local up = t.upright_key ~= t.key and t.upright_key or nil
    return { plan = t.plan, server = t.server and t.server:gsub("/+$", "") or nil, key = t.key, id = t.id, turn = t.turn or 90, log = t.log or false, paired = t.paired or false,
        upright_key = up, upright_id = up and t.upright_id }
end

-- The account for pictures of the Kindle upright: the second entry's key and id.
-- Not paired, so it never asks for a new key nor writes the file. nil without one.
function M.upright(account)
    if not account.upright_key or account.upright_key == account.key then return nil end
    return { server = account.server, key = account.upright_key, id = account.upright_id or account.id, turn = account.turn, paired = false }
end

-- The server draws each picture the way it shows: never turn one.
function M.as_drawn(account) return account ~= nil and account.turn == 0 end

-- Width and height from a PNG's header, or nil.
function M.picture_size(path)
    local f = io.open(path, "rb")
    if not f then return nil end
    local head = f:read(24)
    f:close()
    if not head or #head < 24 or head:sub(1, 8) ~= "\137PNG\r\n\26\n" or head:sub(13, 16) ~= "IHDR" then return nil end
    local function u32(i) local a, b, c, d = head:byte(i, i + 3); return ((a * 256 + b) * 256 + c) * 256 + d end
    local w, h = u32(17), u32(21)
    if w == 0 or h == 0 then return nil end
    return w, h
end

-- ---------------------------------------------------------------- what is typed in

local function trim(s) return (s:gsub("^%s+", ""):gsub("%s+$", "")) end

-- Empty: the official server. A name or a password in it would show in the menu.
function M.server_address(text)
    local s = trim(text):gsub("/+$", ""):gsub("^%a+:", string.lower)
    if s == "" then return M.SERVER end
    if is_address(s) and not s:find("[?#@]") then return s end
    return nil, "The server must be an address that starts with http:// or https://"
end

-- The plugin's ID, or its whole address. Empty stays empty: no plan.
function M.plan_address(text, server)
    local s = trim(text)
    if s == "" or is_address(s) then return s end
    if s:find("^[%w_-]+$") then return server .. "/api/custom_plugins/" .. s end
    return nil, "Type the plugin's ID, or its whole address, starting with http:// or https://"
end

-- For the screen: just the name of the server.
function M.host(server) return (server:match("^%a+://([^/?#]*)"):gsub("^.*@", "")) end

-- The same host and port: http or https, capitals and a port that goes without saying
-- make no other server.
function M.same_server(a, b)
    local function place(server)
        local usual = server:lower():find("^https:") and ":443$" or ":80$"
        return (M.host(server):lower():gsub(usual, ""))
    end
    return place(a) == place(b)
end

function M.plugin_path(plan, server)
    local base, rest = plan:match("^(.-)(/api/custom_plugins/.*)$")
    if not base or not base:find("^%a+://[^/?#]") or not M.same_server(base, server) then return nil end
    local function folder(address) return address:match("^%a+://[^/]*(.*)$") end
    return folder(base) == folder(server) and rest or nil
end

function M.official(server)
    local host = M.host(server):lower()
    return host == "trmnl.com" or host == "usetrmnl.com"
end

-- What goes into a request header unchanged.
function M.is_key(v) return type(v) == "string" and #v <= 200 and v:find("^[\33-\126]+$") ~= nil end

-- ---------------------------------------------------------------- the plan's text

-- error() with a table: something in the reply, not a bug in this code.
local function refuse(why) error({ reason = why }, 0) end

local function quote(s)
    return '"' .. s:gsub('[%c"\\]', function(c)
        if c == '"' or c == "\\" then return "\\" .. c end
        return ("\\u%04x"):format(c:byte())
    end) .. '"'
end

-- JSON with sorted keys. `null` is what the reader gives for a JSON null;
-- `name` and `parent` are the keys that lead here: an empty table doesn't say
-- whether it was a list, they do.
local function write(v, null, depth, name, parent)
    local kind = type(v)
    if kind == "string" then return quote(v) end
    if kind == "boolean" then return tostring(v) end
    if kind == "number" then
        if v ~= v or v == math.huge or v == -math.huge then refuse("the plan has a number that is none") end
        return v % 1 == 0 and math.abs(v) < 1e15 and ("%d"):format(v) or ("%.14g"):format(v)
    end
    if kind ~= "table" then refuse("the plan has something that doesn't belong in JSON") end
    if depth > M.MAX_DEPTH then refuse("the plan is nested too deeply") end
    if next(v) == nil then
        return (name == "items" or name == "dates" or parent == "dates") and "{}" or "[]"
    end
    local out, keys, count = {}, {}, 0
    for k in pairs(v) do
        count = count + 1
        if type(k) == "string" then keys[#keys + 1] = k end
    end
    if #keys == 0 and #v == count then
        for i = 1, count do
            if v[i] == null then refuse("the plan has a null in a list") end
            out[i] = write(v[i], null, depth + 1)
        end
        return "[" .. table.concat(out, ",") .. "]"
    end
    if #keys < count then refuse("the plan has a list with names in it") end
    table.sort(keys)
    for _, k in ipairs(keys) do
        -- null is how a key is deleted: TRMNL's deep_merge can't remove one.
        if v[k] ~= null then out[#out + 1] = quote(k) .. ":" .. write(v[k], null, depth + 1, k, name) end
    end
    return "{" .. table.concat(out, ",") .. "}"
end

local function plan_text(body, decode)
    local function read(s, what)
        local ok, t = pcall(decode, s)
        if not ok or t == nil then refuse(what .. " is not valid JSON") end
        return t
    end
    local null = read("null", "null")
    local reply = read(body, "the reply")
    if type(reply) ~= "table" or reply.merge_variables == nil then refuse("the reply has no plan in it") end
    local plan = reply.merge_variables
    if type(plan) == "table" and plan.plan ~= nil then plan = plan.plan end
    if type(plan) == "string" and plan:find("%S") then plan = read(plan, "the plan")
    elseif type(plan) == "string" then plan = null end
    if plan ~= null and type(plan) ~= "table" then refuse("the plan is not an object") end
    local text = (plan == null or next(plan) == nil) and "{}" or write(plan, null, 1)
    if text == "{}" then refuse("the server has no plan yet") end
    if text:sub(1, 1) == "[" then refuse("the plan is not an object") end
    return text
end

function M.plan_text(body, decode)
    local ok, res = pcall(plan_text, body, decode)
    if ok then return res end
    return nil, type(res) == "table" and res.reason or "the plan can't be read"
end

-- ---------------------------------------------------------------- the server's answers

-- `code` is the HTTP code or what the library said, `why` our words for it.
-- Nothing from the reply but the key itself ever gets out of here.
local function decoded(body, decode)
    local ok, t = pcall(decode, body)
    return ok and type(t) == "table" and t or nil
end

-- GET /api/setup: { ok = true, body = key }, or why not.
function M.setup_reply(body, why, code, decode)
    local function no(text, flag) return { ok = false, why = text, [flag or "ok"] = flag ~= nil } end
    local t = body and decoded(body, decode)
    if body and not t then return no("the reply is not what a TRMNL server sends", "final") end
    if t then code = tonumber(t.status) or M.is_key(t.api_key) and code end   -- some servers leave the status out
    if code == 404 then return no("the server doesn't know this Kindle yet", "unknown") end
    if code == 429 then return no("the server asks us to wait a little", "wait") end
    if not body then
        if type(code) ~= "number" or code == 408 or code >= 500 then return no(why) end
        if code >= 300 and code < 400 then return no("the server sends us to another address (a redirect). Enter that one under Server", "final") end
        return no(why, "final")
    end
    if code == 200 then
        if M.is_key(t.api_key) then return { ok = true, body = t.api_key } end
        if type(t.api_key) ~= "string" or t.api_key == "" then   -- Terminus, for a device it knows
            local a = no("the server sent no key. Some servers show a key only once: copy it from the device's page there, and type it here", "final")
            a.no_key = true
            return a
        end
        local a = no("the server sent no usable key", "final")
        a.no_key = true
        return a
    end
    if code then return no("the server has a problem") end
    return no("the reply is not what a TRMNL server sends", "final")
end

-- GET /api/display: { accepted = true, link = the picture's, name = its name or
-- nil }, or why there is none. The link and the name are all we use from this
-- reply; it could also ask for a reset or new firmware.
function M.display_reply(body, why, code, decode)
    if not body then return { ok = false, why = why, unknown = code == 404 or nil } end
    local t = decoded(body, decode)
    if not t then return { ok = false, why = "the reply is not valid JSON" } end
    local link = type(t.image_url) == "string" and t.image_url ~= "" and t.image_url or nil
    if t.status ~= nil and tonumber(t.status) ~= 0 then
        -- 202: the device is known, but nobody has claimed it yet
        local accepted = (link or tonumber(t.status) == 202) and true or nil
        return { ok = false, why = "the server has no picture for this Kindle", unknown = not link or nil, accepted = accepted, no_screen = accepted }
    end
    if not link then return { ok = false, why = "the server sent no picture link", accepted = true, no_screen = true } end
    return { accepted = true, link = link, name = is_line(t.filename) and #t.filename <= 200 and t.filename or nil }
end

-- ---------------------------------------------------------------- downloads (in the child)

local function read_file(path)
    local f = io.open(path, "r")
    if not f then return nil end
    local s = f:read("*a")
    f:close()
    return s
end

-- A plain word for what LuaSocket and LuaSec say; their own text can name the host.
local function reason(code)
    if code == "timeout" or code == "wantread" or code == 408 then return "the server didn't answer in time" end
    if code == "too big" then return "the reply is too big" end
    if code == "closed" then return "the connection broke off" end
    if type(code) == "number" then return "the server said HTTP " .. code end
    return "the server can't be reached"
end

-- A socket that never takes more than `max` bytes at once. The sink below stops
-- a long reply, but a chunked one can come as one huge chunk, which LuaSocket
-- would first read into memory.
local function capped(create, max)
    return function()
        local c = create()
        return setmetatable({
            receive = function(_, n, ...)
                if type(n) == "number" and n > max then return nil, "too big" end
                return c:receive(n, ...)
            end,
        }, { __index = function(_, name) return function(_, ...) return c[name](c, ...) end end })
    end
end

-- GET one address, at most `max` bytes. Follows up to `hops` redirects itself,
-- so the limits above hold for each of them, and never from https to http.
-- With `post`, that text is sent instead of a GET. Returns the text, or nil,
-- why, and the HTTP code (or the library's word).
local function get(url, headers, max, hops, post)
    local socket, http, https = require("socket"), require("socket.http"), require("ssl.https")
    local body, size = {}, 0
    local secure = url:find("^https:") ~= nil
    local ok, code, reply = http.request{
        url = url, method = post and "POST" or "GET", headers = headers, redirect = false,
        source = post and require("ltn12").source.string(post) or nil,
        -- (KOReader's socketutil replaces socket.tcp: look it up now.)
        create = capped(secure and https.tcp({}) or socket.tcp, max),
        sink = function(chunk)
            size = size + #(chunk or "")
            if size > max then return nil, "too big" end
            body[#body + 1] = chunk
            return 1
        end,
    }
    if not ok then return nil, reason(code), code end
    if code == 200 or post and code == 204 then return table.concat(body) end
    local to = hops > 0 and (code == 301 or code == 302 or code == 303 or code == 307 or code == 308) and reply and reply.location
    if to then
        to = require("socket.url").absolute(url, to)
        if is_address(to) and (not secure or to:find("^https:")) then return get(to, headers, max, hops - 1) end
    end
    return nil, reason(code), code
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

local function fetch_plan(account)
    local body, why = get(account.plan, { ["User-Agent"] = M.AGENT }, M.MAX_PLAN, M.MAX_HOPS)
    if not body then return { ok = false, why = why } end
    return { ok = true, body = body }
end

function M.own_address()
    local id = (read_file(M.WLAN) or ""):match("%x[%x:]+")
    return id and id:upper()
end

-- A second address for this Kindle, for the server's entry for upright: always the
-- same one, and never the first. Marked as made up (the 2 in its first byte), so it
-- isn't another maker's. nil if `address` isn't one (the file takes any text as an id).
function M.upright_address(address)
    local first, middle, last = address:upper():match("^(%x%x)(:%x%x:%x%x:%x%x:%x%x:)(%x%x)$")
    if not first then return nil end
    first, last = tonumber(first, 16), tonumber(last, 16)
    if first % 4 < 2 then first = first + 2
    else last = last % 2 == 0 and last + 1 or last - 1 end
    return ("%02X%s%02X"):format(first, middle, last)
end

-- What says which device this is.
local function device_headers(account)
    local id = account.id or M.own_address()
    if not id then return nil, "the Kindle's Wi-Fi address can't be read" end
    return { ["access-token"] = account.key, ["ID"] = id, ["User-Agent"] = M.AGENT, ["FW-Version"] = Status.firmware(Status.VERSION) }
end

local function json_decode(s) return require("json").decode(s) end

-- Which key does this Kindle get? No redirects: say so instead, or every later
-- request would go the long way round.
local function fetch_setup(account)
    local headers, why = device_headers(account)
    if not headers then return { ok = false, why = why, final = true } end
    headers["access-token"], headers["Model"] = nil, "koreader"
    local body, code
    body, why, code = get(account.server .. "/api/setup", headers, M.MAX_PLAN, 0)
    return M.setup_reply(body, why, code, json_decode)
end

local function readings() return Status.read(read_file, require("deskclock_sleeper").BATT) end

-- One line for the server's device log.
local function send_status(account, opts, result)
    local headers, why = device_headers(account)
    if not headers then return { ok = false, why = why } end
    local r = readings()
    r.screen_stuck = Status.screen_stuck(read_file, function() require("ffi/util").sleep(1) end)
    local body = require("json").encode({ logs = { Status.entry(r, result or {}, opts.unsent and opts.unsent(), os.time()) } })
    headers["Content-Type"], headers["Content-Length"] = "application/json", tostring(#body)
    local reply
    reply, why = get(account.server .. "/api/log", headers, M.MAX_PLAN, 0, body)
    return { ok = reply ~= nil, body = "", why = why }
end

-- What to show now? See display_reply.
local function ask_display(account, key)
    local headers, why = device_headers(account)
    if not headers then return { ok = false, why = why } end
    headers["access-token"] = key
    -- The Kindle's own size, however it's turned right now.
    local Screen = require("device").screen
    local w, h = Screen:getWidth(), Screen:getHeight()
    w, h = tostring(math.min(w, h)), tostring(math.max(w, h))
    headers["Width"], headers["Height"], headers["png-width"], headers["png-height"] = w, h, w, h   -- the firmware's names, and the KOReader plugin's
    local ok, sent = pcall(function() return Status.headers(readings()) end)   -- never in the way of the picture
    for name, v in pairs(ok and sent or {}) do headers[name] = v end
    local body, code
    -- No redirects: the key must not travel to another host.
    body, why, code = get(account.server .. "/api/display", headers, M.MAX_PLAN, 0)
    return M.display_reply(body, why, code, json_decode)
end

local PNG = "\137PNG\r\n\26\n"

-- Is the picture `name` the one we have, and is it still whole?
local function have(name, opts)
    local old = name and opts.have and opts.have(name)
    if not old or old.name ~= name then return nil end
    local f = io.open(old.path or opts.picture_path, "rb")
    if not f then return nil end
    local head, size = f:read(8), f:seek("end")
    f:close()
    return head == PNG and size == old.bytes and size or nil
end

local function fetch_picture(account, opts)
    if not account.server then return { ok = false, why = "the account file names no server for pictures" } end
    local r, new = ask_display(account, account.key), nil
    if r.unknown and account.paired then
        -- Its key changes when the device is set up anew on the server. Connect
        -- got the old one with nothing but this Kindle's address, so it can get
        -- the new one, too: ask once, and say it's final if that didn't help.
        opts.asked = true
        local s = fetch_setup(account)
        if s.ok and s.body ~= account.key then
            local again = ask_display(account, s.body)
            if again.accepted then r, new = again, s.body end
        end
        if not new then r = { ok = false, why = "the server doesn't know this Kindle any more" } end
    end
    local function done(a) a.accepted, a.key, a.no_screen = r.accepted, new, a.no_screen or r.no_screen; return a end
    if not r.link then return done(r) end
    local old = have(r.name, opts)
    if old then return done{ ok = true, same = true, bytes = old, body = r.name } end
    local url = require("socket.url").absolute(account.server .. "/", r.link)
    if not is_address(url) then return done{ ok = false, why = "the server sent no picture link" } end
    local image, why = get(url, { ["User-Agent"] = M.AGENT }, M.MAX_PICTURE, M.MAX_HOPS)
    if not image then return done{ ok = false, why = why } end
    if image:sub(1, 2) == "BM" then return done{ ok = false, why = "the server sent its setup picture", no_screen = true } end
    if image:sub(1, 8) ~= PNG then return done{ ok = false, why = "the picture is not a PNG" } end
    if not save(opts.picture_path, image) then return done{ ok = false, why = "the picture can't be saved" } end
    return done{ ok = true, bytes = #image, body = r.name }
end

local FETCH = { plan = fetch_plan, picture = fetch_picture, status = send_status, setup = fetch_setup }

function M.fetch(account, what, opts, result)
    local ok, res = pcall(function()
        require("socketutil"):set_timeout(M.TIMEOUT[what], M.TIMEOUT[what])
        return FETCH[what](account, opts, result)
    end)
    pcall(function() require("socketutil"):reset_timeout() end)
    if not ok then res = { ok = false, why = "error in " .. (tostring(res):match("([%w_]+%.lua:%d+)") or "the download") } end
    if opts.asked and not res.ok then res.final = true end
    return res
end

-- ---------------------------------------------------------------- the child process

-- One line about the answer, then the texts it carries. The lengths show
-- whether all of it arrived.
local FLAGS = { same = "s", unknown = "u", accepted = "a", wait = "w", final = "f", no_screen = "n", no_key = "k" }
local function pack(a)
    local text, key, flags = a.ok and (a.body or "") or a.why, a.key or "", "-"
    for name, letter in pairs(FLAGS) do if a[name] then flags = flags .. letter end end
    return ("%s %d %d %d %s\n%s%s"):format(a.ok and "ok" or "no", a.bytes or 0, #text, #key, flags, text, key)
end

local function unpack_answer(s)
    local ok, bytes, size, key_size, flags, text = s:match("^(%l%l) (%d+) (%d+) (%d+) (%S+)\n(.*)$")
    size, key_size = tonumber(size), tonumber(key_size)
    if not ok or #text ~= size + key_size then return { ok = false, why = "the download stopped" } end
    local a = { ok = ok == "ok", key = key_size > 0 and text:sub(size + 1) or nil }
    a[a.ok and "body" or "why"] = text:sub(1, size)
    if a.ok and tonumber(bytes) > 0 then a.bytes = tonumber(bytes) end
    for name, letter in pairs(FLAGS) do if flags:find(letter, 1, true) then a[name] = true end end
    return a
end

-- Children that ended, or were told to, but still have to be collected.
local zombies = {}
local function reap()
    local ffiutil = require("ffi/util")
    for i = #zombies, 1, -1 do
        if ffiutil.isSubProcessDone(zombies[i]) then table.remove(zombies, i) end
    end
end

local function spawn(account, what, opts, result)
    reap()
    local ffi, ffiutil = require("ffi"), require("ffi/util")
    local pid, fd = ffiutil.runInSubProcess(function(_, wfd)
        pcall(ffi.cdef, "unsigned int alarm(unsigned int);")
        pcall(function() ffi.C.alarm(M.CHILD_MAX) end)
        ffiutil.writeToFD(wfd, pack(M.fetch(account, what, opts, result)), true)
    end, true)
    if not pid then return nil, "the download can't be started" end
    return { pid = pid, fd = fd }
end

local function poll(child)
    reap()
    local ffiutil = require("ffi/util")
    local dead = ffiutil.isSubProcessDone(child.pid)   -- first: what it wrote before is there then
    local fd = child.fd
    local size = ffiutil.getNonBlockingReadSize(fd)
    if not dead and not (size and size > 0) then return false end
    child.fd = nil
    local s = ffiutil.readAllFromFD(fd)   -- it writes once, then closes; this closes our end
    if not dead then zombies[#zombies + 1] = child.pid end
    return true, unpack_answer(s)
end

-- Never waits for the child to say something. The clock may be closing, so it
-- does wait, briefly, for it to be gone.
local function kill(child, opts)
    local ffi, ffiutil = require("ffi"), require("ffi/util")
    if child.fd then ffi.C.close(child.fd); child.fd = nil end
    if not ffiutil.isSubProcessDone(child.pid) then
        ffi.C.kill(-child.pid, 9)
        ffi.C.kill(child.pid, 9)   -- a newborn child has no process group yet
        zombies[#zombies + 1] = child.pid
        for _ = 1, 20 do
            reap()
            if #zombies == 0 then break end
            ffiutil.usleep(10000)
        end
    end
    if opts.picture_path then os.remove(opts.picture_path .. ".tmp") end
end

-- ---------------------------------------------------------------- writing the account file

function M.change_account(path, decode, change)
    local t = read_account(path, decode) or {}
    for _, rule in ipairs(ACCOUNT) do   -- what is broken can't be kept
        local name, fits = rule[1], rule[2]
        if t[name] ~= nil and not fits(t[name]) then t[name] = nil end
    end
    if change(t) == false then return true end
    if not (t.server and t.key) then
        t.server, t.key, t.log, t.paired, t.upright_key, t.upright_id = nil, nil, nil, nil, nil, nil
        if t.turn == 0 then t.turn = nil end   -- a promise about that server's pictures
    end
    if not t.upright_key then t.upright_id = nil end
    if not (t.plan or t.server) then
        os.remove(path)
        return true
    end
    local lines = {}
    for _, rule in ipairs(ACCOUNT) do
        local v = t[rule[1]]
        if v ~= nil then lines[#lines + 1] = ('  "%s": %s'):format(rule[1], type(v) == "string" and quote(v) or tostring(v)) end
    end
    -- Read back before it takes the old one's place.
    local tmp = path .. ".tmp"
    local f = io.open(tmp, "wb")
    if not f then return nil, "the account file can't be saved" end
    local ok = f:write("{\n" .. table.concat(lines, ",\n") .. "\n}\n")
    ok = f:close() and ok
    local good, why = nil, "the account file can't be saved"
    if ok then good, why = M.account(tmp, decode) end
    if good and os.rename(tmp, path) then return true end
    os.remove(tmp)
    return nil, why or "the account file can't be saved"
end

-- The server gave a paired Kindle a new key, and it works: use it from now on.
-- `account` is the table everyone holds. A file changed meanwhile is left alone.
local function renew(account, key, opts)
    local old = account.key
    account.key = key
    if opts.account_path then
        M.change_account(opts.account_path, json_decode, function(t)
            if t.key ~= old or not t.paired then return false end
            t.key = key
        end)
    end
end

function M.env(account, opts)
    local time, wifi = require("ui/time"), require("deskclock_wifi")
    return {
        now = function() return time.to_number(time.monotonic()) end,
        connected = wifi.connected,
        ask = wifi.ask,
        scan = wifi.scan,
        spawn = function(what, result) return spawn(account, what, opts, result) end,
        poll = function(child)
            local done, a = poll(child)
            if done and a.key then renew(account, a.key, opts); a.key = nil end
            return done, a
        end,
        kill = function(child) kill(child, opts) end,
        schedule = opts.schedule,
        unschedule = opts.unschedule,
    }
end

return M
