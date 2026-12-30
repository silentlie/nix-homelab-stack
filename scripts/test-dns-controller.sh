#!/usr/bin/env bash
# Exercise only a temporary copy and isolated fixtures. No live env files.
set -euo pipefail
cd "$(dirname "$0")/../docker-compose/infra"
python3 -B -m unittest discover -s dns-feeds
tmp=$(mktemp -d)
net="filter-test-$$"
proxy="$net-proxy"
mock="$net-mock"
cleanup() {
  docker rm -f "$proxy" "$mock" >/dev/null 2>&1 || true
  docker network rm "$net" "$net-egress" >/dev/null 2>&1 || true
  rm -rf "$tmp"
}
trap cleanup EXIT
cp docker-compose.yml dns-controller.yml dns-controller-pilot.yml dns-controller-lan.yml "$tmp/"
mkdir -p "$tmp/nginx/conf.d"
cp nginx/conf.d/{000-map,180-filter}.conf "$tmp/nginx/conf.d/"
cp -r nginx/snippets dns-controller "$tmp/"
cd "$tmp"
for service in authentik vaultwarden postgres filter; do
  mkdir -p "vault/agent/file/$service"
done
touch vault/agent/file/{authentik/authentik,vaultwarden/vaultwarden,postgres/postgres,filter/controller}.env
unset DNS_CONTROLLER_DIGEST
docker compose -p "$net" -f docker-compose.yml -f dns-controller.yml config --images |
  grep -Fx ghcr.io/silentlie/dns-controller@sha256:0f9c0d8b85308b55ec9dae41390c458955dcc2d01598137cbff7c0d5c08b99cb
export DNS_CONTROLLER_DIGEST=$(printf 'a%.0s' {1..64})
docker compose -p "$net" -f docker-compose.yml config --format json > base.json
docker compose -p "$net" -f docker-compose.yml -f dns-controller.yml config --format json |
  jq -e --slurpfile base base.json '
    .services as $s | $base[0].services as $b |
    ($b | has("dns-controller") | not) and
    ($s["vault-agent"].command[:-1] == $b["vault-agent"].command) and
    ($s.nginx.ports == $b.nginx.ports) and
    ($s.technitium == $b.technitium) and
    (($b.postgres.networks | keys) - ($s.postgres.networks | keys) == []) and
    .networks["filter-web"].internal and .networks["filter-db"].internal and
    ($s["dns-controller"] | .read_only and (.ports == null) and
      (.networks | keys == ["filter-db","filter-web"]) and
      (.environment.TRUSTED_PROXY == $s.nginx.networks["filter-web"].ipv4_address))'
pilot=(docker compose -p "$net" -f docker-compose.yml -f dns-controller.yml -f dns-controller-pilot.yml)
unset DNS_PILOT_IPV4
if "${pilot[@]}" config --quiet 2>/dev/null; then echo "Missing pilot address accepted"; exit 1; fi
export DNS_PILOT_IPV4=192.168.1.110
"${pilot[@]}" config --format json | jq -e '
  .services["dns-controller"] |
  .image=="ghcr.io/silentlie/dns-controller@sha256:7b09b0a179d8a8d614d10089c8adae5b9b986f427bfc5ca3972339536fe31c57" and
  .environment.PILOT_IPV4=="192.168.1.110" and
  (.environment.AD_DOMAINS | split(",") | length)==3 and
  (.environment.TRACKING_DOMAINS | split(",") | length)==2'
export VPN_PILOT_IPV6=2001:db8::152
docker compose -p "$net" -f docker-compose.yml -f dns-controller.yml -f dns-controller-lan.yml config --format json |
  jq -e '.networks["dns-lists"].internal and
    (.services.technitium.networks | has("homelab") and has("dns-lists")) and
    (.services["dns-feeds"] | .read_only and (.ports == null) and .networks["dns-lists"].ipv4_address=="10.203.254.242") and
    (.services["dns-controller"] |
    .image=="ghcr.io/silentlie/dns-controller@sha256:957a2a7b72ff0be800c8df7351d3bfab777e83b668757d84f943cc2d36ebe23c" and
    (.environment | has("PILOT_IPV4") | not) and
    .environment.VPN_PILOT_IPV4=="192.168.1.152" and
    .environment.VPN_PILOT_IPV6=="2001:db8::152" and
    .environment.HAGEZI_BASE_URL=="http://10.203.254.242:8080")'
