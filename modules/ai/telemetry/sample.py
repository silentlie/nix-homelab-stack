"""Forced SSH command on the physical dual-socket host. Standard library only."""
import hashlib
import hmac
import json
from pathlib import Path
import socket
import time

PROBES = {"gateway": ("192.168.1.1", 443), "dns1": ("192.168.1.20", 53),
          "dns2": ("192.168.1.21", 53)}


def sensors(root=Path("/sys/class/hwmon")):
    packages = {}
    for hw in root.glob("hwmon*"):
        if not (hw / "name").is_file() or (hw / "name").read_text().strip() != "coretemp":
            continue
        for label in hw.glob("temp*_label"):
            name = label.read_text().strip()
            if name.startswith("Package id "):
                packages[name] = label.with_name(label.name.replace("_label", "_input"))
    if len(packages) != 2:
        raise RuntimeError("Need two distinct coretemp package sensors. Check coretemp on Proxmox.")
    return packages


def probe(address):
    start = time.monotonic()
    try:
        with socket.create_connection(address, timeout=0.35):
            return (time.monotonic() - start) * 1000
    except OSError:
        return 1_000_000  # failed probe must trip the latency gate


def collect(packages):
    at = time.time()
    memory = Path("/proc/meminfo").read_text().splitlines()
    kib = next(int(x.split()[1]) for x in memory if x.startswith("MemAvailable:"))
    vm = dict(line.split() for line in Path("/proc/vmstat").read_text().splitlines())
    temps = {k: int(p.read_text()) / 1000 for k, p in packages.items()}
    if min(temps.values()) <= 0:
        raise RuntimeError("Invalid package sensor")
    try:
        placement = json.loads(Path("/run/lab-placement/live.json").read_text())
    except (OSError, ValueError):
        placement = {"ok": False}
    return dict(placement=placement, host=socket.gethostname(), at=at,
                boot=Path("/proc/sys/kernel/random/boot_id").read_text().strip(),
                available_gib=kib / 1024**2, temp_c=max(temps.values()), packages=temps,
                services_ms={name: probe(addr) for name, addr in PROBES.items()},
                **{key: int(vm[key]) for key in ("oom_kill", "pswpin", "pswpout")})


def signed(sample, key):
    data = json.dumps(sample, sort_keys=True, allow_nan=False, separators=(",", ":")).encode()
    return {"sample": sample, "mac": hmac.new(key, data, hashlib.sha256).hexdigest()}


if __name__ == "__main__":
    secret = Path("/etc/lab-sensor/host.key").read_bytes()
    if len(secret) != 32:
        raise RuntimeError("Invalid signing key")
    packages = sensors()
    while True:
        sample = collect(packages)
        try:
            raw = Path("/run/lab-diagnostics/latest.json").read_bytes()
            if len(raw) <= 2048:
                extra = json.loads(raw)
                if 0 <= time.time()-extra["at"] < 20:
                    sample["diagnostics"] = extra
        except (OSError, ValueError, TypeError, KeyError):
            pass
        frame = json.dumps(signed(sample, secret))
        if len(frame.encode()) >= 8192:
            sample.pop("diagnostics", None)
            frame = json.dumps(signed(sample, secret))
        print(frame, flush=True)
        time.sleep(1)
