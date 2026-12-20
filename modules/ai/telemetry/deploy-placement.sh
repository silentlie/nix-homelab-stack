#!/bin/bash
set -euo pipefail
test -e /etc/lab-sensor/managed
install -m 0644 -o root -g root "$stage/placement108.py" /etc/lab-sensor/placement108.py
install -m 0644 -o root -g root "$stage/lab-placement.service" /etc/systemd/system/lab-placement.service
install -m 0644 -o root -g root "$stage/sample.py" /etc/lab-sensor/sample.py
install -D -m 0644 -o root -g root "$stage/diagnostics.py" /usr/local/lib/lab-diagnostics.py
install -m 0644 -o root -g root "$stage/lab-diagnostics.service" /etc/systemd/system/lab-diagnostics.service
systemctl daemon-reload
systemctl enable lab-placement.service
systemctl restart lab-placement.service
systemctl enable lab-diagnostics.service
systemctl restart lab-diagnostics.service
