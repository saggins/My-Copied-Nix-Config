# Klipper + Moonraker + Mainsail for the Ender 3 Pro (BTT SKR Mini E3 V3).
# - Moving from blackchungus to printpi (Raspberry Pi 3B): both run it until the printer's USB
#   cable is on the Pi; then drop blackchungus from installOn.
# - Web UI: http://10.0.0.123:8088 on blackchungus, http://printpi.local:8088 on the Pi
#   (Caddy serves Mainsail and proxies Moonraker), LAN only.
# - printer.cfg lives here; Klipper rewrites /var/lib/moonraker/config/printer.cfg from it on
#   every restart, keeping the SAVE_CONFIG block, but options set in ./printer.cfg win over
#   it: PID and z_offset results go in ./printer.cfg, only bed meshes rely on SAVE_CONFIG.
#   Edits made in Mainsail's editor are lost on restart; change ./printer.cfg instead.
# - Firmware: firmware.config was made with Klipper's `make menuconfig` (STM32G0B1, 8KiB
#   bootloader, 8MHz crystal, USB on PA11/PA12); regenerate it with `klipper-genconf`.
#   Build: nix build .#nixosConfigurations.blackchungus.config.services.klipper.firmwares.mcu.package
#   The board's microSD slot is dead, so flash over SWD with the Raspberry Pi Debug Probe
#   (SC->SWCLK, SD->SWDIO, GND->GND; board powered by the printer), keeping BTT's bootloader:
#   openocd -f interface/cmsis-dap.cfg -f target/stm32g0x.cfg \
#     -c "program result/klipper.bin 0x08002000 verify reset exit"
{
  config,
  hostname,
  lib,
  pkgs,
  ...
}:
let
  installOn = [
    "blackchungus"
    "printpi"
  ];
  lanInterface =
    {
      blackchungus = "enp6s0";
      printpi = "eth0";
    }
    .${hostname};
  port = 8088;
  stateDir = "/var/lib/moonraker";
in
lib.mkIf (lib.elem "${hostname}" installOn) {
  services.klipper = {
    enable = true;
    # Run as moonraker so both share the API socket, config dir and gcode files
    user = "moonraker";
    group = "moonraker";
    configDir = "${stateDir}/config";
    configFile = ./printer.cfg;
    logFile = "${stateDir}/logs/klippy.log";
    firmwares.mcu = {
      enable = true;
      configFile = ./firmware.config;
    };
  };

  services.moonraker = {
    enable = true;
    inherit stateDir;
    # Only Caddy talks to it
    address = "127.0.0.1";
    settings = {
      authorization.trusted_clients = [
        "10.0.0.0/24"
        "127.0.0.0/8"
        "::1/128"
      ];
      history = { };
      # OctoPrint-compatible upload API, so PrusaSlicer's "Send to printer" works
      # (physical printer: host type OctoPrint, 10.0.0.123:8088, no API key)
      octoprint_compat = { };
    };
  };

  # The module only copies /etc/moonraker.cfg when Moonraker starts and doesn't restart it
  # when that file changes, so settings changes would otherwise wait for a reboot
  systemd.services.moonraker.restartTriggers = [ config.environment.etc."moonraker.cfg".source ];

  systemd.tmpfiles.rules = [
    "d ${stateDir}/config 0755 moonraker moonraker - -"
    "d ${stateDir}/logs 0755 moonraker moonraker - -"
  ];

  # Klipper firmware enumerates as 1d50:614e (/dev/ttyACM*, /dev/serial/by-id/usb-Klipper_*).
  # The klipper unit already has dialout as a supplementary group; pin the node's group and
  # keep ModemManager from probing it, which can garble Klipper's connection.
  services.udev.extraRules = ''
    SUBSYSTEM=="tty", ATTRS{idVendor}=="1d50", ATTRS{idProduct}=="614e", GROUP="dialout", MODE="0660", ENV{ID_MM_DEVICE_IGNORE}="1"
  '';
  users.users.moonraker.extraGroups = [ "dialout" ];

  services.caddy = {
    enable = true;
    # http:// keeps Caddy from requesting certificates or binding :80/:443
    virtualHosts."http://:${toString port}".extraConfig = ''
      @moonraker path /websocket /printer/* /api/* /access/* /machine/* /server/*
      handle @moonraker {
        reverse_proxy 127.0.0.1:7125 {
          header_up X-Real-IP {remote_host}
        }
      }
      handle {
        root * ${pkgs.mainsail}/share/mainsail
        @index path / /index.html
        header @index Cache-Control "no-store, no-cache, must-revalidate"
        try_files {path} /index.html
        file_server
      }
    '';
  };

  networking.firewall = {
    interfaces.${lanInterface}.allowedTCPPorts = [ port ];
    # tailscale0 is a trusted interface, which accepts everything; refuse the port
    # there first so the UI stays LAN-only
    extraCommands = ''
      iptables -I nixos-fw -i tailscale0 -p tcp --dport ${toString port} -j nixos-fw-refuse
      ip6tables -I nixos-fw -i tailscale0 -p tcp --dport ${toString port} -j nixos-fw-refuse
    '';
    extraStopCommands = ''
      iptables -D nixos-fw -i tailscale0 -p tcp --dport ${toString port} -j nixos-fw-refuse || true
      ip6tables -D nixos-fw -i tailscale0 -p tcp --dport ${toString port} -j nixos-fw-refuse || true
    '';
  };
}
