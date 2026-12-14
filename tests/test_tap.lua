-- Taps on the clock: the real deskclock_screen.lua without KOReader.
-- Run: cd tests && TZ=UTC luajit test_tap.lua
package.path = "./?.lua;../?.lua;" .. package.path
local pass, fail = 0, 0
local function eq(a, b, msg)
    if a == b then pass = pass + 1 else
        fail = fail + 1
        print(("FAIL %s: got %s, want %s"):format(msg, tostring(a), tostring(b)))
    end
end
local function new(_, o) return o end
local face = { ftsize = { getHeightAndAscender = function() return 100, 80 end, hasGlyph = function() return false end }, size = 10, orig_size = 10 }
for name, v in pairs({
    ["ffi/blitbuffer"] = setmetatable({ gray = function(g) return g end }, { __index = function() return 0 end }),
    device = { screen = { getWidth = function() return 1648 end, getHeight = function() return 1236 end } },
    ["ui/font"] = { getFace = function() return face end }, ["ui/geometry"] = { new = new }, ["ui/gesturerange"] = { new = new },
    ["ui/rendertext"] = {}, ["ui/uimanager"] = {}, ["ui/widget/textwidget"] = { new = new },
    ["ui/widget/container/inputcontainer"] = { extend = function(base, o) o.__index = o; return setmetatable(o, { __index = base }) end },
    logger = { info = print, warn = print, err = print, dbg = function() end },
}) do package.loaded[name] = package.loaded[name] or v end
local CS = require("deskclock_screen")

-- Tap where "Exit" is. o: view, timer, controls (shown). Returns the controller's calls.
local function tap(o)
    local calls = {}
    local c = { timer = o.timer or {} }
    function c.now() return 1000 end
    function c.dayView() return o.view end
    function c.controlsVisible() return o.controls or false end
    for _, name in ipairs({ "dismissReminder", "dismissDone", "showControls", "hideControls", "touched", "action" }) do
        c[name] = function(_, id) calls[#calls + 1] = name .. (id and " " .. tostring(id) or "") end
    end
    local s = setmetatable({ controller = c, buttons = { { x = 0, y = 0, w = 200, h = 200, id = "exit" } }, strip_y = 0 }, { __index = CS })
    s:tapUnsafe({ pos = { x = 100, y = 100 } })
    return table.concat(calls, ", ")
end
local reminder = { reminder = { key = "k", text = "Pack up" } }
eq(tap{ view = reminder }, "dismissReminder", "a reminder: any tap dismisses it")
eq(tap{ view = reminder, controls = true }, "dismissReminder", "even on the Exit button")
eq(tap{ view = reminder, timer = { done_until = 2000 } }, "dismissReminder", "before a finished timer")
eq(tap{ view = { line = { label = "Lunch" } } }, "showControls", "no reminder: the controls, as before")
eq(tap{}, "showControls", "My day off: the controls, as before")
eq(tap{ controls = true }, "action exit", "My day off: buttons work")
eq(tap{ timer = { done_until = 2000 } }, "dismissDone", "My day off: Done is dismissed")

print(("%d passed, %d failed"):format(pass, fail)); os.exit(fail == 0 and 0 or 1)
