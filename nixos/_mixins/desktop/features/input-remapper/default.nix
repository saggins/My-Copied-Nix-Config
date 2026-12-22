{
  config,
  isInstall,
  lib,
  ...
}:
lib.mkIf isInstall {
  services = {
    input-remapper = {
      enable = true;
    };
  };
  # Apply presets marked "Autoload" in the GUI at login; the package ships
  # the autostart entry but nothing installs it.
  environment.etc."xdg/autostart/input-remapper-autoload.desktop".source =
    "${config.services.input-remapper.package}/share/applications/input-remapper-autoload.desktop";
}
