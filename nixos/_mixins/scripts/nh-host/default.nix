{ pkgs, ... }:
let
  name = builtins.baseNameOf (builtins.toString ./.);
  shellApplication = pkgs.writeShellApplication {
    inherit name;
    runtimeInputs = with pkgs; [
      bc
      uutils-coreutils-noprefix
      nh
    ];
    text = builtins.readFile ./${name}.sh;
  };
in
# build-host, switch-host and switch-vps-host are ujust recipes (home-manager/default.nix)
{
  environment.systemPackages = [ shellApplication ];
}
