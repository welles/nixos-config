# Open new windows tiled left until the user picks a position for the app.
# The extension runs in Cinnamon, including for apps launched at login.
{
  lib,
  pkgs,
  user,
  persistRoot,
  ...
}: let
  uuid = "window-positions@nixos";
  directory = "cinnamon/extensions/${uuid}";
in {
  imports = [../cinnamon.nix];

  home-manager.sharedModules = [
    {
      xdg.dataFile = {
        "${directory}/extension.js".source = ./extension.js;
        "${directory}/metadata.json".text = builtins.toJSON {
          inherit uuid;
          name = "Window positions";
          description = "Remember window placement per application and tile new apps on the left.";
          url = "https://github.com/welles/nixos-config/tree/main/modules/cinnamon-window-positions";
          cinnamon-version = [(lib.versions.majorMinor pkgs.cinnamon.version)];
        };
      };
      dconf.settings."org/cinnamon".enabled-extensions = [uuid];
    }
  ];

  environment.persistence = lib.mkIf (persistRoot != null) {
    ${persistRoot}.users.${user}.directories = [".local/state/cinnamon-window-positions"];
  };
}
