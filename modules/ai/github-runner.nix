{ lib, pkgs, ... }:

let
  runnerUser = "llm-runner";
in
{
  # The GitHub runner is deliberately unprivileged. It has no wheel, docker,
  # or other supplementary groups.
  users.groups.${runnerUser} = { };

  users.users.${runnerUser} = {
    isSystemUser = true;
    group = runnerUser;
    description = "Restricted GitHub Actions runner for local-llm-lab";
    home = "/var/lib/llm-runner";
    createHome = true;
  };

  # The runner sees only a read-only view of the existing benchmark workspace.
  # ProtectHome remains enabled by the upstream NixOS GitHub runner module.
  systemd.tmpfiles.rules = [
    "d /var/lib/secrets 0700 root root - -"
    "d /var/lib/llm-lab 0750 root ${runnerUser} - -"
    "d /var/lib/llm-lab/ai-lab 0750 root ${runnerUser} - -"
  ];

  services.github-runners.ai-lab = {
    enable = true;
    url = "https://github.com/silentlie/local-llm-lab";
    name = "ai-llm-lab";
    tokenFile = "/var/lib/secrets/github-runner-token";

    extraLabels = [
      "ai-lab"
      "nixos"
    ];

    user = runnerUser;
    group = runnerUser;

    extraPackages = with pkgs; [
      python3
      jq
      findutils
      procps
    ];

    serviceOverrides = {
      # Expose the existing benchmark state without exposing /home/admin.
      # The bind mount is read-only and lives outside the protected /home tree.
      ProtectHome = "tmpfs";
      ProtectSystem = "strict";
      BindReadOnlyPaths = [
        "/home/admin/ai-lab:/var/lib/llm-lab/ai-lab"
      ];

      # Do not expose the hard-mounted model share to workflow code. The
      # status command reads local download logs only.
      InaccessiblePaths = [
        "/mnt/models"
      ];

      # Keep the control-plane runner responsive.
      CPUWeight = 10;
      IOWeight = 10;
      RestartSec = "15s";
      TimeoutStopSec = "60s";
    };
  };

  # Override the upstream persistent-runner default (Restart=no). Keep this
  # policy outside serviceOverrides so the NixOS option priority is explicit.
  systemd.services.github-runner-ai-lab.serviceConfig.Restart =
    lib.mkForce "on-abnormal";

  # Do not start a broken runner before its one-time registration token exists.
  # The token is provisioned manually outside the Nix store.
  systemd.services.github-runner-ai-lab.unitConfig.ConditionPathExists =
    "/var/lib/secrets/github-runner-token";
}
