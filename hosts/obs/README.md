# TrueNAS storage health

In TrueNAS System > Advanced Settings > Cron Jobs, run the single line in
truenas-cron.sh as root every five minutes. Keep standard error visible.
The task reads pool allocation and health and asks smartctl for overall
health and temperature without waking standby drives. No self-tests run.

OBS accepts plain HTTP reports from 192.168.1.7 on TCP 9222 on the trusted
LAN. Source IP is the only identity check. The receiver requires tank and
writes /run/obs-metrics/truenas.prom atomically for Alloy. If the NAS moves,
update both the firewall and receiver address checks. If changing disks,
review the four-device coverage alert and the sd and NVMe device patterns.
Standby can temporarily reduce coverage. Zero temperatures are hidden.

Run the job once and check truenas_report_timestamp_seconds in Prometheus.
The dashboard shows raw ZFS allocation including redundancy. TrueNAS UI
usable capacity can differ. Check report age before relying on cached data.
