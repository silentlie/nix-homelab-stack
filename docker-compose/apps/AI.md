# Offline Hermes transport check

Run on Apps from /etc/nixos/docker-compose/apps. Keep the project separate
from compose.vault.yml and the deferred storage applications.

    docker compose -p apps-ai -f compose.ai.yml up -d --wait
    docker compose -p apps-ai -f compose.ai.yml run --rm hermes -z "Check local transport" --provider headroom --model gpt-4o-mini

For interactive use run the same command without arguments after hermes.
The model name and key are placeholders. Only the local mock responds,
always with APPS_LOCAL_OK. This checks transport, not compression quality.
The two internal networks publish no ports. Keep real credentials out of
this stack. For a fresh volume initialize /opt/data with UID/GID 10000
before the first CLI run.

## Private paths

- apps-ai_agent connects the on-demand Hermes CLI to Headroom on 8787.
- apps-ai_upstream connects Headroom to the test responder on 8080.
- Both networks are internal. Neither service publishes host ports.
- The separate Apps Vault Agent uses ens19 on vmbr3. Proxmox permits
  10.50.0.40 to reach Infra Vault at 10.50.0.2:8202 with TLS and the
  matching ARP and reply traffic. See proxmox/vault-private.nft before
  changing MAC addresses, interface numbers, VM IDs or bridge placement.

From the repo root on Apps run bash scripts/validate-apps-networks.sh.
If the agent is stopped, this uses a temporary container to check TLS.
A missing token leaves AppRole authentication unverified.
