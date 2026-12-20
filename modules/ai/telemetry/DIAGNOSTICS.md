# Lab diagnostics installation

Use an idle maintenance window. On the AI guest, update the checkout,
dry-build and install the guest service, then run the host installer as admin.

```bash
cd /etc/nixos &&
sudo git switch main &&
sudo git pull --ff-only origin main &&
sudo nixos-rebuild dry-build --flake .#ai &&
sudo nixos-rebuild switch --flake .#ai &&
bash modules/ai/telemetry/upgrade-placement.sh &&
systemctl is-active lab-diagnostics lab-telemetry llm-lab-broker
```

Verify the host service and inspect the sanitized output on both machines.

```bash
ssh root@192.168.1.10 'systemctl is-active lab-diagnostics && cat /run/lab-diagnostics/latest.json'
sudo cat /var/lib/lab-diagnostics/latest.json
```

Each collector needs local journal access. Only the separate collector accounts
join systemd-journal. The host exposes a sanitized, local read-only runtime
snapshot to the existing signed SSH sender. The guest stores twelve rotating
minute slots with about eleven minutes of history. Group lab-diagnostics can
read these sanitized records. No raw journal text goes into these files.
Both collectors have private networking and no capabilities.

Each poll checks the latest 128 entries per journal filter over six minutes
and retains up to twelve matching codes per source. Null means collection failed.
Empty arrays indicate no matching events in the visible window. Verify journal
permissions with a known placement service event after installation.
Frequency readings sample logical CPUs 0 and 22. EDAC and PCIe counters are
cumulative when exported. Disk and NFS latencies are passive interval means
from kernel counters, in milliseconds per completed operation. Idle intervals
and unsupported counters are omitted. No active storage probes are issued.

The host omits stale or oversized optional snapshots. Missing diagnostics
must be investigated separately from placement and temperature safety gates.
After installing the broker update run lab readiness before inference.
