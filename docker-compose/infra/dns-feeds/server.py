"""Private, read-only HaGeZi mirror for Technitium Advanced Blocking."""

import datetime
import json
import logging
import os
from pathlib import Path
import re
import shutil
import threading
import time
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from urllib.request import urlopen

ROOT = Path("/data")
SOURCE = "https://raw.githubusercontent.com/hagezi/dns-blocklists/main/wildcard/"
TITLES = {
    "pro": b"Multi PRO",
    "tif": b"Threat Intelligence Feeds",
    "nsfw": b"NSFW",
    "gambling": b"Gambling",
}
DAY = 86400
MAX_BYTES = 64 * 1024 * 1024
MIN_COUNT = 50000
LABEL = rb"[a-z0-9](?:[a-z0-9-]{0,61}[a-z0-9])?"
DOMAIN = re.compile(rb"(?:" + LABEL + rb"\.)+" + LABEL)
state = {}
lock = threading.Lock()


def validate(path, name):
    if not 0 < path.stat().st_size <= MAX_BYTES:
        raise ValueError("invalid feed size")
    count = 0
    entries = modified = None
    with path.open("rb") as f:
        if not f.readline(1024).startswith(b"# Title: HaGeZi's " + TITLES[name] + b" -"):
            raise ValueError("unexpected feed title")
        for line in iter(lambda: f.readline(2048), b""):
            if not line.endswith(b"\n"):
                raise ValueError("incomplete or oversized line")
            if line.startswith(b"# Number of entries: "):
                entries = int(line.split(b": ", 1)[1])
            elif line.startswith(b"# Last modified: "):
                date = line.split(b": ", 1)[1].strip().decode("ascii")
                modified = datetime.datetime.strptime(date, "%d %b %Y %H:%M UTC").replace(
                    tzinfo=datetime.timezone.utc
                ).timestamp()
            elif not line.startswith(b"#"):
                domain = line.rstrip(b"\r\n")
                if (len(domain) > 253 or not DOMAIN.fullmatch(domain)
                        or domain.rsplit(b".", 1)[1].isdigit()
                        or domain == b"home.arpa" or domain.endswith(b".home.arpa")):
                    raise ValueError("invalid domain")
                count += 1
    if count != entries or count < MIN_COUNT or not modified or modified > time.time() + 3600:
        raise ValueError("invalid feed metadata or count")
    return {"entries": count, "published": modified, "checked": path.stat().st_mtime}


def refresh(name):
    path = ROOT / (name + ".txt")
    temp = ROOT / (name + ".part")
    url = SOURCE + name + "-onlydomains.txt"
    deadline = time.monotonic() + 180
    try:
        with urlopen(url, timeout=30) as response, temp.open("wb") as f:
            if response.status != 200 or response.url != url:
                raise ValueError("unexpected response")
            while chunk := response.read(65536):
                if f.tell() + len(chunk) > MAX_BYTES or time.monotonic() > deadline:
                    raise ValueError("download limit exceeded")
                f.write(chunk)
            f.flush()
            os.fsync(f.fileno())
        info = validate(temp, name)
        with lock:
            previous = state.get(name, {})
            if (info["published"] < previous.get("published", 0)
                    or info["published"] < time.time() - 3 * DAY
                    or info["entries"] < previous.get("entries", 0) * 0.7):
                raise ValueError("stale or unexpectedly small feed")
            temp.replace(path)
            state[name] = info
        logging.info("%s updated, %d entries", name, info["entries"])
    finally:
        temp.unlink(missing_ok=True)


def restore():
    for name in TITLES:
        try:
            state[name] = validate(ROOT / (name + ".txt"), name)
        except (OSError, ValueError) as error:
            logging.warning("%s cache unavailable: %s", name, error)


def update_loop():
    retry = {}
    while True:
        for name in TITLES:
            now = time.time()
            if now < retry.get(name, state.get(name, {}).get("checked", 0) + DAY):
                continue
            try:
                refresh(name)
                retry.pop(name, None)
            except Exception as error:
                logging.warning("%s update failed, keeping cache: %s", name, error)
                retry[name] = time.time() + 3600
                with lock:
                    state.setdefault(name, {})["failed_at"] = time.time()
        time.sleep(60)


def snapshot():
    now = time.time()
    with lock:
        result = {name: state.get(name, {}).copy() for name in TITLES}
    for item in result.values():
        item["ready"] = "entries" in item
        item["stale"] = (now - item.get("checked", 0) > 2 * DAY
                         or now - item.get("published", 0) > 3 * DAY)
    return result


class Handler(BaseHTTPRequestHandler):
    timeout = 15

    def do_HEAD(self):
        self.do_GET()

    def do_GET(self):
        if self.path in ("/healthy", "/status"):
            data = snapshot()
            ok = all(v["ready"] and not v["stale"] for v in data.values())
            body = json.dumps(data).encode()
            self.send_response(200 if ok or self.path == "/status" else 503)
            self.send_header("Content-Type", "application/json")
            self.send_header("Content-Length", str(len(body)))
            self.end_headers()
            if self.command == "GET":
                self.wfile.write(body)
            return
        name = self.path[1:-4]
        if name not in TITLES or self.path != "/" + name + ".txt":
            self.send_error(404)
            return
        with lock:
            available = "entries" in state.get(name, {})
        if not available:
            self.send_error(503)
            return
        with (ROOT / (name + ".txt")).open("rb") as f:
            st = os.fstat(f.fileno())
            modified = self.date_time_string(st.st_mtime)
            unchanged = self.headers.get("If-Modified-Since") == modified
            self.send_response(304 if unchanged else 200)
            self.send_header("Last-Modified", modified)
            if not unchanged:
                self.send_header("Content-Type", "text/plain")
                self.send_header("Content-Length", str(st.st_size))
            self.end_headers()
            if not unchanged and self.command == "GET":
                shutil.copyfileobj(f, self.wfile)

    def log_request(self, code="-", size="-"):
        if int(code) >= 400:
            super().log_request(code, size)


if __name__ == "__main__":
    logging.basicConfig(level=logging.INFO)
    restore()
    threading.Thread(target=update_loop, daemon=True).start()
    ThreadingHTTPServer(("0.0.0.0", 8080), Handler).serve_forever()
