# The networking modules on a one-node cluster under the NixOS test driver, as the manifests check configures them
# (without UniFi, whose mongodb takes hours to build), with a host on the LAN beside it: Cilium brings the node up,
# the VPNs come up without their secrets, the policies let through what they should and nothing else
{
  features,
  inputs,
  pkgs,
}:
pkgs.testers.runNixOSTest {
  name = "cluster";
  nodes.node =
    {
      lib,
      pkgs,
      config,
      ...
    }:
    {
      imports = [
        inputs.homelab-shared.nixosModules.k3s
        inputs.homelab-shared.nixosModules.cert-manager
        inputs.homelab-shared.nixosModules.homepage
      ]
      ++ features
      ++ [
        inputs.homelab-shared.lib.checks.fixture
        ./config.nix
      ];
      networking.hostName = lib.mkForce "node";
      # On a real machine the data directory is a filesystem of its own, which exists before k3s starts
      homelab.k3s.dataDir = lib.mkForce "/var/lib/k3s";
      systemd.tmpfiles.rules = [ "d /var/lib/k3s 0700 root root -" ];
      homelab.unifi.enable = lib.mkForce false;
      # Dead once homepage of shared is on where it is imported
      homelab.homepage.enable = true;
      # A workload to probe, behind a LoadBalancer address as the workloads the LAN reaches are: the port `lan` for the
      # LAN alone, `web` for pods and, as the `ingressPort`, its Gateway
      homelab.workloads.gatewayClassName = lib.mkForce "cilium";
      homelab.cilium.network-policies.gatewayFrom = [ "local-lan" ];
      homelab.kubernetes.submodules.instances.target = {
        submodule = "workload";
        config.kubernetes.resources.services.target.spec.type = "LoadBalancer";
        args = {
          ingressPort = 8002;
          ports = {
            lan = {
              containerPort = 8001;
              from = [ "local-lan" ];
            };
            web = 8002;
            open = {
              containerPort = 8003;
              from = [ "all" ];
            };
          };
          container = {
            image = config.homelab.workloads.containerUtils;
            imagePullPolicy = "Never";
            args = [
              ''
                respond() {
                  while read -r line && [[ ''${line%$'\r'} != "" ]]; do :; done
                  printf 'HTTP/1.1 200 OK\r\nContent-Length: 3\r\nConnection: close\r\n\r\nok\n'
                }
                export -f respond
                serve() { socat TCP6-LISTEN:$1,ipv6only=0,fork,reuseaddr EXEC:'bash -c respond'; }
                serve 8001 &
                serve 8002 &
                serve 8003 &
                wait
              ''
            ];
          };
        };
      };
      # For the certificate of the Gateway, which no issuer signs here
      environment.systemPackages = [ pkgs.openssl ];
      # The test network is the LAN
      homelab.cilium.cidr-groups = {
        localLANCIDR4 = lib.mkForce "192.168.1.0/24";
        localLANCIDR6 = lib.mkForce "2001:db8:1::/64";
      };
      # k3s waits for a default route of each family; the test network has none
      networking.defaultGateway = {
        address = "192.168.1.254";
        interface = "eth1";
      };
      networking.defaultGateway6 = {
        address = "2001:db8:1::fe";
        interface = "eth1";
      };
      virtualisation = {
        memorySize = 6144;
        cores = 3;
        diskSize = 12288;
      };
    };
  nodes.lan =
    { pkgs, ... }:
    {
      environment.systemPackages = [
        pkgs.curl
        pkgs.netcat
        pkgs.wireguard-tools
      ];
      # A second address outside the LAN and outside every private range: a host on the internet
      networking.interfaces.eth1.ipv4.addresses = [
        {
          address = "203.0.113.10";
          prefixLength = 24;
        }
      ];
      # For the pods allowed to reach the LAN
      networking.firewall.allowedTCPPorts = [ 8000 ];
    };
  testScript = builtins.readFile ./cluster.py;
}
