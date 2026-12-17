[← Back to the README](../README.md)

# Set it up with Claude (or any assistant)

This page is for an AI assistant that sets up or changes someone's desk clock, and for the person watching. It collects what the assistant must have at hand, and links to the details.

- **On the user's own server** (such as [LaraPaper](https://github.com/usetrmnl/larapaper)): the assistant can send and change the day list through the plugin's webhook address. The screen, the mashup and the playlist are made in the server's own pages; an assistant can do that only by running commands on the server, and only with the user's go.
- **On trmnl.com:** the day list goes to a Webhook plugin the same way. The screen, mashup and playlist are made on TRMNL's website, which this project has not tested; the user makes the account, adds the device and signs in.

## 1. What the assistant does, and what it doesn't

| Does | Doesn't |
|---|---|
| Makes and changes screens, mashups and playlists on the server | Touch the Kindle (no SSH, no file writes on it), unless the user asks for that one thing |
| Writes the day list and checks it against the schema | Print, log or commit API keys, plugin IDs, MAC addresses or what's in `deskclock-account.json` |
| Sends the list to the server's Webhook plugin | Make anything public, or change the server beyond the request, without asking first |
| Tells the user what to tap on the Kindle | Suggest scripts that switch the Kindle's Wi-Fi on or off. The clock never does that itself |

The plugin ID works like a password: anyone who has it can read the list. Keep it out of chats, files and commits.

## 2. The pieces

1. **A server:** trmnl.com, or the user's own, such as LaraPaper.
2. **A device entry** on it for the Kindle. Its playlist holds screens that each contain **the clock's box**.
3. **The Kindle plugin:** **Desk clock › TRMNL › Connect** links it to that device.
4. **Optional:** a private plugin with the **Webhook** strategy, holding the day list as `merge_variables`. Its ID goes under **TRMNL › Advanced › Plugin ID** on the Kindle.

The full user guide is [trmnl.md](trmnl.md). The list format is in [whats-next.md](whats-next.md), [my-day.schema.json](my-day.schema.json) and [my-day-example.json](my-day-example.json).

## 3. Set it up, step by step

**1. Connect (the user does this).** With Wi-Fi on, the user taps **Desk clock › TRMNL › Connect**. For their own server, they first enter its address under **Advanced › Server**. If the server doesn't know the Kindle yet, the clock shows its address: on trmnl.com, the user enters it under **Developer Perks** of the device; on LaraPaper, they switch on **Permit Auto-Join**. The clock keeps asking for 5 minutes.

**2. Make a screen with the clock's box.** Use a mashup. Put this markup, exactly, in one of its parts; the other parts take the user's own plugins:

```html
<div style="position:absolute;inset:0;background:#000;padding:8px"><div style="width:100%;height:100%;background:#fff;padding:8px"><div style="width:100%;height:100%;background:#000"></div></div></div>
```

| Kindle stands | Layouts that work | Box goes in |
|---|---|---|
| Sideways (the usual) | 1Lx1R, 1Lx2R, 2Lx1R, 2x2 | The left or right half, or any quarter of 2x2 |
| Upright (only with `upright_key` or `"turn": 0`) | 1Tx1B, 1Tx2B, 2Tx1B, 2x2 | The top or bottom half, or any quarter of 2x2 |

