# VM 108 automatic vCPU affinity

For an existing telemetry installation, while idle on ai as admin, run
`bash /etc/nixos/modules/ai/telemetry/upgrade-placement.sh`. This requires the
previously verified root SSH connection to 192.168.1.10. No guest or host
reboot is required. It preserves the signing key, SSH access and screening
profile. New installations include the service via install.sh.

A restricted systemd service on pve00 reads the VM 108 PID file every
second. It checks the actual QEMU command line, VM ID, both memory bindings,
GPU assignment, driver and locality, and 44 distinct host cores. It sets
only vCPU masks, one to one from 0 through 43, once per QEMU process.
If a partial change fails it attempts rollback. The service does not modify
Proxmox hooks or other VMs. It checks masks and GPU locality every cycle.
Every 20 seconds it scans the two 64 GiB QEMU RAM VMAs in proc maps and
numa_maps for bind policies and local resident pages. It rejects unknown
layouts, unpopulated mappings and remote pages. It does not require all
128 GiB to be resident. Check scan overhead before production measurements.

Only the summary is published to the existing unprivileged signing process.
A drift event changes the epoch. It is not silently repinned during a run.
After investigating, ensure no benchmark is running, then stop the service,
remove /run/lab-placement/generation if present and start the service again.
Never clear this marker during a measurement. A fresh VM process gets a new
generation automatically. A new watcher epoch invalidates in-flight evidence.

Inspect on pve00 with:

    systemctl status lab-placement.service --no-pager
    cat /run/lab-placement/live.json
    journalctl -u lab-placement.service -n 30 --no-pager

For rollback while idle, disable and stop lab-placement.service. Existing
thread affinity persists for this QEMU process. New benchmark checks then
fail closed. Do not restart a VM just to test the service.
