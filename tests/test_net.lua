-- My day: the account file, the plan's text and the server's answers
-- (deskclock_net.lua), with a pretend internet instead of KOReader's libraries.
-- Run: cd tests && luajit test_net.lua
package.path = "./?.lua;../?.lua;" .. package.path
local Net = require("deskclock_net")

local pass, fail = 0, 0
local function eq(a, b, msg)
    if a == b then pass = pass + 1 else
        fail = fail + 1
        print(("FAIL %s: got %s, want %s"):format(msg, tostring(a), tostring(b)))
    end
end

-- Stand-in for KOReader's JSON reader: null is a function there, too. Tables
-- are written as Lua in these tests.
local NULL = function() end
local function decode(s)
    if s == "null" then return NULL end
    local f = assert(loadstring("local null = ...; return " .. s)); return f(NULL)
end
local p = io.popen("mktemp -d"); local dir = p:read("*l"); p:close()
local PATH = dir .. "/account.json"
local function account(s)
    local f = assert(io.open(PATH, "wb")); f:write(s); f:close()
    return Net.account(PATH, decode)
end

-- ---- the account file
local URL = '"https://plans.example/api/custom_plugins/SECRET-uuid"'
local a, why = account("{ plan = " .. URL .. " }")
eq(a and a.plan, "https://plans.example/api/custom_plugins/SECRET-uuid", "plan only: " .. tostring(why)); eq(a.turn, 90, "turn is 90"); eq(a.server, nil, "no server"); eq(a.id, nil, "no id")
a = account("{ plan = " .. URL .. ', server = "http://10.0.0.9:4567/", key = "SECRETkey1", id = "AA:BB:CC:00:11:22", turn = 270 }')
eq(a and a.server, "http://10.0.0.9:4567", "server without the last slash"); eq(a and a.key, "SECRETkey1", "key"); eq(a and a.id, "AA:BB:CC:00:11:22", "id"); eq(a and a.turn, 270, "turn 270")

local function refused(name, s, part)
    local got, reason = account(s)
    eq(got, nil, name .. ": refused"); reason = tostring(reason)
    eq(reason:find("SECRET") or reason:find("example") or reason:find("://") or reason:find(dir, 1, true), nil, name .. ": gives nothing away: " .. reason)
    eq(reason:find(part, 1, true) ~= nil, true, name .. ": says " .. part .. ": " .. reason)
    eq(reason:find("%c"), nil, name .. ": one line")
end
refused("not JSON", '{ plan = "SECRET', "JSON"); refused("empty", "", "JSON"); refused("a word", '"SECRET"', "JSON"); refused("null", "null", "JSON")
refused("nothing in it", "{}", "plan"); refused("only a turn", "{ turn = 90 }", "plan"); refused("plan is null", "{ plan = null }", "plan"); refused("plan is a number", "{ plan = 5 }", "plan")
for _, v in ipairs({ "ftp://plans.example/SECRET", "plans.example/SECRET", "file:///SECRET", "https://", "https:///SECRET", "https://plans.example/SECRET x",
    "https://plans.example/SECRET\\r\\nEvil: 1", "javascript:SECRET", " https://plans.example/SECRET" }) do
    refused("plan " .. v, '{ plan = "' .. v .. '" }', "plan")
    refused("server " .. v, "{ plan = " .. URL .. ', key = "k", server = "' .. v .. '" }', "server")
end
for _, k in ipairs({ "key", "id" }) do
    for _, v in ipairs({ '"SECRET\\r\\nEvil: 1"', '"SECRET\\0"', '""', "5", "{}" }) do
        refused(k .. " " .. v, "{ plan = " .. URL .. ', server = "https://plans.example", ' .. (k == "id" and 'key = "k", ' or "") .. k .. " = " .. v .. " }", k)
    end
end
refused("server alone", "{ plan = " .. URL .. ', server = "https://plans.example" }', "key")
refused("key alone", "{ plan = " .. URL .. ', key = "SECRET" }', "server")
for _, v in ipairs({ "180", "-90", '"0"', '"90"', "true" }) do refused("turn " .. v, "{ plan = " .. URL .. ", turn = " .. v .. " }", "turn") end
-- turn 0: the server draws each picture the way it shows (one entry, either way up)
a, why = account("{ plan = " .. URL .. ', server = "https://plans.example", key = "k", turn = 0 }'); eq(a and a.turn, 0, "turn 0: kept as 0, not the default: " .. tostring(why))
eq(Net.as_drawn(a), true, "turn 0: as drawn"); eq(Net.as_drawn(account("{ plan = " .. URL .. " }")), false, "no turn: turned as before"); eq(Net.as_drawn({ turn = 270 }), false, "270: turned")
eq(Net.upright(account("{ plan = " .. URL .. ', server = "https://plans.example", key = "k", turn = 0, upright_key = "u" }')).turn, 0, "turn 0 with a second entry: the upright entry never turns either")
a = account("{ plan = " .. URL .. ', server = "https://plans.example", key = "k", log = true }'); eq(a and a.log, true, "log on")
a = account("{ plan = " .. URL .. ', server = "https://plans.example", key = "k" }'); eq(a and a.log, false, "log off unless asked for: TRMNL's own plugin sends none")
for _, v in ipairs({ "1", '"true"', "{}" }) do refused("log " .. v, "{ plan = " .. URL .. ', server = "https://plans.example", key = "k", log = ' .. v .. " }", "log") end
refused("log without a server", "{ plan = " .. URL .. ", log = true }", "server")
refused("unknown key", "{ plan = " .. URL .. ', sever = "SECRET" }', '"sever"')
refused("an address as a name", "{ plan = " .. URL .. ', ["https://plans.example/SECRET"] = 1 }', "unknown")
refused("a key as a name", "{ plan = " .. URL .. ', ["SECRET12345abcde"] = 1 }', "unknown"); refused("a list", "{ " .. URL .. " }", "unknown")
refused("too big", "{ plan = " .. URL .. " }" .. (" "):rep(9000), "big")
os.remove(PATH); a, why = Net.account(PATH, decode); eq(a, nil, "no file"); eq(why, "there is no account file", "no file: why")

