#!/usr/bin/env bash
# Run on OBS after Kuma initialization. Only add missing URLs.
set -euo pipefail
docker exec vault-agent sh -ec '
  export VAULT_TOKEN=$(cat /run/secrets/vault-agent/token)
  vault kv get -mount=kv -field=admin_password obs/uptime-kuma/env
' | docker exec -i uptime-kuma node -e '
const password = require("fs").readFileSync(0, "utf8").trim();
if (!password) process.exit(1);
const socket = require("socket.io-client").io("http://127.0.0.1:3001");
const checks = {
  Grafana: "https://grafana.home.arpa/api/health",
  Authentik: "https://authentik.home.arpa/-/health/ready/",
  Vault: "https://vault.home.arpa/v1/sys/health",
  Vaultwarden: "https://vaultwarden.home.arpa/alive",
  Technitium: "https://technitium.home.arpa/",
  Loki: "http://loki:3100/ready",
  Prometheus: "http://prometheus:9090/-/ready",
};
const list = new Promise(resolve => socket.once("monitorList", resolve));
const call = (event, data) => new Promise(resolve => socket.emit(event, data, result => {
  if (!result.ok) { console.error(event, "failed"); process.exit(1); }
  resolve(result);
}));
setTimeout(() => process.exit(2), 30000);
socket.once("connect", async () => {
  await call("login", {username: "admin", password});
  const existing = Object.values(await list);
  for (const [name, url] of Object.entries(checks)) {
    if (existing.some(m => m.url === url)) continue;
    await call("add", {
      name, url, type: "http", method: "GET", interval: 60, retryInterval: 60,
      maxretries: 2, timeout: 15, maxredirects: 5, accepted_statuscodes: ["200-299"],
      notificationIDList: {}, ignoreTls: false, active: true, parent: null
    });
    console.log("Added", name);
  }
  process.exit(0);
});'
