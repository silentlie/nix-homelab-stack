# LAN DNS controller

The overlay pins [v1.0.0](https://github.com/silentlie/dns-controller/actions/runs/52016332382) by digest. Override DNS_CONTROLLER_DIGEST only for a verified upgrade or rollback.

The overlay adds `https://filter.home.arpa` to the existing infra Nginx at
192.168.1.21. The ordinary Compose file leaves the portal off. The empty
180-filter.conf reserves a mount point inside the read-only configuration.
No public router, host port, DHCP, MAC or SSO integration is involved.
Nginx overwrites the client address. Any device using an address inherits
its settings. Restrict this to trusted clients on 192.168.1.0/24.

The controller uses two internal Docker networks. Only Nginx shares
filter-web with it. A private Nginx listener on that bridge terminates TLS
for two Technitium API routes and forwards to the existing HTTP upstream.
The bearer token travels on that internal HTTP hop. Restrict access to
the homelab bridge and Docker daemon. Only central PostgreSQL shares
filter-db with the controller. Its local bridge connection uses password
authentication without TLS. Vault Agent renders an agent-owned env file.
Docker administrators can read container environments.

## Before change approval

* In an isolated checkout run `bash scripts/test-dns-controller.sh` on a
  disposable Linux Docker host with Compose v2.39.4 or newer, jq and
  OpenSSL. This tests both Compose configurations, TLS with a mock
  upstream, header replacement, private routes and LAN restrictions.
  Run the [controller lab](https://github.com/silentlie/dns-controller)
  separately for PostgreSQL, DNS answers and browser tests.
* Check for route or Docker subnet conflicts with 10.203.254.248/29.
  Check the existing Vault PKI nginx role allows filter.home.arpa and
  that clients trust the root CA. Confirm the Infra VM is amd64.
* Verify the image digest against the successful release workflow and
  ensure the VM can pull the GHCR package. If private, provision a
  read-only package credential. Preserve the previous digest and checkout.
* Confirm Advanced Blocking is installed before configuring the view-only token. Stop if missing. Installation requires separate resolver change approval. Require an enabled base group covering
  each participating subnet, empty localEndPointGroupMap, no conflicting
  host mappings and exclusive use of the dns-controller- group prefix.
  Confirm real IPv4 identity at both Nginx and Technitium. DoH clients
  whose requests appear to come from a shared proxy are unsuitable.
* Obtain approval for a maintenance window. Joining the bridges can
  recreate central PostgreSQL and Nginx and interrupt other applications.
  Rehearse backups and restoration away from the live stack first.

## Approved setup

1. Export the full Advanced Blocking app configuration and the resolver
   backup to encrypted off-host storage. Record DNS answers from two
   clients for a mandatory block, an optional block and a positive lookup.
   Preserve the base Compose configuration, Vault policy and KV versions.
   Freeze other app configuration writers for the cutover.
2. From `docker-compose/infra`, use the existing PostgreSQL administrator
   session (`docker compose exec -u postgres postgres psql -U postgres -d postgres`).
   Create a dedicated owner with a random 64-character hex password from
   your password manager. Use the interactive password prompt.

   ```sql
   CREATE ROLE dns_controller LOGIN NOSUPERUSER NOCREATEDB NOCREATEROLE;
   \password dns_controller
   CREATE DATABASE dns_controller OWNER dns_controller;
   REVOKE ALL ON DATABASE dns_controller FROM PUBLIC;
   ```

3. Create a dedicated Technitium token with Apps View only. In Vault
   KV v2 path `kv/dns-controller/env` store four single-line strings
   `db_password`, `token`, `ad_domains`, `tracking_domains`. Set both
   domain strings to empty for the first stage. Do not insert quotes,
   line breaks or shell expansions. Add the read permission in
   `vault/primary/policies/filter.hcl` to the existing infra agent policy (`infra-vault-agent`),
   preserving its other grants and AppRole restrictions. Check that the
   agent can issue the certificate and read the KV entry.
4. Use the same Compose project as existing infra. Keep both files in
   future infra operations while enabled. For an override store the verified 64 hex
   characters after sha256 in DNS_CONTROLLER_DIGEST in the private
   infra .env. Confirm the active agent runs as 100:1000 first. The empty file lets Compose parse before the initial
   render. Run as the privileged infra operator.

   ```bash
   dc() { docker compose -f docker-compose.yml -f dns-controller.yml "$@"; }
   install -d -o 100 -g 1000 -m 0700 vault/agent/file/filter
   test -e vault/agent/file/filter/controller.env || install -o 100 -g 1000 -m 0600 /dev/null vault/agent/file/filter/controller.env
   dc config --quiet
   dc pull dns-controller
   dc up -d --no-deps vault-agent
   ```

   Wait for nonempty `vault/agent/file/filter/controller.env` (0600),
   `certs/filter.key` (group 1000, 0640), `certs/filter.crt` and
   `certs/ca.crt` under the agent file directory. Verify the cert chain,
   host name and key permissions. Check that the empty lists omitted
   AD_DOMAINS and TRACKING_DOMAINS from the rendered file. Avoid printing
   the file or unredacted Compose output. Confirm the disposable proxy
   checks passed on this exact revision before cutover.

   ```bash
   dc up -d --no-deps --wait postgres
   dc up -d --no-deps --wait nginx
   dc exec nginx nginx -t
   dc up -d --no-deps --wait dns-controller
   dc exec nginx wget -S -O /dev/null http://dns-controller:8080/health/ready
   ```

   Require HTTP 204. Check other database clients, DoH and all existing
   Nginx services after recreation. Refresh upstream IPs if needed.
   Publish the internal A record only after checking the portal using
   a temporary hosts entry from an approved test device.

## Acceptance and monitoring

Check HTTPS certificate trust, installation, offline recovery, and
`/api/device` from two LAN clients. Send a forged X-Real-IP and verify
each response still reports the actual source. Verify non-LAN denial.
Readiness in this stage checks database and API access. Saves can still
persist pending changes. Review those rows before enabling enforcement.

After explicit approval for DNS writes, replace the token with a dedicated
Apps View + Modify token and set ad_domains to the approved comma-separated
list. Optionally set tracking_domains. Wait for Vault rendering, then run
`dc up -d --no-deps --force-recreate --wait dns-controller`. Repeat this
after secret rotation or CA replacement. A restart alone retains old env
values. Verify readiness again. Confirm optional blocking affects only the
selected client, test allow and custom block rules, pause, wait for actual
expiry and check mandatory blocks throughout. Allow for DNS cache TTLs.
Clear test settings and compare DNS and API readback with the baseline.

Monitor container health, internal readiness, persistent pending or failed
rows, certificate renewal, agent render failures, and DNS answers. Alert
on repeated failures. Record the digest, test clients, timestamps, DNS
results, and restore evidence privately. Never attach tokens or dumps.

## Backup and recovery

Before every upgrade, stop the controller to freeze reconciliation,
export the current Advanced Blocking configuration and take a paired
database backup. Run from the same shell with a private backup directory.

```bash
umask 077
: "${BACKUP_DIR:?set a private backup directory}"
dc stop dns-controller
dc exec -T -u postgres postgres pg_dump -U postgres -Fc dns_controller > "$BACKUP_DIR/controller.dump"
dc exec -T -u postgres postgres pg_restore --list < "$BACKUP_DIR/controller.dump" >/dev/null
```

Encrypt and copy the pair off-host. Test a full restore on disposable
PostgreSQL with the owner role present and an empty owner-created database.
Use `pg_restore --exit-on-error --no-owner -U dns_controller -d dns_controller`
with the dump on standard input. Verify migrations, row counts, revisions,
pause deadlines and DNS behavior with an isolated resolver.

On unexpected changes stop the controller and revoke the write token.
Disabling reconciliation leaves existing DNS overrides in place. Export
the incident state and compare with the paired snapshot. Preserve newer
admin edits. Restore only reviewed app configuration, then verify actual
DNS answers from both clients. Restore the previous digest, configuration
and matching database if migrations changed. Keep the failed database for
diagnosis by renaming it before recreating an empty database. Start again
with the view-only token and both lists empty. Recheck pending rows and
expired pauses before allowing writes.

For complete removal withdraw the A record, verify all managed groups
and host mappings have been removed safely, then use `dc rm -sf dns-controller`.
In the approved window run `docker compose -f docker-compose.yml up -d --no-deps --wait vault-agent postgres nginx`.
Verify existing services, revoke obsolete grants and credentials and
retain backups. Never run a stack-wide volume teardown.

## Single-device pilot

Use the three-file configuration below only after approval. Keep the
Vault domain fields empty so removing the pilot overlay returns to preview.
The third file pins a pilot-aware image, independent of the base digest
override. It supplies a small static starter list, with three ad domains and
two analytics domains. It does not download feeds. Blocking affects entire
domain subtrees and may break ad links or analytics-dependent features.
Encrypted DNS, Private Relay and shared DNS forwarders may bypass the rule.

1. Verify the IPv4 in the portal and resolver and confirm it is stable.
   Any future holder of this address inherits the settings. Inventory
   pending rows and existing managed groups. Stop older workers and back
   up the database and Advanced Blocking configuration before enabling.
2. Start from an enabled subnet group containing only the approved
   administrator policy. For a new pilot use empty domain, regex and feed
   arrays. Preserve any existing groups, mappings and mandatory protections.
   Leave endpoint overrides empty. Grant the service account Apps View and
   Modify only. This privilege covers other apps too, so keep the token
   private and revert to View immediately after the pilot.
3. In the private infra .env set DNS_PILOT_IPV4 to the verified IPv4
   and COMPOSE_FILE=docker-compose.yml:dns-controller.yml:dns-controller-pilot.yml.
   Use plain docker compose from this directory for the pilot. The earlier
   two-file dc helper omits the pilot. Run the following without printing
   rendered credentials.

   ```bash
   docker compose config --quiet
   docker compose pull dns-controller
   docker compose up -d --no-deps --wait dns-controller
   docker compose exec nginx wget -S -O /dev/null http://dns-controller:8080/health/ready
   ```

4. Verify enforcement on the pilot and preview elsewhere. Select both
   categories on the pilot. Expect its exact host mapping and group only.
   Verify a fresh ad and analytics query on the device and an unrelated
   positive control. Repeat from another LAN address and check for normal
   responses. Verify pause, resume and removal before widening access.

To stop, clear custom blocks and both categories while the worker is still
active. Confirm the override is gone and compare to the saved configuration.
For emergencies stop the worker first, review any concurrent admin edits
and restore the paired resolver state. Revoke Modify, remove the third
Compose file from COMPOSE_FILE, unset DNS_PILOT_IPV4 and recreate only
dns-controller. Confirm enforcement is false and the resolver has no stale
managed mappings. Never change the pilot address before cleaning up the old one.

## LAN self-service

For all trusted LAN clients use the LAN overlay instead of the pilot.
Keep the Vault domain fields empty. The LAN overlay uses a local
[HaGeZi mirror](dns-feeds/README.md) without PILOT_IPV4. Ads or tracking
opt-ins from older versions select Pro. Three additional opt-ins select
TIF, NSFW and Gambling. Category coverage overlaps.
New addresses have no optional filtering until they save a choice.
Review all existing rows before activation because saved preview choices
also become effective. Check the resolver sees each actual IPv4.

After backing up the database and Advanced Blocking config, set up
an enabled base group for the LAN with no optional blocks or external
feeds. Preserve mandatory rules. Grant the service Apps View and Modify.
In the private infra .env set
`COMPOSE_FILE=docker-compose.yml:dns-controller.yml:dns-controller-lan.yml`.
Check for overlap with 10.203.254.240/29 and allow for list load and
refresh memory. Run `bash scripts/test-feed-load.sh` from the repository
on a separate disposable Docker host to estimate capacity. Keep off-host
copies of the config, database dump and current Compose files.
Run plain `docker compose config --quiet`, then
`sudo install -d -o 65534 -g 65534 -m 0700 dns-feed-cache` and
`docker compose up -d --wait --wait-timeout 300 dns-feeds`.
On fresh installs start Technitium with the overlay. For an existing
running resolver attach its additional internal network without a restart
using `docker network connect infra_dns-lists technitium` if absent.
Verify the project prefix first. The overlay declares the same membership
for future recreations. Confirm HTTP 200 from the resolver network at
`http://10.203.254.242:8080/healthy`. Then run
`docker compose up -d --no-deps --wait dns-controller`.
Verify readiness, all four categories, custom lists, pause and opt-out from
two separate addresses. Test DNS answers as well as API readback.
Technitium loads lists asynchronously and has its own refresh interval.
Inspect /status and the resolver logs when investigating stale answers.

To revert, stop the worker, preserve the current state and remove only
reviewed managed overrides or restore the paired configuration if still
appropriate. Revoke Modify. Return COMPOSE_FILE to its two-file value
and recreate the controller. For a downgrade across migration 0004,
restore the matching database backup before starting the previous binary.
Disconnect the additional resolver network and stop the mirror only after
removing feed references. Verify preview mode and the DNS baseline.

## Vietnam VPN pilot

The LAN overlay uses v1.3.3. Set VPN_PILOT_IPV6 in the private infra .env
to the current global IPv6 address of 192.168.1.152 before loading the overlay.
VPN_PILOT_IPV4 applies to VPN access only. Leave PILOT_IPV4 unset for LAN DNS.
The hostname and IP of the approved VPN Gate relay must be verified before use.

Vault Agent reads opnsense_key and opnsense_secret from kv/dns-controller/env
and only renders them when vpn_enabled is the string "true". Recreate the
controller after rendering. Disable the switch and check that VPN_CLIENTS
is empty before disabling the flag or changing addresses. Existing states,
additional IPv6 addresses and changing DHCP leases can bypass the policy.
Check both address families whenever leases or prefixes change.

On Infra the VPNVN client ignores server routes. LAN rules send VPN_CLIENTS
outside CI_BLOCKED_NETWORKS through VPNVN_VPNV4, then block fallback and
block IPv6 outside LAN net. Review those exclusions before changing the CI
alias. Hybrid outbound NAT maps the alias to the VPNVN interface address.

### Automatic recovery

OPNsense runs [VPNVN_Egress](../../opnsense/vpnvn.monit.in) under Services →
Monit, independently of the portal. Set the interval to 60 seconds and keep
the 120-second startup delay. Create the VPNVN_Failed service test using the
template condition and Start action. Create a Custom service using the quoted
Path and Start commands, timeouts and test from the template. Replace
`@INSTANCE_UUID@` with the UUID of the Vietnam client from the OpenVPN
instance settings. Apply through the UI. Avoid editing generated monitrc files.

The probe binds HTTPS to ovpnc1 even when the pilot is off. Either ipify or
Cloudflare must see the expected IPv4. Only if both fail does the probe try
ordinary internet access. Exit 0 means verified, 1 means the tunnel failed
while ordinary internet worked, and 2 means inconclusive. Inspect the last
exit value in Monit Status. Only three consecutive results of 1 trigger the
Start command. It records the attempt under /var/run before requesting an
instance restart, limiting repeated attempts to one per 15 minutes per boot.

Disable VPNVN_Egress before maintenance or changing relays. Verify the new
exit address, interface and UUID before resuming. Disable this service alone
to roll back. Check OpenVPN Connection Status and Monit logs after recovery.
The portal still reports alias membership. Run `sh scripts/test-vpnvn.sh`
to test with simulated HTTPS responses and a harmless restart substitute.
