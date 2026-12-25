# OBS private Vault access

VMs 105, 106 and 109 use their second VirtIO devices on pve00. Both NICs use
vmbr3 with firewall=0 so the bridge sees the tap names directly. No uplink,
gateway, DHCP or guest host address is required. Install proxmox/vault-private
in /etc/network/interfaces.d/ and proxmox/vault-private.nft in /etc/network/.
Review MACs and tap names before moving or cloning a guest. The pre-up hook
loads the dedicated nftables bridge table. Verify it after host maintenance.
The existing HTTP listener binds all addresses. The bridge filter must stay
loaded to prevent access to 8200 over this segment. Only these three guests
belong on this bridge. Root or Docker access on OBS can assume its identity.

All three hosts import modules/base/vault-network.nix. On infra the private TLS
timer checks the existing nginx Vault certificate every five minutes and
copies only the Vault pair into the private listener directory. The initial
PKI issuance depends on the local agent. On a completely fresh installation
start local Vault and its infra agent first, run the vault-private-tls service
and recreate Vault once to pick up the additional listener. Later certificate
renewals use SIGHUP. The agent's hosts override resolves vault.home.arpa to
10.50.0.2 inside OBS and Apps agents. The LAN and administrative UI stay unchanged.

## Provisioning

Check for an existing policy and role before creating them. With an authorized
Vault CLI on infra, from docker-compose/infra, use the primary Vault.

```sh
vault policy write obs vault/primary/policies/obs.hcl
vault write auth/approle/role/obs bind_secret_id=false \
  secret_id_bound_cidrs=10.50.0.30/32 token_bound_cidrs=10.50.0.30/32 \
  token_policies=obs
vault read auth/approle/role/obs
```

Transfer the role_id field from auth/approle/role/obs/role-id over trusted
SSH to OBS at docker-compose/obs/vault/agent/file/approle/role_id. Keep it
outside Git. The agent's file and approle directories belong to UID 100,
GID 1000 with mode 0700 and role_id is mode 0600. Do not copy an admin token.

## OBS runtime

Apply the OBS NixOS configuration before starting Docker Compose. The
vault-runtime module creates the token directory and the setgid Grafana
directory on /run (tmpfs). Keep the RoleID on disk across reboots.

Create kv/obs/grafana/env once in Vault KV v2 with two independent random
values named admin_password and secret_key. Back up Vault before relying on
Grafana. Restore the same secret_key with its database to recover encrypted
settings. The admin password initializes a new database only.

Keep the separate OIDC client credential at kv/obs/grafana/oauth under
client_secret. Grafana waits for all three files. The Authentik application
grafana uses confidential client grafana-obs, PKCE, default openid/profile/email
mappings, and strict callback https://grafana.home.arpa/login/generic_oauth.
The application is bound to the Admin identity. Its Grafana organization role
is Admin. The separate local admin login remains available. Update Authentik
and Vault together if rotating this client secret, then restart Grafana.

From the repository root on OBS run

```sh
bash scripts/bootstrap-obs.sh
bash scripts/validate-obs-agent.sh
curl -f http://localhost:9090/-/ready
curl -f http://localhost:3100/ready
```

Allow time for the first render and the Loki ring to become ready. Agent
health checks authentication. The validation script also checks policy and
compares the rendered files with Vault without printing their contents.
Repeat after restarting the Agent. LAN AppRole login should be denied.

Grafana reads only its own directory via group 47300. After a cold boot
Vault must be available for these files to reappear. Prometheus and Loki
start independently. Their published APIs accept unauthenticated writes on
the LAN. Monitor free disk space because retention is time-based.

## Startup and recovery

On OBS, run scripts/bootstrap-obs.sh with Bash to reconcile the stack.
Docker restarts existing containers automatically. Grafana's entrypoint
waits for all three files before running the vendor startup script. During a Vault
outage an already running Grafana retains its local SQLite database and
rendered credentials. After an OBS reboot it waits until the Agent can render.
Use the OBS LAN IP directly when Infra DNS or the proxy is unavailable.

For a fresh Kuma database, the bootstrap script refuses to publish the setup
page. From docker-compose/obs start a temporary instance with
`docker compose run -d --name kuma-setup -p 127.0.0.1:3001:3001 uptime-kuma`.
Access localhost:3001 through SSH port forwarding, create the admin account,
and save its password at kv/obs/uptime-kuma/env under admin_password.
Stop and remove only the temporary container, keeping the named volume.
Rerun bootstrap. Kuma uses its SQLite database independently of Vault.
Do not directly start the initialized profile on an empty volume.
The account check uses the SQLite package bundled in Kuma 1.23.17.
Recheck it before a major upgrade. Changing a stored password in Vault
does not change an existing Grafana or Kuma account.

## Telemetry

Native Alloy reads the system journal and Docker logs and exports host
metrics. Docker socket access gives Alloy host-level privileges.
The OBS timer exports CPU seconds and memory usage every 15 seconds for
Docker containers on systemd cgroup v2. Check node_textfile_scrape_error
and compare container_memory_usage_bytes with docker ps after upgrades.
The endpoints use the OBS static IP to avoid depending on Infra DNS.
Back up both SQLite volumes along with Vault. Use https://grafana.home.arpa and
https://uptime.home.arpa. Both Technitium A records point to the Infra
Nginx IP 192.168.1.21. For a new deployment render the Vault certificates
before loading the Nginx sites. Backend ports still use HTTP, so use SSH
forwarding for private fallback logins.

## Monitoring

Both OBS and Infra import the shared Alloy module. Grafana provisions
Homelab overview and Docker workloads from dashboards/. Prometheus reads
alerts.yml for missing host telemetry, low root disk and failed scrapes.
Inspect /alerts on Prometheus. No external notification receiver is set.
Run bash scripts/obs-monitors.sh on OBS to add missing Kuma service checks
after DNS, trusted HTTPS and the admin account are working. The Vault password is bootstrap-only.
Enter the current password at the hidden terminal prompt. The script uses the
Kuma 1.23 Socket.IO interface and leaves existing monitors untouched.
The in-VM monitors cannot report a total OBS outage while OBS is offline.
