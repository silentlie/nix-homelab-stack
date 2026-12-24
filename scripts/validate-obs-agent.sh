#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/../docker-compose/obs"
agent=(docker compose -f compose.vault.yml)
id=$("${agent[@]}" ps -q vault-agent)
test -n "$id"
test "$(docker inspect -f '{{range .NetworkSettings.Networks}}{{.IPAddress}}{{end}}' "$id")" = 10.50.0.30
started=$(docker inspect -f '{{.State.StartedAt}}' "$id")
docker logs --since "$started" "$id" 2>&1 | grep -F 'authentication successful' >/dev/null
"${agent[@]}" exec -T vault-agent sh -ec '
  test -s /vault/file/token
  VAULT_TOKEN=$(cat /vault/file/token)
  export VAULT_TOKEN VAULT_CLIENT_TIMEOUT=5s VAULT_MAX_RETRIES=0
  vault token lookup >/dev/null
  test "$(vault read -field=meta auth/token/lookup-self | grep -c role_name:obs)" = 1
  test "$(vault token capabilities kv/data/obs/grafana)" = read
  test "$(vault token capabilities kv/data/vaultwarden/env)" = deny
  test "$(vault token capabilities sys/policies/acl/obs)" = deny
'
echo "OBS Agent authenticated and policy checks passed."
