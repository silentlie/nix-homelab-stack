"""Read the local PVE node, guest NICs and LVM thin pools every 30s."""
import json
import os
import socket
import subprocess
import time
from pathlib import Path

node = socket.gethostname().split(".")[0]
lines = []


def read(*args):
    return json.loads(subprocess.check_output(args, timeout=12))


def pve(path):
    return read("/usr/bin/pvesh", "get", path, "--output-format", "json")


def emit(metric, value, **labels):
    tags = ",".join(f"{key}={json.dumps(str(val), ensure_ascii=False)}"
                    for key, val in dict(node=node, **labels).items())
    lines.append(f"pve_{metric}{{{tags}}} {float(value)}\n")


status = pve(f"/nodes/{node}/status")
# An isolated pvesh status call has no previous CPU sample for a delta.
ticks = Path("/proc/stat").read_text().splitlines()[0].split()[1:9]
for mode, count in zip("user nice system idle iowait irq softirq steal".split(), ticks):
    emit("host_cpu_seconds_total", int(count) / os.sysconf("SC_CLK_TCK"), mode=mode)
emit("host_cpus", status["cpuinfo"]["cpus"])
for field in ("available", "total", "used"):
    emit(f"host_memory_{field}_bytes", status["memory"][field])
for field in ("total", "used"):
    emit(f"host_root_{field}_bytes", status["rootfs"][field])

for vm in pve("/cluster/resources"):
    if vm["type"] != "qemu" or vm["node"] != node:
        continue
    ident = str(vm["vmid"])
    tags = dict(vmid=ident, name=vm["name"], template=int(vm.get("template", 0)))
    emit("guest_running", int(vm["status"] == "running"), **tags)
    for field, metric in {
        "cpu": "cpu_ratio", "maxcpu": "vcpus", "mem": "memory_bytes",
        "maxmem": "memory_limit_bytes", "diskread": "read_bytes_total",
        "diskwrite": "written_bytes_total", "uptime": "uptime_seconds",
    }.items():
        if field in vm:
            emit("guest_" + metric, vm[field], **tags)
    for tap in Path("/sys/class/net").glob(f"tap{ident}i[0-9]*"):
        # Host TAP RX is traffic sent by the guest.
        for direction, guest in (("rx", "transmit"), ("tx", "receive")):
            for kind in ("bytes", "packets", "dropped", "errors"):
                try:
                    value = (tap / "statistics" / f"{direction}_{kind}").read_text()
                except FileNotFoundError:
                    continue
                emit(f"guest_{guest}_{kind}_total", value, nic=tap.name, **tags)

pools = {(s["vgname"], s["thinpool"]): s["storage"] for s in pve("/storage")
         if s["type"] == "lvmthin" and not s.get("disable")}
volumes = read("/usr/sbin/lvs", "--reportformat", "json", "--units", "b",
               "--nosuffix", "-o", "vg_name,lv_name,lv_size,pool_lv,data_percent,metadata_percent")["report"][0]["lv"]
for pool in volumes:
    key = (pool["vg_name"], pool["lv_name"])
    if key not in pools:
        continue
    labels = {"storage": pools[key]}
    provisioned = 0
    for lv in volumes:
        if (lv["vg_name"], lv["pool_lv"]) == key:
            provisioned += int(lv["lv_size"])
            emit("volume_bytes", lv["lv_size"], volume=lv["lv_name"], **labels)
    emit("pool_provisioned_bytes", provisioned, **labels)
    emit("pool_capacity_bytes", pool["lv_size"], **labels)
    for kind in ("data", "metadata"):
        emit(f"pool_{kind}_ratio", float(pool[kind + "_percent"]) / 100, **labels)
emit("collection_timestamp_seconds", int(time.time()))
target = Path("/run/homelab-pve/metrics")
temp = target.with_suffix(".tmp")
temp.write_text("".join(lines))
temp.chmod(0o644)
temp.replace(target)
