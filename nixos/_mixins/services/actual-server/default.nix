# Actual Budget, tailnet-only at https://workhorse.<tailNet>:8448.
#
# Sign-in: OpenID via Authentik (blueprints/actual.yaml in the authentik mixin). On start
# Actual reads the openId block, runs discovery and makes OpenID the active login method.
# The first OpenID login becomes the owner/admin and takes over the budgets of the old
# password login; later users must be added by that admin (Server settings > User
# Directory) under their Authentik username before they can sign in. The server
# password stays as a fallback.
#
# Requires the sops key `actual-oidc-secret` in secrets/workhorse.yaml (also as
# ACTUAL_OIDC_CLIENT_SECRET in authentik-env) before switching. Never write that file
# yourself: the user edits secrets/ directly.
{
  hostname,
  lib,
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
    settings = {
      hostname = "127.0.0.1";
      loginMethod = "openid";
      openId = {
        discoveryURL = "https://${domain}:8444/application/o/actual/.well-known/openid-configuration";
        client_id = "actual";
        # DynamicUser can't read the sops file; preStart reads the credential copy
        client_secret._secret = "/run/credentials/actual.service/oidc-secret";
        # Callback is <server_hostname>/openid/callback
        server_hostname = "https://${domain}:${toString publicPort}";
        authMethod = "openid";
      };
    };
  };

  # Discovery runs once at startup, so start after Authentik
  systemd.services.actual = {
    after = [ "authentik.service" ];
    wants = [ "authentik.service" ];
    serviceConfig.LoadCredential = [ "oidc-secret:${config.sops.secrets.actual-oidc-secret.path}" ];
  };

  # Must match ACTUAL_OIDC_CLIENT_SECRET in the authentik env file
  sops.secrets.actual-oidc-secret = {
    mode = "0400";
    owner = "root";
    group = "root";
    sopsFile = ../../../../secrets/workhorse.yaml;
    restartUnits = [ "actual.service" ];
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
