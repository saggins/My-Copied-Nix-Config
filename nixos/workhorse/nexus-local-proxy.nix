# Nexus download proxy for MO2 on the Windows PC: answers MO2's download-link requests
# with LAN links for archives already on the NAS. Writes only to its store, /mnt/nmm-proxy
# (the module grants that via ReadWritePaths); other roots are only read.
#
# Sign-in: the library UI, /ll and the browser live view are at
# https://workhorse.<tailNet>:8449 behind Authentik forward auth (provider, app and
# admins-only binding in the authentik mixin's blueprints/nexus-local-proxy.yaml).
# They listen on loopback only; the LAN port 8765 keeps just what MO2 and Windows need
# (/f/, /c/, /proxy.pac, /ca.cer) and redirects everything else to the sign-in URL.
{
  config,
  hostname,
  inputs,
  lib,
  tailNet,
  ...
}:
let
  domain = "${hostname}.${tailNet}";
  uiPort = 8449; # 8444 Authentik, 8445 Gitea, 8446 pebble-ring, 8447 Nextcloud, 8448 Actual
  uiListen = "127.0.0.1:8775";
  authentik = "http://127.0.0.1:9000"; # serves the embedded outpost
in
{
  imports = [ inputs.nexus-local-proxy.nixosModules.default ];

  services.nexus-local-proxy = {
    enable = true;
    store = "/mnt/nmm-proxy";
    roots = [ "/mnt/skyrim-downloads" ];
    gameFolders = {
      skyrim = "Skyrim"; # keep original Skyrim (LE) files with SE
      fallout3 = "FalloutNV"; # Fallout 3 files are used with New Vegas (TTW)
    };
    publicUrl = "http://10.0.0.179:8765";
    ui = {
      listen = uiListen;
      url = "https://${domain}:${toString uiPort}";
    };
    # TCP 3128 (proxy) and 8765 (MO2's files, the proxy script, the CA), LAN NIC only
    openFirewallOn = [ "enp0s31f6" ];
    # Virtual browser: free-account Nexus downloads, LoversLab pages and downloads, and the
    # live view (behind the SSO above). Its Nexus/LoversLab logins live in its own profile
    # in /var/lib/nexus-local-proxy; log in once through the live view after the first start.
    browser = {
      enable = true;
      flaresolverrUrl = "http://127.0.0.1:${toString config.services.flaresolverr.port}";
    };
  };

  # Tried first on Cloudflare checks (loopback only; the firewall stays closed)
  services.flaresolverr.enable = true;

  # Hermes gets the library as MCP tools (search, identify archives, browser queue);
  # stdio, talking to the UI listener above.
  services.hermes-agent.mcpServers.nexus-local-proxy = lib.mkIf config.services.hermes-agent.enable {
    command = lib.getExe config.services.nexus-local-proxy.mcpPackage;
  };

  # tailscale0 is a trusted interface, so uiPort is reachable on the tailnet only.
  # Unauthenticated requests are sent to Authentik's login; the outpost's own paths
  # (login callback, sign-out) are proxied to it as well.
  services.caddy = lib.mkIf config.services.tailscale.enable {
    enable = true;
    virtualHosts."${domain}:${toString uiPort}".extraConfig = ''
      route {
        reverse_proxy /outpost.goauthentik.io/* ${authentik}
        forward_auth ${authentik} {
          uri /outpost.goauthentik.io/auth/caddy
          copy_headers X-Authentik-Username X-Authentik-Groups X-Authentik-Email X-Authentik-Name X-Authentik-Uid
          trusted_proxies private_ranges
        }
        reverse_proxy http://${uiListen}
      }
    '';
  };
}
