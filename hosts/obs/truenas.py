"""Accept only the local TrueNAS pool and disk report for Alloy."""
from http.server import BaseHTTPRequestHandler, HTTPServer
from pathlib import Path
import re
import time


def render(body):
    values = {}
    for line in body.splitlines():
        name, *fields = line.split('\t')
        if not re.fullmatch(r'[a-zA-Z0-9_.-]{1,64}', name):
            raise ValueError
        if len(fields) == 3:
            size, used, state = fields
            label = '{pool="' + name + '"}'
            values['pool_size_bytes' + label] = int(size)
            values['pool_used_bytes' + label] = int(used)
            values['pool_online' + label] = int(state == 'ONLINE')
        else:
            passed, temp = fields
            label = '{disk="' + name + '"}'
            values['smart_available' + label] = int(passed in ('true', 'false'))
            if passed in ('true', 'false'):
                values['smart_passed' + label] = int(passed == 'true')
            if temp != 'null':
                values['temperature_celsius' + label] = int(temp)
    if 'pool_online{pool="tank"}' not in values:
        raise ValueError
    values['report_timestamp_seconds'] = int(time.time())
    return ''.join(f'truenas_{k} {v}\n' for k, v in values.items())


class Report(BaseHTTPRequestHandler):
    timeout = 5

    def do_POST(self):
        if self.client_address[0] != '192.168.1.7' or self.path != '/health':
            return self.send_error(403)
        try:
            length = int(self.headers.get('Content-Length', '0'))
            if not 0 < length <= 8192:
                raise ValueError
            body = self.rfile.read(length)
            if len(body) != length:
                raise ValueError
            metrics = render(body.decode('ascii'))
        except ValueError:
            return self.send_error(400)
        tmp = Path('/run/obs-metrics/truenas.tmp')
        tmp.write_text(metrics)
        tmp.replace(tmp.with_suffix('.prom'))
        self.send_response(204)
        self.end_headers()


if __name__ == '__main__':
    HTTPServer(('192.168.1.30', 9222), Report).serve_forever()