Upright works in one of two ways. Connect sets up neither: the user writes the file, or asks the assistant to ([trmnl.md](trmnl.md#the-clock-in-the-picture)).

- **Two device entries:** a second entry that draws upright screens, and its key as `upright_key` in `deskclock-account.json` on the Kindle. On trmnl.com that can cost a second licence.
- **One entry, either way up:** `"turn": 0` in `deskclock-account.json`, and the entry set to draw with no rotation, at the size of the way the Kindle stands. The clock tells the way by the picture's shape (wider than high: sideways; higher than wide: upright) and keeps today's screen for each way. A server that turns its pictures sends the same shape both ways, so `"turn": 0` must not be used with one.

To switch which way one entry draws, change its size and swap a half layout (1Lx1R and 1Tx1B); a 2x2 layout works both ways. Per server:

| Server | How | Tried |
|---|---|---|
| trmnl.com | a `byod_custom` device model, with `custom_width` and `custom_height` (`PATCH /api/devices/{id}`) | No. Unknown: the size limits, whether it uses the size the Kindle sends (always the upright size) over its own, whether it takes 16 greys (it has 2 colours by default), and how a mashup looks at that size |
| LaraPaper | a device model of its own with rotation 0 and the size; it ignores the size the Kindle sends | No, read in its code only |
| Terminus | a model of its own with rotation 0 | On a test server: both ways, the picture follows the model and each redraw gets a new name. With a Kindle: not yet |

The rule the clock checks: the box is at least **40 %** of the screen's width and 40 % of its height, and its long side is at most **2.3 times** its short side. So a half along the screen's long side (a top half sideways, a left half upright) is refused. Thirds are too small. There must be exactly one box. The picture is fitted to the screen first, so a quarter passes only if the server's picture has about the screen's shape. The picture must be a PNG of at most 2 MB.

**3. Put the screen in the device's playlist.** Only screens with a box are ever shown; any others are skipped, so the clock is never hidden.

**4. The day list (optional).** Write it in the `deskclock-plan.json` format: start from [my-day-example.json](my-day-example.json) and check it against [my-day.schema.json](my-day.schema.json) before sending. Then either:
- **send it** to the user's Webhook plugin (its webhook address on their server). The clock reads `merge_variables` as the list itself, or its `plan` member as an object or as JSON text:
  ```json
  {"merge_variables": {"v": 1, "items": {"lunch": {"at": "12:45", "text": "Lunch"}}}}
  ```
  A key sent as `null` is left out of the list the clock keeps. Use that to remove an item when the server merges new data into the old. The user enters the plugin's ID on the Kindle, once.
- **or place the file** in KOReader's `settings` folder (on a Kindle, `koreader/settings/deskclock-plan.json`). That is a write on the device: the user does it, or asks the assistant to. With a Plugin ID set, each check replaces this file with the server's list, so edit the list on the server.

**5. When it goes online.** In the list, `fetch` says when the clock checks (exact times, or `{"from", "to", "every"}` with `every` 15 to 720 minutes) and `grid` says when the TRMNL screen shows. With a plugin ID, put a check before the first `grid` window of the day: the picture is downloaded at the last check before a window and at each check during it. Details: [trmnl.md](trmnl.md#the-clock-in-the-picture).

## 4. Hard limits

The clock's own limits always win over the list.

| Limit | Value |
|---|---|
| Time between checks | at least 15 minutes |
| Checks a day | at most 24; one a day below 15 % battery; none in quiet hours |
| `fetch` | more than 24 times in a day is refused as a mistake; `every` 15 to 720 min |
| List size | at most 30 items and 5 kB |
| `looks` | at most 10 windows |
| `text` | at most 40 characters |
| `remind.before` | 1 to 120 minutes |
| Alerts | at most 4 a day; `flash` and `blink` 0 to 5; `brightness` 10 to 100 |
| Day | runs from 4 am to 4 am; an item can't run past 4 am |
| Quiet at night | midnight to 7 am unless the user changed it: no line, no alerts, no checks |

## 5. Check that it worked

The user taps **Desk clock › TRMNL › Sync with TRMNL** in the menu. (**Sync** on the clock's tap strip also checks, counts toward the 24 a day, and says on the strip what came.) What the menu's Sync can say:

| Message | Meaning, and the fix |
|---|---|
| Up to date. | All is well. |
| Your TRMNL screen has no space for the clock, so it isn't shown. | The picture has no box the clock accepts. Check the markup and the size rule in step 2. |
| *(server)* has no screen for this Kindle yet. Add one to its playlist there. | The device's playlist is empty: step 3. |
| To see your TRMNL screen, tap Show TRMNL screen. | The screen is fine but switched off, and no `grid` says when to show it. |
| Turn the Kindle on its side to see your TRMNL screen. | It stands upright and has no `upright_key` or `"turn": 0`; or, with `"turn": 0`, the server drew a sideways screen. |
| Stand the Kindle upright to see your TRMNL screen. | With `"turn": 0`: the server drew an upright screen, and the Kindle is on its side. |
| Your new list has a mistake: … | The list was refused; the reason follows. The last good list stays in use. Validate against the schema. |
| Couldn't get your list: … / Couldn't get your TRMNL screen: … | Network or server trouble, or a wrong plugin ID. The reason follows. |
| Turn on Wi-Fi first. | The clock never switches Wi-Fi on itself. |
| The clock won't check again today, to save battery. | The 24 checks are used up. |

When Connect succeeds it says *Connected to (server).* and whether the screen has a place for the clock, and, if the screen is for the other way up, *It shows with the Kindle on its side* (or *upright*).

**Why a box can fail.** The clock looks for a black frame, a white ring and a black middle ([deskclock_box.lua](../deskclock_box.lua)), and refuses it with one of: no clock box in the picture, more than one clock box, the clock box is damaged (something drawn over it, such as a title bar or text), the clock box is too small, or the clock box is the wrong shape. These reasons go to KOReader's log only; on the screen the user sees the "no space" line above.

**On a PC:** the tests run with plain LuaJIT ([development.md](development.md)); `tests/test_box.lua` shows which boxes pass. `tools/preview` renders the clock faces, not server pictures: there is no PC tool that checks a server's picture, so the Sync on the Kindle is the check.

## 6. Changing things later

| The user asks | Edit |
|---|---|
| A different face | `look.face`, or `face` in a `looks` window |
| The clock on the other side | `look.clock`: `left`, `right` or `full` |
| The book cover beside the clock in the evening | a `looks` window with `"cover": true` |
| A reminder before something | that item's `remind` (`before`, `text` with `{min}`, optional `alert`) |
| Skip something on one date | `dates` › that date › `items` › the item: `{"off": true}` |
| A new time on one date | `dates` › that date › `items` › the item: `{"at": "17:30"}` |
| The TRMNL screen at other hours | `grid` |
| Check more or less often | `fetch` |
| Different plugins beside the clock | the other parts of the mashup, on the server |

After a change, the clock picks it up at its next check, or at once with **Sync with TRMNL**.

**Face names.** `face` takes one of these 25 names, exactly. Any other name makes the clock refuse the whole list (*there is no face "…"*). The same names are the `enum` in [my-day.schema.json](my-day.schema.json). Pictures and fonts: [faces.md](faces.md).

| Family | Names, with how they look |
|---|---|
| Digits | `classic` (one line), `classic-stacked`, `serif`, `bold`, `handwritten`, `calligraphy` (all stacked), `serif-left`, `calligraphy-right` (stacked, flush left or right), `handwritten-staggered` (hours left, minutes right), `bold-corners`, `words` (the time spelled out) |
| Dials | `quiet` (hairline dial), `sixty` (ring of 60 ticks), `funhouse` (bent numerals) |
| Type | `letter-grid` (word clock), `fuzzy-time` ("nearly ten past ten"), `poster` (giant minutes), `desk-gazette` (newspaper), `typewriter`, `lanky` (stretched digits) |
| Ambient | `day-grid` (the day in 10-minute cells), `horizon` (sun over a horizon), `tally-wall`, `chalkboard`, `field-watch` (digits with weather, book and reading streak) |

If the user doesn't name a face, leave `face` out: the clock keeps the one they picked.

## 7. Tested on

- **Tested:** the box rule and the layouts, with a self-hosted LaraPaper server and a real Kindle (Paperwhite 5 Signature Edition, KOReader v2026.07.1). A sideways and an upright screen with the box showed on the Kindle. LaraPaper's pictures in 1Lx1R, 1Lx2R, 2Lx1R, 2Tx1B and 2x2 passed the clock's box check, and the 2x2 boxes are also covered by the tests.
- **Not tested by the maintainer:** trmnl.com itself. Making the private plugin, the mashup and the playlist on trmnl.com is described from TRMNL's documentation. 1Tx1B and 1Tx2B follow the same rule but were not tried one by one.
- This plugin isn't made by TRMNL. For TRMNL's own steps, their documentation is the authority.
