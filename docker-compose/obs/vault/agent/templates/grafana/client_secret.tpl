{{- with secret "kv/data/obs/grafana/oauth" -}}
{{- if .Data.data.client_secret -}}{{ .Data.data.client_secret }}{{- else -}}{{ .Data.data.required_value_missing }}{{- end -}}
{{- end -}}
