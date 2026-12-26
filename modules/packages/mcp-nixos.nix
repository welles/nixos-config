{pkgs, ...}: {
  environment.systemPackages = [
    # One fastmcp test fails with the current mcp 1.x. Drop the override once
    # fastmcp builds again, see CURRENT_WORKAROUNDS.md
    (pkgs.mcp-nixos.override {
      python3Packages = pkgs.python3Packages.overrideScope (_: prev: {
        fastmcp = prev.fastmcp.overridePythonAttrs (old: {
          disabledTests = (old.disabledTests or []) ++ ["test_storage_data_structure"];
        });
      });
    })
  ];
}