-- ---- the plan's text
local function text(s) return Net.plan_text(s, decode) end
local PLAN = '{ v = 1, items = { run = { at = "18:10", text = "Run", remind = { before = 20.0 } }, b = { at = "09:00", text = "B" } }, fetch = { "07:50", { to = "17:10", from = "16:30", every = 20 } } }'
local WANT = '{"fetch":["07:50",{"every":20,"from":"16:30","to":"17:10"}],"items":{"b":{"at":"09:00","text":"B"},"run":{"at":"18:10","remind":{"before":20},"text":"Run"}},"v":1}'
eq(text("{ merge_variables = " .. PLAN .. " }"), WANT, "the plan is merge_variables itself")
eq(text("{ status = 200, merge_variables = " .. PLAN .. " }"), WANT, "with TRMNL's status")
eq(text("{ merge_variables = { plan = " .. PLAN .. ", other = 1 } }"), WANT, "its plan member")
eq(text("{ merge_variables = { plan = [==[" .. PLAN .. "]==] } }"), WANT, "its plan member as JSON text")
eq(text('{ merge_variables = { v = 1, items = {}, dates = {}, fetch = {}, looks = {} } }'), '{"dates":{},"fetch":[],"items":{},"looks":[],"v":1}', "empty tables")
eq(text('{ merge_variables = { dates = { ["2026-12-16"] = {}, ["2026-12-17"] = { items = {}, fetch = {} } } } }'), '{"dates":{"2026-12-16":{},"2026-12-17":{"fetch":[],"items":{}}}}', "empty tables under a date")
eq(text('{ merge_variables = { a = null, b = { c = null, d = false }, e = { f = null } } }'), '{"b":{"d":false},"e":{}}', "null leaves the key out")
eq(text([[{ merge_variables = { t = "q\" b\\ n\n t\t u\1 é" } }]]), [[{"t":"q\" b\\ n\u000a t\u0009 u\u0001 é"}]], "text is escaped")
eq(text("{ merge_variables = { a = 1.5, b = -3, c = 1e6, d = 0 } }"), '{"a":1.5,"b":-3,"c":1000000,"d":0}', "numbers")
eq(text('{ merge_variables = { ["1"] = "x", a = 1 } }'), '{"1":"x","a":1}', "a number as a name")

for name, s in pairs({ ["{}"] = "{ merge_variables = {} }", ["plan {}"] = "{ merge_variables = { plan = {} } }", ['plan ""'] = '{ merge_variables = { plan = "" } }',
    ["plan null"] = "{ merge_variables = { plan = null } }", ["only null"] = "{ merge_variables = { items = null } }", ["merge_variables null"] = "{ merge_variables = null }" }) do
    local t, reason = text(s); eq(t, nil, "empty " .. name); eq(reason, "the server has no plan yet", "empty " .. name .. ": why")
end
local deep = "1"; for _ = 1, 9 do deep = "{ a = " .. deep .. " }" end
eq(type(text("{ merge_variables = " .. "{ a = " .. deep .. " } }")), "string", "10 deep is fine")
for name, s in pairs({
    ["not JSON"] = "<html>SECRET", ["empty reply"] = "", ["a word"] = '"SECRET"', ["null"] = "null", ["no merge_variables"] = '{ message = "SECRET" }', ["merge_variables is text"] = '{ merge_variables = "SECRET" }',
    ["plan is a number"] = "{ merge_variables = { plan = 5 } }", ["plan text isn't JSON"] = '{ merge_variables = { plan = "SECRET{" } }', ["plan text is a word"] = [[{ merge_variables = { plan = "'SECRET'" } }]],
    ["plan is a list"] = "{ merge_variables = { 1, 2 } }", ["null in a list"] = "{ merge_variables = { fetch = { 1, null, 3 } } }", ["mixed names"] = '{ merge_variables = { fetch = { 1, a = 2 } } }',
    ["a function"] = "{ merge_variables = { a = print } }", ["infinite"] = "{ merge_variables = { a = 1/0 } }", ["not a number"] = "{ merge_variables = { a = 0/0 } }", ["11 deep"] = "{ merge_variables = { a = { a = " .. deep .. " } } }" }) do
    local t, reason = text(s); eq(t, nil, name .. ": refused"); reason = tostring(reason)
    eq(reason:find("SECRET"), nil, name .. ": gives nothing away: " .. reason); eq(reason:find("%c"), nil, name .. ": one line"); eq(reason:find(".lua", 1, true), nil, name .. ": no Lua error: " .. reason)
end
eq((text(nil)), nil, "no reply at all")

-- pictures only: the plan may be missing if the server and its key are there
a, why = account('{ server = "https://trmnl.example", key = "SECRETkey1", paired = true }')
eq(a and a.key, "SECRETkey1", "no plan: " .. tostring(why)); eq(a and a.plan, nil, "no plan: none made up"); eq(a and a.paired, true, "set up by Connect")
a = account("{ plan = " .. URL .. ', server = "https://plans.example", key = "k" }'); eq(a and a.paired, false, "by hand unless it says so")
for _, v in ipairs({ "1", '"true"', "{}" }) do refused("paired " .. v, '{ server = "https://plans.example", key = "k", paired = ' .. v .. " }", "paired") end
refused("paired without a server", "{ plan = " .. URL .. ", paired = true }", "server"); refused("a server but no key, no plan", '{ server = "https://plans.example" }', "key")

