{ config, pkgs, ... }:

{
  imports = [
    ./hardware-configuration.nix
    ../../roles/prod.nix
    ../../modules/base/alloy.nix
    ../../modules/base/vault-network.nix
  ];

  systemd.tmpfiles.rules = [ "d /run/secrets/vault-agent 0700 100 1000 -" ];
  networking.hostName = "apps";

  networking.domain = "home.arpa";
  networking.nameservers = [ "192.168.1.20" "192.168.1.21" ];
  networking.useDHCP = false;

  networking.interfaces.ens18.ipv4.addresses = [{
    address = "192.168.1.40";
    prefixLength = 24;
  }];
}
