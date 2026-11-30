# ~/.android: the adb key (devices only trust a known key, so it must survive
# reboots), emulator AVDs and Android Studio's SDK-tool settings. Shared by
# android-tools and Android Studio; see gradle-state.nix for why it is a
# module of its own.
{
  lib,
  user,
  persistRoot,
  ...
}: {
  environment.persistence = lib.mkIf (persistRoot != null) {
    ${persistRoot}.users.${user}.directories = [".android"];
  };
}
