{ inputs, ... }:
{
  imports = [ inputs.homelab-networking.nixosModules.unifi ];
  nixpkgs.config.allowUnfreePackages = [
    "unifi-controller"
    "mongodb"
  ];
}
