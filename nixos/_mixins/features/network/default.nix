{
  config,
  hostname,
  isLaptop,
  isLightweight,
  isWorkstation,
  lib,
  pkgs,
  username,
  ...
}:
let
  useDoT = if isLaptop then "opportunistic" else "true";
  unmanagedInterfaces =
    lib.optionals config.services.tailscale.enable [ "tailscale0" ]
    ++ lib.optionals config.virtualisation.incus.enable [ "incusbr0" ];

  # Trust the incus bridge interface, if incus is enabled
  # Trust the tailscale interface, if tailscale is enabled
  trustedInterfaces =
    lib.optionals config.services.tailscale.enable [ "tailscale0" ]
    ++ lib.optionals config.virtualisation.incus.enable [ "incusbr0" ];

  # Per-host firewall configuration; mostly for Syncthing which is configured via Home Manager
  allowedTCPPorts = { };
  allowedUDPPorts = { };

  # Define DNS settings for specific users
  # - https://mullvad.net/en/help/dns-over-https-and-dns-over-tls
  mullvadDns = [
    "194.242.2.2#dns.mullvad.net"
    "2a07:e340::2#dns.mullvad.net"
  ];
  # adblock.dns.mullvad.net; ads, trackers
  mullvadAdblockDns = [
    "194.242.2.3#adblock.dns.mullvad.net"
    "2a07:e340::3#adblock.dns.mullvad.net"
  ];
  # base.dns.mullvad.net; ads, trackers, malware
  mullvadBlockmalwareDns = [
    "194.242.2.4#base.dns.mullvad.net"
    "2a07:e340::4#base.dns.mullvad.net"
  ];
  # family.dns.mullvad.net; ads, trackers, malware, adult, gambling
  mullvadFamilyDns = [
    "194.242.2.6#family.dns.mullvad.net"
    "2a07:e340::6#family.dns.mullvad.net"
  ];
  # Cloudflare, after Mullvad in each list: resolved moves on to the next server when one
  # times out (workhorse can't reach Mullvad at all), and while it waits on a dead one every
  # NXDOMAIN takes ~2 min, stalling nscd and everything that resolves users through it.
  # - https://developers.cloudflare.com/1.1.1.1/setup/
  cloudflareDns = [
    "1.1.1.1#cloudflare-dns.com"
    "1.0.0.1#cloudflare-dns.com"
    "2606:4700:4700::1111#cloudflare-dns.com"
    "2606:4700:4700::1001#cloudflare-dns.com"
  ];
  # security.cloudflare-dns.com; malware
  cloudflareBlockmalwareDns = [
    "1.1.1.2#security.cloudflare-dns.com"
    "1.0.0.2#security.cloudflare-dns.com"
    "2606:4700:4700::1112#security.cloudflare-dns.com"
    "2606:4700:4700::1002#security.cloudflare-dns.com"
  ];
  # family.cloudflare-dns.com; malware, adult
  cloudflareFamilyDns = [
    "1.1.1.3#family.cloudflare-dns.com"
    "1.0.0.3#family.cloudflare-dns.com"
    "2606:4700:4700::1113#family.cloudflare-dns.com"
    "2606:4700:4700::1003#family.cloudflare-dns.com"
  ];
  # https://adguard-dns.io/en/public-dns.html
  adguardDns = [
    "94.140.14.140#unfiltered.adguard-dns.com"
    "94.140.14.141#unfiltered.adguard-dns.com"
    "2a10:50c0::1:ff#unfiltered.adguard-dns.com"
    "2a10:50c0::2:ff#unfiltered.adguard-dns.com"
  ];
  adguardBlockmalwareDns = [
    "94.140.14.14#dns.adguard-dns.com"
    "94.140.15.15#dns.adguard-dns.com"
    "2a10:50c0::ad1:ff#dns.adguard-dns.com"
    "2a10:50c0::ad2:ff#dns.adguard-dns.com"
  ];
  adguardFamilyDns = [
    "94.140.14.15#family.adguard-dns.com"
    "94.140.15.16#family.adguard-dns.com"
    "2a10:50c0::bad1:ff#family.adguard-dns.com"
    "2a10:50c0::bad2:ff#family.adguard-dns.com"
  ];

  fallbackDns = if useDoT == "true" then mullvadDns ++ cloudflareDns else adguardDns;
  userDns = {
    louise =
      if useDoT == "true" then
        mullvadBlockmalwareDns ++ cloudflareBlockmalwareDns
      else
        adguardBlockmalwareDns;
    agatha = if useDoT == "true" then mullvadFamilyDns ++ cloudflareFamilyDns else adguardFamilyDns;
  };
