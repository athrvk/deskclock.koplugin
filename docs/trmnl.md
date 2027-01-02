[← Back to the README](../README.md)

# TRMNL

*Kindle only, and off until you set it up.* The clock can show your [TRMNL](https://trmnl.com) screen all day, and get [what's next](whats-next.md) from a TRMNL plugin, so you can change it from anywhere. Your own TRMNL server, such as [LaraPaper](https://github.com/usetrmnl/larapaper), works too.

**To show your TRMNL screen:**
1. With Wi-Fi on, tap **Desk clock › TRMNL › Connect**. (With your own server, enter its address under **Advanced › Server** first.)
2. If the server doesn't know your Kindle yet, the clock shows the Kindle's address and what to do with it:
   - on trmnl.com, enter it under **Developer Perks** of your device;
   - on LaraPaper, switch on **Permit Auto-Join**.
3. That's it. The clock keeps asking for 5 minutes and connects by itself.

The screen shows only if it has [a place for the clock](#the-clock-in-the-picture): then it is up all day, with the clock in it, and at night you see only the clock. **Quiet at night** says when night is; with Quiet at night off, the screen shows all the time. A screen without that place isn't shown, so the clock can't be hidden by a server's welcome page, unless you ask for [screens without the clock](#screens-without-the-clock). Connect ticks **Show TRMNL screen** the first time; after that, the checkbox is yours.

- **If you have your device's API key,** you can enter it with **Advanced › Type the API key**.
- **The picture is downloaded** every hour while the screen shows, about 17 times a day with the usual quiet hours (every half hour if it shows for less than about 11 hours). Never more than 24 checks a day by itself; tapping **Sync** doesn't count. It is scaled to fit. Screens are made for a Kindle on its side: standing upright, you see only the clock, and it downloads no screen on its own, unless you connect an [upright screen](#the-clock-in-the-picture) or add `"turn": 0` (see below).
- **To see your live clock in it,** give it [a place in the picture](#the-clock-in-the-picture).
- **If the server gives your device a new key,** a clock connected with the button asks for it by itself.
- **Disconnect** makes the clock forget the key. What's next stays.
- **If you connect to another server,** a plugin ID from the old one is removed, and the clock tells you to set it again. A list at any other address stays. If only the way the address is written changes, such as http to https, the plugin ID goes along.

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
| `turn` | Optional, 0, 90 or 270: if pictures show upside down, use 270. Use 0 only if the server draws each picture the way the Kindle stands (see [Upright](#the-clock-in-the-picture)): then no picture is ever turned. Disconnect, or Connect to another server, removes a 0 |
| `log` | Optional, `true`: after each check, send one line to your device's log on the server |
| `paired` | Written by **Connect**: the clock may ask for a new key when the server has forgotten this one |
| `upright_key` | Written by **Advanced › Upright screen**: the API key of a second device on the same server, one that draws its screens upright (not the same as `key`). The Kindle standing upright shows that one |
| `upright_id` | Written with it: that second device's MAC address. Without it, the clock asks with the first device's address, which the server may refuse |

With a file of your own, your list's `grid`, if it has one, says when the TRMNL screen shows.

**What the Kindle sends:** to connect, its Wi-Fi address (for the upright screen, a second address made from it). With each picture it asks for, your device's key and address, the screen size, the battery level, whether it's charging and the Wi-Fi signal: the same details TRMNL's own KOReader plugin sends, plus whether it's charging. Your server shows these on its device page. With `"log": true` it also sends a line like "plan ok, battery 72%, Wi-Fi took 13 s" after every check, with the clock's version and the last error if earlier checks failed. Never your books or your place.

**When it goes online** can be part of the list:

```json
"fetch": ["07:50", "12:30", {"from": "16:30", "to": "17:10", "every": 20}, "20:30"],
"grid":  [{"from": "08:00", "to": "09:00", "days": "mon-fri"}]
```

- **`fetch`** lists exact times, and repeats with `every` (15 to 720 minutes). Without it: 07:50, 12:30, 16:50 and 20:30, or just the times for your TRMNL screen if there's no plugin ID.
- **A change reaches the clock at its next check.** A check takes up to a minute; the clock keeps showing the time.
- **The list on the server is the one that counts.** Each check replaces the file on the Kindle, so edit the list on the server. To stop, save **Plugin ID** empty first, then delete the file.
- **The clock's own limits always win:** at least 15 minutes between checks, none during **Quiet at night**, at most 24 a day, one a day below 15 % battery, and, with a plugin ID, never less than one a day. A list with more than 24 times in a day is refused as a mistake. Tapping **Sync** doesn't count, and still works when the 24 are used up.
- **If a check fails,** it tries once more 5 minutes later, then waits for the next time. After four failures in a row it leaves out planned times until 3 hours have passed, and doesn't try twice, to save battery. When one works, or you tap **Sync** and it works, it goes on as planned. The list it has keeps working.
- **The clock never switches Wi-Fi on or off.** Deep sleep cuts the connection, and the clock asks the Kindle to connect again for each check and when you exit. It asks for the network it was on before, or a saved one in range. If Wi-Fi was off when you started the clock, it never goes online.

**`grid`** says when to show your TRMNL screen. A list that has it decides alone: the checkbox in the menu then doesn't count, and the menu says *Show TRMNL screen: when your list says*.

## The clock in the picture

For your live clock inside the TRMNL screen, give it a box of its own: a TRMNL mashup with this markup in one of its parts. Sideways, that is the left or right half (layouts 1Lx1R, 1Lx2R, 2Lx1R) or any quarter of 2x2. The other parts take your own plugins.

```html
<div style="position:absolute;top:0;right:0;bottom:0;left:0;background:#000;padding:8px"><div style="width:100%;height:100%;background:#fff;padding:8px"><div style="width:100%;height:100%;background:#000"></div></div></div>
```

- The clock finds that black box and draws your face and the next item over it. Without a good box, the picture isn't shown and you get the normal view, unless you tick [Show screens without the clock](#screens-without-the-clock). **Sync with TRMNL** says so.
- **The rule for the box:** at least 40 % of the screen's width and 40 % of its height, and not more than about 2.3 times as long as it is wide, or the other way round. So a half across the screen's long side (a top half sideways, a left half upright) is refused: the clock would be tiny or stretched. The picture is fitted to the screen first: a quarter only passes if the server's picture has about the screen's shape. One of a very different shape can leave the quarter too small, and you get the normal view.
- With a plugin ID, the picture is downloaded at the last check before its window starts, and again at each check during the window. It is used for that day only, so put a check before the first window of the day.
- The box, and a list's `grid`, are for a Kindle that stands sideways, unless you connect an upright screen or add `"turn": 0` (below). Reminders still take over the whole screen.

**Upright:** tap **TRMNL › Advanced › Upright screen** once the clock is connected. It connects a second device on the same server, and asks as that device with an address of its own. If the server doesn't know that address yet, the clock shows it: add it to a second device there, not to the one you have. On trmnl.com a second device can cost a second licence.

On the server, set that second device to draw its screens upright: the clock can't do that. Give it a TRMNL mashup with the markup above in the top or bottom half (layouts 1Tx1B, 1Tx2B, 2Tx1B) or in any quarter of 2x2. Your plugins go in the other parts.

- Each check gets the screen for the way the Kindle stands, and the clock keeps one for each way. After you turn it, you see today's screen for that way, or the clock alone until the next check.
- To remove it, tap **Upright screen** again. The device stays on the server.
- The key of that device is never renewed by itself. If the server forgets it, remove the upright screen and connect it again.
- Some servers, such as Terminus, give a device's key only once. To connect it again after you removed it, delete that second device on the server first.
- If you write the file by hand, add both `upright_key` and `upright_id`.

**Upright with one device:** on trmnl.com a second device can cost a second licence. Instead, set the device on the server to draw with no rotation, at the size of the way the Kindle stands, and add `"turn": 0` to the file. The clock then tells the way by the picture's shape: wider than high is for a Kindle on its side, higher than wide for upright. When you turn the Kindle, also switch the device's size on the server, and swap a half layout (1Lx1R and 1Tx1B). A 2x2 layout works both ways.

- The clock keeps today's screen for each way, and never turns one: a screen of the wrong shape for the way the Kindle stands isn't shown.
- Without `"turn": 0`, a server that turns its pictures sends the same shape both ways, so the clock can't tell, and upright shows only the clock.
- Each server sets size and rotation in its own way. On trmnl.com, a device with the model `byod_custom` takes a custom width and height. On LaraPaper and Terminus, give the device a model of its own with rotation 0. Only Terminus has been tried, on a test server without a Kindle.

## Screens without the clock

Most TRMNL plugins are made to fill the screen. To see those, tick **TRMNL › Show screens without the clock**. It is off at first.

- Such a screen takes the place of the clock and what's next, until the next check brings another one. If all your screens have no clock box, you see only screens during the day.
- **To see the clock,** press the power button: it shows with the buttons for 10 seconds.
- Timers and reminders still take over the whole screen, and at night you see only the clock.
- Screens with a good box show the clock in it, as before. So a playlist can have both.
- Your server's welcome page or an error page shows, too, if it sends one.
