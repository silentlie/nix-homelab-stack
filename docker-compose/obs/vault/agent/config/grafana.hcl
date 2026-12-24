template {
  source = "/vault/templates/grafana/admin_password.tpl"
  destination = "/run/secrets/grafana/admin_password"
  perms = "0640"
  backup = false
  error_on_missing_key = true
}

template {
  source = "/vault/templates/grafana/secret_key.tpl"
  destination = "/run/secrets/grafana/secret_key"
  perms = "0640"
  backup = false
  error_on_missing_key = true
}

template {
  source = "/vault/templates/grafana/client_secret.tpl"
  destination = "/run/secrets/grafana/client_secret"
  perms = "0640"
  backup = false
  error_on_missing_key = true
}
