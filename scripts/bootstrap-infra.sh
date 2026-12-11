#!/usr/bin/env bash
# Operator-run recovery for existing infrastructure containers. No credentials
# are persisted by this script and no containers or networks are recreated.
set +x # Never trace credential handling.
set -euo pipefail

mode="${1:-full}"
case "$mode" in
  full|--vault-only) ;;
  -h|--help)
    echo "Usage: bash scripts/bootstrap-infra.sh [--vault-only]"
    exit 0 ;;
  *) echo "Usage: bash scripts/bootstrap-infra.sh [--vault-only]" >&2; exit 2 ;;
esac
if (( $# > 1 )); then
  echo "Expected at most one argument." >&2
  exit 2
fi

vault_state() {
  local output rc=0
  output=$(docker exec "$1" vault status 2>/dev/null) || rc=$?
  if [[ "$rc" != 0 && "$rc" != 2 ]]; then
    return 1
  fi
  if ! grep -Eq '^Initialized[[:space:]]+true[[:space:]]*$' <<< "$output"; then
    return 1
  fi
  awk '$1 == "Sealed" && ($2 == "true" || $2 == "false") { print $2; found=1 } END { if (!found) exit 1 }' <<< "$output"
}

# Read one key from the terminal with visible masking. Keep the key in a
# non-exported local variable; send it through stdin, never a process argument.
submit_unseal_key() {
  local key="" ch
  local LC_ALL=C
  local rc=0
  printf 'Transit Vault unseal key (masked): ' >&2
  while true; do
    if ! IFS= read -r -s -n 1 ch; then
      printf '\nInput cancelled.\n' >&2
      return 1
    fi
    case "$ch" in
      ''|
docker info >/dev/null

echo "=== Transit Vault ==="
while true; do
  state=$(vault_state vault-transit) || {
    echo "Transit Vault unavailable or uninitialised; inspect its container." >&2
    exit 1
  }
  case "$state" in
    false) break ;;
    true)
      if [[ ! -t 0 || ! -t 1 ]]; then
        echo "An interactive terminal is required to enter unseal keys." >&2
        exit 1
      fi
      submit_unseal_key
      ;;
    *) echo "Unknown Transit Vault state." >&2; exit 1 ;;
  esac
done
echo "Transit Vault is unsealed."

echo "=== Waiting for Primary Vault ==="
ready=false
for ((i=0; i<60; i++)); do
  if [[ "$(vault_state vault || true)" == false ]]; then
    ready=true
    break
  fi
  sleep 2
done
if [[ "$ready" != true ]]; then
  echo "Primary Vault did not unseal within the polling window." >&2
  echo "Inspect locally: docker logs --tail=80 vault" >&2
  exit 1
fi
echo "Primary Vault is unsealed."

if [[ "$mode" == --vault-only ]]; then
  echo "Vault-only recovery completed."
  exit 0
fi

echo "=== Verifying Vault Agent ==="
authenticated=false
for ((i=0; i<60; i++)); do
  started=$(docker inspect --format '{{.State.StartedAt}}' vault-agent 2>/dev/null) || started=""
  if [[ -n "$started" ]] &&
     docker logs --since "$started" vault-agent 2>&1 |
       grep -F 'authentication successful' >/dev/null &&
     docker exec vault-agent sh -c '
       export VAULT_ADDR=http://vault:8200
       test -s /vault/file/token || exit 1
       export VAULT_TOKEN="$(cat /vault/file/token)"
       vault token lookup >/dev/null 2>&1
     '; then
    authenticated=true
    break
  fi
  sleep 2
done

echo "=== Checking rendered files (presence only) ==="
files_ok=true
if ! docker exec vault-agent sh -c '
  test -s /vault/file/postgres/999-postgres.sql &&
  test -s /vault/file/postgres/postgres.env &&
  test -s /vault/file/authentik/authentik.env &&
  test -s /vault/file/vaultwarden/vaultwarden.env
'; then
  files_ok=false
  echo "One or more expected rendered files are absent or empty." >&2
else
  echo "Expected rendered SQL and environment files are present (freshness not established)."
