# Read-only view of the Skyrim mod downloads on the NAS, for looking up archives and
# their .meta sidecars. Automounted on first access so a NAS outage doesn't hold up boot.
{ tailNet, ... }:
{
  fileSystems."/mnt/skyrim-downloads" = {
    device = "cheesecake.${tailNet}:/mnt/user/saggins/skyrim/downloads";
    fsType = "nfs";
    options = [
      "nfsvers=4"
      "ro"
      "soft"
      "_netdev"
      "nofail"
      "noauto"
      "x-systemd.automount"
      "x-systemd.idle-timeout=600"
      "x-systemd.after=tailscaled.service"
      "x-systemd.mount-timeout=30s"
    ];
  };
}
