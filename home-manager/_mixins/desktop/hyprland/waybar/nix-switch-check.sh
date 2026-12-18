#!/usr/bin/env bash
# Waybar module for the detached `nix-switch` tmux session.
#   nix-switch-check          print waybar JSON (hidden when there is no session)
#   nix-switch-check open     open a terminal attached to the session
#   nix-switch-check dismiss  kill the session once nh has exited

SESSION="${NIX_SWITCH_SESSION:-nix-switch}"
STATE_DIR="$XDG_RUNTIME_DIR/nix-switch-check-$SESSION"
mkdir -p "$STATE_DIR"

has_session() {
  tmux has-session -t "=$SESSION:" 2>/dev/null
}

pane_tail() {
  tmux capture-pane -p -J -S -200 -t "=$SESSION:" | grep -v '^[[:space:]]*$' | tail -n "$1"
}

case "${1:-}" in
  open)
    has_session || exit 0
    tmux display-message -p -t "=$SESSION:" '#{window_activity}' > "$STATE_DIR/seen"
    foot --app-id=nix-switch --title="nix-switch" tmux attach -t "=$SESSION:" &
    disown
    exit 0
    ;;
  dismiss)
    has_session || exit 0
    if pane_tail 200 | grep -q '^=== nh exit'; then
      tmux kill-session -t "=$SESSION:"
    else
      notify-desktop --app-name="nix-switch" "nix-switch is still running" "Not killing an unfinished switch." > /dev/null
    fi
    exit 0
    ;;
esac

if ! has_session; then
  rm -f "$STATE_DIR/seen" "$STATE_DIR/state"
  echo '{"text": ""}'
  exit 0
fi

read -r attached activity < <(tmux display-message -p -t "=$SESSION:" '#{session_attached} #{window_activity}')
seen="$(cat "$STATE_DIR/seen" 2>/dev/null || echo 0)"
if [[ "$attached" -gt 0 ]]; then
  seen="$activity"
  echo "$seen" > "$STATE_DIR/seen"
fi

last="$(pane_tail 1)"
# Tooltips are Pango markup.
last="${last//&/"&amp;"}"
last="${last//</"&lt;"}"
last="${last//>/"&gt;"}"
exit_line="$(pane_tail 200 | grep '^=== nh exit' | tail -n 1)"
if [[ -n "$exit_line" ]]; then
  code="$(echo "$exit_line" | grep -oE '[0-9]+' | head -n 1)"
  if [[ "$code" == "0" ]]; then
    state="done"; icon="󰄬"; summary="nix-switch finished"
  else
    state="failed"; icon="󰅚"; summary="nix-switch failed (exit $code)"
  fi
elif echo "$last" | grep -qiE 'password.*:[[:space:]]*$'; then
  state="password"; icon="󰌾"; summary="nix-switch is waiting for your password"
else
  state="running"; icon="󱄅"; summary="nix-switch is running"
fi

# Notify once per state change, unless the session is already on screen.
previous="$(cat "$STATE_DIR/state" 2>/dev/null || true)"
echo "$state" > "$STATE_DIR/state"
if [[ "$state" != "$previous" && "$state" != "running" && "$attached" -eq 0 ]]; then
  urgency="normal"
  [[ "$state" == "done" ]] || urgency="critical"
  notify-desktop --app-name="nix-switch" --urgency="$urgency" "$summary" "Click the 󱄅 bar icon to attach." > /dev/null
fi

classes=("$state")
if [[ "$activity" -gt "$seen" ]]; then
  classes+=("unseen")
fi

jq -cn \
  --arg text "$icon" \
  --arg tooltip "$summary"$'\n'"$last"$'\n\n'"󰍽  attach (left-click)"$'\n'"󰆴  dismiss when finished (right-click)" \
  --args '{text: $text, tooltip: $tooltip, class: $ARGS.positional}' "${classes[@]}"
