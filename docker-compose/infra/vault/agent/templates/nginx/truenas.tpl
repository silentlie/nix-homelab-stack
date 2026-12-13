{{- with pkiCert
  "pki-int-srv/issue/nginx"
  "common_name=truenas"
  "alt_names=truenas.home.arpa,truenas"
  "ttl=72h" -}}

{{- .Data.Key  | writeToFile "/vault/file/certs/truenas.key" "" "" "0644" -}}
{{- .Data.Cert | writeToFile "/vault/file/certs/truenas.crt" "" "" "0644" -}}
{{- .Data.CA   | writeToFile "/vault/file/certs/truenas.crt" "" "" "0644" "append,newline" -}}

{{- end -}}