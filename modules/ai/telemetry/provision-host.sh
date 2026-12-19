#!/bin/bash
# Executed on Proxmox over authenticated administrative SSH.
set -euo pipefail
umask 077
if id lab-sensor >/dev/null 2>&1 && ! test -e /etc/lab-sensor/managed; then echo "Refusing to replace existing account" >&2; exit 1; fi
if ! id lab-sensor >/dev/null 2>&1; then
  useradd --system --user-group --home-dir /var/lib/lab-sensor --shell /bin/sh lab-sensor
fi
test "$(id -u lab-sensor)" != 0
test "$(getent passwd lab-sensor | cut -d: -f6)" = /var/lib/lab-sensor
test "$(id -Gn lab-sensor)" = lab-sensor
install -d -m 0755 -o root -g root /var/lib/lab-sensor /var/lib/lab-sensor/.ssh
install -d -m 0750 -o root -g lab-sensor /etc/lab-sensor
touch /etc/lab-sensor/managed
install -m 0644 -o root -g root "$stage/sample.py" /etc/lab-sensor/sample.py
install -m 0400 -o lab-sensor -g lab-sensor "$stage/host.key" /etc/lab-sensor/host.key
auth=/var/lib/lab-sensor/.ssh/authorized_keys
if [[ -e "$auth" ]] && ! grep -qF "command=\"/usr/bin/python3 -I /etc/lab-sensor/sample.py\"" "$auth"; then echo "Existing unrelated SSH account" >&2; exit 1; fi
printf 'restrict,from="192.168.1.50",command="/usr/bin/python3 -I /etc/lab-sensor/sample.py" %s\n' "$(cat "$stage/identity.pub")" > "$stage/authorized_keys"
install -m 0644 -o root -g root "$stage/authorized_keys" "$auth"
runuser -u lab-sensor -- python3 -I -c 'import runpy; print(runpy.run_path("/etc/lab-sensor/sample.py")["sensors"]())' >&2
bash "$stage/deploy-placement.sh" >&2
awk '{print "192.168.1.10", $1, $2}' /etc/ssh/ssh_host_ed25519_key.pub
