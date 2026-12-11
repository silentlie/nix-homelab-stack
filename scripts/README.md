# Infrastructure cold-start recovery

Run on the NixOS infra VM, using the existing Docker containers. From the repository checkout:

```sh
bash -n scripts/bootstrap-infra.sh
sudo bash scripts/bootstrap-infra.sh
```

The script prompts directly through the Vault CLI for the distinct Transit Vault unseal keys required by the live threshold (currently two), only when Transit Vault is sealed. It waits for Primary Vault to auto-unseal, checks for successful Vault Agent authentication in the current container lifetime and validates the token through self-lookup without printing it. It checks the presence of expected rendered files and reports the status of configured infrastructure containers.

Before deploying the RoleID-only feature branch, use:

```sh
sudo bash scripts/bootstrap-infra.sh --vault-only
```

This stops after both Vault instances are unsealed and does not require an Agent SecretID. Use it to inspect the existing live AppRole and follow the migration in [AUTHENTICATION.md](../docker-compose/infra/vault/agent/AUTHENTICATION.md). Merely fetching or running the script does not apply that migration.

The helper does not initialise Vault, generate credentials, modify the live AppRole, change networks, recreate containers, upgrade images, or start intentionally stopped services. It exits nonzero if recovery checks fail. An absent configured container (including Traefik) is reported for review; do not create it automatically if it is intentionally undeployed.

A healthy container or existing rendered file does not prove application readiness, certificate validity, or successful secret renewal. Check the relevant endpoints and logs locally. Never share unseal keys, tokens or rendered secrets.

Run the normal mode after the RoleID-only migration has been deployed and validated. The script is an interactive operator tool, not an unattended startup service.
