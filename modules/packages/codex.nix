{pkgs, ...}: {
  imports = [../codex-state.nix];

  environment.systemPackages = [pkgs.codex];
}
