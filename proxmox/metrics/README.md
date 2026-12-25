# pve00 metrics

The host reads local PVE and LVM state every 30 seconds. A separate
unprivileged service serves the current snapshot on 192.168.1.10:9221
only to OBS (192.168.1.30). No PVE API token or extra packages are needed.
On pve00, from this directory as root:

```sh
install -d /usr/local/lib/homelab-pve
install -m 644 *.py /usr/local/lib/homelab-pve/
install -m 644 *.service *.timer /etc/systemd/system/
systemctl daemon-reload
systemctl start homelab-pve-collect.service
systemctl enable --now homelab-pve-collect.timer homelab-pve-export.service
```

Refresh the two OBS Prometheus bind mounts when deploying updated rules
and targets. Confirm up{job="proxmox"} is 1 and the snapshot age is under
150 seconds. The HTTP service has no write functions. Update the service
address filter and Python addresses together if either VM or host moves.

Provisioned space sums virtual sizes for all visible thin volumes including
templates, EFI disks, snapshots and stopped guests. Shared blocks can count
multiple times in this conservative allocation estimate. LVM data and
metadata ratios independently report actual thin pool consumption. The
local directory uses the host root filesystem and is separate from local-lvm.

The appliance dashboards use VMIDs 100 and 107. Host TAP receive is guest
transmit. tap100i0, i1 and i2 connect to vmbr0, vmbr1 and vmbr2 respectively.
PVE guest memory can include overhead. The TrueNAS controller is passed
through. Its physical disks, SMART results and ZFS health are outside PVE.
Guest network counters do not measure firewall policy decisions.
