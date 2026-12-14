# Desk clock for KOReader

**Turn your Kindle into a beautiful e-ink desk clock that runs for weeks on a charge.**

It has 25 hand-tuned clock faces, a one-tap timer and a focus (pomodoro) timer, all on a paper-like screen that doesn't glow. Between minute updates the Kindle deep-sleeps, drawing only about **2–3 mA**. In our tests that works out to roughly **three weeks on one charge** with the frontlight off. On a charger it can run indefinitely, with an optional charge limit ([Smart charge limit](https://github.com/athrvk/smartchargelimit.koplugin) plugin) to protect the battery.

![The six Digits faces](docs/faces-preview.png)

<p align="center">
  <a href="https://github.com/athrvk/deskclock.koplugin/releases/latest"><b>⬇ Download the latest release</b></a>
  &nbsp;·&nbsp; <a href="#install">Install in a minute</a>
  &nbsp;·&nbsp; <a href="#all-25-faces">See all 25 faces</a>
</p>

## Why you'll like it

- 🕰 **It looks like a real object on your desk.** E-ink has no backlight and no flicker. The faces range from word clocks and a chalkboard to a newspaper front page and a funhouse-mirror dial.
- 🔋 **It barely touches the battery.**
  - The Kindle sleeps between minutes and wakes itself on a hardware alarm.
  - Wi-Fi goes off while the clock runs.
  - At night, it can update every 10 minutes instead.
