{ config, pkgs, ... }:

{
  imports = [
    ./hardware-configuration.nix
    ../../roles/prod.nix
    ../../modules/base/alloy.nix
  ];

  networking.hostName = "apps";

  networking.domain = "home.arpa";
  networking.nameservers = [ "192.168.1.20" "192.168.1.21" ];
  networking.useDHCP = false;

  networking.interfaces.ens18.ipv4.addresses = [{
    address = "192.168.1.40";
    prefixLength = 24;
  }];
}
