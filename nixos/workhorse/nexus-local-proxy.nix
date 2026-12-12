# Nexus download proxy for MO2 on the Windows PC: answers MO2's download-link requests
# with LAN links for archives already on the NAS. Writes only to /mnt/nmm-proxy.
{ inputs, ... }:
{
  imports = [ inputs.nexus-local-proxy.nixosModules.default ];

  services.nexus-local-proxy = {
    enable = true;
    roots = [
      "/mnt/nmm-proxy"
      "/mnt/skyrim-downloads"
    ];
    publicUrl = "http://10.0.0.179:8765";
    # TCP 3128 (proxy) and 8765 (files, library UI), LAN NIC only
    openFirewallOn = [ "enp0s31f6" ];
  };

  # ProtectSystem=strict makes everything read-only; the proxy writes only to its own share
  systemd.services.nexus-local-proxy.serviceConfig.ReadWritePaths = [ "/mnt/nmm-proxy" ];
}
