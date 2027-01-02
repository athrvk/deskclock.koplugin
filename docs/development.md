[← Back to the README](../README.md)

# Development

The pure logic has no KOReader dependencies, so you can unit-test it with plain LuaJIT:

```sh
cd tests && TZ=UTC luajit test_logic.lua   # the logic tests
for t in test_*.lua; do TZ=UTC luajit $t; done   # all of them
```

`test_power.lua` covers the power-button hook. `test_myday.lua` runs the real `main.lua` on a pretend Kindle with virtual time (`sim.lua`).

| File | Role |
|---|---|
| `main.lua` | Plugin entry, menu, controller (sleep loop, timer, restore) |
| `deskclock_screen.lua` | Full-screen widget: Digits faces, countdown, control strip, the face hook |
| `deskclock_controls.lua` | Where the buttons go that a tap shows |
| `deskclock_draw.lua` | Drawing toolkit for faces: fonts, text, discs, rings, lines |
| `deskclock_faces_*.lua` | The Dials, Type and Ambient face families |
| `deskclock_logic.lua` | Pure time, wake, timer, focus (pomodoro), word-clock and sunrise logic |
| `deskclock_plan.lua`, `deskclock_planfile.lua`, `deskclock_day.lua` | What's next: checks the list, keeps the last good one, decides what to show |
| `deskclock_topbar.lua` | The clock's icon in KOReader's top bar |
| `deskclock_connect.lua`, `deskclock_pair.lua` | The TRMNL menu, and the steps of connecting |
| `deskclock_net.lua`, `deskclock_online.lua`, `deskclock_checks.lua` | Going online: the requests, one check from start to finish, and when |
| `deskclock_wifi.lua` | Asks the Kindle to connect again after deep sleep |
| `deskclock_battery.lua` | The battery on the clock face: reads it, and draws it in each face's own style |
| `deskclock_cover.lua` | The cover of the book being read, beside the clock |
| `deskclock_location.lua` | The optional IP-based location lookup |
| `deskclock_reading.lua` | Book progress and reading streak, from KOReader's statistics |
| `deskclock_weather.lua` | The optional weather forecast |
| `deskclock_sleeper.lua` | `rtcwake`, sysfs, `lipc`, battery, crash-safe state and watchdog |

To preview faces on a PC (all families), `tools/preview` runs the real face code and renders it with the real fonts. It needs Windows Python with Pillow, plus LuaJIT in WSL.

```sh
python tools/preview/render.py out/ all "10:08,21:45"   # PNGs plus a contact sheet
python tools/preview/render.py out/ all sweep           # every minute of the day, reports errors
python tools/preview/render.py out/ all "10:08" land     # landscape screen
python tools/preview/render.py out/ all "10:08" date batt=72+ font=fonts/Anton-Regular.ttf   # date, battery (+ charging), another font
```
