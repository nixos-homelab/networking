{ self, ... }:
{
  homelab.features.cilium =
    {
      lib,
      config,
      ...
    }:
    let
      ccfg = config.homelab.cluster;
      cfg = config.homelab.cilium.network-policies;
      lan = config.homelab.cilium.cidr-groups;
      enable = config.homelab.cilium.enable && cfg.enable;
      gateway.matchExpressions = [
        {
          key = "reserved:ingress";
          operator = "Exists";
        }
      ];
      # The LAN too: its IPv6 prefix is a public one more often than not
      publiclyRoutable =
        lib.optional ccfg.enableIPv4 {
          cidr = "0.0.0.0/0";
          except = [
            "0.0.0.0/8"
            "10.0.0.0/8"
            "100.64.0.0/10"
            "127.0.0.0/8"
            "169.254.0.0/16"
            "172.16.0.0/12"
            "192.168.0.0/16"
          ]
          ++ lib.optional (lan.enable && lan.localLANCIDR4 != null) lan.localLANCIDR4;
        }
        ++ lib.optional ccfg.enableIPv6 {
          cidr = "::/0";
          except = [
            "::1/128"
            "fc00::/7"
            "fe80::/10"
          ]
          ++ lib.optional (lan.enable && lan.localLANCIDR6 != null) lan.localLANCIDR6;
        };
    in
    {
      options.homelab.cilium.network-policies = {
        enable = lib.mkEnableOption "Cilium clusterwide network policies";
        gatewayFrom = lib.mkOption {
          description = ''
            Who may reach the Gateways besides the pods labeled `cluster.local/gateway-egress: allow`: `all` for any
            source, or the names of CIDR groups, such as `local-lan`. Cilium checks no policy of the workload behind a
            Gateway against a source that is no pod, so each of these reaches every workload with a Gateway.
          '';
          type = lib.types.listOf lib.types.str;
          default = [ ];
          example = [ "local-lan" ];
        };
      };
      config = {
        homelab.kubernetes.submodules.instances.networkpolicies = lib.mkIf enable {
          submodule = "manifest";
          config.kubernetes.resources = {
            ciliumClusterwideNetworkPolicies =
              lib.listToAttrs (
                map (
                  source:
                  lib.nameValuePair "gateway-from-${source}" {
                    metadata.namespace = null;
                    spec.endpointSelector = gateway;
                    spec.ingress = [
                      (
                        if source == "all" then
                          { fromEntities = [ "all" ]; }
                        else
                          { fromCIDRSet = [ { cidrGroupRef = source; } ]; }
                      )
                    ];
                  }
                ) cfg.gatewayFrom
              )
              // {
                deny-all = {
                  metadata.namespace = null;
                  spec.endpointSelector = { };
                  spec.ingress = [ { fromEntities = [ ]; } ];
                  spec.egress = [ { toEntities = [ ]; } ];
                };
                pod-to-coredns = {
                  metadata.namespace = null;
                  spec.endpointSelector.matchLabels = { };
                  spec.egress = [
                    {
                      toEndpoints = [
                        {
                          matchLabels = {
                            "k8s:io.kubernetes.pod.namespace" = "kube-system";
                            k8s-app = "kube-dns";
                          };
                        }
                      ];
                      toPorts = self.lib.toPorts [
                        {
                          port = 53;
                          protocol = "UDP";
                        }
                        {
                          port = 53;
                          protocol = "TCP";
                        }
                      ];
                    }
                  ];
                };
                pod-to-apiserver = {
                  metadata.namespace = null;
                  spec.endpointSelector.matchLabels."cluster.local/apiserver-egress" = "allow";
                  spec.egress = [ { toEntities = [ "kube-apiserver" ]; } ];
                };
                pod-to-internet = {
                  metadata.namespace = null;
                  spec.endpointSelector.matchLabels."cluster.local/internet-egress" = "allow";
                  spec.egress = [ { toCIDRSet = publiclyRoutable; } ];
                };
                pod-to-gateway = {
                  metadata.namespace = null;
                  spec.endpointSelector.matchLabels."cluster.local/gateway-egress" = "allow";
                  spec.egress = [ { toEntities = [ "ingress" ]; } ];
                };
                gateway-from-pod = {
                  metadata.namespace = null;
                  spec.endpointSelector = gateway;
                  spec.ingress = [
                    {
                      fromEndpoints = [
                        {
                          matchExpressions = [
                            {
                              key = "k8s:io.kubernetes.pod.namespace";
                              operator = "Exists";
                            }
                            {
                              key = "cluster.local/gateway-egress";
                              operator = "In";
                              values = [ "allow" ];
                            }
                          ];
                        }
                      ];
                    }
                  ];
                };
                pod-to-cluster = {
                  metadata.namespace = null;
                  spec.endpointSelector.matchLabels."cluster.local/cluster-egress" = "allow";
                  spec.egress = [ { toEntities = [ "cluster" ]; } ];
                };
                cluster-from-pod = {
                  metadata.namespace = null;
                  spec.endpointSelector = { };
                  spec.ingress = [
                    {
                      fromEndpoints = [
                        {
                          matchExpressions = [
                            {
                              "key" = "k8s:io.kubernetes.pod.namespace";
                              "operator" = "Exists";
                            }
                            {
                              key = "cluster.local/cluster-egress";
                              operator = "In";
                              values = [ "allow" ];
                            }
                          ];
                        }
                      ];
                    }
                  ];
                };
                pod-to-local-lan = {
                  metadata.namespace = null;
                  spec.endpointSelector.matchLabels."cluster.local/local-lan-egress" = "allow";
                  spec.egress = [ { toCIDRSet = [ { cidrGroupRef = "local-lan"; } ]; } ];
                };
              };
            ciliumNetworkPolicies = {
              coredns-from-pod = {
                metadata.namespace = "kube-system";
                spec.endpointSelector.matchLabels.k8s-app = "kube-dns";
                spec.ingress = [
                  {
                    fromEntities = [
                      "host"
                      "remote-node"
                      "kube-apiserver"
                      "cluster"
                    ];
                    toPorts = self.lib.toPorts [
                      {
                        port = 53;
                        protocol = "TCP";
                      }
                      {
                        port = 53;
                        protocol = "UDP";
                      }
                    ];
                  }
                ];
                spec.egress = [
                  {
                    toEntities = [ "world" ];
                    toPorts = self.lib.toPorts [
                      {
                        port = 53;
                        protocol = "UDP";
                      }
                      {
                        port = 53;
                        protocol = "TCP";
                      }
                    ];
                  }
                  { toEntities = [ "kube-apiserver" ]; }
                ];
              };
              # The metrics-server the runner bundles, unless a module deploys one: to the kubelets for the metrics and to
              # the API server. Who may reach it comes from the policy intent the runner states for it
              metrics-server-egress =
                lib.mkIf (!lib.elem "metrics-server" config.homelab.cluster.providedComponents)
                  {
                    metadata.namespace = "kube-system";
                    spec.endpointSelector.matchLabels.k8s-app = "metrics-server";
                    spec.egress = [
                      {
                        toEntities = [
                          "host"
                          "remote-node"
                        ];
                        toPorts = self.lib.toPorts [ 10250 ];
                      }
                      { toEntities = [ "kube-apiserver" ]; }
                    ];
                  };
            };
          };
        };
      };
    };
}
