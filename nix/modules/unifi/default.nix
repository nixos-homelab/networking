{ config, inputs, ... }:
let
  inherit (config.homelab.features) homepage;
in
{
  homelab.features.unifi =
    {
      lib,
      pkgs,
      config,
      ...
    }:
    let
      # See https://github.com/NixOS/nixpkgs/blob/597283ad8aa0b331c788e97c4c262d58877074ef/nixos/modules/services/networking/unifi.nix
      ccfg = config.homelab.cluster;
      cfg = config.homelab.unifi;
      hllib = inputs.homelab-shared.lib;
      jrePkg = pkgs.jdk25_headless;
      mongodb-7_0 =
        (import inputs.nixpkgs-mongodb-pin {
          system = pkgs.stdenv.hostPlatform.system;
          inherit (config.nixpkgs) config;
        }).mongodb-7_0;
      unifiPkg = pkgs.stdenvNoCC.mkDerivation {
        name = "mk-unifi-home";
        dontUnpack = true;
        installPhase = ''
          runHook preInstall
          mkdir $out
          cp -r ${pkgs.unifi}/* $out/
          ln -s "${mongodb-7_0}/bin" $out/bin
          ln -s /var/lib/unifi/data $out/data
          ln -s /var/lib/unifi/logs $out/logs
          ln -s /var/lib/unifi/run $out/run
          runHook postInstall
        '';
      };
      run = pkgs.writeShellScriptBin "unifi" ''
        exec "${jrePkg}/bin/java" \
        --add-opens=java.base/java.lang=ALL-UNNAMED \
        --add-opens=java.base/java.time=ALL-UNNAMED \
        --add-opens=java.base/sun.security.util=ALL-UNNAMED \
        --add-opens=java.base/java.io=ALL-UNNAMED \
        --add-opens=java.rmi/sun.rmi.transport=ALL-UNNAMED \
        -jar "${unifiPkg}/lib/ace.jar" "$@"
      '';
      image = pkgs.dockerTools.buildLayeredImage {
        name = "cluster.local/unifi";
        contents = [
          pkgs.bash
          mongodb-7_0
          run
        ]
        ++ lib.optionals cfg.debug ccfg.debugTools;
        config.Entrypoint = [
          (lib.getExe pkgs.tini)
          (lib.getExe run)
          "--"
        ];
        config.Cmd = [ "start" ];
      };
    in
    {
      imports = [
        inputs.homelab-shared.nixosModules.cluster
        inputs.setup-secrets.nixosModules.default
        homepage
        inputs.homelab-monitoring.nixosModules.alloy-contract
        inputs.homelab-monitoring.nixosModules.grafana-contract
        inputs.homelab-shared.nixosModules.cert-manager
        inputs.homelab-shared.nixosModules.homepage-contract
      ];
      options.homelab.unifi = {
        enable = lib.mkEnableOption "UniFi Controller" // {
          default = true;
        };
        debug = lib.mkEnableOption "debug mode";
      };
      config = lib.mkIf cfg.enable {
        # The image is a gzipped tarball, so its contents aren't references of the system. Without this, a GC removes
        # mongodb (unfree, so never substituted) and the next image change rebuilds it from source
        system.extraDependencies = [ mongodb-7_0 ];
        homelab.cluster.images = [ image ];
        homelab.cluster.backup.volumes.unifi.unifi = [ "/backup" ];
        setup-secrets = {
          sources = {
            UNIFI_USERNAME = hllib.setup-secrets.kubeSecretSource pkgs {
              description = "Unifi username (readonly)";
              namespace = "unifi";
              name = "unifi-credentials";
              field = "username";
            };
            UNIFI_PASSWORD = hllib.setup-secrets.kubeSecretSource pkgs {
              description = "Unifi password (readonly)";
              namespace = "unifi";
              name = "unifi-credentials";
              field = "password";
            };
          };
          destinations = [
            (hllib.setup-secrets.kubeSecretDestination pkgs {
              logPrefix = "Unifi credentials";
              namespace = "unifi";
              name = "unifi-credentials";
              data = {
                username = "UNIFI_USERNAME";
                password = "UNIFI_PASSWORD";
              };
            })
          ];
        };
        homelab.kubernetes.submodules.instances.unifi = {
          submodule = "workload";
          args = {
            allowEgress = [
              "local-lan"
              "internet"
            ];
            dataPath = "/var/lib/unifi/data";
            ports =
              let
                lanPort = containerPort: {
                  inherit containerPort;
                  from = [ "local-lan" ];
                };
              in
              {
                # Pods reach the web UI only; the devices on the LAN the rest
                web = lanPort 8443 // {
                  from = [
                    "pods"
                    "local-lan"
                  ];
                };
                inform = lanPort 8080;
                portalredir = lanPort 8880;
                portalredir-tls = lanPort 8843;
                speed-test = lanPort 6789;
                stun = lanPort 3478 // {
                  protocol = "UDP";
                };
                discovery = lanPort 10001 // {
                  protocol = "UDP";
                };
              };
            container = {
              image = "${image.imageName}:${image.imageTag}";
              imagePullPolicy = "Never";
              workingDir = "/var/lib/unifi";
              volumeMounts = {
                "/var/lib/unifi/logs" = {
                  name = "data";
                  subPath = "logs";
                };
                "/var/lib/unifi/run" = {
                  name = "tmp";
                  subPath = "run";
                };
                "/tmp" = {
                  name = "tmp";
                  subPath = "tmp";
                };
              };
            };
          };
          config.kubernetes.resources = {
            certificates.unifi = {
              metadata.labels."app.kubernetes.io/name" = "unifi";
              spec = {
                secretName = "unifi-tls";
                commonName = "unifi.${config.homelab.workloads.domain}";
                dnsNames = [ "unifi.${config.homelab.workloads.domain}" ];
                issuerRef = {
                  group = "cert-manager.io";
                  kind = "ClusterIssuer";
                  name = config.homelab.workloads.acmeProvider;
                };
              };
            };
            deployments.unifi.spec.template.spec = {
              initContainers.ln-keystore = {
                image = "${image.imageName}:${image.imageTag}";
                imagePullPolicy = "Never";
                command = [
                  "/bin/bash"
                  "-c"
                ];
                args = [
                  ''
                    mkdir -p /var/lib/unifi/data/db
                    unifi import_key_cert /tls/tls.key /tls/tls.crt
                  ''
                ];
                securityContext.readOnlyRootFilesystem = true;
                volumeMounts = {
                  "/var/lib/unifi/data".name = "data";
                  "/tls".name = "tls";
                  "/var/lib/unifi/logs" = {
                    name = "data";
                    subPath = "logs";
                  };
                  "/var/lib/unifi/run" = {
                    name = "tmp";
                    subPath = "run";
                  };
                  "/tmp" = {
                    name = "tmp";
                    subPath = "tmp";
                  };
                };
              };
              volumes = {
                tmp.emptyDir = { };
                tls.secret.secretName = "unifi-tls";
              };
            };
            services.unifi = {
              metadata = {
                annotations = {
                  "external-dns.alpha.kubernetes.io/hostname" = "unifi.${config.homelab.workloads.domain}";
                };
              };
              spec = {
                type = "LoadBalancer";
                ipFamilies = lib.optional ccfg.enableIPv4 "IPv4" ++ lib.optional ccfg.enableIPv6 "IPv6";
                ipFamilyPolicy = lib.mkIf (ccfg.enableIPv4 && ccfg.enableIPv6) "RequireDualStack";
                ports.web = {
                  port = lib.mkForce 443;
                  targetPort = 8443;
                };
              };
            };
          };
        };
      };
    };
}
