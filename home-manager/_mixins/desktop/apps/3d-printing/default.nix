# Slicer and CAD for the Ender 3 Pro (Klipper on blackchungus). The printer/print/filament
# profile is imported once by hand: File > Import > Import Config.
# SolidCraft ships an MCP server in solidcraft-cli, registered in Claude Code with
#   claude mcp add -s user solidcraft -- solidcraft-cli mcp --allow-path ~/cad-projects
{
  hostname,
  lib,
  pkgs,
  ...
}:
let
  installOn = [ "blackchungus" ];
in
lib.mkIf (lib.elem hostname installOn) {
  home.packages = with pkgs; [
    prusa-slicer
    # Not in 26.05
    unstable.solidcraft
  ];
}
