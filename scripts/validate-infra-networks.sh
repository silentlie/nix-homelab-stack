#!/usr/bin/env bash
# Read-only checks after the Phase 5 cutover. Run on Infra.
set -euo pipefail
check_network() {
  local name=$1 actual expected
  shift
  actual=$(docker network inspect "infra_$name" | jq -r '.[0] | select(.Internal) | .Containers[].Name' | sort)
  expected=$(printf '%s\n' "$@" | sort)
  if [[ "$actual" != "$expected" ]]; then
    echo "Check internal network $name. Expected [$expected], found [$actual]." >&2
    exit 1
  fi
}
check_network vault-web nginx vault
check_network authentik-web nginx authentik
check_network vaultwarden-web nginx vaultwarden
check_network vault-db postgres vault
check_network authentik-db postgres authentik authentik-worker
check_network vaultwarden-db postgres vaultwarden
check_network agent vault vault-agent
for name in vault authentik authentik-worker vaultwarden postgres; do
  docker inspect "$name" | jq -e '.[0] | .State.Health.Status=="healthy" and
    (.NetworkSettings.Networks | (has("infra_db") or has("infra_homelab")) | not)' >/dev/null
done
docker exec nginx nginx -t
docker exec vault vault status >/dev/null
docker exec vaultwarden curl -fsS https://authentik.home.arpa/application/o/vaultwarden/.well-known/openid-configuration >/dev/null
for path in vault.home.arpa/v1/sys/health authentik.home.arpa/-/health/ready/ vaultwarden.home.arpa/alive grafana.home.arpa/api/health uptime.home.arpa/; do
  curl --max-time 10 -fsS "https://$path" >/dev/null
done
systemctl is-active alloy obs-infra-metrics.timer
test "$(grep -c '^infra_collector_up.* 1$' /run/obs-metrics/infra.prom)" -eq 5
echo "Infra network membership, health and telemetry checks passed."
