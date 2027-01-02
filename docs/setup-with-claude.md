[← Back to the README](../README.md)

# Set it up with Claude (or any assistant)

This page is for an AI assistant that sets up or changes someone's desk clock, and for the person watching. It collects what the assistant must have at hand, and links to the details.

The clock works with any server that speaks TRMNL's device protocol. What an assistant can change by itself depends on the server, not on the clock:

| The assistant wants to | What it needs from the server |
|---|---|
| Send or change the day list | An address that answers with the list as JSON. A Webhook plugin gives one; so does any small service of the user's own |
| Change what a screen shows | A way to write a screen's markup: the server's pages, its API, or its connector (MCP) |
| Change which screens show, and in what order | A playlist the assistant can edit |
| Turn the picture for a Kindle standing the other way | A way to set the size the server draws at, with no rotation |

What each server offers is in [section 8](#8-what-each-server-offers). Where a server has no call for something, the user does it in the server's own pages. The user makes the account, adds the device and signs in.

## 1. What the assistant does, and what it doesn't

| Does | Doesn't |
|---|---|
| Makes and changes screens, mashups and playlists on the server | Touch the Kindle (no SSH, no file writes on it), unless the user asks for that one thing |
| Writes the day list and checks it against the schema | Print, log or commit API keys, plugin IDs, MAC addresses or what's in `deskclock-account.json` |
| Sends the list to the server's Webhook plugin | Make anything public, or change the server beyond the request, without asking first |
| Tells the user what to tap on the Kindle | Suggest scripts that switch the Kindle's Wi-Fi on or off. The clock never does that itself |

The plugin ID works like a password: anyone who has it can read the list. Keep it out of chats, files and commits.

## 2. The pieces

1. **A server:** trmnl.com, or the user's own, such as LaraPaper or Terminus.
2. **A device entry** on it for the Kindle. Its playlist holds screens that each contain **the clock's box**.
3. **The Kindle plugin:** **Desk clock › TRMNL › Connect** links it to that device.
4. **Optional:** a private plugin with the **Webhook** strategy, holding the day list as `merge_variables`. Its ID goes under **TRMNL › Advanced › Plugin ID** on the Kindle. A server without Webhook plugins needs another address for the list (step 4).

The full user guide is [trmnl.md](trmnl.md). The list format is in [whats-next.md](whats-next.md), [my-day.schema.json](my-day.schema.json) and [my-day-example.json](my-day-example.json).

## 3. Set it up, step by step

**1. Connect (the user does this).** With Wi-Fi on, the user taps **Desk clock › TRMNL › Connect**. For their own server, they first enter its address under **Advanced › Server**. If the server doesn't know the Kindle yet, the clock shows its address: on trmnl.com, the user enters it under **Developer Perks** of the device; on LaraPaper, they switch on **Permit Auto-Join**. The clock keeps asking for 5 minutes. Some servers give a device's key only once, and send none to a Kindle they already know: then the user copies the key from the device's page on the server and enters it with **Advanced › Type the API key**.

**2. Make a screen with the clock's box.** Use a mashup. Put this markup, exactly, in one of its parts; the other parts take the user's own plugins:

```html
<div style="position:absolute;top:0;right:0;bottom:0;left:0;background:#000;padding:8px"><div style="width:100%;height:100%;background:#fff;padding:8px"><div style="width:100%;height:100%;background:#000"></div></div></div>
```

Write the four sides out as shown. The short form `inset:0` means the same, but a server that cleans the markup can remove it, and then the box is gone. The same goes for anything else the server removes: look at the drawn picture, not only at the markup.

| Kindle stands | Layouts that work | Box goes in |
|---|---|---|
| Sideways (the usual) | 1Lx1R, 1Lx2R, 2Lx1R, 2x2 | The left or right half, or any quarter of 2x2 |
| Upright (only with an upright screen or `"turn": 0`) | 1Tx1B, 1Tx2B, 2Tx1B, 2x2 | The top or bottom half, or any quarter of 2x2 |

Upright works in one of two ways. Connect alone sets up neither ([trmnl.md](trmnl.md#the-clock-in-the-picture)).

- **Two device entries:** the user taps **TRMNL › Advanced › Upright screen** on the Kindle, which connects a second entry on the same server. Then set that entry to draw upright screens. On trmnl.com that can cost a second licence.
- **One entry, either way up:** `"turn": 0` in `deskclock-account.json` (the user writes the file, or asks the assistant to), and the entry set to draw with no rotation, at the size of the way the Kindle stands. The clock tells the way by the picture's shape (wider than high: sideways; higher than wide: upright) and keeps today's screen for each way. A server that turns its pictures sends the same shape both ways, so `"turn": 0` must not be used with one.

To switch which way one entry draws, change its size and swap a half layout (1Lx1R and 1Tx1B); a 2x2 layout works both ways. Per server:

| Server | How | Tried |
|---|---|---|
| trmnl.com | a `byod_custom` device model, with `custom_width` and `custom_height` (`PATCH /api/devices/{id}`) | No. Unknown: the size limits, whether it uses the size the Kindle sends (always the upright size) over its own, whether it takes 16 greys (it has 2 colours by default), and how a mashup looks at that size |
| LaraPaper | a device model of its own with rotation 0 and the size; it ignores the size the Kindle sends | No, read in its code only |
| Terminus | two models of its own with rotation 0, one for each way (wider than high, higher than wide), and a screen drawn for each. The picture follows the model the *screen* was drawn for, not the device's model, so the playlist holds the screen for the way the Kindle stands | On a test server (0.91.0), through its API: both ways, and each redraw gets a new name. With a Kindle: not yet |

The rule the clock checks: the box is at least **40 %** of the screen's width and 40 % of its height, and its long side is at most **2.3 times** its short side. So a half along the screen's long side (a top half sideways, a left half upright) is refused. Thirds are too small. There must be exactly one box. The picture is fitted to the screen first, so a quarter passes only if the server's picture has about the screen's shape. The picture must be a PNG of at most 2 MB.

**3. Put the screen in the device's playlist.** Only screens with a box are shown; any others are skipped, so the clock isn't hidden. The user can change that with **TRMNL › Show screens without the clock**: then a screen without a box takes the clock's place.

**4. The day list (optional).** Write it in the `deskclock-plan.json` format: start from [my-day-example.json](my-day-example.json) and check it against [my-day.schema.json](my-day.schema.json) before sending. Then either:
- **send it** to the user's Webhook plugin (its webhook address on their server). The clock reads `merge_variables` as the list itself, or its `plan` member as an object or as JSON text:
  ```json
  {"merge_variables": {"v": 1, "items": {"lunch": {"at": "12:45", "text": "Lunch"}}}}
  ```
  A key sent as `null` is left out of the list the clock keeps. Use that to remove an item when the server merges new data into the old. The user enters the plugin's ID on the Kindle, once.
- **or, on a server with no Webhook plugin,** serve the same JSON from any address of the user's own. **Plugin ID** also takes a whole address, starting with `http://` or `https://`. The address works like a password, so make it long and random.
- **or place the file** in KOReader's `settings` folder (on a Kindle, `koreader/settings/deskclock-plan.json`). That is a write on the device: the user does it, or asks the assistant to. With a Plugin ID set, each check replaces this file with the server's list, so edit the list on the server.

**5. When it goes online.** In the list, `fetch` says when the clock checks (exact times, or `{"from", "to", "every"}` with `every` 15 to 720 minutes) and `grid` says when the TRMNL screen shows. With a plugin ID, put a check before the first `grid` window of the day: the picture is downloaded at the last check before a window and at each check during it. Details: [trmnl.md](trmnl.md#the-clock-in-the-picture).

## 4. Hard limits

The clock's own limits always win over the list.

| Limit | Value |
|---|---|
| Time between checks | at least 15 minutes |
| Checks a day | at most 24; one a day below 15 % battery; none in quiet hours. Syncing by hand doesn't count |
| `fetch` | more than 24 times in a day is refused as a mistake; `every` 15 to 720 min |
| List size | at most 30 items and 5 kB |
| `looks` | at most 10 windows |
| `text` | at most 40 characters |
| `remind.before` | 1 to 120 minutes |
| Alerts | at most 4 a day; `flash` and `blink` 0 to 5; `brightness` 10 to 100 |
| Day | runs from 4 am to 4 am; an item can't run past 4 am |
| Quiet at night | midnight to 7 am unless the user changed it: no line, no alerts, no checks |

## 5. Check that it worked

The user taps **Desk clock › TRMNL › Sync with TRMNL** in the menu. (**Sync** on the clock's tap strip also checks and says on the strip what came. Neither counts toward the 24 a day.) What the menu's Sync can say:

| Message | Meaning, and the fix |
|---|---|
| Up to date. | All is well. |
| Your TRMNL screen has no space for the clock, so it isn't shown. | The picture has no box the clock accepts. Check the markup and the size rule in step 2, or tick **Show screens without the clock** if it is meant to fill the screen. |
| *(server)* has no screen for this Kindle yet. Add one to its playlist there. | The device's playlist is empty: step 3. |
| To see your TRMNL screen, tap Show TRMNL screen. | The screen is fine but switched off, and no `grid` says when to show it. |
| Turn the Kindle on its side to see your TRMNL screen. | It stands upright and has no upright screen or `"turn": 0`; or, with `"turn": 0`, the server drew a sideways screen. |
| Stand the Kindle upright to see your TRMNL screen. | With `"turn": 0`: the server drew an upright screen, and the Kindle is on its side. |
| Your new list has a mistake: … | The list was refused; the reason follows. The last good list stays in use. Validate against the schema. |
| Couldn't get your list: … / Couldn't get your TRMNL screen: … | Network or server trouble, or a wrong plugin ID. The reason follows. |
| Turn on Wi-Fi first. | The clock never switches Wi-Fi on itself. |
| The clock won't check by itself again today, to save battery. | The 24 checks are used up. Syncing by hand still works. |

When Connect succeeds it says *Connected to (server).* and whether the screen has a place for the clock, and, if the screen is for the other way up, *It shows with the Kindle on its side* (or *upright*). *Your list was on (old server). Set the Plugin ID again, under Advanced* means the plugin ID belonged to the server used before, so it was removed: enter the one from the new server. A list at any other address is kept.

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
| Dials | `quiet` (hairline dial), `sixty` (ring of 60 ticks) |
| Type | `letter-grid` (word clock), `fuzzy-time` ("nearly ten past ten"), `poster` (giant minutes), `desk-gazette` (newspaper), `typewriter`, `lanky` (stretched digits) |
| Ambient | `day-grid` (the day in 10-minute cells), `horizon` (sun over a horizon), `tally-wall`, `chalkboard`, `field-watch` (digits with weather, book and reading streak) |

If the user doesn't name a face, leave `face` out: the clock keeps the one they picked.

## 7. Tested on

- **Tested:** the box rule and the layouts, with a self-hosted LaraPaper server and a real Kindle (Paperwhite 5 Signature Edition, KOReader v2026.07.1). A sideways and an upright screen with the box showed on the Kindle. LaraPaper's pictures in 1Lx1R, 1Lx2R, 2Lx1R, 2Tx1B and 2x2 passed the clock's box check, and the 2x2 boxes are also covered by the tests.
- **Not tested by the maintainer:** trmnl.com itself. Making the private plugin, the mashup and the playlist on trmnl.com is described from TRMNL's documentation. 1Tx1B and 1Tx2B follow the same rule but were not tried one by one.
- **On a test server only, no Kindle:** Terminus 0.91.0. Through its API: screens made and changed, the playlist reordered, and a sideways and an upright picture from one device. Its pictures with the box markup above were looked at by eye, not run through the clock's box check.
- This plugin isn't made by TRMNL. For TRMNL's own steps, their documentation is the authority.

## 8. What each server offers

Read on 2027-01-01. Servers change, so check the server's own documentation before relying on a row. "Not tried" means this project has not used it with the clock.

| | trmnl.com | LaraPaper | Terminus |
|---|---|---|---|
| Day list address | Webhook plugin | Webhook plugin (`/api/custom_plugins/<id>`) | None; serve the list from an address of the user's own |
| Write a screen's markup | Website; account API keys and a connector (MCP) exist. Not tried | Its pages; a built-in connector (MCP, in its Lab settings) that makes and edits recipes | Its pages; `POST` and `PATCH /api/screens` |
| Edit the playlist | Website; API. Not tried | Its pages only: no call adds, removes or reorders items | `PATCH /api/playlists/{id}`: send the whole list of items, together with the playlist's name and label |
| Ready-made plugins | All of TRMNL's, with sign-in ones (calendar, music) | Recipes from two catalogues; none that need a sign-in | Recipes and imports are listed as supported. Not tried |
| A picture of the user's own | Not tried | A plugin that takes an uploaded picture | From a link only; a picture inside the page itself comes out blank |
| What the assistant signs in with | An account API key | A token made for the connector | The admin's email and password: full access, so keep it in a connector and not in a chat |
| A Kindle it already knows asks to connect | Not tried | Sends the key | Sends no key. For the usual screen, type it on the Kindle; for the upright screen, delete that second device on the server and connect it again |

Rules that hold on every server:

- Ask the server for the smallest access that does the job, and never put keys, passwords or addresses that work like passwords into a chat, a file or a commit.
- A connector that writes screens should check for exactly one clock box before it sends a screen, and should have no tool that deletes a device or an account.
- After any change, the check is the same: **Sync with TRMNL** on the Kindle (section 5).
