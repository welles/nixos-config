# The `nixos-diff` command (nixos-diff.sh) for a flake reference. Not a
# module: call it with `import ./nixos-diff.nix {inherit pkgs; flake = "...#host";}`.
# modules/nixos-control has its own diff (nixos-deploy.py) for the control
# center, with the same recommendation rules.
{
  pkgs,
  flake,
}:
pkgs.writeShellApplication {
  name = "nixos-diff";
  runtimeInputs = [pkgs.nh pkgs.nix-output-monitor pkgs.jq pkgs.diffutils];
  runtimeEnv.DEFAULT_FLAKE = flake;
  text = builtins.readFile ./nixos-diff.sh;
}
