# Vencord from the `vencord` flake input, with the overlay's plugin compiled
# in. Vencord cannot load plugins at runtime, so third-party ("user") plugins
# only work in a build that includes them.
#
# The nixpkgs derivation does the build (with its pnpm version and fetcher);
# only the source, the dependency hash and the plugin differ.
{
  lib,
  path,
  vencord,
  vencordSrc,
  overlaySrc,
}:
vencord.overrideAttrs (finalAttrs: prev: {
  version = "${(lib.importJSON "${vencordSrc}/package.json").version}-unstable-${vencordSrc.shortRev}";
  src = vencordSrc;

  # Changes whenever Vencord's pnpm-lock.yaml does. The "Update Flake Inputs"
  # workflow refreshes it together with the input
  # (.github/scripts/update-vencord-pnpm-hash.sh). The fetcher already reads
  # the new src through finalAttrs.
  pnpmDeps = prev.pnpmDeps.overrideAttrs (deps: {
    # The dependencies' store path only depends on their name and hash. With
    # the lockfile, pnpm and nixpkgs' fetcher in the name, a change to any of
    # them gets a new path that is fetched for real and fails on a stale
    # hash, instead of being substituted from the old one.
    name = let
      inputs = [
        (builtins.hashFile "sha256" "${vencordSrc}/pnpm-lock.yaml")
        (toString deps.fetcherVersion)
        deps.pnpm.version
        # nixpkgs' fetcher itself, e.g. how it dumps the pnpm store
        (builtins.hashFile "sha256" (path + "/pkgs/build-support/node/fetch-pnpm-deps/default.nix"))
      ];
    in "${finalAttrs.pname}-pnpm-deps-${builtins.substring 0 12 (builtins.hashString "sha256" (lib.concatStringsSep ":" inputs))}";
    outputHash = "sha256-/cnY+wj2/oHohUwf7zUHsE4aWI8YdhBNO8jSVuvQH+M=";
  });

  # The plugin's own source files, without its tests (as the project's
  # installer copies them).
  postPatch = ''
    plugin=src/userplugins/vesktopVoiceOverlay
    mkdir -p "$plugin"
    for file in index.ts native.ts protocol.ts resendCache.ts voiceState.ts; do
      cp ${overlaySrc}/plugin/src/$file "$plugin/$file"
    done
  '';

  # Shown in Vencord's settings ("Vencord <hash> (Vendicated/Vencord)").
  env = {
    VENCORD_REMOTE = "Vendicated/Vencord";
    VENCORD_HASH = vencordSrc.shortRev;
  };

  # Fail the build instead of starting a Vesktop that silently lacks the
  # plugin, e.g. after Vencord moved the userplugins directory.
  postInstall = ''
    grep -q VesktopVoiceOverlay $out/vencordDesktopMain.js
    grep -q VesktopVoiceOverlay $out/vencordDesktopRenderer.js
  '';
})
