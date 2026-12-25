"""Serve only the atomic snapshot. No command execution or file browsing."""
from http.server import BaseHTTPRequestHandler, HTTPServer
from pathlib import Path


class Handler(BaseHTTPRequestHandler):
    def do_GET(self):
        if self.path != "/metrics":
            return self.send_error(404)
        try:
            body = Path("/run/homelab-pve/metrics").read_bytes()
        except FileNotFoundError:
            return self.send_error(503)
        self.send_response(200)
        self.send_header("Content-Type", "text/plain; version=0.0.4; charset=utf-8")
        self.send_header("Content-Length", str(len(body)))
        self.end_headers()
        self.wfile.write(body)

    def log_request(self, *args):
        pass


class Server(HTTPServer):
    def verify_request(self, request, address):
        request.settimeout(5)
        return address[0] == "192.168.1.30"


Server(("192.168.1.10", 9221), Handler).serve_forever()
