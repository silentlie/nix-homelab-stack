#!/usr/bin/env bash
# Optional capacity test. Only use on a disposable Linux Docker host.
set -euo pipefail
cd "$(dirname "$0")/../docker-compose/infra"
net="feeds-test-$$"
server="$net-server"
cache=$(mktemp -d)
cleanup() {
  docker logs "$net-cache" 2>&1 | tail -15 || true
  docker rm -fv "$server" "$net-cache" >/dev/null 2>&1 || true
  docker network rm "$net" >/dev/null || true
  sudo rm -f "$cache"/{pro,tif,nsfw,gambling}.{txt,part}
  sudo rmdir "$cache"
}
trap cleanup EXIT
docker network create "$net"
sudo chown 65534:65534 "$cache"
image=$(awk '/image: python:/{print $2}' dns-controller-lan.yml)
docker run -d --name "$net-cache" --network "$net" --read-only --memory=96m \
  --user 65534:65534 --cap-drop ALL -v "$cache:/data" \
  -v "$PWD/dns-feeds/server.py:/app/server.py:ro" "$image" python -B /app/server.py
password=$(openssl rand -hex 24)
docker run -d --name "$server" --network "$net" --memory=640m \
  -e DNS_SERVER_DOMAIN=lab.test -e DNS_SERVER_ADMIN_PASSWORD="$password" technitium/dns-server:latest
ip() { docker inspect -f '{{range .NetworkSettings.Networks}}{{.IPAddress}}{{end}}' "$1"; }
dns=$(ip "$server")
subnet=$(docker network inspect -f '{{(index .IPAM.Config 0).Subnet}}' "$net")
curl_opts=(-fsS --noproxy "*" --max-time 60)
login() {
  token=$(curl "${curl_opts[@]}" --retry 10 --retry-delay 2 --retry-connrefused \
  "$base/user/login" -d user=admin -d "pass=$password" | jq -er '.token')
}
api() {
  local path=$1
  shift
  curl "${curl_opts[@]}" -H "Authorization: Bearer $token" "$base/$path" "$@" |
    jq -ec 'if .status=="ok" then .response else error(.errorMessage // .status) end'
}
base="http://$dns:5380/api"
login

name='Advanced Blocking'
app=$(api apps/listStoreApps | jq -ec '.storeApps[] | select(.name=="Advanced Blocking")')
echo "Testing $name $(jq -r .version <<<"$app")"
url=$(jq -er '.url | select(startswith("https://download.technitium.com/"))' <<<"$app")
api apps/downloadAndInstall --data-urlencode "name=$name" --data-urlencode "url=$url"
get() { api apps/config/get --data-urlencode "name=$name" | jq -ec '.config|fromjson'; }
put() {
  api apps/config/set --data-urlencode "name=$name" --data-urlencode "config=$1" >/dev/null || return 1
  jq -e --argjson want "$1" '.==$want' <<<"$(get)" >/dev/null
}
baseline=$(get | jq -c --arg net "$subnet" '
  .enableBlocking=true | .localEndPointGroupMap={} | .networkGroupMap={($net):"default"} |
  .groups=[.groups[0] | .name="default" | .enableBlocking=true | .blockAsNxDomain=true |
  .blocked=["enforced.policy.example.net"] | .allowed=[] | .blockedRegex=[] | .allowedRegex=[] |
  with_entries(if (.key|endswith("Urls")) then .value=[] else . end)]')
put "$baseline"
mirror="http://$(ip "$net-cache"):8080"
curl -fsS --retry 60 --retry-all-errors --retry-delay 3 "$mirror/healthy" | jq .
put "$(jq -c --arg root "$mirror" '.groups[0].blockListUrls=(["pro","tif","nsfw","gambling"]|map($root+"/"+.+".txt"))' <<<"$baseline")"
pid=$(docker inspect -f '{{.State.Pid}}' "$net-cache")
for name in pro tif nsfw gambling; do
  sample=$(sudo awk '!/^#/{print;exit}' "$cache/$name.txt")
  for i in {1..60}; do
    if sudo nsenter -t "$pid" -n dig @"$dns" "$sample." TXT +short +time=2 +tries=1 | grep -q 'source=advanced-blocking-app'; then break; fi
    sleep 1
  done
  test "$i" -lt 60
  echo "$name sample blocked"
done
docker stats --no-stream "$server" "$net-cache"
docker exec "$server" cat /sys/fs/cgroup/memory.peak
