# Gradle's caches and wrapper distributions, shared by every module that
# builds with Gradle (Android, Minecraft modding). Impermanence rejects paths
# persisted twice, and the module system loads this file only once however
# often it is imported.
{
  lib,
  user,
  persistRoot,
  ...
}: {
  environment.persistence = lib.mkIf (persistRoot != null) {
    ${persistRoot}.users.${user}.directories = [".gradle"];
  };
}
