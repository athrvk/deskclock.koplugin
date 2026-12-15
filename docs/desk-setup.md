[← Back to the README](../README.md)

# Desk setup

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
