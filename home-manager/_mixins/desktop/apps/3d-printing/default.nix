# Slicer and CAD for the Ender 3 Pro (Klipper on blackchungus). The printer/print/filament
# profile is imported once by hand: File > Import > Import Config.
# print-vault (pkgs/print-vault) keeps the prints that came out right in ~/Prints and
# opens their files in prusa-slicer.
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
    print-vault
  ];
}
