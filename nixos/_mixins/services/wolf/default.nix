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
# - Steam's home (login, settings) is /etc/wolf/<client>/Steam, one per paired client.
#   Its library is the desktop Steam's steamapps, bind-mounted (both run as uid 1000).
# - wolf-game-guard: while a game container runs, the desktop Steam is closed (two
#   clients writing one library corrupt it), LM Studio models are unloaded and
#   `services.wolf.pauseUnits` are stopped, then restarted when it ends. Starting one
#   of those units ends the game. The desktop `steam` command refuses to start while a
#   game runs (wrapper below, keyed on the guard's /run/wolf-game-guard/game).
# - config.toml is Wolf's own file (it saves pairings into it). The apps and
#   hostname below are written over it before every start; everything else
#   (paired_clients, ...) is kept.
# - Keyboard/mouse go straight into Wolf's compositor. Gamepads are real uinput
#   devices, so 85-wolf.rules parks them on seat9 with no uaccess ACL and a group
#   the desktop user isn't in; otherwise the desktop (sangmin is in `input`) would
#   pick up the streamed controller too.
{
  config,
  hostname,
  lib,
  pkgs,
  username,
  ...
}:
let
  installOn = [ "blackchungus" ];
  cfg = config.services.wolf;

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
      mounts = [
        "/home/${username}/.local/share/Steam/steamapps:/home/retro/.local/share/Steam/steamapps:rw"
      ]
      ++ map (path: "${path}:${path}:rw") cfg.extraLibraries;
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

  gamePattern = "^WolfSteam_";
  steamPackage = config.programs.steam.package;
  # Shadows `steam` on PATH (desktop entry, launchers): two Steam clients writing one
  # library corrupt it, so the desktop one waits for the stream's game to end.
  steamWrapper = lib.hiPrio (
    pkgs.writeShellApplication {
      name = "steam";
      runtimeInputs = [ pkgs.libnotify ];
      text = ''
        # -shutdown only stops a running client, so always let it through
        if [ -e /run/wolf-game-guard/game ] && [[ " $* " != *" -shutdown "* ]]; then
          msg="A Moonlight game is using the Steam library. Quit Steam on the stream first."
          echo "steam: $msg" >&2
          notify-send --app-name=Steam --icon=steam "Steam is in use by Moonlight" "$msg" || true
          exit 1
        fi
        exec ${steamPackage}/bin/steam "$@"
      '';
    }
  );
  gameGuard = pkgs.writeShellApplication {
    name = "wolf-game-guard";
    runtimeInputs = with pkgs; [
      coreutils
      gnugrep
      jq
      podman
      procps
      systemd
      util-linux
    ];
    text = builtins.readFile ./wolf-game-guard.sh;
  };
  stopGames = pkgs.writeShellApplication {
    name = "stop-wolf-games";
    runtimeInputs = with pkgs; [
      gnugrep
      podman
    ];
    text = ''
      games=$(podman ps --filter status=running --format '{{.Names}}' | grep -E '${gamePattern}' || true)
      if [ -n "$games" ]; then
        echo "Ending Wolf game session(s) so this service gets the GPU: $games"
        # shellcheck disable=SC2086
        podman stop $games
      fi
    '';
  };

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
{
  options.services.wolf.pauseUnits = lib.mkOption {
    type = lib.types.listOf lib.types.str;
    default = [ ];
    description = ''
      systemd units (without .service) that give way to a Wolf game session: stopped
      while one runs and started again after. Starting one ends the running game.
    '';
  };

  options.services.wolf.extraLibraries = lib.mkOption {
    type = lib.types.listOf lib.types.str;
    default = [ ];
    description = ''
      Host paths holding extra Steam library folders, bind-mounted into the stream's
      Steam container at the same path so a library entry works in both Steams.
    '';
  };

  config = lib.mkIf (lib.elem hostname installOn) {
    users.groups.${inputGroup} = { };
    environment.systemPackages = lib.optional config.programs.steam.enable steamWrapper;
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

    systemd.services = {
      podman-wolf = {
        requires = [ "podman.socket" ];
        after = [ "podman.socket" ];
        preStart = lib.mkAfter ''
          ${syncConfig} ${managedConfig} ${stateDir}/cfg/config.toml
        '';
      };

      wolf-game-guard = {
        description = "Give the GPU and Steam library to Wolf game sessions";
        after = [ "podman-wolf.service" ] ++ map (u: "${u}.service") cfg.pauseUnits;
        wantedBy = [ "multi-user.target" ];
        environment = {
          PAUSE_UNITS = lib.concatStringsSep " " cfg.pauseUnits;
          DESKTOP_USER = username;
          GAME_PATTERN = gamePattern;
          STEAM_BIN = "${steamPackage}/bin/steam";
        };
        serviceConfig = {
          ExecStart = lib.getExe gameGuard;
          Restart = "always";
          RestartSec = 5;
          # Keep the record of what it stopped across its own restarts
          RuntimeDirectory = "wolf-game-guard";
          RuntimeDirectoryPreserve = true;
        };
      };
    }
    # "+": root even for User= units, "-": never block the unit from starting
    // lib.genAttrs cfg.pauseUnits (_: {
      serviceConfig.ExecStartPre = lib.mkBefore [ "-+${lib.getExe stopGames}" ];
    });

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
  };
}
