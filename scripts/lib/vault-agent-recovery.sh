#!/usr/bin/env bash
# Source from bootstrap-infra.sh. Never print the Agent token.

agent_connectivity_ok() {
  timeout 10s docker exec vault-agent sh -c '
    export VAULT_ADDR=http://vault:8200
    export VAULT_CLIENT_TIMEOUT=3s VAULT_MAX_RETRIES=0
    vault status >/dev/null 2>&1
  '
}

agent_auth_valid() {
  local started
  started=$(docker inspect --format '{{.State.StartedAt}}' vault-agent 2>/dev/null) || return 1
  [[ -n "$started" ]] || return 1
  timeout 10s docker logs --since "$started" vault-agent 2>&1 |
    grep -F 'authentication successful' >/dev/null || return 1
  timeout 10s docker exec vault-agent sh -c '
    export VAULT_ADDR=http://vault:8200
    export VAULT_CLIENT_TIMEOUT=3s VAULT_MAX_RETRIES=0
    test -s /vault/file/token || exit 1
    VAULT_TOKEN="$(cat /vault/file/token)" || exit 1
    test -n "$VAULT_TOKEN" || exit 1
    export VAULT_TOKEN
    vault token lookup >/dev/null 2>&1
  '
}

recover_vault_agent() {
  local i state
  state=$(docker inspect --format '{{.State.Status}}' vault-agent 2>/dev/null) || state=missing
  if [[ "$state" != running ]]; then
    echo "Vault Agent is $state; inspect or start the existing container explicitly." >&2
    return 1
  fi

  echo "Checking Agent-to-Primary Vault connectivity..."
  if ! agent_connectivity_ok; then
    echo "Agent cannot reach unsealed Primary Vault at http://vault:8200; no Agent restart attempted." >&2
    echo "Inspect Docker DNS and the infra_agent network locally." >&2
    return 1
  fi

  if agent_auth_valid; then
    echo "Existing Agent authentication verified; preserving the running container."
    return 0
  fi

  echo "Agent authentication not verified; restarting Agent once to reset retry backoff."
  if ! docker restart vault-agent >/dev/null; then
    echo "Vault Agent restart failed." >&2
    return 1
  fi

  # A fresh container start requires a new successful authentication log
  # and a valid token self-lookup. Each Vault probe is bounded.
  for ((i=0; i<60; i++)); do
    if agent_auth_valid; then
      echo "Agent authentication verified after restart."
      return 0
    fi
    if (( i % 10 == 0 )); then
      printf 'Waiting for Agent authentication (attempt %d/60)...\n' "$((i + 1))"
    fi
    sleep 2
  done
  echo "Agent authentication not verified after one restart; inspect Agent logs locally." >&2
  return 1
}

# Authentication can finish before Docker's first successful health check.
# Only wait for "starting"; never restart a container in this phase.
wait_vault_agent_health() {
  local i status remaining deadline=$((SECONDS + 60))
  for ((i=0; i<=30; i++)); do
    remaining=$((deadline - SECONDS))
    if (( remaining <= 0 )); then break; fi
    status=$(timeout "$((remaining < 3 ? remaining : 3))s" docker inspect \
      --format '{{.State.Status}} {{if .State.Health}}{{.State.Health.Status}}{{else}}none{{end}}' \
      vault-agent 2>/dev/null) || status=unavailable
    case "$status" in
      'running healthy')
        echo "Vault Agent Docker health check passed."
        return 0 ;;
      'running starting')
        if (( i == 0 )); then
          echo "Waiting up to 60 seconds for Vault Agent Docker health check..."
        fi ;;
      *)
        echo "Vault Agent Docker health check requires review ($status)." >&2
        return 1 ;;
    esac
    remaining=$((deadline - SECONDS))
    if (( i == 30 || remaining <= 0 )); then break; fi
    sleep "$((remaining < 2 ? remaining : 2))"
  done
  echo "Vault Agent Docker health check still starting after polling window; inspect locally." >&2
  return 1
}
