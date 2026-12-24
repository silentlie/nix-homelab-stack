set -euo pipefail
cd /run/obs-metrics
# Include exited containers and preserve restart counters while Docker retains them.
{
cat <<'METRICS'
# HELP docker_container_restarts_total Docker restart count since creation.
# TYPE docker_container_restarts_total counter
# HELP docker_container_running One if the container is running.
# TYPE docker_container_running gauge
# HELP docker_container_healthy One if the configured health check passes.
# TYPE docker_container_healthy gauge
# HELP container_cpu_usage_seconds_total CPU time consumed by the current cgroup.
# TYPE container_cpu_usage_seconds_total counter
# HELP container_memory_usage_bytes Memory used by the current cgroup.
# TYPE container_memory_usage_bytes gauge
# HELP obs_container_collection_timestamp_seconds Unix time of the last completed Docker snapshot.
# TYPE obs_container_collection_timestamp_seconds gauge
METRICS
docker ps -aq --no-trunc | xargs -r docker inspect --format '{{.Name}} {{.RestartCount}} {{.State.Running}} {{if .State.Health}}{{.State.Health.Status}}{{else}}none{{end}} {{.State.Status}}' |
awk '$5 != "removing" {
  sub("^/", "", $1)
  printf "docker_container_restarts_total{container=\"%s\"} %d\n", $1, $2
  printf "docker_container_running{container=\"%s\"} %d\n", $1, ($3=="true")
  if ($4!="none") printf "docker_container_healthy{container=\"%s\"} %d\n", $1, ($4=="healthy")
}'
# Only publish complete snapshots. Docker names cannot contain quotes.
docker ps --no-trunc --format '{{.ID}} {{.Names}}' |
while read -r id name; do
  dir="/sys/fs/cgroup/system.slice/docker-$id.scope"
  [ -r "$dir/cpu.stat" ] && [ -r "$dir/memory.current" ] || continue
  awk -v name="$name" '$1=="usage_usec" {
    printf "container_cpu_usage_seconds_total{container=\"%s\"} %.6f\n", name, $2/1000000
  }' "$dir/cpu.stat"
  printf 'container_memory_usage_bytes{container="%s"} %s\n' "$name" "$(cat "$dir/memory.current")"
done
echo "obs_container_collection_timestamp_seconds $(date +%s)"
} > containers.tmp
mv containers.tmp containers.prom
