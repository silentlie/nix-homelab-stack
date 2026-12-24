set -euo pipefail
cd /run/obs-metrics
# Only publish complete snapshots. Docker names cannot contain quotes.
docker ps --no-trunc --format '{{.ID}} {{.Names}}' |
while read -r id name; do
  dir="/sys/fs/cgroup/system.slice/docker-$id.scope"
  [ -r "$dir/cpu.stat" ] && [ -r "$dir/memory.current" ] || continue
  awk -v name="$name" '$1=="usage_usec" {
    printf "container_cpu_usage_seconds_total{container=\"%s\"} %.6f\n", name, $2/1000000
  }' "$dir/cpu.stat"
  printf 'container_memory_usage_bytes{container="%s"} %s\n' "$name" "$(cat "$dir/memory.current")"
done > containers.tmp
mv containers.tmp containers.prom
