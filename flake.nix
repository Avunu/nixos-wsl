{
  description = "NixOS WSL Configuration";

  inputs = {
    nixpkgs.url = "github:NixOS/nixpkgs/nixos-unstable";
    attic = {
      url = "github:zhaofengli/attic";
      inputs.nixpkgs.follows = "nixpkgs";
      inputs.nixpkgs-stable.follows = "nixpkgs";
    };
    nixos-common = {
      url = "github:Avunu/nixos-common/release";
      inputs.nixpkgs.follows = "nixpkgs";
    };
    nixos-wsl = {
      url = "github:nix-community/NixOS-WSL/main";
      inputs.nixpkgs.follows = "nixpkgs";
    };
    vscode-server = {
      url = "github:nix-community/nixos-vscode-server";
      inputs.nixpkgs.follows = "nixpkgs";
    };
    # Pre-commit hooks, run by `nix flake check` and installed by the devShell.
    git-hooks = {
      url = "github:cachix/git-hooks.nix";
      inputs.nixpkgs.follows = "nixpkgs";
    };
  };

  outputs =
    inputs@{
      self,
      attic,
      nixpkgs,
      nixos-wsl,
      vscode-server,
      git-hooks,
      ...
    }:
    let
      lib = nixpkgs.lib;
      system = "x86_64-linux";
      pkgs = nixpkgs.legacyPackages.${system};
    in
    {
      nixosModules.wsl =
        {
          config,
          lib,
          pkgs,
          ...
        }:
        with lib;
        let
          cfg = config.wslHost;
        in
        {
          imports = [
            inputs.nixos-common.nixosModules.default
            inputs.nixos-wsl.nixosModules.default
            inputs.vscode-server.nixosModules.default
          ];

          options.wslHost = {
            upgradeFlake = mkOption {
              type = types.str;
              default = "github:Avunu/nixos-wsl#nixos";
              description = ''
                The flake `system-upgrade` (and its daily timer) rebuilds from.
                A `github:` reference switches to the repository's HEAD when it
                moves; a path such as /etc/nixos updates that flake's lock and
                switches when the lock moves.
              '';
            };
            defaultUser = mkOption {
              type = types.str;
              default = "nixos";
              description = "Default WSL user";
            };
            sshKeys = mkOption {
              type = types.listOf types.str;
              default = [ ];
              description = "SSH public keys for the default user";
            };
            stateVersion = mkOption {
              type = types.str;
              default = "24.11";
              description = "NixOS state version";
            };
            extraPackages = mkOption {
              type = types.listOf types.package;
              default = [ ];
              description = "Additional packages to install";
            };
            vscodeIntegration = mkOption {
              type = types.bool;
              default = true;
              description = "Enable VS Code Server integration";
            };
            dockerIntegration = mkOption {
              type = types.bool;
              default = false;
              description = "Enable Docker Desktop integration";
            };
            atticIntegration = mkOption {
              type = types.bool;
              default = false;
              description = "Enable Attic binary cache client";
            };
            ccache = mkOption {
              type = types.bool;
              default = true;
              description = "Enable ccache compiler cache";
            };
            emulatedSystems = mkOption {
              type = types.listOf types.str;
              default = [ "aarch64-linux" ];
              description = "Systems to emulate via binfmt (passed through to boot.binfmt.emulatedSystems)";
            };
          };

          config = {
            wsl = {
              enable = true;
              defaultUser = cfg.defaultUser;
              docker-desktop.enable = cfg.dockerIntegration;
              startMenuLaunchers = true;
              useWindowsDriver = true;
            };

            nixosCommon = {
              devTools = {
                enable = true;
                inherit (cfg) ccache;
              };
              nix = {
                enable = true;
                caches.numtide = true;
                # Nothing collects garbage on these machines unless their owner does.
                gc.enable = false;
                trustedUsers = [
                  cfg.defaultUser
                  "@wheel"
                ];
              };
              upgrade = {
                enable = true;
                flake = cfg.upgradeFlake;
                # What the README's rebuild passes.
                rebuildFlags = [ "--impure" ];
              };
            };

            environment.systemPackages = [
              pkgs.nixpkgs-fmt
            ]
            ++ lib.optional cfg.atticIntegration attic.packages.${pkgs.system}.attic
            ++ cfg.extraPackages;

            hardware.graphics = {
              enable = true;
              extraPackages = with pkgs; [ mesa ];
            };

            # Point `nix-shell -p` and `<nixpkgs>` at the same nixpkgs the system
            # was built from.
            nix.nixPath = [ "nixpkgs=${inputs.nixpkgs}" ];

            nix.settings = {
              # WSL can mount the version 1 cgroup hierarchies, where a build with its own
              # cgroup fails.
              use-cgroups = false;
              extra-sandbox-paths = lib.mkIf cfg.ccache [ "/var/cache/ccache" ];
              # Determinate Nix is not in cache.nixos.org: without its cache, a machine that moves to it
              # compiles it. Once there, its daemon adds the cache by itself.
              extra-substituters = [
                "https://install.determinate.systems"
              ]
              ++ lib.optional cfg.atticIntegration "https://attic.batonac.com/k3s?priority=43";
              extra-trusted-public-keys = [
                "cache.flakehub.com-3:hJuILl5sVK4iKm86JzgdXW12Y2Hwd5G07qKtHTOcDCM="
              ]
              ++ lib.optional cfg.atticIntegration "k3s:A8GYNJNy2p/ZMtxVlKuy1nZ8bnZ84PVfqPO6kg6A6qY=";
            };

            programs = {
              ccache = lib.mkIf cfg.ccache {
                cacheDir = "/var/cache/ccache";
                enable = true;
              };
              git.config.safe.directory = [ "/home/${cfg.defaultUser}/" ];
              nix-ld = {
                package = pkgs.nix-ld;
                libraries = with pkgs; [
                  alsa-lib
                  glib
                  json-glib
                  libxkbcommon
                  openssl
                  vulkan-loader
                  vulkan-validation-layers
                  wayland
                  zstd
                ];
              };
            };

            security.sudo = {
              enable = true;
              wheelNeedsPassword = false;
            };

            services = {
              openssh.enable = true;
              vscode-server.enable = lib.mkIf cfg.vscodeIntegration true;
              logrotate.checkConfig = false;
            };

            system.stateVersion = cfg.stateVersion;

            boot.binfmt.emulatedSystems = cfg.emulatedSystems;

            users.users.${cfg.defaultUser} = {
              extraGroups = lib.flatten [
                [ "wheel" ]
                (lib.optional cfg.dockerIntegration "docker")
              ];
              isNormalUser = true;
              openssh.authorizedKeys.keys = cfg.sshKeys;
              shell = pkgs.bash;
            };
          };
        };

      packages.${system}.system-upgrade =
        self.nixosConfigurations.nixos.config.nixosCommon.upgrade.package;

      formatter.${system} = pkgs.nixfmt;

      # The configuration every WSL install runs, straight from this
      # repository:
      #   sudo nixos-rebuild switch --flake github:Avunu/nixos-wsl#nixos --refresh --impure
      # Its inputs are pinned by this repository's flake.lock, which Dependabot
      # moves; the daily system-upgrade timer picks up each merge to `main`.
      nixosConfigurations.nixos = nixpkgs.lib.nixosSystem {
        inherit system;
        modules = [
          self.nixosModules.wsl
          {
            system.configurationRevision = self.rev or self.dirtyRev or null;

            wslHost = {
              defaultUser = "nixos";
              stateVersion = "25.11";
              sshKeys = [
                "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIOv4SpIhHJqtRaYBRQOin4PTDUxRwo7ozoQHTUFjMGLW avunu@AvunuCentral"
              ];
              vscodeIntegration = true;
              dockerIntegration = false;
              atticIntegration = false;
              ccache = false;
              extraPackages = [ ];
            };
          }
        ];
      };

      checks.${system} = {
        eval = pkgs.runCommand "wsl-eval-check" { } ''
          echo "${builtins.unsafeDiscardStringContext self.nixosConfigurations.nixos.config.system.build.toplevel.drvPath}" > "$out"
        '';

        pre-commit = git-hooks.lib.${system}.run {
          src = ./.;
          hooks.nixfmt = {
            enable = true;
            package = pkgs.nixfmt;
          };
        };
      };

      devShells.${system}.default = pkgs.mkShell {
        packages = [
          pkgs.nixfmt
          pkgs.prek
        ];
        inherit (self.checks.${system}.pre-commit) shellHook;
      };
    };
}
