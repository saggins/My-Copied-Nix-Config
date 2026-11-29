# Static index of workhorse's web services at https://workhorse.<tailNet>/ (Caddy on 443,
# Tailscale cert). The list is built from Caddy's `<domain>:<port>` vhosts, so a new
# service shows up automatically; `known` only gives known ports a friendly label and an
# icon path, and `extraLinks` covers services that don't go through Caddy. Icons load
# live from each service; one that's missing or fails falls back to a letter badge.
{
  config,
  hostname,
  lib,
  pkgs,
  tailNet,
  ...
}:
let
  installOn = [ "workhorse" ];
  domain = "${hostname}.${tailNet}";

  known = {
    "8444" = {
      name = "Authentik";
      icon = "/static/dist/assets/icons/icon.png";
    };
    "8445" = {
      name = "Gitea";
      icon = "/assets/img/favicon.svg";
    };
    "8446".name = "pebble-ring";
    "8447" = {
      name = "Nextcloud";
      icon = "/apps/theming/favicon";
    };
    "8448" = {
      name = "Actual";
      icon = "/favicon.ico";
    };
  };
  # UniFi's icon path changes with every release, so it gets the letter badge
  extraLinks = [
    {
      name = "Nix binary cache";
      url = "http://${domain}/nix-cache-info";
    }
    {
      name = "UniFi controller";
      url = "https://${domain}:8443/";
    }
  ];

  prefix = "${domain}:";
  caddyLinks = map (
    vhost:
    let
      port = lib.removePrefix prefix vhost;
      k = known.${port} or { };
    in
    {
      name = k.name or "Port ${port}";
      url = "https://${vhost}/";
    }
    // lib.optionalAttrs (k ? icon) { icon = "https://${vhost}${k.icon}"; }
  ) (lib.filter (lib.hasPrefix prefix) (lib.attrNames config.services.caddy.virtualHosts));
  links = lib.sort (a: b: lib.toLower a.name < lib.toLower b.name) (caddyLinks ++ extraLinks);

  icon =
    l:
    ''<span class="icon">${lib.toUpper (lib.substring 0 1 l.name)}''
    + lib.optionalString (l ? icon) ''<img src="${l.icon}" alt="" onerror="this.remove()">''
    + "</span>";
  item =
    l:
    ''<li><a href="${l.url}">${icon l}<span class="name">${lib.escapeXML l.name}</span><span class="url">${lib.escapeXML l.url}</span></a></li>'';

  site = pkgs.writeTextDir "index.html" ''
    <!doctype html>
    <html lang="en">
    <head>
    <meta charset="utf-8">
    <meta name="viewport" content="width=device-width, initial-scale=1">
    <title>${hostname}</title>
    <style>
      :root { color-scheme: light dark; --bg: #fafafa; --fg: #1a1a1a; --muted: #6b6b6b; --card: #fff; --line: #e4e4e4; --accent: #2a6df4; }
      @media (prefers-color-scheme: dark) { :root { --bg: #121212; --fg: #ececec; --muted: #9a9a9a; --card: #1c1c1c; --line: #2c2c2c; --accent: #7aa7ff; } }
      body { margin: 0; background: var(--bg); color: var(--fg); font: 16px/1.4 system-ui, sans-serif; }
      main { max-width: 40rem; margin: 0 auto; padding: 3rem 1rem; }
      h1 { font-size: 1.5rem; margin: 0 0 1.5rem; }
      ul { list-style: none; margin: 0; padding: 0; display: grid; gap: .5rem; }
      a { display: flex; align-items: center; gap: .75rem; flex-wrap: wrap; padding: .9rem 1rem;
          background: var(--card); border: 1px solid var(--line); border-radius: 8px; color: inherit; text-decoration: none; }
      a:hover { border-color: var(--accent); }
      .icon { position: relative; flex: none; width: 1.5rem; height: 1.5rem; border-radius: 6px; background: var(--line);
              display: grid; place-items: center; font-size: .8rem; font-weight: 700; color: var(--muted); overflow: hidden; }
      .icon img { position: absolute; inset: 0; width: 100%; height: 100%; object-fit: contain; background: var(--card); }
      .name { font-weight: 600; flex: 1; }
      .url { color: var(--muted); font-family: ui-monospace, monospace; font-size: .85rem; overflow-wrap: anywhere; }
    </style>
    </head>
    <body>
    <main>
    <h1>${hostname}</h1>
    <ul>
    ${lib.concatMapStringsSep "\n" item links}
    </ul>
    </main>
    </body>
    </html>
  '';
in
lib.mkIf (lib.elem hostname installOn && config.services.tailscale.enable) {
  services.caddy = {
    enable = true;
    virtualHosts.${domain}.extraConfig = ''
      root * ${site}
      file_server
    '';
  };
}
