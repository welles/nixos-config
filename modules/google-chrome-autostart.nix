# Opens Google Chrome (packages/google-chrome.nix) when the desktop session
# starts, so extensions that need a running browser (e.g. Claude in Chrome)
# are reachable without opening it by hand. On hosts used only over RDP,
# combine with xrdp-boot-session.nix, which starts the session at boot.
_: {
  imports = [./packages/google-chrome.nix];

  environment.etc."xdg/autostart/google-chrome.desktop".text = ''
    [Desktop Entry]
    Type=Application
    Name=Google Chrome
    Exec=google-chrome-stable
    StartupNotify=false
    Terminal=false
  '';
}
