{{ with secret "kv/data/dns-controller/env" -}}
DATABASE_URL=postgresql://dns_controller:{{ .Data.data.db_password }}@postgres:5432/dns_controller?sslmode=disable
TECHNITIUM_TOKEN={{ .Data.data.token }}
{{ with .Data.data.ad_domains }}AD_DOMAINS={{ . }}
{{ end }}{{ with .Data.data.tracking_domains }}TRACKING_DOMAINS={{ . }}
{{ end }}{{ end }}
