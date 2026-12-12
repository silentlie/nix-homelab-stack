# Infrastructure cold-start recovery

Run on the NixOS infra VM, using the existing Docker containers. From the repository checkout:

```sh
bash -n scripts/bootstrap-infra.sh
sudo bash scripts/bootstrap-infra.sh
```

## Transit Vault and Primary Vault recovery

The script prompts for the distinct Transit Vault Shamir unseal keys required by the live threshold (currently two), only when Transit Vault is sealed. Paste each key alone and press Enter; asterisks confirm input, Backspace edits it, and Ctrl+U clears it. The helper checks hex/base64 encoding locally and supplies each key to Vault through standard input, not a process argument.

After Transit Vault is unsealed, the script checks the configured Primary Vault auto-unseal token in the ignored local file `docker-compose/infra/vault/primary/config/seal-transit.hcl`:

- If the token is valid, periodic, renewable, and can encrypt/decrypt with the existing `autounseal-key`, the script renews it.
- The Transit seal also renews the periodic token automatically while Primary Vault is running. The tracked seal template explicitly sets `disable_renewal = "false"`.
- If the configured token is expired, revoked, non-periodic, or cannot renew/use the Transit key, the script asks for a Transit Vault administrator token through a masked prompt. It creates an orphan periodic token with the existing `autounseal` policy and a 24-hour period.
- The replacement token is tested for periodic renewal and encrypt/decrypt permissions before the script atomically replaces only the token field in the local seal config. It preserves the file owner and mode, explicitly enables automatic renewal, and restarts only the Primary Vault container to load the replacement.
- The Transit administrator token and Shamir unseal keys are never written to disk or printed. The administrator-token prompt also displays asterisks and supports Backspace and Ctrl+U; press Ctrl+C to cancel if the pasted value is wrong. The required Primary Vault seal token remains in the existing ignored seal config; keep that file protected and never commit it.

The tracked `autounseal` policy is kept in exact sync with the live Transit policy because the recovery helper refuses to create a replacement token when they differ. The current live policy grants encrypt/decrypt access and read access to the named Transit key. The extra `sys/health` stanza previously present in Git was not present in the live policy and is not required by the Transit seal; HashiCorp documents encrypt/decrypt permissions as the required seal permissions. Do not add policy permissions merely to silence the comparison check.

The administrator token is only required when the existing seal token cannot be renewed. Normal recoveries should not require it. If the administrator token is unavailable, stop and use the documented Vault root-generation recovery process; do not reinitialise either Vault or rotate/delete the Transit encryption key.

## RoleID-only Agent migration

Before deploying the RoleID-only feature branch, use:

```sh
sudo bash scripts/bootstrap-infra.sh --vault-only
```

This stops after Transit and Primary Vault are unsealed. It does not apply the live AppRole migration or recreate Docker networks. Use it to inspect the existing live AppRole and follow [AUTHENTICATION.md](../docker-compose/infra/vault/agent/AUTHENTICATION.md). Merely fetching the repository does not apply that migration.

## Full recovery checks

After the RoleID-only AppRole and Docker network migration has been deployed and validated, run normal mode. After Primary Vault is unsealed, the script checks connectivity from the running Agent to `http://vault:8200`, then checks for a successful authentication log from the current Agent start and a valid token self-lookup. It preserves an already authenticated Agent; if connectivity works but authentication is not verified, it restarts the existing Agent once to reset authentication retry backoff, then polls again with progress messages. If connectivity fails, the Agent is stopped/missing, or authentication still fails after the restart, inspect locally rather than repeatedly restarting or changing the network.

After authentication succeeds, the script allows up to 60 seconds for the Agent Docker health check to transition from `starting` to `healthy`. An unhealthy, absent, or timed-out health check requires review; this phase never restarts the Agent.

The script checks expected rendered-file presence and reports container status separately. It does not start intentionally stopped services or recreate containers/networks. Missing or unhealthy containers require manual review; an absent configured container (including Traefik) may be intentionally undeployed. Vault recovery can succeed even when dependent services require review (the full check still exits nonzero).

The Compose Agent health check additionally verifies token self-lookup against Primary Vault without printing the token. Updating the repository alone does not change the health check on an existing container: apply the Compose change deliberately when ready, then verify authentication again. The bootstrap helper itself works with the existing container and needs no recreation.

Run the isolated recovery regression tests (no Docker daemon or secrets required):

```sh
bash -n scripts/bootstrap-infra.sh
bash -n scripts/lib/vault-agent-recovery.sh
bash scripts/tests/vault-agent-recovery.sh
```

A healthy container or existing rendered file does not prove application readiness, certificate validity, or successful secret renewal. Check relevant endpoints and logs locally. Never share unseal keys, tokens, or rendered secrets.

The helper is an interactive operator tool, not an unattended startup service.
