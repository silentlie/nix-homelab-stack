# OBS private Vault access

VM 105 and VM 106 use their second VirtIO devices on pve00. Both NICs use
vmbr3 with firewall=0 so the bridge sees the tap names directly. No uplink,
gateway, DHCP or guest host address is required. Install proxmox/vault-private
in /etc/network/interfaces.d/ and proxmox/vault-private.nft in /etc/network/.
Review MACs and tap names before moving or cloning a guest. The pre-up hook
loads the dedicated nftables bridge table. Verify it after host maintenance.
The existing HTTP listener binds all addresses. The bridge filter must stay
loaded to prevent access to 8200 over this segment. Only the two guests
belong on this bridge. Root or Docker access on OBS can assume its identity.

Both hosts import modules/base/vault-network.nix. On infra the private TLS
timer checks the existing nginx Vault certificate every five minutes and
copies only the Vault pair into the private listener directory. The initial
PKI issuance depends on the local agent. On a completely fresh installation
start local Vault and its infra agent first, run the vault-private-tls service
and recreate Vault once to pick up the additional listener. Later certificate
renewals use SIGHUP. The agent's hosts override resolves vault.home.arpa to
10.50.0.2 only inside OBS Agent. The LAN and administrative UI stay unchanged.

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

From the repository root on OBS run

```sh
docker compose -f docker-compose/obs/docker-compose.yml up -d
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

Keep the phase3b profile off until Grafana startup checks, datasource
provisioning and the initial Uptime Kuma account setup are ready.
