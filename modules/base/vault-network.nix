{ pkgs, ... }:
{
  boot.kernelModules = [ "ipvlan" ];
  networking.interfaces.ens19.useDHCP = false;

  # Only containers have addresses on vmbr3. Bring up the parent before Docker.
  systemd.services.vault-private-link = {
    wantedBy = [ "multi-user.target" ];
    before = [ "docker.service" ];
    after = [ "sys-subsystem-net-devices-ens19.device" ];
    requires = [ "sys-subsystem-net-devices-ens19.device" ];
    serviceConfig = {
      Type = "oneshot";
      RemainAfterExit = true;
    };
    script = ''
      ${pkgs.procps}/bin/sysctl -w net.ipv6.conf.ens19.disable_ipv6=1
      ${pkgs.iproute2}/bin/ip link set dev ens19 up
    '';
  };
}
