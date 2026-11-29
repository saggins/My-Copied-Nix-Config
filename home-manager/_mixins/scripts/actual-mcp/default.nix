# stdio launcher for s-stefanov's actual-mcp (Actual Budget MCP server), registered in
# Claude Code with `claude mcp add --scope user`. The Actual server password and the
# budget's end-to-end encryption password come from sops (actual-password and
# actual-encryption-password in secrets/secrets.yaml) and only live in this process's
# environment, never in Claude Code's config or the process list.
{ config, pkgs, ... }:
let
  name = builtins.baseNameOf (builtins.toString ./.);
  shellApplication = pkgs.writeShellApplication {
    inherit name;
    runtimeInputs = with pkgs; [
      coreutils
      nodejs_22
    ];
    text = ''
      ACTUAL_PASSWORD_FILE="${config.sops.secrets.actual-password.path}"
      ACTUAL_ENCRYPTION_PASSWORD_FILE="${config.sops.secrets.actual-encryption-password.path}"
    ''
    + builtins.readFile ./${name}.sh;
  };
in
{
  home.packages = [ shellApplication ];
  sops.secrets.actual-password = { };
  sops.secrets.actual-encryption-password = { };
}
