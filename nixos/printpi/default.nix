# Raspberry Pi 3 Model B (v1.2, 1 GB RAM) that runs Klipper, Moonraker and Mainsail for
# the Ender 3 Pro (see _mixins/services/klipper). LAN only: no Tailscale, nothing reachable
# from outside 10.0.0.0/24, and the Pi itself only talks to the LAN (plus NTP for its clock).
#
# Derivations are built on blackchungus (aarch64 via binfmt emulation) and pushed, as with
# bastion; nothing heavy runs here.
#  - First install: build the image and write it to the USB stick (or a microSD card):
#      nix build .#nixosConfigurations.printpi.config.system.build.sdImage
#      sudo dd if=result/sd-image/printpi.img of=/dev/sdX bs=4M conv=fsync status=progress
#    A Pi 3B (unlike the 3B+) only boots from USB once its OTP bit is set: boot it once from
#    a microSD card holding bootcode.bin, start.elf, fixup.dat and a config.txt with
#    `program_usb_boot_mode=1`, then remove the card.
#  - Updates: `ujust switch-printpi`, i.e. nh-host switch printpi.local
{
  config,
  lib,
  modulesPath,
  pkgs,
  ...
}:
let
  lan = "10.0.0.0/24";
in
{
  # Only the image builder; sd-image-aarch64.nix would also pull in profiles/base.nix,
  # which enables ZFS (broken on the 7.3 kernel) and installer tools
  imports = [ (modulesPath + "/installer/sd-card/sd-image.nix") ];

  image.baseName = "printpi";
  sdImage = {
    compressImage = false;
    # Pi 3 only: GPU firmware, U-Boot and the 3B device trees (from sd-image-aarch64.nix)
    populateFirmwareCommands =
      let
        configTxt = pkgs.writeText "config.txt" ''
          [pi3]
          kernel=u-boot-rpi3.bin
          # Otherwise the serial output will be garbled.
          core_freq=250

          [all]
          arm_64bit=1
          # U-Boot needs this, whether or not the UART is used
          enable_uart=1
          avoid_warnings=1
        '';
      in
      ''
        (cd ${pkgs.raspberrypifw}/share/raspberrypi/boot && cp bootcode.bin fixup*.dat start*.elf $NIX_BUILD_TOP/firmware/)
        cp ${configTxt} firmware/config.txt
        cp ${pkgs.ubootRaspberryPi3_64bit}/u-boot.bin firmware/u-boot-rpi3.bin
        cp ${pkgs.raspberrypifw}/share/raspberrypi/boot/bcm2710-rpi-3-b.dtb firmware/
        cp ${pkgs.raspberrypifw}/share/raspberrypi/boot/bcm2710-rpi-3-b-plus.dtb firmware/
      '';
    populateRootCommands = ''
      mkdir -p ./files/boot
      ${config.boot.loader.generic-extlinux-compatible.populateCmd} -c ${config.system.build.toplevel} -d ./files/boot
    '';
  };

  boot = {
    # U-Boot reads /boot/extlinux/extlinux.conf; no EFI, GRUB or systemd-boot here
    loader = {
      efi.canTouchEfiVariables = lib.mkForce false;
      generic-extlinux-compatible = {
        enable = true;
        configurationLimit = 5;
      };
      grub.enable = lib.mkForce false;
      systemd-boot.enable = lib.mkForce false;
      timeout = lib.mkForce 3;
    };
    consoleLogLevel = lib.mkForce 3;
    kernelParams = [
      "console=ttyS0,115200n8"
      "console=tty0"
    ];
    initrd.availableKernelModules = [
      "usbhid"
      "usb_storage"
      "uas"
    ];
  };

  hardware.enableRedistributableFirmware = true;

  # Nothing for these to do on a Pi
  services.hardware.bolt.enable = lib.mkForce false;
  services.fwupd.enable = lib.mkForce false;
  services.smartd.enable = lib.mkForce false;

  # Wired LAN only. DHCP (give the Pi a reservation on the router); eth0 instead of a
  # USB-path name so the firewall rules below can name it.
  networking = {
    usePredictableInterfaceNames = false;
    useDHCP = false;
    useNetworkd = true;
    wireless.enable = false;
    # The global DNS-over-TLS resolvers are on the internet; use the router's DNS instead
    nameservers = lib.mkForce [ ];
  };
  systemd.network.networks."10-lan" = {
    matchConfig.Name = "eth0";
    networkConfig.DHCP = "ipv4";
    linkConfig.RequiredForOnline = "routable";
  };
  services.resolved.settings.Resolve = {
    DNSOverTLS = lib.mkForce "false";
    FallbackDNS = lib.mkForce [ ];
  };

  # printpi.local, so `nh-host switch printpi.local` finds it (lightweight hosts have
  # avahi off by default)
  services.avahi = {
    enable = true;
    nssmdns4 = true;
    openFirewall = true;
    publish = {
      enable = true;
      addresses = true;
    };
  };

  # LAN only, both ways.
  # In: refuse new connections from anything but the LAN (and IPv6 link-local).
  # Out: the LAN, DHCP, multicast (mDNS) and NTP only; the Pi has no clock of its own.
  # Exception: the moonraker user may open HTTPS connections, for the Discord webhook below.
  networking.firewall = {
    extraCommands = ''
      iptables -I nixos-fw ! -i lo -m conntrack --ctstate NEW ! -s ${lan} -j nixos-fw-refuse
      ip6tables -I nixos-fw ! -i lo -m conntrack --ctstate NEW ! -s fe80::/10 -j nixos-fw-refuse

      iptables -N lan-only-out 2>/dev/null || iptables -F lan-only-out
      iptables -A lan-only-out -o lo -j RETURN
      iptables -A lan-only-out -m conntrack --ctstate ESTABLISHED,RELATED -j RETURN
      iptables -A lan-only-out -d ${lan} -j RETURN
      iptables -A lan-only-out -d 224.0.0.0/4 -j RETURN
      iptables -A lan-only-out -d 255.255.255.255 -j RETURN
      iptables -A lan-only-out -p udp --dport 67 -j RETURN
      iptables -A lan-only-out -p udp --dport 123 -j RETURN
      iptables -A lan-only-out -p tcp --dport 443 -m owner --uid-owner ${toString config.users.users.moonraker.uid} -j RETURN
      iptables -A lan-only-out -j REJECT
      iptables -C OUTPUT -j lan-only-out 2>/dev/null || iptables -A OUTPUT -j lan-only-out

      ip6tables -N lan-only-out 2>/dev/null || ip6tables -F lan-only-out
      ip6tables -A lan-only-out -o lo -j RETURN
      ip6tables -A lan-only-out -m conntrack --ctstate ESTABLISHED,RELATED -j RETURN
      ip6tables -A lan-only-out -d fe80::/10 -j RETURN
      ip6tables -A lan-only-out -d ff00::/8 -j RETURN
      ip6tables -A lan-only-out -j REJECT
      ip6tables -C OUTPUT -j lan-only-out 2>/dev/null || ip6tables -A OUTPUT -j lan-only-out
    '';
    extraStopCommands = ''
      iptables -D OUTPUT -j lan-only-out 2>/dev/null || true
      ip6tables -D OUTPUT -j lan-only-out 2>/dev/null || true
    '';
  };

  # Print alerts on Discord. The webhook URL is a password (anyone who has it can post), so it
  # is not in this repo: Moonraker reads it from /var/lib/moonraker/moonraker.secrets, which
  # is written by hand (owner moonraker, mode 0600) and has to be recreated on a new install:
  #   {"discord": {"webhook": "https://discord.com/api/webhooks/..."}}
  # Without that file Moonraker only shows a warning. A Klipper shutdown ("Timer too close",
  # printer unplugged) arrives as paused or error; a Pi that lost power can't send anything.
  services.moonraker.settings."notifier discord" = {
    url = "{secrets.discord.webhook}";
    events = "started, paused, complete, error, cancelled";
    title = "Ender 3 Pro: print {event_name}";
    body = lib.concatStrings [
      "{event_args[1].filename}"
      "{% if event_name != 'started' %}"
      "{% set minutes = (event_args[1].total_duration / 60) | int %}"
      " after {minutes // 60} h {minutes % 60} min"
      "{% endif %}"
      "{% if event_args[1].message %}. {event_args[1].message}{% endif %}"
      "{% if event_name == 'paused' %}"
      ". If you didn't pause it, Klipper probably shut down: http://printpi.local:8088"
      "{% endif %}"
    ];
  };

  nix = {
    # Closures are pushed from blackchungus; there is no internet to substitute from
    settings = {
      substituters = lib.mkForce [ ];
      extra-substituters = lib.mkForce [ ];
      trusted-users = [ "sangmin" ];
      min-free = 512 * 1024 * 1024;
      max-free = 2 * 1024 * 1024 * 1024;
    };
  };

  # No scheduled disk work: the USB stick is slow and shares the Pi's one USB bus with the
  # printer, and nix-optimise starting mid-print shut Klipper down ("Timer too close",
  # 2026-12-21). The stick has plenty of room; when it fills up, run `sudo nh clean all`
  # on the Pi while nothing is printing. Don't deploy during a print either.
  nix.optimise.automatic = false;
  programs.nh.clean.enable = lib.mkForce false;
  services.fstrim.enable = lib.mkForce false;
  # Nor the man page search index (mandb.service): it took 13 minutes after boot
  documentation.man.cache = {
    enable = lib.mkForce false;
    generateAtRuntime = lib.mkForce false;
  };
}
