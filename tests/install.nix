{
  config,
  extendModules,
  lib,
  pkgs,
  ...
}:

let
  failsInInitrd =
    (extendModules {
      modules = [
        {
          boot.initrd.systemd.services.broken = {
            wantedBy = [ "initrd.target" ];
            unitConfig = {
              DefaultDependencies = false;
              OnFailure = "emergency.target";
            };
            serviceConfig.Type = "oneshot";
            script = "exit 1";
          };
        }
      ];
    }).config.system.build.toplevel;
in
{
  t3os.disk = {
    swapSize = lib.mkForce "256M";
    t3Size = lib.mkForce "512M";
  };
  disko.tests.extraChecks = ''
    machine.wait_for_unit("multi-user.target")
    machine.wait_for_unit("sshd.service")
    machine.wait_for_unit("t3code.service", "agent")
    machine.wait_for_open_port(3773)

    for path in ["/", "/home/agent/.t3"]:
        assert machine.succeed(f"findmnt -no FSTYPE {path}").strip() == "xfs", path
    assert machine.succeed("stat -c %U:%a /home/agent/.t3").strip() == "agent:700"
    machine.succeed("swapon --show | grep -q partition")

    machine.succeed("su agent -c 'cd; dd if=/dev/urandom of=file bs=1M count=4; cp --reflink=always file /tmp/copy'")
    machine.succeed("su agent -c 'sudo -n true'")
    machine.succeed("su agent -c 'test -s ~/.config/t3os/vncpasswd'")
  ''
  + lib.optionalString (config.t3os.disk.firmware == "uefi") ''
    machine.wait_for_unit("systemd-bless-boot.service")
    good = machine.succeed("readlink -f /run/booted-system")
    # The store of the test machine is a shared folder, which Nix can't give to its build users.
    nix = "NIX_CONFIG='build-users-group =' "
    machine.succeed(nix + "nix-store --load-db <${
      pkgs.closureInfo { rootPaths = [ failsInInitrd ]; }
    }/registration")
    machine.succeed(nix + "nix-env -p /nix/var/nix/profiles/system --set ${failsInInitrd}")
    machine.succeed(nix + "${failsInInitrd}/bin/switch-to-configuration boot")
    print(machine.succeed("ls /boot/loader/entries"))
    machine.shutdown()

    # The test turns each restart into a power-off, which makes the failed starts countable.
    for _ in range(3):
        machine.start()
        machine.wait_for_shutdown()
    machine.start()
    machine.wait_for_unit("multi-user.target")
    assert machine.succeed("readlink -f /run/booted-system") == good
    print(machine.succeed("ls /boot/loader/entries"))
  '';
}
