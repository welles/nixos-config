# Android Studio. It manages the SDK itself in ~/Android/Sdk (SDK Manager),
# so platforms, build tools and emulator images are mutable state. The
# emulator needs /dev/kvm; on a VM guest that requires nested virtualization
# and, with virgl or no GPU, the AVD's graphics set to "Software".
{
  lib,
  pkgs,
  user,
  persistRoot,
  ...
}: {
  imports = [
    ../android-sdk-nix-ld.nix
    ../android-state.nix
    ../gradle-state.nix
    ../jetbrains-state.nix
  ];

  environment.systemPackages = [pkgs.android-studio];

  users.users.${user}.extraGroups = ["kvm"];

  environment.persistence = lib.mkIf (persistRoot != null) {
    ${persistRoot}.users.${user}.directories = [
      "Android"
      ".config/Google"
      ".local/share/Google"
      ".cache/Google"
    ];
  };
}
