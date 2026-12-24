{{ with secret "kv/data/vaultwarden/env" }}

DOMAIN={{ .Data.data.domain }}
SIGNUPS_ALLOWED={{ .Data.data.signups_allowed }}
INVITATIONS_ALLOWED={{ .Data.data.invitation_allowed }}
SENDS_ALLOWED={{ .Data.data.sends_allowed }}
{{ with .Data.data.admin_token }}
ADMIN_TOKEN='{{ . }}'
{{ end }}
{{ end }}

{{ with secret "database/static-creds/vaultwarden" }}
DATABASE_URL=postgresql://{{ .Data.username }}:{{ .Data.password }}@postgres:5432/vaultwarden?sslmode=disable
{{ end }}
