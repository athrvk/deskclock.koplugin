# Desk clock for KOReader

**A calm clock for your desk that knows your day, so you can leave your phone in another room.**

It turns your Kindle into an e-ink clock that shows the time and one thing more: what's next. *Supper 7:30.* When it's time to go, it tells you. There's nothing to scroll and nothing to check.

- **25 clock faces** on a paper-like screen that doesn't glow.
- **[What's next](#whats-next):** one line with the next thing in your day, and reminders you can't miss.
- **[Your TRMNL screen](#trmnl)** beside the clock, all day or when your list says (Kindle only).
- **A timer and a focus timer,** one tap away.
- **Weeks on one charge.** Between minutes the Kindle deep-sleeps, drawing about 2–3 mA: roughly three weeks in our tests, with the frontlight off. On a charger it can run for good.

Everything but the clock is optional. It works without an account and without Wi-Fi.

![The six Digits faces](docs/faces-preview.png)

<p align="center">
  <a href="https://github.com/athrvk/deskclock.koplugin/releases/latest"><b>⬇ Download the latest release</b></a>
  &nbsp;·&nbsp; <a href="#install">Install in a minute</a>
  &nbsp;·&nbsp; <a href="#all-25-faces">See all 25 faces</a>
</p>

## Why you'll like it

- 🧭 **It answers the question you pick up your phone for.** The time, and what's next. You write your day down once; the clock shows the right line all day and stays quiet at night.
- 🔔 **Its reminders are hard to miss and easy to dismiss.** The whole screen turns black with a few words: *Pack up. Run in 20 min*. If you like, the screen flashes and the front light blinks. One tap and it's gone.
- 📖 **It leads you back to your book.** In the evening, the cover of the book you're reading can stand beside the clock, with how far you are.
- 🪧 **It can show your [TRMNL](https://trmnl.com) screen,** with the live clock in it, all day or when your list says (Kindle only). [How](#trmnl). The plugin works with TRMNL, but isn't made by them.
- 🕰 **It looks like a real object on your desk.** E-ink has no backlight and no flicker. The faces range from word clocks and a chalkboard to a newspaper front page and a funhouse-mirror dial.
- 🔋 **It barely touches the battery.**
  - The Kindle sleeps between minutes and wakes itself on a hardware alarm.
  - It goes online only for what you set up, a few times a day. Without that, never.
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
  - Choose `5`, `10` or `20` min. While it runs, `+5 min` adds time.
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

## What's next

The clock can show the next thing in your day, in one line under any face: **Supper 7:30**. While something with an end runs, it says so: **Free time until 10:30**.

**Reminders** take over the whole screen, black and white swapped, until you tap them away or the event starts: *Pack up. Run in 20 min*. If the Kindle sleeps, press the power button first. As it appears, it can flash the screen and blink the front light.

It needs no Wi-Fi and no extra wake-ups: the line changes with the normal minute update. If you like, the list can also [come from TRMNL](#trmnl) (Kindle only).

**To set it up:**
1. Write a list of your day in a file called `deskclock-plan.json`. Start from [docs/my-day-example.json](docs/my-day-example.json).
2. Copy it into KOReader's `settings` folder (on a Kindle, `koreader/settings/`).
3. That's it: the clock shows it from the next minute on.

**In the list:**

| Part | Meaning |
|---|---|
| `items` | Your normal days. Each item has a name of your choice, such as `run`. |
| `at`, `text` | When, in 24-hour time, and the words on screen (at most 40 characters) |
| `until` | Optional end time |
| `days` | Optional, such as `"mon-fri"` or `"sat,sun"`. Without it: every day. |
| `remind` | Optional reminder: `before` (minutes, 1 to 120), `text` (`{min}` becomes the minutes left) and `alert` |
| `look`, `looks` | Optional: which face, and where it goes (see below) |
| `fetch`, `grid` | Optional: when to go online, and when to show your TRMNL screen (see [below](#trmnl)) |
| `dates` | Changes for one date: a new time, an extra item, or `"off": true` to skip one. A date can also have its own `look`, `looks`, `fetch` and `grid`. |

**`alert`** is what happens once, when the reminder appears. Leave it out for a silent one:

```json
"remind": {
  "before": 20,
  "text": "Pack up. Run in {min} min",
  "alert": {"flash": 3, "blink": 3, "brightness": 80}
}
```

| Part | Values | Meaning |
|---|---|---|
| `flash` | 0 to 5 | How many times the screen swaps black and white |
| `blink` | 0 to 5 | How many times the front light gets brighter, then goes back (Kindle only) |
| `brightness` | 10 to 100 | How bright a blink gets, in % (100 if you leave it out) |

- **The light never stays up.** It returns to the level you had after every blink, to off if it was off, and even if KOReader crashes in the middle.
- A blink is always clearly brighter than your level. If the light is already at full, it's left alone.
- At most 4 alerts a day. A reminder that appears in quiet hours gives none.

**`look`** sets how the clock looks, and **`looks`** changes that at certain times:

```json
"look": {"face": "serif", "clock": "left"},
"looks": [
  {"from": "20:15", "to": "22:30", "face": "calligraphy", "clock": "full"}
]
```

| Part | Values | Meaning |
|---|---|---|
| `face` | the face's name in the menu, in lower case with dashes, such as `desk-gazette` | The clock face. Leave it out to keep the one you picked. |
| `clock` | `full`, `left`, `right` | Where the clock goes: the whole screen, or one half |
| `line` | `bottom`, `top`, `left`, `right`, `off` | Where the line goes. Leave it out and it goes below, or in the other half. |
| `cover` | `true`, `false` | Show the cover of the book you're reading in the other half (see below) |
| `from`, `to`, `days` | as in `items` | Only in `looks`: when. `22:00` to `07:00` runs through the night. |

- A window in `looks` goes on top of `look`: what it leaves out stays as it was. If two overlap, the first one in the list counts. There can be 10.
- A date's own `look` goes on top of the usual one, and its `looks` replaces the usual ones. For one look all day, give that date `"looks": []` as well.
- **A face you pick yourself wins,** until the list asks for a different one.
- The halves are for a Kindle standing sideways. Upright, the clock always gets the full width: the whole screen, or the top or bottom half beside a cover.
- With `"line": "off"`, reminders still show.
- To keep your own face and layout, leave `look` and `looks` out.

**`cover`** puts your book beside the clock, with a thin bar for how far you are:

```json
"looks": [
  {"from": "21:00", "to": "23:00", "cover": true}
]
```

- Use it at any time of day: an evening invitation to read, or something nicer than an empty half while you work.
- It's the book you had open last in KOReader. The line moves under the clock.
- There's no cover for a book you finished, or one you told KOReader to keep off the sleep screen. You then get the normal look.
- The clock goes to the left, unless you add `"clock": "right"`. Upright, left is the top half and right the bottom one.
- Your TRMNL screen, a timer and a reminder go before it.

The exact rules for the whole file are in [docs/my-day.schema.json](docs/my-day.schema.json) (a JSON Schema). Editors such as VS Code use it to complete and check your list as you type.

**Good to know:**
- A day runs from 4 am to 4 am, so 00:30 belongs to the evening before. An item can't run past 4 am.
- A list has at most 30 items and 5 kB. It is only read, never run.
- If a new list has a mistake, the clock says so for 10 minutes and keeps using the last good one. **Desk clock › TRMNL › Sync with TRMNL** tells you what's wrong (on other devices, **What's next › About your list**).
- To remove the list, delete the file. (If the clock goes online, see below.)
- A reminder goes away when its event starts, or after 30 minutes.
- **Quiet at night** (midnight to 7 am, changeable in the menu) hides the line, stops alerts and keeps the clock offline. Reminders still show.

## TRMNL

*Kindle only, and off until you set it up.* The clock can show your [TRMNL](https://trmnl.com) screen all day, and get [what's next](#whats-next) from a TRMNL plugin, so you can change it from anywhere. Your own TRMNL server, such as [LaraPaper](https://github.com/usetrmnl/larapaper), works too.

**To show your TRMNL screen:**
1. With Wi-Fi on, tap **Desk clock › TRMNL › Connect**. (With your own server, enter its address under **Advanced › Server** first.)
2. If the server doesn't know your Kindle yet, the clock shows the Kindle's address and what to do with it:
   - on trmnl.com, enter it under **Developer Perks** of your device;
   - on LaraPaper, switch on **Permit Auto-Join**.
3. That's it. The clock keeps asking for 5 minutes and connects by itself.

The screen shows only if it has [a place for the clock](#the-clock-in-the-picture): then it is up all day, with the clock in it, and at night you see only the clock. **Quiet at night** says when night is; with Quiet at night off, the screen shows all the time. A screen without that place is never shown, so the clock can't be hidden, also not by a server's welcome page. Connect ticks **Show TRMNL screen** the first time; after that, the checkbox is yours.

- **If you have your device's API key,** you can enter it with **Advanced › Type the API key**.
- **The picture is downloaded** every hour while the screen shows, about 17 times a day with the usual quiet hours (every half hour if it shows for less than about 11 hours). Never more than 24 checks a day. It is scaled to fit. Screens are made for a Kindle on its side: standing upright, you see only the clock, and it downloads no screen on its own, unless you add `upright_key` (see below).
- **To see your live clock in it,** give it [a place in the picture](#the-clock-in-the-picture).
- **If the server gives your device a new key,** a clock connected with the button asks for it by itself.
- **Disconnect** makes the clock forget the key. What's next stays.

**To get what's next from TRMNL, too:**
1. Make a private plugin with the **Webhook** strategy and send it your list as `merge_variables`.
2. On the Kindle, enter the plugin's ID under **TRMNL › Advanced › Plugin ID**. Anyone who has that ID can read your list, so keep it private.
3. Tap **Sync with TRMNL**. It tells you what came.

**Or write the file yourself.** All this is kept in `deskclock-account.json` in KOReader's `settings` folder. You need `plan`, or `server` and `key`, or all three:

```json
{
  "plan": "https://trmnl.com/api/custom_plugins/YOUR-PLUGIN-ID",
  "server": "https://trmnl.com",
  "key": "YOUR-DEVICE-KEY"
}
```

| Part | Meaning |
|---|---|
| `plan` | The plugin's address |
| `server`, `key` | For pictures: the server, and your device's API key |
| `id` | Optional: the device's MAC address, if it isn't this Kindle's own |
| `turn` | Optional, 90 or 270: if pictures show upside down, use 270 |
| `log` | Optional, `true`: after each check, send one line to your device's log on the server |
| `paired` | Written by **Connect**: the clock may ask for a new key when the server has forgotten this one |
| `upright_key` | Optional: the API key of a second device on the same server, one that draws its screens upright (not the same as `key`). The Kindle standing upright shows that one |
| `upright_id` | Optional: that second device's MAC address. Without it, the same as for the first |

With a file of your own, your list's `grid`, if it has one, says when the TRMNL screen shows.

**What the Kindle sends:** to connect, its Wi-Fi address. With each picture it asks for, your device's key and address, the screen size, the battery level, whether it's charging and the Wi-Fi signal: the same as TRMNL's own KOReader plugin. Your server shows these on its device page. With `"log": true` it also sends a line like "plan ok, battery 72%, Wi-Fi took 13 s" after every check, with the clock's version and the last error if earlier checks failed. Never your books or your place.

**When it goes online** can be part of the list:

```json
"fetch": ["07:50", "12:30", {"from": "16:30", "to": "17:10", "every": 20}, "20:30"],
"grid":  [{"from": "08:00", "to": "09:00", "days": "mon-fri"}]
```

- **`fetch`** lists exact times, and repeats with `every` (15 to 720 minutes). Without it: 07:50, 12:30, 16:50 and 20:30, or just the times for your TRMNL screen if there's no plugin ID.
- **A change reaches the clock at its next check.** A check takes up to a minute; the clock keeps showing the time.
- **The list on the server is the one that counts.** Each check replaces the file on the Kindle, so edit the list on the server. To stop, save **Plugin ID** empty first, then delete the file.
- **The clock's own limits always win:** at least 15 minutes between checks, none during **Quiet at night**, at most 24 a day, one a day below 15 % battery, and, with a plugin ID, never less than one a day. A list with more than 24 times in a day is refused as a mistake.
- **If a check fails,** it tries once more 5 minutes later, then waits for the next time. The list it has keeps working.
- **The clock never switches Wi-Fi on or off.** Deep sleep cuts the connection, and the clock asks the Kindle to connect again for each check and when you exit. It asks for the network it was on before, or a saved one in range. If Wi-Fi was off when you started the clock, it never goes online.

**`grid`** says when to show your TRMNL screen. A list that has it decides alone: the checkbox in the menu then doesn't count, and the menu says *Show TRMNL screen: when your list says*.

### The clock in the picture

For your live clock inside the TRMNL screen, give it a box of its own: a TRMNL mashup with this markup in one of its parts. Sideways, that is the left or right half (layouts 1Lx1R, 1Lx2R, 2Lx1R) or any quarter of 2x2. The other parts take your own plugins.

```html
<div style="position:absolute;inset:0;background:#000;padding:8px"><div style="width:100%;height:100%;background:#fff;padding:8px"><div style="width:100%;height:100%;background:#000"></div></div></div>
```

- The clock finds that black box and draws your face and the next item over it. Without a good box, the picture isn't shown and you get the normal view. **Sync with TRMNL** says so.
- **The rule for the box:** at least 40 % of the screen's width and 40 % of its height, and not more than about 2.3 times as long as it is wide, or the other way round. So a half across the screen's long side (a top half sideways, a left half upright) is refused: the clock would be tiny or stretched. The picture is fitted to the screen first: a quarter only passes if the server's picture has about the screen's shape. One of a very different shape can leave the quarter too small, and you get the normal view.
- With a plugin ID, the picture is downloaded at the last check before its window starts, and again at each check during the window. It is used for that day only, so put a check before the first window of the day.
- The box, and a list's `grid`, are for a Kindle that stands sideways, unless you add `upright_key` (below). Reminders still take over the whole screen.

**Upright:** the second device of `upright_key` must draw its screens upright. Give it a TRMNL mashup with the markup above in the top or bottom half (layouts 1Tx1B, 1Tx2B, 2Tx1B) or in any quarter of 2x2. Your plugins go in the other parts.

- Each check gets the screen for the way the Kindle stands, and the clock keeps one for each way. After you turn it, you see today's screen for that way, or the clock alone until the next check.
- The key of that device is never renewed by itself, and **Connect** doesn't set it up: write it into the file.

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
2. For the lowest drain, also tick **Battery › Turn the frontlight off while running**.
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
| `5`, `10` or `20` min, or `Focus` | Starts a timer |
| `‹` / `›`, or tap the name of the face | Switches to the previous or next face |
| **Sync** | Gets your TRMNL screen and what's next right away. It shows when the clock is connected to TRMNL and Wi-Fi was on when you started it |
| **Close clock** | Closes the clock and restores every setting it changed |
| Power button (while it deep-sleeps) | Wakes it and shows the controls; touch works for about 60 s |
| Power button, then a tap (while a reminder shows) | Dismisses the reminder |

The **Desk clock** menu:

- **Show the clock instead of sleeping** (when KOReader would idle-sleep);
- **TRMNL:** connecting, **Show TRMNL screen**, the quiet hours, and **Sync with TRMNL**;
- **Look:** clock face (by family), font and date line;
- **Weather and sun:** your location (for real sunrise and sunset), and the weather in °C or °F (for the Field Watch face);
- **Battery:** frontlight off, and the charge limit (shows the Smart charge limit plugin's setting, or how to get it). Under **Advanced:** deep sleep and the battery log.

12- or 24-hour time follows KOReader's own setting (*Settings › Time and date › 12-hour clock*). Every face follows it: in 12-hour mode the faces show AM or PM, and in 24-hour mode the word faces say the hour the 24-hour way (*"fifteen oh seven"*, *"quarter to midnight"*). The Letter grid stays 12-hour, with *in the afternoon* lit up. The Quiet dial has no AM/PM.

## Battery: measured, not guessed

**Setup:** Kindle Paperwhite 5 SE, firmware 5.19.2, face `d1_quiet`, Wi-Fi and frontlight off, off the charger. The figures come from the plugin's own battery log.

| Run | Build | Wakes / 10 min | Refused | Awake / 10 min | Average draw |
|---|---|---|---|---|---|
| Overnight 03:25–06:00, updating every 10 minutes | 1.1.0 | 1 | 0 | under 1 s | about 2 mA over the whole night |
| Morning 06:10–08:30 | 1.1.0 (2 s retry) | 17–19 | 7–9 | 14–18 s | about 3 mA |
| Daytime, background apps paused | 1.1.1 | 18 | 8 | 25 s | about 2.3 mA (one reading) |
| Daytime, nothing paused | 1.1.1 (0.5 s retry) | 16 | 6 | about 11 s | about 3 mA |

- **Overnight,** the battery went from 1412 to 1401 mAh in 5 h 13 min (82 % throughout).
- **The average-draw figures** come from the fuel gauge's average current, so treat them as rough.
- **"Three weeks" is an estimate:** a full battery of about 1700 mAh divided by about 3 mA. The frontlight (off in these runs; it's left as it is by default), the face and Wi-Fi all change the result.
- **Two savers are gone since 1.9:** updating every 10 minutes at night (it saves little, and the time could be 10 minutes wrong) and pausing background apps (no difference in these runs).
- **Wi-Fi was off in these runs.** Since 1.9 the clock leaves it as it is, and the first daytime readings that way were about 3 mA, too.

**Measure your own:** turn on **Battery › Advanced › Keep a battery log** (off by default). While the clock runs, it writes a CSV row to `/mnt/us/deskclock-battery.csv` every 10 minutes. Rows older than 30 days are removed when the clock starts, and **Clear battery log** deletes the file. The columns are:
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
- **Few flashes.** Each minute changes only the pixels that differ. Traces of old digits are cleaned every hour: softly where the screen can (REAGL), with a real black flash only about every 6 hours. Chalkboard and Horizon are too dark for the soft kind, so they flash each hour.
- **Times are wall-clock.** All times use `os.time()`, because the monotonic clock stops during suspend.
- **Power button:**
  - A press wakes it early. The clock spots this, cancels the alarm and stays awake for about 60 s so touch works.
  - KOReader's own power-button suspend is respected: the clock steps aside.
- **When suspend is refused,** it retries after 0.5 s, then every 2 s. After 5 refusals in a row it stays awake for 5 min.
  - On a Paperwhite 5 the kernel refuses about 1 wake in 3 with "Device or resource busy", about 2 s after the RTC wake, without logging a reason.
  - The quick retry always works.
- **Exit safety:** closing the clock restores every setting it changed: `preventScreenSaver`, the frontlight and the RTC alarm. Each step runs on its own, so one failure can't skip the rest.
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

With **Weather and sun › Find my location automatically** on, the Horizon face uses your location's real sunrise and sunset. They're calculated with the standard NOAA formula, which is accurate to within a minute or two.

- The location comes from your internet address. It is looked up at most once a week, when the clock starts on Wi-Fi.
- **This sends your public IP address to [ipinfo.io](https://ipinfo.io).**
- It's off by default. Without it, those faces show an estimate marked `~`. They also fall back to the estimate if the location doesn't match the Kindle's time zone, for example behind a VPN.

</details>

<details>
<summary><b>What the Field Watch face shows (privacy note)</b></summary>

- **Book and streak** come from KOReader's own Reading statistics plugin: how far you are in the book you read last, and how many days in a row you have read. They are read on the device and never sent anywhere. Without statistics, the face shows the week and the day of the year instead.
- **Weather** is off by default. Turn on **Weather and sun › Find my location automatically**, then **Show the weather** there.
  - When the clock starts while Wi-Fi is connected, it fetches an hourly forecast, at most every three hours. It never turns Wi-Fi on for this.
  - The clock then shows the forecast for each hour. It is a forecast, not a live reading.
  - One forecast lasts three to four days. After that, or with weather off, the face shows the next sunset or sunrise. Close and start the clock again to refresh it.
  - **This sends your approximate location (to about 10 km) and your public IP address to [open-meteo.com](https://open-meteo.com).** Weather data by Open-Meteo.com, [CC BY 4.0](https://creativecommons.org/licenses/by/4.0/).

</details>

## Compatibility

| Device | Status |
|---|---|
| Kindle Paperwhite 5 / Signature Edition (11th gen), firmware 5.19.2, KOReader v2026.07.1 | Tested |
| Other Kindles | Should work, but untested. Deep sleep needs `rtcwake` and `/dev/rtc0`. The battery readout and log use the `bd71827_bat` gauge, so they may be blank on other models. |
| Kobo, PocketBook, Android, desktop | The clock, faces and timers work. So does what's next, from a file. Deep sleep and TRMNL are for Kindles only. |

Portrait and landscape both work: the clock opens in whichever way KOReader is turned, and lays itself out again if you rotate while it's open.

> **Note:** deep sleep goes around the Kindle's power manager, `powerd`. It worked reliably in testing, but treat it as experimental. If anything misbehaves, turn off *Battery › Advanced › Deep sleep between minutes* in the menu. A reboot, or holding power for about 40 s, always recovers the device.

**Tried it on another device?** Please [open an issue](https://github.com/athrvk/deskclock.koplugin/issues) and say how it went; it helps everyone. If you enjoy the clock, a ⭐ on the repo is much appreciated.

## Development

The pure logic has no KOReader dependencies, so you can unit-test it with plain LuaJIT:

```sh
cd tests && TZ=UTC luajit test_logic.lua   # the logic tests
for t in test_*.lua; do TZ=UTC luajit $t; done   # all of them
```

`test_myday.lua` runs the real `main.lua` on a pretend Kindle with virtual time (`sim.lua`).

| File | Role |
|---|---|
| `main.lua` | Plugin entry, menu, controller (sleep loop, timer, restore) |
| `deskclock_screen.lua` | Full-screen widget: Digits faces, countdown, control strip, the face hook |
| `deskclock_controls.lua` | Where the buttons go that a tap shows |
| `deskclock_draw.lua` | Drawing toolkit for faces: fonts, text, discs, rings, lines |
| `deskclock_faces_*.lua` | The Dials, Type and Ambient face families |
| `deskclock_logic.lua` | Pure time, wake, timer, focus (pomodoro), word-clock and sunrise logic |
| `deskclock_plan.lua`, `deskclock_planfile.lua`, `deskclock_day.lua` | What's next: checks the list, keeps the last good one, decides what to show |
| `deskclock_connect.lua`, `deskclock_pair.lua` | The TRMNL menu, and the steps of connecting |
| `deskclock_net.lua`, `deskclock_online.lua`, `deskclock_checks.lua` | Going online: the requests, one check from start to finish, and when |
| `deskclock_wifi.lua` | Asks the Kindle to connect again after deep sleep |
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
```

## Licence

- **Code:** [AGPL-3.0](LICENSE), the same as KOReader.
- **Fonts** in `fonts/`: [SIL Open Font License 1.1](fonts/OFL.txt). They are unmodified files from Google Fonts. See `fonts/README.txt`.
