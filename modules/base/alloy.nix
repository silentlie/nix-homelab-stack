{ config, lib, pkgs, ... }:
{
  # Docker 29's containerd store lacks the layerdb expected by bundled cAdvisor.
  systemd.tmpfiles.rules = [ "d /run/obs-metrics 0755 root root -" ];
  systemd.services.obs-container-metrics = {
    after = [ "docker.service" ];
    path = [ pkgs.docker pkgs.gawk pkgs.coreutils pkgs.findutils ];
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
  systemd.services.obs-infra-metrics = lib.mkIf (config.networking.hostName == "infra") {
    after = [ "docker.service" ];
    path = with pkgs; [ docker gawk coreutils openssl jq ];
    serviceConfig = { Type = "oneshot"; TimeoutStartSec = "45s"; };
    script = builtins.readFile ./infra-metrics.sh;
  };
  systemd.timers.obs-infra-metrics = lib.mkIf (config.networking.hostName == "infra") {
    wantedBy = [ "timers.target" ];
    timerConfig = {
      OnBootSec = "30s";
      OnUnitActiveSec = "30s";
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
