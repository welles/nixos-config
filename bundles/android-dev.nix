# Android development: Android Studio (with its own SDK), adb, scrcpy and
# JDK 21 for projects whose Gradle toolchain still asks for it.
{
  imports = [
    ../modules/packages/android-studio.nix
    ../modules/packages/android-tools.nix
    ../modules/packages/jdk21.nix
    ../modules/packages/scrcpy.nix
  ];
}
