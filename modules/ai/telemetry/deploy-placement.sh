#!/bin/bash
set -euo pipefail
test -e /etc/lab-sensor/managed
install -m 0644 -o root -g root "$stage/placement108.py" /etc/lab-sensor/placement108.py
install -m 0644 -o root -g root "$stage/lab-placement.service" /etc/systemd/system/lab-placement.service
install -m 0644 -o root -g root "$stage/sample.py" /etc/lab-sensor/sample.py
systemctl daemon-reload
systemctl enable lab-placement.service
systemctl restart lab-placement.service
