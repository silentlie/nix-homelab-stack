auto_auth {
  method "approle" {
    mount_path = "auth/approle"
    config = {
      role_id_file_path = "/vault/file/approle/role_id"
    }
  }
  sink "file" {
    config = {
      path = "/run/secrets/vault-agent/token"
      mode = 0600
    }
  }
}
