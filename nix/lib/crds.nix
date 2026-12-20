{ inputs, lib }:
{
  /**
    The CRDs pinned in `.github/workflows/pins.yaml` that no chart carries:
    Gateway API's experimental channel, which `cilium` installs and the
    `workload` submodule of homelab-shared writes resources of. Each is the
    `src`, `key` and `unlocked` of `lib.pins.locked` of homelab-shared, and
    `crds`, the CustomResourceDefinitions read at evaluation.

    # Arguments

    `pkgs`: nixpkgs
  */
  pinned =
    pkgs:
    let
      pins = inputs.homelab-shared.lib.pins.refs ../../.github/workflows/pins.yaml;
      pinned = inputs.homelab-shared.lib.pins.locked ../../.github/pins.lock;
      kubelib = inputs.kube-generators.lib { inherit pkgs; };
      gatewayAPI = pinned "experimental-install" pins."kubernetes-sigs/gateway-api" (
        hash:
        pkgs.fetchurl {
          url = "https://github.com/kubernetes-sigs/gateway-api/releases/download/${
            pins."kubernetes-sigs/gateway-api"
          }/experimental-install.yaml";
          inherit hash;
        }
      );
    in
    {
      gatewayAPI = gatewayAPI // {
        crds = lib.filter (d: d.kind or null == "CustomResourceDefinition") (
          kubelib.fromYAML (builtins.readFile gatewayAPI.src)
        );
      };
    };
}