-- a second entry on the server for the Kindle upright
local SK = 'server = "https://trmnl.example", key = "SECRETkey1"'
a, why = account("{ " .. SK .. ', upright_key = "SECRETup1", upright_id = "AA:BB:CC:00:11:23" }')
eq(a and a.upright_key, "SECRETup1", "upright key: " .. tostring(why)); eq(a and a.upright_id, "AA:BB:CC:00:11:23", "upright id"); eq(a and a.key, "SECRETkey1", "the main key stays")
a = account("{ " .. SK .. ', upright_key = "SECRETup1" }'); eq(a and a.upright_key, "SECRETup1", "upright key alone"); eq(a and a.upright_id, nil, "no upright id: none made up")
a = account("{ " .. SK .. " }"); eq(a and a.upright_key, nil, "no upright key: none")
-- the same key twice is no second entry: the sideways picture would go into the upright place
a, why = account("{ " .. SK .. ', upright_key = "SECRETkey1", upright_id = "AA:BB:CC:00:11:23" }')
eq(a and a.key, "SECRETkey1", "the same key: the file still works: " .. tostring(why)); eq(a and a.upright_key, nil, "the same key: no upright entry"); eq(a and a.upright_id, nil, "the same key: nor its id")
eq(Net.upright({ server = "https://trmnl.example", key = "k", upright_key = "k" }), nil, "the same key: no upright account")
for _, k in ipairs({ "upright_key", "upright_id" }) do
    for _, v in ipairs({ '"SECRET\\r\\nEvil: 1"', '""', "5", "{}" }) do refused(k .. " " .. v, "{ " .. SK .. ', upright_key = "k", ' .. k .. " = " .. v .. " }", k) end
end
refused("upright key without a server", "{ plan = " .. URL .. ', upright_key = "SECRETup1" }', "upright_key")
refused("upright key without the main key", '{ plan = ' .. URL .. ', server = "https://trmnl.example", upright_key = "SECRETup1" }', "key")
refused("upright id alone", "{ " .. SK .. ', upright_id = "AA:BB:CC:00:11:23" }', "upright_id")

-- ---- writing it. JSON now, so read it back as that.
local function json(s) return assert(loadstring("return " .. s:gsub('"([%a_]+)":', "%1 =")))() end
local function put(s) local f = assert(io.open(PATH, "wb")); f:write(s); f:close() end
local function raw() local f = io.open(PATH, "rb"); if not f then return nil end local s = f:read("*a"); f:close(); return s end
local function change(s, fn)
    if s then put(s) else os.remove(PATH) end
    local ok, reason = Net.change_account(PATH, json, fn)
    eq(io.open(PATH .. ".tmp"), nil, "no half file left"); return ok, reason
end
local function pair_up(t) t.server, t.key, t.paired, t.id = "https://trmnl.example", "NEWkey-2", true, nil end
local HAND = '{"plan": "https://plans.example/p", "server": "http://10.0.0.9:4567", "key": "old", "id": "AA:BB:CC:00:11:22", "turn": 270, "log": true}'
eq(change(nil, pair_up), true, "written without a file before"); eq(raw(), '{\n  "server": "https://trmnl.example",\n  "key": "NEWkey-2",\n  "paired": true\n}\n', "easy to read")
eq(change(HAND, pair_up), true, "over one written by hand"); a = Net.account(PATH, json)
eq(a and a.plan, "https://plans.example/p", "the plan is kept"); eq(a and a.key, "NEWkey-2", "the key is new"); eq(a and a.turn, 270, "turn is kept"); eq(a and a.log, true, "log is kept"); eq(a and a.id, nil, "the other address is gone"); eq(a and a.paired, true, "paired")
eq(change(HAND, function(t) t.key, t.paired = "typed", nil end), true, "a typed key"); eq(Net.account(PATH, json).id, "AA:BB:CC:00:11:22", "keeps the address written by hand")
local function leave(t) t.server, t.key, t.paired = nil, nil, nil end
eq(change(HAND, leave), true, "disconnect"); a, why = Net.account(PATH, json); eq(a and a.plan, "https://plans.example/p", "disconnect keeps the plan: " .. tostring(why)); eq(a and a.server, nil, "no server"); eq(a and a.log, false, "log needs a server")
eq(change('{"server": "https://trmnl.example", "key": "k", "paired": true, "turn": 90}', leave), true, "disconnect without a plan"); eq(raw(), nil, "nothing left: no file")
eq(change(nil, leave), true, "nor when there was none"); eq(raw(), nil, "still none")
eq(change('{"plan": "https://plans.example/p", "turn": 5, "sever": "x", "key": "k"}', pair_up), true, "over a file with mistakes"); a = Net.account(PATH, json); eq(a and a.plan, "https://plans.example/p", "what was right is kept"); eq(a and a.turn, 90, "the rest isn't")
eq(change("{ SECRET", pair_up), true, "over one that isn't JSON"); eq(Net.account(PATH, json).key, "NEWkey-2", "replaced")
eq(select(3, Net.account(PATH, json)), nil, "fine: nothing unreadable"); put("{ SECRET"); eq(select(3, Net.account(PATH, json)), "unreadable", "not JSON: nothing in it can be kept"); put(("x"):rep(9000)); eq(select(3, Net.account(PATH, json)), "unreadable", "too big: the same"); put('{"key": 5}'); eq(select(3, Net.account(PATH, json)), nil, "a wrong value: the rest can be kept")
local before = HAND
eq((change(HAND, function(t) t.key = "SECRET\nEvil: 1" end)), nil, "what Net.account refuses is never written"); eq(raw(), before, "and the old file stays")
local ok; ok, why = change(HAND, function(t) t.plan = "https://plans.example/SECRET" .. ("x"):rep(9000) end); eq(ok, nil, "too big"); eq(why:find("SECRET"), nil, "gives nothing away"); eq(raw(), before, "too big: the old file stays")
change(HAND, function(t) t.plan = "https://plans.example/\"q\\" end); eq(Net.account(PATH, json).plan, "https://plans.example/\"q\\", "escaped")
eq(Net.change_account(dir .. "/none/a.json", json, pair_up), nil, "can't be saved")
-- turn 0 is about one server: Disconnect clears it, other turns stay
eq(change('{"plan": "https://plans.example/p", "server": "http://10.0.0.9:4567", "key": "old", "turn": 0}', leave), true, "disconnect with turn 0"); a = Net.account(PATH, json); eq(a and a.plan, "https://plans.example/p", "disconnect, turn 0: the plan stays"); eq(a and a.turn, 90, "disconnect: turn 0 goes")
eq(change(HAND, leave), true, "disconnect with turn 270"); eq(Net.account(PATH, json).turn, 270, "disconnect: turn 270 stays")
-- turn 0 stays when Connect writes the file
eq(change('{"server": "http://10.0.0.9:4567", "key": "old", "turn": 0}', pair_up), true, "connect with turn 0"); a = Net.account(PATH, json); eq(a and a.turn, 0, "connect keeps turn 0"); eq(raw():find('"turn": 0', 1, true) ~= nil, true, "turn 0 written")
-- the size of a PNG, from its header
local function png(w, h) local function u32(n) return string.char(math.floor(n / 16777216) % 256, math.floor(n / 65536) % 256, math.floor(n / 256) % 256, n % 256) end
    return "\137PNG\r\n\26\n\0\0\0\13IHDR" .. u32(w) .. u32(h) .. "rest" end
