# Read-write NAS share where nexus-local-proxy stores and organizes mod archives. Only
# this subfolder is mounted, so nothing above it can be written. hard (not soft) so a
# NAS hiccup stalls writes instead of failing them part-way.
{ tailNet, ... }:
{
  fileSystems."/mnt/nmm-proxy" = {
    device = "cheesecake.${tailNet}:/mnt/user/Games/NMMProxy";
    fsType = "nfs";
    options = [
      "nfsvers=4"
      "rw"
      "hard"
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
