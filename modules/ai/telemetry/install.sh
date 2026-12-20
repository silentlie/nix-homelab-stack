#!/usr/bin/env bash
# Run from the AI guest as admin, while idle.
set -euo pipefail
cd "$(dirname "$0")"
test "$(hostname -s)" = ai
test "$(id -un)" = admin
umask 077
exec 9>>/home/admin/ai-lab/lab.lock
flock -n 9 || { echo "Lab busy"; exit 1; }
sudo -v
stage=$(mktemp -d)
trap 'rm -rf "$stage"' EXIT
key=/var/lib/secrets/lab-sensor-ssh
shared=/etc/llm-lab/host.key
profile=/etc/llm-lab/pilot.json
if sudo test -e "$profile"; then
  echo "Existing profile preserved. Review it before reprovisioning."
  exit 1
fi
sudo install -d -m 0755 /etc/llm-lab
ssh -o StrictHostKeyChecking=yes root@192.168.1.10 'test "$(id -u)" = 0'
if ! sudo test -e "$key"; then
  sudo ssh-keygen -q -t ed25519 -N '' -f "$key"
fi
if ! sudo test -e "$shared"; then
  sudo install -m 0400 -o admin -g users /dev/null "$shared"
  head -c 32 /dev/urandom | sudo tee "$shared" >/dev/null
fi
test "$(wc -c < "$shared")" = 32
sudo ssh-keygen -y -f "$key" | cut -d" " -f1,2 > "$stage/identity.pub"
cp "$shared" "$stage/host.key"
cp diagnostics.py lab-diagnostics.service placement108.py lab-placement.service deploy-placement.sh sample.py provision-host.sh "$stage/"
tar -C "$stage" -cf - diagnostics.py lab-diagnostics.service placement108.py lab-placement.service deploy-placement.sh sample.py provision-host.sh host.key identity.pub |
  ssh -o StrictHostKeyChecking=yes root@192.168.1.10 'set -eu; umask 077; stage=$(mktemp -d /run/lab-install.XXXXXX); export stage; trap "rm -rf $stage" EXIT; tar -C "$stage" -xf -; bash "$stage/provision-host.sh"' > "$stage/known_hosts"
grep -Eq '^192\.168\.1\.10 ssh-ed25519 [a-zA-Z0-9+/=]+$' "$stage/known_hosts"
sudo install -m 0644 "$stage/known_hosts" /etc/llm-lab/sensor_known_hosts
sudo systemctl restart lab-telemetry.service
sudo -u admin -g lab-telemetry "$(command -v python3)" -B calibrate.py /home/admin/local-llm-lab > "$stage/profile"
sudo install -o root -g lab-telemetry -m 0640 "$stage/profile" "$profile"
sudo systemctl restart llm-lab-broker.service
sudo systemctl is-active lab-telemetry.service llm-lab-broker.service
echo "Unapproved profile installed. Run lab readiness before reviewing approval."
