{
  description = "NixOS Homelab Networking Workloads";
  inputs = {
    systems.url = "github:nix-systems/default-linux";
    nixpkgs.url = "github:NixOS/nixpkgs/nixos-26.11";
    nixpkgs-mongodb-pin.url = "github:NixOS/nixpkgs/9b696460ac78b5ccfc17c854d8c976f20456e943";
    flake-parts.url = "github:hercules-ci/flake-parts";
    import-tree.url = "github:denful/import-tree";
    kube-generators.url = "github:farcaller/nix-kube-generators";
    setup-secrets = {
      url = "github:andsens/nixos-setup-secrets";
      inputs.systems.follows = "systems";
      inputs.nixpkgs.follows = "nixpkgs";
      inputs.flake-parts.follows = "flake-parts";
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
      in
      {
        imports = [
          ./nix/features.nix
          (inputs.import-tree ./nix/modules)
        ];
        systems = import systems;
        flake.lib.toPorts = import ./nix/lib/to-ports.nix;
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
            # Dead Nix code. Pattern names stay: modules take { config, lib, pkgs, ... } whether they use them or not
            checks.deadnix = pkgs.runCommand "deadnix" { nativeBuildInputs = [ pkgs.deadnix ]; } ''
              deadnix --fail --no-lambda-pattern-names ${self}
              touch $out
            '';
            # Addresses from the documentation ranges, keys all zero
            checks.manifests = inputs.homelab-shared.lib.checks.manifests {
              inherit pkgs;
              config =
                (inputs.nixpkgs.lib.nixosSystem {
                  modules = [
                    inputs.homelab-shared.nixosModules.k3s
                    inputs.homelab-shared.nixosModules.cert-manager
                    inputs.homelab-shared.nixosModules.homepage
                  ]
                  ++ features
                  ++ [
                    inputs.homelab-monitoring.nixosModules.alloy
                    inputs.homelab-shared.lib.checks.fixture
                    { nixpkgs.hostPlatform = pkgs.stdenv.hostPlatform.system; }
                    ./nix/tests/config.nix
                    {
                      # Dead once homepage of shared is on where it is imported
                      homelab.homepage.enable = true;
                      # Evaluates the metrics parts of the modules, off with Alloy
                      homelab.alloy.enable = true;
                      nixpkgs.config.allowUnfreePredicate =
                        pkg:
                        builtins.elem (lib.getName pkg) [
                          "unifi-controller"
                          "mongodb"
                        ];
                    }
                  ];
                }).config;
            };
            # The workloads of this flake with the contracts of homepage, Alloy, Grafana, Loki and Mimir and none of their
            # implementations; the PostgreSQL and Redis implementations only where a workload asserts on their presence.
            # The manifests as `manifests` checks them, none of the five present, nothing deployed for Alloy to scrape
            checks.without-providers =
              let
                providers = [
                  "alloy"
                  "grafana"
                  "homepage"
                  "loki"
                  "mimir"
                ];
                inherit
                  (inputs.nixpkgs.lib.nixosSystem {
                    modules = [
                      inputs.homelab-shared.nixosModules.k3s
                      inputs.homelab-shared.nixosModules.cert-manager
                    ]
                    ++ features
                      ++ map (p: inputs.homelab-monitoring.nixosModules."${p}-contract") [
                        "alloy"
                        "grafana"
                        "loki"
                        "mimir"
                      ]
                      ++ [
                        inputs.homelab-shared.nixosModules.homepage-contract
                        inputs.homelab-shared.lib.checks.fixture
                        { nixpkgs.hostPlatform = pkgs.stdenv.hostPlatform.system; }
                        ./nix/tests/config.nix
                        {
                          homelab.netutils.enable = true;
                          nixpkgs.config.allowUnfreePredicate =
                            pkg:
                            builtins.elem (lib.getName pkg) [
                              "unifi-controller"
                              "mongodb"
                            ];
                        }
                      ];
                  })
                  config
                  ;
                present = lib.filter (p: config.homelab.${p}.present) providers;
              in
              assert lib.assertMsg (present == [ ]) "Present without an implementation: ${toString present}";
              pkgs.runCommand "without-providers"
                {
                  nativeBuildInputs = [ pkgs.yq-go ];
                  manifests = inputs.homelab-shared.lib.checks.manifests {
                    inherit pkgs config;
                    name = "without-providers";
                  };
                }
                ''
                  # The cert-manager release serves its metrics whether or not anything scrapes them
                  scraped=$(yq e -N '(.items[]? // .)
                    | select(.kind == "ServiceMonitor" or .kind == "PodMonitor"
                      or (.kind == "Service" and ([.spec.ports[]? | select(.name // "" | test("metrics"))] | length > 0))
                      or ([.. | select(tag == "!!map") | select(has("image") and (.name | tag == "!!str"))
                        | select(.name | test("exporter"))] | length > 0))
                    | (.metadata.namespace // "") + "/" + .kind + "/" + .metadata.name' ${config.homelab.cluster.payload}/*.yaml \
                    | grep -v '^cert-manager/' || true)
                  if [[ -n $scraped ]]; then
                    printf "Deployed for Alloy to scrape:\n%s\n" "$scraped" >&2
                    exit 1
                  fi
                  touch $out
                '';
            # The PromQL of this flake's alert rules through promtool, with Grafana on to have them
            checks.promql = inputs.homelab-monitoring.lib.alerts.check {
              inherit pkgs;
              config =
                (inputs.nixpkgs.lib.nixosSystem {
                  modules = [
                    inputs.homelab-shared.nixosModules.k3s
                    inputs.homelab-shared.nixosModules.cert-manager
                  ]
                  ++ features
                    ++ [
                      inputs.homelab-monitoring.nixosModules.alloy
                      inputs.homelab-monitoring.nixosModules.grafana
                      inputs.homelab-shared.lib.checks.fixture
                      { nixpkgs.hostPlatform = pkgs.stdenv.hostPlatform.system; }
                      ./nix/tests/config.nix
                      {
                        homelab.alloy.enable = true;
                        homelab.grafana.enable = true;
                      }
                    ];
                }).config;
            };
            # The parsers of this flake's workloads on their examples, through the pinned Alloy and Loki. Its machine has
            # every module of shared; cert-manager stays on for UniFi
            # Dead once lib.logs.check of monitoring imports only the features of shared it needs: the k8sss line below
            checks.logs = inputs.homelab-monitoring.lib.logs.check {
              inherit pkgs;
              modules = features ++ [
                ./nix/tests/config.nix
                {
                  homelab.k8sss.enable = false;
                  nixpkgs.config.allowUnfreePredicate =
                    pkg:
                    builtins.elem (lib.getName pkg) [
                      "unifi-controller"
                      "mongodb"
                    ];
                }
              ];
            };
            # The VM tests, under the NixOS test driver (needs KVM): `nix build .#nixosTests.<name>`. They stay out of the
            # checks, so a plain `nix flake check` takes minutes; CI runs both
            # The cluster on one node, with a LAN host beside it
            legacyPackages.nixosTests.cluster = import ./nix/tests/cluster.nix { inherit features inputs pkgs; };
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
