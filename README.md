# nixos-homelab-networking

The networking base that ties the rest of the homelab together. Every
workload across every `nixos-homelab-*` repo declares who may reach its
ports (`from`) and what it may reach (`allowEgress`) on its [kubenix
workload](https://nixos-homelab.github.io/shared/kubenix/)
-- this repo's `cilium` module is what actually enforces them as network
policy; without it they're just intent. It also provides the CNI itself,
inbound and outbound VPNs, and DNS management.

See the [Cilium network policies docs](https://nixos-homelab.github.io/networking/cilium/) for the
policies this repo's `cilium` module gives kubenix pods and `lib.toPorts`, and
[the documentation](https://nixos-homelab.github.io/networking/), under Options, for the full list of module options.

## Setup

```nix
{
  inputs = {
    ...
    homelab-networking = {
      url = "github:nixos-homelab/networking";
      inputs.nixpkgs.follows = "nixpkgs";
    };
    ...
  };
}
```

A host sets what the [setup of
homelab-shared](https://github.com/nixos-homelab/shared#setup) names
and imports the modules it runs.

A host that runs privacy-vpn adds the WireGuard server of the VPN
provider, here with placeholder values:

```nix
{ inputs, ... }:
{
  imports = [ inputs.homelab-networking.nixosModules.privacy-vpn ];
  homelab.privacy-vpn = {
    gatewayAddress = "[2001:db8::10]:51820";
    gatewayPublicKey = "AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA=";
  };
}
```

- `homelab.privacy-vpn.gatewayAddress` and `.gatewayPublicKey`: the
  endpoint and the public key of the WireGuard server of the VPN
  provider.

A host that runs unifi permits its unfree packages:

```nix
{ inputs, ... }:
{
  imports = [ inputs.homelab-networking.nixosModules.unifi ];
  nixpkgs.config.allowUnfreePackages = [
    "unifi-controller"
    "mongodb"
  ];
}
```

- `nixpkgs.config.allowUnfreePackages`: the UniFi controller and
  MongoDB are unfree. `allowUnfree = true` or an
  `allowUnfreePredicate` that allows them does as well.

`cilium` implements the Gateway API and sets
`homelab.workloads.gatewayClassName` to `cilium` by default.

Importing a module turns its workload on; `homelab.<name>.enable = false` turns it off.

## Modules

- **cilium**: the [Cilium](https://cilium.io) CNI, plus the LoadBalancer
  IP pool it hands out from -- see [the Cilium network policies docs](https://nixos-homelab.github.io/networking/cilium/) for
  the policies it gives the pods of kubenix submodules.
- **cilium-contract**: the address blocks of the load balancers,
  `homelab.cilium.lbIpBlock4` and `lbIpBlock6`, which `cilium` hands
  out from and `client-vpn` routes to its peers. A host that only pairs
  with the client VPN imports it alone to give its peers the blocks.
- **cilium-crds**: the kubenix types of the Cilium CRDs, for modules that
  write Cilium resources; it deploys nothing.
- **client-vpn**: the inbound WireGuard gateway -- named access groups,
  each scoped to specific services or full cluster access, for remote
  `kubectl`/service access. Its endpoints get their addresses from a
  LoadBalancer pool of their own, which the network routes to the
  cluster and the clients reach outside the tunnel. A host that pairs
  with a group routes the load-balancer blocks of `cilium-contract`
  through the tunnel.
- **privacy-vpn**: an outbound WireGuard tunnel to an external VPN
  provider, for routing a workload's egress traffic through it (e.g.
  `homelab-media`'s `rtorrent`). It imports `cilium`, whose egress
  gateway it uses, and `privacy-vpn-contract`.
- **privacy-vpn-contract**: what other modules read of the privacy VPN
  without the module that runs it: the read-only
  `homelab.privacy-vpn.present` and the facts of the tunnel, `interface`,
  `clientIP`, `gatewayIP` and `egressLabels`, null or empty where it is
  absent.
- **external-dns**: [external-dns](https://github.com/kubernetes-sigs/external-dns),
  managing DNS records for cluster services automatically.
- **unifi**: Unifi Network Controller, for managing Ubiquiti networking
  gear.
- **netutils**: a debugging container with common networking tools, for
  troubleshooting from inside the cluster.
- **homepage**: the layout of the Networking section of homepage
  (`homelab.homepage.sections.Networking`), against the homepage contract
  of `homelab-shared`.

## VM tests

`nix build -L --no-link .#nixosTests.cluster` runs the full suite.
`.#testCases.cluster.cilium` exercises the policies and Gateway.
`.#testCases.cluster.client-vpn` exercises the tunnel. Both start the node
and LAN client and check VPN and Cilium readiness first.
