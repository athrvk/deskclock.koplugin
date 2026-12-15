[← Back to the README](../README.md)

# What's next

The clock can show the next thing in your day, in one line under any face: **Supper 7:30**. While something with an end runs, it says so: **Free time until 10:30**.

**Reminders** take over the whole screen, black and white swapped, until you tap them away or the event starts: *Pack up. Run in 20 min*. If the Kindle sleeps, press the power button first. As it appears, it can flash the screen and blink the front light.

It needs no Wi-Fi and no extra wake-ups: the line changes with the normal minute update. If you like, the list can also [come from TRMNL](trmnl.md) (Kindle only).

**To set it up:**
1. Write a list of your day in a file called `deskclock-plan.json`. Start from [my-day-example.json](my-day-example.json).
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
| `fetch`, `grid` | Optional: when to go online, and when to show your TRMNL screen (see [TRMNL](trmnl.md)) |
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

The exact rules for the whole file are in [my-day.schema.json](my-day.schema.json) (a JSON Schema). Editors such as VS Code use it to complete and check your list as you type.

**Good to know:**
- A day runs from 4 am to 4 am, so 00:30 belongs to the evening before. An item can't run past 4 am.
- A list has at most 30 items and 5 kB. It is only read, never run.
- If a new list has a mistake, the clock says so for 10 minutes and keeps using the last good one. **Desk clock › TRMNL › Sync with TRMNL** tells you what's wrong (on other devices, **What's next › About your list**).
- To remove the list, delete the file. (If the clock goes online, see [TRMNL](trmnl.md).)
- A reminder goes away when its event starts, or after 30 minutes.
- **Quiet at night** (midnight to 7 am, changeable in the menu) hides the line, stops alerts and keeps the clock offline. Reminders still show.