fi

echo "=== Container status ==="
docker ps -a --format 'table {{.Names}}\t{{.Status}}'

services_ok=true
for service in vault-transit vault vault-agent technitium nginx nginx-reloader vault-agent-openssl postgres authentik authentik-worker vaultwarden traefik; do
  status=$(docker inspect --format '{{.State.Status}} {{if .State.Health}}{{.State.Health.Status}}{{else}}none{{end}}' "$service" 2>/dev/null) || status="missing"
  case "$status" in
    'running healthy'|'running none') ;;
    *) echo "Needs review: $service ($status)" >&2; services_ok=false ;;
  esac
done

if [[ "$authenticated" != true ]]; then
  echo "Vault Agent authentication could not be verified. Inspect Agent logs locally." >&2
  exit 1
fi
echo "Vault Agent authentication and token self-lookup verified."

if [[ "$files_ok" != true || "$services_ok" != true ]]; then
  echo "Vault recovered, but dependent services or rendered files require review." >&2
  exit 1
fi
echo "Recovery checks passed. Verify application endpoints separately."
\r') break ;;
      
docker info >/dev/null

echo "=== Transit Vault ==="
while true; do
  state=$(vault_state vault-transit) || {
    echo "Transit Vault unavailable or uninitialised; inspect its container." >&2
    exit 1
  }
  case "$state" in
    false) break ;;
    true)
      if [[ ! -t 0 || ! -t 1 ]]; then
        echo "An interactive terminal is required to enter unseal keys." >&2
        exit 1
      fi
      # Vault prompts directly for the key; no key is passed as an argument.
      docker exec -it vault-transit vault operator unseal
      ;;
    *) echo "Unknown Transit Vault state." >&2; exit 1 ;;
  esac
done
echo "Transit Vault is unsealed."

echo "=== Waiting for Primary Vault ==="
ready=false
for ((i=0; i<60; i++)); do
  if [[ "$(vault_state vault || true)" == false ]]; then
    ready=true
    break
  fi
  sleep 2
done
if [[ "$ready" != true ]]; then
  echo "Primary Vault did not unseal within the polling window." >&2
  echo "Inspect locally: docker logs --tail=80 vault" >&2
  exit 1
fi
echo "Primary Vault is unsealed."

if [[ "$mode" == --vault-only ]]; then
  echo "Vault-only recovery completed."
  exit 0
fi

echo "=== Verifying Vault Agent ==="
authenticated=false
for ((i=0; i<60; i++)); do
  started=$(docker inspect --format '{{.State.StartedAt}}' vault-agent 2>/dev/null) || started=""
  if [[ -n "$started" ]] &&
     docker logs --since "$started" vault-agent 2>&1 |
       grep -F 'authentication successful' >/dev/null &&
     docker exec vault-agent sh -c '
       export VAULT_ADDR=http://vault:8200
       test -s /vault/file/token || exit 1
       export VAULT_TOKEN="$(cat /vault/file/token)"
       vault token lookup >/dev/null 2>&1
     '; then
    authenticated=true
    break
  fi
  sleep 2
done

echo "=== Checking rendered files (presence only) ==="
files_ok=true
if ! docker exec vault-agent sh -c '
  test -s /vault/file/postgres/999-postgres.sql &&
  test -s /vault/file/postgres/postgres.env &&
  test -s /vault/file/authentik/authentik.env &&
  test -s /vault/file/vaultwarden/vaultwarden.env
'; then
  files_ok=false
  echo "One or more expected rendered files are absent or empty." >&2
else
  echo "Expected rendered SQL and environment files are present (freshness not established)."
fi

echo "=== Container status ==="
docker ps -a --format 'table {{.Names}}\t{{.Status}}'

services_ok=true
for service in vault-transit vault vault-agent technitium nginx nginx-reloader vault-agent-openssl postgres authentik authentik-worker vaultwarden traefik; do
  status=$(docker inspect --format '{{.State.Status}} {{if .State.Health}}{{.State.Health.Status}}{{else}}none{{end}}' "$service" 2>/dev/null) || status="missing"
  case "$status" in
    'running healthy'|'running none') ;;
    *) echo "Needs review: $service ($status)" >&2; services_ok=false ;;
  esac
