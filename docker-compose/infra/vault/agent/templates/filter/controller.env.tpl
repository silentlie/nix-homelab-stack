{{ with secret "kv/data/dns-controller/env" -}}
DATABASE_URL=postgresql://dns_controller:{{ .Data.data.db_password }}@postgres:5432/dns_controller?sslmode=disable
TECHNITIUM_TOKEN={{ .Data.data.token }}
{{ with .Data.data.ad_domains }}AD_DOMAINS={{ . }}
{{ end }}{{ with .Data.data.tracking_domains }}TRACKING_DOMAINS={{ . }}
{{ end }}{{ if and (eq (index .Data.data "vpn_enabled") "true") (index .Data.data "opnsense_key") (index .Data.data "opnsense_secret") }}OPNSENSE_URL=https://filter.home.arpa:8443
OPNSENSE_KEY={{ .Data.data.opnsense_key }}
OPNSENSE_SECRET={{ .Data.data.opnsense_secret }}
VPN_ALIAS=VPN_CLIENTS
VPN_FEEDS_URL=http://10.203.254.234:8080
VPN_SLOTS_JSON=[{"slot_id":"slot1","instance_uuid":"eab8c531-4a36-4b4a-870a-91f5144359ec","alias_name":"VPN_CLIENTS"},{"slot_id":"slot2","instance_uuid":"0c029fae-bd24-4465-bc56-17ec4ff511d9","alias_name":"VPN_SLOT_2_CLIENTS"},{"slot_id":"slot3","instance_uuid":"543cbe28-5e34-43a6-9ecd-11d1c5f2b734","alias_name":"VPN_SLOT_3_CLIENTS"}]
{{ end }}{{ end }}
