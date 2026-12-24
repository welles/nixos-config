# nix-index with a prebuilt, weekly updated database, and comma: an unknown
# command names the packages that provide it, `, <command>` runs it without
# installing it. The database is updated with the flake input. Comma's
# remembered package choices are persisted.
{
  inputs,
  lib,
  user,
  persistRoot,
  ...
}: {
  imports = [inputs.nix-index-database.nixosModules.nix-index];

  programs.nix-index-database.comma.enable = true;

  environment.persistence = lib.mkIf (persistRoot != null) {
    ${persistRoot}.users.${user}.directories = [".local/state/comma"];
  };
}
