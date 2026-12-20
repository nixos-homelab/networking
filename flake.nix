{
  description = "NixOS Homelab Networking Workloads";
  inputs = {
    systems.url = "github:nix-systems/default-linux";
    nixpkgs.url = "github:NixOS/nixpkgs/nixos-26.11";
    nixpkgs-mongodb-pin.url = "github:NixOS/nixpkgs/9b696460ac78b5ccfc17c854d8c976f20456e943";
    flake-parts = {
      url = "github:hercules-ci/flake-parts";
      inputs.nixpkgs-lib.follows = "nixpkgs";
    };
    import-tree.url = "github:denful/import-tree";
    kube-generators.url = "github:farcaller/nix-kube-generators";
    setup-secrets = {
      url = "github:andsens/nixos-setup-secrets";
      inputs.systems.follows = "systems";
      inputs.nixpkgs.follows = "nixpkgs";
      inputs.flake-parts.follows = "flake-parts";
      inputs.docs.follows = "docs";
    };
    homelab-shared = {
      url = "github:nixos-homelab/shared";
      inputs.systems.follows = "systems";
      inputs.nixpkgs.follows = "nixpkgs";
      inputs.flake-parts.follows = "flake-parts";
      inputs.setup-secrets.follows = "setup-secrets";
      inputs.kube-generators.follows = "kube-generators";
      inputs.homelab-monitoring.follows = "homelab-monitoring";
      inputs.import-tree.follows = "import-tree";
      inputs.docs.follows = "docs";
      inputs.homelab-networking.inputs.nixpkgs-mongodb-pin.follows = "nixpkgs-mongodb-pin";
    };
    homelab-monitoring = {
      url = "github:nixos-homelab/monitoring";
      inputs.systems.follows = "systems";
      inputs.nixpkgs.follows = "nixpkgs";
      inputs.flake-parts.follows = "flake-parts";
      inputs.setup-secrets.follows = "setup-secrets";
      inputs.kube-generators.follows = "kube-generators";
      inputs.homelab-shared.follows = "homelab-shared";
      inputs.docs.follows = "docs";
      inputs.import-tree.follows = "import-tree";
    };
    docs = {
      url = "github:andsens/nix-docs";
      inputs.systems.follows = "systems";
      inputs.nixpkgs.follows = "nixpkgs";
      inputs.flake-parts.follows = "flake-parts";
    };
  };
  outputs =
    {
      systems,
      flake-parts,
      nixpkgs,
      ...
    }@inputs:
    flake-parts.lib.mkFlake { inherit inputs; } (
      {
        config,
        self,
        inputs,
        lib,
        ...
      }:
      let
        features = lib.attrValues config.homelab.features;
        # The host files of the README, by feature, and the inputs they import from
        hosts = {
          privacy-vpn = ./nix/hosts/privacy-vpn.nix;
          unifi = ./nix/hosts/unifi.nix;
        };
        hostInputs = inputs // {
          homelab-networking = self;
        };
      in
      {
        imports = [
          ./nix/features.nix
          (inputs.import-tree ./nix/modules)
        ];
        systems = import systems;
        flake.lib.toPorts = import ./nix/lib/to-ports.nix;
        flake.lib.crds = import ./nix/lib/crds.nix { inherit inputs lib; };
        perSystem =
          {
            config,
            pkgs,
            lib,
            ...
          }:
          {
            # One lock node per homelab repo
            checks.flake-lock = inputs.homelab-shared.lib.checks.flakeLock {
              inherit pkgs;
              lockFile = ./flake.lock;
            };
            # The follows that flake-edit derives from the lock
            checks.flake-follows = inputs.homelab-shared.lib.checks.flakeFollows {
              inherit pkgs;
              flake = ./flake.nix;
              lockFile = ./flake.lock;
            };
            # Dead Nix code. Pattern names stay: modules take { config, lib, pkgs, ... } whether they use them or not
            checks.deadnix = pkgs.runCommand "deadnix" { nativeBuildInputs = [ pkgs.deadnix ]; } ''
              deadnix --fail --no-lambda-pattern-names ${self}
              touch $out
            '';
            checks.formatting = pkgs.runCommand "formatting" { nativeBuildInputs = [ pkgs.nixfmt ]; } ''
              find ${self} -name '*.nix' -exec nixfmt --check {} +
              touch $out
            '';
            # Each workload feature evaluates with k3s and the host modules of shared and of the README, and nothing else
            checks.alone = inputs.homelab-shared.lib.checks.alone {
              inherit pkgs;
              inputs = hostInputs;
              features = lib.getAttrs [
                "cilium"
                "client-vpn"
                "external-dns"
                "netutils"
                "privacy-vpn"
                "unifi"
              ] self.nixosModules;
              inherit hosts;
              readme = ./README.md;
            };
            # Addresses from the documentation ranges, keys all zero
            checks.manifests = inputs.homelab-shared.lib.checks.manifests {
              inherit pkgs;
              inputs = hostInputs;
              modules = [
                inputs.homelab-shared.lib.checks.certManagerFixture
                inputs.homelab-shared.nixosModules.homepage
              ]
              ++ features
              ++ lib.attrValues hosts
              ++ [
                # Evaluates the metrics parts of the modules, off without Alloy
                inputs.homelab-monitoring.nixosModules.alloy
                ./nix/tests/config.nix
              ];
            };
            # The workloads of this flake without the providers of what they write for
            checks.without-providers = inputs.homelab-monitoring.lib.providers.check {
              inherit pkgs;
              inputs = hostInputs;
              modules =
                features
                ++ lib.attrValues hosts
                ++ [
                  inputs.homelab-shared.lib.checks.certManagerFixture
                  ./nix/tests/config.nix
                ];
            };
            # The PromQL of this flake's alert rules through promtool
            checks.promql = inputs.homelab-monitoring.lib.alerts.check {
              inherit pkgs;
              inputs = hostInputs;
              modules =
                features
                ++ lib.attrValues hosts
                ++ [
                  inputs.homelab-shared.lib.checks.certManagerFixture
                  ./nix/tests/config.nix
                ];
            };
            # The dashboards of this flake's workloads against the JSON schemas of the Grafana Foundation SDK
            checks.dashboards = inputs.homelab-monitoring.lib.grafana.check {
              inherit pkgs;
              inputs = hostInputs;
              modules =
                features
                ++ lib.attrValues hosts
                ++ [
                  inputs.homelab-shared.lib.checks.certManagerFixture
                  ./nix/tests/config.nix
                ];
            };
            # The parsers of this flake's workloads on their examples, through the pinned Alloy and Loki
            checks.logs = inputs.homelab-monitoring.lib.logs.check {
              inherit pkgs;
              inputs = hostInputs;
              modules =
                features
                ++ lib.attrValues hosts
                ++ [
                  inputs.homelab-shared.lib.checks.certManagerFixture
                  ./nix/tests/config.nix
                ];
            };
            # The VM tests, under the NixOS test driver (needs KVM): `nix build .#nixosTests.<name>`. They stay out of the
            # checks, so a plain `nix flake check` takes minutes; CI runs both
            # The cluster on one node, with a LAN host beside it
            legacyPackages.nixosTests.cluster = import ./nix/tests/cluster.nix {
              inherit features inputs pkgs;
            };
            # That the VM tests evaluate, without building or running them
            checks.nixos-tests = pkgs.writeText "nixos-tests" (
              lib.concatMapStringsSep "\n" (test: builtins.unsafeDiscardOutputDependency test.drvPath) (
                lib.attrValues config.legacyPackages.nixosTests
              )
            );
            packages = {
              options-docs = inputs.docs.lib.docs.options {
                inherit pkgs;
                modules = features;
                repoPath = toString self;
                repoLinkPrefix = "https://github.com/nixos-homelab/networking/blob/main";
                prefixGroups = {
                  cilium = [ "homelab.cilium" ];
                  client-vpn = [ "homelab.client-vpn" ];
                  external-dns = [ "homelab.external-dns" ];
                  netutils = [ "homelab.netutils" ];
                  privacy-vpn = [ "homelab.privacy-vpn" ];
                  unifi = [ "homelab.unifi" ];
                  homepage = [ "homelab.homepage.sections" ];
                };
              };
              manual-docs = inputs.docs.lib.mkdocs.manual {
                inherit pkgs;
                rootDoc = ./README.md;
                pathMap = {
                  cilium = ./nix/modules/cilium/README.md;
                };
              };
            };
          };
      }
    );
}
