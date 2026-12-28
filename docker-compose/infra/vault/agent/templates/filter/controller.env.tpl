{{ with secret "kv/data/dns-controller/env" -}}
DATABASE_URL=postgresql://dns_controller:{{ .Data.data.db_password }}@postgres:5432/dns_controller?sslmode=disable
TECHNITIUM_TOKEN={{ .Data.data.token }}
{{ with .Data.data.ad_domains }}AD_DOMAINS={{ . }}
{{ end }}{{ with .Data.data.tracking_domains }}TRACKING_DOMAINS={{ . }}
{{ end }}{{ if and (eq (index .Data.data "vpn_enabled") "true") (index .Data.data "opnsense_key") (index .Data.data "opnsense_secret") }}OPNSENSE_URL=https://filter.home.arpa:8443
OPNSENSE_KEY={{ .Data.data.opnsense_key }}
OPNSENSE_SECRET={{ .Data.data.opnsense_secret }}
VPN_ALIAS=VPN_CLIENTS
{{ end }}{{ end }}
