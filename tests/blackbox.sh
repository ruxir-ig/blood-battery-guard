#!/bin/sh
# Black-box tests: sh tests/blackbox.sh [BINARY]
# Uses a fake gdbus and temporary directories, so no real notification is ever sent.
set -eu
bin=${1:-./blood-battery-guard}
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
trap 'exit 1' HUP INT TERM
export HOME="$tmp" XDG_CONFIG_HOME="$tmp/config" LC_ALL=C
export DBUS_SESSION_BUS_ADDRESS="unix:path=$tmp/no-bus" LOG="$tmp/calls"
export PATH="$tmp/bin:$PATH" FAIL_BUS=0
sys=$tmp/supplies
cfg=$XDG_CONFIG_HOME/blood-battery-guard/config.toml
custom=$tmp/custom
out=$tmp/out
err=$tmp/err
mkdir -p "$tmp/bin" "${cfg%/*}" "$sys"
cat >"$tmp/bin/gdbus" <<'SH'
#!/bin/sh
printf '%s\n' "$@" >>"$LOG"
exit "$FAIL_BUS"
SH
chmod +x "$tmp/bin/gdbus"
failed=0
run() {
    expected=$1
    shift
    : >"$LOG"
    rc=0
    timeout 2 "$bin" --sysfs "$sys" "$@" >"$out" 2>"$err" || rc=$?
}
check() {
    label=$1
    shift
    if [ "$rc" = "$expected" ] &&
       { [ "$rc" = 0 ] || grep -q '^blood-battery-guard: ' "$err"; } &&
       "$@"; then
        printf 'ok - %s\n' "$label"
    else
        failed=$((failed + 1))
        printf 'FAIL - %s (exit %s expected %s) %s\n' "$label" "$rc" "$expected" \
            "$(head -c 260 "$out" "$err" | tr '\n' ' ')"
    fi
}
exact() { [ "$(cat "$out")" = "$1" ]; }
silent_bus() { [ ! -s "$LOG" ]; }
for opt in -h --help --version; do
    run 0 "$opt"
    check "$opt" grep -q blood-battery-guard "$out"
done
bad() { run 2 "$@"; check "reject $*" true; }
bad --bogus
bad --status --show-config
bad --count 0
bad --count -1
bad --count 1x
for opt in --config --count --sysfs --replay; do bad "$opt"; done
run 1 --status
check 'no battery' true

defaults() {
    for pair in high_load_w:35 window_seconds:21 remind_seconds:300 poll_seconds:3; do
        grep -Eq "^${pair%:*} = ${pair#*:}[.]0+$" "$out" || return 1
    done
    grep -Fxq 'battery = ""' "$out" &&
    grep -Fxq 'ac_adapter = ""' "$out" &&
    grep -Fxq 'low_battery_levels = [20, 10, 5]' "$out"
}
run 0 --show-config
check 'all defaults' defaults
check 'absent path' grep -Fxq "config file: $cfg (absent, using defaults)" "$out"
check 'absent is silent' test ! -s "$err"
run 2 --config "$custom" --show-config
check 'missing explicit config' true
for invalid in 'high_load_w = 0' 'poll_seconds = 0.09' 'window_seconds = 11' \
    'remind_seconds = -1' 'low_battery_levels = [101]' 'low_battery_levels = [-1]' \
    'low_battery_levels = [2.5]' 'battery = 1' 'broken'; do
    printf '%s\n' "$invalid" >"$custom"
    run 2 --config "$custom" --show-config
    check "invalid $invalid" true
done
printf 'high_load_w = 99\npoll_seconds = 0\n' >"$cfg"
run 0 --show-config
check 'invalid default resets all values' defaults
check 'invalid default warns' grep -q '^blood-battery-guard: ' "$err"
run 0 --selftest
check 'selftest ignores broken default' test ! -s "$err"
check 'selftest scenarios' grep -q '^ok ' "$out"
check 'selftest events' grep -Eq '\[(normal|critical)\]' "$out"
check 'selftest summary' grep -Eq '^selftest: [1-9][0-9]* passed, 0 failed$' "$out"
check 'selftest offline' silent_bus
printf 'high_load_w = 42 # integer\nextra_key = 3\n' >"$cfg"
run 0 --show-config
check 'XDG override' grep -Eq '^high_load_w = 42[.]0+$' "$out"
check 'unknown key warns' grep -q '^blood-battery-guard: ' "$err"
mv "$cfg" "$custom"

put() { printf '%s\n' "$2" >"$sys/$1"; }
for name in accessory cell spare; do
    mkdir "$sys/$name"
    put "$name/type" Battery
