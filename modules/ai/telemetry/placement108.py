"""VM 108 only. Run from systemd as root. No network or guest-supplied input."""
import json
import os
from pathlib import Path
import re
import time

PID = Path("/run/qemu-server/108.pid")
OUT = Path("/run/lab-placement")
SYS = Path("/sys/devices/system/cpu")
PCI = Path("/sys/bus/pci/devices")
CPUS = set(range(44))
SIZE = 64 * 1024**3


def require(ok, reason):
    if not ok:
        raise ValueError(reason)


def identity():
    pid = int(PID.read_text())
    require(pid > 1, "pid")
    proc = Path("/proc") / str(pid)
    require((proc / "exe").resolve(strict=True).name in ("kvm", "qemu-system-x86_64"), "executable")
    start = (proc / "stat").read_text().rsplit(")", 1)[1].split()[19]
    argv = (proc / "cmdline").read_bytes().decode().split("\0")
    require(any(a == "-id" and b == "108" for a, b in zip(argv, argv[1:])), "VM identity")
    return proc, f"{pid}-{start}", argv


def layout(argv):
    for node, span in enumerate(("0-21", "22-43")):
        name = f"ram-node{node}"
        for flag, kind, expected in [
            ("-object", "memory-backend-ram", {"id": name, "size": "65536M",
                                             "host-nodes": str(node), "policy": "bind"}),
            ("-numa", "node", {"nodeid": str(node), "cpus": span, "memdev": name})]:
            matches = []
            for arg, value in zip(argv, argv[1:]):
                if arg == flag and value.startswith(kind + ","):
                    params = dict(x.split("=", 1) for x in value.split(",")[1:] if "=" in x)
                    if expected.items() <= params.items():
                        matches.append(params)
            require(len(matches) == 1, "live NUMA arguments")
    require(any(a == "-device" and "vfio-pci" in b and
                re.search(r"host=(?:0000:)?08:00\.0(?:,|$)", b)
                for a, b in zip(argv, argv[1:])), "GPU assignment")


def topology(root=SYS):
    seen = set()
    for cpu in sorted(CPUS):
        folder = root / f"cpu{cpu}"
        require((folder / f"node{cpu//22}").is_dir(), "CPU node")
        topo = folder / "topology"
        package = int((topo / "physical_package_id").read_text())
        core = int((topo / "core_id").read_text())
        require(package == cpu//22 and (package, core) not in seen, "core layout")
        seen.add((package, core))


def gpu(root=PCI):
    for function, device in enumerate(("0x1b06", "0x10ef")):
        path = root / f"0000:08:00.{function}"
        require((path / "driver").resolve(strict=True).name == "vfio-pci" and
                (path / "vendor").read_text().strip() == "0x10de" and
                (path / "device").read_text().strip() == device and
                int((path / "numa_node").read_text()) == 0, "GPU locality or VFIO")


def memory(proc):
    # Match both full guest RAM VMAs, not process-wide QEMU heap totals.
    starts = set()
    for line in (proc / "maps").read_text().splitlines():
        span, perms, *_ = line.split()
        lo, hi = (int(x, 16) for x in span.split("-"))
        if hi - lo == SIZE and perms.startswith("rw"):
            starts.add(lo)
    require(len(starts) == 2, "expected two 64 GiB guest mappings")
    resident = {}
    for line in (proc / "numa_maps").read_text().splitlines():
        addr, policy, *items = line.split()
        if int(addr, 16) not in starts:
            continue
        require(policy in ("bind:0", "bind:1"), "RAM bind policy")
        node = int(policy[-1])
        pages = {int(k[1:]): int(v) for k, v in (i.split("=") for i in items
                 if re.fullmatch(r"N\d+=\d+", i)) if int(v)}
        require(node not in resident and set(pages) == {node}, "remote or absent RAM pages")
        resident[node] = pages[node]
    require(set(resident) == {0, 1}, "incomplete RAM evidence")
    return [resident[0], resident[1]]


def threads(proc):
    result = {}
    for task in (proc / "task").iterdir():
        try:
            match = re.fullmatch(r"CPU (\d+)/KVM", (task / "comm").read_text().strip())
        except (FileNotFoundError, ProcessLookupError):
            # A helper can exit between listing task/ and reading comm.
            # The full vCPU set is still mandatory below.
            continue
        if match:
            cpu = int(match[1])
            require(cpu not in result, "duplicate vCPU")
            result[cpu] = int(task.name)
    require(set(result) == CPUS, "vCPU count")
    return result


def check(tasks):
    require(all(os.sched_getaffinity(tid) == {cpu} for cpu, tid in tasks.items()), "affinity drift")


def pin(tasks, validate):
    old = {tid: os.sched_getaffinity(tid) for tid in tasks.values()}
    changed = []
    try:
        for cpu, tid in tasks.items():
            if old[tid] != {cpu}:
                validate(cpu, tid)
                os.sched_setaffinity(tid, {cpu})
                changed.append((cpu, tid))
        check(tasks)
    except Exception:
        for cpu, tid in reversed(changed):
            try:
                validate(cpu, tid)
                os.sched_setaffinity(tid, old[tid])
            except (OSError, ValueError):
                pass
        raise


def write(name, data):
    tmp = OUT / ("." + name)
    tmp.write_text(json.dumps(data))
    os.replace(tmp, OUT / name)


class Watch:
    def __init__(self):
        self.generation = None
        self.last_scan = 0
        self.epoch = os.urandom(16).hex()

    def sample(self):
        proc, generation, args = identity()
        layout(args)
        gpu()
        tasks = threads(proc)
        if generation != self.generation:
            topology()
            self.last_scan = 0

            def validate(cpu, tid):
                require(identity()[1] == generation and
                        (proc / "task" / str(tid) / "comm").read_text().strip() == f"CPU {cpu}/KVM",
                        "thread identity")

            marker = OUT / "generation"
            if not marker.exists() or json.loads(marker.read_text()) != generation:
                pin(tasks, validate)
                write("generation", generation)
            self.generation = generation
        check(tasks)
        if not self.last_scan or time.monotonic() - self.last_scan >= 20:
            topology()
            self.pages = memory(proc)
            self.scanned = time.time()
            self.last_scan = time.monotonic()
        require(identity()[1] == generation, "VM changed")
        check(tasks)
        return dict(ok=True, vm=108, generation=generation, epoch=self.epoch,
                    pinned=44, gpu_node=0, pages=self.pages, scanned=self.scanned)


def main():
    watch = Watch()
    previous = None
    while True:
        try:
            row = watch.sample()
        except (OSError, ValueError, IndexError) as exc:
            watch.epoch = os.urandom(16).hex()
            watch.last_scan = 0
            row = dict(ok=False, reason=str(exc)[:120])
            if isinstance(exc, ProcessLookupError):
                # Distinguish a lost affinity target from other /proc failures.
                import traceback
                frames = traceback.extract_tb(exc.__traceback__)
                stage = next((f.name for f in reversed(frames) if f.filename == __file__), "unknown")
                row["reason"] = f"[Errno 3] No such process in {stage}"
        state = row.get("reason", row.get("generation"))
        if state != previous:
            print(state, flush=True)
            previous = state
        write("live.json", dict(row, at=time.time()))
        time.sleep(1)


if __name__ == "__main__":
    main()
