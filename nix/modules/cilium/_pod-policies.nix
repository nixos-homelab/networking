# The Cilium policies of the policy intent of a pod (shared `policy.nix`), added to every submodule with it through
# `submodules.defaults`: one policy per source that may reach the pod, on the ports that name the source
toPorts:
{
  lib,
  name,
  args,
  config,
  ...
}:
let
  inherit (config.kubernetes) namespace;
  labels = config.policySelector;
  egressLabel = "cluster.local/${name}-egress";
  # The ports that name one of the sources
  portsFrom =
    sources:
    toPorts (
      lib.mapAttrsToList (
        portName: _:
        let
          p = args.ports.${portName};
        in
        { port = p.containerPort; } // lib.optionalAttrs (p.protocol != null) { inherit (p) protocol; }
      ) (lib.filterAttrs (_: named: lib.any (source: lib.elem source named) sources) config.portSources)
    );
  ingress = source: object: from: {
    ciliumNetworkPolicies.${object} = {
      metadata = { inherit labels; };
      spec = {
        endpointSelector.matchLabels = labels;
        ingress = [ (from // { toPorts = portsFrom [ source ]; }) ];
      };
    };
  };
  # The side of the source, which the clusterwide deny-all holds back too
  egress = sources: object: endpointSelector: {
    ciliumClusterwideNetworkPolicies.${object} = {
      metadata = {
        inherit labels;
        namespace = null;
      };
      spec = {
        inherit endpointSelector;
        egress = [
          {
            toEndpoints = [
              {
                matchLabels = labels // {
                  "k8s:io.kubernetes.pod.namespace" = namespace;
                };
              }
            ];
            toPorts = portsFrom sources;
          }
        ];
      };
    };
  };
  policies = {
    pods = ingress "pods" "${name}-from-pod" {
      fromEndpoints = [
        {
          matchExpressions = [
            {
              key = "k8s:io.kubernetes.pod.namespace";
              operator = "Exists";
            }
            {
              key = egressLabel;
              operator = "In";
              values = [ "allow" ];
            }
          ];
        }
      ];
    };
    apiserver = ingress "apiserver" "${name}-from-apiserver" { fromEntities = [ "kube-apiserver" ]; };
    gateway = lib.mkMerge [
      (ingress "gateway" "${name}-from-gateway" { fromEntities = [ "ingress" ]; })
      (egress [ "gateway" ] "gateway-to-${name}" {
        matchExpressions = [
          {
            key = "reserved:ingress";
            operator = "Exists";
          }
        ];
      })
    ];
    all = ingress "all" "${name}-from-all" { fromEntities = [ "all" ]; };
  };
  # Pods are let out by their egress label toward the ports open to them: those that name `pods`, and those that
  # name `all`, which lets them in like any other source
  podSources = [
    "pods"
    "all"
  ];
  podEgress = egress podSources "pod-to-${name}" { matchLabels.${egressLabel} = "allow"; };
  sources = lib.unique (lib.concatLists (lib.attrValues config.portSources));
  cidrGroup =
    source: ingress source "${name}-from-${source}" { fromCIDRSet = [ { cidrGroupRef = source; } ]; };
in
{
  kubernetes.resources = lib.mkMerge (
    map (source: policies.${source} or (cidrGroup source)) sources
    ++ lib.optional (lib.any (source: lib.elem source sources) podSources) podEgress
  );
}
