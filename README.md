# blood-battery-guard

If you unplug your laptop during a build, how soon do you want to know? `blood-battery-guard` watches the discharge rate under Linux. When it stays high, you get a desktop alert with an estimate of how much longer the battery will last at that rate. A short spike can pass quietly.

## Try it without sending a notification

Build with Blood 0.0.25, Clang and Make. The self-test and replay work even on a machine without a battery.

```sh
make build
./blood-battery-guard --selftest
./blood-battery-guard --status
./blood-battery-guard --dry-run --count 5
```

To simulate pulling 40 W for five readings and then plugging in, run this with the default settings.

```sh
printf '%s\n' 0,0,52,40,30 3,0,52,40,30 6,0,52,40,30 9,0,52,40,30 \
  12,0,52,40,30 15,1,52,19,30 | ./blood-battery-guard --replay -
```

The first warning arrives at 12 seconds. With 30 Wh left and a draw of 40 W, you have about 45 minutes. The next sample triggers a charger notification. Replay reads `seconds,ac,percent,watts,energy_wh`, where `ac` is 0 on battery and 1 when plugged in. Use an empty field or `-` for a missing reading. You can also pass a filename instead of `-`.

## Tune the alerts

Run `--show-config` to see the settings in effect. The default file lives at `$XDG_CONFIG_HOME/blood-battery-guard/config.toml`, normally `~/.config/blood-battery-guard/config.toml`. Here are the defaults.

```toml
high_load_w = 35.0
window_seconds = 21.0
remind_seconds = 300.0
low_battery_levels = [20, 10, 5]
poll_seconds = 3.0
battery = ""
ac_adapter = ""
```

- **Load.** The average must reach the threshold with at least five samples. Reminders repeat while the average stays at or above the threshold. A drop below 75% of the threshold resets the warning. Plugging in during an active warning triggers a confirmation.
- **Urgency.** A load warning becomes critical at 1.8 times the threshold, below 20 minutes of estimated runtime, or at 10% charge or less.
- **Low charge.** Each level alerts once until you reconnect power. An unknown power source skips the sample.

Only the keys above are supported, one per line. The polling interval must be at least 0.1 seconds and the window at least four intervals. An invalid default file triggers a warning and restores defaults. An invalid file supplied with `--config FILE` stops the program.

## Memory and alert checks

![The current guard used 2.55 MiB of resident memory versus 13.35 MiB for the Python original.](docs/benchmark.png)

On AC power the guard checks the adapter every three seconds. If there is no active warning, it can skip reading charge, energy and drain until they matter again. The Linux timer now sleeps until the next poll in one call. This keeps the same polling interval while reducing voluntary context switches.

| Measurement | Python | Previous Blood | Current Blood |
|---|---:|---:|---:|
| Idle RSS, MiB | 13.35 | 2.77 | 2.55 |
| Idle PSS, MiB | 7.22 | 0.75 | 0.60 |
| CPU per 30 s, ms | 3.911 | 5.231 | 2.137 |
| Voluntary switches per 30 s | 10.0 | 62.5 | 11.5 |
| One-shot status, ms | 28.26 | 1.05 | 0.99 |

Resident memory fell **80.9% compared with Python** and 7.6% compared with [the previous Blood build](https://github.com/ruxir-ig/blood-battery-guard/tree/22d0acedc1eaca803c98d845177c206d7edbca41). Idle CPU time fell 59.1% from the previous build. CPU time can vary across runs. These measurements cannot establish a battery-life gain.

I ran all three monitors together on a Core i7-13620H laptop running CachyOS. Each of six 30-second windows started with fresh processes and a one-second settling period. I sampled memory every three seconds and measured CPU time and voluntary switches over each window. All used the same settings with desktop delivery disabled. Status time covers a separate command with 36 rounds per tool. The Python version prints different wording.

In 500 simulated traces with 100,000 readings, all 7,838 alerts agreed with the Python monitor on time, title and urgency. Both Blood builds produced byte-identical replay output. In a separate 50,000-reading test, replay time went from 13.20 to 7.83 ms over 24 alternating pairs.

The Linux build uses libc’s `clock_nanosleep` and can fall back to `poll` when the first call is unavailable. A sandbox denying both calls may cause the standard clock to spin while waiting.

## Run it in a desktop session

Run `./blood-battery-guard --test` to send one real notification. Run `./blood-battery-guard` to monitor until stopped. Delivery requires GLib’s `gdbus` and a desktop notification service. A failed delivery is logged and monitoring continues.

For automatic startup, install the binary with `install -Dm755 ./blood-battery-guard ~/.local/bin/blood-battery-guard`. Save the following as `~/.config/systemd/user/blood-battery-guard.service`.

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

```sh
systemctl --user daemon-reload
systemctl --user enable --now blood-battery-guard
```

Restart the service after changing settings. Use `systemctl --user disable --now blood-battery-guard` to stop automatic monitoring.

Devices are discovered once at startup under `/sys/class/power_supply`. The guard monitors a single battery, the first by name unless you select one such as `BAT0`. When the adapter is online, a nonzero rate can look like charging even if a weak supply cannot keep up.

`make test` uses simulated notifications. Exit codes are 0 for success, 1 for runtime errors such as a missing battery, and 2 for bad usage, settings or replay data.

[Measurement details](docs/measurements.json) · [Blood compiler](https://github.com/anomalyco/blood)
