# One machine. The name of this folder is its host name.
{ ... }:

{
  imports = [ ./hardware.nix ];

  t3os.disk = {
    # ERASED during the install. A USB stick finds the disk by itself. Over SSH, or if it takes the wrong one,
    # list the disks with `ls -l /dev/disk/by-id`, and set:
    # device = "/dev/disk/by-id/...";
    # firmware = "bios"; # for a rented server without UEFI
    # These two and 1 GB for booting come off the disk first. Less than 100 GB: use 12G and 8G.
    # 256 GB or more: 32G of swap is better.
    swapSize = "16G";
    t3Size = "32G";
  };

  # Wi-Fi. SETUP.md says where to put wifi.env, which holds WIFI_PASSWORD=...
  # networking.networkmanager.ensureProfiles = {
  #   environmentFiles = [ "/etc/t3os-secrets/wifi.env" ];
  #   profiles.wifi = {
  #     connection = { id = "wifi"; type = "wifi"; };
  #     wifi.ssid = "MY-NETWORK";
  #     wifi-security = { key-mgmt = "wpa-psk"; psk = "$WIFI_PASSWORD"; };
  #   };
  # };

  # A server with a fixed address. Without the first line, DHCP takes the cable before this does.
  # networking.networkmanager.settings.main.no-auto-default = "*";
  # networking.networkmanager.ensureProfiles.profiles.lan = {
  #   connection = { id = "lan"; type = "ethernet"; };
  #   ipv4 = { method = "manual"; address1 = "203.0.113.5/24,203.0.113.1"; dns = "1.1.1.1;"; };
  # };

  # The NixOS version of the first install. Never change it.
  system.stateVersion = "27.05";
}
