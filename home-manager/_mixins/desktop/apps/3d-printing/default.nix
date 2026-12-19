# Slicer for the Ender 3 Pro (Klipper on blackchungus). The printer/print/filament
# profile is imported once by hand: File > Import > Import Config.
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
  ];
}
