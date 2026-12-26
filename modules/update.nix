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

    # Garbage collection and the limit of boot entries both spare the newest version of each profile.
    # Without this one, a machine that updates for a week without a restart has only versions that
    # never started.
    systemd.services.t3os-last-booted = {
      description = "Keep the version that booted as a fallback";
      wantedBy = [ "multi-user.target" ];
      requires = [ "boot-complete.target" ];
      after = [ "boot-complete.target" ];
      # A switch to a new version must not record the old one again.
      restartIfChanged = false;
      serviceConfig = {
        Type = "oneshot";
        RemainAfterExit = true;
      };
      # On a nearly full disk, Nix would start to collect garbage in the middle of the boot.
      environment.NIX_CONFIG = "min-free = 0";
      path = [ config.nix.package ];
      # GRUB ignores profiles with a hyphen in their name.
      script = ''
        mkdir -p /nix/var/nix/profiles/system-profiles
        nix-env -p /nix/var/nix/profiles/system-profiles/last_booted --set "$(readlink -f /run/booted-system)"
      '';
    };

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
