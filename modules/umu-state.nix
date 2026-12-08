# The Steam Linux Runtime umu-run downloads on its first start. Imported by
# every module whose launcher runs a game with umu-launcher; impermanence
# rejects paths persisted twice, and the module system loads this file only
# once however often it is imported.
{
  lib,
  user,
  persistRoot,
  ...
}: {
  environment.persistence = lib.mkIf (persistRoot != null) {
    ${persistRoot}.users.${user}.directories = [".local/share/umu"];
  };
}
