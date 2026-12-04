{ ... }:
{
  # hyprpaper is a wallpaper manager and part of the hyprland suite
  services = {
    hyprpaper = {
      enable = true;
      settings = {
        splash = false;
        # hyprpaper >= 0.8 uses `wallpaper { ... }` blocks; `preload` is gone.
        # An empty monitor applies to every output.
        wallpaper = [
          {
            monitor = "";
            path = "/etc/backgrounds/Catppuccin-1920x1080.png";
            fit_mode = "cover";
          }
        ];
      };
    };
  };
}