done
put accessory/scope Device
put accessory/capacity 99
put spare/capacity 77
put cell/capacity 55
put cell/power_now -12000000
put cell/energy_now 28000000
put cell/status Discharging
status() { run 0 --status; check "$1" exact "$2"; }
battery='battery  55%  12.0 W  runtime~2 h 20 min  threshold=35 W'
status 'skip Device and choose first system battery, negative power' "$battery"
mv "$sys/cell/power_now" "$tmp/power"
mv "$sys/cell/energy_now" "$tmp/energy"
put cell/current_now 1200000
put cell/voltage_now 10000000
put cell/charge_now 2800000
status 'current and charge times voltage' "$battery"
mkdir "$sys/port" "$sys/line"
put port/type USB
put port/online 1
put cell/capacity 52
put cell/power_now 19000000
ac='AC  52%  charging at 19.0 W  threshold=35 W'
status 'USB alone' "$ac"
put cell/power_now 0
put cell/status 'Not charging'
status 'plugged in at zero watts is not charging' 'AC  52%  not charging  threshold=35 W'
put cell/power_now 19000000
put cell/status Discharging
put line/type Mains
put line/online 0
run 0 --status
check 'offline Mains beats USB' grep -q '^battery ' "$out"
printf 'ac_adapter = "port"\n' >"$custom"
run 0 --config "$custom" --status
check 'explicit adapter' exact "$ac"
put line/online 1
status 'online Mains' "$ac"
printf 'battery = "spare"\n' >"$custom"
run 0 --config "$custom" --status
check 'explicit battery' grep -q '^AC  77%' "$out"
mv "$sys/line/online" "$tmp/online"
put cell/status Full
status 'unreadable online falls back to Full' "$ac"
mv "$sys/cell" "$tmp/cell"
mv "$sys/spare/capacity" "$tmp/capacity"
run 0 --status
check 'missing source and readings' grep -Eq '^unknown  [?]%  [?] W' "$out"
mv "$tmp/capacity" "$sys/spare/capacity"
put spare/status Discharging
status 'missing power and energy' 'battery  77%  ? W  runtime~unknown  threshold=35 W'

replay() {
    printf '%s\n' "$2" >"$tmp/input"
    run 0 --replay - --config "$custom" <"$tmp/input"
    check "$1" exact "$3"
    check "$1 offline" silent_bus
}
printf 'high_load_w = 40\nwindow_seconds = 4\npoll_seconds = 1\nremind_seconds = 6\n' >"$custom"
five='0,0,52,40,30
1,0,52,40,30
2,0,52,40,30
3,0,52,40,30
4,0,52,40,30'
heavy='[normal] Heavy load on battery :: Drawing 40 W - about 45 min left at this rate (52%). / Plug in if you want to keep this running.'
first="t=4.0 $heavy"
replay 'sustained at inclusive window and load limits' "$five" "$first
events: 1"
replay 'expired oldest' "$(printf '%s\n' "$five" | sed 's/^4,/4.1,/')" 'events: 0'
replay 'transient spike' '0,0,52,10,30
1,0,52,100,30
2,0,52,10,30
3,0,52,10,30
4,0,52,10,30' 'events: 0'
replay 'reminder exactly due' "$five
5,0,52,40,30
6,0,52,40,30
7,0,52,40,30
8,0,52,40,30
9,0,52,40,30
10,0,52,40,30" "$first
t=10.0 $heavy
events: 2"
# Five samples per group keep the full window mean at 30, 40, 29, 40.
group() {
    for i in 1 2 3 4 5; do printf '%s,0,52,%s,30\n' "$1" "$2"; done
}
# Separate groups by more than a window and suppress periodic reminders.
printf 'window_seconds = 4\npoll_seconds = 1\nhigh_load_w = 40\n' >"$custom"
replay '75 percent holds, below re-arms' "$five
$(group 9 30)
$(group 14 40)
$(group 19 29)
$(group 24 40)" "$first
t=24.0 $heavy
events: 2"
replay 'missing AC ignored, plug clears, unplug starts fresh' "$five
5,-,1,99,1
6,1,52,19,30
7,1,52,19,30
$(group 8 40)" "$first
t=6.0 [normal] Charger connected :: Battery is charging at 19.0 W.
t=8.0 $heavy
events: 3"
replay 'replug at zero watts does not claim charging' "$five
5,1,100,0,30" "$first
t=5.0 [normal] Charger connected :: On AC power. The battery is not charging.
events: 2"
replay 'replug with unreadable charge rate' "$five
5,1,100,-,30" "$first
t=5.0 [normal] Charger connected :: On AC power.
events: 2"
replay 'plug discards four earlier readings' '0,0,52,40,30
1,0,52,40,30
2,0,52,40,30
3,0,52,40,30
3.5,1,52,19,30
4,0,52,40,30' 'events: 0'
low='[critical] Battery 9% :: Plug in the charger now.'
replay 'low levels once each and AC reset' 'seconds,ac,percent,watts,energy_wh
# readings

