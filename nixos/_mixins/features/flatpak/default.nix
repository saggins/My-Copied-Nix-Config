# Flatpak (nix-flatpak) for apps nixpkgs doesn't carry yet.
# - PrusaSlicer 3.0 beta (flathub-beta): built-in MCP server for AI agents, enable it
#   in Preferences (http://127.0.0.1:16193/mcp). Its config lives in PrusaSlicer3-dev,
#   so it runs alongside the nixpkgs PrusaSlicer 2.9 without touching its presets.
{
  hostname,
  lib,
  ...
}:
let
  installOn = [ "blackchungus" ];
in
lib.mkIf (lib.elem hostname installOn) {
  services.flatpak = {
    enable = true;
    remotes = [
      {
        name = "flathub";
        location = "https://dl.flathub.org/repo/flathub.flatpakrepo";
      }
      # Beta builds; their runtimes still come from flathub
      {
        name = "flathub-beta";
        location = "https://flathub.org/beta-repo/flathub-beta.flatpakrepo";
      }
    ];
    packages = [
      {
        appId = "com.prusa3d.PrusaSlicer";
        origin = "flathub-beta";
      }
    ];
  };
}
