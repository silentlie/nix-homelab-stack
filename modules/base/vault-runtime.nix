{ ... }:
{
  # Vault image UID 100. Setgid passes the Grafana reader group to new files.
  users.groups.obs-grafana.gid = 47300;
  systemd.tmpfiles.rules = [
    "d /run/secrets/vault-agent 0700 100 1000 -"
    "d /run/secrets/grafana 2750 100 obs-grafana -"
  ];
  systemd.services.docker.after = [ "systemd-tmpfiles-setup.service" ];
}
