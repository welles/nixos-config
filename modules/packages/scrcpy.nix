# Mirrors and controls an Android device connected through adb.
{pkgs, ...}: {
  imports = [./android-tools.nix];

  environment.systemPackages = [pkgs.scrcpy];
}
