#!/usr/bin/env bash
# Operator-run recovery for existing infrastructure containers. Operator
# credentials are never persisted; the seal token lives in the existing ignored
# root-protected seal config because Primary Vault must read it at startup.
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

# Read a key with visible masking; send it via stdin, never process arguments.
submit_unseal_key() (
  local key="" ch tty_state
  local LC_ALL=C
  local rc=0
  # Disable echo for the entire input operation, not just each read.
  tty_state=$(stty -g) || return 1
  trap 'stty "$tty_state" 2>/dev/null || true' EXIT
  trap 'exit 130' INT
  trap 'exit 143' TERM
  trap 'exit 129' HUP
  stty -echo -icanon min 1 time 0
  printf 'Transit Vault unseal key (masked): ' >&2
  while true; do
    if ! IFS= read -r -s -n 1 ch; then
      printf '\nInput cancelled.\n' >&2
      return 1
    fi
    case "$ch" in
      ''|$'\r') break ;;
      $'\177'|$'\b')
        if [[ -n "$key" ]]; then
          key="${key%?}"
          printf '\b \b' >&2
        fi ;;
      $'\025')
        while [[ -n "$key" ]]; do
          key="${key%?}"
          printf '\b \b' >&2
        done ;;
      $'\004') printf '\nInput cancelled.\n' >&2; return 1 ;;
      *) key+="$ch"; printf '*' >&2 ;;
    esac
  done
  printf '\n' >&2
  stty "$tty_state"
  trap - EXIT INT TERM HUP

  # Validate encoding only, not whether this is a genuine Vault share.
  if ! { { [[ "$key" =~ ^[0-9A-Fa-f]+$ ]] && (( ${#key} % 2 == 0 )); } ||
         { [[ "$key" =~ ^[A-Za-z0-9+/]+={0,2}$ ]] && (( ${#key} % 4 == 0 )); }; }; then
    printf 'Invalid or empty key encoding. Paste only the key, without spaces or labels.\n' >&2
    return 1
  fi

  # The unauthenticated sys/unseal endpoint accepts the key via stdin.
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
)


SCRIPT_DIR="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd -- "$SCRIPT_DIR/.." && pwd)"
SEAL_CONFIG="$REPO_ROOT/docker-compose/infra/vault/primary/config/seal-transit.hcl"

# Read an administrative token only when the configured seal token is unusable.
# Input is masked and the value is returned to command substitution, not echoed.
read_masked_secret() (
  local prompt="$1" value="" ch tty_state
  local LC_ALL=C
  tty_state=$(stty -g) || return 1
  trap 'stty "$tty_state" 2>/dev/null || true' EXIT
  trap 'exit 130' INT
  trap 'exit 143' TERM
  trap 'exit 129' HUP
  stty -echo -icanon min 1 time 0
  printf '%s' "$prompt" >&2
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

echo "=== Checking Transit auto-unseal token ==="
ensure_transit_seal_token

echo "=== Waiting for Primary Vault ==="
ready=false
for ((i=0; i<120; i++)); do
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
\b')
        if [[ -n "$value" ]]; then
          value="${value%?}"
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
\025')
        while [[ -n "$value" ]]; do
          value="${value%?}"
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
\004') printf '\nInput cancelled.\n' >&2; return 1 ;;
      *) value+="$ch"; printf '*' >&2 ;;
    esac
  done
  printf '\n' >&2
  stty "$tty_state"
  trap - EXIT INT TERM HUP
  if [[ -z "$value" ]]; then
    printf 'Empty input is not accepted.\n' >&2
    return 1
  fi
  printf '%s' "$value"
)

# Supply the token over stdin. It is never included in docker/vault arguments.
transit_cli() {
  local token="$1"
  shift
  printf '%s\n' "$token" | docker exec -i vault-transit sh -c '
    IFS= read -r VAULT_TOKEN || exit 2
    export VAULT_TOKEN
    export VAULT_ADDR=http://127.0.0.1:8200
    exec "$@"
  ' sh "$@"
}

# A usable seal token must be periodic, renewable, and able to encrypt/decrypt.
# Renewing here is an extra recovery check; the Transit seal also renews it
# automatically while Primary Vault is running (disable_renewal=false).
validate_and_renew_seal_token() {
  transit_cli "$1" sh -c '
    set -eu
    vault token lookup >/dev/null
    renewable=$(vault token lookup -field=renewable)
    period=$(vault token lookup -field=period)
    [ "$renewable" = "true" ]
    [ -n "$period" ] && [ "$period" != "0" ] && [ "$period" != "0s" ]

    probe="aG9tZWxhYi1hdXRvdW5zZWFsLXByb2Jl"
    ciphertext=$(vault write -field=ciphertext \
      transit/encrypt/autounseal-key plaintext="$probe")
    plaintext=$(vault write -field=plaintext \
      transit/decrypt/autounseal-key ciphertext="$ciphertext")
    [ "$plaintext" = "$probe" ]

    vault token renew >/dev/null
  '
}

# Atomically replace only the token in the local, ignored seal config and
# explicitly enable Vault's built-in periodic-token renewal.
write_seal_config() {
  local token="$1" tmp line token_count=0 renewal_count=0 block_closed=0
  if [[ ! -f "$SEAL_CONFIG" || -L "$SEAL_CONFIG" ]]; then
    echo "Seal config is missing or is not a regular file: $SEAL_CONFIG" >&2
    return 1
  fi
  tmp=$(mktemp "${SEAL_CONFIG}.tmp.XXXXXX")
  while IFS= read -r line || [[ -n "$line" ]]; do
    if [[ "$line" =~ ^[[:space:]]*token[[:space:]]*= ]]; then
      token_count=$((token_count + 1))
      printf '  token              = "%s"\n' "$token" >> "$tmp"
    elif [[ "$line" =~ ^[[:space:]]*disable_renewal[[:space:]]*= ]]; then
      renewal_count=$((renewal_count + 1))
      printf '  disable_renewal    = "false"\n' >> "$tmp"
    elif [[ "$line" =~ ^[[:space:]]*\}[[:space:]]*$ ]]; then
      if (( renewal_count == 0 )); then
        printf '  disable_renewal    = "false"\n' >> "$tmp"
        renewal_count=1
      fi
      printf '%s\n' "$line" >> "$tmp"
      block_closed=1
    else
      printf '%s\n' "$line" >> "$tmp"
    fi
  done < "$SEAL_CONFIG"

  if (( token_count != 1 || renewal_count != 1 || block_closed != 1 )); then
    rm -f -- "$tmp"
    echo "Expected exactly one token and one Transit seal block in $SEAL_CONFIG; no change made." >&2
    return 1
  fi

  chmod --reference="$SEAL_CONFIG" "$tmp"
  chown --reference="$SEAL_CONFIG" "$tmp"
  mv -f -- "$tmp" "$SEAL_CONFIG"
}

ensure_transit_seal_token() {
  local current_token="" admin_token="" new_token="" restart_primary=false

  if [[ -f "$SEAL_CONFIG" && ! -L "$SEAL_CONFIG" ]]; then
    current_token=$(awk -F '"' '
      /^[[:space:]]*token[[:space:]]*=/ { print $2; count++ }
      END { if (count != 1) exit 1 }
    ' "$SEAL_CONFIG") || current_token=""
  fi

  if [[ -n "$current_token" ]] && validate_and_renew_seal_token "$current_token" >/dev/null 2>&1; then
    echo "Existing Transit auto-unseal token is valid, has the required permissions, and was renewed."
    # If renewal had been explicitly disabled, correct the file and restart Primary Vault.
    if grep -Eq '^[[:space:]]*disable_renewal[[:space:]]*=[[:space:]]*"?true"?' "$SEAL_CONFIG"; then
      write_seal_config "$current_token"
      restart_primary=true
    fi
  else
    echo "Existing Transit auto-unseal token is invalid, non-periodic, or cannot renew."
    if [[ ! -t 0 || ! -t 1 ]]; then
      echo "An interactive terminal is required to enter the Transit Vault administrator token." >&2
      return 1
    fi
    if [[ ! -f "$SEAL_CONFIG" || -L "$SEAL_CONFIG" ]] ||
       ! grep -Eq '^[[:space:]]*token[[:space:]]*=' "$SEAL_CONFIG"; then
      echo "Cannot safely locate the token field in $SEAL_CONFIG." >&2
      return 1
    fi

    admin_token=$(read_masked_secret "Transit Vault administrator token (masked): ") || return 1
    if ! new_token=$(printf '%s\n' "$admin_token" | docker exec -i vault-transit sh -c '
      IFS= read -r VAULT_TOKEN || exit 2
      export VAULT_TOKEN
      export VAULT_ADDR=http://127.0.0.1:8200
      vault token lookup >/dev/null || exit 3
      vault policy read autounseal >/dev/null || exit 4
      vault token create -orphan -policy=autounseal -period=24h -field=token
    '); then
      unset admin_token
      echo "Could not create a replacement token. Check the Transit admin token and autounseal policy." >&2
      return 1
    fi

    if ! validate_and_renew_seal_token "$new_token" >/dev/null 2>&1; then
      unset admin_token new_token
      echo "Replacement token failed the periodic/renewal or encrypt/decrypt checks; seal config was not changed." >&2
      return 1
    fi

    write_seal_config "$new_token"
    unset admin_token new_token current_token
    echo "Replacement 24-hour orphan periodic token installed securely."
    restart_primary=true
  fi

  unset current_token
  if [[ "$restart_primary" == true ]]; then
    echo "Restarting Primary Vault to load the updated seal configuration."
    docker restart vault >/dev/null
  fi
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
