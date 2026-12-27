import io
import json
import tempfile
import threading
import time
import unittest
from unittest.mock import patch
from urllib.error import HTTPError
from urllib.request import urlopen

import server as s


def feed(name="pro", count=10, age=0):
    date = time.strftime("%d %b %Y %H:%M UTC", time.gmtime(time.time() - age))
    return (b"# Title: HaGeZi's " + s.TITLES[name] + b" - test\n"
            + f"# Last modified: {date}\n# Number of entries: {count}\n".encode()
            + b"".join(f"d{i}.test\n".encode() for i in range(count)))


def install(name="pro", body=None):
    response = io.BytesIO(feed(name) if body is None else body)
    response.status = 200
    response.url = s.SOURCE + name + "-onlydomains.txt"
    with patch.object(s, "urlopen", return_value=response) as request:
        s.refresh(name)
        request.assert_called_once_with(response.url, timeout=30)


class Feeds(unittest.TestCase):
    def setUp(self):
        directory = tempfile.TemporaryDirectory()
        self.addCleanup(directory.cleanup)
        config = patch.multiple(s, ROOT=s.Path(directory.name), MIN_COUNT=2, state={})
        config.start()
        self.addCleanup(config.stop)

    def test_reject_invalid_updates_and_recover_after_restart(self):
        original = feed()
        install(body=original)
        for invalid in (b"", b"<html>bad gateway</html>", original[:-1],
                        original.replace(b"d1.test", b"home.arpa"),
                        original.replace(b"d2.test", b"*.test"),
                        original.replace(b"d3.test", b"192.0.2.1"),
                        original.replace(b"d4.test\n", b""),
                        feed("nsfw"), feed(count=6), feed(age=4*s.DAY)):
            with self.subTest(invalid=invalid), self.assertRaises(ValueError):
                install(body=invalid)
            self.assertFalse((s.ROOT / "pro.part").exists())
            self.assertEqual((s.ROOT / "pro.txt").read_bytes(), original)
        s.state.clear()
        (s.ROOT / "tif.txt").write_bytes(b"corrupt")
        s.restore()
        self.assertTrue(s.snapshot()["pro"]["ready"])
        self.assertFalse(s.snapshot()["tif"]["ready"])

    def test_limit(self):
        with patch.object(s, "MAX_BYTES", 100), self.assertRaises(ValueError):
            install()
        self.assertFalse(s.snapshot()["pro"]["ready"])

    def test_retry_keeps_cache(self):
        for name in s.TITLES:
            install(name)
        s.state["pro"]["checked"] -= s.DAY + 1
        with patch.object(s, "urlopen", side_effect=TimeoutError) as request, \
             patch.object(s.time, "sleep", side_effect=[None, StopIteration]), \
             self.assertRaises(StopIteration):
            s.update_loop()
        request.assert_called_once()
        self.assertIn("failed_at", s.state["pro"])
        self.assertTrue(s.snapshot()["pro"]["ready"])
        install()
        self.assertNotIn("failed_at", s.state["pro"])

    def test_http(self):
        server = s.ThreadingHTTPServer(("127.0.0.1", 0), s.Handler)
        self.addCleanup(server.server_close)
        thread = threading.Thread(target=server.serve_forever, daemon=True)
        thread.start()
        self.addCleanup(server.shutdown)
        base = f"http://127.0.0.1:{server.server_port}"

        def check_error(path, status):
            with self.assertRaises(HTTPError) as error:
                urlopen(base + path, timeout=5)
            error.exception.close()
            self.assertEqual(error.exception.code, status)

        check_error("/healthy", 503)
        check_error("/pro.txt", 503)
        check_error("/../pro.txt", 404)
        check_error("/pro.part", 404)
        contents = {name: feed(name) for name in s.TITLES}
        for name, data in contents.items():
            install(name, data)
            with urlopen(base + "/" + name + ".txt", timeout=5) as reply:
                self.assertEqual(reply.read(), data)
        with urlopen(base + "/healthy", timeout=5) as reply:
            self.assertEqual(reply.status, 200)
        s.state["pro"]["checked"] -= 3 * s.DAY
        check_error("/healthy", 503)
        with urlopen(base + "/status", timeout=5) as reply:
            self.assertTrue(json.load(reply)["pro"]["stale"])
        with urlopen(base + "/pro.txt", timeout=5) as reply:
            self.assertEqual(reply.read(), contents["pro"])
