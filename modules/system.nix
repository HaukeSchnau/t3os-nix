{
  config,
  lib,
  pkgs,
  ...
}:

let
  cfg = config.t3os;
in
{
  config = lib.mkIf cfg.enable {
    security.sudo.extraRules = [
      {
        users = [ cfg.user ];
        commands = [
          {
            command = "ALL";
            options = [ "NOPASSWD" ];
          }
        ];
      }
    ];

    boot.kernelPackages = lib.mkDefault pkgs.linuxPackages_latest;

    # Nobody sees an emergency shell. Restart instead, also when the initrd fails, so that
    # systemd-boot gets to count the failed start (modules/update.nix).
    boot.kernelParams = [
      "panic=10"
      "boot.panic_on_fail"
    ];
    systemd.enableEmergencyMode = false;

    boot.kernel.sysctl."kernel.panic_on_oops" = 1;

    # Reboot when PID 1 hangs. NixOS uses Ubuntu's module deny list, which has the watchdog drivers,
    # so they need an explicit modprobe.
    systemd.settings.Manager = {
      RuntimeWatchdogSec = "30s";
      RebootWatchdogSec = "2min";
      DefaultLimitNOFILE = "65536:1048576";
    };
    systemd.user.settings.Manager.DefaultLimitNOFILE = "65536:1048576";
    security.pam.loginLimits = [
      {
        domain = "*";
        type = "soft";
        item = "nofile";
        value = "65536";
      }
      {
        domain = "*";
        type = "hard";
        item = "nofile";
        value = "1048576";
      }
    ];
    systemd.services.t3os-watchdog = {
      description = "Load the hardware watchdog driver";
      wantedBy = [ "sysinit.target" ];
      before = [ "sysinit.target" ];
      unitConfig = {
        DefaultDependencies = false;
        ConditionPathExists = "!/dev/watchdog0";
      };
      serviceConfig.Type = "oneshot";
      path = [ pkgs.kmod ];
      script = "modprobe sp5100_tco || modprobe iTCO_wdt || true";
    };

    systemd.targets =
      lib.genAttrs
        [
          "sleep"
          "suspend"
          "hibernate"
          "hybrid-sleep"
          "suspend-then-hibernate"
        ]
        (_: {
          enable = false;
        });
    services.logind.settings.Login = {
      HandleLidSwitch = "ignore";
      HandleLidSwitchExternalPower = "ignore";
      HandleLidSwitchDocked = "ignore";
      HandleSuspendKey = "ignore";
      HandleHibernateKey = "ignore";
      HandlePowerKey = "ignore";
      IdleAction = "ignore";
    };

    powerManagement.cpuFreqGovernor = lib.mkDefault "performance";
    systemd.tmpfiles.rules = [
      "w- /sys/class/power_supply/BAT*/charge_control_end_threshold - - - - 80"
    ];

    hardware.graphics.enable = lib.mkDefault true;
    hardware.enableRedistributableFirmware = lib.mkDefault true;
  };
}
