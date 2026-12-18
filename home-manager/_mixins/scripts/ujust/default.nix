{
  config,
  lib,
  pkgs,
  ...
}:
let
  name = builtins.baseNameOf (builtins.toString ./.);
  justfile = pkgs.writeText "ujust-justfile" ''
    set shell := ["${pkgs.bash}/bin/bash", "-euo", "pipefail", "-c"]

    ${config.programs.ujust.recipes}
  '';
  shellApplication = pkgs.writeShellApplication {
    inherit name;
    runtimeInputs = with pkgs; [ just ];
    text = ''
      UJUST_JUSTFILE="${justfile}"
    ''
    + builtins.readFile ./${name}.sh;
  };
in
{
  # Mixins add recipes here the way they add shellAliases
  options.programs.ujust.recipes = lib.mkOption {
    type = lib.types.lines;
    default = "";
    description = "Recipes for the ujust justfile. Use store paths so they don't depend on PATH.";
  };

  config = {
    home.packages = [ shellApplication ];
    # Complete recipe names, the same way just's own fish completion does
    xdg.configFile."fish/completions/ujust.fish".text = ''
      complete -c ujust -f -a "(ujust --summary 2>/dev/null | string split ' ')"
    '';
  };
}
