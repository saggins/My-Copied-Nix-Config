# Slicer and CAD for the Ender 3 Pro (Klipper on blackchungus). The printer/print/filament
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
    # Keeps the prints that came out right (~/Prints) and opens them in prusa-slicer
    print-vault
    prusa-slicer
  ];
}
