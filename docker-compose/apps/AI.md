# Offline Hermes transport check

Run on Apps from /etc/nixos/docker-compose/apps. Keep the project separate
from compose.vault.yml and the deferred storage applications.

    docker compose -p apps-ai -f compose.ai.yml up -d --wait
    docker compose -p apps-ai -f compose.ai.yml run --rm hermes -z "Check local transport" --provider headroom --model gpt-4o-mini

For interactive use run the same command without arguments after hermes.
The model name and key are placeholders. Only the local mock responds,
always with APPS_LOCAL_OK. This checks transport, not compression quality.
The two internal networks publish no ports. Keep real credentials out of
this stack. For a fresh volume initialize /opt/data with UID/GID 10000
before the first CLI run.
