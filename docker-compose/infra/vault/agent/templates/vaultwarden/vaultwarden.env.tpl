{{ with secret "kv/data/vaultwarden/env" }}

DOMAIN={{ .Data.data.domain }}
SIGNUPS_ALLOWED={{ .Data.data.signups_allowed }}
INVITATIONS_ALLOWED={{ .Data.data.invitation_allowed }}
SENDS_ALLOWED={{ .Data.data.sends_allowed }}
{{ with .Data.data.sso_client_secret }}
SSO_CLIENT_SECRET={{ . }}
SSO_CLIENT_ID=vaultwarden-home
SSO_AUTHORITY=https://authentik.home.arpa/application/o/vaultwarden/
SSO_SCOPES=email profile offline_access
SSO_ENABLED=true
SSO_PKCE=true
SSO_TRUSTED_DEVICE_ENCRYPTION=true
SSO_ONLY=false
SSO_SIGNUPS_ALLOWED=false
SSO_SIGNUPS_MATCH_EMAIL=true
SSO_ALLOW_UNKNOWN_EMAIL_VERIFICATION=false
{{ end }}
{{ with .Data.data.admin_token }}
ADMIN_TOKEN='{{ . }}'
{{ end }}
{{ end }}

{{ with secret "database/static-creds/vaultwarden" }}
DATABASE_URL=postgresql://{{ .Data.username }}:{{ .Data.password }}@postgres:5432/vaultwarden?sslmode=disable
{{ end }}
