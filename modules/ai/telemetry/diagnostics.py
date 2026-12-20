"""Fixed local journal filters and passive counters. Never publish log text."""
import json
import os
from pathlib import Path
import re
import subprocess
import sys
import time

RULES = {
    "nvrm": r"NVRM:|RmInitAdapter", "vfio": r"vfio",
    "pcie": r"AER:|PCIe Bus Error", "iommu": r"(?:IOMMU|DMAR).*fault",
    "mce": r"machine check|mce:|hardware error", "ecc": r"EDAC.*(?:CE |UE |error)",
    "oom": r"out of memory|oom-kill", "nfs": r"nfs:.*(?:timeout|not responding)",
    "io": r"I/O error|blk_update_request", "thermal": r"throttl|critical temperature",
}


def classify(msg, placement=False):
    if placement:
        if re.fullmatch(r"\d+-\d+", msg):
            return ["placement-ok", 0]
        match = re.search(r"\[Errno (\d{1,4})\]", msg)
        if match:
            stage = msg.split()[-1]
            if stage not in ("check","threads","identity","memory","sample","pin","validate","gpu","topology"):
                stage = "other"
            return ["placement-"+stage, int(match[1])]
        for phrase, code in (("affinity drift","affinity"),("vCPU count","vcpu"),
                             ("RAM","ram"),("VM changed","generation"),("VFIO","locality")):
            if phrase in msg:
                return ["placement-"+code, 0]
        return ["placement-other", 0]
    xid = re.search(r"NVRM: Xid [^\n]*?:\s*(\d{1,3}),",msg,re.I)
    if xid:
        return ["xid",int(xid[1])]
    for name, pattern in RULES.items():
        if re.search(pattern,msg,re.I):
            return [name,0]


def journal(placement=False):
    args = ["journalctl","-q","--no-pager","-o","json","--output-fields=MESSAGE",
            "--since=-6min","-n","128"]
    args += ["-u","lab-placement.service"] if placement else ["_TRANSPORT=kernel"]
    raw = subprocess.check_output(args, timeout=3, stderr=subprocess.DEVNULL)
    events = []
    for line in raw.splitlines():
        row = json.loads(line)
        if isinstance(row.get("MESSAGE"),str):
            code = classify(row["MESSAGE"][:2048],placement)
            if code:
                events.append([int(row["__REALTIME_TIMESTAMP"])//1000,*code])
    return events[-12:]


def counters(root=Path("/sys")):
    result = {}
    speeds = []
    for cpu in (0,22):
        try:
            speeds.append(int((root/f"devices/system/cpu/cpu{cpu}/cpufreq/scaling_cur_freq").read_text())//1000)
        except (OSError,ValueError):
            pass
    if speeds:
        result.update(cpu_min_mhz=min(speeds),cpu_max_mhz=max(speeds))
    for key in ("ce_count","ue_count"):
        files = list(root.glob("devices/system/edac/mc/mc[0-9]*/"+key))
        if files:
            result[key] = sum(int(f.read_text()) for f in files)
    for kind in ("correctable","nonfatal","fatal"):
        try:
            text = (root/f"bus/pci/devices/0000:08:00.0/aer_dev_{kind}").read_text()
            result["aer_"+kind] = int(next(x.split()[-1] for x in text.splitlines() if x.startswith("TOTAL_")))
        except (OSError,ValueError,StopIteration):
            pass
    return result


def storage(disks, mounts):
    values = {}
    for line in disks.splitlines():
        f = line.split()
        if len(f)>=11 and f[2] in ("sda","vda","nvme0n1"):
            values["disk"] = [int(f[3])+int(f[7]), int(f[6])+int(f[10])]
    active = False
    for line in mounts.splitlines():
        if line.startswith("device "):
            active = " mounted on /mnt/models with fstype nfs" in line
        f = line.split()
        if active and len(f)>=9 and f[0] in ("READ:","GETATTR:"):
            values[f[0][:-1].lower()] = [int(f[1]),int(f[8])]
    return values


def main(host):
    folder = Path("/run/lab-diagnostics" if host else "/var/lib/lab-diagnostics")
    previous = {}
    while True:
        row = {"at":time.time()}
        for key,fn in (("counters",counters),("kernel",journal),("placement",lambda:journal(True))):
            if key=="placement" and not host:
                continue
            try:
                row[key] = fn()
            except (OSError,ValueError,KeyError,TypeError,subprocess.SubprocessError):
                row[key] = None
        if not host:
            try:
                current = storage(Path("/proc/diskstats").read_text(),Path("/proc/self/mountstats").read_text())
                for k,(n,ms) in current.items():
                    if k in previous:
                        count = n-previous[k][0]
                        if count>0 and ms>=previous[k][1]:
                            row[k+"_ms"] = round((ms-previous[k][1])/count,3)
                previous = current
            except (OSError,ValueError):
                previous = {}
        tmp = folder/".pending"
        tmp.write_text(json.dumps(row,separators=(",",":")))
        os.replace(tmp,folder/"latest.json")
        if not host:
            # Minute buckets survive guest reboot. The timestamp filters stale slots.
            with (folder/f"{int(row['at']//60)%12}.jsonl").open("a") as out:
                out.write(json.dumps(row,separators=(",",":"))+"\n")
                out.flush()
                os.fsync(out.fileno())
            (folder/f"{(int(row['at']//60)+1)%12}.jsonl").unlink(missing_ok=True)
        time.sleep(5)


if __name__ == "__main__":
    main(sys.argv[1]=="host")
