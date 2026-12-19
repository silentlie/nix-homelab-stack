{ pkgs, ... }:
{
  users.groups.lab-telemetry = {};
  users.users.lab-telemetry = {
    isSystemUser = true;
    group = "lab-telemetry";
  };
  systemd.services.lab-telemetry = {
    wantedBy = [ "multi-user.target" ];
    after = [ "network-online.target" ];
    wants = [ "network-online.target" ];
    unitConfig.ConditionPathExists = "/var/lib/secrets/lab-sensor-ssh";
    serviceConfig = {
      User = "lab-telemetry";
      Group = "lab-telemetry";
      RuntimeDirectory = "lab-telemetry";
      RuntimeDirectoryMode = "0750";
      LoadCredential = "identity:/var/lib/secrets/lab-sensor-ssh";
      Restart = "always";
      RestartSec = "5s";
      UMask = "0027";
      NoNewPrivileges = true;
      PrivateTmp = true;
      PrivateDevices = true;
      ProtectSystem = "strict";
      ProtectHome = true;
      CapabilityBoundingSet = "";
      RestrictAddressFamilies = [ "AF_UNIX" "AF_INET" ];
    };
    script = ''
      set -eo pipefail
      ${pkgs.openssh}/bin/ssh -4 -T -F /dev/null -o BatchMode=yes -o IdentitiesOnly=yes \
        -o StrictHostKeyChecking=yes -o GlobalKnownHostsFile=/dev/null \
        -o UserKnownHostsFile=/etc/llm-lab/sensor_known_hosts \
        -o ConnectTimeout=5 -o ServerAliveInterval=3 -o ServerAliveCountMax=2 \
        -i "$CREDENTIALS_DIRECTORY/identity" lab-sensor@192.168.1.10 sample \
        | ${pkgs.python3}/bin/python -I ${./receive.py}
    '';
  };
}
