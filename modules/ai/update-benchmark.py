"""One systemd socket request, fixed upstream and checkout. No shell input."""
import fcntl
import os
import re
import subprocess
import sys

UPSTREAM = "git@github.com:silentlie/local-llm-lab.git"


def git(*args):
    return subprocess.run(["git", "-c", "core.hooksPath=/dev/null", *args],
                          check=True, stdout=subprocess.PIPE, stdin=subprocess.DEVNULL,
                          text=True, timeout=60).stdout.strip()


def update(expected):
    if not re.fullmatch("[a-f0-9]{40}", expected):
        raise ValueError("Invalid SHA")
    if git("branch", "--show-current") != "main" or git("status", "--porcelain", "-uall"):
        raise ValueError("Require clean main")
    git("fetch", "--no-tags", "--no-recurse-submodules", UPSTREAM, "refs/heads/main")
    if git("rev-parse", "FETCH_HEAD") != expected:
        raise ValueError("Stale main SHA")
    git("merge-base", "--is-ancestor", "HEAD", expected)
    git("merge", "--ff-only", "--no-overwrite-ignore", expected)
    if git("rev-parse", "HEAD") != expected:
        raise ValueError("Unexpected checkout")


if __name__ == "__main__":
    line = sys.stdin.readline(42)
    if not re.fullmatch("[a-f0-9]{40}\\n", line):
        raise ValueError("Expected a single SHA")
    os.environ["GIT_SSH_COMMAND"] = (
        "ssh -F /dev/null -o BatchMode=yes -o IdentitiesOnly=yes -o StrictHostKeyChecking=yes "
        "-o UserKnownHostsFile=/etc/llm-lab/github_known_hosts "
        "-i " + os.environ["CREDENTIALS_DIRECTORY"] + "/deploy")
    with open("/home/admin/ai-lab/lab.lock", "a") as lock:
        fcntl.flock(lock, fcntl.LOCK_EX | fcntl.LOCK_NB)
        update(line.strip())
        print(line.strip(), flush=True)
