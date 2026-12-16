# Settings modules/stacks needs but does not declare itself yet. They move
# into the module when it is reworked.
_: {
  sops.secrets = {
    # Token of the Cloudflare DDNS updates for the stacks' domains
    "cloudflare-ddns-token".mode = "0444";
  };

  # The stack red_dead_server pulls a private image (modules/ghcr-login.nix)
  systemd.services."docker-compose-red_dead_server" = {
    wants = ["docker-login-ghcr.service"];
    after = ["docker-login-ghcr.service"];
  };

  networking.firewall = {
    allowedTCPPorts = [
      50051 # Windows RDP (Docker, stack "windows")
      50270 # RedM (Docker, stack "red_dead_server")
    ];
    allowedUDPPorts = [
      50051
      50270
    ];
  };
}
