{ config, pkgs, ... }:

{
  imports = [
    ./hardware-configuration.nix
    ../../roles/prod.nix
    ../../modules/base/vault-network.nix
    ../../modules/base/vault-runtime.nix
    ../../modules/base/alloy.nix
  ];

  networking.hostName = "obs";

  networking.domain = "home.arpa";
  networking.nameservers = [ "192.168.1.20" "192.168.1.21" ];
  networking.useDHCP = false;

  networking.interfaces.ens18.ipv4.addresses = [{
    address = "192.168.1.30";
    prefixLength = 24;
  }];

  networking.firewall.extraCommands = ''
    iptables -A nixos-fw -s 192.168.1.7 -p tcp --dport 9222 -j nixos-fw-accept
  '';
  systemd.services.truenas-health = {
    wantedBy = [ "multi-user.target" ];
    after = [ "network-online.target" ];
    wants = [ "network-online.target" ];
    serviceConfig = {
      ExecStart = "${pkgs.python3}/bin/python3 ${./truenas.py}";
      Restart = "on-failure";
      RestartSec = 10;
      ProtectSystem = "strict";
      ReadWritePaths = [ "/run/obs-metrics" ];
      ProtectHome = true;
      NoNewPrivileges = true;
      CapabilityBoundingSet = "";
    };
  };

  services.fstrim.enable = true;
  zramSwap.enable = true;
  zramSwap.memoryPercent = 50;

  services.journald.extraConfig = "SystemMaxUse=500M";
  virtualisation.docker.daemon.settings = {
    log-driver = "json-file";
    log-opts = {
      max-size = "10m";
      max-file = "3";
    };
  };
}
