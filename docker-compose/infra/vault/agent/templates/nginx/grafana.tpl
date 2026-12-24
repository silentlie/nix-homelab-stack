{{- with pkiCert
  "pki-int-srv/issue/nginx"
  "common_name=grafana.home.arpa"
  "alt_names=grafana.home.arpa"
  "ttl=72h" -}}

{{- .Data.Key  | writeToFile "/vault/file/certs/grafana.key" "" "" "0644" -}}
{{- .Data.Cert | writeToFile "/vault/file/certs/grafana.crt" "" "" "0644" -}}
{{- .Data.CA   | writeToFile "/vault/file/certs/grafana.crt" "" "" "0644" "append,newline" -}}

{{- end -}}