done

if [[ "$authenticated" != true ]]; then
  echo "Vault Agent authentication could not be verified. Inspect Agent logs locally." >&2
  exit 1
fi
echo "Vault Agent authentication and token self-lookup verified."

if [[ "$files_ok" != true || "$services_ok" != true ]]; then
  echo "Vault recovered, but dependent services or rendered files require review." >&2
  exit 1
fi
echo "Recovery checks passed. Verify application endpoints separately."
\177'|
docker info >/dev/null

echo "=== Transit Vault ==="
while true; do
  state=$(vault_state vault-transit) || {
    echo "Transit Vault unavailable or uninitialised; inspect its container." >&2
    exit 1
  }
  case "$state" in
    false) break ;;
    true)
      if [[ ! -t 0 || ! -t 1 ]]; then
        echo "An interactive terminal is required to enter unseal keys." >&2
        exit 1
      fi
      # Vault prompts directly for the key; no key is passed as an argument.
      docker exec -it vault-transit vault operator unseal
      ;;
    *) echo "Unknown Transit Vault state." >&2; exit 1 ;;
  esac
done
echo "Transit Vault is unsealed."

echo "=== Waiting for Primary Vault ==="
ready=false
for ((i=0; i<60; i++)); do
  if [[ "$(vault_state vault || true)" == false ]]; then
    ready=true
    break
  fi
  sleep 2
done
if [[ "$ready" != true ]]; then
  echo "Primary Vault did not unseal within the polling window." >&2
  echo "Inspect locally: docker logs --tail=80 vault" >&2
  exit 1
fi
echo "Primary Vault is unsealed."

if [[ "$mode" == --vault-only ]]; then
  echo "Vault-only recovery completed."
  exit 0
fi

echo "=== Verifying Vault Agent ==="
authenticated=false
for ((i=0; i<60; i++)); do
  started=$(docker inspect --format '{{.State.StartedAt}}' vault-agent 2>/dev/null) || started=""
  if [[ -n "$started" ]] &&
     docker logs --since "$started" vault-agent 2>&1 |
       grep -F 'authentication successful' >/dev/null &&
     docker exec vault-agent sh -c '
       export VAULT_ADDR=http://vault:8200
       test -s /vault/file/token || exit 1
       export VAULT_TOKEN="$(cat /vault/file/token)"
       vault token lookup >/dev/null 2>&1
     '; then
    authenticated=true
    break
  fi
  sleep 2
done

echo "=== Checking rendered files (presence only) ==="
files_ok=true
if ! docker exec vault-agent sh -c '
  test -s /vault/file/postgres/999-postgres.sql &&
  test -s /vault/file/postgres/postgres.env &&
  test -s /vault/file/authentik/authentik.env &&
  test -s /vault/file/vaultwarden/vaultwarden.env
'; then
  files_ok=false
  echo "One or more expected rendered files are absent or empty." >&2
else
  echo "Expected rendered SQL and environment files are present (freshness not established)."
fi

echo "=== Container status ==="
docker ps -a --format 'table {{.Names}}\t{{.Status}}'

services_ok=true
for service in vault-transit vault vault-agent technitium nginx nginx-reloader vault-agent-openssl postgres authentik authentik-worker vaultwarden traefik; do
  status=$(docker inspect --format '{{.State.Status}} {{if .State.Health}}{{.State.Health.Status}}{{else}}none{{end}}' "$service" 2>/dev/null) || status="missing"
  case "$status" in
    'running healthy'|'running none') ;;
    *) echo "Needs review: $service ($status)" >&2; services_ok=false ;;
  esac
done

if [[ "$authenticated" != true ]]; then
  echo "Vault Agent authentication could not be verified. Inspect Agent logs locally." >&2
  exit 1
fi
echo "Vault Agent authentication and token self-lookup verified."

if [[ "$files_ok" != true || "$services_ok" != true ]]; then
  echo "Vault recovered, but dependent services or rendered files require review." >&2
  exit 1
