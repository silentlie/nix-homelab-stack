#!/usr/bin/env bash
# Run on OBS after Kuma initialization. Group the original seven checks and add missing targets.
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
  const defaults = {
    url: "https://", method: "GET", interval: 60, retryInterval: 60,
    maxretries: 2, timeout: 15, maxredirects: 5, accepted_statuscodes: ["200-299"],
    notificationIDList: {}, ignoreTls: false, active: true, parent: null
  };
  const add = async data => {
    const result = await call("add", {...defaults, ...data});
    console.log("Added", data.name);
    return result.monitorID;
  };
  const groups = {};
  for (const name of ["Infra", "OBS", "Network and storage"]) {
    const group = existing.find(m => m.type === "group" && m.name === name && !m.parent);
    groups[name] = group ? group.id : await add({type:"group", name});
    if (!groups[name]) process.exit(1);
  }
  for (const [name, url] of Object.entries(checks)) {
    const parent = groups[["Grafana", "Loki", "Prometheus"].includes(name) ? "OBS" : "Infra"];
    const old = existing.find(m => m.type === "http" && m.url === url);
    if (!old) {
      await add({name, url, type:"http", parent});
    } else if (!old.parent && old.name === name) {
      const {monitor} = await call("getMonitor", old.id);
      if (monitor.parent || monitor.url !== url || monitor.name !== name) continue;
      await call("editMonitor", {...monitor, parent});
      console.log("Grouped", name);
    }
  }
  const parent = groups["Network and storage"];
  for (const [name, hostname, port] of [
    ["Proxmox", "192.168.1.10", 8006],
    ["OPNsense", "192.168.1.1", 443],
    ["TrueNAS", "192.168.1.7", 443]
  ]) {
    if (!existing.some(m => m.type === "port" && m.hostname === hostname && Number(m.port) === port))
      await add({type:"port", name, hostname, port, parent});
  }
  for (const hostname of ["grafana.home.arpa", "uptime.home.arpa", "authentik.home.arpa"]) {
    const resolver = "192.168.1.20";
    if (!existing.some(m => m.type === "dns" && m.hostname === hostname && m.dns_resolve_server === resolver && m.dns_resolve_type === "A"))
      await add({type:"dns", name:"DNS " + hostname, hostname, dns_resolve_server:resolver,
        port:53, dns_resolve_type:"A", parent:groups.Infra});
  }
  process.exit(0);
});'
