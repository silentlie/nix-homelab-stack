{ config, pkgs, ... }:

{
  security.pki.certificates = [
    (builtins.readFile ../../ca/root-ca.cer)
  ];
}