fi
echo "Recovery checks passed. Verify application endpoints separately."
\b')
        if [[ -n "$key" ]]; then
          key="${key%?}"
          printf '\b \b' >&2
        fi ;;
      
docker info >/dev/null

echo "=== Transit Vault ==="
while true; do
  state=$(vault_state vault-transit) || {
    echo "Transit Vault unavailable or uninitialised; inspect its container." >&2
    exit 1
  }
  case "$state" in
    false) break ;;
    true)
      if [[ ! -t 0 || ! -t 1 ]]; then
        echo "An interactive terminal is required to enter unseal keys." >&2
        exit 1
      fi
      # Vault prompts directly for the key; no key is passed as an argument.
      docker exec -it vault-transit vault operator unseal
      ;;
    *) echo "Unknown Transit Vault state." >&2; exit 1 ;;
  esac
done
echo "Transit Vault is unsealed."

echo "=== Waiting for Primary Vault ==="
ready=false
for ((i=0; i<60; i++)); do
  if [[ "$(vault_state vault || true)" == false ]]; then
    ready=true
    break
  fi
  sleep 2
done
if [[ "$ready" != true ]]; then
  echo "Primary Vault did not unseal within the polling window." >&2
  echo "Inspect locally: docker logs --tail=80 vault" >&2
  exit 1
fi
echo "Primary Vault is unsealed."

if [[ "$mode" == --vault-only ]]; then
  echo "Vault-only recovery completed."
  exit 0
fi

echo "=== Verifying Vault Agent ==="
authenticated=false
for ((i=0; i<60; i++)); do
  started=$(docker inspect --format '{{.State.StartedAt}}' vault-agent 2>/dev/null) || started=""
  if [[ -n "$started" ]] &&
     docker logs --since "$started" vault-agent 2>&1 |
       grep -F 'authentication successful' >/dev/null &&
     docker exec vault-agent sh -c '
       export VAULT_ADDR=http://vault:8200
       test -s /vault/file/token || exit 1
       export VAULT_TOKEN="$(cat /vault/file/token)"
       vault token lookup >/dev/null 2>&1
     '; then
    authenticated=true
    break
  fi
  sleep 2
done

echo "=== Checking rendered files (presence only) ==="
files_ok=true
if ! docker exec vault-agent sh -c '
  test -s /vault/file/postgres/999-postgres.sql &&
  test -s /vault/file/postgres/postgres.env &&
  test -s /vault/file/authentik/authentik.env &&
  test -s /vault/file/vaultwarden/vaultwarden.env
'; then
  files_ok=false
  echo "One or more expected rendered files are absent or empty." >&2
else
  echo "Expected rendered SQL and environment files are present (freshness not established)."
fi

echo "=== Container status ==="
docker ps -a --format 'table {{.Names}}\t{{.Status}}'

services_ok=true
for service in vault-transit vault vault-agent technitium nginx nginx-reloader vault-agent-openssl postgres authentik authentik-worker vaultwarden traefik; do
  status=$(docker inspect --format '{{.State.Status}} {{if .State.Health}}{{.State.Health.Status}}{{else}}none{{end}}' "$service" 2>/dev/null) || status="missing"
  case "$status" in
    'running healthy'|'running none') ;;
    *) echo "Needs review: $service ($status)" >&2; services_ok=false ;;
  esac
done

if [[ "$authenticated" != true ]]; then
  echo "Vault Agent authentication could not be verified. Inspect Agent logs locally." >&2
  exit 1
fi
echo "Vault Agent authentication and token self-lookup verified."

if [[ "$files_ok" != true || "$services_ok" != true ]]; then
  echo "Vault recovered, but dependent services or rendered files require review." >&2
  exit 1
fi
echo "Recovery checks passed. Verify application endpoints separately."
\025')
        while [[ -n "$key" ]]; do
          key="${key%?}"
          printf '\b \b' >&2
        done ;;
      
docker info >/dev/null

