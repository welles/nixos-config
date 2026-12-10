{pkgs, ...}: {
  imports = [../jetbrains-state.nix];

  environment.systemPackages = [pkgs.intellij-idea];
}
