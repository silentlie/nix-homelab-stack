# Proxmox telemetry for the AI guest

Run only while idle. On the AI guest use admin with sudo, Git, Python 3,
OpenSSH, flock, GNU tar and a verified administrative SSH connection to
root@192.168.1.10. Confirm the host fingerprint out of band before first use.
Do not enable password authentication or weaken SSH policy. The AI guest
must be 192.168.1.50. Review sample.py probe targets before installing.

    cd /etc/nixos
    sudo nixos-rebuild dry-build --flake .#ai
    sudo nixos-rebuild switch --flake .#ai
    bash modules/ai/telemetry/install.sh

The installer creates separate SSH and HMAC keys on the guest. It sends
the public SSH key and signing secret to Proxmox over authenticated SSH.
Proxmox gets an unprivileged lab-sensor account with a source-restricted
forced command and no forwarding. No ongoing root SSH access is needed.
The NixOS service uses a pinned host key and a dedicated credential. The
broker reads the atomic stream and verifies the MAC, time, counters and limits.
Keep clocks synchronised. No key is stored in Git or the Nix store.

30 distinct signed readings are required. Refuse idle RAM below 32 GiB,
package temperatures at or above 70 C, TCP latency at or above 100 ms,
swap, OOM, reboot or stale data. Proposed screening stops are 24 GiB
host RAM reserve, peak idle plus 30 C capped at 80 C, 4 times worst idle
TCP latency clamped to 25–100 ms, and 5 seconds maximum sample age.
These are initial review defaults, not hardware ratings. Gateway HTTPS and
DNS TCP reachability do not prove routing or DNS resolution. Keep independent
monitoring of those services. The guest retains its existing RAM guard.

The installer refuses an existing profile. It installs the adaptive template
with approval false and no pinning assertion. Check with lab readiness.
Review thresholds, physical VM 108 pinning, memory binding, CPU qualification,
natural smoke evidence, models, licences and revisions before an operator
sets pinning_attestation and approved in /etc/llm-lab/pilot.json. Preserve
root:lab-telemetry 0640. Run readiness again. Nothing starts inference.

If blocked use sudo journalctl -u lab-telemetry.service -n 40 --no-pager.
For missing sensors inspect coretemp on Proxmox. The receiver reconnects on
disconnect. Re-run the installer before approval if initial calibration fails.
Do not overwrite an existing trusted profile. To disable while idle stop
lab-telemetry.service and revoke the dedicated authorized key on Proxmox.
