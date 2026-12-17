# AI Lab GitHub Runner

The `ai` host runs a repository-scoped GitHub Actions runner for
`silentlie/local-llm-lab`.

## Runner package

- The runner package is pinned separately through the `nixpkgs-runner`
  flake input to GitHub Actions Runner **2.339.1**.
- This input is scoped to the AI host through `specialArgs`; the `apps`,
  `infra`, `obs`, `dev` and `template` hosts continue using the primary
  `nixpkgs` input unchanged.
- The package pin currently references the Nixpkgs PR commit
  `630f85a416ac9d0ae70c934318298a27307e482f` for
  [Nixpkgs PR #603636](https://github.com/NixOS/nixpkgs/pull/603636).
  Move this pin to an upstream Nixpkgs revision after that package update
  merges.
- Runner 2.339.1 packages Node 24 only, so `nodeRuntimes` is explicitly
  restricted to `[ "node24" ]`.

When changing the runner package pin, update `flake.lock` with
`nix flake lock --update-input nixpkgs-runner` and commit the resulting lock
file. Do not update the primary `nixpkgs` input just to refresh the runner.

## Security model

- The runner uses the dedicated `llm-runner` system account.
- It is not a member of `wheel` or `docker` and has no sudo rule or
  supplementary groups.
- The runner receives **full path-tree access** to the existing
  `/home/admin/ai-lab` workspace through a read-only bind mount at
  `/var/lib/llm-lab/ai-lab`. This includes source, benchmark scripts, results,
  caches, registry data and nested Git metadata.
- Read-only bind mounting does not bypass normal Unix ownership, mode-bit or
  ACL checks. For example, admin-owned files with mode `0600` remain unreadable
  to `llm-runner`. Do not weaken those permissions just to make every file
  readable.
- The upstream NixOS `services.github-runners` module keeps its service
  sandboxing defaults, including `ProtectSystem=strict`. The runner sets
  `ProtectHome=tmpfs`, so the rest of `/home/admin` (including SSH and
  personal configuration) is not exposed.
- The `/mnt/models` NFS path is inaccessible inside the runner service.
  Status checks read local download logs only; they never scan or stat the
  hard-mounted model tree.
- The runner token is stored outside the Nix store at
  `/var/lib/secrets/github-runner-token` and is not exposed to workflow
  processes through the service filesystem namespace.
- The workspace bind mount is read-only. The runner cannot modify the source
  workspace or model share.
- The initial control workflow is read-only. Benchmark execution is a separate
  follow-up and must use a dedicated, constrained job service rather than
  granting the GitHub runner write access to the workspace or model share.

**Trust boundary:** Any workflow scheduled on the `ai-lab` runner can read
world-readable content throughout the AI lab workspace. Treat changes to
workflow files and actions as privileged code. Only trusted workflows from
reviewed, protected branches in the private `local-llm-lab` repository should
target the `ai-lab` label. Do not use this runner for `pull_request`,
`pull_request_target`, untrusted branches, forks, or untrusted repositories.
Do not expose repository or environment secrets to jobs on this runner unless
they are strictly required.

The current `.github/workflows/test.yml` uses `ubuntu-latest`, so it does not
target this self-hosted runner.

## Initial registration

1. In the private `local-llm-lab` repository, open **Settings → Actions →
   Runners → New self-hosted runner** and obtain a repository registration token.
2. On the AI host, create the secret directory if it does not already exist:

   ```sh
   sudo install -d -m 0700 /var/lib/secrets
   ```

3. Enter the one-hour registration token without putting it in shell history:

   ```sh
   sudo bash -c 'read -rsp "GitHub runner registration token: " token; printf "\\n"; umask 077; printf "%s" "$token" > /var/lib/secrets/github-runner-token; unset token'
   ```

4. Start the runner:

   ```sh
   sudo systemctl start github-runner-ai-lab.service
   sudo systemctl status github-runner-ai-lab.service
   ```

5. Confirm that `ai-llm-lab` appears online in the repository's Actions
   runner settings.

The registration token expires after one hour. The NixOS runner module stores
its configured state under `/var/lib/github-runner/ai-lab`; it does not need
the registration token again for an ordinary restart while the runner
configuration remains unchanged. Changing only the runner package or its Node
runtime does not alter the runner registration settings. If the runner must be
re-registered or its registration settings change, obtain a fresh token and
replace the file before restarting the service.

The systemd unit has a `ConditionPathExists` guard, so the runner is not
started before the token file has been provisioned.