local SZ = dir .. "/size.png"
local function size_of(s) local f = assert(io.open(SZ, "wb")); f:write(s); f:close(); return Net.picture_size(SZ) end
local w, h = size_of(png(1648, 1236)); eq(w, 1648, "size: wide"); eq(h, 1236, "size: high")
w, h = size_of(png(1236, 70000)); eq(w, 1236, "size: tall, w"); eq(h, 70000, "size: tall, h")
eq(size_of("GIF89a" .. ("x"):rep(40)), nil, "size: not a PNG"); eq(size_of(png(10, 10):sub(1, 20)), nil, "size: cut short"); eq(size_of(png(0, 10)), nil, "size: none wide")
os.remove(SZ); eq(Net.picture_size(SZ), nil, "size: no file")
-- the upright entry: kept when Connect writes the file, gone with Disconnect
local UP = '{"server": "http://10.0.0.9:4567", "key": "old", "upright_key": "up-1", "upright_id": "AA:BB:CC:00:11:23"}'
eq(change(UP, pair_up), true, "connect with an upright entry"); a = Net.account(PATH, json); eq(a and a.upright_key, "up-1", "connect keeps the upright key"); eq(a and a.upright_id, "AA:BB:CC:00:11:23", "and its id"); eq(a and a.key, "NEWkey-2", "the main key is new")
eq(raw():find('"upright_key": "up-1"', 1, true) ~= nil, true, "written as the file names it")
eq(change(UP:gsub('"up%-1"', '""'), pair_up), true, "a broken upright key: Connect still works"); a = Net.account(PATH, json); eq(a and a.key, "NEWkey-2", "a broken upright key: connected"); eq(a and a.upright_id, nil, "a broken upright key: its id goes with it")
eq(change(UP, leave), true, "disconnect with an upright entry"); eq(raw(), nil, "disconnect clears the upright entry too")
eq(change(UP:gsub("}$", ', "plan": "https://plans.example/p"}'), leave), true, "disconnect, a plan stays"); a = Net.account(PATH, json); eq(a and a.upright_key, nil, "no upright key"); eq(a and a.upright_id, nil, "no upright id")

-- ---- what is typed in
eq(Net.server_address(" http://10.0.0.9:4567// "), "http://10.0.0.9:4567", "server: trimmed"); eq(Net.server_address(""), "https://trmnl.com", "server: empty is the usual one"); eq(Net.server_address("HTTPS://Trmnl.example"), "https://Trmnl.example", "server: a keyboard's capitals")
for _, v in ipairs({ "10.0.0.9:4567", "trmnl.example", "ftp://x", "https://", "http://a b", "http://me:SECRET@x", "http://x/?a=SECRET", "http://x/#a" }) do local r, w = Net.server_address(v); eq(r, nil, "server " .. v); eq(w and w:find("SECRET"), nil, "server " .. v .. ": not repeated") end
eq(Net.plan_address("ab12-CD_3", "http://10.0.0.9:4567"), "http://10.0.0.9:4567/api/custom_plugins/ab12-CD_3", "plan: the plugin's ID"); eq(Net.plan_address(" https://plans.example/p?x=1 ", "x"), "https://plans.example/p?x=1", "plan: a whole address"); eq(Net.plan_address("  ", "x"), "", "plan: empty")
for _, v in ipairs({ "plans.example/SECRET", "a b", "ftp://SECRET", "../SECRET", "a/b" }) do local r, w = Net.plan_address(v, "https://trmnl.example"); eq(r, nil, "plan " .. v); eq(w and w:find("SECRET"), nil, "plan " .. v .. ": not repeated") end
eq(Net.host("https://trmnl.com"), "trmnl.com", "host"); eq(Net.host("http://me:SECRET@10.0.0.9:4567/x"), "10.0.0.9:4567", "host: nothing else")
eq(Net.official("https://trmnl.com"), true, "official"); eq(Net.official("https://usetrmnl.com"), true, "its old name"); eq(Net.official("http://trmnl.com.example"), false, "not official"); eq(Net.official("http://10.0.0.9:4567"), false, "your own")

