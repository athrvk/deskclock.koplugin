-- A made-up plan and time helper, shared by the My day tests.
local F = {}

function F.base()
    return { v = 1, items = {
        lunch  = { at = "12:45", text = "Lunch" },
        run    = { at = "18:10", text = "Run", days = "mon-fri",
                   remind = { before = 20, text = "Pack up. Run in {min} min", alert = { flash = 3, blink = 2, brightness = 80 } } },
        supper = { at = "19:30", text = "Supper" },
        free   = { at = "20:15", ["until"] = "22:30", text = "Free time" },
        tea    = { at = "22:30", text = "Tea" },
        sleep  = { at = "00:30", text = "Lights out", remind = { before = 15, text = "Lights out in {min} min" } },
      },
      dates = { ["2026-12-16"] = { items = { run = { at = "17:30" }, supper = { off = true } } } } }
end

-- at("2026-12-14", "18:10") or "18:10:05": local time as an epoch.
function F.at(date, hm)
    local y, mo, d = date:match("(%d+)-(%d+)-(%d+)")
    local h, mi, s = hm:match("(%d+):(%d+):?(%d*)")
    return os.time{ year = tonumber(y), month = tonumber(mo), day = tonumber(d),
        hour = tonumber(h), min = tonumber(mi), sec = tonumber(s) or 0 }
end

return F
