{
  homelab.features.unifi =
    {
      lib,
      config,
      ...
    }:
    {
      config = lib.mkIf config.homelab.unifi.enable {
        homelab.homepage = {
          widgets.unifi_console = {
            enable = lib.mkDefault true;
            settings = {
              type = "unifi_console";
              url = "https://unifi.unifi";
              username = "{{HOMEPAGE_VAR_UNIFI_USERNAME}}";
              password = "{{HOMEPAGE_VAR_UNIFI_PASSWORD}}";
            };
            egress = [ "unifi" ];
            secrets.unifi-credentials = {
              label = "Unifi credentials";
              data = {
                HOMEPAGE_VAR_UNIFI_USERNAME = "UNIFI_USERNAME";
                HOMEPAGE_VAR_UNIFI_PASSWORD = "UNIFI_PASSWORD";
              };
            };
          };
          sections.Networking.enable = lib.mkDefault true;
          services.Networking.UniFi = {
            enable = lib.mkDefault true;
            icon = "unifi.png";
            href = "https://unifi.${config.homelab.workloads.domain}";
            description = "UniFi Controller";
          };
        };
      };
    };
}
