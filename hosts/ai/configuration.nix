{ ... }:

{
  imports = [
    ./hardware-configuration.nix
    ../../roles/prod.nix
    ../../modules/ai/github-runner.nix
    ../../modules/ai/benchmark-broker.nix
  ];

  networking = {
    hostName = "ai";
    useDHCP = false;
    interfaces.ens18 = {
      useDHCP = false;
      ipv4.addresses = [{
        address = "192.168.1.50";
        prefixLength = 24;
      }];
    };
    nameservers = [ "192.168.1.20" "192.168.1.21" ];
  };
  boot.supportedFilesystems = [ "nfs" ];

  fileSystems."/mnt/models" = {
    device = "192.168.1.7:/mnt/tank/models";
    fsType = "nfs";
    options = [
      "nfsvers=4.2"
      "hard"
      "_netdev"
      "noauto"
      "x-systemd.automount"
      "nosuid"
      "nodev"
    ];
  };
}
