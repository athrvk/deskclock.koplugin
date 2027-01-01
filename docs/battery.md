[← Back to the README](../README.md)

# Battery: measured, not guessed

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

## In daily use

13 to 31 December 2026, versions 1.7 to 1.13.1, Wi-Fi left on, updating every minute, lately mostly as the lock screen:

| | Average draw | A day |
|---|---|---|
| Hours without an online check | 2.7–3.0 mA | about 4 % |
| Hours with one or two checks (most of them failing) | about 4 mA | |
| Long runs, night and day | 2.9–3.6 mA | 4 to 5 % |

- **The face makes no clear difference.** In hours without a check, black Chalkboard drew 2.7 mA in one week and 3.0 mA in another; white Typewriter drew 2.7 mA.
- **Failing checks cost battery, too.** So after four failures in a row the clock leaves about 3 hours between them, until one works.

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
- **RTC wakeup source.** On some Kindles (the KT3's `bd7181x-rtc`) the kernel boots with `/sys/class/rtc/rtc0/device/power/wakeup` set to `disabled`. `rtcwake` then exits at once with "not enabled for wakeup events" and the clock stays awake at about 24 mA. Before each suspend the clock writes `enabled` to that file when it is not already set.
- **Few flashes.** Each minute changes only the pixels that differ. Traces of old digits are cleaned every hour: softly where the screen can (REAGL), with a real black flash only about every 6 hours. Chalkboard and Horizon are too dark for the soft kind, so they flash each hour.
- **Times are wall-clock.** All times use `os.time()`, because the monotonic clock stops during suspend.
- **Power button:**
  - A press wakes it early. The clock spots this, cancels the alarm and stays awake for about 60 s so touch works.
  - Without *Use as lock screen*, KOReader's own power-button suspend is respected: the clock steps aside.
- **As the lock screen** (Kindle):
  - A power press starts the clock instead of KOReader's screensaver. powerd has already left "active" for its screensaver state and would suspend the Kindle by itself about 2 min later, freezing the clock. So the clock asks it back (`lipc-set-prop com.lab126.powerd wakeUp 1`) and skips the "outOfScreenSaver" that answers. If powerd doesn't come back within 5 s, KOReader's own screensaver and sleep follow.
  - While the clock runs, powerd ignores the power button (`preventScreenSaver` is 1). So the clock reads the key itself, from its input device (`bd71828-pwrkey` on a Paperwhite 5): a press goes back to the page, awake or asleep.
  - Woken by anything else (a charger, a Qi stand), it goes back to sleep. The cover closes it.
  - Cost: about 3 mA on average, about 4 % a day (5 % with TRMNL checks), instead of almost nothing for a real sleep. With *Deep sleep between minutes* off it doesn't take over at all.
- **When suspend is refused,** it retries after 0.5 s, then every 2 s. After 5 refusals in a row it stays awake for 5 min.
  - On a Paperwhite 5 the kernel refuses about 1 wake in 3 with "Device or resource busy", about 2 s after the RTC wake, without logging a reason.
  - The quick retry always works.
- **Exit safety:** closing the clock restores every setting it changed: `preventScreenSaver`, the frontlight and the RTC alarm. Each step runs on its own, so one failure can't skip the rest.
- **Crash safety:** everything it changes is first saved to `koreader/settings/deskclock.state`, so it survives a reboot. If KOReader dies without a clean exit, a small watchdog script in `/tmp` restores the settings straight away; otherwise the next KOReader start does.

</details>
