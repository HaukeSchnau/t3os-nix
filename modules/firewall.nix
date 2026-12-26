# This is upstream's table and not networking.firewall, which accepts every port that Docker
# publishes.
{ config, lib, ... }:

let
  cfg = config.t3os;
  firewall = config.networking.firewall;
  ports =
    single: ranges:
    lib.concatStringsSep ", " (
      map toString (lib.unique single) ++ map (r: "${toString r.from}-${toString r.to}") ranges
    );
  set =
    type: elements:
    "type ${type}; flags interval; auto-merge;"
    + lib.optionalString (elements != "") " elements = { ${elements} }";
in
{
  options.t3os.firewall = {
    enable = lib.mkEnableOption "the T3OS firewall" // {
      default = true;
    };
    trustedNetworks = lib.mkOption {
      type = lib.types.listOf lib.types.str;
      default = [
        "10.0.0.0/8"
        "172.16.0.0/12"
        "192.168.0.0/16"
        "fc00::/7"
      ];
      description = "Networks that reach every port. By default all private addresses.";
    };
  };

  config = lib.mkIf (cfg.enable && cfg.firewall.enable) {
    networking.firewall.enable = false;
    services.tailscale.openFirewall = true;
    networking.nftables = {
      enable = true;
      # Docker and Tailscale have tables of their own.
      flushRuleset = false;
      tables.t3os = {
        family = "inet";
        content = ''
          set public_tcp { ${set "inet_service" (ports firewall.allowedTCPPorts firewall.allowedTCPPortRanges)} }
          set public_udp { ${set "inet_service" (ports firewall.allowedUDPPorts firewall.allowedUDPPortRanges)} }
          set private4 { ${
            set "ipv4_addr" (
              lib.concatStringsSep ", " (lib.filter (n: !lib.hasInfix ":" n) cfg.firewall.trustedNetworks)
            )
          } }
          set private6 { ${set "ipv6_addr" (lib.concatStringsSep ", " (lib.filter (lib.hasInfix ":") cfg.firewall.trustedNetworks))} }

          chain guard {
            ct state established,related accept
            iifname { "lo", "tailscale0" } accept
            ip saddr @private4 accept
            ip6 saddr @private6 accept
            # Link-local addresses, only for DHCPv6 and mDNS. A rented server has strangers as neighbours.
            ip6 saddr fe80::/10 udp dport { 546, 5353 } accept
            meta l4proto { icmp, ipv6-icmp } accept
            # The port that the sender asked for, before Docker changes it.
            meta l4proto tcp ct original proto-dst @public_tcp accept
            meta l4proto udp ct original proto-dst @public_udp accept
            counter reject with icmpx admin-prohibited
          }
          chain input { type filter hook input priority filter; policy accept; jump guard; }
          chain forward { type filter hook forward priority filter; policy accept; jump guard; }
        '';
      };
    };
  };
}
