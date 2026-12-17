# Claude Remote Manager's Desktop page and Claude in Chrome
#
# The app shows the primary user's xrdp desktop session in its own web UI
# (VNC over a WebSocket of the app, behind its Cloudflare Access; x11vnc on a
# Unix socket, started while someone looks, no TCP port), with a window list.
# Every Claude Code session runs with Claude in Chrome (`--chrome`): it acts
# in the user's own Chrome on that desktop, with the user's sign-ins and
# extensions; the app starts Chrome there when it does not run.
#
# The desktop is the xrdp session sesman starts first, display :10
# (X11DisplayOffset; the module's default), which the boot session starts
# without an RDP login (xrdp-boot-session.nix; it also unlocks the keyring
# Chrome keeps its logins in).
#
# Chrome is the user's own package (packages/google-chrome.nix), so the app
# never opens the profile with another version. The extension "Claude in
# Chrome" and its native host must be set up in the profile, as for
# `claude --chrome` in a terminal.
{pkgs, ...}: {
  imports = [
    ./claude-remote-manager.nix
    ./xrdp-boot-session.nix
    ./packages/google-chrome.nix
  ];

  services.claude-remote-manager.desktop = {
    enable = true;
    display = ":10";
    chrome.package = pkgs.google-chrome;
  };
}
