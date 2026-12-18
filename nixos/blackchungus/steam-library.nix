{ tailNet, ... }:
let
  mountPoint = "/mnt/saggins";
in
{
  # The NAS share holding a second Steam library, /mnt/saggins/SteamLibrary. Steam keeps
  # its library list in its own config, so add that folder once in each Steam (desktop,
  # and Big Picture in the Moonlight session) via Settings > Storage > Add Drive.
  # Steam needs it writable: the share's NFS export must be rw for this host (Unraid:
  # Shares > saggins > NFS Security).
  # Mounted at boot but nofail, so a NAS outage doesn't hold up boot.
  fileSystems.${mountPoint} = {
    device = "cheesecake.${tailNet}:/mnt/user/saggins";
    fsType = "nfs";
    options = [
      "nfsvers=4"
      "hard"
      "_netdev"
      "nofail"
      "x-systemd.after=tailscaled.service"
      "x-systemd.mount-timeout=30s"
    ];
  };

  # Same path in the stream session, so the library entry is valid in both Steams. Only
  # the library: the rest of the share is personal files.
  services.wolf.extraLibraries = [ "${mountPoint}/SteamLibrary" ];
}
