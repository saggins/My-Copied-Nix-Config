{
  inputs,
  lib,
  pkgs,
  username,
  ...
}:
let
  installFor = [ "sangmin" ];
  inherit (pkgs.stdenv) isLinux;
in
lib.mkIf (lib.elem username installFor) {
  nixpkgs.overlays = [
    inputs.claude-desktop.overlays.default
  ];
  # Official Linux beta (Debian .deb); there's no darwin build in this flake.
  home.packages = lib.optionals isLinux [ pkgs.claude-desktop ];
}
