{ self }:
{ pkgs, ... }:
let
  peer = vlan: address: {
    virtualisation.vlans = [ vlan ];
    networking.interfaces.eth1.ipv4.addresses = pkgs.lib.mkForce [
      {
        inherit address;
        prefixLength = 24;
      }
    ];
  };
in
{
  name = "t3os-firewall";

  nodes = {
    box = {
      imports = [ self.nixosModules.default ];
      t3os.enable = true;
      t3os.t3code.enable = false;
      users.users.agent.openssh.authorizedKeys.keys = [ "ssh-ed25519 AAAA test" ];
      networking.firewall.allowedTCPPorts = [ 8443 ];
      virtualisation = {
        docker.enable = true;
        memorySize = 2048;
        vlans = [
          1
          2
        ];
      };
      networking.interfaces = {
        eth1.ipv4.addresses = pkgs.lib.mkForce [
          {
            address = "192.168.1.1";
            prefixLength = 24;
          }
        ];
        eth2.ipv4.addresses = pkgs.lib.mkForce [
          {
            address = "203.0.113.1";
            prefixLength = 24;
          }
        ];
      };
    };
    home = peer 1 "192.168.1.2";
    internet = peer 2 "203.0.113.2";
  };

  testScript = ''
    start_all()
    box.wait_for_unit("multi-user.target")
    home.wait_for_unit("multi-user.target")
    internet.wait_for_unit("multi-user.target")

    box.succeed("systemd-run python3 -m http.server 3000")
    box.succeed("systemd-run python3 -m http.server 8443")
    box.succeed("docker load <${
      pkgs.dockerTools.buildImage {
        name = "web";
        tag = "latest";
        copyToRoot = [ pkgs.busybox ];
        config.Cmd = [
          "httpd"
          "-f"
          "-p"
          "80"
        ];
      }
    }")
    box.succeed("docker run -d -p 8080:80 web")
    for port in [22, 3000, 8443, 8080]:
        box.wait_for_open_port(port)

    def reaches(machine, address, port):
        return machine.execute(f"nc -z -w 3 {address} {port}")[0] == 0

    for port in [22, 3000, 8443, 8080]:
        assert reaches(home, "192.168.1.1", port), f"home can't reach {port}"
    for port in [22, 8443]:
        assert reaches(internet, "203.0.113.1", port), f"the internet can't reach {port}"
    for port in [3000, 8080]:
        assert not reaches(internet, "203.0.113.1", port), f"the internet reaches {port}"
  '';
}
