{
  description = "lilya NixOS configuration";

  inputs = {
    nixpkgs.url = "github:NixOS/nixpkgs/nixos-unstable";
    # Not used by this flake directly: pkgs/codex-desktop.nix calls the
    # non-flake codex-desktop-linux outputs with it.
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

    # Unofficial repackage. Unlike aaddrick's, the Nix path consumes a prebuilt
    # tarball from the maintainer's releases rather than patching Anthropic's
    # .deb locally — release assets are immutable, so a pinned tag stays
    # byte-identical. Chosen for its Linux Computer Use bridges (wlroots-bridge
    # covers niri).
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

    # Keep niri and noctalia on their own nixpkgs locks so their packages match
    # niri-epireyn.cachix.org and noctalia.cachix.org instead of compiling Rust
    # and C++23 locally whenever our nixpkgs moves ahead.
    niri.url = "github:epireyn/niri-flake";

    noctalia.url = "github:noctalia-dev/noctalia";

    millennium-src = {
      url = "github:SteamClientHomebrew/Millennium";
      flake = false;
    };
    millennium = {
      url = "git+https://github.com/SteamClientHomebrew/Millennium.git?dir=packages/nix";
      inputs.nixpkgs.follows = "nixpkgs";
      # Upstream edits packages/nix/millennium.nix on main between releases
      # while leaving packages/nix/flake.nix's millennium-src pinned to the
      # last tag, so build flags drift ahead of the source tree.
      inputs.millennium-src.follows = "millennium-src";
    };

    # Phone link (notifications, clipboard, files, mirroring). Keep its own
    # nixpkgs lock so routine system nixpkgs updates don't trigger a full
    # Rust + Qt6 recompile when nectarlink itself did not change.
    nectarlink = {
      url = "github:thtbee/nectarlink";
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

    # Gemini team's agent skills (gemini-frontend-design), shared by Claude
    # Code and Antigravity.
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
      # Standalone pkgs for `packages` / `formatter` so `nix eval .#<pkg>` and
      # `nix-update --flake` don't evaluate the full NixOS + Home Manager graph.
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

      # Local packages, exposed so `nix-update --flake <name>` can bump the
      # hand-pinned binaries (see README).
      packages.x86_64-linux = nixpkgs.lib.filterAttrs (_: nixpkgs.lib.isDerivation) (
        import ./pkgs {
          pkgs = localPkgs;
          inherit inputs;
          lib = nixpkgs.lib;
        }
      );

      # Lightweight target list for scripts/prefetch-heavy.py so routine
      # rebuilds inspect missing multi-hundred-MiB fetchurl installers in ~1s
      # without double-evaluating the full NixOS + Home Manager module graph.
      legacyPackages.x86_64-linux.prefetchTargets = [
        packages.x86_64-linux.antigravity
        packages.x86_64-linux.codex-desktop
        packages.x86_64-linux.wiiu-downloader
        inputs.claude-desktop.packages.x86_64-linux.claude-desktop
      ];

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
