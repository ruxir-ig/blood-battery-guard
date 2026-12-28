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

![The Blood monitor used 2.77 MiB of resident memory versus 13.29 MiB for the Python monitor on AC power.](docs/benchmark.png)

I compared this build with the Python script it replaces on one i7-13620H laptop running CachyOS. Both read the live battery every three seconds on AC, with desktop delivery disabled. I started fresh processes four times, let them settle for a second, then sampled resident memory ten times over 30 seconds per pair.

| Median per window | Blood | Python 3.14 |
|---|---:|---:|
| Resident memory | 2.77 MiB | 13.29 MiB |
| CPU time | 5.37 ms | 3.75 ms |
| Voluntary context switches | 60.5 | 10 |

The memory saving was consistent. CPU time was higher, and this test cannot establish a battery-life improvement. In a separate replay of 500 synthetic traces with 100,000 readings, all 7,838 alerts agreed on time, title and urgency. The comparison excluded body text and desktop delivery.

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
