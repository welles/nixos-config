# Opens the Chrome of every account in `claudeAccounts`
# (google-chrome-accounts.nix) when the desktop session starts, so each
# account's Claude in Chrome is reachable without opening Chrome by hand.
# The multi-account counterpart of google-chrome-autostart.nix; import only
# one of the two. On hosts used only over RDP, combine with
# xrdp-boot-session.nix, which starts the session at boot.
{
  lib,
  claudeAccounts,
  ...
}: {
  imports = [./google-chrome-accounts.nix];

  environment.etc = lib.listToAttrs (map (account: {
      name = "xdg/autostart/google-chrome-${account.id}.desktop";
      value.text = ''
        [Desktop Entry]
        Type=Application
        Name=Google Chrome (${account.name})
        Exec=google-chrome-${account.id}
        StartupNotify=false
        Terminal=false
      '';
    })
    claudeAccounts);
}
