#!/usr/bin/env bash
# ./play.sh                              play with the comb
# ./play.sh --mouse                      play with the mouse, no camera
# ./play.sh --replay <folder> <stage>    play a recording instead of the camera
# Everything else goes to the game, for example: ./play.sh --bot --start match
set -u
cd "$(dirname "$(readlink -f "$0")")"
tracker_args=()
game_args=()
use_tracker=1
while [ $# -gt 0 ]; do
	case "$1" in
		--mouse|--bot) use_tracker=0; game_args+=("$1"); shift ;;
		--replay)
			[ $# -ge 3 ] || { echo "Usage: ./play.sh --replay <folder> <stage>"; exit 2; }
			tracker_args+=(--replay "$2" --stage "$3" --loop); game_args+=(--no-log); shift 3 ;;
		*) game_args+=("$1"); shift ;;
	esac
done
log="${XDG_CACHE_HOME:-$HOME/.cache}/3d-pong"
mkdir -p "$log"
# Only one game at a time: two would fight for the camera and the port. The lock ends with the game's processes.
exec 9>"$log/lock"
if ! flock -n 9; then
	echo "The game is already open. Close the other window first (Alt+F4), then start again."
	command -v notify-send >/dev/null && notify-send "3D Pong" "The game is already open. Close the other window first." 2>/dev/null
	exit 3
fi
pid=
game=
stop() {
	[ -n "$game" ] && kill -TERM "$game" 2>/dev/null
	[ -n "$pid" ] || return 0
	kill -TERM "$pid" 2>/dev/null
	wait "$pid" 2>/dev/null
	pid=
}
# Runs the tracker, starts it again if it stops, and ends it cleanly so that the camera settings are restored.
track() {
	local t= n=0
	finish() {
		kill -TERM "$t" 2>/dev/null
		for _ in $(seq 30); do kill -0 "$t" 2>/dev/null || exit 0; sleep 0.1; done
		kill -KILL "$t" 2>/dev/null
		exit 0
	}
	trap finish TERM INT HUP
	while [ $n -lt 200 ]; do
		# Closing the terminal must not kill it before it has restored the camera: only TERM ends it.
		(trap '' HUP; exec .venv/bin/python tracking/live.py "$@") &
		t=$!
		wait "$t"
		n=$((n + 1))
		sleep 2
	done
}
trap stop EXIT
trap 'exit 130' INT TERM HUP
if [ "$use_tracker" = 1 ]; then
	track "${tracker_args[@]}" >"$log/tracker.log" 2>&1 &
	pid=$!
fi
# If there is an NVIDIA card, it draws, also when the desktop runs on another one.
[ -e /proc/driver/nvidia/version ] && export __NV_PRIME_RENDER_OFFLOAD=1 __VK_LAYER_NV_optimus=NVIDIA_only __GLX_VENDOR_LIBRARY_NAME=nvidia
[ -d game/.godot/imported ] || godot4 --headless --audio-driver Dummy --path game --import >/dev/null 2>&1
godot4 --path game ${GODOT_ARGS:-} -- "${game_args[@]}" &
game=$!
wait "$game"
code=$?
game=
exit $code
