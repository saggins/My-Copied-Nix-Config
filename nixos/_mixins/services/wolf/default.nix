# Moonlight game streaming into a private gamescope session, independent of the
# Hyprland desktop. Uses Wolf (Games on Whales): each Moonlight client gets a
# headless Wayland compositor at the resolution/FPS it asks for, and Wolf starts
# the GoW Steam container in it, which runs Steam Big Picture inside gamescope
# with -W/-H/-r taken from the client (GAMESCOPE_WIDTH/HEIGHT/REFRESH). Nothing
# touches the physical outputs, so Hyprland keeps running on the monitors.
#
# - Pair: start pairing in Moonlight, then open the PIN URL Wolf logs:
#   `journalctl -u podman-wolf -f | grep -i pin`.
# - Logs: `journalctl -u podman-wolf -f`; app containers: `podman ps` (WolfSteam_*).
# - Steam's home (login, library, Proton) is /etc/wolf/profile_data/<profile>/Steam,
#   separate from the desktop Steam so both can run at once.
# - config.toml is Wolf's own file (it saves pairings into it). The apps and
#   hostname below are written over it before every start; everything else
#   (paired_clients, ...) is kept.
# - Keyboard/mouse go straight into Wolf's compositor. Gamepads are real uinput
#   devices, so 85-wolf.rules parks them on seat9 with no uaccess ACL and a group
#   the desktop user isn't in; otherwise the desktop (sangmin is in `input`) would
#   pick up the streamed controller too.
{
  hostname,
  lib,
  pkgs,
  ...
}:
let
  installOn = [ "blackchungus" ];

  # Wolf hands these to the app containers it starts as host bind paths, so they
  # are mounted into the Wolf container at the same path. /run/wolf is the
  # podman-wolf unit's own RuntimeDirectory.
  stateDir = "/etc/wolf";
  runtimeDir = "/run/wolf-sockets";

  # renderD128 is the iGPU (i915 loads in the initrd); the RX 7800 XT encodes
  renderNode = "/dev/dri/renderD129";

  inputGroup = "wolf-input";

  steamApp = {
    title = "Steam";
    icon_png_path = "https://games-on-whales.github.io/wildlife/apps/steam/assets/icon.png";
    start_virtual_compositor = true;
    runner = {
      type = "docker";
      name = "WolfSteam";
      image = "ghcr.io/games-on-whales/steam:fedora";
      mounts = [ ];
      env = [
        "RUN_GAMESCOPE=1"
        "GOW_REQUIRED_DEVICES=/dev/input/* /dev/dri/*"
      ];
      devices = [ ];
      ports = [ ];
      base_create_json = builtins.toJSON {
        HostConfig = {
          IpcMode = "host";
          CapAdd = [
            "SYS_ADMIN"
            "SYS_NICE"
            "SYS_PTRACE"
            "NET_RAW"
            "MKNOD"
            "NET_ADMIN"
          ];
          SecurityOpt = [ "seccomp=unconfined" ];
          Ulimits = [
            {
              Name = "nofile";
              Hard = 10240;
              Soft = 10240;
            }
          ];
          Privileged = false;
          DeviceCgroupRules = [
            "c 13:* rmw"
            "c 244:* rmw"
          ];
        };
      };
    };
  };

  managedConfig = (pkgs.formats.toml { }).generate "wolf-managed.toml" {
    hostname = hostname;
    config_version = 7;
    profiles = [
      {
        # The profile Moonlight clients see
        id = "moonlight-profile-id";
        apps = [ steamApp ];
      }
    ];
  };

  syncConfig =
    pkgs.writers.writePython3 "wolf-sync-config" { libraries = [ pkgs.python3Packages.tomlkit ]; }
      ''
        import os
        import sys
        import uuid
        import tomlkit

        managed_path, config_path = sys.argv[1], sys.argv[2]
        with open(managed_path) as f:
            managed = tomlkit.load(f)

        config = tomlkit.document()
        if os.path.exists(config_path):
            with open(config_path) as f:
                config = tomlkit.load(f)
        else:
            config["paired_clients"] = []
        # Wolf won't load a config without one
        if "uuid" not in config:
            config["uuid"] = str(uuid.uuid4())

        for key, value in managed.items():
            config[key] = value

        os.makedirs(os.path.dirname(config_path), exist_ok=True)
        with open(config_path + ".tmp", "w") as f:
            tomlkit.dump(config, f)
        os.replace(config_path + ".tmp", config_path)
      '';

  # Must sort before 73-seat-late.rules, which turns the uaccess tag into an ACL
  # for the active seat's user; extraRules would land in 99-local.rules.
  udevRules = pkgs.writeTextFile {
    name = "wolf-udev-rules";
    destination = "/etc/udev/rules.d/85-wolf.rules";
    text = ''
      # Wolf creates the virtual pads through /dev/uinput and DualSense through /dev/uhid
      KERNEL=="uinput", SUBSYSTEM=="misc", MODE="0660", GROUP="input", OPTIONS+="static_node=uinput"
      KERNEL=="uhid", MODE="0660", GROUP="input"

      # Every Wolf device is named "Wolf ... (virtual) ..."; keep them off seat0
      SUBSYSTEM=="input", ATTR{name}=="Wolf *virtual*", MODE="0660", GROUP="${inputGroup}", ENV{ID_SEAT}="seat9", TAG-="uaccess"
      SUBSYSTEMS=="input", ATTRS{name}=="Wolf *virtual*", MODE="0660", GROUP="${inputGroup}", ENV{ID_SEAT}="seat9", TAG-="uaccess"
      KERNEL=="hidraw*", ATTRS{uevent}=="*HID_NAME=Wolf *virtual*", MODE="0660", GROUP="${inputGroup}", ENV{ID_SEAT}="seat9", TAG-="uaccess"
    '';
  };
