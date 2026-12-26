template {
  source = "/vault/agent/templates/nginx/filter.tpl"
  destination = "/vault/file/certs/.filter.rendered"
  error_on_missing_key = true
}

template {
  source = "/vault/agent/templates/filter/controller.env.tpl"
  destination = "/vault/file/filter/controller.env"
  perms = 0600
  backup = false
  error_on_missing_key = true
}
