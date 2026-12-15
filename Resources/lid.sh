#!/bin/sh
# Runs as root as the launchd job app.AlOndisplay.lid, which AlOndisplay
# installs once (in /Library/LaunchDaemons). launchd starts it whenever
# CONTROL_FILE changes, so starting a session needs no password.
#
#   lid.sh CONTROL_FILE
#
# CONTROL_FILE holds "PID END": the process id of AlOndisplay and the end of
# the session as a Unix time, or 0 for no limit. While it is valid, the Mac
# does not sleep with the lid closed. AlOndisplay rewrites it when the
# session changes and deletes it to stop. The helper also stops when the time
# passes, when AlOndisplay exits, or when the battery is at 15% or less and
# not charging. Sleep is restored on every exit path, signals included.

# The control file is user-writable: never let its contents expand to paths.
set -f

if [ "$#" -ne 1 ]; then
	exit 1
fi
CONTROL="$1"

read_control() {
	line=$(/bin/cat "$CONTROL" 2>/dev/null) || return 1
	set -- $line
	[ "$#" -eq 2 ] || return 1
	case "$1" in '' | *[!0-9]*) return 1 ;; esac
	case "$2" in '' | *[!0-9]*) return 1 ;; esac
	app_pid=$1
	end=$2
}

# Only a running AlOndisplay can hold a session.
app_alive() {
	command=$(/bin/ps -o comm= -p "$app_pid" 2>/dev/null) || return 1
	case "$command" in
		# ps falls back to the short name when it cannot read the full path.
		*/Contents/MacOS/AlOndisplay | AlOndisplay) return 0 ;;
	esac
	return 1
}

session_valid() {
	read_control || return 1
	app_alive || return 1
	if [ "$end" -gt 0 ] && [ "$(/bin/date +%s)" -ge "$end" ]; then
		return 1
	fi
	return 0
}

# A single failed check can be a hiccup, such as ps or cat failing under
# load. Look again before ending a session the app still holds.
session_holds() {
	session_valid && return 0
	/bin/sleep 0.3
	session_valid
}

battery_low() {
	batt=$(/usr/bin/pmset -g batt) || return 1
	case "$batt" in
		*"Battery Power"*) ;;
		*) return 1 ;;
	esac
	pct=$(printf '%s\n' "$batt" | /usr/bin/sed -n 's/^.*[^0-9]\([0-9][0-9]*\)%;.*$/\1/p' | /usr/bin/head -n 1)
	[ -n "$pct" ] && [ "$pct" -le 15 ]
}

# launchd also starts the helper when the file is deleted. Nothing to do then.
session_holds || exit 0

restore() {
	/usr/bin/pmset -a disablesleep 0
}
trap restore EXIT
# Without an explicit exit, sh runs the handler and goes back to the loop.
trap 'exit 0' HUP INT TERM

/usr/bin/pmset -a disablesleep 1 || exit 1

counter=0
while session_holds; do
	# Checked on the first pass too, so a low battery never gets a grace period.
	if [ $((counter % 30)) -eq 0 ] && battery_low; then
		break
	fi
	counter=$((counter + 1))
	/bin/sleep 1
done
