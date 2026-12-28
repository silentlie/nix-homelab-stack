#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/../docker-compose/infra"
tmp=$(mktemp -d)
net=filter-vault-$$
image=hashicorp/vault:latest
cleanup() {
  docker rm -fv "$net" "$net-agent" >/dev/null 2>&1 || true
  docker network rm "$net" >/dev/null 2>&1 || true
  sudo rm -rf "$tmp"
}
trap cleanup EXIT
docker network create --internal "$net"
mkdir -p "$tmp"/file/{filter,certs}
token=$(openssl rand -hex 24)
docker run -d --name "$net" --network "$net" --network-alias vault \
  -e VAULT_DEV_ROOT_TOKEN_ID="$token" -e VAULT_ADDR=http://127.0.0.1:8200 -e VAULT_TOKEN="$token" \
  --cap-add IPC_LOCK "$image"
vault() { docker exec "$net" vault "$@"; }
for i in {1..30}; do if vault status >/dev/null 2>&1; then break; fi; sleep 1; done
vault secrets enable -path=kv kv-v2
vault kv put kv/dns-controller/env db_password=testpass token=fixture ad_domains='' tracking_domains='' opnsense_key=testkey opnsense_secret=testsecret
vault secrets enable -path=pki-int-srv pki
vault write pki-int-srv/root/generate/internal common_name=Fixture ttl=240h >/dev/null
vault write pki-int-srv/roles/nginx allowed_domains=home.arpa allow_subdomains=true allow_any_name=false max_ttl=96h >/dev/null
cat > "$tmp/fixture.hcl" <<'EOF'
vault { address = "http://vault:8200" }
auto_auth {
  method "token_file" {
    config = { token_file_path = "/vault/file/fixture-token" }
  }
}
exit_after_auth = true
EOF
printf %s "$token" > "$tmp/file/fixture-token"
sudo chown -R 100:1000 "$tmp/file"
docker run --rm --network "$net" --name "$net-agent" --user 100:1000 --entrypoint vault \
  -v "$tmp/file:/vault/file" -v "$tmp/fixture.hcl:/fixture.hcl:ro" \
  -v "$PWD/vault/agent:/vault/agent:ro" "$image" agent -config=/fixture.hcl -config=/vault/agent/config/filter.hcl
envfile=$tmp/file/filter/controller.env
test "$(stat -c '%a' "$envfile")" = 600
sudo grep -Fxq 'DATABASE_URL=postgresql://dns_controller:testpass@postgres:5432/dns_controller?sslmode=disable' "$envfile"
sudo grep -Fxq 'TECHNITIUM_TOKEN=fixture' "$envfile"
test "$(sudo grep -c DOMAINS "$envfile" || true)" = 0
! sudo grep -Eq '^(OPNSENSE_|VPN_ALIAS=)' "$envfile" || exit 1
vault kv patch kv/dns-controller/env vpn_enabled=true
docker run --rm --network "$net" --name "$net-agent" --user 100:1000 --entrypoint vault \
  -v "$tmp/file:/vault/file" -v "$tmp/fixture.hcl:/fixture.hcl:ro" \
  -v "$PWD/vault/agent:/vault/agent:ro" "$image" agent -config=/fixture.hcl -config=/vault/agent/config/filter.hcl
sudo grep -Fxq 'OPNSENSE_URL=https://filter.home.arpa:8443' "$envfile"
sudo grep -Fxq 'OPNSENSE_KEY=testkey' "$envfile"
sudo grep -Fxq 'OPNSENSE_SECRET=testsecret' "$envfile"
sudo grep -Fxq 'VPN_ALIAS=VPN_CLIENTS' "$envfile"
test "$(stat -c '%g:%a' "$tmp/file/certs/filter.key")" = 1000:640
openssl x509 -in "$tmp/file/certs/filter.crt" -checkhost filter.home.arpa -noout | grep 'does match'
