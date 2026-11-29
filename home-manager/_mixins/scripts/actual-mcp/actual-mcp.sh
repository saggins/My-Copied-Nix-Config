# ACTUAL_PASSWORD_FILE and ACTUAL_ENCRYPTION_PASSWORD_FILE are prepended by default.nix.
# stdout is the MCP stream: nothing else may print to it.

for f in "$ACTUAL_PASSWORD_FILE" "$ACTUAL_ENCRYPTION_PASSWORD_FILE"; do
  if [ ! -r "$f" ]; then
    echo "actual-mcp: cannot read $f (sops-nix not activated?)" >&2
    exit 1
  fi
done
ACTUAL_PASSWORD="$(cat "$ACTUAL_PASSWORD_FILE")"
ACTUAL_BUDGET_ENCRYPTION_PASSWORD="$(cat "$ACTUAL_ENCRYPTION_PASSWORD_FILE")"
export ACTUAL_PASSWORD ACTUAL_BUDGET_ENCRYPTION_PASSWORD

# Downloaded budget cache: only this user may read it
export ACTUAL_DATA_DIR="${ACTUAL_DATA_DIR:-${XDG_DATA_HOME:-$HOME/.local/share}/actual-mcp}"
install -d -m 0700 "$ACTUAL_DATA_DIR"
chmod 0700 "$ACTUAL_DATA_DIR"

exec npx -y actual-mcp@1.15.1 "$@"