0,0,9,,-
1,0,9,-,
2,1,9,1,2
3,0,9,1,2' "t=0.0 $low
t=0.0 $low
t=3.0 $low
t=3.0 $low
events: 4"
replay 'missing readings and very heavy threshold' '0,0,,72,-
1,0,-,,-
1,0,-,72,-
2,0,,72,
3,0,,72,
4,0,,72,' 't=4.0 [critical] Very heavy load on battery :: Drawing 72 W. / Plug in if you want to keep this running.
events: 1'
for row in '0,0,52,10,5' '2,2,52,10,5' '2,0,52,bad,5' '2,0,52,10' '2,0,52,10,5,6'; do
    printf '1,0,52,10,5\n%s\n' "$row" >"$tmp/input"
    run 2 --replay "$tmp/input"
    check "bad replay $row" grep -Eq 'line[^0-9]*2([^0-9]|$)' "$err"
done
# Longer than one read, by file and by pipe.
awk 'BEGIN { for (i = 0; i < 9000; i++) print i * 3 ",0,52,40,30 "; print "# \303\251" }' >"$tmp/long"
replay_long() { exact "$(cat "$tmp/long.want")"; }
printf 'remind_seconds = 1e9\n' >"$custom"
printf 't=12.0 %s\nevents: 1\n' "$heavy" >"$tmp/long.want"
run 0 --config "$custom" --replay "$tmp/long"
check 'long replay file' replay_long
mkfifo "$tmp/fifo"
cat "$tmp/long" >"$tmp/fifo" &
run 0 --config "$custom" --replay - <"$tmp/fifo"
check 'long replay pipe' replay_long
echo oops >>"$tmp/long"
run 2 --replay "$tmp/long"
check 'long replay names the bad line' grep -q 'line 9002:' "$err"
printf '\377\n' >>"$tmp/long"
run 2 --replay "$tmp/long"
check 'bad text outranks a bad line' grep -q 'is not UTF-8 text' "$err"
run 2 --replay "$tmp/absent"
check 'missing replay file' true

put spare/power_now 12000000
put spare/energy_now 25000000
status 'zero padded runtime' 'battery  77%  12.0 W  runtime~2 h 05 min  threshold=35 W'
put spare/energy_now 300000000
status 'over 24 hours' 'battery  77%  12.0 W  runtime~unknown  threshold=35 W'
mv "$sys/spare/power_now" "$tmp/spare-power"
mv "$sys/spare/energy_now" "$tmp/spare-energy"
put spare/capacity 19
put line/online 0
printf 'poll_seconds = 0.1\n' >"$custom"
run 0 --dry-run --count 1
check 'loop startup' grep -Fxq 'started: battery  19%  ? W  runtime~unknown  threshold=35 W' "$out"
check 'dry loop event' grep -Fxq '[dry-run] [critical] Battery 19% :: Plug in the charger now.' "$out"
check 'dry loop offline' silent_bus
run 0 --test --dry-run
check 'dry sample output' grep -q '^\[dry-run\] ' "$out"
check 'dry sample offline' silent_bus
notify() {
    grep -Fxq call "$LOG" && grep -Fxq -- --session "$LOG" &&
    grep -Fxq -- --dest "$LOG" && grep -Fxq org.freedesktop.Notifications "$LOG" &&
    grep -Fxq org.freedesktop.Notifications.Notify "$LOG" &&
    grep -Fq blood-battery-guard "$LOG" &&
    grep -Eq "urgency.*byte (0x0*)?$1([^0-9]|$)" "$LOG"
}
run 0 --count 1
check 'live critical notification' notify 2
run 0 --test
check 'sample calls fake bus' grep -Fq org.freedesktop.Notifications.Notify "$LOG"
put spare/capacity 52
put spare/power_now 40000000
run 0 --config "$custom" --count 5
check 'live normal load notification' notify 1
# Plug in, then unplug at 9%, while one loop runs. On AC the loop skips values it does not need.
expected=0 rc=0
put spare/energy_now 30000000
timeout 5 "$bin" --sysfs "$sys" --config "$custom" --dry-run --count 24 >"$out" 2>"$err" &
loop=$!
sleep 0.9
put spare/power_now 19000000
put line/online 1
sleep 0.6
put spare/capacity 9
put line/online 0
wait "$loop" || rc=$?
grep -v '^started: ' "$out" >"$tmp/events"
mv "$tmp/events" "$out"
check 'loop follows plug and unplug' exact '[dry-run] [normal] Heavy load on battery :: Drawing 40 W - about 45 min left at this rate (52%). / Plug in if you want to keep this running.
[dry-run] [normal] Charger connected :: Battery is charging at 19.0 W.
[dry-run] [critical] Battery 9% :: Plug in the charger now.
[dry-run] [critical] Battery 9% :: Plug in the charger now.'
put spare/capacity 52
put spare/power_now 40000000
FAIL_BUS=1
run 1 --test
check 'failed sample' test -s "$LOG"
put spare/capacity 19
run 0 --config "$custom" --count 5
check 'loop logs delivery failure' grep -q '^blood-battery-guard: ' "$err"
check 'loop continues to fifth sample' grep -Fq 'Heavy load on battery' "$LOG"
test "$failed" -eq 0
