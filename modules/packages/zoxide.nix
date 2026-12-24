# `z <part of a path>` jumps to frequently used directories, `zi` picks one
# with fzf. The database of visited directories is persisted.
{
  lib,
  user,
  persistRoot,
  ...
}: {
  environment.persistence = lib.mkIf (persistRoot != null) {
    ${persistRoot}.users.${user}.directories = [".local/share/zoxide"];
  };

  home-manager.sharedModules = [
    {
      programs.zoxide = {
        enable = true;
        enableZshIntegration = true;
      };
    }
  ];
}
