# Access to the Home Assistant instance at `homeAssistantUrl` through its
# REST and WebSocket APIs from every login shell, mainly so Claude Code can
# change its configuration (dashboards, automations, helpers, …).
#
# Exports `HASS_SERVER` and `HASS_TOKEN` and installs `hass-cli`, which reads
# them, for REST (`hass-cli raw get /api/config`) and WebSocket commands
# (`hass-cli raw ws lovelace/config --json '{"url_path":"dashboard-zuhause"}'`).
# `raw ws` prints Home Assistant's whole answer and exits 0 even if the command
# failed, so check `success` in it.
#
# The long-lived access token is the same on every host and lives in this
# module's secrets.yaml; it is read from the decrypted secret at shell
# start, so it never ends up in the Nix store.
{
  config,
  lib,
  user,
  homeAssistantUrl,
  ...
}: let
  token = config.sops.secrets."home-assistant-token".path;
in {
  imports = [../packages/home-assistant-cli.nix];

  sops.secrets."home-assistant-token" = {
    sopsFile = ./secrets.yaml;
    owner = user;
    mode = "0400";
  };

  environment.extraInit = ''
    if [ -r ${token} ]; then
      HASS_SERVER=${lib.escapeShellArg homeAssistantUrl}
      HASS_TOKEN="$(cat ${token})"
      export HASS_SERVER HASS_TOKEN
    fi
  '';
}
