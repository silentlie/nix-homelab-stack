{ pkgs, ... }:

let
  checkout = "/home/admin/local-llm-lab";
  workspace = "/home/admin/ai-lab";
  runnerUser = "llm-runner";
in
{
  imports = [ ./telemetry ./gpu.nix ];

  # Keep checkout writes and the read-only GitHub deploy key out of the executor.
  systemd.sockets.llm-lab-update = {
    wantedBy = [ "sockets.target" ];
    socketConfig = {
      ListenStream = "/run/llm-lab-update.sock";
      SocketUser = "admin";
      SocketMode = "0600";
      Accept = true;
      MaxConnections = 1;
    };
  };
  systemd.services."llm-lab-update@" = {
    path = [ pkgs.git pkgs.openssh ];
    environment = {
      GIT_CONFIG_NOSYSTEM = "1";
      GIT_CONFIG_GLOBAL = "/dev/null";
      GIT_TERMINAL_PROMPT = "0";
    };
    serviceConfig = {
      User = "admin";
      WorkingDirectory = checkout;
      ExecStart = "${pkgs.python3}/bin/python -I ${./update-benchmark.py}";
      LoadCredential = "deploy:/var/lib/secrets/llm-lab-deploy";
      StandardInput = "socket";
      StandardOutput = "socket";
      StandardError = "journal";
      RuntimeMaxSec = "80s";
      UMask = "0077";
      NoNewPrivileges = true;
      PrivateTmp = true;
      PrivateDevices = true;
      ProtectSystem = "strict";
      ProtectHome = "tmpfs";
      BindPaths = [ checkout "${workspace}/lab.lock" ];
      ReadWritePaths = [ checkout "${workspace}/lab.lock" ];
      InaccessiblePaths = [ "/mnt/models" "-/run/docker.sock" "-/run/dbus" ];
      CapabilityBoundingSet = "";
    };
  };

  # The broker socket uses the runner's existing primary group. The executor
  # keeps admin's normal "users" group for NFS file ownership and adds the
  # runner group only to itself so it can chown the socket.
  systemd.services.llm-lab-broker = {
    description = "Restricted Local LLM benchmark execution broker";
    wantedBy = [ "multi-user.target" ];
    after = [ "network-online.target" "remote-fs.target" "docker.service" "dbus.service" "nix-daemon.service" ];
    wants = [ "network-online.target" ];
    unitConfig.RequiresMountsFor = "/mnt/models";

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
      Group = "users";
      SupplementaryGroups = [ runnerUser "lab-telemetry" "lab-diagnostics" ];
      UMask = "0027";
      WorkingDirectory = checkout;
      ExecStart = "${pkgs.python3}/bin/python -m llm_lab.broker --serve --root ${checkout} --socket /run/llm-lab-broker/control.sock --state /var/lib/llm-lab-broker --attestation /etc/llm-lab/host-pinning-profile --allowed-user ${runnerUser} --socket-group ${runnerUser}";

      RuntimeDirectory = "llm-lab-broker";
      RuntimeDirectoryMode = "0711";
      StateDirectory = "llm-lab-broker";
      StateDirectoryMode = "0700";

      Restart = "always"; # reload after update or cancellation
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
      ProtectKernelTunables = true;
      ProtectKernelModules = true;
      ProtectKernelLogs = true;
      ProtectControlGroups = true;
      ProtectClock = true;
      ProtectHostname = true;

      # Only the trusted checkout and AI lab workspace are visible below
      # /home/admin. The checkout is read-only; workspace writes are narrowed
      # to the results and registry subtrees plus the shared CLI lock file.
      BindReadOnlyPaths = [ checkout ];
      BindPaths = [ workspace ];
      ReadOnlyPaths = [ workspace ];
      ReadWritePaths = [
        "${workspace}/results/lab"
        "${workspace}/results/lab-cache"
        "${workspace}/results/lab-downloads"
        "${workspace}/registry"
        # CLI acquires the same lock as direct administrative executions.
        "${workspace}/lab.lock"
        "/mnt/models/gguf"
      ];

      # The executor must reach TrueNAS and Hugging Face, but does not need
      # Docker, system D-Bus, or Nix daemon control sockets.
      InaccessiblePaths = [
        "/run/docker.sock"
        "/run/dbus"
        "/nix/var/nix/daemon-socket"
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
    "d /home/admin/ai-lab/results/lab 0750 admin users - -"
    "d /home/admin/ai-lab/results/lab-cache 0750 admin users - -"
    "d /home/admin/ai-lab/results/lab-downloads 0750 admin users - -"
    "d /home/admin/ai-lab/registry 0750 admin users - -"
    "f /home/admin/ai-lab/lab.lock 0640 admin users - -"
  ];
}
