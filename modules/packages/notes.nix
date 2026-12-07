# Notes desktop apps (github:welles/notes-app): Stickies (`notes`) and
# Aufgaben (`notes-tasks`), built from source by the notes flake. Each app
# connects to the server on its own (Einstellungen → Verbindung). Stickies
# starts in the background with the session so desktop stickies show up.
{inputs, ...}: let
  notes = inputs.notes.packages.x86_64-linux;
in {
  environment.systemPackages = [notes.notes-desktop notes.tasks-desktop];

  environment.etc."xdg/autostart/notes.desktop".text = ''
    [Desktop Entry]
    Type=Application
    Name=Stickies
    Exec=notes --background
    StartupNotify=false
    Terminal=false
  '';
}
