#!/bin/sh
set -eu
cd /etc/grafana/secrets
if ! [ -s admin_password ] || ! [ -s secret_key ]; then
  echo "Waiting for Vault Agent to render Grafana credentials"
fi
until [ -s client_secret ] && [ -r client_secret ] && [ -r admin_password ] && [ -s admin_password ] && [ -r secret_key ] && [ -s secret_key ]; do
  sleep 5
done
cd /usr/share/grafana
exec /run.sh "$@"
