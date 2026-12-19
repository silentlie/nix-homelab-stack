"""Generate an unapproved screen profile after 30 distinct authenticated idle readings."""
import json
from pathlib import Path
import sys
import time

from sample import PROBES


def calibrate(template, rows):
    first = rows[0]
    if len(rows) < 30 or any(a["at"] >= b["at"] or b["at"] - a["at"] > 5
                             for a, b in zip(rows, rows[1:])):
        raise ValueError("Need 30 consecutive fresh samples")
    for sample in rows:
        if any(sample[k] != first[k] for k in ("host", "boot", "oom_kill", "pswpin", "pswpout")):
            raise ValueError("Host reboot, swap or OOM during baseline")
        if len(sample["packages"]) != 2 or max(sample["packages"].values()) != sample["temp_c"]:
            raise ValueError("Package coverage")
    peak = max(r["temp_c"] for r in rows)
    free = min(r["available_gib"] for r in rows)
    worst = {name: max(r["services_ms"][name] for r in rows) for name in PROBES}
    print("Idle peak C:", peak, "minimum free GiB:", round(free, 2),
          "worst TCP ms:", worst, file=sys.stderr)
    if peak >= 70 or free < 32 or max(worst.values()) >= 100:
        raise ValueError("Insufficient idle headroom or TCP service unreachable")
    limits = dict(host=first["host"], max_age_s=5, min_available_gib=24,
                  max_temp_c=min(80, peak + 30),
                  services_ms={k: min(100, max(25, v * 4)) for k, v in worst.items()})
    template.update(approved=False, pinning_attestation=None, split="screen",
                    telemetry=dict(key="/etc/llm-lab/host.key", input="/run/lab-telemetry/host.json",
                                   baseline_samples=10, limits=limits))
    return template


def main(root):
    sys.path.insert(0, str(root / "src"))
    from llm_lab.host_monitor import secret, verify
    from llm_lab.pilot_cli import validate
    from llm_lab.pareto_cli import load_plan
    from llm_lab.util import read
    key = secret("/etc/llm-lab/host.key")
    rows = []
    deadline = time.monotonic() + 90
    while len(rows) < 30:
        if time.monotonic() > deadline:
            raise TimeoutError("Waiting for fresh telemetry")
        time.sleep(0.5)
        try:
            doc = read("/run/lab-telemetry/host.json")
        except FileNotFoundError:
            continue
        limits = dict(host=doc["sample"]["host"], max_age_s=5, min_available_gib=1,
                      max_temp_c=100, services_ms={k: 1_000_000 for k in PROBES})
        row = verify(doc, key, limits, time.time())
        if not rows or rows[-1]["at"] != row["at"]:
            rows.append(row)
    cfg = calibrate(read(root / "configs/pilot-adaptive.example.json"), rows)
    validate(root, cfg, load_plan(root))
    print(json.dumps(cfg, indent=2, allow_nan=False))


if __name__ == "__main__":
    main(Path(sys.argv[1]))
