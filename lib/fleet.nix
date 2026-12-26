t3osModules:
{
  inputs,
  root,
}:

let
  inherit (inputs.nixpkgs) lib;
  machines = lib.attrNames (
    lib.filterAttrs (_: type: type == "directory") (builtins.readDir (root + "/machines"))
  );
  command =
    pkgs: name: runtimeInputs:
    pkgs.writeShellApplication {
      inherit name runtimeInputs;
      runtimeEnv = {
        FLEET = ./fleet.sh;
        APPLY = ./apply.sh;
      };
      text = builtins.readFile ./${name}.sh;
    };
in
{
  # For the computer of the owner, which can be a Mac.
  packages =
    lib.genAttrs
      [
        "x86_64-linux"
        "aarch64-linux"
        "aarch64-darwin"
      ]
      (
        system:
        let
          pkgs = inputs.nixpkgs.legacyPackages.${system};
        in
        {
          install = command pkgs "install" [
            pkgs.gnutar
            pkgs.openssh
            pkgs.nixos-anywhere
          ];
          update = command pkgs "update" [
            pkgs.gnutar
            pkgs.openssh
          ];
        }
      );

  nixosConfigurations = lib.genAttrs machines (
    name:
    lib.nixosSystem {
      specialArgs = { inherit inputs; };
      modules = [
        t3osModules.default
        t3osModules.disk
        (root + "/shared.nix")
        (root + "/machines/${name}")
        # nixos-rebuild looks for a configuration with the machine's host name.
        { networking.hostName = name; }
      ];
    }
  );
}
