{
  config,
  lib,
  pkgs,
  ...
}:

let
  cfg = config.t3os;
  inherit (config.networking) networkmanager wireless;
  usesWifi =
    wireless.networks != { }
    ||
      networkmanager.enable
      && lib.any (profile: profile.connection.type == "wifi") (
        lib.attrValues networkmanager.ensureProfiles.profiles
      );
in
{
  config = lib.mkIf cfg.enable {
    services.openssh = {
      enable = true;
      settings = {
        PasswordAuthentication = false;
        KbdInteractiveAuthentication = false;
      };
    };

    services.avahi = {
      enable = true;
      openFirewall = false;
      nssmdns4 = true;
      settings.publish = {
        disable-publishing = false;
        publish-addresses = true;
      };
    };

    services.tailscale = {
      enable = lib.mkDefault true;
      # The agent screens call `tailscale serve` without root.
      extraSetFlags = [ "--operator=${cfg.user}" ];
    };

    # Some home networks route IPv6 but don't reach the internet with it. Sort IPv4 first.
    environment.etc."gai.conf".text = ''
      precedence ::ffff:0:0/96  100
    '';

    # MT7925 Wi-Fi drops and stalls with PCIe power saving on.
    boot.extraModprobeConfig = "options mt7925e disable_aspm=1";
    # Some laptops start with Wi-Fi blocked (rfkill). systemd would save that and restore it.
    # Without a network in the configuration, somebody can have blocked it on purpose.
    systemd.services.systemd-rfkill.serviceConfig = lib.mkIf usesWifi {
      ExecStartPre = "${pkgs.runtimeShell} -c '${pkgs.coreutils}/bin/rm -f /var/lib/systemd/rfkill/*wlan'";
    };
    services.udev.extraRules =
      lib.optionalString usesWifi ''
        ACTION=="add", SUBSYSTEM=="rfkill", ATTR{type}=="wlan", ATTR{soft}="0"
      ''
      + ''
        ACTION=="add", SUBSYSTEM=="net", KERNEL=="wl*", RUN+="${pkgs.iw}/bin/iw dev $name set power_save off"
      '';

    systemd.services.t3os-net-watchdog = {
      description = "Recover a lost network";
      startAt = "*:0/2";
      path = [
        pkgs.iproute2
        pkgs.iputils
        pkgs.gawk
        pkgs.curl
      ];
      serviceConfig.Type = "oneshot";
      script = ''
        count_file=/run/t3os-net-watchdog.count
        gateway=$(ip route show default | awk '{print $3; exit}')
        # Some networks filter ping, so HTTPS counts too.
        if { [ -n "$gateway" ] && ping -c1 -W3 "$gateway" >/dev/null 2>&1; } ||
          ping -c1 -W3 1.1.1.1 >/dev/null 2>&1 ||
          curl -s --max-time 8 -o /dev/null https://pkgs.tailscale.com; then
          rm -f "$count_file"
          exit 0
        fi
        count=$(($(cat "$count_file" 2>/dev/null || echo 0) + 1))
        echo "$count" >"$count_file"
        echo "network check failed ($count)"
        repair_due=$((count % 4 == 2))
        if ((repair_due)); then
          for unit in systemd-networkd NetworkManager dhcpcd tailscaled; do
            if systemctl -q is-active "$unit"; then systemctl restart "$unit"; fi
          done
        fi
      '';
    };
  };
}
