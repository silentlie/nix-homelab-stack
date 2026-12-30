"""Private, read-only VPN Gate CSV cache sidecar for the controller backend."""

import json
import logging
import os
from pathlib import Path
import shutil
import threading
import time
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from urllib.request import Request, urlopen

ROOT = Path("/data")
SOURCE = "https://www.vpngate.net/api/iphone/"
CACHE_FILE = ROOT / "vpngate.csv"
REFRESH_INTERVAL = 15 * 60
MANUAL_COOLDOWN = 60
MAX_BYTES = 8 * 1024 * 1024
state = {"ready": False, "checked": 0.0, "last_refresh": 0.0, "bytes": 0, "failed_at": None}
lock = threading.Lock()


def validate_csv(path):
    size = path.stat().st_size
    if not 0 < size <= MAX_BYTES:
        raise ValueError("invalid catalog size")
    with path.open("rb") as f:
        first = f.readline(256)
        second = f.readline(1024)
    if not first.startswith(b"*vpn_servers"):
        raise ValueError("unexpected directory header")
    if not second.rstrip(b"\r\n").endswith(b"OpenVPN_ConfigData_Base64"):
        raise ValueError("unexpected CSV columns")
    return size


def refresh(force=False):
    with lock:
        now = time.time()
        if force and now - state["last_refresh"] < MANUAL_COOLDOWN:
            return False
        state["last_refresh"] = now

    temp = ROOT / "vpngate.csv.part"
    deadline = time.monotonic() + 30
    req = Request(SOURCE, headers={"User-Agent": "internet-controller-vpn-feeds/1.0"})
    try:
        with urlopen(req, timeout=20) as response, temp.open("wb") as f:
            if response.status != 200:
                raise ValueError(f"unexpected HTTP {response.status}")
            while chunk := response.read(65536):
                if f.tell() + len(chunk) > MAX_BYTES or time.monotonic() > deadline:
                    raise ValueError("download limit exceeded")
                f.write(chunk)
            f.flush()
            os.fsync(f.fileno())
        size = validate_csv(temp)
        temp.replace(CACHE_FILE)
        with lock:
            state.update({"ready": True, "checked": time.time(), "bytes": size, "failed_at": None})
        logging.info("vpngate catalog updated, %d bytes", size)
        return True
    except Exception:
        with lock:
            state["failed_at"] = time.time()
        raise
    finally:
        temp.unlink(missing_ok=True)


def restore():
    try:
        size = validate_csv(CACHE_FILE)
        with lock:
            state.update({"ready": True, "checked": CACHE_FILE.stat().st_mtime, "bytes": size})
    except (OSError, ValueError) as error:
        logging.warning("vpngate cache unavailable: %s", error)


def update_loop():
    while True:
        with lock:
            due = time.time() >= state["checked"] + REFRESH_INTERVAL
        if due:
            try:
                refresh(force=False)
            except Exception as error:
                logging.warning("vpngate refresh failed, keeping cache: %s", error)
        time.sleep(60)


class Handler(BaseHTTPRequestHandler):
    timeout = 15

    def _send_json(self, code, payload):
        body = json.dumps(payload).encode()
        self.send_response(code)
        self.send_header("Content-Type", "application/json")
        self.send_header("Content-Length", str(len(body)))
        self.end_headers()
        if self.command != "HEAD":
            self.wfile.write(body)

    def do_HEAD(self):
        self.do_GET()

    def do_GET(self):
        if self.path in ("/healthy", "/status"):
            with lock:
                snap = state.copy()
            snap["stale"] = time.time() - snap["checked"] > 6 * 3600
            ok = snap["ready"] and not snap["stale"]
            self._send_json(200 if ok or self.path == "/status" else 503, snap)
            return
        if self.path != "/vpngate.csv":
            self.send_error(404)
            return
        with lock:
            available = state["ready"]
        if not available:
            self.send_error(503)
            return
        with CACHE_FILE.open("rb") as f:
            st = os.fstat(f.fileno())
            self.send_response(200)
            self.send_header("Content-Type", "text/csv; charset=utf-8")
            self.send_header("Content-Length", str(st.st_size))
            self.send_header("Last-Modified", self.date_time_string(st.st_mtime))
            self.end_headers()
            if self.command == "GET":
                shutil.copyfileobj(f, self.wfile)

    def do_POST(self):
        if self.path != "/refresh":
            self.send_error(404)
            return
        try:
            updated = refresh(force=True)
            self._send_json(200 if updated else 429, {"updated": updated})
        except Exception as error:
            logging.warning("manual vpngate refresh failed: %s", error)
            self._send_json(502, {"updated": False})

    def log_request(self, code="-", size="-"):
        if int(code) >= 400:
            super().log_request(code, size)


if __name__ == "__main__":
    logging.basicConfig(level=logging.INFO)
    restore()
    threading.Thread(target=update_loop, daemon=True).start()
    ThreadingHTTPServer(("0.0.0.0", 8080), Handler).serve_forever()
