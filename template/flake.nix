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

  # Every folder in machines/ is a machine.
  outputs =
    inputs:
    inputs.t3os-nix.lib.fleet {
      inherit inputs;
      root = ./.;
    };
}
