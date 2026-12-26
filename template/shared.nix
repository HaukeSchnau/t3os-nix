# What all your machines have in common.
{ ... }:

{
  t3os = {
    enable = true;
    user = "agent";

    # Updates everything daily. With UEFI, a version that fails to boot three times is skipped for
    # an older one.
    autoUpdate.enable = true;
  };

  # The key that you log in with, from ~/.ssh/id_ed25519.pub.
  users.users.agent.openssh.authorizedKeys.keys = [
    # "ssh-ed25519 AAAA... you@laptop"
  ];

  # Uses DHCP on every network cable.
  networking.networkmanager.enable = true;

  time.timeZone = "UTC";

  # To join your tailnet during the install, put an auth key in this file. SETUP.md shows how.
  # services.tailscale.authKeyFile = "/etc/t3os-secrets/tailscale-authkey";
}