echo "=== Transit Vault ==="
while true; do
  state=$(vault_state vault-transit) || {
    echo "Transit Vault unavailable or uninitialised; inspect its container." >&2
    exit 1
  }
  case "$state" in
    false) break ;;
    true)
      if [[ ! -t 0 || ! -t 1 ]]; then
        echo "An interactive terminal is required to enter unseal keys." >&2
        exit 1
      fi
      # Vault prompts directly for the key; no key is passed as an argument.
      docker exec -it vault-transit vault operator unseal
      ;;
    *) echo "Unknown Transit Vault state." >&2; exit 1 ;;
  esac
done
echo "Transit Vault is unsealed."

echo "=== Waiting for Primary Vault ==="
ready=false
for ((i=0; i<60; i++)); do
  if [[ "$(vault_state vault || true)" == false ]]; then
    ready=true
    break
  fi
  sleep 2
done
if [[ "$ready" != true ]]; then
  echo "Primary Vault did not unseal within the polling window." >&2
  echo "Inspect locally: docker logs --tail=80 vault" >&2
  exit 1
fi
echo "Primary Vault is unsealed."

if [[ "$mode" == --vault-only ]]; then
  echo "Vault-only recovery completed."
  exit 0
fi

echo "=== Verifying Vault Agent ==="
authenticated=false
for ((i=0; i<60; i++)); do
  started=$(docker inspect --format '{{.State.StartedAt}}' vault-agent 2>/dev/null) || started=""
  if [[ -n "$started" ]] &&
     docker logs --since "$started" vault-agent 2>&1 |
       grep -F 'authentication successful' >/dev/null &&
     docker exec vault-agent sh -c '
       export VAULT_ADDR=http://vault:8200
       test -s /vault/file/token || exit 1
       export VAULT_TOKEN="$(cat /vault/file/token)"
       vault token lookup >/dev/null 2>&1
     '; then
    authenticated=true
    break
  fi
  sleep 2
done

echo "=== Checking rendered files (presence only) ==="
files_ok=true
if ! docker exec vault-agent sh -c '
  test -s /vault/file/postgres/999-postgres.sql &&
  test -s /vault/file/postgres/postgres.env &&
  test -s /vault/file/authentik/authentik.env &&
  test -s /vault/file/vaultwarden/vaultwarden.env
'; then
  files_ok=false
  echo "One or more expected rendered files are absent or empty." >&2
else
  echo "Expected rendered SQL and environment files are present (freshness not established)."
fi

echo "=== Container status ==="
docker ps -a --format 'table {{.Names}}\t{{.Status}}'

services_ok=true
for service in vault-transit vault vault-agent technitium nginx nginx-reloader vault-agent-openssl postgres authentik authentik-worker vaultwarden traefik; do
  status=$(docker inspect --format '{{.State.Status}} {{if .State.Health}}{{.State.Health.Status}}{{else}}none{{end}}' "$service" 2>/dev/null) || status="missing"
  case "$status" in
    'running healthy'|'running none') ;;
    *) echo "Needs review: $service ($status)" >&2; services_ok=false ;;
  esac
done

if [[ "$authenticated" != true ]]; then
  echo "Vault Agent authentication could not be verified. Inspect Agent logs locally." >&2
  exit 1
fi
echo "Vault Agent authentication and token self-lookup verified."

if [[ "$files_ok" != true || "$services_ok" != true ]]; then
  echo "Vault recovered, but dependent services or rendered files require review." >&2
  exit 1