-- the same server, written another way: the host, its port and the path count
for _, c in ipairs({ { "http://a.example", "https://a.example", true }, { "http://A.Example", "http://a.example", true }, { "http://a.example:80", "http://a.example", true }, { "https://a.example:443", "http://a.example:80", true }, { "http://a.example:4567", "https://a.example:4567/", true },
    { "http://a.example", "http://b.example", false }, { "http://a.example", "http://a.example.org", false }, { "http://a.example:4567", "http://a.example", false }, { "http://a.example:443", "http://a.example", false },
    { "http://a.example/x", "https://A.example:443/x/", true }, { "http://a.example/x", "http://a.example/y", false }, { "http://a.example/x", "http://a.example", false }, { "http://a.example/x", "http://a.example/X", false } }) do
    eq(Net.same_server(c[1], c[2]), c[3], "the same server: " .. c[1] .. " and " .. c[2]); eq(Net.same_server(c[2], c[1]), c[3], "and the other way round") end
-- the address the entry for upright asks with: always the same one, and never the first
for first, second in pairs({ ["00:11:22:33:44:55"] = "02:11:22:33:44:55", ["FC:A1:83:00:00:0F"] = "FE:A1:83:00:00:0F", ["fc:a1:83:00:00:0f"] = "FE:A1:83:00:00:0F",
    ["AA:BB:CC:00:11:22"] = "AA:BB:CC:00:11:23", ["AA:BB:CC:00:11:23"] = "AA:BB:CC:00:11:22", ["02:00:00:00:00:FF"] = "02:00:00:00:00:FE" }) do eq(Net.upright_address(first), second, "upright address for " .. first) end
for _, v in ipairs({ "my clock", "AA:BB:CC", "AA:BB:CC:00:11:22:33", "" }) do eq(Net.upright_address(v), nil, "upright address, none for " .. v) end

-- ---- the server's answers to "which key do I get?"
local function says(code, s) return Net.setup_reply(s, code ~= 200 and "the server said HTTP " .. code or nil, code, decode) end
local r = says(200, '{ status = 200, api_key = "SECRETkey1", friendly_id = "ABC", message = "hi" }'); eq(r.ok, true, "a key"); eq(r.body, "SECRETkey1", "a key: which")
eq(says(200, '{ status = "200", api_key = "SECRETkey1" }').ok, true, "the status as text")
r = says(200, '{ api_key = "SECRETkey1" }'); eq(r.ok, true, "no status, but a key"); eq(r.body, "SECRETkey1", "no status: which"); eq(says(200, '{ status = "ok", api_key = "SECRETkey1" }').ok, true, "some other status, but a key")
for _, s in ipairs({ '{ status = 200, api_key = "" }', "{ status = 200, api_key = null }", "{ status = 200 }" }) do r = says(200, s); eq(r.why:find("only once", 1, true) ~= nil, true, "no key: " .. r.why); eq(r.final, true, "no key: no use asking again"); eq(r.no_key, true, "no key: a mark of its own") end
eq(says(200, '{ status = 200, api_key = "SECRET a" }').why, "the server sent no usable key", "a broken key: just that"); eq(says(200, '{ status = 200, api_key = "SECRET a" }').bad_key, true, "a broken key: a mark of its own")
r = says(404); eq(r.unknown, true, "404: not registered"); eq(r.final, nil, "404: ask again"); eq(says(200, '{ status = 404, api_key = "SECRET" }').unknown, true, "404 inside a 200"); eq(says(200, '{ status = 404, api_key = null }').ok, false, "no key with it")
r = says(429); eq(r.wait, true, "429: wait"); eq(r.final, nil, "429: not the end"); eq(says(200, "{ status = 429 }").wait, true, "429 inside a 200")
r = says(302); eq(r.final, true, "a redirect is the end"); eq(r.why:find("redirect") ~= nil, true, "and says so"); eq(says(500).final, nil, "500: ask again"); eq(says(200, "{ status = 500 }").final, nil, "500 inside a 200: too"); eq(says(403).final, true, "403: the end")
r = Net.setup_reply(nil, "the server can't be reached", "connection refused", decode); eq(r.why, "the server can't be reached", "away: says so"); eq(r.final, nil, "away: ask again")
for name, s in pairs({ ["a web page"] = "<html>SECRET", nothing = "", text = '"SECRET"', null = "null", ["neither"] = '{ message = "SECRET" }', ["no key"] = "{ status = 200 }", ["key null"] = "{ status = 200, api_key = null }", ["empty key"] = '{ status = 200, api_key = "" }',
    ["two lines"] = '{ status = 200, api_key = "SECRET\\nEvil: 1" }', ["a key with a space"] = '{ status = 200, api_key = "SECRET a" }', ["a number"] = "{ status = 200, api_key = 5 }", ["a long key"] = '{ status = 200, api_key = "' .. ("SECRET"):rep(50) .. '" }', ["a key in é"] = '{ status = 200, api_key = "SECRETé" }' }) do
    r = says(200, s); eq(r.ok, false, name .. ": no key"); eq(r.final, true, name .. ": the end"); eq(r.body, nil, name .. ": not passed on"); eq(r.why:find("SECRET") or r.why:find("%c") or r.why:find(".lua", 1, true), nil, name .. ": gives nothing away: " .. r.why)
end

