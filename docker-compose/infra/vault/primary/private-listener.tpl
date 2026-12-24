# Only loaded after infra's PKI agent has issued the Vault certificate.
listener "tcp" {
  address         = "10.50.0.2:8202"
  cluster_address = "127.0.0.1:8203"
  tls_cert_file   = "/vault/private/vault.crt"
  tls_key_file    = "/vault/private/vault.key"
}
