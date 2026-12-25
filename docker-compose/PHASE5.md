# Phase 5 rollout

The commit changes no live services by itself. Deploy during a maintenance
window. The Nginx config directories are bind-mounted, so a checkout on
Infra can affect the next automatic certificate reload. Stage outside the
live checkout until the window starts.

## Network boundaries

Each of vault, authentik and vaultwarden has an internal web bridge with
Nginx, an internal database bridge with PostgreSQL, and an outbound bridge.
The Authentik worker joins only its database and outbound bridges. Docker
DNS provides service names. On the Vault and Vaultwarden web bridges the
authentik.home.arpa alias resolves to Nginx, keeping OIDC on trusted HTTPS.
Nginx resolves changing Authentik and Vault addresses through Docker DNS.
The existing Technitium, transit, Agent and cross-VM Vault paths remain.
Outbound bridges can still reach published LAN endpoints. Network separation
does not replace PostgreSQL roles or service authentication.

## Cutover and rollback

1. Record the current revision and image IDs, confirm backups and test a
   direct SSH session by IP. Verify the Agent, transit unseal, certificate
   files and PostgreSQL before starting. Retain previous Compose and Nginx
   files and all volumes. Do not run compose down or prune.
2. In docker-compose/infra, use the temporary override to retain the
   original db bridge alongside the three new bridges. Verify the merged
   configuration includes all four networks on PostgreSQL before running
   `docker compose -f docker-compose.yml -f compose.migration.yml up -d --no-deps postgres`. Wait for readiness and existing clients
   to reconnect. Attach Nginx to the three new web bridges through Compose
   before migrating applications. Verify nginx -t and the existing routes.
3. Recreate Vault, Authentik, its worker and Vaultwarden individually with
   --no-deps, checking each health endpoint and database connection before
   proceeding. Verify Vault automatically unseals, both Agents renew and
   certificates are still issued. Check Authentik login to Vaultwarden,
   Vault and Grafana plus local fallback. Reconcile PostgreSQL without the
   override when every client has moved. Expect brief reconnection periods.
4. Switch the NixOS configurations on Infra and OBS. Check the two timers
   on Infra and container timer on OBS. Run scripts/validate-infra-networks.sh
   on Infra and scripts/validate-obs-agent.sh on OBS with Bash. Check that
   unrelated apps cannot resolve one another directly on private bridges.
   Remove the old infra_db only after checking it has zero endpoints and
   the rollback window is closed.
5. On OBS re-create Prometheus to refresh the file bind mount and verify
   /rules. Grafana discovers the dashboard directory automatically.
   Run scripts/obs-monitors.sh with Bash in a terminal and enter the current
   Kuma password at the hidden prompt. It groups only matching ungrouped
   original checks, adds TCP checks for the three appliances and checks
   DNS through Technitium. TCP checks establish port reachability only.
6. Confirm dashboards, both hosts, the 14 rules and Kuma history. Check the
   12-hour expiry threshold against on-disk leaf certificates and verify
   actual HTTPS chains after renewal. Test a reversible monitor failure
   and recovery. Alerts stay local. No webhook, SMTP or Alertmanager
   receiver is configured. A total OBS outage needs an independent probe.

If a service fails, keep the dual database attachment while restoring the
previous Compose and Nginx files and reverting migrated clients in reverse
order. Reconcile PostgreSQL last, validate and reload Nginx and recheck SSO.
Restore the previous NixOS generation on any affected VM. Keep the previous
rules and dashboards for rollback. Preserve all databases and secret files.

## Metrics

The shared Docker collector runs every 15 seconds. Infra collects service
statistics every 30 seconds without new passwords or exposed metrics ports.
Vault request counts cover the proxy only. The Nginx log window covers
proxied locations using proxy-common.conf. Idle servers may have no samples.
The proxy alert requires five or more errors and over 5% failures for two
minutes. Proxmox storage and VM dashboards need Phase 4 exporter data.
Alloy disconnection is detected through missing host samples. Prometheus
cannot alert on its own outage while offline.
