{ inputs, ... }:
{
  imports = [ inputs.homelab-networking.nixosModules.privacy-vpn ];
  homelab.privacy-vpn = {
    gatewayAddress = "[2001:db8::10]:51820";
    gatewayPublicKey = "AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA=";
  };
  nixpkgs.config.allowUnfreePackages = [
    "unifi-controller"
    "mongodb"
  ];
}
