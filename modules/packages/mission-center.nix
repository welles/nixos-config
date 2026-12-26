{pkgs, ...}: {
  environment.systemPackages = [
    # Cargo 1.100 moved the build directory the bundled nvtop has to be in.
    # Drop the override once NixOS/nixpkgs#607267 is in nixpkgs, see
    # CURRENT_WORKAROUNDS.md
    (pkgs.mission-center.overrideAttrs (old: {
      postPatch =
        builtins.replaceStrings
        ["/debug/build/native/nvtop-src"]
        ["/debug/build/magpie-platform-linux/native/nvtop-src"]
        old.postPatch;
    }))
  ];
}
