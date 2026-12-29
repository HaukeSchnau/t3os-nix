# The machine of `nix run .#try`: a complete one, in a virtual machine on somebody's laptop. QEMU starts its
# kernel directly. The programs are in a compressed, read-only image, and only what changes goes on the disk.
{
  config,
  lib,
  pkgs,
  modulesPath,
  ...
}:
{
  imports = [
    (modulesPath + "/profiles/qemu-guest.nix")
    ./key-from-host.nix
  ];

  networking.hostName = "try";
  t3os = {
    enable = true;
    extraInstructions = ''

      ## This one is only a trial

      It is a virtual machine on your user's own computer, which `nix run github:HaukeSchnau/t3os-nix#try` started. This is
      different from the notes above:

      - There is no `/etc/nixos`, and `nixos-rebuild`, `t3os vm` and updates do not work here. To keep a tool, use
        `nix profile add nixpkgs#<package>`.
      - Your user reaches only T3 Code and the shared screen. For anything else, such as a server or your own screen, give
        them this command with the port: `ssh -F ~/.cache/t3os-nix-try/ssh -N -L <port>:localhost:<port> try`, and then
        the address `localhost:<port>`.
      - A restart turns the machine off. Your user has to start it again.
    '';
  };
  # Comes from the laptop, see key-from-host.nix.
  users.users.agent.openssh.authorizedKeys.keys = [ "# none" ];
  # Nobody joins a tailnet for a trial, and the laptop reaches the ports that QEMU forwards.
  services.tailscale.enable = false;
  hardware.enableRedistributableFirmware = false;
  zramSwap.enable = true;
  boot.loader.grub.enable = false;
  boot.kernelParams = [ "console=${if pkgs.stdenv.hostPlatform.isx86 then "ttyS0" else "ttyAMA0"}" ];

  fileSystems = {
    "/" = {
      device = "/dev/disk/by-id/virtio-root";
      fsType = "ext4";
      autoFormat = true;
    };
    "/nix/.ro-store" = {
      device = "/dev/disk/by-id/virtio-store";
      fsType = "squashfs";
      options = [ "ro" ];
      neededForBoot = true;
    };
    "/nix/store".overlay = {
      lowerdir = [ "/nix/.ro-store" ];
      upperdir = "/nix/.rw-store/upper";
      workdir = "/nix/.rw-store/work";
    };
  };

  systemd.services.t3os-register-store = {
    description = "Tell Nix what is in the image";
    # Before the sockets, and those start before every service with default dependencies.
    wantedBy = [ "sysinit.target" ];
    after = [ "local-fs.target" ];
    before = [
      "sysinit.target"
      "shutdown.target"
      "nix-daemon.socket"
      "nix-daemon.service"
    ];
    conflicts = [ "shutdown.target" ];
    unitConfig = {
      DefaultDependencies = false;
      ConditionPathExists = "!/nix/var/nix/t3os-registered";
    };
    serviceConfig.Type = "oneshot";
    path = [ config.nix.package ];
    script = ''
      nix-store --load-db </nix/.ro-store/nix-path-registration
      touch /nix/var/nix/t3os-registered
    '';
  };

  # What lib/try.sh downloads: a list, and the files in it. GitHub takes no file of 2 GB or more.
  system.build.image =
    { compression }:
    let
      inherit (config.system.build) toplevel;
      inherit (pkgs.stdenv.hostPlatform) system;
      version = lib.substring 11 12 (builtins.unsafeDiscardStringContext toplevel.outPath);
    in
    (pkgs.callPackage (modulesPath + "/../lib/make-squashfs.nix") {
      storeContents = [ toplevel ];
      comp = "zstd -Xcompression-level ${toString compression}";
    }).overrideAttrs
      (old: {
        name = "t3os-trial";
        buildCommand = old.buildCommand + ''
          mv $out store
          mkdir $out
          cd $out
          prefix=${system}-${version}
          split --bytes=1900M $OLDPWD/store $prefix-store-
          cp ${toplevel}/kernel $prefix-kernel
          cp ${toplevel}/initrd $prefix-initrd
          echo "init=${toplevel}/init $(cat ${toplevel}/kernel-params)" >$prefix-parameters
          sha256sum * >$NIX_BUILD_TOP/list
          mv $NIX_BUILD_TOP/list ${system}
        '';
      });

  system.stateVersion = "27.05";
}
