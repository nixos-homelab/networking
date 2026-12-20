{ inputs, ... }:
{
  homelab.features.external-dns =
    {
      lib,
      pkgs,
      config,
      ...
    }:
    let
      cfg = config.homelab.external-dns;
      ccfg = config.homelab.cluster;
      values = lib.mapAttrs (_: value: { inherit value; });
      kubelib = inputs.kube-generators.lib { inherit pkgs; };
      dnsendpointCrd = pkgs.fetchurl {
        url = "https://raw.githubusercontent.com/kubernetes-sigs/external-dns/refs/tags/v0.20.0/charts/external-dns/crds/dnsendpoints.externaldns.k8s.io.yaml";
        hash = "sha256-lvQ4PVUKBNfHizMS7cbg+dq5d32Blf9M/cdqDKlYe74=";
      };
      external-dns = pkgs.buildGo126Module rec {
        name = "external-dns";
        version = "v0.21.0";
        meta.mainProgram = "external-dns";
        src = pkgs.fetchFromGitHub {
          owner = "kubernetes-sigs";
          repo = name;
          tag = version;
          hash = "sha256-oqEMIfq7wh3tPjO6ZZ9gwgEE6TwSWaP3GiUwhybo2B4=";
        };
        proxyVendor = true;
        vendorHash = "sha256-YFRYlo0WEfLG+A+bnQWUdFiJwclmLh9c8jCTKjDmPK8=";
        subPackages = [ "." ]; # The rest are code generators
        ldflags = [
          "-s"
          "-w"
        ];

        doCheck = false; # Tests require kubebuilder running through `make test`
      };
      externalDNSImage = pkgs.dockerTools.buildImage {
        name = "cluster.local/${external-dns.name}";
        copyToRoot = [ external-dns ] ++ lib.optionals cfg.debug ccfg.debugTools;
        config.User = "65534:65534";
        config.Entrypoint = [
          (pkgs.lib.getExe external-dns)
        ];
      };
      webhook = pkgs.buildGo126Module rec {
        name = "external-dns-libdns-webhook";
        version = "0.4.0";
        meta.mainProgram = "external-dns-libdns-webhook";
        src = pkgs.fetchFromGitHub {
          owner = "orbit-online";
          repo = name;
          rev = "1d119f3d687c18fcccd5fe34793024992aa89510";
          hash = "sha256-pxu16Ri1agvhbBiog+lCvTlN2SbnaMQZ+YCJXR63Oo0=";
        };
        proxyVendor = true;
        vendorHash = "sha256-gcRQRHOjFpT64Qm95FbwnF3jDdzigiiCsMlWu7ooeZw=";
        ldflags = [
          "-s"
          "-w"
        ];
      };
      webhookImage = pkgs.dockerTools.buildImage {
        name = "cluster.local/${webhook.name}";
        copyToRoot = [
          webhook
          pkgs.cacert
        ]
        ++ lib.optionals cfg.debug ccfg.debugTools;
        config.User = "1001:1001";
        config.Entrypoint = [
          (pkgs.lib.getExe webhook)
        ];
      };
    in
    {
      imports = [
        inputs.homelab-shared.nixosModules.cluster
        inputs.homelab-monitoring.nixosModules.alloy-contract
        inputs.homelab-monitoring.nixosModules.grafana-contract
      ];
      options.homelab.external-dns = {
        enable = lib.mkEnableOption "external-dns" // {
          default = true;
        };
        debug = lib.mkEnableOption "debug mode";
      };
      config = lib.mkIf cfg.enable {
        homelab.cluster.images = [
          externalDNSImage
          webhookImage
        ];
        homelab.cluster.manifests.dnsendpoint.source = dnsendpointCrd;
        # DNSEndpoint, typed from the CRD installed above
        homelab.kubernetes.kubernetes.customTypes = lib.concatMap inputs.homelab-shared.lib.crd2types.customTypes (
          kubelib.fromYAML (builtins.readFile dnsendpointCrd)
        );
        homelab.kubernetes.submodules.instances.external-dns = {
          submodule = "deployment";
          args = {
            allowEgress = [
              "apiserver"
              "internet"
            ];
            ports.metrics = 7979;
            container = {
              image = "${externalDNSImage.buildArgs.name}:${externalDNSImage.imageTag}";
              securityContext = {
                runAsGroup = 65534;
                runAsUser = 65534;
              };
              env = values {
                EXTERNAL_DNS_SOURCE = ''
                  crd
                  service
                  ingress
                  gateway-httproute
                  gateway-tlsroute
                  gateway-grpcroute
                '';
                EXTERNAL_DNS_MANAGED_RECORD_TYPES = ''
                  A
                  AAAA
                  CNAME
                  MX
                '';
                EXTERNAL_DNS_EVENTS_EMIT = ''
                  RecordReady
                  RecordDeleted
                  RecordError
                '';
                EXTERNAL_DNS_TXT_PREFIX = "edns-%{record_type}.";
                EXTERNAL_DNS_TXT_OWNER_ID = "homelab";
                EXTERNAL_DNS_EVENTS = "1";
                EXTERNAL_DNS_INTERVAL = "5m";
                EXTERNAL_DNS_PROVIDER = "webhook";
                EXTERNAL_DNS_MIN_TTL = "300s";
              };
              livenessProbe.httpGet = {
                path = "/healthz";
                port = "metrics";
              };
              readinessProbe.httpGet = {
                path = "/healthz";
                port = "metrics";
              };
            };
          };
          # In the manifest with the Deployment, as `external-dns-static` came before it (see cert-manager)
          config.kubernetes.api.resources = inputs.homelab-shared.lib.k8s.toResources (
            kubelib.fromYAML (builtins.readFile ./external-dns.yaml)
          );
          config.kubernetes.resources.deployments.external-dns.spec.template.spec = {
            serviceAccountName = "external-dns";
            containers = {
              external-dns-node-source = {
                image = "${externalDNSImage.buildArgs.name}:${externalDNSImage.imageTag}";
                securityContext = {
                  runAsGroup = 65534;
                  runAsUser = 65534;
                  allowPrivilegeEscalation = false;
                  readOnlyRootFilesystem = true;
                  capabilities.add = [ "NET_BIND_SERVICE" ];
                  capabilities.drop = [ "ALL" ];
                };
                env = values {
                  EXTERNAL_DNS_METRICS_ADDRESS = ":7980";
                  EXTERNAL_DNS_FQDN_TEMPLATE = "{{ .Name }}.${config.homelab.workloads.domain}";
                  EXTERNAL_DNS_SOURCE = "node";
                  EXTERNAL_DNS_EXPOSE_INTERNAL_IPV6 = "1";
                  EXTERNAL_DNS_EVENTS_EMIT = ''
                    RecordReady
                    RecordDeleted
                    RecordError
                  '';
                  EXTERNAL_DNS_TXT_PREFIX = "edns-%{record_type}.";
                  EXTERNAL_DNS_TXT_OWNER_ID = "homelab-node-source";
                  EXTERNAL_DNS_EVENTS = "1";
                  EXTERNAL_DNS_INTERVAL = "5m";
                  EXTERNAL_DNS_PROVIDER = "webhook";
                  EXTERNAL_DNS_MIN_TTL = "300s";
                };
                ports.metrics-node.containerPort = 7980;
                livenessProbe.httpGet = {
                  path = "/healthz";
                  port = "metrics-node";
                };
                readinessProbe.httpGet = {
                  path = "/healthz";
                  port = "metrics-node";
                };
              };
              external-dns-libdns-webhook = {
                image = "${webhookImage.buildArgs.name}:${webhookImage.imageTag}";
                imagePullPolicy = "Never";
                securityContext = {
                  runAsGroup = 65534;
                  runAsUser = 65534;
                  allowPrivilegeEscalation = false;
                  readOnlyRootFilesystem = true;
                  capabilities.add = [ "NET_BIND_SERVICE" ];
                  capabilities.drop = [ "ALL" ];
                };
                env = values {
                  LIBDNS_PROVIDER_ZONES = config.homelab.workloads.domain;
                  LIBDNS_WEBHOOK_LISTEN = ":8888";
                };
                ports.api.containerPort = 8888;
                livenessProbe.httpGet = {
                  path = "/healthz";
                  port = 8888;
                };
                readinessProbe.httpGet = {
                  path = "/healthz";
                  port = 8888;
                };
              };
            };
          };
        };
      };
    };
}
