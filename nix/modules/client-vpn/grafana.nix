# Client VPN's rows of the Workload dashboard, shown for its namespace
# Its namespace counts toward the `network` area of the Home dashboard, whose CPU, memory and traffic graphs sum the
# containers by area
{ inputs, ... }:
{
  homelab.features.client-vpn =
    { config, lib, ... }:
    let
      g = inputs.homelab-monitoring.lib.grafana;
      cfg = config.homelab.client-vpn;
      j = ''namespace="client-vpn"'';
    in
    {
      options.homelab.client-vpn.grafana.enable = lib.mkOption {
        description = "Whether the Workload dashboard has Client VPN's rows.";
        type = lib.types.bool;
        default =
          config.homelab.client-vpn.enable
          && config.homelab.client-vpn.metrics.enable
          && config.homelab.alloy.present
          && config.homelab.grafana.present;
        defaultText = lib.literalExpression ''
          config.homelab.client-vpn.enable && config.homelab.client-vpn.metrics.enable && config.homelab.alloy.present && config.homelab.grafana.present
        '';
      };
      config = lib.mkMerge [
        {
          homelab.grafana.home.areas.network = {
            color = "#ff9830";
            namespaces = lib.mkIf config.homelab.client-vpn.enable [ "client-vpn" ];
          };
        }
        (lib.mkIf cfg.grafana.enable {
          homelab.grafana.drilldown.rows.client-vpn = {
            workload = "client-vpn";
            row = g.row { title = "Client VPN"; } (
              g.autoGrid { columns = 2; } [
                (g.table {
                  title = "Last handshake";
                  unit = "dateTimeFromNow";
                  queries = [
                    (g.prom "max by (friendly_name, allowed_ips) (wireguard_latest_handshake_seconds{${j}}) * 1000" {
                      instant = true;
                      legend = "{{friendly_name}}";
                    })
                  ];
                  transformations = [
                    {
                      id = "organize";
                      options.excludeByName = {
                        Time = true;
                        public_key = true;
                      };
                    }
                  ];
                })
                (g.timeseries {
                  title = "Traffic per peer";
                  unit = "bps";
                  description = "Received from the peer above the line, sent to it below";
                  queries = [
                    (g.prom "sum by (friendly_name) (rate(wireguard_received_bytes_total{${j}}[$__rate_interval])) * 8"
                      {
                        legend = "{{friendly_name}} in";
                      }
                    )
                    (g.prom "-sum by (friendly_name) (rate(wireguard_sent_bytes_total{${j}}[$__rate_interval])) * 8" {
                      legend = "{{friendly_name}} out";
                    })
                  ];
                })
              ]
            );
          };
        })
      ];
    };
}
