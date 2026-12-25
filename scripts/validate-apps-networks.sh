#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/../docker-compose/apps"
ai=(docker compose -p apps-ai -f compose.ai.yml)
agent=(docker compose -f compose.vault.yml)
for network in apps-ai_agent apps-ai_upstream; do
  test "$(docker network inspect -f '{{.Internal}}' "$network")" = true
done
for service in headroom mock; do
  id=$("${ai[@]}" ps -q "$service")
  test -n "$id"
  test -z "$(docker port "$id")"
done
mock=$(docker inspect -f '{{range .NetworkSettings.Networks}}{{.IPAddress}}{{end}}' "$id")
"${ai[@]}" exec -T headroom python -c 'import socket; socket.create_connection(("mock",8080),3).close()'
"${ai[@]}" run --rm -T --no-deps --entrypoint python hermes - "$mock" <<'PY'
import socket
import sys
import urllib.request

with urllib.request.urlopen("http://headroom:8787/health", timeout=6) as resp:
    assert resp.status == 200
for host, port in [(sys.argv[1], 8080), ("10.50.0.2", 8202), ("192.168.1.30", 9090)]:
    try:
        socket.create_connection((host, port), timeout=2).close()
    except OSError:
        continue
    raise SystemExit(f"Unexpected direct connection to {host}:{port}")
print("Hermes reaches Headroom. Direct mock, Vault and OBS connections blocked.")
PY
if test -n "$("${agent[@]}" ps -q vault-agent)"; then
  probe=(exec -T vault-agent sh)
else
  probe=(run --rm -T --no-deps --entrypoint sh vault-agent)
fi
"${agent[@]}" "${probe[@]}" -ec '
  ip -4 addr | grep -q "inet 10.50.0.40/24 "
  vault status >/dev/null
  echo "Vault TLS reachable from Apps private address."
  if test -s /run/secrets/vault-agent/token; then
    export VAULT_TOKEN=$(cat /run/secrets/vault-agent/token)
    vault token lookup >/dev/null
    test "$(vault token capabilities kv/data/apps/test)" = read
    test "$(vault token capabilities kv/data/obs/grafana/env)" = deny
    echo "Apps token and policy verified."
  else
    echo "No agent token. Authentication remains unverified."
  fi
' </dev/null
