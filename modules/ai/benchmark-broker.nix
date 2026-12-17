{ pkgs, ... }:

let
  checkout = "/home/admin/local-llm-lab";
  workspace = "/home/admin/ai-lab";
  runnerUser = "llm-runner";
in
{
  # The broker uses the runner's existing primary group for one Unix socket.
  # No additional supplementary group is granted to the runner.
  systemd.services.llm-lab-broker = {
    description = "Restricted Local LLM benchmark execution broker";
    wantedBy = [ "multi-user.target" ];
    after = [ "network-online.target" "remote-fs.target" "docker.service" "dbus.service" ];
    wants = [ "network-online.target" ];
    requiresMountsFor = [ "/mnt/models" ];

    path = with pkgs; [
      python3
      curl
      git
      util-linux
      numactl
      coreutils
      findutils
      gnugrep
    ];

    environment = {
      HOME = "/home/admin";
      PYTHONPATH = "${checkout}/src";
      PYTHONDONTWRITEBYTECODE = "1";
    };

    serviceConfig = {
      Type = "simple";
      User = "admin";
      Group = runnerUser;
      UMask = "0027";
      WorkingDirectory = checkout;
      ExecStart = "${pkgs.python3}/bin/python -m llm_lab.broker --serve --root ${checkout} --socket /run/llm-lab-broker/control.sock --state /var/lib/llm-lab-broker --attestation /etc/llm-lab/host-pinning-profile --allowed-user ${runnerUser} --socket-group ${runnerUser}";

      RuntimeDirectory = "llm-lab-broker";
      RuntimeDirectoryMode = "0750";
      StateDirectory = "llm-lab-broker";
      StateDirectoryMode = "0700";

      Restart = "on-failure";
      RestartSec = "5s";
      TimeoutStopSec = "30s";
      KillMode = "control-group";

      NoNewPrivileges = true;
      CapabilityBoundingSet = "";
      AmbientCapabilities = "";
      RestrictSUIDSGID = true;
      RestrictNamespaces = true;
      LockPersonality = true;

      PrivateTmp = true;
      PrivateDevices = true;
      ProtectSystem = "strict";
      ProtectHome = "tmpfs";
      ProtectProc = "invisible";
      ProtectKernelTunables = true;
      ProtectKernelModules = true;
      ProtectKernelLogs = true;
      ProtectControlGroups = true;
      ProtectClock = true;
      ProtectHostname = true;

      # Only the trusted checkout and AI lab workspace are visible below
      # /home/admin. The checkout is read-only; workspace writes are narrowed
      # to the results and registry subtrees.
      BindReadOnlyPaths = [ checkout ];
      BindPaths = [ workspace ];
      ReadOnlyPaths = [ workspace "/mnt/models" ];
      ReadWritePaths = [
        "${workspace}/results/lab"
        "${workspace}/results/lab-cache"
        "${workspace}/results/lab-downloads"
        "${workspace}/registry"
        "/mnt/models/gguf"
      ];

      # The executor must reach TrueNAS and Hugging Face, but does not need
      # Docker, Podman, or the system D-Bus control sockets.
      InaccessiblePaths = [
        "/run/docker.sock"
        "/run/dbus"
        "/nix/var/nix/daemon-socket"
        "-/run/podman"
      ];
      RestrictAddressFamilies = [
        "AF_UNIX"
        "AF_INET"
        "AF_INET6"
        "AF_NETLINK"
      ];
    };
  };

  # The attestation itself is deliberately not managed by Nix or stored in
  # the Nix store. An administrator creates the root-owned profile file only
  # after manually verifying Proxmox vCPU pinning and NUMA memory binding.
  systemd.tmpfiles.rules = [
    "d /etc/llm-lab 0755 root root - -"
    "d /home/admin/ai-lab/results/lab 0750 admin llm-runner - -"
    "d /home/admin/ai-lab/results/lab-cache 0750 admin llm-runner - -"
    "d /home/admin/ai-lab/results/lab-downloads 0750 admin llm-runner - -"
    "d /home/admin/ai-lab/registry 0750 admin llm-runner - -"
  ];
}
