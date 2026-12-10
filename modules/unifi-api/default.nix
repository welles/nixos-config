# Access to the UniFi Network application on the gateway at `unifiUrl`
# through its local API from every login shell, mainly so Claude Code can
# inspect and change the network (firewall policies, NAT, DNS records,
# IPS settings, flows, …) without opening the web UI.
#
# Exports `UNIFI_URL`, `UNIFI_API_KEY` and `UNIFI_INSECURE` and installs
# `unifly`, which reads them: typed commands (`unifly firewall policies
# list`) for the Integration API, and `unifly api <path>` for raw requests
# to the session API (`unifly api api/s/default/rest/setting`) or the v2
# API (`unifly api v2/api/site/default/firewall-policies`). With an API key
# most of the session API works over HTTP too; live streaming (`events
# watch`, the TUI's WebSocket) needs a username/password login. `unifly
# skill` prints its agent guide.
#
# UniFi OS consoles serve a self-signed certificate by default, hence
# UNIFI_INSECURE. Without TLS verification, whatever answers at `unifiUrl`
# gets the key: only import this on hosts that stay on the home network,
# or give them a `unifiUrl` that exists nowhere else.
#
# Nothing is persisted: everything unifly needs comes from the environment,
# so it never writes a profile to ~/.config/unifly. A username/password
# profile (for `events watch`) would need that directory persisted.
#
# The API key (Settings → Control Plane → Integrations on the gateway) is
# the same on every host and lives in this module's secrets.yaml; it is
# read from the decrypted secret at shell start, so it never ends up in
# the Nix store.
{
  config,
  lib,
  user,
  unifiUrl,
  ...
}: let
  apiKey = config.sops.secrets."unifi-api-key".path;
in {
  imports = [../packages/unifly.nix];

  sops.secrets."unifi-api-key" = {
    sopsFile = ./secrets.yaml;
    owner = user;
    mode = "0400";
  };

  environment.extraInit = ''
    if [ -r ${apiKey} ]; then
      UNIFI_URL=${lib.escapeShellArg unifiUrl}
      UNIFI_API_KEY="$(cat ${apiKey})"
      UNIFI_INSECURE=true
      export UNIFI_URL UNIFI_API_KEY UNIFI_INSECURE
    fi
  '';
}
