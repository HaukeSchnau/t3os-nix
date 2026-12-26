{ lib, ... }:

{
  t3os = {
    enable = true;
    user = "agent";

    # Updates everything daily. With UEFI, a version that fails to boot three times is skipped for
    # an older one.
    autoUpdate.enable = true;

    disk = {
      # ERASED during the install. List the disks with: ls -l /dev/disk/by-id
      device = lib.mkDefault "/dev/disk/by-id/CHANGE-ME";
      # firmware = "bios"; # for a rented server without UEFI
      # These two and 1 GB for booting come off the disk first. Less than 100 GB: use 12G and 8G.
      # 256 GB or more: 32G of swap is better.
      swapSize = "16G";
      t3Size = "32G";
    };
  };

  # The key that you log in with, from ~/.ssh/id_ed25519.pub.
  users.users.agent.openssh.authorizedKeys.keys = [
    # "ssh-ed25519 AAAA... you@laptop"
  ];

  networking.hostName = "t3os";
  # Uses DHCP on every network cable.
  networking.networkmanager.enable = true;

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

  time.timeZone = "UTC";

  # To join your tailnet during the install, put an auth key in this file. SETUP.md shows how.
  # services.tailscale.authKeyFile = "/etc/t3os-secrets/tailscale-authkey";

  # The NixOS version of the first install. Never change it.
  system.stateVersion = "27.05";
}