- 🍅 **It helps you focus.** One tap starts a 25/5 focus timer, shown as a calm ring of ticks. Breaks turn the screen white on black, so you know you're on a break without reading anything.
- 🌅 **It knows your sky.** The Horizon face can show your real sunrise and sunset (optional).
- 🔌 **It can live on any stand, or on a charger.** Prop it up anywhere, or snap it onto a MagSafe or Qi charging stand and leave it there. An optional limit (the separate [Smart charge limit](https://github.com/athrvk/smartchargelimit.koplugin) plugin) keeps the battery between 40 % and 80 %, switching the charger off and on by itself. [See the setup](#make-it-a-permanent-desk-clock).
- 💤 **It can be your lock screen.** Turn on *Show the clock instead of sleeping*, and when you put the Kindle down the clock takes over from KOReader's idle sleep. Press the power button and you're straight back on your page, just like waking it from sleep.
- 🛟 **It's safe.** Exiting, a crash or a reboot always puts every setting back the way it was.

## All 25 faces

Switch faces with `‹ face ›` on screen, or pick one from the menu. Every face fills the screen and is drawn crisp for e-ink.

**Digits:** big numerals in six typefaces, on one line, stacked, aligned or spelled out.

| Face | Font | Layout |
|---|---|---|
| Classic | Inter | `21:45` on one line |
| Classic Stacked | Inter | hours stacked over minutes |
| Serif | Fraunces | hours stacked over minutes |
| Bold | Inter Black | hours stacked over minutes |
| Handwritten | Caveat | hours stacked over minutes |
| Calligraphy | Kaushan Script | hours stacked over minutes |
| Serif Left | Fraunces | stacked, flush left |
| Calligraphy Right | Kaushan Script | stacked, flush right |
| Handwritten Staggered | Caveat | hours left, minutes right |
| Bold Corners | Inter Black | hours top-left, minutes bottom-right |
| Words | Dancing Script | *"eleven / forty / seven"*, one calm size all day |

![Classic Stacked and the aligned faces](docs/faces-aligned.png)

![Word clock](docs/words-preview.png)

| Dials | Type | Ambient |
|---|---|---|
| ![Dials faces](docs/faces-dials.png) | ![Type faces](docs/faces-type.png) | ![Ambient faces](docs/faces-ambient.png) |
| **Quiet:** a hairline dial with an italic hour<br>**Sixty:** a ring of 60 ticks<br>**Funhouse:** a full-screen dial of bent numerals, with the current hour in black | **Letter grid:** a word clock in a letter grid<br>**Fuzzy time:** *"nearly ten past ten"*<br>**Poster:** giant minutes<br>**Desk Gazette:** a newspaper front page for each hour<br>**Typewriter:** a desk log of the last minutes<br>**Lanky:** stretched digits edge to edge, with an oval colon | **Day Grid:** the day as 10-minute cells<br>**Horizon:** the sun over a horizon, light by day and dark by night<br>**Tally Wall:** tally marks for the minutes<br>**Chalkboard:** hatched chalk digits, with the month up the side<br>**Field Watch:** stacked digits with the weather, your book and your reading streak |

Want your own look? Any font from KOReader's font list can replace a face's font. The menus show each face and font in its own typeface. You can also add a small date line.

## Timers and focus

Only the time is on screen. **Tap** it and a control strip appears for 10 seconds.

![Countdown screens: break, focus, paused, plain timer](docs/countdown.png)

- **One-tap timer:**
  - Choose `5 / 10 / 20 min`. While it runs, `+5 min` adds time.
  - The minutes left sit inside a ring of ticks, one per minute. Used-up minutes fade to small grey dots.
  - When it ends, the screen flashes and shows "Done".
- **Focus:**
  - 25 min of **FOCUS**, then a 5 min **BREAK**, for four rounds.
  - Then a 15 min **LONG BREAK**, and "Done".
  - Breaks are drawn white on black.
  - Paused minutes turn grey.
  - The screen flashes at every change.
  - Pause, Resume and Cancel are each one tap away.
- **What if you close the clock mid-timer?** Nothing is lost. When you come back:
  - a running timer carries on;
  - a paused one stays paused;
  - one that ended while you were away is cleared quietly.

## Install

1. Download `deskclock.koplugin-vX.Y.Z.zip` from the [latest release](https://github.com/athrvk/deskclock.koplugin/releases/latest).
2. Unzip it into `koreader/plugins/` on your device, so you get `koreader/plugins/deskclock.koplugin/`. If you download the repository instead (**Code › Download ZIP**), rename the folder from `deskclock.koplugin-main` to `deskclock.koplugin`.
3. Restart KOReader.
4. Open the **Tools** menu (🛠) › **Desk clock**, then tap **Start desk clock**.

The plugin is also tagged `koreader-plugin`, so you can find and install it with the community [AppStore plugin](https://github.com/omer-faruq/appstore.koplugin).

**Tip:** for a clock that never needs unplugging, see [Make it a permanent desk clock](#make-it-a-permanent-desk-clock).

## Make it a permanent desk clock

**Any stand works.** Prop the Kindle up on a phone stand, a tablet stand, a book stand or a small easel, and start the clock. Because it sips so little power, it runs for weeks without a cable.

**For a clock you never charge by hand, use a charging stand:**
- **A MagSafe charger stand:** stick a thin metal or magnetic ring on the back of the Kindle, and it snaps on. The Kindle has no magnets of its own, so the ring is what holds it. Place the ring over the Kindle's charging coil; if it doesn't start charging, move the ring a little.
- **Any Qi wireless charging stand or pad** also works, as long as your Kindle has wireless charging (for example, the Paperwhite Signature Edition).
- **A USB cable** works on any Kindle.

**On a charger, turn on a charge limit:**
1. Install the [Smart charge limit](https://github.com/athrvk/smartchargelimit.koplugin) plugin and turn it on: **Settings › Device › Smart charge limit › Charge limit** (pause at 80 %, resume at 40 %).
2. For the lowest drain, also tick **Turn frontlight off while running** and **Update every 10 min at night (1-6 am)**.
3. Tap **Start desk clock**.

**What happens next:**
- **At 80 %, charging stops.** On a wireless charger, Smart charge limit switches off the Kindle's wireless receiver, so the charger has nothing to power and idles. On USB, it switches off battery charging.
- **At 40 %, charging starts again by itself,** within a few seconds. You never need to lift the Kindle off or replug it.
- **The charger is idle most of the time.** The clock draws only a few mA, so the battery takes days to fall from 80 % to 40 %, and it never sits at 100 % all day.
- **Exiting KOReader, KOReader's own sleep, a crash or a reboot** always turns charging back on. The desk clock asks Smart charge limit to check at every wake, so the limit keeps working while the clock deep-sleeps.

**Tested setup:** a Paperwhite 5 Signature Edition on a MagSafe charger stand with a metal ring.

## Using it

| Action | What happens |
|---|---|
| Tap the screen (while awake) | Shows the control strip for 10 s |
| `5` / `10` / `20 min`, or `Focus` | Starts a timer |
| `‹` / `›`, or tap the face name | Switches to the previous or next face |
| **Exit** | Closes the clock and restores Wi-Fi and every other setting |
| Power button (while it deep-sleeps) | Wakes it and shows the controls; touch works for about 60 s |

You can also set the following in the **Desk clock** menu:
- clock face (by family), font and date line;
- show the clock instead of sleeping (when KOReader would idle-sleep);
- deep sleep, Wi-Fi off and frontlight off;
- night thinning (10-minute updates from 01:00 to 06:00);
- battery log, and clearing it;
- charge limit (shows the Smart charge limit plugin's setting, or how to get it);
- finding your location (for real sunrise and sunset);
- the weather, in °C or °F (for the Field Watch face);
- pausing background apps (experimental).

12- or 24-hour time follows KOReader's own setting (*Settings › Time and date › 12-hour clock*). Every face follows it: in 12-hour mode the faces show AM or PM, and in 24-hour mode the word faces say the hour the 24-hour way (*"fifteen oh seven"*, *"quarter to midnight"*). The Letter grid stays 12-hour, with *in the afternoon* lit up. The Quiet dial has no AM/PM.

## Battery: measured, not guessed

**Setup:** Kindle Paperwhite 5 SE, firmware 5.19.2, face `d1_quiet`, Wi-Fi and frontlight off, off the charger. The figures come from the plugin's own battery log.

| Run | Build | Wakes / 10 min | Refused | Awake / 10 min | Average draw |
|---|---|---|---|---|---|
| Overnight 03:25–06:00, night thinning on | 1.1.0 | 1 | 0 | under 1 s | about 2 mA over the whole night |
| Morning 06:10–08:30 | 1.1.0 (2 s retry) | 17–19 | 7–9 | 14–18 s | about 3 mA |
| Daytime, background apps paused | 1.1.1 | 18 | 8 | 25 s | about 2.3 mA (one reading) |
| Daytime, nothing paused | 1.1.1 (0.5 s retry) | 16 | 6 | about 11 s | about 3 mA |

- **Overnight,** the battery went from 1412 to 1401 mAh in 5 h 13 min (82 % throughout).
- **The average-draw figures** come from the fuel gauge's average current, so treat them as rough.
- **"Three weeks" is an estimate:** a full battery of about 1700 mAh divided by about 3 mA. The frontlight (off in these runs; it's left as it is by default), the face and Wi-Fi all change the result.
- **Pause background apps** (experimental) made no difference in these runs, so it stays off by default.

**Measure your own:** turn on **Battery log › Keep a battery log** (off by default). While the clock runs, it writes a CSV row to `/mnt/us/deskclock-battery.csv` every 10 minutes. Rows older than 30 days are removed when the clock starts, and **Clear battery log** in the menu deletes the file. The columns are:
- battery %, charge, current, voltage and temperature;
- the PMIC coulomb counter;
- wakes, early wakes and failed suspends;
- seconds slept and seconds awake.

<details>
<summary><b>How the battery saving works</b></summary>

- **Each minute:**
  1. The clock draws the new time and waits for the e-ink refresh to finish.
  2. It suspends to RAM with `rtcwake -d /dev/rtc0 -m mem`. The alarm is set for the next minute, or for the end of a timer, whichever comes first.
  3. A whole suspend-and-resume cycle takes about 0.3 s.
- **Times are wall-clock.** All times use `os.time()`, because the monotonic clock stops during suspend.
- **Power button:**
  - A press wakes it early. The clock spots this, cancels the alarm and stays awake for about 60 s so touch works.
  - KOReader's own power-button suspend is respected: the clock steps aside.
- **When suspend is refused,** it retries after 0.5 s, then every 2 s. After 5 refusals in a row it stays awake for 5 min.
  - On a Paperwhite 5 the kernel refuses about 1 wake in 3 with "Device or resource busy", about 2 s after the RTC wake, without logging a reason.
  - The quick retry always works.
- **Exit safety:** Exit restores every setting it changed: Wi-Fi, `preventScreenSaver`, the frontlight, the RTC alarm and paused apps. Each step runs on its own, so one failure can't skip the rest.
- **Crash safety:** everything it changes is first saved to `koreader/settings/deskclock.state`, so it survives a reboot. If KOReader dies without a clean exit, a small watchdog script in `/tmp` restores the settings straight away; otherwise the next KOReader start does.

</details>

<details>
<summary><b>Charge limit (Kindle)</b></summary>

Keeping a battery at 100 % all day wears it faster. The charge limit is now a separate plugin, **[Smart charge limit](https://github.com/athrvk/smartchargelimit.koplugin)**, so it also works while you read, not only while the clock runs. It has the same safety rules (Qi: only the wireless receiver is switched off; exit, KOReader's own sleep, a crash and a reboot switch charging back on, never over Amazon's thermal cut-offs).

While the clock runs, it asks Smart charge limit to check at every wake (KOReader's own timers don't run while the clock deep-sleeps). With pauses and resumes, the battery log gets `charge_paused` / `charge_resumed` rows as before.

**Moving from Desk clock 1.3.0 or older:** those versions had the limit built in (*Charge limit: pause at 80 %, resume at 40 %* in the Desk clock menu). Install Smart charge limit: on its first start it takes over that setting (on/off and both levels). The Desk clock menu item now shows the plugin's setting, or *Install the Smart charge limit plugin* when it's missing. If a 1.3.0 run crashed or rebooted with charging paused, this version still switches charging back on at its next start.

</details>

<details>
<summary><b>Real sunrise and sunset (privacy note)</b></summary>

With **Sunrise and sunset › Find my location automatically** on, the Horizon face uses your location's real sunrise and sunset. They're calculated with the standard NOAA formula, which is accurate to within a minute or two.

- The location comes from your internet address. It is looked up at most once a week, when the clock starts on Wi-Fi.
- **This sends your public IP address to [ipinfo.io](https://ipinfo.io).**
- It's off by default. Without it, those faces show an estimate marked `~`. They also fall back to the estimate if the location doesn't match the Kindle's time zone, for example behind a VPN.

</details>

<details>
<summary><b>What the Field Watch face shows (privacy note)</b></summary>

- **Book and streak** come from KOReader's own Reading statistics plugin: how far you are in the book you read last, and how many days in a row you have read. They are read on the device and never sent anywhere. Without statistics, the face shows the week and the day of the year instead.
- **Weather** is off by default. Turn on **Sunrise and sunset › Find my location automatically**, then **Weather › Show the weather**.
  - When the clock starts while Wi-Fi is connected, it fetches an hourly forecast, at most every three hours. It never turns Wi-Fi on for this.
  - Wi-Fi then stays off, and the clock shows the forecast for each hour. It is a forecast, not a live reading.
  - One forecast lasts three to four days. After that, or with weather off, the face shows the next sunset or sunrise. Exit and start the clock again to refresh it.
  - **This sends your approximate location (to about 10 km) and your public IP address to [open-meteo.com](https://open-meteo.com).** Weather data by Open-Meteo.com, [CC BY 4.0](https://creativecommons.org/licenses/by/4.0/).

</details>

## Compatibility

| Device | Status |
|---|---|
| Kindle Paperwhite 5 / Signature Edition (11th gen), firmware 5.19.2, KOReader v2026.07.1 | Tested |
| Other Kindles | Should work, but untested. Deep sleep needs `rtcwake` and `/dev/rtc0`. The battery readout and log use the `bd71827_bat` gauge, so they may be blank on other models. |
| Kobo, PocketBook, Android, desktop | The clock, faces and timers work. Deep sleep and Wi-Fi control are turned off (Kindle only). |

Portrait and landscape both work: the clock opens in whichever way KOReader is turned, and lays itself out again if you rotate while it's open.

> **Note:** deep sleep goes around the Kindle's power manager, `powerd`. It worked reliably in testing, but treat it as experimental. If anything misbehaves, turn off *Battery and power › Deep sleep between minutes* in the menu. A reboot, or holding power for about 40 s, always recovers the device.

**Tried it on another device?** Please [open an issue](https://github.com/athrvk/deskclock.koplugin/issues) and say how it went; it helps everyone. If you enjoy the clock, a ⭐ on the repo is much appreciated.

## Development

The pure logic has no KOReader dependencies, so you can unit-test it with plain LuaJIT:

```sh
cd tests && TZ=UTC luajit test_logic.lua   # 189 tests
```

| File | Role |
|---|---|
| `main.lua` | Plugin entry, menu, controller (sleep loop, timer, restore) |
| `deskclock_screen.lua` | Full-screen widget: Digits faces, countdown, control strip, the face hook |
| `deskclock_draw.lua` | Drawing toolkit for faces: fonts, text, discs, rings, lines |
| `deskclock_faces_*.lua` | The Dials, Type and Ambient face families |
| `deskclock_logic.lua` | Pure time, wake, timer, focus (pomodoro), word-clock and sunrise logic |
| `deskclock_location.lua` | The optional IP-based location lookup |
| `deskclock_reading.lua` | Book progress and reading streak, from KOReader's statistics |
| `deskclock_weather.lua` | The optional weather forecast |
| `deskclock_sleeper.lua` | `rtcwake`, sysfs, `lipc`, battery, crash-safe state and watchdog |

To preview faces on a PC (all families), `tools/preview` runs the real face code and renders it with the real fonts. It needs Windows Python with Pillow, plus LuaJIT in WSL.

```sh
python tools/preview/render.py out/ all "10:08,21:45"   # PNGs plus a contact sheet
python tools/preview/render.py out/ all sweep           # every minute of the day, reports errors
python tools/preview/render.py out/ all "10:08" land     # landscape screen
```

## Licence

- **Code:** [AGPL-3.0](LICENSE), the same as KOReader.
- **Fonts** in `fonts/`: [SIL Open Font License 1.1](fonts/OFL.txt). They are unmodified files from Google Fonts. See `fonts/README.txt`.