fi
echo "Recovery checks passed. Verify application endpoints separately."
\004') printf '\nInput cancelled.\n' >&2; return 1 ;;
      *) key+="$ch"; printf '*' >&2 ;;
    esac
  done
  printf '\n' >&2

  # Validate encoding only, not whether the key is a genuine Vault share.
  if ! { { [[ "$key" =~ ^[0-9A-Fa-f]+$ ]] && (( ${#key} % 2 == 0 )); } ||
         { [[ "$key" =~ ^[A-Za-z0-9+/]+={0,2}$ ]] && (( ${#key} % 4 == 0 )); }; }; then
    printf 'Invalid or empty key encoding. Paste only the key, without spaces or labels.\n' >&2
    return 1
  fi

  # Vault CLI supports reading a field from stdin using key=-.
  # The unauthenticated sys/unseal endpoint is the same API used by operator unseal.
  printf '%s' "$key" | docker exec -i vault-transit \
    vault write sys/unseal key=- >/dev/null || rc=$?
  unset key
  if (( rc != 0 )); then
    printf 'Vault rejected the unseal request; check the key and rerun.\n' >&2
    return "$rc"
  fi
  docker exec vault-transit vault status || {
    rc=$?
    [[ "$rc" == 2 ]] || return "$rc"
  }
}

echo "=== Checking Docker ==="
docker info >/dev/null

echo "=== Transit Vault ==="
while true; do
  state=$(vault_state vault-transit) || {
    echo "Transit Vault unavailable or uninitialised; inspect its container." >&2
    exit 1
  }
  case "$state" in
    false) break ;;
    true)
      if [[ ! -t 0 || ! -t 1 ]]; then
        echo "An interactive terminal is required to enter unseal keys." >&2
        exit 1
      fi
      # Vault prompts directly for the key; no key is passed as an argument.
      docker exec -it vault-transit vault operator unseal
      ;;
    *) echo "Unknown Transit Vault state." >&2; exit 1 ;;
  esac
done
echo "Transit Vault is unsealed."

echo "=== Waiting for Primary Vault ==="
ready=false
for ((i=0; i<60; i++)); do
  if [[ "$(vault_state vault || true)" == false ]]; then
    ready=true
    break
  fi
  sleep 2
done
if [[ "$ready" != true ]]; then
  echo "Primary Vault did not unseal within the polling window." >&2
  echo "Inspect locally: docker logs --tail=80 vault" >&2
  exit 1
fi
echo "Primary Vault is unsealed."

if [[ "$mode" == --vault-only ]]; then
  echo "Vault-only recovery completed."
  exit 0
fi

echo "=== Verifying Vault Agent ==="
authenticated=false
for ((i=0; i<60; i++)); do
  started=$(docker inspect --format '{{.State.StartedAt}}' vault-agent 2>/dev/null) || started=""
  if [[ -n "$started" ]] &&
     docker logs --since "$started" vault-agent 2>&1 |
       grep -F 'authentication successful' >/dev/null &&
     docker exec vault-agent sh -c '
       export VAULT_ADDR=http://vault:8200
       test -s /vault/file/token || exit 1
       export VAULT_TOKEN="$(cat /vault/file/token)"
       vault token lookup >/dev/null 2>&1
     '; then
    authenticated=true
    break
  fi
  sleep 2
done

echo "=== Checking rendered files (presence only) ==="
files_ok=true
if ! docker exec vault-agent sh -c '
  test -s /vault/file/postgres/999-postgres.sql &&
  test -s /vault/file/postgres/postgres.env &&
  test -s /vault/file/authentik/authentik.env &&
  test -s /vault/file/vaultwarden/vaultwarden.env
'; then
  files_ok=false
  echo "One or more expected rendered files are absent or empty." >&2
else
  echo "Expected rendered SQL and environment files are present (freshness not established)."
fi

echo "=== Container status ==="
docker ps -a --format 'table {{.Names}}\t{{.Status}}'

services_ok=true
for service in vault-transit vault vault-agent technitium nginx nginx-reloader vault-agent-openssl postgres authentik authentik-worker vaultwarden traefik; do
  status=$(docker inspect --format '{{.State.Status}} {{if .State.Health}}{{.State.Health.Status}}{{else}}none{{end}}' "$service" 2>/dev/null) || status="missing"
  case "$status" in
    'running healthy'|'running none') ;;
    *) echo "Needs review: $service ($status)" >&2; services_ok=false ;;
  esac
done

if [[ "$authenticated" != true ]]; then
  echo "Vault Agent authentication could not be verified. Inspect Agent logs locally." >&2
  exit 1
fi
echo "Vault Agent authentication and token self-lookup verified."

if [[ "$files_ok" != true || "$services_ok" != true ]]; then
  echo "Vault recovered, but dependent services or rendered files require review." >&2
  exit 1
fi
echo "Recovery checks passed. Verify application endpoints separately."