mkdir certs
openssl req -x509 -newkey rsa:2048 -nodes -days 1 -subj /CN=filter.home.arpa \
  -addext subjectAltName=DNS:filter.home.arpa -keyout certs/filter.key -out certs/filter.crt 2>/dev/null
cp certs/filter.crt certs/ca.crt
sudo chown 100:1000 certs/filter.key
sudo chmod 0640 certs/filter.key
echo 'upstream technitium-ui { server dns-controller:5380; }' > nginx/conf.d/010-upstreams.conf
cat > mock.conf <<'EOF'
server {
  listen 8080;
  location / { return 200 "$http_x_real_ip"; }
}
server {
  listen 5380;
  location / { return 200 "$request_method $request_uri"; }
}
EOF
# Reserve the live Authentik range to catch conflicting bridge assignments.
docker network create --internal --subnet 172.31.0.0/16 "$net-egress"
subnet=$(docker compose -p "$net" -f docker-compose.yml -f dns-controller.yml config --format json | jq -er '.networks["filter-web"].ipam.config[0].subnet')
docker network create --internal --subnet "$subnet" "$net"
docker run -d --name "$mock" --network "$net" --ip 10.203.254.251 --network-alias dns-controller \
  -v "$tmp/mock.conf:/etc/nginx/conf.d/default.conf:ro" nginx:alpine
docker run -d --group-add 1000 --cap-drop ALL --cap-add NET_BIND_SERVICE --cap-add CHOWN --cap-add SETUID --cap-add SETGID --name "$proxy" --network "$net" --ip 10.203.254.250 --network-alias filter.home.arpa \
  -v "$tmp/nginx/conf.d:/etc/nginx/conf.d:ro" -v "$tmp/snippets:/etc/nginx/snippets:ro" \
  -v "$tmp/dns-controller/portal.conf:/etc/nginx/conf.d/180-filter.conf:ro" \
  -v "$tmp/certs:/etc/nginx/certs:ro" nginx:alpine
for i in {1..15}; do
  if docker exec "$proxy" wget --no-check-certificate -qO- --header='Host: filter.home.arpa' \
    --header='X-Real-IP: 192.168.1.99' https://127.0.0.1/api/device | grep -Fx 127.0.0.1; then
    break
  fi
  if (( i == 15 )); then docker logs "$proxy"; exit 1; fi
  sleep 1
done
docker exec "$proxy" nginx -t
# Probe from the controller network namespace with TLS verification.
probe() {
  docker run --rm --network "container:$mock" -v "$tmp/certs/filter.crt:/ca.pem:ro" \
    curlimages/curl:8.12.1 --cacert /ca.pem --max-time 5 -sS "$@"
}
api=https://filter.home.arpa:8443/api/apps/config
probe -f "$api/get?name=test" | grep -Fx 'GET /api/apps/config/get?name=test'
probe -f -d config=test "$api/set" | grep -Fx 'POST /api/apps/config/set'
[[ "$(probe -o /dev/null -w '%{http_code}' "$api/set")" == 403 ]]
[[ "$(probe -o /dev/null -w '%{http_code}' "$api/other")" == 404 ]]
alias_api=https://filter.home.arpa:8443/api/firewall/alias_util
[[ "$(probe -o /dev/null -w '%{http_code}' "$alias_api/add/VPN_CLIENTS")" == 405 ]]
[[ "$(probe -o /dev/null -w '%{http_code}' "$alias_api/list/OTHER")" == 404 ]]
[[ "$(probe -o /dev/null -w '%{http_code}' "$alias_api/flush/VPN_CLIENTS")" == 404 ]]
ovpn_api=https://filter.home.arpa:8443/api/openvpn
[[ "$(probe -o /dev/null -w '%{http_code}' "$ovpn_api/instances/get/00000000-0000-0000-0000-000000000000")" == 404 ]]
[[ "$(probe -o /dev/null -w '%{http_code}' "$ovpn_api/instances/set/eab8c531-4a36-4b4a-870a-91f5144359ec")" == 405 ]]
[[ "$(probe -o /dev/null -w '%{http_code}' "$ovpn_api/service/reconfigure")" == 403 ]]
[[ "$(probe -o /dev/null -w '%{http_code}' https://filter.home.arpa/api/device)" == 403 ]]
