{ lib, ... }:
{
  imports = [
    ./ollama
    ./calendar
    ./nix-serve
    ./github-runner
    ./ssh
    ./tailscale
    ./unifi
    ./actual-server
    ./garage
    ./suwayomi
    ./sjsufood
    ./pebble-ring
    ./gate
    ./authentik
    ./gitea
    ./nextcloud
    ./hermes-agent
    ./miyo
    ./vrising
    ./klipper
    ./goodnotes-sync
    ./homepage
    ./wolf
  ];
}
