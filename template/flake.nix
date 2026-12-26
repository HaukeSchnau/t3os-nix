{
  # Your own inputs, so that `nix flake update` gets security fixes and new agents on the day they
  # come out, and not when t3os-nix updates.
  inputs = {
    nixpkgs.url = "github:NixOS/nixpkgs/nixos-unstable";
    llm-agents.url = "github:numtide/llm-agents.nix";
    t3os-nix = {
      url = "github:HaukeSchnau/t3os-nix";
      inputs.nixpkgs.follows = "nixpkgs";
      inputs.llm-agents.follows = "llm-agents";
    };
  };

  outputs =
    { nixpkgs, t3os-nix, ... }:
    let
      machine = nixpkgs.lib.nixosSystem {
        modules = [
          t3os-nix.nixosModules.default
          t3os-nix.nixosModules.disk
          ./configuration.nix
          ./hardware-configuration.nix
        ];
      };
    in
    {
      # The install uses the name t3os. nixos-rebuild looks for the host name.
      nixosConfigurations = {
        t3os = machine;
      }
      // {
        ${machine.config.networking.hostName} = machine;
      };
    };
}
