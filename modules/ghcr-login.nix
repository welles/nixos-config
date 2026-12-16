# Logs Docker (as root) in to ghcr.io at boot, for stacks with private images
# (e.g. red_dead_server). Order a stack after docker-login-ghcr.service.
#
# Needs the sops secret ghcr-pull in the host's secrets file, as env lines:
#   GHCR_USER=<GitHub user>
#   GHCR_TOKEN=<classic personal access token with only read:packages>
{
  config,
  pkgs,
  ...
}: {
  sops.secrets."ghcr-pull" = {
    owner = "root";
    group = "root";
    mode = "0400";
    restartUnits = ["docker-login-ghcr.service"];
  };

  systemd.services.docker-login-ghcr = {
    description = "Docker login to ghcr.io";
    requires = ["docker.service"];
    after = ["docker.service" "sops-install-secrets.service"];
    wantedBy = ["multi-user.target"];
    serviceConfig = {
      Type = "oneshot";
      RemainAfterExit = true;
      EnvironmentFile = config.sops.secrets."ghcr-pull".path;
    };
    script = ''
      printf '%s' "$GHCR_TOKEN" | ${pkgs.docker}/bin/docker login ghcr.io --username "$GHCR_USER" --password-stdin
    '';
  };
}