-- ---- and to "what do I show?"
local function shows(code, s) return Net.display_reply(s, code ~= 200 and "the server said HTTP " .. code or nil, code, decode) end
r = shows(200, '{ status = 0, image_url = "/p.png", filename = "p-1.png" }'); eq(r.link, "/p.png", "the link"); eq(r.name, "p-1.png", "its name"); eq(r.accepted, true, "the key is good")
eq(shows(200, '{ image_url = "/p.png" }').link, "/p.png", "no status is fine, too"); eq(shows(200, '{ image_url = "/p.png", filename = "a\\nb" }').name, nil, "odd name: none"); eq(shows(200, '{ image_url = "/p.png", filename = 5 }').name, nil, "a number: none")
r = shows(404); eq(r.unknown, true, "404: unknown device"); eq(r.accepted, nil, "404: key not good"); eq(r.why, "the server said HTTP 404", "404: as before")
r = shows(200, '{ status = 500, error = "SECRET" }'); eq(r.unknown, true, "a status and no link: unknown device"); eq(r.accepted, nil, "key not good"); eq(r.why, "the server has no picture for this Kindle", "as before")
r = shows(200, '{ status = 202 }'); eq(r.accepted, true, "202: known, but has no owner yet"); r = shows(200, '{ status = 202, image_url = "/setup.bmp" }'); eq(r.accepted, true, "with a link: known"); eq(r.unknown, nil, "with a link: not unknown"); eq(r.link, nil, "but nothing to show")
r = shows(200, "{ status = 0 }"); eq(r.accepted, true, "no screen yet: the key is good"); eq(r.why, "the server sent no picture link", "no screen: says so"); eq(shows(200, '{ status = 0, image_url = "" }').why, "the server sent no picture link", "an empty link")
for _, v in ipairs({ 500, 401, 302 }) do r = shows(v); eq(r.accepted, nil, v .. ": not accepted"); eq(r.unknown, nil, v .. ": says nothing about the device") end
r = shows(200, "<html>SECRET"); eq(r.why, "the reply is not valid JSON", "a web page"); eq(r.accepted, nil, "a web page: not accepted")
-- no screen for this device yet: only when the key is good, but there's nothing to show
eq(shows(200, "{ status = 0 }").no_screen, true, "no link: no screen yet"); eq(shows(200, '{ status = 202 }').no_screen, true, "202: no screen yet"); eq(shows(200, '{ status = 202, image_url = "/setup.bmp" }').no_screen, true, "202 with a link: no screen yet")
eq(shows(200, '{ status = 500 }').no_screen, nil, "unknown device: not that"); eq(shows(404).no_screen, nil, "404: not that"); eq(shows(200, '{ status = 0, image_url = "/p.png" }').no_screen, nil, "a picture: not that")

