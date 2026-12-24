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