in
lib.mkIf (lib.elem hostname installOn) {
  users.groups.${inputGroup} = { };
  services.udev.packages = [ udevRules ];

  # Wolf drives app containers through the Docker API; podman serves it
  virtualisation.podman.dockerSocket.enable = true;

  virtualisation.oci-containers.containers.wolf = {
    image = "ghcr.io/games-on-whales/wolf:stable";
    environment = {
      WOLF_RENDER_NODE = renderNode;
      HOST_APPS_STATE_FOLDER = stateDir;
      XDG_RUNTIME_DIR = runtimeDir;
      WOLF_STOP_CONTAINER_ON_EXIT = "TRUE";
    };
    volumes = [
      "${stateDir}:${stateDir}:rw"
      "${runtimeDir}:${runtimeDir}:rw"
      "/run/podman/podman.sock:/var/run/docker.sock:rw"
      "/dev:/dev:rw"
      "/run/udev:/run/udev:rw"
    ];
    extraOptions = [
      "--network=host"
      "--ipc=host"
      "--device=/dev/dri"
      "--device=/dev/uinput"
      "--device=/dev/uhid"
      "--device-cgroup-rule=c 13:* rmw"
      "--security-opt=label=disable"
    ];
  };

  systemd.services.podman-wolf = {
    requires = [ "podman.socket" ];
    after = [ "podman.socket" ];
    preStart = lib.mkAfter ''
      ${syncConfig} ${managedConfig} ${stateDir}/cfg/config.toml
    '';
  };

  systemd.tmpfiles.rules = [
    "d ${stateDir} 0755 root root -"
    "d ${runtimeDir} 0755 root root -"
  ];

  networking.firewall = {
    # HTTPS, HTTP (pairing), RTSP
    allowedTCPPorts = [
      47984
      47989
      48010
    ];
    # Control, video, audio
    allowedUDPPorts = [
      47999
      48100
      48200
    ];
  };
}
