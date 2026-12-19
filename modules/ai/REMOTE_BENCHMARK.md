# One-time AI guest setup

Use the matching protocol 2 local-llm-lab checkout and this NixOS module
together. Confirm the guest is idle including direct admin runs. Verify the
trusted checkout is clean on main before updating it. Keep the existing
host-pinning attestation. Do not start the pilot during installation.

1. As root provision a dedicated Ed25519 key at
   /var/lib/secrets/llm-lab-deploy (root-only mode 0600). Register **only its
   public key** as a read-only GitHub deploy key for silentlie/local-llm-lab.
   Use a dedicated unattended key, never the admin login key.
2. Install GitHub's independently verified SSH host keys in
   /etc/llm-lab/github_known_hosts (root-owned 0644). Verify against the
   [GitHub fingerprints](https://docs.github.com/en/authentication/keeping-your-account-and-data-secure/githubs-ssh-key-fingerprints).
   Allow outbound SSH to github.com. The runner needs neither key.
3. On the AI guest update both clean main checkouts, apply the existing AI
   NixOS configuration and restart llm-lab-broker.service. Check
   `systemctl is-active llm-lab-update.socket llm-lab-broker.service github-runner-ai-lab.service`.
   The updater template is socket activated. Its instance exits after one
   request. The broker restarts after cancel or successful update.
4. Follow docs/EXECUTION_BROKER.md in local-llm-lab. Test current, an idle
   same-commit update and current again. Check the Actions response against
   the full main SHA. Diagnose failures with
   `sudo journalctl -u 'llm-lab-update@*' -u llm-lab-broker.service -n 100`.
   Keep the pilot profile absent until host safety monitoring is ready.

The updater uses a private admin socket and a separate sandbox. Only the
checkout and shared CLI lock are writable there. The fixed upstream main
must match the exact event SHA and descend from the clean local main.
The executor retains a read-only checkout. Protect main and review merges
because the next update will execute its broker code as sandboxed admin.
If a deployed broker cannot start, recover locally by installing a reviewed
fix on main and restarting the service. No automatic fallback or reset occurs.

Offline test with `python3 modules/ai/test_update_benchmark.py`.
