# Claude Remote Manager
#
# The self-hosted web GUI for Claude Code and Codex sessions
# (github:welles/claude-remote-manager, flake input `claude-remote-manager`),
# run by the app's own NixOS module as the login user `user`, signed in
# through Cloudflare Access. Nothing is restricted: sessions are Claude Code
# (or Codex) of `user` like in a terminal, with the user's ~/.claude, the
# whole file system, Docker, sudo, SSH keys and the user's `gh` login, which
# the app also uses for GitHub (pull requests, polling; no GitHub App).
# Listens on loopback, for the Cloudflare Tunnel of the same host
# (cloudflared.nix, cloudflare/apps.tf).
#
# `claudeRemoteManager` holds the host's values: `hostName` (the app's public
# host name), the Cloudflare Access `accessTeamDomain` and `accessAudience`,
# `ntfyTopic` on the ntfy server `ntfyUrl`, the optional `githubTrustedBots`
# (reviewer bots whose reviews start autofix runs) and `instructions`
# (Markdown appended to the sessions' instructions: what the machine and its
# network are).
#
# Secret (root-only; the service gets it as a systemd credential), in the
# host's sops file: claude-remote-manager/ntfy-token (an ntfy token allowed
# to publish to the topic).
#
# Once after the first switch, as `user`: `gh auth login --insecure-storage`
# (the app reads the token with `gh auth token`; a token in the desktop
# keyring is out of reach of a system service) and
# `gh auth refresh -s workflow` (pushes that change workflows).
#
# Git in the session clones (under the data directory): GitHub's HTTPS URLs
# with the `gh` login as credential helper (the 1Password SSH agent nobody
# unlocks while a session pushes is not used), and unsigned commits (the
# signing key lives in 1Password). Commits carry the user's name and email.
#
# State: the data directory /var/lib/claude-remote-manager (database,
# mirrors and session clones) as one persisted directory, so clones keep
# hardlinking the mirrors' objects.
{
  config,
  lib,
  pkgs,
  inputs,
  user,
  userDescription,
  userEmail,
  persistRoot,
  ntfyUrl,
  claudeRemoteManager,
  ...
}: let
  cfg = claudeRemoteManager;
  dataDir = "/var/lib/claude-remote-manager";
  gh = lib.getExe pkgs.gh;
in {
  imports = [inputs.claude-remote-manager.nixosModules.default];

  services.claude-remote-manager = {
    enable = true;
    inherit dataDir user;
    listenAddress = "127.0.0.1";
    port = 8080;

    auth = {
      mode = "cloudflare-access";
      teamDomain = cfg.accessTeamDomain;
      audiences = [cfg.accessAudience];
    };
    allowedHosts = [cfg.hostName];
    publicUrl = "https://${cfg.hostName}";

    gitAuthor = {
      name = userDescription;
      email = userEmail;
    };
    github.trustedBots = cfg.githubTrustedBots or [];
    ntfy = {
      url = ntfyUrl;
      topic = cfg.ntfyTopic;
      tokenFile = config.sops.secrets."claude-remote-manager/ntfy-token".path;
    };

    extraInstructions = cfg.instructions;
  };

  # The session clones' git (see above).
  home-manager.users.${user}.programs.git.includes = [
    {
      condition = "gitdir:${dataDir}/workspace/";
      contents = {
        credential."https://github.com".helper = "!${gh} auth git-credential";
        credential."https://gist.github.com".helper = "!${gh} auth git-credential";
        commit.gpgSign = false;
        tag.gpgSign = false;
      };
    }
  ];

  sops.secrets."claude-remote-manager/ntfy-token".restartUnits = ["claude-remote-manager.service"];

  environment.persistence = lib.mkIf (persistRoot != null) {
    ${persistRoot}.directories = [dataDir];
  };
}
