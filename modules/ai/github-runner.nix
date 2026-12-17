{ lib, pkgs, runnerPkgs, ... }:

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

  # The full AI lab workspace is intentionally exposed to this trusted runner,
  # but only through a read-only bind mount. Unix ownership, mode bits and ACLs
  # continue to apply; this does not grant access to admin-only files.
  # ProtectHome masks all other paths under /home, including /home/admin.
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

    # Use the separately pinned runner package. The NixOS host's primary
    # Nixpkgs input remains unchanged for every other host.
    package = runnerPkgs.github-runner;

    # Runner 2.339.1 packages Node 24 only. The NixOS module's older default
    # includes Node 20, which is rejected by this package's assertion.
    nodeRuntimes = [ "node24" ];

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
      # Expose the entire workspace, including source, results, caches and
      # registry data, as read-only. No other part of /home is exposed.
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
