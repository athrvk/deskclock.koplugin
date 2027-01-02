# Desk clock for KOReader

[![Downloads](https://img.shields.io/github/downloads/athrvk/deskclock.koplugin/total?label=downloads&color=black)](https://github.com/athrvk/deskclock.koplugin/releases)

**A calm clock for your desk that knows your day, so you can leave your phone in another room.**

It turns your Kindle into an e-ink clock that shows the time and one thing more: what's next. *Supper 7:30.* When it's time to go, it tells you.

![The six Digits faces](docs/faces-preview.png)

<p align="center">
  <a href="https://github.com/athrvk/deskclock.koplugin/releases/latest"><b>Download the latest release</b></a>
  &nbsp;·&nbsp; <a href="#install">Install in a minute</a>
  &nbsp;·&nbsp; <a href="docs/faces.md">See all 25 faces</a>
</p>

<a id="why-youll-like-it"></a><a id="whats-next"></a>

## What it does

- **25 clock faces,** from big digits and word clocks to a chalkboard and a newspaper front page. [All faces](docs/faces.md).
- **What's next:** one line under the clock with the next thing in your day, and full-screen reminders you can't miss. You write your day once, in a small file: [how](docs/whats-next.md), with [an example](docs/my-day-example.json).
- **A timer and a 25/5 focus timer,** one tap away. [Timers](docs/timers.md).
- **Your book beside the clock,** if you like: the cover of what you're reading, with how far you are.
- **Weeks on one charge.** Between minutes the Kindle deep-sleeps, drawing about 2–3 mA: roughly three weeks in our tests, with the frontlight off. On a charger it can run for good. [Battery details](docs/battery.md).
- **Your TRMNL screen,** with the live clock drawn into it (Kindle only, optional). See below.

Everything but the clock is optional. It works without an account and without Wi-Fi. [Everything it does](docs/features.md).

<a id="trmnl"></a><a id="the-clock-in-the-picture"></a>

## Works with TRMNL

[TRMNL](https://trmnl.com) makes e-ink dashboards, and the TRMNL team has its own KOReader plugin, [trmnl-koreader](https://github.com/usetrmnl/trmnl-koreader) (MIT). It is TRMNL's own plugin for turning an e-reader into a TRMNL dashboard, and it does that job well. This plugin isn't made by TRMNL and doesn't replace theirs: it is a desk clock first, and it can show a TRMNL screen as one of its parts.

| | TRMNL's plugin | Desk clock |
|---|---|---|
| **Job** | Shows your TRMNL dashboard | A clock that knows your day; a TRMNL screen is optional |
| **Live clock** | What's in the picture, as of the last fetch | Drawn by the Kindle every minute, inside a box you leave for it in a TRMNL mashup |
| **Which screens** | Any screen your server sends | Screens with that box, so the clock isn't hidden; others only if you switch that on |
| **Between updates** | KOReader stays awake (Keep alive, auto-suspend off); Wi-Fi can turn off between fetches | The Kindle deep-sleeps between minutes |
| **Updates** | At the refresh rate your server sets; a tap or page-turn can fetch the next screen | On a schedule: at least 15 min apart, at most 24 checks a day, none in quiet hours. Syncing by hand doesn't count |
| **Extras** | Playlist paging (`Special-Function` header), gesture actions, refresh-type choice | What's next, reminders, timers, 25 faces, book cover |
| **Devices** | Kindle, Kobo and other KOReader devices | TRMNL on Kindle only; the clock also on Kobo, PocketBook, Android and desktop |

**Use TRMNL's plugin** if you want only a dashboard, any TRMNL screen as your server draws it with no part given to a clock, a Kobo or another non-Kindle device, refreshes more often than every 15 minutes, or tapping to the next screen. **Use this one** for a clock on your desk that also shows your day, and a TRMNL screen beside it.

Both work with TRMNL's service or your own server, such as [LaraPaper](https://github.com/usetrmnl/larapaper). To set it up here: **Desk clock › TRMNL › Connect**. The full guide, including the box for the clock and the account file, is in [docs/trmnl.md](docs/trmnl.md) ([the clock in the picture](docs/trmnl.md#the-clock-in-the-picture)). What's next can come from a file ([docs/whats-next.md](docs/whats-next.md), example in [docs/my-day-example.json](docs/my-day-example.json)) or from a TRMNL plugin ([how to make one](docs/trmnl.md)). To let Claude or another assistant set up and change it for you, see [Set it up with Claude](docs/setup-with-claude.md).

## Install

1. Download `deskclock.koplugin-vX.Y.Z.zip` from the [latest release](https://github.com/athrvk/deskclock.koplugin/releases/latest).
2. Unzip it into `koreader/plugins/` on your device, so you get `koreader/plugins/deskclock.koplugin/`. If you download the repository instead (**Code › Download ZIP**), rename the folder from `deskclock.koplugin-main` to `deskclock.koplugin`.
3. Restart KOReader.
4. Open the **Tools** menu (🛠) › **Desk clock**, then tap **Start desk clock**.

The plugin is also tagged `koreader-plugin`, so you can find and install it with the community [AppStore plugin](https://github.com/omer-faruq/appstore.koplugin).

<a id="make-it-a-permanent-desk-clock"></a>

**Tip:** any stand works. For a clock that never needs unplugging, use a charging stand and the [Smart charge limit](https://github.com/athrvk/smartchargelimit.koplugin) plugin (keeps the battery between 40 % and 80 %). See [Make it a permanent desk clock](docs/desk-setup.md#make-it-a-permanent-desk-clock).

## Using it

- **Tap the screen** to show the control strip for 10 seconds: timers (`5`, `10`, `20` min, `Focus`), `‹ face ›` to switch faces, **Sync** (when connected to TRMNL) and **Close clock**.
- **Power button** while it sleeps: wakes it and shows the controls. Power, then a tap, dismisses a reminder.
- **Use as lock screen** in the menu: the clock replaces the screensaver, on idle and on a power button press (Kindle). Press power again to go back to your page.
- **Close clock** (or exiting, a crash or a reboot) puts every setting back the way it was.

All controls and menus: [docs/using-it.md](docs/using-it.md).

## Compatibility

| Device | Status |
|---|---|
| Kindle Paperwhite 5 / Signature Edition (11th gen), firmware 5.19.2, KOReader v2026.07.1 | Tested |
| Other Kindles | Should work, but untested. Deep sleep needs `rtcwake` and `/dev/rtc0`. If the kernel boots with the `rtc0` wakeup source disabled (the KT3 boots that way), the clock enables it before each sleep. The battery readout uses the first `power_supply` gauge that has a `capacity` file (`max77696-battery` on the KT3). Some battery-log fields exist only on the `bd71827_bat` gauge, so they may be blank on other models. |
| Kobo, PocketBook, Android, desktop | The clock, faces and timers work. So does what's next, from a file. Deep sleep and TRMNL are for Kindles only. |

Portrait and landscape both work: the clock opens in whichever way KOReader is turned, and lays itself out again if you rotate while it's open.

> **Note:** deep sleep goes around the Kindle's power manager, `powerd`. It worked reliably in testing, but treat it as experimental. If anything misbehaves, turn off *Battery › Advanced › Deep sleep between minutes* in the menu. A reboot, or holding power for about 40 s, always recovers the device.

**Tried it on another device?** Please [open an issue](https://github.com/athrvk/deskclock.koplugin/issues) and say how it went; it helps everyone. If you enjoy the clock, a star on the repo is much appreciated.

## More

<a id="all-25-faces"></a><a id="timers-and-focus"></a><a id="battery-measured-not-guessed"></a>

- [Everything it does](docs/features.md)
- [All 25 faces](docs/faces.md)
- [Timers and focus](docs/timers.md)
- [What's next and reminders](docs/whats-next.md)
- [TRMNL](docs/trmnl.md)
- [Set it up with Claude (or any assistant)](docs/setup-with-claude.md)
- [Desk setup, charge limit and privacy notes](docs/desk-setup.md)
- [Using it: controls and menu](docs/using-it.md)
- [Battery: measured, not guessed](docs/battery.md)

## Development

Tests run with plain LuaJIT; see [docs/development.md](docs/development.md) for the tests, the file map and the face preview tool.

## Licence

- **Code:** [AGPL-3.0](LICENSE), the same as KOReader.
- **Fonts** in `fonts/`: [SIL Open Font License 1.1](fonts/OFL.txt). They are unmodified files from Google Fonts. See `fonts/README.txt`.
