{
  lib,
  pkgs,
  user,
  persistRoot,
  ...
}: let
  # Drop only the version override once nixpkgs ships 2026.25 or newer (NixOS/nixpkgs#574243).
  sourcegit =
    if lib.versionOlder pkgs.sourcegit.version "2026.25"
    then
      pkgs.sourcegit.overrideAttrs (final: old: {
        version = "2026.25";
        versionForDotnet = "${final.version}.0.0";
        src = old.src.override {
          hash = "sha256-KJw4YA9yTi9+tuVj6rnS7PaFGZobY32Tf+THHLS7fCw=";
        };
        buildInputs =
          map (dep:
            if (dep.pname or null) == "StbImageSharp"
            then
              dep.override {
                version = "2.30.16";
                hash = "sha256-e8acj+iix2TQfeMgqiAJuxVgOSiuAEzeRWhsAQbKhJs=";
              }
            else dep)
          old.buildInputs;
      })
    else pkgs.sourcegit;
in {
  environment.systemPackages = [
    # Drop when SourceGit refreshes after a successful pull even without watcher events.
    (sourcegit.overrideAttrs (old: {
      patches = old.patches ++ [./sourcegit-refresh-after-pull.patch];
    }))
  ];

  environment.persistence = lib.mkIf (persistRoot != null) {
    ${persistRoot}.users.${user}.directories = [".sourcegit"];
  };
}
