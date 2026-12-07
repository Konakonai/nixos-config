{
  description = "lilya NixOS configuration";

  inputs = {
    nixpkgs.url = "github:NixOS/nixpkgs/nixos-unstable";
    flake-utils.url = "github:numtide/flake-utils";

    pi = {
      url = "github:earendil-works/pi/stable";
      inputs.nixpkgs.follows = "nixpkgs";
      inputs.nixpkgs-darwin-x64.follows = "nixpkgs";
    };
    nix-flatpak.url = "git+https://github.com/gmodena/nix-flatpak.git?ref=refs/tags/v0.7.0";

    agenix = {
      url = "github:ryantm/agenix";
      inputs.nixpkgs.follows = "nixpkgs";
    };

    codex-desktop-linux = {
      url = "github:ilysenko/codex-desktop-linux";
      flake = false;
    };

    claude-desktop = {
      url = "github:patrickjaja/claude-desktop-extra";
      inputs.nixpkgs.follows = "nixpkgs";
    };

    home-manager = {
      url = "github:nix-community/home-manager/master";
      inputs.nixpkgs.follows = "nixpkgs";
    };

    zen-browser = {
      url = "github:0xc000022070/zen-browser-flake/beta";
      inputs.nixpkgs.follows = "nixpkgs";
      inputs.home-manager.follows = "home-manager";
    };

    niri.url = "github:epireyn/niri-flake";

    noctalia = {
      url = "github:noctalia-dev/noctalia";
      inputs.nixpkgs.follows = "nixpkgs";
    };

    millennium-src = {
      url = "github:SteamClientHomebrew/Millennium";
      flake = false;
    };
    millennium = {
      url = "git+https://github.com/SteamClientHomebrew/Millennium.git?dir=packages/nix";
      inputs.nixpkgs.follows = "nixpkgs";
      inputs.millennium-src.follows = "millennium-src";
    };

    nectarlink = {
      url = "github:thtbee/nectarlink";
      inputs.nixpkgs.follows = "nixpkgs";
      inputs.flake-utils.follows = "flake-utils";
    };

    spicetify-nix = {
      url = "github:Gerg-L/spicetify-nix";
      inputs.nixpkgs.follows = "nixpkgs";
    };

    plasma-manager = {
      url = "github:nix-community/plasma-manager";
      inputs.nixpkgs.follows = "nixpkgs";
      inputs.home-manager.follows = "home-manager";
    };

    lilya-tools = {
      url = "github:Konakonai/lilya-tools";
      inputs.nixpkgs.follows = "nixpkgs";
    };

    lanner = {
      url = "github:Konakonai/lanner";
      inputs.nixpkgs.follows = "nixpkgs";
    };

    demolab = {
      url = "github:google-gemini/demolab";
      flake = false;
    };
  };

  outputs =
    inputs@{
      nixpkgs,
      home-manager,
      niri,
      millennium,
      agenix,
      ...
    }:
    let
      hostProfile = import ./hosts/lilya-thinkbook;
      lilyaTheme = import ./modules/shared/theme-settings.nix;
      localPkgs = import nixpkgs {
        system = "x86_64-linux";
        config.allowUnfree = true;
      };
    in
    rec {
      checks.x86_64-linux = import ./checks {
        inherit (nixosConfigurations.nixos) pkgs config;
        inherit hostProfile;
      };

      packages.x86_64-linux = nixpkgs.lib.filterAttrs (_: nixpkgs.lib.isDerivation) (
        import ./pkgs {
          pkgs = localPkgs;
          inherit inputs;
          lib = nixpkgs.lib;
        }
      );

      legacyPackages.x86_64-linux = {
        prefetchTargets = [
          packages.x86_64-linux.antigravity
          packages.x86_64-linux.codex-desktop
          packages.x86_64-linux.wiiu-downloader
          inputs.claude-desktop.packages.x86_64-linux.claude-desktop
        ];

        ciPrebuild =
          let
            sysCfg = nixosConfigurations.nixos.config;
            hmPkgs = sysCfg.home-manager.users.${hostProfile.user.userName}.home.packages;
            byPrefix = prefix: nixpkgs.lib.filter (p: nixpkgs.lib.hasPrefix prefix (p.name or "")) hmPkgs;
            targets = nixpkgs.lib.flatten [
              (byPrefix "antigravity-")
              (byPrefix "claude-desktop-")
              (byPrefix "codex-desktop-")
              (byPrefix "computer-use-linux-")
              (byPrefix "gemini-api-")
              (byPrefix "google-colab-cli-")
              (byPrefix "lanner-")
              (byPrefix "nectarlink-")
              (byPrefix "opencli-")
              (byPrefix "pi-")
              (byPrefix "wiiu-downloader-")
              (byPrefix "wlroots-bridge-")
              sysCfg.home-manager.users.${hostProfile.user.userName}.programs.noctalia.package
              sysCfg.i18n.inputMethod.package
            ];
          in
          nixosConfigurations.nixos.pkgs.writeText "ci-prebuild-manifest" (
            nixpkgs.lib.concatMapStringsSep "\n" toString targets
          );
      };

      formatter.x86_64-linux = localPkgs.nixfmt-tree;

      nixosConfigurations.nixos = nixpkgs.lib.nixosSystem {
        system = "x86_64-linux";

        specialArgs = {
          inherit inputs hostProfile lilyaTheme;
        };

        modules = [
          ./configuration.nix

          niri.nixosModules.niri
          agenix.nixosModules.default

          {
            nixpkgs.overlays = [
              millennium.overlays.default
              (final: prev: {
                colloid-icon-theme = final.callPackage ./pkgs/colloid-icon-theme.nix {
                  colloid-icon-theme = prev.colloid-icon-theme;
                };
                lilya = import ./pkgs {
                  pkgs = final;
                  inherit inputs;
                  lib = final.lib;
                };
              })
            ];
          }

          home-manager.nixosModules.home-manager
          {
            home-manager.useGlobalPkgs = true;
            home-manager.useUserPackages = true;
            home-manager.backupFileExtension = "backup";
            home-manager.overwriteBackup = true;

            home-manager.extraSpecialArgs = {
              inherit inputs hostProfile lilyaTheme;
            };

            home-manager.users.${hostProfile.user.userName} = import ./home.nix;
          }
        ];
      };
    };
}
