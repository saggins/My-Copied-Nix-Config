# Garage S3, data on the NAS's external HDD over NFS (metadata stays local in
# /var/lib/garage). The export must squash workhorse to garage's pinned ids, e.g. the
# Unraid rule `<workhorse tailnet IP>(rw,sec=sys,all_squash,anonuid=975,anongid=975)`,
# and the garage/ directory on it must exist and be owned by 975:975.
{
  hostname,
  lib,
  config,
  pkgs,
  tailNet,
  ...
}:
let
  installOn = [ "workhorse" ];
  dataDir = "/mnt/cheesecakeExternalHdd";
  nfsDevice = "cheesecake.${tailNet}:/mnt/disks/8DGJDWEH/garage";
  # Pinned (instead of DynamicUser) so files on the NAS keep matching; must match the
  # export's anonuid/anongid
  id = 975;
in
lib.mkIf (lib.elem "${hostname}" installOn) {
  # nofail so a NAS outage doesn't hold up boot; garage needs the mount instead, so it
  # never writes into the empty mountpoint
  fileSystems.${dataDir} = lib.mkIf config.services.garage.enable {
    device = nfsDevice;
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

  users.users.garage = {
    isSystemUser = true;
    uid = id;
    group = "garage";
  };
  users.groups.garage.gid = id;
  systemd.services.garage = {
    unitConfig.RequiresMountsFor = dataDir;
    serviceConfig = {
      DynamicUser = lib.mkForce false;
      User = "garage";
      Group = "garage";
    };
  };

  services.garage = {
    enable = true;
    package = pkgs.garage_2;
    settings = {
      data_dir = [
        {
          path = dataDir;
          capacity = "10T";
        }
      ];
      db_engine = "sqlite";
      replication_factor = 1;
      rpc_bind_addr = "[::]:3901";
      rpc_public_addr = "100.99.219.83:3901";

      s3_api = {
        s3_region = "garage";
        api_bind_addr = "[::]:3900";
        root_domain = ".s3.garage.internal.sagg.in";
      };

      s3_web = {
        bind_addr = "[::]:3902";
        root_domain = ".web.garage.internal.sagg.in";
        index = "index.html";
      };

      k2v_api = {
        api_bind_addr = "[::]:3904";
      };

      admin = {
        api_bind_addr = "[::]:3903";
      };

    };
    environmentFile = config.sops.secrets.garage-env.path;
  };
  networking.firewall = lib.mkIf config.services.garage.enable { allowedTCPPorts = [ 3900 ]; };
  sops.secrets.garage-env = lib.mkIf config.services.garage.enable {
    mode = "0644";
    sopsFile = ../../../../secrets/garage.yaml;
  };
}
