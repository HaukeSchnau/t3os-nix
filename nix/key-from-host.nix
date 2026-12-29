# For virtual machines: the computer that starts one passes a public key in, and can log in with it.
{ config, ... }:
{
  systemd.services.t3os-vm-key = {
    description = "Let the host log in";
    wantedBy = [ "multi-user.target" ];
    before = [ "sshd.service" ];
    serviceConfig = {
      Type = "oneshot";
      ImportCredential = "t3os.key";
    };
    script = ''install -D -m 644 "$CREDENTIALS_DIRECTORY/t3os.key" /etc/ssh/authorized_keys.d/${config.t3os.user}'';
  };
}
