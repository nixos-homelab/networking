# Cilium network policies

The policies of kubenix pods, the Cilium types and `lib.toPorts`.

## kubenix pods

The policies of the CNI-neutral intent of every instance of a
[submodule that runs pods, or of `pods`](https://github.com/nixos-homelab/shared/blob/main/nix/modules/workloads/README.md)
(the feature `pod-policy`), added through kubenix `submodules.defaults`
when `homelab.cilium.enable` is set. They select the pods by
`app.kubernetes.io/name` of the instance, or the `selector` of `pods`:

One policy per source in the `from` lists of the `ports`, on the ports
that name it:

| Source | Policy | Lets in |
|---|---|---|
| `pods` | CiliumNetworkPolicy `<name>-from-pod`, CiliumClusterwideNetworkPolicy `pod-to-<name>` | Pods labeled `cluster.local/<name>-egress: allow`, in any namespace |
| `apiserver` | `<name>-from-apiserver` | The API server |
| `gateway` | `<name>-from-gateway`, clusterwide `gateway-to-<name>` | The Gateways |
| `all` | `<name>-from-all` | Any source, in or outside the cluster |
| any other name | `<name>-from-<group>` | The CiliumCIDRGroup of that name, such as `local-lan` |

A source inside the cluster needs egress of its own to get there: the
clusterwide `deny-all` holds back both directions.

They go in the manifest of the instance; change them through its
`config`, as `kubernetes.resources.ciliumNetworkPolicies.<name>-from-pod`.

## Clusterwide policies

`homelab.cilium.network-policies.enable` adds `deny-all` and the policies
behind the names in `allowEgress` that are no workload:

| `allowEgress` | Reaches |
|---|---|
| `apiserver` | The Kubernetes API server |
| `cluster` | Everything in the cluster |
| `gateway` | The Gateways. Cilium then enforces the egress policy of the pod against the workload behind the route, so name that workload too |
| `internet` | Every publicly routable address: no private, shared, loopback or link-local range, and not the LAN |
| `local-lan` | The CIDR group `local-lan` |

The Gateways let in pods with `gateway` egress. `gatewayFrom` names more
sources, `all` or CIDR groups. Cilium checks no policy of the workload
behind a Gateway against a source that is no pod: such a source reaches
every workload with a Gateway.

## CIDR groups

`homelab.cilium.cidr-groups` makes the CiliumCIDRGroups `pods`,
`services` and `local-lan`. A group written by hand
(`kubernetes.resources.ciliumCIDRGroups.<name>`) is a source by that name
too.

## Cilium types

`nixosModules.cilium-crds` (which `cilium` imports) adds the kubenix
types of the Cilium CRDs, of the version of the chart `cilium` installs,
and hands the CRDs to the manifests check through
`homelab.cluster.runtimeCRDs`, as Cilium's operator creates them at
runtime. It deploys nothing: a module that writes Cilium policies by
hand imports it, so it evaluates with Cilium off too.

## `lib.toPorts`

Cilium's `toPorts` from a flat list of ports as a NetworkPolicy writes
them, for policies written by hand: port numbers, or `{ port; protocol; }`
(and `endPort`). Cilium wants the port as a string. No ports give
null, which leaves the field out.

```nix
homelab.kubernetes.kubernetes.resources.ciliumNetworkPolicies.dns.spec.egress = [
  {
    toEntities = [ "world" ];
    toPorts = inputs.homelab-networking.lib.toPorts [
      { port = 53; protocol = "UDP"; }
      443
    ];
  }
];
```

gives `toPorts = [ { ports = [ { port = "53"; protocol = "UDP"; } { port = "443"; } ]; } ]`.
