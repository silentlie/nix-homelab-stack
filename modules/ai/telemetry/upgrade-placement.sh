#!/usr/bin/env bash
# Existing VM 108 installation only. Keep keys, thresholds and hybrid profile.
set -euo pipefail
cd "$(dirname "$0")"
test "$(hostname -s)" = ai
test "$(id -un)" = admin
exec 9>>/home/admin/ai-lab/lab.lock
flock -n 9 || { echo "Lab busy"; exit 1; }
sudo -v
sudo test -f /etc/llm-lab/pilot.json
tar -cf - diagnostics.py lab-diagnostics.service placement108.py lab-placement.service sample.py deploy-placement.sh |
  ssh -o StrictHostKeyChecking=yes root@192.168.1.10 'set -eu; umask 077; stage=$(mktemp -d /run/lab-upgrade.XXXXXX); export stage; trap "rm -rf $stage" EXIT; tar -C "$stage" -xf -; bash "$stage/deploy-placement.sh"; sleep 3; cat /run/lab-placement/live.json; echo'
sudo systemctl restart lab-telemetry.service
sudo systemctl is-active lab-telemetry.service llm-lab-broker.service