-- ---- the downloads, with a pretend internet
do
    local asked, answers, written = {}, {}, nil
    local PNG = "\137PNG\r\n\26\n" .. ("x"):rep(40)
    local modules = {
        socket = { tcp = function() return {} end }, ["ssl.https"] = { tcp = function() return function() return {} end end },
        ["socket.url"] = { absolute = function(base, u) return u:find("^http") and u or (base:gsub("/+$", "") .. "/" .. u:gsub("^/", "")) end },
        ["socket.http"] = { request = function(q)
            local path = q.url:match("^https?://[^/]+(.*)$"); asked[#asked + 1] = { path = path, url = q.url, h = q.headers }
            local x = answers[path]; if type(x) == "table" and x.next then x.n = (x.n or 0) + 1; x = x.next[math.min(x.n, #x.next)] end
            if type(x) == "function" then x = x(q.headers) end
            if x == nil then return nil, "connection refused" end
            if type(x) == "number" then return 1, x, { location = "https://elsewhere.example/SECRET" } end
            q.sink(x); return 1, 200, {}
        end },
        socketutil = { set_timeout = function(_, s) assert(s, "no time limit") end, reset_timeout = function() end }, json = { decode = function(s) return (s:find('":', 1, true) and json or decode)(s) end },
        device = { screen = { getWidth = function() return 1648 end, getHeight = function() return 1236 end } },
        deskclock_sleeper = { BATT = dir .. "/none" }, logger = { info = function() end }, ["ui/time"] = { monotonic = function() return 1 end, to_number = function(t) return t end },
        ["ffi/util"] = { runInSubProcess = function(fn) written = nil; fn(0, 7); return 99, 7 end, writeToFD = function(_, s) written = s end, isSubProcessDone = function() return true end,
            getNonBlockingReadSize = function() return #(written or "") end, readAllFromFD = function() return written or "" end },
    }
    for k, v in pairs(modules) do package.loaded[k] = v end
    Net.CHILD_MAX, Net.WLAN = 0, dir .. "/wlan"
    do local env, wifi = Net.env({ server = "x", key = "k" }, {}), require("deskclock_wifi"); for _, f in ipairs({ "connected", "ask", "scan" }) do eq(type(env[f]) == "function" and env[f] == wifi[f], true, "Wi-Fi: " .. f) end end
    local PIC = dir .. "/picture.png"
    local function go(t, what, o)
        asked = {}; put(t.file or '{"server": "https://trmnl.example", "key": "OLD", "paired": true}')
        local f = io.open(Net.WLAN, "wb"); f:write("aa:bb:cc:00:11:22\n"); f:close()
        answers = t; o = o or {}; o.picture_path, o.account_path = PIC, PATH
        local acc = o.account or Net.account(PATH, json); if t.file then acc = Net.account(PATH, json) end
        if o.upright then acc = Net.upright(acc) end
        local env = Net.env(acc, o); local done, x = env.poll(assert(env.spawn(what or "picture")))
        eq(done, true, "an answer"); local list = {}; for i, q in ipairs(asked) do list[i] = q.path .. (q.h["access-token"] and " " .. q.h["access-token"] or "") end
        eq(tostring(x.why):find("SECRET") or tostring(x.why):find("://"), nil, "gives nothing away: " .. tostring(x.why)); eq(x.key, nil, "a key is never passed on")
        return x, table.concat(list, ", "), acc
    end
    local function saved() local t = Net.account(PATH, json); return t and t.key end
    eq(Net.own_address and (function() go({}, "setup"); return Net.own_address() end)(), "AA:BB:CC:00:11:22", "the Kindle's address")
    -- asking for a key
    local x, seen = go({ ["/api/setup"] = '{ status = 200, api_key = "SECRETkey1" }' }, "setup", { account = { server = "https://trmnl.example" } })
    eq(x.body, "SECRETkey1", "the key comes through the pipe"); eq(seen, "/api/setup", "one request"); eq(asked[1].h.ID, "AA:BB:CC:00:11:22", "with the address"); eq(asked[1].h.Model, "koreader", "and the model"); eq(asked[1].h["User-Agent"], "deskclock", "and who asks")
    eq(asked[1].h["FW-Version"], require("deskclock_status").VERSION, "asking for a key: the plugin's version goes along")
    x, seen = go({ ["/api/setup"] = 302 }, "setup", { account = { server = "https://trmnl.example" } }); eq(seen, "/api/setup", "a redirect isn't followed"); eq(x.final, true, "redirect: the end"); x = go({ ["/api/setup"] = 404 }, "setup", { account = { server = "https://trmnl.example" } }); eq(x.unknown, true, "not registered comes through"); x = go({ ["/api/setup"] = 429 }, "setup", { account = { server = "https://trmnl.example" } }); eq(x.wait, true, "so does wait")
    x = go({ ["/api/setup"] = '{ status = 200, api_key = "" }' }, "setup", { account = { server = "https://trmnl.example", id = "AA:BB:CC:00:11:23" } }); eq(x.no_key and x.final, true, "no key: the mark comes through the pipe"); eq(asked[1].h.ID, "AA:BB:CC:00:11:23", "asked with the id it was given"); eq(go({ ["/api/setup"] = '{ status = 200, api_key = "a b" }' }, "setup", { account = { server = "https://trmnl.example" } }).bad_key, true, "a broken key: so does its own")
    x = go({}, "setup", { account = { server = "https://trmnl.example" } }); eq(x.ok, false, "server away"); eq(x.why, "the server can't be reached", "server away: why")
    -- a picture, and the same one again
    local SHOW = '{ status = 0, image_url = "/p.png", filename = "p-1.png" }'
    x, seen = go{ ["/api/display"] = SHOW, ["/p.png"] = PNG }; eq(x.ok, true, "a picture: " .. tostring(x.why)); eq(x.body, "p-1.png", "with its name"); eq(x.bytes, #PNG, "and size"); eq(seen, "/api/display OLD, /p.png", "the key goes to the server only")
    eq(asked[1].h["FW-Version"], require("deskclock_status").VERSION, "a picture: the plugin's version goes along")
    local have = { name = "p-1.png", bytes = #PNG }
    x, seen = go({ ["/api/display"] = SHOW, ["/p.png"] = PNG }, nil, { have = function() return have end }); eq(x.ok and x.same, true, "the same name: it's the one we have"); eq(x.bytes, #PNG, "same: its size"); eq(seen, "/api/display OLD", "not downloaded again")
    local function again(msg, h) local y, z = go({ ["/api/display"] = SHOW, ["/p.png"] = PNG }, nil, { have = function() return h end }); eq(y.ok and not y.same and z, "/api/display OLD, /p.png", msg) end
    again("another name: downloaded", { name = "p-0.png", bytes = #PNG }); again("none before: downloaded", nil)
    local f = io.open(PIC, "wb"); f:write(PNG:sub(1, 20)); f:close(); again("the file is cut short: downloaded", have); f = io.open(PIC, "wb"); f:write(("y"):rep(#PNG)); f:close(); again("it isn't a picture: downloaded", have); os.remove(PIC); again("it's gone: downloaded", have)
    again("damaged memory: downloaded", { name = {}, bytes = "x" })
    -- one entry either way: the one we have may be in another file; have() is asked by name
    local OTHER = dir .. "/other.png"; f = io.open(OTHER, "wb"); f:write(PNG); f:close(); os.remove(PIC)
    local named
    x, seen = go({ ["/api/display"] = SHOW, ["/p.png"] = PNG }, nil, { have = function(name) named = name; return { name = "p-1.png", bytes = #PNG, path = OTHER } end })
    eq(named, "p-1.png", "have: asked with the name"); eq(x.ok and x.same, true, "in another file: the same"); eq(seen, "/api/display OLD", "in another file: not downloaded again")
    os.remove(OTHER); again("in another file, gone: downloaded", { name = "p-1.png", bytes = #PNG, path = OTHER })
    x = go({ ["/api/display"] = '{ status = 0, image_url = "/p.png" }', ["/p.png"] = PNG }, nil, { have = function() return { name = "", bytes = #PNG } end }); eq(x.ok and not x.same, true, "no name: downloaded each time")
    x = go{ ["/api/display"] = '{ status = 0, image_url = "/setup.bmp" }', ["/setup.bmp"] = "BM" .. ("x"):rep(40) }; eq(x.ok, false, "the server's setup picture (BMP): no picture"); eq(x.no_screen, true, "BMP: no screen yet, through the pipe too"); eq(x.accepted, true, "BMP: the key is good")
    x = go{ ["/api/display"] = '{ status = 0, image_url = "/p.gif" }', ["/p.gif"] = "GIF89a" .. ("x"):rep(40) }; eq(x.why, "the picture is not a PNG", "another format: its own reason"); eq(x.no_screen, nil, "another format: not that")
    x = go{ ["/api/display"] = "{ status = 0 }" }; eq(x.no_screen, true, "no link: through the pipe too")
    -- the server forgot the key of a Kindle that was connected with the button
    local function forgot(key) return function(h) if h["access-token"] == key then return SHOW end return 404 end end
    local NEW = '{ status = 200, api_key = "NEW" }'
    local acc; x, seen, acc = go{ ["/api/display"] = forgot("NEW"), ["/api/setup"] = NEW, ["/p.png"] = PNG }
    eq(x.ok, true, "healed: " .. tostring(x.why)); eq(seen, "/api/display OLD, /api/setup, /api/display NEW, /p.png", "healed: asked once, tried once more"); eq(acc.key, "NEW", "healed: used from now on"); eq(saved(), "NEW", "healed: and saved"); eq(Net.account(PATH, json).paired, true, "healed: still paired")
    x, seen, acc = go{ ["/api/display"] = '{ status = 500 }', ["/api/setup"] = NEW }; eq(seen, "/api/display OLD, /api/setup, /api/display NEW", "the other way to say it"); eq(x.final, true, "didn't help: no more tries in this check"); eq(saved(), "OLD", "didn't help: nothing saved"); eq(acc.key, "OLD", "didn't help: nothing changed")
    x, seen = go{ ["/api/display"] = 404, ["/api/setup"] = 404 }; eq(seen, "/api/display OLD, /api/setup", "not registered any more"); eq(x.final, true, "not registered: final"); eq(saved(), "OLD", "not registered: nothing saved"); eq(x.why, "the server doesn't know this Kindle any more", "not registered: says so")
    x, seen = go{ ["/api/display"] = 404, ["/api/setup"] = '{ status = 200, api_key = "OLD" }' }; eq(seen, "/api/display OLD, /api/setup", "the same key: no use trying it again")
    x, seen = go{ ["/api/display"] = forgot("NEW"), ["/api/setup"] = NEW }; eq(x.ok, false, "healed, but the picture fails"); eq(saved(), "NEW", "the key was good: saved")
    x, seen = go{ file = '{"server": "https://trmnl.example", "key": "OLD"}', ["/api/display"] = 404, ["/api/setup"] = NEW }; eq(seen, "/api/display OLD", "written by hand: never asks"); eq(x.final, nil, "by hand: as before"); eq(x.why, "the server said HTTP 404", "by hand: as before")
    x, seen = go{ ["/api/display"] = 500, ["/api/setup"] = NEW }; eq(seen, "/api/display OLD", "a server in trouble: no new key"); x, seen = go{ ["/api/display"] = '{ status = 0 }', ["/api/setup"] = NEW }; eq(seen, "/api/display OLD", "no screen yet: no new key"); eq(x.accepted, true, "no screen yet: accepted")
    -- upright: the second entry's key and id, and never a new key
    local UPFILE = '{"server": "https://trmnl.example", "key": "OLD", "paired": true, "id": "AA:BB:CC:00:11:24", "upright_key": "UPKEY", "upright_id": "AA:BB:CC:00:11:23"}'
    eq(Net.upright(Net.account(PATH, json)), nil, "no upright key: no upright entry")
    x, seen = go({ file = UPFILE, ["/api/display"] = SHOW, ["/p.png"] = PNG }, nil, { upright = true }); eq(x.ok, true, "upright: a picture: " .. tostring(x.why)); eq(seen, "/api/display UPKEY, /p.png", "upright: its own key"); eq(asked[1].h.ID, "AA:BB:CC:00:11:23", "upright: its own id")
    x, seen = go({ file = UPFILE:gsub(', "upright_id": "[^"]*"', ""), ["/api/display"] = SHOW, ["/p.png"] = PNG }, nil, { upright = true }); eq(asked[1].h.ID, "AA:BB:CC:00:11:24", "upright, no id of its own: the main one")
    x, seen = go({ file = UPFILE:gsub(', "upright_id": "[^"]*"', ""):gsub(', "id": "[^"]*"', ""), ["/api/display"] = SHOW, ["/p.png"] = PNG }, nil, { upright = true }); eq(asked[1].h.ID, "AA:BB:CC:00:11:22", "upright, no ids: the Kindle's address")
    for _, d in ipairs({ 404, "{ status = 500 }" }) do
        x, seen, acc = go({ file = UPFILE, ["/api/display"] = d, ["/api/setup"] = NEW }, nil, { upright = true })
        eq(seen, "/api/display UPKEY", "upright, unknown (" .. d .. "): never asks for a key"); eq(raw(), UPFILE, "upright, unknown: the file isn't touched"); eq(acc.key, "UPKEY", "upright, unknown: nothing changed")
    end
    x, seen = go{ file = UPFILE, ["/api/display"] = forgot("NEW"), ["/api/setup"] = NEW, ["/p.png"] = PNG }; eq(seen, "/api/display OLD, /api/setup, /api/display NEW, /p.png", "sideways with an upright entry: renewed as before")
    eq(saved(), "NEW", "renewed: saved"); eq(Net.account(PATH, json).upright_key, "UPKEY", "renewal keeps the upright key"); eq(Net.account(PATH, json).upright_id, "AA:BB:CC:00:11:23", "and its id")
    x, seen = go{ file = '{"server": "https://trmnl.example", "key": "OLD", "paired": true, "turn": 0}', ["/api/display"] = forgot("NEW"), ["/api/setup"] = NEW, ["/p.png"] = PNG }
    eq(saved(), "NEW", "turn 0: renewed"); eq(Net.account(PATH, json).turn, 0, "renewal keeps turn 0")
    eq(Net.upright(Net.account(PATH, json)), nil, "turn 0: no upright entry made up")
    put('{"server": "https://trmnl.example", "key": "OLD", "paired": true, "id": "AA:BB:CC:00:11:24", "upright_key": "UPKEY", "upright_id": "AA:BB:CC:00:11:23"}')
    eq(Net.upright(Net.account(PATH, json)).plan, nil, "upright: pictures only"); eq(Net.upright(Net.account(PATH, json)).log, nil, "upright: no log")
    -- someone changed the file meanwhile
    answers = {}; x = go({ ["/api/display"] = function(h) put('{"server": "https://other.example", "key": "THEIRS", "sever": 1}'); return forgot("NEW")(h) end, ["/api/setup"] = NEW, ["/p.png"] = PNG }); eq(raw(), '{"server": "https://other.example", "key": "THEIRS", "sever": 1}', "a file changed by hand meanwhile isn't touched")
    -- the child died half way
    written = "ok 5 100 0 -\nabc"; modules["ffi/util"].runInSubProcess = function(fn) return 99, 7 end
    local _, y = (function() local e = Net.env({ server = "x", key = "k" }, {}); return e.poll(e.spawn("setup")) end)(); eq(y.why, "the download stopped", "half an answer is none")
end

os.execute("rm -rf " .. dir)
print(("%d passed, %d failed"):format(pass, fail)); os.exit(fail == 0 and 0 or 1)
