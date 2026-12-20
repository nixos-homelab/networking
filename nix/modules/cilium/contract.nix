# The address blocks the load balancers of Cilium hand out from, as configuration that cilium and the modules that
# route to the load balancers read. A host that only pairs with the client VPN imports it alone to give its peers the
# blocks
{
  homelab.features.cilium-contract =
    { lib, ... }:
    {
      options.homelab.cilium = {
        lbIpBlock4.cidr = lib.mkOption {
          description = "IPv4 CIDR for the load balancers";
          type = lib.types.nullOr lib.types.str;
          default = "10.44.0.0/16";
        };
        lbIpBlock4.start = lib.mkOption {
          description = "IP Pool range start for the load balancers";
          type = lib.types.str;
          default = "10.44.0.2";
        };
        lbIpBlock4.stop = lib.mkOption {
          description = "IP Pool range end for the load balancers";
          type = lib.types.str;
          default = "10.44.0.254";
        };
        lbIpBlock6.cidr = lib.mkOption {
          description = "IPv6 CIDR for the load balancers";
          type = lib.types.nullOr lib.types.str;
          default = null;
        };
        lbIpBlock6.start = lib.mkOption {
          description = "IPv6 Pool range start for the load balancers";
          type = lib.types.nullOr lib.types.str;
          default = null;
        };
        lbIpBlock6.stop = lib.mkOption {
          description = "IPv6 Pool range end for the load balancers";
          type = lib.types.nullOr lib.types.str;
          default = null;
        };
      };
    };
}
