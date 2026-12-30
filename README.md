# steamdeck-sleep-guard

Stops a sleeping Steam Deck from draining to 0%.

Sleep on the Deck still costs about 0.5% battery per hour, so a Deck left
asleep for a few days is dead when you pick it up. SteamOS has no hibernate
and no "shut down after X hours asleep" option. This adds one, silently.

## What it does

When the Deck goes to sleep, sleep-guard sets **one** wake-up alarm for the
moment a shutdown might be needed:

- after **24 hours** asleep, or
- when the battery could reach **5%** (it assumes 1%/hour, about double the
  real drain, so it errs early),

whichever comes first. When the alarm fires it checks the battery and the
time. On battery it **shuts down** if needed; otherwise it goes straight back
to sleep. On the charger it never shuts down.

If a check finds the Deck was unplugged while asleep, the 24 hours start from
that check, because it can't tell when you unplugged. So it shuts down 24-48
hours after unplugging, never sooner (unless the battery hits 5%).

- The check runs **before Steam is unfrozen**, so the screen stays off and
  Steam never notices.
- Pressing the power button always wakes the Deck normally.
- A normal night or a day off has **no** wake-ups at all.

You only lose resume when it actually shuts down, so save your game if you
put it down for a long time.

### Known quirk

Every hardware wake (including these checks) makes a short **beep/pop and a
fan blip**. That's the speaker amplifier reloading its firmware, below
anything software can stop. That's why sleep-guard wakes as rarely as possible.

## Install

```bash
git clone https://github.com/kevyman/steamdeck-sleep-guard.git ~/sleep-guard
sudo ~/sleep-guard/install.sh
```

You need a sudo password (`passwd` in Desktop Mode if you've never set one).

It installs to `/etc` (a systemd drop-in for `systemd-suspend.service` plus
the script in `/etc/sleep-guard/`). SteamOS updates wipe most of `/etc`, so it
also adds itself to the keep list in `/etc/atomic-update.conf.d/`. If the
script ever goes missing or is broken, the Deck uses its normal sleep.

### Settings

Edit `/etc/sleep-guard/sleep-guard.conf`:

| Setting | Default | Meaning |
|---|---|---|
| `MAX_SLEEP_HOURS` | 24 | Shut down after this long asleep on battery |
| `MIN_BATTERY` | 5 | Shut down at or below this % |
| `DRAIN_PER_HOUR` | 1 | Assumed sleep drain (%/h) for scheduling the alarm |
| `MIN_CHECK_SEC` | 1800 | Never set the alarm sooner than this |

### Test mode

```bash
sudo ~/sleep-guard/install.sh test
```

Makes only the **next** sleep a 20-second test. Unplugged, the Deck should shut
down; on the charger it goes back to sleep on another 20-second timer until you
press power. The test setting is used once and never survives a reboot.

## Logs

```bash
journalctl -t sleep-guard
```

## Uninstall

```bash
sudo ~/sleep-guard/uninstall.sh
```

## Notes

Tested on a Steam Deck LCD (SteamOS, systemd 261). Should work on OLED but
untested there. It replaces the `ExecStart` of `systemd-suspend.service`:
it freezes `user.slice` itself, runs the stock `system-sleep` hooks, and
writes `mem` to `/sys/power/state` in a loop, so Steam stays frozen across
timer checks. If anything fails it unfreezes Steam and falls back to a normal
wake.

Use at your own risk.
