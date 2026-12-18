# Keeps the GPU and the shared Steam library to a Wolf (Moonlight) game session while it
# runs. When a game container starts: stop the PAUSE_UNITS that are running, unload LM
# Studio models and close the desktop Steam (it shares the library with the container).
# When the last game container is gone, start again the units it stopped. Starting one of
# PAUSE_UNITS while a game runs ends the game instead (ExecStartPre in default.nix).
# Env: PAUSE_UNITS (space-separated), DESKTOP_USER, GAME_PATTERN, STEAM_BIN.
STATE_DIR=/run/wolf-game-guard
STOPPED="$STATE_DIR/stopped"
GAME_FLAG="$STATE_DIR/game"
read -r -a units <<<"$PAUSE_UNITS"
user_home="/home/$DESKTOP_USER"

games_running() {
  # Not grep -q: exiting early would SIGPIPE podman and trip pipefail
  podman ps --filter status=running --format '{{.Names}}' | grep -E "$GAME_PATTERN" >/dev/null
}

as_user() {
  timeout 60 runuser -u "$DESKTOP_USER" -- env HOME="$user_home" "$@" || true
}

game_started() {
  touch "$GAME_FLAG"
  local stopped=()
  for unit in "${units[@]}"; do
    if systemctl is-active --quiet "$unit"; then stopped+=("$unit"); fi
  done
  if ((${#stopped[@]})); then
    echo "Wolf game started, stopping: ${stopped[*]}"
    printf '%s\n' "${stopped[@]}" >>"$STOPPED"
    systemctl stop "${stopped[@]}" || true
  fi
  # Only talk to programs that are already up: both CLIs start them otherwise
  if pgrep -u "$DESKTOP_USER" -f '/\.lmstudio/|lm-studio' >/dev/null; then
    echo "Unloading LM Studio models"
    as_user /run/current-system/sw/bin/lms unload --all
  fi
  if pgrep -u "$DESKTOP_USER" -f 'ubuntu12_32/steam( |$)' >/dev/null; then
    echo "Closing the desktop Steam, the game session uses its library"
    # The real binary: the `steam` on PATH refuses to start mid-game (default.nix)
    as_user "$STEAM_BIN" -shutdown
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