in
{
  imports = lib.optional (builtins.pathExists (./. + "/${hostname}.nix")) ./${hostname}.nix;

  environment.systemPackages =
    with pkgs;
    lib.optionals config.networking.networkmanager.enable [
      ifwifi
    ];

  programs.captive-browser = lib.mkIf isLaptop {
    enable = true;
    browser = ''
      env XDG_CONFIG_HOME="$PREV_CONFIG_HOME" ${pkgs.chromium}/bin/chromium --user-data-dir=$HOME/.local/share/chromium-captive --proxy-server="socks5://$PROXY" --host-resolver-rules="MAP * ~NOTFOUND , EXCLUDE localhost" --no-first-run --new-window --incognito -no-default-browser-check http://neverssl.com
    '';
    interface = "wlan0";
  };

  networking = {
    firewall = {
      enable = true;
      allowedTCPPorts =
        lib.optionals (builtins.hasAttr hostname allowedTCPPorts)
          allowedTCPPorts.${hostname};
      allowedUDPPorts =
        lib.optionals (builtins.hasAttr hostname allowedUDPPorts)
          allowedUDPPorts.${hostname};
      inherit trustedInterfaces;
    };
    hostName = hostname;
    nameservers = if builtins.hasAttr username userDns then userDns.${username} else fallbackDns;
    networkmanager = lib.mkIf isWorkstation {
      # A NetworkManager dispatcher script to open a browser window when a captive portal is detected
      dispatcherScripts = [
        {
          source = pkgs.writeText "captivePortal" ''
            #!/usr/bin/env bash
            LOGGER="${pkgs.util-linux}/bin/logger -s -t captive-portal"

            case "$2" in
              connectivity-change)
                $LOGGER "Dispatcher script triggered on connectivity change: $CONNECTIVITY_STATE"
                if [ "$CONNECTIVITY_STATE" == "PORTAL" ]; then
                  $LOGGER "Captive portal detected"
                  USER_ID=$(${pkgs.uutils-coreutils-noprefix}/bin/id -u "${username}")
                  USER_SESSION=$(/run/current-system/sw/bin/loginctl list-sessions --no-legend | ${pkgs.gawk}/bin/awk -v uid="$USER_ID" '$3 == uid {print $1}' | ${pkgs.uutils-coreutils-noprefix}/bin/head -n 1)
                  XDG_RUNTIME_DIR="/run/user/$USER_ID"
                  if [ -z "$USER_SESSION" ]; then
                    $LOGGER "No active session found for user '${username}'"
                    exit 1
                  else
                    $LOGGER "Found session $USER_SESSION for user '${username}'"
                  fi

                  # Get display variables for X11/Wayland
                  DISPLAY=$(/run/current-system/sw/bin/loginctl show-session "$USER_SESSION" -p Display | ${pkgs.uutils-coreutils-noprefix}/bin/cut -d'=' -f 2)
                  WAYLAND_DISPLAY=$(/run/current-system/sw/bin/loginctl show-session "$USER_SESSION" -p Type | ${pkgs.gnugrep}/bin/grep -q "wayland" && \
                    ls -1 $XDG_RUNTIME_DIR | ${pkgs.gnugrep}/bin/grep -m1 "^wayland-[0-9]$" || echo "")
                  # Build environment string based on available display server
                  ENV_VARS="DBUS_SESSION_BUS_ADDRESS=unix:path=$XDG_RUNTIME_DIR/bus XDG_RUNTIME_DIR=$XDG_RUNTIME_DIR"
                  if [ -n "$DISPLAY" ]; then
                    ENV_VARS="$ENV_VARS DISPLAY=$DISPLAY"
                    $LOGGER "X11: $DISPLAY"
                  fi
                  if [ -n "$WAYLAND_DISPLAY" ]; then
                    ENV_VARS="$ENV_VARS WAYLAND_DISPLAY=$WAYLAND_DISPLAY"
                    $LOGGER "Wayland: $WAYLAND_DISPLAY"
                  fi
                  $LOGGER "Running browser as '${username}'"
                  TIMEOUT_CMD="${pkgs.uutils-coreutils-noprefix}/bin/timeout 30"
                  ${pkgs.util-linux}/bin/runuser -l "${username}" -c "$ENV_VARS $TIMEOUT_CMD ${pkgs.xdg-utils}/bin/xdg-open \"http://neverssl.com\""
                fi
                ;;
              *) exit 0;;
            esac
          '';
          type = "basic";
        }
      ];
      # Use resolved for DNS resolution; tailscale MagicDNS requires it
      dns = "systemd-resolved";
      enable = true;
      unmanaged = unmanagedInterfaces;
      wifi.backend = "iwd";
      settings.connectivity = lib.mkIf isLaptop {
        uri = "http://google.cn/generate_204";
        response = "";
      };
    };
    # https://wiki.nixos.org/wiki/Incus
    nftables.enable = lib.mkIf config.virtualisation.incus.enable true;
    useDHCP = lib.mkDefault true;
  };
  services = {
    # mDNS has no business on a public VPS interface
    avahi = lib.mkIf (!isLightweight) {
      enable = true;
      nssmdns4 = true;
      publish = {
        addresses = true;
        enable = true;
        workstation = isWorkstation;
      };
    };
    # Use resolved for DNS resolution; tailscale MagicDNS requires it
    resolved = {
      enable = true;
      domains = [ "~." ];
      dnsovertls = useDoT;
      dnssec = "false";
      inherit fallbackDns;
    };
  };

  # Belt and braces disable WiFi power saving
  systemd.services.disable-wifi-powersave =
    lib.mkIf
      (
        lib.isBool config.networking.networkmanager.wifi.powersave
        && config.networking.networkmanager.wifi.powersave
        && isLaptop
      )
      {
        wantedBy = [ "multi-user.target" ];
        path = [ pkgs.iw ];
        script = ''
          iw dev wlan0 set power_save off
        '';
      };
  # Workaround https://github.com/NixOS/nixpkgs/issues/180175
  systemd.services.NetworkManager-wait-online.enable = lib.mkIf config.networking.networkmanager.enable false;

  users.users.${username}.extraGroups = lib.optionals config.networking.networkmanager.enable [
    "networkmanager"
  ];
}
