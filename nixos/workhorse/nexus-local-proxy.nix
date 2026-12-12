# Nexus download proxy for MO2 on the Windows PC: answers MO2's download-link requests
# with LAN links for archives already on the NAS. Writes only to its store, /mnt/nmm-proxy
# (the module grants that via ReadWritePaths); other roots are only read.
{ inputs, ... }:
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
    # TCP 3128 (proxy) and 8765 (files, library UI), LAN NIC only
    openFirewallOn = [ "enp0s31f6" ];
  };
}
