# The external-dns module's namespace in the `network` area of the Home dashboard, whose CPU, memory and traffic graphs
# sum the containers by area
{
  homelab.features.external-dns =
    { config, lib, ... }:
    {
      config.homelab.grafana.home.areas.network = {
        color = "#ff9830";
        namespaces = lib.mkIf config.homelab.external-dns.enable [ "external-dns" ];
      };
    };
}
