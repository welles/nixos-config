# Notes desktop apps (github:welles/notes-app): Stickies (`notes`) and
# Aufgaben (`notes-tasks`), built from source by the notes flake. Each app
# connects to the server on its own (Einstellungen → Verbindung). Both start
# in the background with the session (tray icon, desktop stickies); Super+N
# puts a new sticky onto the desktop (Cinnamon).
{inputs, ...}: let
  notes = inputs.notes.packages.x86_64-linux;
  autostart = name: exec: {
    text = ''
      [Desktop Entry]
      Type=Application
      Name=${name}
      Exec=${exec}
      StartupNotify=false
      Terminal=false
    '';
  };
in {
  environment = {
    systemPackages = [notes.notes-desktop notes.tasks-desktop];
    etc = {
      "xdg/autostart/notes.desktop" = autostart "Stickies" "notes --background";
      "xdg/autostart/notes-tasks.desktop" = autostart "Aufgaben" "notes-tasks --background";
    };
  };

  home-manager.sharedModules = [
    {
      dconf.settings = {
        "org/cinnamon/desktop/keybindings".custom-list = ["custom0"];
        "org/cinnamon/desktop/keybindings/custom-keybindings/custom0" = {
          name = "Neues Sticky";
          command = "notes --new-desktop-sticky";
          binding = ["<Super>n"];
        };
      };
    }
  ];
}
