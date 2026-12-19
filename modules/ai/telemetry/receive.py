"""Publish the latest signed envelope. The benchmark verifies its HMAC and age."""
import json
import os
from pathlib import Path
import sys


def publish(line, directory):
    if len(line) > 8192 or not line.endswith(b"\n"):
        raise ValueError("Invalid frame")
    data = json.loads(line)
    if set(data) != {"sample", "mac"}:
        raise ValueError("Unexpected envelope")
    tmp = directory / ".pending"
    tmp.write_bytes(line)
    tmp.chmod(0o640)
    os.replace(tmp, directory / "host.json")


if __name__ == "__main__":
    folder = Path("/run/lab-telemetry")
    for line in iter(lambda: sys.stdin.buffer.readline(8193), b""):
        publish(line, folder)
    raise SystemExit("Telemetry stream closed")
