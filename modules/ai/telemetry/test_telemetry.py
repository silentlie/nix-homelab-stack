
import json
from pathlib import Path
import tempfile
import unittest

from calibrate import calibrate
from receive import publish
from sample import sensors, signed, PROBES


def samples():
    return [dict(host="pve", boot="boot", at=i, available_gib=62, temp_c=46,
                 packages={"a": 45, "b": 46}, services_ms={k: 2 for k in PROBES},
                 pswpin=0, pswpout=0, oom_kill=0) for i in range(30)]


class TelemetryTests(unittest.TestCase):
    def test_profile(self):
        cfg = calibrate({"approved": True}, samples())
        self.assertFalse(cfg["approved"])
        self.assertEqual(cfg["telemetry"]["limits"]["max_temp_c"], 76)

    def test_reject(self):
        for k, v in dict(pswpin=2, pswpout=2, oom_kill=1, boot="other", at=99,
                         available_gib=20, packages={}, services_ms={k: 1000 for k in PROBES}).items():
            rows = samples()
            rows[-1][k] = v
            with self.subTest(k=k), self.assertRaises(ValueError):
                calibrate({}, rows)
        rows = samples()
        rows[5].update(temp_c=75, packages={"a": 75, "b": 45})
        with self.assertRaises(ValueError):
            calibrate({}, rows)

    def test_coretemp(self):
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp)
            for n in range(2):
                with self.assertRaises(RuntimeError):
                    sensors(root)
                hw = root / f"hwmon{n}"
                hw.mkdir()
                (hw / "name").write_text("coretemp")
                (hw / "temp1_label").write_text(f"Package id {n}")
            self.assertEqual(len(sensors(root)), 2)

    def test_publish(self):
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp)
            doc = signed(samples()[0], b"x"*32)
            publish(json.dumps(doc).encode() + b"\n", root)
            with self.assertRaises(ValueError):
                publish(b"x"*8193, root)
            file = root / "host.json"
            self.assertEqual(file.stat().st_mode & 0o777, 0o640)
            self.assertEqual(json.loads(file.read_text()), doc)


if __name__ == "__main__":
    unittest.main()
