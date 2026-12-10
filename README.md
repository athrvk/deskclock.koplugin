# Desk clock for KOReader

A battery-friendly desk clock for KOReader on Kindle. It has 26 clock faces and a one-tap timer. Between minute updates, the Kindle deep-sleeps and wakes itself on an RTC alarm, so a clock on your desk uses as little battery as possible. An optional charge limit keeps the battery between 40 % and 80 % while it sits on a charger.

![The six Digits faces](docs/faces-preview.png)

## Features

- **26 clock faces in four families.** Switch with `‹ face ›`, or pick one from the menu, grouped by family.

  **Digits:**

  | Face | Font | Layout |
  |---|---|---|
  | Classic | Inter | `21:45` on one line |
  | Classic Stacked | Inter | hours stacked over minutes |
  | Serif | Fraunces | hours stacked over minutes |
  | Bold | Inter Black | hours stacked over minutes |
  | Handwritten | Caveat | hours stacked over minutes |
  | Calligraphy | Kaushan Script | hours stacked over minutes |
  | Words | Dancing Script | *"eleven / forty / seven"* |
  | Serif Left | Fraunces | stacked, flush left |
  | Calligraphy Right | Kaushan Script | stacked, flush right |
  | Handwritten Staggered | Caveat | hours left, minutes right |
  | Bold Corners | Inter Black | hours top-left, minutes bottom-right |

  The Words face sizes itself every minute to fill the screen.

  ![Classic Stacked and the aligned faces](docs/faces-aligned.png)

  **Dials:** Quiet (a hairline dial with an italic hour), Platform (a station clock), Sixty (a ring of 60 ticks), Daylight (a 24-hour dial with today's daylight) and Orbit (minute and hour orbits).

  **Type:** Letter grid (a word clock in a letter grid), Fuzzy time (*"nearly ten past ten"*), Poster (giant minutes), Desk Gazette (a newspaper front page for each hour) and Typewriter (a desk log of the last minutes).

  **Ambient:** Day Grid (the day as a grid of 10-minute cells), Flip Deck (flip-clock cards), Tear-off (a desk calendar page), Horizon (the sun over a horizon, light by day, dark by night) and Tally Wall (tally marks for the minutes).
- **Only the time on screen.** A tap shows a control strip for 10 seconds:
  - **Timer:** `5 / 10 / 20 min` and `Focus`; while a timer runs, `+5 min` and `Cancel` (Focus: `Pause` / `Resume` and `Cancel`).
  - **Face:** `‹ face ›` to switch faces.
  - **Exit**, plus the battery level.
- **One-tap timer:**
  - It shows the minutes left inside a ring of ticks, one per minute (finer for short timers). Used-up minutes fade to small grey dots, so the ring shows at a glance how much is left. A small clock sits underneath.
  - When it ends, the screen flashes and then shows "Done". The device has no speaker.
- **Focus timer:** 25 min of **FOCUS**, then a 5 min **BREAK**, with a 15 min **LONG BREAK** after the fourth round, then "Done". It uses the same ring, with the phase word in the face's own font instead of the clock. Breaks are drawn white on black, so they read as a break at a glance. The screen flashes at each change; paused minutes turn grey. It can be paused or cancelled. If KOReader's own sleep made it miss a phase, it stops.

  ![Countdown screens: break, focus, paused, plain timer](docs/countdown.png)
- **Real sunrise and sunset (optional):** with *Find my location automatically* on, the Daylight and Horizon faces use your location's real times (the standard NOAA formula, within a minute or two). The location comes from your internet address, looked up at most once a week when the clock starts on Wi-Fi; this sends your public IP address to [ipinfo.io](https://ipinfo.io). Off by default; without it (or if the location doesn't match the Kindle's time zone, for example behind a VPN) those faces show an estimate marked `~`.
- **Display options:**
  - a small date line;
  - any font from KOReader's font list in place of the face's font. The menus show each face and font in its own typeface.
- **12/24-hour time** follows KOReader's own setting (*Settings › Time and date › 12-hour clock*).
- **Battery saving (Kindle):**
  - deep sleep between updates;
  - Wi-Fi off while the clock runs;
  - optional 10-minute updates at night (01:00–06:00);
  - an optional battery log in CSV, so you can measure the drain.
- **Charge limit (Kindle, optional, off by default):** while the clock runs on a charger, charging pauses at 80 % and resumes at 40 %. It works on USB and on a Qi charger; see [Charge limit](#charge-limit-kindle).

![Word clock](docs/words-preview.png)

| Dials | Type | Ambient |
|---|---|---|
| ![Dials faces](docs/faces-dials.png) | ![Type faces](docs/faces-type.png) | ![Ambient faces](docs/faces-ambient.png) |

## Install

1. Download `deskclock.koplugin-vX.Y.Z.zip` from the [latest release](https://github.com/athrvk/deskclock.koplugin/releases/latest).
2. Unzip it into `koreader/plugins/` on your device, so you get `koreader/plugins/deskclock.koplugin/`. If you download the repository instead (**Code › Download ZIP**), rename the folder from `deskclock.koplugin-main` to `deskclock.koplugin`.
3. Restart KOReader.
4. Open the **Tools** menu (🛠) › **Desk clock**, then tap **Start desk clock**.

The plugin is also tagged `koreader-plugin`, so you can find and install it with the community [AppStore plugin](https://github.com/omer-faruq/appstore.koplugin).

## Using it

| Action | What happens |
|---|---|
| Tap the screen (while awake) | Shows the control strip for 10 s |
| Tap `5` / `10` / `20 min` | Starts a timer |
| `‹` / `›`, or tap the face name | Switches to the previous / next face |
| **Exit** | Closes the clock and restores Wi-Fi and the other settings |
| Power button (while it deep-sleeps) | Wakes it and shows the controls; touch works for about 60 s |

You can also set the following in the **Desk clock** menu:
- clock face (by family) and font;
- date line;
- deep sleep, and Wi-Fi off;
- frontlight off;
- night thinning;
- battery log;
- charge limit;
- finding your location for real sunrise and sunset;
- pausing background apps (experimental).

## How the battery saving works (Kindle)

- **Each minute:**
  1. The clock draws the new time and waits for the e-ink refresh to finish.
  2. It suspends to RAM with `rtcwake -d /dev/rtc0 -m mem`. The alarm is set for the next minute, or for the end of a timer, whichever comes first.
  3. A whole suspend-and-resume cycle takes about 0.3 s.
- **Times are wall-clock.** All times use `os.time()`, because the monotonic clock stops during suspend.
- **Power button:**
  - A press wakes it early. The clock spots this, cancels the alarm and stays awake about 60 s for touch.
  - KOReader's own power-button suspend is respected: the clock steps aside.
- **When suspend is refused,** it retries after 0.5 s, then every 2 s, and after 5 refusals in a row it stays awake for 5 min. On a Paperwhite 5 the kernel refuses about 1 wake in 3 with "Device or resource busy", about 2 s after the RTC wake, without logging a reason. The quick retry always works.
- **Exit safety:** Exit restores every setting it changed (Wi-Fi, `preventScreenSaver`, frontlight, charging, the RTC alarm, paused apps), each step on its own, so one failure can't skip the rest.
- **Crash safety:** what it changes is first saved to `koreader/settings/deskclock.state`, so it survives a reboot. If KOReader dies without a clean exit, a small watchdog script in `/tmp` restores it straight away; otherwise the next KOReader start does.

Battery log: `/mnt/us/deskclock-battery.csv`. It gets a row every 10 min, with columns for:
- battery %, charge, current, voltage and temperature;
- the PMIC coulomb counter;
- wakes, early wakes and failed suspends;
- seconds slept and seconds awake.

### Measurements (Paperwhite 5 SE, fw 5.19.2, 2026-12-10)

Face `d1_quiet`, Wi-Fi and frontlight off, off the charger, taken from the battery log.

| Run | Build | Wakes / 10 min | Refused | Awake / 10 min | Average draw |
|---|---|---|---|---|---|
| Overnight 03:25–06:00, night thinning on | 1.1.0 | 1 | 0 | under 1 s | about 2 mA over the whole night |
| Morning 06:10–08:30 | 1.1.0 (2 s retry) | 17–19 | 7–9 | 14–18 s | about 3 mA |
| Daytime, background apps paused | 1.1.1 | 18 | 8 | 25 s | about 2.3 mA (one reading) |
| Daytime, nothing paused | 1.1.1 (0.5 s retry) | 16 | 6 | about 11 s | about 3 mA |

Overnight, the battery went from 1412 to 1401 mAh in 5 h 13 min (82 % throughout). The average-draw figures come from the fuel gauge's average current, so treat them as rough.

**Pause background apps** (experimental) made no difference to refused suspends or awake time in these runs, so it stays off by default.

## Charge limit (Kindle)

Keeping a battery at 100 % all day wears it faster. With **Charge limit** on, while the clock runs:

- At **80 %** on a charger, charging pauses:
  - **USB:** the PMIC's charge switch (`bd71827_bat/charging`) is turned off.
  - **Qi:** the wireless receiver is switched off (`Wireless/input_current_limit`, the receiver's enable pin, the same switch Amazon's thermal protection uses). The charger finds nothing to power and idles with its light off.
- At **40 %**, charging resumes. On Qi the charger starts again by itself within a few seconds; no need to lift the Kindle.
- **Exit, KOReader's own sleep, a crash and a reboot** always switch charging back on, but never over one of Amazon's thermal cut-offs.

Only switching off battery charging on Qi is *not* safe, and the plugin never does it: the charger keeps powering an idle receiver, the link drops in and out, and the receiver chip runs hot. If a Kindle's receiver doesn't react to the switch, the plugin turns the limit off by itself.

Tested on a Paperwhite 5 Signature Edition with a Qi charger; other models may not have these switches, in which case the option does nothing.

## Compatibility

| Device | Status |
|---|---|
| Kindle Paperwhite 5 / Signature Edition (11th gen), firmware 5.19.2, KOReader v2026.07.1 | Tested |
| Other Kindles | Should work. Deep sleep needs `rtcwake` and `/dev/rtc0`. The battery readout and log use the `bd71827_bat` gauge, so they may be blank on other models. Untested. |
| Kobo, PocketBook, Android, desktop | The clock, faces and timer work. Deep sleep and Wi-Fi control are turned off (Kindle only). |

> **Note:** deep sleep goes around the Kindle's power manager, `powerd`. It worked reliably in testing, but treat it as experimental. Turn off *Deep sleep between updates* in the menu if anything misbehaves. A reboot, or holding power for about 40 s, always recovers the device.

## Development

The pure logic has no KOReader dependencies, so you can unit-test it with plain LuaJIT:

```sh
cd tests && TZ=UTC luajit test_logic.lua   # 90 tests
```

| File | Role |
|---|---|
| `main.lua` | Plugin entry, menu, controller (sleep loop, timer, restore) |
| `deskclock_screen.lua` | Full-screen widget: Digits faces, control strip, the face hook |
| `deskclock_draw.lua` | Drawing toolkit for faces: fonts, text, discs, rings, lines |
| `deskclock_faces_*.lua` | The Dials, Type and Ambient face families |
| `deskclock_logic.lua` | Pure time, wake, timer, focus (pomodoro), word-clock and sunrise logic |
| `deskclock_location.lua` | The optional IP-based location lookup |
| `deskclock_sleeper.lua` | `rtcwake`, sysfs, `lipc`, battery, charge limit, crash-safe state and watchdog |

To preview faces on a PC (all families), `tools/preview` runs the real face code and renders it with the real fonts (Windows Python with Pillow, plus LuaJIT in WSL):

```sh
python tools/preview/render.py out/ all "10:08,21:45"   # PNGs plus a contact sheet
python tools/preview/render.py out/ all sweep           # every minute of the day, reports errors
```


## Licence

- **Code:** [AGPL-3.0](LICENSE), the same as KOReader.
- **Fonts** in `fonts/`: [SIL Open Font License 1.1](fonts/OFL.txt). They are unmodified files from Google Fonts. See `fonts/README.txt`.
