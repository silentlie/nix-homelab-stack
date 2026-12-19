"""Run with python3 test_update_benchmark.py. No network or host changes."""
import os
import runpy
import subprocess
import tempfile
import unittest
from pathlib import Path


class UpdateTest(unittest.TestCase):
    def test_local_main_only(self):
        update = runpy.run_path(str(Path(__file__).with_name("update-benchmark.py")))["update"]
        with tempfile.TemporaryDirectory() as tmp:
            self.addCleanup(os.chdir, os.getcwd())
            os.chdir(tmp)

            def git(*args):
                return subprocess.check_output(["git", "-c", "user.name=Fixture",
                    "-c", "user.email=test@example.invalid", *args], text=True).strip()

            git("init", "-q", "-b", "main", "source")
            git("-C", "source", "commit", "-qm", "init", "--allow-empty")
            git("clone", "-q", "source", "checkout")
            old = git("-C", "source", "rev-parse", "HEAD")
            git("-C", "source", "commit", "-qm", "next", "--allow-empty")
            new = git("-C", "source", "rev-parse", "HEAD")
            update.__globals__["UPSTREAM"] = str(Path("source").absolute())
            os.chdir("checkout")
            with self.assertRaises(ValueError):
                update(old)
            Path("dirty").touch()
            with self.assertRaises(ValueError):
                update(new)
            Path("dirty").unlink()
            self.assertEqual(git("rev-parse", "HEAD"), old)
            update(new)
            self.assertEqual(git("rev-parse", "HEAD"), new)
            git("-C", "../source", "reset", "--hard", old)
            with self.assertRaises(subprocess.CalledProcessError):
                update(old)
            self.assertEqual(git("rev-parse", "HEAD"), new)
            os.chdir("..")


if __name__ == "__main__":
    unittest.main()
