{ config, lib, ... }:

let
  inherit (lib) mkOption types;
  cfg = config.t3os;
in
{
  imports = [
    ./agents.nix
    ./browser.nix
    ./firewall.nix
    ./network.nix
    ./screens.nix
    ./system.nix
    ./tools.nix
    ./update.nix
    ./vm.nix
  ];

  options.t3os = {
    enable = lib.mkEnableOption "T3OS, a headless machine for coding agents";

    user = mkOption {
      type = types.str;
      default = "agent";
      description = ''
        The account that agents run as. It gets passwordless sudo, so every agent is root on this
        machine. Set its SSH keys in `users.users.<name>.openssh.authorizedKeys.keys`.
      '';
    };

    address = mkOption {
      type = types.str;
      default = config.networking.hostName;
      defaultText = lib.literalExpression "config.networking.hostName";
      example = "office.local";
      description = "Where `nix run .#update` reaches this machine over SSH.";
    };

    packages = mkOption {
      type = types.attrsOf types.package;
      description = ''
        What T3OS installs: `runtime`, `claude-code`, `codex`, `opencode`, `ccusage` and `t3code`.
        The flake sets these. Replace one to use another version.
      '';
    };
  };

  config = lib.mkIf cfg.enable {
    users.users.${cfg.user} = {
      isNormalUser = true;
      linger = true;
      extraGroups = [
        "wheel"
        "render"
        "video"
        "kvm"
        "systemd-journal"
      ];
    };

    assertions = [
      {
        assertion =
          let
            keys = config.users.users.${cfg.user}.openssh.authorizedKeys;
          in
          keys.keys != [ ] || keys.keyFiles != [ ];
        message = ''
          t3os: ${cfg.user} has no SSH key, and password login is off, so nobody could log in.
          Set users.users.${cfg.user}.openssh.authorizedKeys.keys.
        '';
      }
    ];
  };
}
