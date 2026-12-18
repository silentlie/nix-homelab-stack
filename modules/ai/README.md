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


## Controlled benchmark execution broker

The AI host also runs a separate llm-lab-broker.service. The GitHub runner
does not receive write access to the workspace or model mount. It can connect
to one local Unix socket at:

    /run/llm-lab-broker/control.sock

The socket is owned by admin:llm-runner with mode 0660. The runner already
uses llm-runner as its primary group; no supplementary group is added to the
runner. The broker service keeps admin's normal users group for NFS file
ownership and adds llm-runner only to its own supplementary groups so it can
set the socket group. The runtime directory is searchable but not listable by
the runner; the socket mode controls connection access. The broker checks the
connecting UID again with Linux SO_PEERCRED.

The broker accepts only start/status requests. It validates the campaign ID
and stage, permits one job at a time, rejects an existing campaign directory,
and never accepts arbitrary commands, paths, environment variables or CLI
flags. It runs the trusted checkout at /home/admin/local-llm-lab only when it
is clean and on main. The checkout commit is recorded with the job.

The broker service runs under the admin UID to retain access to the existing
admin-owned NFS files, but systemd masks the rest of /home and explicitly
exposes only /home/admin/local-llm-lab and /home/admin/ai-lab. The checkout is
read-only. The AI lab workspace is read-only except for results/lab/, results/lab-cache/,
results/lab-downloads/, registry/, and the existing shared CLI lock file
lab.lock.
The NFS model mount is read-only except for /mnt/models/gguf. The service has
no capabilities or privilege escalation, uses private temporary storage and
devices, and cannot access the Docker, system D-Bus or Nix daemon sockets.
ProtectHome also masks rootless service sockets under /run/user. Broker state
is private under /var/lib/llm-lab-broker. New benchmark outputs retain
admin:users ownership; the runner receives job metadata through the broker
rather than direct access to protected result files. Inspect result files as
admin.

### Host-pinning attestation

The broker does not trust a workflow input to assert physical CPU pinning.
Before benchmark requests are accepted, an administrator must manually verify
the Proxmox VM 108 vCPU affinities and NUMA memory binding, then create:

    /etc/llm-lab/host-pinning-profile

The file must be root-owned, not group/other writable, and contain exactly
the hardware profile ID from configs/hardware.json. For the current profile:

    pve108-dual-broadwell-pinned-44-v1

Create it only after verifying the host mapping. It is deliberately not stored
in Git or the Nix store. If the VM or host topology changes, remove or update
the marker only after repeating the host-side checks.

### Deployment and operation

After merging the NixOS and Local LLM Lab changes:

1. Update the local-llm-lab checkout on the AI VM to a clean main branch.
2. Verify host-side pinning using the read-only procedure in the Local LLM Lab
   docs/OPERATIONS.md.
3. Create the root-owned host-pinning profile marker as described above.
4. Verify the NFS source and create the executor's writable download directory:

       set -e
       sudo ls -la /mnt/models >/dev/null  # trigger the NFS automount
       source=$(sudo findmnt -rn -t nfs4 -M /mnt/models -o SOURCE)
       printf '%s\n' "$source"
       test "$source" = "192.168.1.7:/mnt/tank/models"
       sudo -u admin mkdir -p /mnt/models/gguf
       probe=$(sudo -u admin mktemp /mnt/models/gguf/.broker-write-test.XXXXXX)
       sudo -u admin rm -f "$probe"

5. From /etc/nixos, run nixos-rebuild dry-build --flake .#ai and only
   proceed with nixos-rebuild switch --flake .#ai if evaluation succeeds.
6. Confirm llm-lab-broker.service and github-runner-ai-lab.service are active.
7. Use the manual Controlled local benchmark workflow on main. Start returns
   a job ID; use the status operation with that ID to inspect progress.

The broker does not expose cancellation, overwrite, resume, model discovery,
engine registration or configuration mutation. Those remain explicit
administrator operations. Full protocol, trust-boundary and troubleshooting
details are in the Local LLM Lab repository's docs/EXECUTION_BROKER.md.
