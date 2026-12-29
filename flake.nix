{
  description = "T3OS on NixOS: a headless machine for coding agents, as a NixOS module (unofficial port)";

  inputs = {
    nixpkgs.url = "github:NixOS/nixpkgs/nixos-unstable";
    t3os = {
      url = "github:pingdotgg/t3os/v0.0.8";
      flake = false;
    };
    # Not following our nixpkgs: only builds against its own nixpkgs are in its binary cache.
    llm-agents.url = "github:numtide/llm-agents.nix";
    disko = {
      url = "github:nix-community/disko";
      inputs.nixpkgs.follows = "nixpkgs";
    };
  };

  outputs =
    {
      self,
      nixpkgs,
      t3os,
      llm-agents,
      disko,
    }:
    let
      inherit (nixpkgs) lib;
      eachSystem = lib.genAttrs [
        "x86_64-linux"
        "aarch64-linux"
      ];
      pkgsFor = eachSystem (
        system:
        import nixpkgs {
          inherit system;
          config.allowUnfreePredicate = pkg: lib.getName pkg == "google-chrome";
        }
      );
      # What the modules install.
      machinePackages = eachSystem (system: {
        runtime = pkgsFor.${system}.callPackage ./nix/runtime.nix { src = t3os; };
        inherit (llm-agents.packages.${system})
          claude-code
          codex
          opencode
          ccusage
          t3code
          ;
      });
      tryImage =
        system:
        (lib.nixosSystem {
          modules = [
            self.nixosModules.default
            ./nix/trial.nix
            { nixpkgs.hostPlatform = system; }
          ];
        }).config.system.build.image;
    in
    {
      packages =
        lib.genAttrs
          [
            "x86_64-linux"
            "aarch64-linux"
            "aarch64-darwin"
          ]
          (
            system:
            machinePackages.${system} or { }
            // {
              try = nixpkgs.legacyPackages.${system}.callPackage ./nix/try.nix { };
            }
          );

      # What `try` downloads. The small one takes long, so GitHub makes it once for everybody.
      legacyPackages = eachSystem (system: {
        try-image = tryImage system { compression = 3; };
        try-image-small = tryImage system { compression = 19; };
      });

      nixosModules = {
        default =
          { pkgs, ... }:
          {
            imports = [ ./modules ];
            t3os.packages = lib.mapAttrs (_: lib.mkDefault) machinePackages.${pkgs.stdenv.hostPlatform.system};
          };
        disk = {
          imports = [
            disko.nixosModules.disko
            ./modules/disk.nix
          ];
        };
      };

      lib.fleet = import ./lib/fleet.nix {
        t3osModules = self.nixosModules;
        flash = builtins.readFile "${t3os}/stick/flash.sh";
      };

      templates.default = {
        path = ./template;
        description = "T3OS machines from one repo, ready for nixos-anywhere";
      };

      nixosConfigurations.example = lib.nixosSystem {
        modules = [
          self.nixosModules.default
          self.nixosModules.disk
          ./template/shared.nix
          ./template/machines/office
          {
            nixpkgs.hostPlatform = "x86_64-linux";
            t3os.disk.device = "/dev/disk/by-id/example";
            users.users.agent.openssh.authorizedKeys.keys = [
              "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA example"
            ];
          }
          ./tests/install.nix
        ];
      };

      checks = eachSystem (
        system:
        let
          pkgs = pkgsFor.${system};
          test = file: pkgs.testers.runNixOSTest (import file { inherit self; });
          fleet = self.lib.fleet {
            inputs = { inherit nixpkgs; };
            root = ./template;
          };
        in
        {
          apply = pkgs.runCommand "t3os-apply-test" { } ''
            bash ${./tests/apply.sh} ${./lib/apply.sh} ${./lib/fleet.sh}
            touch $out
          '';
          commands = pkgs.linkFarm "t3os-commands" fleet.packages.${system};
          stick-disk = pkgs.runCommand "t3os-stick-disk-test" { } ''
            bash ${./tests/stick-disk.sh} ${./lib/stick-install.sh}
            touch $out
          '';
          box = test ./tests/box.nix;
          firewall = test ./tests/firewall.nix;
        }
        // lib.optionalAttrs (system == "x86_64-linux") {
          install = self.nixosConfigurations.example.config.system.build.installTest;
          install-bios =
            (self.nixosConfigurations.example.extendModules {
              modules = [ { t3os.disk.firmware = "bios"; } ];
            }).config.system.build.installTest;
        }
      );

      formatter = eachSystem (system: pkgsFor.${system}.nixfmt-tree);
    };
}
