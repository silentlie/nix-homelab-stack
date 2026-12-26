{{- with pkiCert
  "pki-int-srv/issue/nginx"
  "common_name=filter"
  "alt_names=filter.home.arpa,filter"
  "ttl=72h" -}}
{{- .Data.Key  | writeToFile "/vault/file/certs/filter.key" "" "root" "0640" -}}
{{- .Data.Cert | writeToFile "/vault/file/certs/filter.crt" "" "" "0644" -}}
{{- .Data.CA   | writeToFile "/vault/file/certs/filter.crt" "" "" "0644" "append,newline" -}}
{{- end -}}
