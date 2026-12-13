{ config, pkgs, ... }:

{
  imports = [
    ./hardware-configuration.nix
    ../../roles/prod.nix
  ];

  networking = {
    hostName = "infra";
    useDHCP = false;
    interfaces.ens18 = {
      useDHCP = true;
      ipv4.addresses = [
        { address = "192.168.1.20"; prefixLength = 24; }
        { address = "192.168.1.21"; prefixLength = 24; }
      ];
    };
    firewall = {
      interfaces.ens18.allowedTCPPorts = [ 80 443 53 ];
      interfaces.ens19.allowedTCPPorts = [ 80 443 53 ];
      interfaces.ens18.allowedUDPPorts = [ 53 ];
      interfaces.ens19.allowedUDPPorts = [ 53 ];

      # Docker's same-bridge published-port traffic reaches the host's
      # docker-proxy via INPUT rather than the usual DNAT/FORWARD path.
      # Keep access limited to the homelab bridge and published web IPs.
      extraCommands = ''
        for address in 192.168.1.20 192.168.1.21; do
          iptables -w -I nixos-fw 1 -i br-infra-home -d "$address/32" \
            -p tcp -m multiport --dports 80,443 -j nixos-fw-accept
        done
      '';
    };
  };
}
