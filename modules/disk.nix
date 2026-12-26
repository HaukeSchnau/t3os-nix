{ config, lib, ... }:

let
  cfg = config.t3os.disk;
  t3 = "/home/${config.t3os.user}/.t3";
  agentUid = 1000;
in
{
  options.t3os.disk = {
    device = lib.mkOption {
      type = lib.types.str;
      example = "/dev/disk/by-id/nvme-Samsung_SSD_990_PRO_2TB_S7KHNJ0W";
      description = "The disk to erase. A name from /dev/disk/by-id always means the same disk.";
    };
    firmware = lib.mkOption {
      type = lib.types.enum [
        "uefi"
        "bios"
      ];
      default = "uefi";
      description = "How the machine boots. Some rented servers have only BIOS.";
    };
    swapSize = lib.mkOption {
      type = lib.types.str;
      default = "16G";
      description = "Memory spikes of agents go here. T3OS uses 32G, or an eighth of a small disk.";
    };
    t3Size = lib.mkOption {
      type = lib.types.str;
      default = "32G";
      description = "T3 Code's database and backups. They have their own volume, so a full disk doesn't stop them.";
    };
  };

  config = {
    users.users.${config.t3os.user} = {
      uid = agentUid;
    };

    # Otherwise NixOS uses GRUB.
    boot.loader = lib.mkIf (cfg.firmware == "uefi") {
      systemd-boot.enable = lib.mkDefault true;
      systemd-boot.configurationLimit = lib.mkDefault 10;
      efi.canTouchEfiVariables = lib.mkDefault true;
    };

    disko.devices.disk.main = {
      inherit (cfg) device;
      type = "disk";
      content = {
        type = "gpt";
        partitions = {
          boot =
            if cfg.firmware == "uefi" then
              {
                size = "1G";
                type = "EF00";
                content = {
                  type = "filesystem";
                  format = "vfat";
                  mountpoint = "/boot";
                  mountOptions = [ "umask=0077" ];
                };
              }
            else
              {
                size = "1M";
                type = "EF02";
              };
          swap = {
            size = cfg.swapSize;
            content.type = "swap";
          };
          t3 = {
            size = cfg.t3Size;
            content = {
              type = "filesystem";
              format = "xfs";
              mountpoint = t3;
              mountOptions = [
                "noatime"
                # SSH must work for repairs when this volume doesn't.
                "nofail"
                # nofail alone lets T3 Code start before the volume is there.
                "x-systemd.before=user@${toString agentUid}.service"
              ];
              # A new volume belongs to root, and systemd-tmpfiles doesn't touch a folder of root
              # inside a user's home.
              postMountHook = ''
                chown ${toString agentUid}:${toString config.ids.gids.users} \
                  ${config.disko.rootMountPoint}${t3}
                chmod 700 ${config.disko.rootMountPoint}${t3}
              '';
            };
          };
          root = {
            size = "100%";
            content = {
              type = "filesystem";
              format = "xfs";
              mountpoint = "/";
              mountOptions = [ "noatime" ];
            };
          };
        };
      };
    };
  };
}
