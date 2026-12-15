#!/bin/sh
# Exercises Resources/lid.sh without root: a copy of the helper calls a stub
# pmset that logs its arguments and reports a battery state read from a file.
# A tiny program named AlOndisplay stands in for the app.
set -u
cd "$(dirname "$0")/.."

WORK="$(mktemp -d)"
cleanup() {
	[ -n "${app:-}" ] && kill "$app" 2>/dev/null
	rm -rf "$WORK"
}
trap cleanup EXIT

LOG="$WORK/pmset.log"
BATT="$WORK/batt.txt"
STUB="$WORK/pmset"
HELPER="$WORK/lid.sh"
CONTROL="$WORK/control"
FAKE_APP="$WORK/Fake.app/Contents/MacOS/AlOndisplay"
PS_STUB="$WORK/ps"
# While this file exists, the next ps call fails once and removes it.
FLAKY="$WORK/flaky"

cat >"$STUB" <<EOF
#!/bin/sh
if [ "\$1" = "-g" ]; then
	cat "$BATT"
	exit 0
fi
echo "\$*" >>"$LOG"
EOF
chmod 755 "$STUB"
cat >"$PS_STUB" <<EOF
#!/bin/sh
if [ -e "$FLAKY" ]; then
	rm -f "$FLAKY"
	exit 1
fi
exec /bin/ps "\$@"
EOF
chmod 755 "$PS_STUB"
sed -e "s#/bin/ps -o#$PS_STUB -o#g" -e "s#/usr/bin/pmset#$STUB#g" Resources/lid.sh >"$HELPER"
grep -q "$PS_STUB" "$HELPER" || { echo "FAIL: ps stub not wired in" >&2; exit 1; }
mkdir -p "$(dirname "$FAKE_APP")"
# System binaries cannot run from a copy, so build a tiny stand-in.
printf '#include <unistd.h>\nint main(void) { sleep(60); return 0; }\n' >"$WORK/app.c"
cc -o "$FAKE_APP" "$WORK/app.c" || exit 1

failures=0
fail() {
	echo "FAIL: $1" >&2
	failures=$((failures + 1))
}

on_ac() {
	printf "Now drawing from 'AC Power'\n -InternalBattery-0 (id=1)\t10%%; charging; 1:00 remaining present: true\n" >"$BATT"
}
on_battery() {
	printf "Now drawing from 'Battery Power'\n -InternalBattery-0 (id=1)\t%s%%; discharging; 1:00 remaining present: true\n" "$1" >"$BATT"
}

start_app() {
	"$FAKE_APP" &
	app=$!
}

reset() {
	: >"$LOG"
	on_ac
	echo "$app 0" >"$CONTROL"
}

# Waits up to $2 tenths of a second for pid $1 to exit.
exits_within() {
	n=0
	while kill -0 "$1" 2>/dev/null; do
		n=$((n + 1))
		[ "$n" -gt "$2" ] && return 1
		sleep 0.1
	done
	return 0
}

restored_once() {
	[ "$(grep -c 'disablesleep 0' "$LOG")" -eq 1 ] && [ "$(tail -n 1 "$LOG")" = "-a disablesleep 0" ]
}

untouched() {
	[ ! -s "$LOG" ]
}

start() {
	sh "$HELPER" "$CONTROL" &
	pid=$!
}

start_app

# Wrong arguments: refuse without touching pmset.
reset
sh "$HELPER" >/dev/null 2>&1 && fail "accepts no arguments"
sh "$HELPER" "$CONTROL" extra >/dev/null 2>&1 && fail "accepts two arguments"
untouched || fail "ran pmset with bad arguments"

# launchd also starts it when the file is deleted: exit quietly.
reset
rm -f "$CONTROL"
start
exits_within "$pid" 20 || fail "kept running without a control file"
untouched || fail "touched pmset without a control file"

# A pid that is not AlOndisplay is refused.
reset
echo "$$ 0" >"$CONTROL"
start
exits_within "$pid" 20 || fail "ran for a process that is not AlOndisplay"
untouched || fail "touched pmset for a process that is not AlOndisplay"

# Garbage, wildcards and a missing field are refused.
for bad in "abc" "* *" "$app" "$app 0 7" "$app -1"; do
	reset
	echo "$bad" >"$CONTROL"
	start
	exits_within "$pid" 20 || fail "ran with control '$bad'"
	untouched || fail "touched pmset with control '$bad'"
done

# An end time in the past is refused.
reset
echo "$app $(($(date +%s) - 1))" >"$CONTROL"
start
exits_within "$pid" 20 || fail "ran with a past end time"
untouched || fail "touched pmset with a past end time"

# A valid session disables sleep until the control file is deleted.
reset
start
sleep 1.2
kill -0 "$pid" 2>/dev/null || fail "stopped while the session was valid"
head -n 1 "$LOG" | grep -q 'disablesleep 1' || fail "did not disable sleep"
rm -f "$CONTROL"
exits_within "$pid" 20 || fail "kept running after the control file was deleted"
restored_once || fail "did not restore sleep once after stop"

# The end time is honoured while running.
reset
echo "$app $(($(date +%s) + 1))" >"$CONTROL"
start
exits_within "$pid" 30 || fail "ignored the end time"
restored_once || fail "did not restore sleep after the end time"

# Rewriting the file moves the end time without a new helper.
reset
echo "$app $(($(date +%s) + 1))" >"$CONTROL"
start
echo "$app 0" >"$CONTROL"
sleep 2.5
kill -0 "$pid" 2>/dev/null || fail "did not pick up the new end time"
rm -f "$CONTROL"
exits_within "$pid" 20 || fail "kept running after the retargeted session stopped"

# One failed ps at start is retried instead of ending the session.
reset
touch "$FLAKY"
start
sleep 1.2
[ -e "$FLAKY" ] && fail "ps stub was never called at start"
kill -0 "$pid" 2>/dev/null || fail "gave up after one failed check at start"
rm -f "$CONTROL"
exits_within "$pid" 20 || fail "kept running after stop (flaky start)"
restored_once || fail "did not restore sleep once after stop (flaky start)"

# One failed ps while running is retried too.
reset
start
sleep 1.2
touch "$FLAKY"
sleep 2
[ -e "$FLAKY" ] && fail "ps stub was never called while running"
kill -0 "$pid" 2>/dev/null || fail "gave up after one failed check while running"
grep -q 'disablesleep 0' "$LOG" && fail "restored sleep after one failed check"
rm -f "$CONTROL"
exits_within "$pid" 20 || fail "kept running after stop (flaky run)"
restored_once || fail "did not restore sleep once after stop (flaky run)"

# SIGTERM stops it, and sleep is restored exactly once.
reset
start
sleep 1.2
kill -TERM "$pid"
exits_within "$pid" 20 || fail "kept looping after SIGTERM"
restored_once || fail "did not restore sleep once after SIGTERM"

# Low battery on battery power stops it on the first check.
reset
on_battery 12
start
exits_within "$pid" 20 || fail "ignored a low battery"
restored_once || fail "did not restore sleep on low battery"

# A low reading while charging does not stop it.
reset
start
sleep 1.2
kill -0 "$pid" 2>/dev/null || fail "stopped on a low battery that was charging"
rm -f "$CONTROL"
exits_within "$pid" 20 || fail "kept running after stop (charging case)"

# The app going away stops it.
reset
start
sleep 1.2
kill "$app"
wait "$app" 2>/dev/null
exits_within "$pid" 20 || fail "kept running after the app exited"
restored_once || fail "did not restore sleep after the app exited"
app=""

if [ "$failures" -ne 0 ]; then
	exit 1
fi
echo "lid ok"
