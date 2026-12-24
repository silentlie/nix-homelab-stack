{ pkgs, ... }:
{
  # Reuse the existing vault.home.arpa issuance without mounting other TLS keys.
  systemd.services.vault-private-tls = {
    after = [ "docker.service" ];
    path = with pkgs; [ docker openssl coreutils diffutils ];
    serviceConfig = { Type = "oneshot"; UMask = "0077"; };
    script = ''
      set -euo pipefail
      cd /etc/nixos/docker-compose/infra
      src=vault/agent/file/certs
      dst=vault/agent/file/private-tls
      test -s "$src/vault.crt" && test -s "$src/vault.key" || exit 0
      install -d -m 0700 -o 100 -g 1000 "$dst"
      if cmp -s "$src/vault.crt" "$dst/vault.crt" &&
         cmp -s "$src/vault.key" "$dst/vault.key" &&
         cmp -s vault/primary/private-listener.tpl "$dst/listener.hcl" &&
         test ! -e "$dst/.pending"; then exit 0; fi
      tmp=$(mktemp -d)
      trap 'rm -f "$tmp/cert" "$tmp/key"; rmdir "$tmp"' EXIT
      cp "$src/vault.crt" "$tmp/cert"
      cp "$src/vault.key" "$tmp/key"
      openssl verify -verify_hostname vault.home.arpa -CAfile ../../ca/root-ca.cer -untrusted "$tmp/cert" "$tmp/cert"
      cmp <(openssl x509 -in "$tmp/cert" -pubkey -noout) <(openssl pkey -in "$tmp/key" -pubout)
      touch "$dst/.pending"
      install -m 0600 -o 100 -g 1000 "$tmp/key" "$dst/vault.key"
      install -m 0600 -o 100 -g 1000 "$tmp/cert" "$dst/vault.crt"
      install -m 0600 -o 100 -g 1000 vault/primary/private-listener.tpl "$dst/listener.hcl"
      if docker inspect vault --format '{{range .Mounts}}{{println .Destination}}{{end}}' | grep -qx /vault/private; then
        docker kill --signal HUP vault
      fi
      rm "$dst/.pending"
    '';
  };
  systemd.timers.vault-private-tls = {
    wantedBy = [ "timers.target" ];
    timerConfig = { OnBootSec = "1min"; OnUnitActiveSec = "5min"; };
  };
}
