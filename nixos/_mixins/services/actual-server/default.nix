# Actual Budget, tailnet-only at https://workhorse.<tailNet>:8448.
#
# Sign-in: the server password. OpenID via Authentik was dropped so API clients (the
# actual-mcp MCP server) can log in with the password. Leaving OpenID out of the config
# does not switch an existing server back: run disable-openid once, see below.
#
#   sudo systemctl stop actual
#   sudo systemd-run --pty --wait --collect -p DynamicUser=yes -p User=actual \
#     -p StateDirectory=actual -p WorkingDirectory=/var/lib/actual \
#     -E ACTUAL_DATA_DIR=/var/lib/actual -E NODE_PATH=<package>/actual/lib/node_modules \
#     <node from bin/actual-server> <package>/lib/actual/packages/sync-server/scripts/disable-openid.js
#   sudo systemctl start actual
{
  hostname,
  lib,
  pkgs,
  config,
  tailNet,
  ...
}:
let
  installOn = [ "workhorse" ];
  cfg = config.services.actual.settings;
  domain = "${hostname}.${tailNet}";
  # Own port rather than a sub-path: the web client loads /static/... absolutely
  publicPort = 8448; # 8444 Authentik, 8445 Gitea, 8446 pebble-ring, 8447 Nextcloud
in
lib.mkIf (lib.elem hostname installOn) {
  services.actual = {
    enable = true;
    package = pkgs.unstable.actual-server;
    settings = {
      hostname = "127.0.0.1";
      loginMethod = "password";
    };
  };

  # tailscale0 is a trusted interface, so publicPort is reachable on the tailnet only
  services.caddy = lib.mkIf (config.services.actual.enable && config.services.tailscale.enable) {
    enable = true;
    virtualHosts."${domain}:${toString publicPort}" = {
      extraConfig = ''
        reverse_proxy ${cfg.hostname}:${toString cfg.port}
      '';
    };
  };
}
