#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/../docker-compose/obs"

# Docker restart policies handle reboots. This also reconciles a new deployment.
docker compose up -d prometheus loki
docker compose up -d --no-deps grafana
docker compose up -d vault-agent

# Do not expose a fresh installation's unauthenticated setup page.
docker compose run --rm -T --no-deps --entrypoint node uptime-kuma -e '
  const sql = require("@louislam/sqlite3");
  const db = new sql.Database("data/kuma.db", sql.OPEN_READONLY, err => {
    if (err) process.exit(1);
    db.get("SELECT count(*) AS n FROM user WHERE active = 1", (e, row) => {
      if (e || !row.n) process.exit(1);
      db.close();
    });
  });
' || { echo "No verified Kuma admin. See VAULT.md for private setup." >&2; exit 1; }
docker compose up -d uptime-kuma
