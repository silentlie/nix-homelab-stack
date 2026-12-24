{{- with secret "kv/data/obs/grafana/env" -}}
{{- if .Data.data.secret_key -}}{{ .Data.data.secret_key }}{{- else -}}{{ .Data.data.required_value_missing }}{{- end -}}
{{- end -}}
