"""Offline transport test only. Never execute or log prompt contents."""
from http.server import BaseHTTPRequestHandler, HTTPServer
import json
import time


class Mock(BaseHTTPRequestHandler):
    def do_GET(self):
        if self.path != "/v1/models":
            return self.send_error(404)
        self.send_response(200)
        self.send_header("Content-Type", "application/json")
        self.end_headers()
        self.wfile.write(b'{"object":"list","data":[{"id":"gpt-4o-mini","object":"model","context_length":128000}]}')

    def do_POST(self):
        if self.path != "/v1/chat/completions":
            return self.send_error(404)
        body = json.loads(self.rfile.read(int(self.headers["Content-Length"])))
        if not body.get("messages"):
            return self.send_error(400)
        stream = body.get("stream", False)
        result = dict(id="chatcmpl-local", created=int(time.time()), model=body["model"],
                      object="chat.completion.chunk" if stream else "chat.completion")
        message = dict(role="assistant", content="APPS_LOCAL_OK")
        self.send_response(200)
        self.send_header("Content-Type", "text/event-stream" if stream else "application/json")
        self.end_headers()
        if stream:
            for delta, reason in [(message, None), ({}, "stop")]:
                result["choices"] = [dict(index=0, delta=delta, finish_reason=reason)]
                self.wfile.write(b"data: " + json.dumps(result).encode() + b"\n\n")
            self.wfile.write(b"data: [DONE]\n\n")
        else:
            result["choices"] = [dict(index=0, message=message, finish_reason="stop")]
            self.wfile.write(json.dumps(result).encode())


HTTPServer(("0.0.0.0", 8080), Mock).serve_forever()
