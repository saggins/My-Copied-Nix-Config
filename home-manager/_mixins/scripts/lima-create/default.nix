{
  config,
  isLightweight,
  lib,
  pkgs,
  ...
}:
let
  name = builtins.baseNameOf (builtins.toString ./.);
  shellApplication = pkgs.writeShellApplication {
    inherit name;
    runtimeInputs = with pkgs; [
      bc
      uutils-coreutils-noprefix
      gawk
      gnused
      unstable.lima-full
      procps
    ];
    text = builtins.readFile ./${name}.sh;
  };
in
lib.mkIf (!isLightweight) {
  home = {
    file = {
      "${config.home.homeDirectory}/.lima/_templates/blackace.yaml".text =
        builtins.readFile ./blackace.yaml;
      "${config.home.homeDirectory}/.lima/_templates/defender.yaml".text =
        builtins.readFile ./defender.yaml;
      "${config.home.homeDirectory}/.lima/_templates/fighter.yaml".text =
        builtins.readFile ./fighter.yaml;
    };
    packages = with pkgs; [ shellApplication ];
  };
  programs.ujust.recipes = ''
    [doc('Create a Lima VM from a template: blackace, defender or fighter')]
    [group('vm')]
    vm-create template:
        @${shellApplication}/bin/${name} {{ quote(template) }}
  '';
  programs.fish.shellAliases = {
    blackace = "limactl shell blackace";
    defender = "limactl shell defender";
    fighter = "limactl shell fighter";
  };
}
