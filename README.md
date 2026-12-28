# blood-battery-guard

Warns you when a Linux laptop is working hard on battery power.

It watches how fast the battery drains instead of which programs are running, so
games, builds, renders and training runs all count, with no list to maintain. A
short spike stays quiet; a sustained load gets a desktop notification with the
time left at that rate. It also warns at low charge levels. Written in
[Blood](https://github.com/anomalyco/blood) with no package dependencies.

## Build

You need Blood 0.0.25 and Clang.

```sh
make build    # produces ./blood-battery-guard
make test     # unit tests, then black-box tests; sends no real notifications
```

## Try it

```console
$ ./blood-battery-guard --status
battery  55%  12.0 W  runtime~2 h 20 min  threshold=35 W

$ ./blood-battery-guard --dry-run --count 10    # watch for 10 samples, only print
$ ./blood-battery-guard --selftest              # check the rules on built-in scenarios
$ ./blood-battery-guard --test                  # send one sample notification
$ ./blood-battery-guard                         # watch and notify until stopped
```

`--replay` runs recorded samples through the same rules instantly, which is the
easy way to try out a threshold. Each line is `seconds,ac,percent,watts,energy_wh`.
Leave a field empty, or write `-`, for a reading that was missing.

```console
$ printf '%s\n' 0,0,52,40,30 3,0,52,40,30 6,0,52,40,30 9,0,52,40,30 12,0,52,40,30 15,1,52,19,30 |
    ./blood-battery-guard --replay -
t=12.0 [normal] Heavy load on battery :: Drawing 40 W - about 45 min left at this rate (52%). / Plug in if you want to keep this running.
t=15.0 [normal] Charger connected :: Battery is charging at 19.0 W.
events: 2
```

`--help` lists every option. Exit status is 0 for success, 1 for a runtime failure
such as no battery, and 2 for bad usage, settings or replay input.

## When it speaks up

- **Heavy load:** the average drain over the window reaches `high_load_w`. It
  needs at least five samples. The warning repeats every `remind_seconds` while
  the load lasts, and re-arms once the average falls below 75% of the threshold.
- **Critical** instead of normal urgency: the average is at least 1.8 times the
  threshold, less than 20 minutes are left, or the charge is 10% or lower.
- **Low battery:** once per level in `low_battery_levels` until you plug in.
- **Charger connected:** only after a load warning that is still active.

A reading that cannot be read never raises an alarm. If the power source itself
is unknown, the sample is ignored.

## Settings

The file is `$XDG_CONFIG_HOME/blood-battery-guard/config.toml`, or
`~/.config/blood-battery-guard/config.toml`. Use `--config FILE` for another one
and `--show-config` to see what is in effect. Every key is optional; these are the
defaults:

```toml
high_load_w = 35.0                  # average drain that counts as heavy, in watts
window_seconds = 21.0               # averaging window, at least 4 * poll_seconds
remind_seconds = 300.0              # repeat the warning this often
low_battery_levels = [20, 10, 5]    # percentages
poll_seconds = 3.0                  # time between samples, at least 0.1
battery = ""                        # device name such as "BAT0"; empty finds it
ac_adapter = ""                     # device name such as "AC"; empty finds it
```

Light desktop use is often 5 to 15 W. Check `--status` during your own heavy work
to pick a threshold. A broken file in the default place prints a warning and the
defaults are used, so a typo cannot silence the guard. A broken `--config` file is
an error.

## Run it in the background

Copy the binary to `~/.local/bin` and save this as
`~/.config/systemd/user/blood-battery-guard.service`:

```ini
[Unit]
Description=Warn about heavy load on battery power
PartOf=graphical-session.target
After=graphical-session.target

[Service]
ExecStart=%h/.local/bin/blood-battery-guard
Restart=on-failure
RestartSec=10

[Install]
WantedBy=graphical-session.target
```

Then run `systemctl --user enable --now blood-battery-guard`. Settings are read at
startup, so restart the service after changing them.

## Limitations

- Linux only. It reads `/sys/class/power_supply`.
- Notifications go through `gdbus` (part of GLib) and need a desktop notification
  service. Without them the guard logs the failure and keeps running.
- One battery. With several, it uses the first by name unless `battery` is set.
- The battery and adapters are found once, at startup.
- With the adapter online, any battery power counts as charging, even when a weak
  charger cannot keep up and the battery is still draining.
- The settings file supports only the keys above, one per line, not all of TOML.
