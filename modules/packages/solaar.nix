{pkgs, ...}: {
  environment.systemPackages = [
    # hid-parser doesn't build with flit-core 4. Drop the override once
    # NixOS/nixpkgs#607160 is in nixpkgs, see CURRENT_WORKAROUNDS.md
    (pkgs.solaar.override {
      python3Packages = pkgs.python3Packages.overrideScope (final: prev: {
        hid-parser = prev.hid-parser.override {flit-core = final.flit-core_3;};
      });
    })
  ];
}
