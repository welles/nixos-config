# adb and fastboot. On a VM without USB passthrough, connect phones over
# Wireless debugging (`adb pair <ip>:<port>`, then `adb connect`).
{pkgs, ...}: {
  imports = [../android-state.nix];

  environment.systemPackages = [pkgs.android-tools];
}
