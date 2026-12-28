{
  config,
  lib,
  pkgs,
  ...
}:

let
  cfg = config.t3os;
  inherit (config.users.users.${cfg.user}) home;
in
{
  config = lib.mkIf cfg.enable {
    # A copy that ran during a power cut.
    systemd.tmpfiles.rules = [ ''R! "${home}/.cache/t3os/vm"'' ];

    # `t3os vm` builds this: the machine without its logins, secrets and files. It is there for accidents and
    # not for attackers, because it shares the host's Nix store and its network.
    virtualisation.vmVariant = {
      networking.hostName = lib.mkForce "vm";

      t3os = {
        autoUpdate.enable = lib.mkForce false;
        browser.signedIn = lib.mkForce false;
        t3code.enable = lib.mkForce false;
      };
      services.avahi.enable = lib.mkForce false;
      services.tailscale.enable = lib.mkForce false;
      services.openssh = {
        enable = lib.mkForce true;
        openFirewall = lib.mkForce true;
        ports = lib.mkForce [ 22 ];
      };

      virtualisation = {
        graphics = false;
        cores = lib.mkDefault 4;
        diskSize = lib.mkDefault 32768;
        # Otherwise, what a build writes takes memory.
        writableStoreUseTmpfs = false;
        # QEMU's own network gives the copy a way to the host's localhost, where the signed-in browser
        # listens. The host's name server can be there too, so passt forwards what goes to 192.0.2.53.
        qemu.networkingOptions = lib.mkForce [
          "-device virtio-net-pci,netdev=net"
          (lib.concatStringsSep "," [
            "-netdev passt,id=net,path=${lib.getExe' pkgs.passt "passt"}"
            "map-host-loopback=none"
            "dns-forward=192.0.2.53"
            "tcp-ports=127.0.0.1/$T3OS_VM_PORT:22"
          ])
        ];
        credentials."t3os.key".source = "key.pub";
      };

      systemd.services.t3os-vm-key = {
        description = "Let the agents of the host log in";
        wantedBy = [ "multi-user.target" ];
        before = [ "sshd.service" ];
        serviceConfig = {
          Type = "oneshot";
          ImportCredential = "t3os.key";
        };
        script = ''install -D -m 644 "$CREDENTIALS_DIRECTORY/t3os.key" /etc/ssh/authorized_keys.d/${cfg.user}'';
      };
    };
  };
}
