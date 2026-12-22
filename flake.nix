{
  description = "Wimpy's NixOS, nix-darwin and Home Manager Configuration";
  inputs = {
    determinate.url = "https://flakehub.com/f/DeterminateSystems/determinate/*";
    fh.url = "https://flakehub.com/f/DeterminateSystems/fh/*";
    fh.inputs.nixpkgs.follows = "nixpkgs";
    home-manager.url = "github:nix-community/home-manager/release-26.05";
    home-manager.inputs.nixpkgs.follows = "nixpkgs";
    nixpkgs.url = "github:nixos/nixpkgs/nixos-26.05";
    nixpkgs-unstable.url = "github:nixos/nixpkgs/nixos-unstable";
    nix-darwin.url = "github:LnL7/nix-darwin/nix-darwin-26.05";
    nix-darwin.inputs.nixpkgs.follows = "nixpkgs";
    # Hyprland >= 0.55 uses the Lua config format (hyprland.lua).
    # Intentionally NOT following nixpkgs so the hyprland.cachix.org binaries match.
    hyprland.url = "github:hyprwm/Hyprland/v0.56.1"; # v0.56.2 flake fails to build (glaze);

    # Intentionally NOT following nixpkgs: upstream warns its python deps break on other
    # pins, and its own pin keeps nix-community.cachix.org hits.
    authentik-nix.url = "github:nix-community/authentik-nix";
    bzmenu.url = "https://github.com/e-tho/bzmenu/archive/refs/tags/v0.2.1.tar.gz";
    bzmenu.inputs.nixpkgs.follows = "nixpkgs";
    iwmenu.url = "https://github.com/e-tho/iwmenu/archive/refs/tags/v0.2.0.tar.gz";
    iwmenu.inputs.nixpkgs.follows = "nixpkgs";
    catppuccin.url = "github:catppuccin/nix";
    catppuccin.inputs.nixpkgs.follows = "nixpkgs";
    disko.url = "https://flakehub.com/f/nix-community/disko/1.12.0.tar.gz";
    disko.inputs.nixpkgs.follows = "nixpkgs";
    nixos-hardware.url = "github:NixOS/nixos-hardware/master";
    # Monado from upstream git; 25.1.0 segfaults in steamvr_lh with current SteamVR
    # (applied as an overlay on our nixpkgs, not its prebuilt packages: glibc must match)
    nixpkgs-xr.url = "github:nix-community/nixpkgs-xr";
    nixos-needsreboot.url = "https://flakehub.com/f/wimpysworld/nixos-needsreboot/0.2.8.tar.gz";
    nixos-needsreboot.inputs.nixpkgs.follows = "nixpkgs";
    nix-homebrew.url = "github:zhaofengli/nix-homebrew";
    nix-index-database.url = "github:Mic92/nix-index-database";
    nix-index-database.inputs.nixpkgs.follows = "nixpkgs";
    nix-vscode-extensions.url = "github:nix-community/nix-vscode-extensions";
    nix-vscode-extensions.inputs.nixpkgs.follows = "nixpkgs";
    nix-flatpak.url = "https://flakehub.com/f/gmodena/nix-flatpak/0.6.0.tar.gz";
    quickemu.url = "https://flakehub.com/f/quickemu-project/quickemu/*";
    quickemu.inputs.nixpkgs.follows = "nixpkgs";
    quickgui.url = "https://flakehub.com/f/quickemu-project/quickgui/*";
    quickgui.inputs.nixpkgs.follows = "nixpkgs";
    sops-nix.url = "github:Mic92/sops-nix";
    sops-nix.inputs.nixpkgs.follows = "nixpkgs";
    # Hermes Agent (Nous Research). Intentionally NOT following nixpkgs: it builds its python
    # env with uv2nix against its own nixos-unstable pin.
    hermes-agent.url = "github:NousResearch/hermes-agent";
    # Index 01 ring webhook receiver. Source only: the package (pkgs/pebble-ring) and module
    # (modules/nixos/pebble-ring) are vendored here so they build against this flake's
    # nixpkgs and get vuln scanned; the lock updater bumps the source.
    pebble-ring-src.url = "github:saggins/Pebble-rs-stuff";
    pebble-ring-src.flake = false;
    # Claude Desktop (official Linux beta .deb, repackaged for Nix; not in nixpkgs yet).
    claude-desktop.url = "github:poeck/claude-desktop-nix-flake";
    claude-desktop.inputs.nixpkgs.follows = "nixpkgs";
    pwndbg.url = "github:pwndbg/pwndbg";
    # Nexus download proxy for MO2 (workhorse). On the tailnet-only Gitea, so the lock
    # updater (on GitHub's runners) leaves it out; bump it with
    # `nix flake update nexus-local-proxy`.
    nexus-local-proxy.url = "git+ssh://gitea@workhorse.comet-court.ts.net/sangmin/nexus-local-proxy.git";
  };
  outputs =
    {
      self,
      nix-darwin,
      nixpkgs,
      ...
    }@inputs:
    let
      inherit (self) outputs;
      # https://nixos.wiki/wiki/FAQ/When_do_I_update_stateVersion
      stateVersion = "26.05";
      helper = import ./lib { inherit inputs outputs stateVersion; };
    in
    {
      # home-manager build --flake $HOME/Zero/nix-config -L
      # home-manager switch -b backup --flake $HOME/Zero/nix-config
      # nix run nixpkgs#home-manager -- switch -b backup --flake "${HOME}/Zero/nix-config"
      homeConfigurations = {
        # .iso images
        "nixos@iso-console" = helper.mkHome {
          hostname = "iso-console";
          username = "nixos";
        };
        "nixos@iso-lomiri" = helper.mkHome {
          hostname = "iso-lomiri";
          username = "nixos";
          desktop = "lomiri";
        };
        "nixos@iso-pantheon" = helper.mkHome {
          hostname = "iso-pantheon";
          username = "nixos";
          desktop = "pantheon";
        };
        #saggins
        "sangmin@blackchungus" = helper.mkHome {
          hostname = "blackchungus";
          username = "sangmin";
          desktop = "hyprland";
        };

        #saggins
        "sangmin@workhorse" = helper.mkHome {
          hostname = "workhorse";
          username = "sangmin";
        };
        "sangmin@bastion" = helper.mkHome {
          hostname = "bastion";
          username = "sangmin";
        };
        "sangmin@dorado" = helper.mkHome {
          hostname = "dorado";
          username = "sangmin";
          platform = "aarch64-darwin";
          desktop = "aqua";
        };
        # Steam Deck
        "deck@steamdeck" = helper.mkHome {
          hostname = "steamdeck";
          username = "deck";
        };
      };
      nixosConfigurations = {
        # .iso images
        #  - nix build .#nixosConfigurations.{iso-console|iso-pantheon}.config.system.build.isoImage
        iso-console = helper.mkNixos {
          hostname = "iso-console";
          username = "nixos";
        };
        iso-lomiri = helper.mkNixos {
          hostname = "iso-lomiri";
          username = "nixos";
          desktop = "lomiri";
        };
        iso-pantheon = helper.mkNixos {
          hostname = "iso-pantheon";
          username = "nixos";
          desktop = "pantheon";
        };
        # Workstations
        #  - sudo nixos-rebuild boot --flake $HOME/Zero/nix-config
        #  - sudo nixos-rebuild switch --flake $HOME/Zero/nix-config
        #  - nix build .#nixosConfigurations.{hostname}.config.system.build.toplevel
        #  - nix run github:nix-community/nixos-anywhere -- --flake '.#{hostname}' root@{ip-address}
        blackchungus = helper.mkNixos {
          hostname = "blackchungus";
          desktop = "hyprland";
          username = "sangmin";
        };
        workhorse = helper.mkNixos {
          hostname = "workhorse";
          username = "sangmin";
        };
        # 1 vCPU / 1GB RAM KVM VPS; build locally, deploy with nixos-anywhere / --target-host
        bastion = helper.mkNixos {
          hostname = "bastion";
          username = "sangmin";
        };
        # Raspberry Pi 3B running Klipper for the Ender 3 Pro, LAN only. Built on blackchungus
        # (aarch64 via binfmt) and pushed with `ujust switch-printpi`; first install from
        # .#nixosConfigurations.printpi.config.system.build.sdImage
        printpi = helper.mkNixos {
          hostname = "printpi";
          username = "sangmin";
          platform = "aarch64-linux";
        };
        # VMs
      };
      #nix run nix-darwin -- switch --flake ~/Zero/nix-config
      #nix build .#darwinConfigurations.{hostname}.config.system.build.toplevel
      darwinConfigurations = {
        dorado = helper.mkDarwin {
          hostname = "dorado";
          platform = "aarch64-darwin";
          username = "sangmin";
        };
      };
      # Custom packages and modifications, exported as overlays
      overlays = import ./overlays { inherit inputs; };
      # Custom NixOS modules
      nixosModules = import ./modules/nixos;
      # Custom packages; acessible via 'nix build', 'nix shell', etc
      packages = helper.forAllSystems (
        system:
        let
          # Import nixpkgs for the target system, applying overlays directly
          pkgsWithOverlays = import nixpkgs {
            inherit system;
            config = {
              allowUnfree = true;
            }; # Ensure consistent config
            # Pass the list of overlay functions directly
            overlays = builtins.attrValues self.overlays;
          };
          # Import the function from pkgs/default.nix
          pkgsFunction = import ./pkgs;
          # Call the function with the fully overlaid package set
          customPkgs = pkgsFunction pkgsWithOverlays inputs;
        in
        # Return the set of custom packages
        customPkgs
      );
      # Formatter for .nix files, available via 'nix fmt'
      formatter = helper.forAllSystems (system: nixpkgs.legacyPackages.${system}.nixfmt);
      # Expose input packages directly
      inherit (inputs) bzmenu iwmenu;
    };
}
