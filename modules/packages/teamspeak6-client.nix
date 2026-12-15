{pkgs, ...}: let
  inherit (pkgs) teamspeak6-client;
in {
  environment.systemPackages = [
    # TeamSpeak deletes old pre-releases from its download server, so the
    # 6.0.0-beta5.2 tarball nixpkgs points at is gone (404). Until
    # NixOS/nixpkgs#601375 lands, fetch beta5.3 from the Internet Archive.
    # The override only applies while nixpkgs is still on the broken version;
    # drop it once nixpkgs has moved on.
    (
      if teamspeak6-client.version == "6.0.0-beta5.2"
      then
        teamspeak6-client.overrideAttrs {
          version = "6.0.0-beta5.3";
          src = pkgs.fetchurl {
            url = "https://web.archive.org/web/20261212135413/https://files.teamspeak-services.com/pre_releases/client/6.0.0-beta5.3/teamspeak-client.tar.xz";
            hash = "sha256-huSjPe8suSKbhvvaNLsRKYVfu76YcM6oIUGZFL83jTU=";
          };
        }
      else teamspeak6-client
    )
  ];
}
