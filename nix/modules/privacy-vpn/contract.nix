# What modules read of the privacy VPN without running it: whether it runs on the host, and the facts of its tunnel
{
  homelab.features.privacy-vpn-contract =
    { lib, config, ... }:
    let
      cfg = config.homelab.privacy-vpn;
      fact =
        name: description: type: absent:
        lib.mkOption {
          inherit description type;
          default = if cfg.tunnel == null then absent else cfg.tunnel.${name};
          defaultText = lib.literalExpression "config.homelab.privacy-vpn.tunnel.${name} or ${
            lib.generators.toPretty { } absent
          }";
          readOnly = true;
        };
    in
    {
      options.homelab.privacy-vpn = {
        providedBy = lib.mkOption {
          description = "Modules that run the privacy VPN on this host, each adding its name where it is on";
          type = lib.types.listOf lib.types.str;
          default = [ ];
          internal = true;
        };
        present = lib.mkOption {
          description = "Whether the privacy VPN runs on this host";
          type = lib.types.bool;
          default = cfg.providedBy != [ ];
          defaultText = lib.literalExpression "config.homelab.privacy-vpn.providedBy != [ ]";
          readOnly = true;
        };
        tunnel = lib.mkOption {
          description = "The facts below, set by the module that runs the privacy VPN where it is on";
          type = lib.types.nullOr (
            lib.types.submodule {
              options = {
                interface = lib.mkOption { type = lib.types.str; };
                clientIP = lib.mkOption { type = lib.types.nullOr lib.types.str; };
                gatewayIP = lib.mkOption { type = lib.types.nullOr lib.types.str; };
                egressLabels = lib.mkOption { type = lib.types.attrsOf lib.types.str; };
              };
            }
          );
          default = null;
          internal = true;
          visible = false;
        };
        interface =
          fact "interface" "The network interface of the tunnel on the host, null where the VPN is absent"
            (lib.types.nullOr lib.types.str)
            null;
        clientIP =
          fact "clientIP"
            "The address of the host in the tunnel, IPv4 where it has one, null where the VPN is absent"
            (lib.types.nullOr lib.types.str)
            null;
        gatewayIP =
          fact "gatewayIP"
            "The address of the VPN gateway in the tunnel, IPv4 where it has one, null where the VPN is absent"
            (lib.types.nullOr lib.types.str)
            null;
        egressLabels =
          fact "egressLabels"
            "The labels that send the egress of a pod through the tunnel, empty where the VPN is absent"
            (lib.types.attrsOf lib.types.str)
            { };
      };
    };
}
