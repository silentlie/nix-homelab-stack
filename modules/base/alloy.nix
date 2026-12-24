{ pkgs, ... }:
{
  # Docker 29's containerd store lacks the layerdb expected by bundled cAdvisor.
  systemd.tmpfiles.rules = [ "d /run/obs-metrics 0755 root root -" ];
  systemd.services.obs-container-metrics = {
    after = [ "docker.service" ];
    path = [ pkgs.docker pkgs.gawk pkgs.coreutils ];
    serviceConfig.Type = "oneshot";
    script = builtins.readFile ./container-metrics.sh;
  };
  systemd.timers.obs-container-metrics = {
    wantedBy = [ "timers.target" ];
    timerConfig = {
      OnBootSec = "15s";
      OnUnitActiveSec = "15s";
      AccuracySec = "1s";
    };
  };
  services.alloy.enable = true;
  environment.etc."alloy/config.alloy".source = ./config.alloy;
  systemd.services.alloy = {
    after = [ "docker.service" ];
    serviceConfig.SupplementaryGroups = [ "docker" ];
  };
}
