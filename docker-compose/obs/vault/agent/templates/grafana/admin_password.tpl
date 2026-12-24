{{- with secret "kv/data/obs/grafana/env" -}}
{{- if .Data.data.admin_password -}}{{ .Data.data.admin_password }}{{- else -}}{{ .Data.data.required_value_missing }}{{- end -}}
{{- end -}}
