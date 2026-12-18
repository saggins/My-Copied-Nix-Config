# hermes-agent: Nous Research's Hermes Agent, run headless as the gateway systemd service.
# Module comes from the hermes-agent flake input (services.hermes-agent).
#
# - This is the only Hermes gateway on the host (Discord, cron, memory, skills). It runs as
#   ${username}, not a dedicated hermes user, because its jobs work in ${username}'s home
#   (e.g. the Canvas daily note in ~/Documents/school-notes) and use ${username}'s Chromium.
#   It also lets Hermes Desktop over SSH as ${username} attach to the same gateway.
# - addToSystemPackages puts the `hermes` CLI on PATH and exports HERMES_HOME system-wide, so
#   running `hermes` in a terminal or over SSH shares config, sessions, skills and cron with
#   the service instead of creating a separate ~/.hermes.
# - State lives in /var/lib/hermes (owned by ${username}, group `hermes`). Don't run
#   `hermes gateway install`: it would add a second, per-user gateway.
# - API keys: run `hermes setup` (writes $HERMES_HOME/.env), or move them to sops and set
#   environmentFiles below.
# - Miyo: search over the notes Miyo indexes, via its stdio MCP server (see mcpServers below).
# - desktopOn hosts get Hermes Desktop and the `hermes` CLI (Desktop bundles its own copy but
#   doesn't put it on PATH), no gateway service. Point Desktop at workhorse's gateway over SSH.
#   The CLI there uses a local ~/.hermes, separate from workhorse's.
{
  config,
  hostname,
  inputs,
  lib,
  pkgs,
  username,
  ...
}:
let
  installOn = [ "workhorse" ];
  desktopOn = [ "blackchungus" ];
in
lib.mkMerge [
  (lib.mkIf (lib.elem "${hostname}" desktopOn) {
    environment.systemPackages = with inputs.hermes-agent.packages.${pkgs.stdenv.hostPlatform.system}; [
      default
      desktop
    ];
  })
  (lib.mkIf (lib.elem "${hostname}" installOn) {
    services.hermes-agent = {
      enable = true;
      addToSystemPackages = true;
      user = username;
      group = "hermes";
      createUser = false;
      # environmentFiles = [ config.sops.secrets.hermes-env.path ];

      # LM Studio on another machine on the LAN. Keyed like the built-in `lmstudio` provider,
      # so `/model` and `hermes model` use this address instead of 127.0.0.1:1234. Merged into
      # config.yaml, so the default model picked with `hermes model` is kept. Not set through
      # `environment` (LM_BASE_URL): that rewrites $HERMES_HOME/.env and drops the API keys.
      settings.providers.lmstudio = {
        name = "LM Studio";
        api = "http://10.0.0.123:1234/v1";
      };

      # Miyo (services.miyo, a user service for ${username}). `miyo mcp` is stdio and forwards
      # tool calls to the engine's local API. It starts with nothing shared: after Hermes calls
      # it once, run `miyo connections` and `miyo connections share <app> <folder>`.
      mcpServers.miyo = lib.mkIf config.services.miyo.enable {
        command = lib.getExe config.services.miyo.package;
        args = [ "mcp" ];
        env.MIYO_URL = "http://127.0.0.1:8742";
      };
    };

    # Same environment the old per-user gateway had: ${username}'s home, writable. The unit
    # is ProtectSystem=strict, so the home has to be listed explicitly.
    systemd.services.hermes-agent = {
      environment.HOME = lib.mkForce "/home/${username}";
      serviceConfig.ReadWritePaths = [ "/home/${username}" ];
    };

    # The module makes HERMES_HOME 2770, but the CLI refuses to attach to the gateway when
    # its home is writable by a group other than the owner's private one. Keep it 2750: once
    # after the module's activation script, and in a tmpfiles file that sorts before
    # 00-nixos.conf (the earliest file wins for a path).
    system.activationScripts.hermes-home-private = lib.stringAfter [ "hermes-agent-setup" ] ''
      chmod 2750 ${config.services.hermes-agent.stateDir}/.hermes
    '';
    systemd.tmpfiles.settings."00-hermes-home"."${config.services.hermes-agent.stateDir}/.hermes".d = {
      user = username;
      group = "hermes";
      mode = "2750";
    };

    # The module only creates the group with createUser; cron dispatch needs ${username} to
    # linger (a user manager without a login), which the old user service relied on too.
    users.groups.hermes = { };
    users.users.${username} = {
      extraGroups = [ "hermes" ];
      linger = true;
      # Hermes Desktop's SSH connection runs `python3 -` on this host before it starts the
      # dashboard (its update-in-progress check), and fails closed without it.
      packages = [ pkgs.python3 ];
    };

    # sops.secrets.hermes-env = {
    #   sopsFile = ../../../../secrets/hermes.yaml;
    #   key = "env";
    #   owner = username;
    #   restartUnits = [ "hermes-agent.service" ];
    # };
  })
]
