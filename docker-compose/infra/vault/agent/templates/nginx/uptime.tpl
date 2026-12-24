{{- with pkiCert
  "pki-int-srv/issue/nginx"
  "common_name=uptime.home.arpa"
  "alt_names=uptime.home.arpa"
  "ttl=72h" -}}

{{- .Data.Key  | writeToFile "/vault/file/certs/uptime.key" "" "" "0644" -}}
{{- .Data.Cert | writeToFile "/vault/file/certs/uptime.crt" "" "" "0644" -}}
{{- .Data.CA   | writeToFile "/vault/file/certs/uptime.crt" "" "" "0644" "append,newline" -}}

{{- end -}}
