set -euo pipefail
cd /run/obs-metrics

# Never publish a partial collector response. No database password or Vault token.
collect() {
  local name=$1
  shift
  if "$@" > "$name.tmp"; then
    cat "$name.tmp"
    echo "infra_collector_up{service=\"$name\"} 1"
  else
    echo "infra_collector_up{service=\"$name\"} 0"
  fi
}

postgres_stats() {
  timeout 5 docker exec -u postgres postgres psql -XAt -v ON_ERROR_STOP=1 -d postgres -c "
    SELECT format('infra_pg_connections{database=\"%s\"} %s',datname,numbackends)
      || chr(10) || format('infra_pg_transactions_total{database=\"%s\"} %s',datname,xact_commit+xact_rollback)
      || chr(10) || format('infra_pg_database_bytes{database=\"%s\"} %s',datname,pg_database_size(datname))
    FROM pg_stat_database WHERE datname IN ('postgres','authentik','vaultwarden')"
}

vault_stats() {
  timeout 5 docker exec vault wget -qO- 'http://127.0.0.1:8200/v1/sys/health?sealedcode=200&uninitcode=200&standbyok=true' |
    jq -er 'select(.sealed != null) | "infra_vault_sealed \(if .sealed then 1 else 0 end)\ninfra_vault_initialized \(if .initialized then 1 else 0 end)"'
}

auth_stats() {
  timeout 5 docker exec authentik curl -fsS http://127.0.0.1:9300/metrics |
    awk '/^authentik_main_request_duration_seconds_count[{ ]/ {n+=$2}
         /^authentik_main_request_duration_seconds_sum[{ ]/ {s+=$2}
         END {printf "infra_authentik_requests_total %d\ninfra_authentik_request_seconds_total %f\n",n,s}'
}

nginx_stats() {
  timeout 5 docker exec nginx wget -qO- http://127.0.0.1:8081/status |
    awk 'NR==1 {print "infra_nginx_active_connections",$3}
         NR==3 {print "infra_nginx_requests_total",$3}' || return 1
  timeout 5 docker logs --since 60s nginx 2>/dev/null |
    awk 'NF>=4 && $(NF-3)=="obs" && $(NF-2) ~ /^[a-z0-9.-]+$/ && $(NF-1) ~ /^[0-9][0-9][0-9]$/ {
      h=$(NF-2); n[h]++; elapsed[h]+=$NF; if ($(NF-1)>=500) errors[h]++
    } END {
      for(h in n) {
        printf "infra_proxy_requests_1m{server=\"%s\"} %d\n",h,n[h]
        printf "infra_proxy_errors_1m{server=\"%s\"} %d\n",h,errors[h]
        printf "infra_proxy_mean_seconds_1m{server=\"%s\"} %f\n",h,elapsed[h]/n[h]
      }
    }'
}

cert_stats() {
  local file expiry
  for file in /etc/nixos/docker-compose/infra/vault/agent/file/certs/*.crt; do
    expiry=$(openssl x509 -in "$file" -noout -enddate) || return 1
    expiry=$(date -d "$(echo "$expiry" | cut -d= -f2-)" +%s) || return 1
    printf 'infra_certificate_expiry_seconds{certificate="%s"} %s\n' "$(basename "$file" .crt)" "$expiry"
  done
}

{
cat <<'METRICS'
# HELP infra_collector_up One if the service probe succeeded.
# TYPE infra_collector_up gauge
# HELP infra_pg_connections Active database backends including idle connections.
# TYPE infra_pg_connections gauge
# HELP infra_pg_transactions_total Committed and rolled back transactions.
# TYPE infra_pg_transactions_total counter
# HELP infra_pg_database_bytes Total disk usage of the database.
# TYPE infra_pg_database_bytes gauge
# HELP infra_vault_sealed One if Vault is sealed.
# TYPE infra_vault_sealed gauge
# HELP infra_vault_initialized One if Vault is initialized.
# TYPE infra_vault_initialized gauge
# HELP infra_authentik_requests_total Requests observed by Authentik.
# TYPE infra_authentik_requests_total counter
# HELP infra_authentik_request_seconds_total Cumulative Authentik request time.
# TYPE infra_authentik_request_seconds_total counter
# HELP infra_nginx_active_connections Current Nginx client connections.
# TYPE infra_nginx_active_connections gauge
# HELP infra_nginx_requests_total Requests handled by Nginx.
# TYPE infra_nginx_requests_total counter
# HELP infra_proxy_requests_1m Proxied requests logged in the last minute.
# TYPE infra_proxy_requests_1m gauge
# HELP infra_proxy_errors_1m Proxied HTTP 5xx responses in the last minute.
# TYPE infra_proxy_errors_1m gauge
# HELP infra_proxy_mean_seconds_1m Mean proxy duration in the last minute.
# TYPE infra_proxy_mean_seconds_1m gauge
# HELP infra_certificate_expiry_seconds Unix expiry time of the certificate on disk.
# TYPE infra_certificate_expiry_seconds gauge
# HELP infra_collection_timestamp_seconds Unix time of the last Infra probe cycle.
# TYPE infra_collection_timestamp_seconds gauge
METRICS
  collect postgres postgres_stats
  collect vault vault_stats
  collect authentik auth_stats
  collect nginx nginx_stats
  collect certificates cert_stats
  echo "infra_collection_timestamp_seconds $(date +%s)"
} > infra.tmp
mv infra.tmp infra.prom
