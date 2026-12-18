# Keeps the GPU and the shared Steam library to a Wolf (Moonlight) game session while it
# runs. When a game container starts: stop the PAUSE_UNITS that are running, unload LM
# Studio models and quit the desktop Steam (it shares the library with the container).
# When the last game container is gone, start again the units it stopped.
# The other direction lives in default.nix: starting one of PAUSE_UNITS, or the desktop
# `steam`, ends the game first. The stream's Steam waits for $DESKTOP_FLAG to go away
# (a cont-init script in the container), so the two Steams never run at once.
# Env: PAUSE_UNITS (space-separated), DESKTOP_USER, GAME_PATTERN, STEAM_BIN.
STATE_DIR=/run/wolf-game-guard
STOPPED="$STATE_DIR/stopped"
GAME_FLAG="$STATE_DIR/game"
DESKTOP_FLAG="$STATE_DIR/desktop-steam"
read -r -a units <<<"$PAUSE_UNITS"
user_home="/home/$DESKTOP_USER"
# The client binary: steamrt64/steam today, ubuntu12_32/steam on older clients. The
# stream's Steam runs as the same uid from /home/retro, so match on the home path.
desktop_steam="$user_home/\.local/share/Steam/(steamrt64|ubuntu12_32)/steam( |$)"

games_running() {
  # Not grep -q: exiting early would SIGPIPE podman and trip pipefail
  podman ps --filter status=running --format '{{.Names}}' | grep -E "$GAME_PATTERN" >/dev/null
}

desktop_steam_running() {
  pgrep -u "$DESKTOP_USER" -f "$desktop_steam" >/dev/null
}

as_user() {
  timeout 60 runuser -u "$DESKTOP_USER" -- env HOME="$user_home" "$@" || true
}

# Mirror whether the desktop Steam runs into a file the game container can see
watch_desktop_steam() {
  while :; do
    if desktop_steam_running; then touch "$DESKTOP_FLAG"; else rm -f "$DESKTOP_FLAG"; fi
    sleep 1
  done
}

quit_desktop_steam() {
  desktop_steam_running || return 0
  echo "Quitting the desktop Steam, the game session uses its library"
  # The real binary: the `steam` on PATH would end the game instead (default.nix)
  as_user "$STEAM_BIN" -shutdown
  for _ in $(seq 30); do
    desktop_steam_running || return 0
    sleep 1
  done
  echo "Desktop Steam ignored -shutdown, terminating it"
  pkill -TERM -u "$DESKTOP_USER" -f "$desktop_steam" || true
  sleep 10
  pkill -KILL -u "$DESKTOP_USER" -f "$desktop_steam" || true
}

game_started() {
  touch "$GAME_FLAG"
  # In the background: the container is already waiting on $DESKTOP_FLAG
  quit_desktop_steam &
  local stopped=()
  for unit in "${units[@]}"; do
    if systemctl is-active --quiet "$unit"; then stopped+=("$unit"); fi
  done
  if ((${#stopped[@]})); then
    echo "Wolf game started, stopping: ${stopped[*]}"
    printf '%s\n' "${stopped[@]}" >>"$STOPPED"
    systemctl stop "${stopped[@]}" || true
  fi
  # Only talk to an LM Studio that's already up: lms would otherwise start its daemon
  if pgrep -u "$DESKTOP_USER" -f '/\.lmstudio/|lm-studio' >/dev/null; then
    echo "Unloading LM Studio models"
    as_user /run/current-system/sw/bin/lms unload --all
  fi
}

game_ended() {
  games_running && return 0
  rm -f "$GAME_FLAG"
  [ -s "$STOPPED" ] || return 0
  local stopped
  mapfile -t stopped < <(sort -u "$STOPPED")
  rm -f "$STOPPED"
  echo "Wolf game ended, starting: ${stopped[*]}"
  systemctl start "${stopped[@]}" || true
}

mkdir -p "$STATE_DIR"
watch_desktop_steam &
# Catch up after a restart (e.g. a switch) with a game already running or gone
if games_running; then game_started; else game_ended; fi

podman events --filter type=container --filter event=start --filter event=died --format json |
  while read -r event; do
    name=$(jq -r '.Name // empty' <<<"$event")
    [[ $name =~ $GAME_PATTERN ]] || continue
    case "$(jq -r '.Status // empty' <<<"$event")" in
      start) game_started ;;
      died) game_ended ;;
    esac
  done
