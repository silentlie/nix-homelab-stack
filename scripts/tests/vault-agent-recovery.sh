#!/usr/bin/env bash
# Isolated regression tests: fake Docker and sleep; no real credentials.
set -euo pipefail
source "$(dirname -- "${BASH_SOURCE[0]}")/../lib/vault-agent-recovery.sh"
tmp=$(mktemp -d)
trap 'rm -rf -- "$tmp"' EXIT

timeout() { shift; "$@"; }
sleep() { :; }

docker() {
  local command=$1
  shift
  case "$command" in
    inspect)
      case "$2" in
        *State.Health*)
          case "$scenario" in
            health-healthy) echo "running healthy" ;;
            health-settles)
              if [[ -f "$tmp/health-seen" ]]; then
                echo "running healthy"
              else
                touch "$tmp/health-seen"
                echo "running starting"
              fi ;;
            health-starting) echo "running starting" ;;
            health-unhealthy) echo "running unhealthy" ;;
            health-stopped) echo "exited none" ;;
            health-no-check) echo "running none" ;;
            health-missing) return 1 ;;
            *) return 99 ;;
          esac ;;
        *State.Status*)
          case "$scenario" in
            stopped) echo exited ;;
            missing) return 1 ;;
            *) echo running ;;
          esac ;;
        *State.StartedAt*) echo mock-start ;;
        *) return 99 ;;
      esac ;;
    logs)
      case "$scenario" in
        healthy|stale-token|stale-token-recovery) echo "authentication successful" ;;
        recover)
          if [[ -f "$tmp/restarted" ]]; then echo "authentication successful"; fi ;;
        *) echo "error authenticating" ;;
      esac ;;
    exec)
      if [[ "$*" == *'vault status'* ]]; then
        [[ "$scenario" != dns ]]
      elif [[ "$*" == *'vault token lookup'* ]]; then
        case "$scenario" in
          healthy|no-auth-log) return 0 ;;
          recover|stale-token-recovery) [[ -f "$tmp/restarted" ]] ;;
          *) return 1 ;;
        esac
      else
        return 99
      fi ;;
    restart)
      printf 'restart\n' >> "$tmp/restarts"
      [[ "$scenario" != restart-fails ]] || return 1
      touch "$tmp/restarted" ;;
    *) return 99 ;;
  esac
}

run_case() {
  scenario=$1
  local expected_rc=$2 expected_restarts=$3 rc=0 count
  rm -f "$tmp/restarted" "$tmp/restarts"
  : > "$tmp/restarts"
  recover_vault_agent >"$tmp/output" 2>&1 || rc=$?
  count=$(wc -l < "$tmp/restarts")
  if [[ "$rc" != "$expected_rc" || "$count" != "$expected_restarts" ]]; then
    cat "$tmp/output" >&2
    printf 'FAIL %s: status=%s restarts=%s\n' "$scenario" "$rc" "$count" >&2
    exit 1
  fi
  printf 'PASS %s (status=%s, restarts=%s)\n' "$scenario" "$rc" "$count"
}

run_case healthy 0 0
run_case recover 0 1
run_case dns 1 0
run_case persistent 1 1
run_case stale-token 1 1
run_case stale-token-recovery 0 1
run_case no-auth-log 1 1
run_case stopped 1 0
run_case missing 1 0
run_case restart-fails 1 1

run_health_case() {
  scenario=$1
  local expected_rc=$2 rc=0
  rm -f "$tmp/health-seen" "$tmp/restarts"
  : > "$tmp/restarts"
  wait_vault_agent_health >"$tmp/output" 2>&1 || rc=$?
  if [[ "$rc" != "$expected_rc" || -s "$tmp/restarts" ]]; then
    cat "$tmp/output" >&2
    printf 'FAIL %s: status=%s\n' "$scenario" "$rc" >&2
    exit 1
  fi
  if [[ "$scenario" == health-settles && ! -f "$tmp/health-seen" ]]; then
    echo "FAIL health-settles did not observe starting" >&2
    exit 1
  fi
  printf 'PASS %s (status=%s, restarts=0)\n' "$scenario" "$rc"
}

run_health_case health-healthy 0
run_health_case health-settles 0
run_health_case health-starting 1
run_health_case health-unhealthy 1
run_health_case health-stopped 1
run_health_case health-no-check 1
run_health_case health-missing 1
