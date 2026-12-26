{
  config,
  lib,
  ...
}:

let
  cfg = config.t3os;
  flake = lib.escapeShellArg config.system.autoUpgrade.flake;
in
{
  options.t3os.autoUpdate.enable = lib.mkEnableOption ''
    daily updates of all flake inputs. The configuration must be a folder on this machine, by default
    `/etc/nixos`: see `system.autoUpgrade.flake`. A running T3 Code keeps its version until it restarts
  '';

  config = lib.mkIf cfg.enable {
    # A generation that fails to boot three times is skipped for the one before it.
    boot.loader.systemd-boot.bootCounting.enable = lib.mkDefault true;

    system.autoUpgrade = lib.mkIf cfg.autoUpdate.enable {
      enable = true;
      upgrade = false;
      flake = lib.mkDefault "/etc/nixos";
      dates = lib.mkDefault "04:30";
      randomizedDelaySec = lib.mkDefault "30min";
    };
    systemd.services.nixos-upgrade = lib.mkIf cfg.autoUpdate.enable {
      preStart = ''
        cd ${flake}
        cp flake.lock /run/t3os-flake.lock.before-update
        nix flake update
      '';
      postStop = ''
        if [[ $SERVICE_RESULT != success && -e /run/t3os-flake.lock.before-update ]]; then
          cp /run/t3os-flake.lock.before-update ${flake}/flake.lock
        fi
        rm -f /run/t3os-flake.lock.before-update
      '';
    };
  };
}
