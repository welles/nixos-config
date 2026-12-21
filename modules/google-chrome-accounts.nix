# One Google Chrome per Claude account in `claudeAccounts`
# (claude-desktop-accounts.nix), running side by side, so that every
# account's Claude can drive a Chrome of its own through Claude in Chrome:
# sign in to the extension in each Chrome with that account.
#
# The first account uses Chrome's default data folder
# (~/.config/google-chrome), so the existing profile stays and plain
# `google-chrome-stable` is that account's Chrome. Every further account runs
# a separate Chrome with --user-data-dir ~/.config/google-chrome-<id> (own
# profiles, extensions, sign-ins and single-instance lock) and its own X11
# window class, so its windows are not grouped with the others.
#
# Every account gets a command `google-chrome-<id>`; every further account
# also a menu entry "Google Chrome (<name>)" and a link to the default
# folder's NativeMessagingHosts, so local Claude Code and Claude Desktop
# find their Claude in Chrome host there too. Links from other apps open in
# the first account's Chrome.
{
  lib,
  pkgs,
  user,
  persistRoot,
  claudeAccounts,
  ...
}: let
  primary =
    if claudeAccounts == []
    then throw "claudeAccounts must list at least one account"
    else lib.head claudeAccounts;
  additional = lib.tail claudeAccounts;

  chrome = "${pkgs.google-chrome}/bin/google-chrome-stable";

  launcher = account:
    pkgs.writeShellScriptBin "google-chrome-${account.id}" (
      if account == primary
      then ''
        exec ${chrome} "$@"
      ''
      else ''
        exec ${chrome} --user-data-dir="$HOME/.config/google-chrome-${account.id}" --class=google-chrome-${account.id} "$@"
      ''
    );

  desktopEntry = account: {
    name = "Google Chrome (${account.name})";
    genericName = "Web Browser";
    exec = "google-chrome-${account.id} %U";
    icon = "google-chrome";
    type = "Application";
    categories = ["Network" "WebBrowser"];
    startupNotify = true;
    settings = {
      Keywords = "Chrome;Browser;${account.name};";
      StartupWMClass = "google-chrome-${account.id}";
    };
    actions.NewIncognito = {
      name = "New Incognito Window";
      exec = "google-chrome-${account.id} --incognito";
    };
  };
in {
  imports = [./packages/google-chrome.nix];

  environment.systemPackages = map launcher claudeAccounts;

  home-manager.sharedModules = [
    ({config, ...}: {
      # Chrome looks up per-user native-messaging hosts in
      # <user-data-dir>/NativeMessagingHosts; Claude Code and Claude Desktop
      # register theirs (Claude in Chrome) only in the default folder.
      home.file = lib.listToAttrs (map (account: {
          name = ".config/google-chrome-${account.id}/NativeMessagingHosts";
          value.source = config.lib.file.mkOutOfStoreSymlink "${config.home.homeDirectory}/.config/google-chrome/NativeMessagingHosts";
        })
        additional);

      xdg.desktopEntries = lib.listToAttrs (map (account: {
          name = "google-chrome-${account.id}";
          value = desktopEntry account;
        })
        additional);
    })
  ];

  environment.persistence = lib.mkIf (persistRoot != null && additional != []) {
    ${persistRoot}.users.${user}.directories = map (account: ".config/google-chrome-${account.id}") additional;
  };
}
