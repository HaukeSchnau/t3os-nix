{
  config,
  lib,
  pkgs,
  ...
}:

let
  cfg = config.t3os;
  watchdogTry = "/var/lib/t3os/watchdog-try";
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

    # Reboot when PID 1 hangs. PID 1 looks for the watchdog again and again, so its driver can load late.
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
    # On some PCs the watchdog is broken and restarts the PC at once. So only this service loads the driver,
    # and the file watchdog-try is on the disk for the first 5 minutes. If a start finds it, the last one
    # ended in that time, and the driver stays off for 30 days.
    boot.blacklistedKernelModules = [
      "iTCO_wdt"
      "sp5100_tco"
    ];
    systemd.services.t3os-watchdog = {
      description = "Load the hardware watchdog driver";
      wantedBy = [ "multi-user.target" ];
      unitConfig.ConditionPathExists = "!/dev/watchdog0";
      path = [
        pkgs.findutils
        pkgs.kmod
      ];
      serviceConfig = {
        StateDirectory = "t3os";
        ExecCondition = "${pkgs.runtimeShell} -c '[ -z \"$(find ${watchdogTry} -mtime -30 2>/dev/null)\" ]'";
      };
      preStart = "touch ${watchdogTry} && sync";
      script = ''
        modprobe sp5100_tco || modprobe iTCO_wdt || true
        sleep 10
        [ ! -e /dev/watchdog0 ] || sleep 290
      '';
      # Also runs at a normal shutdown.
      preStop = "rm -f ${watchdogTry}";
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
