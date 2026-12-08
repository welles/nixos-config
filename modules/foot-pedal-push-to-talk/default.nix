# Push-to-talk with the USB foot pedal 413d:2107 (no-name, sold as PCsensor/
# "FootSwitch"): the EasyEffects microphone source stays muted and opens only
# while the pedal is held down. A tray icon shows the state and switches
# between push-to-talk and an always-open mic, like Discord's input mode;
# `push-to-talk-toggle` (also in the app menu, for a KDE shortcut or a Stream
# Deck button) does the same.
#
# Vesktop has no global keybinds, so its own push-to-talk only works while its
# window has focus. Muting the source in PipeWire instead works in every app
# that records from it (set Vesktop's input mode to voice activity).
#
# The pedal shows up as keyboard, mouse and joystick. The service grabs all of
# its input devices exclusively, so whatever key it is programmed to send never
# reaches the focused window; any key or button press counts as "talk".
{pkgs, ...}: let
  vendorId = "413d";
  productId = "2107";
  source = "easyeffects_source";
  unit = "foot-pedal-push-to-talk.service";
  pactl = "${pkgs.pulseaudio}/bin/pactl";

  python = pkgs.python3.withPackages (ps: [ps.evdev ps.pyqt6]);
  pushToTalk = pkgs.stdenvNoCC.mkDerivation {
    pname = "foot-pedal-push-to-talk";
    version = "1";
    dontUnpack = true;
    nativeBuildInputs = [pkgs.qt6.wrapQtAppsHook];
    buildInputs = [pkgs.qt6.qtbase pkgs.qt6.qtwayland];
    installPhase = ''
      runHook preInstall
      install -Dm755 ${./push_to_talk.py} "$out/bin/foot-pedal-push-to-talk"
      substituteInPlace "$out/bin/foot-pedal-push-to-talk" \
        --replace-fail '#!/usr/bin/env python3' '#!${python}/bin/python3'
      runHook postInstall
    '';
  };

  # Switches the mode of the running tray (SIGUSR1), or starts it.
  toggle = pkgs.writeShellScriptBin "push-to-talk-toggle" ''
    systemctl=${pkgs.systemd}/bin/systemctl
    if $systemctl --user is-active --quiet ${unit}; then
      $systemctl --user kill --signal=USR1 --kill-whom=main ${unit}
    else
      $systemctl --user start ${unit}
    fi
  '';

  toggleDesktopItem = pkgs.makeDesktopItem {
    name = "push-to-talk-toggle";
    desktopName = "Push-to-talk umschalten";
    comment = "Zwischen Fußpedal-Push-to-talk und dauerhaft offenem Mikrofon wechseln";
    exec = "push-to-talk-toggle";
    icon = "audio-input-microphone";
    categories = ["AudioVideo" "Audio"];
  };
in {
  imports = [../easyeffects-voice-mic.nix];

  # Lets the logged-in user read (and grab) the pedal's input devices. uaccess
  # is applied in 73-seat-late.rules, so the rule must sort before it, which
  # `services.udev.extraRules` (99-local.rules) does not.
  services.udev.packages = [
    (pkgs.writeTextDir "lib/udev/rules.d/70-foot-pedal.rules" ''
      SUBSYSTEM=="input", ATTRS{idVendor}=="${vendorId}", ATTRS{idProduct}=="${productId}", TAG+="uaccess"
    '')
  ];

  environment.systemPackages = [toggle toggleDesktopItem];

  systemd.user.services.foot-pedal-push-to-talk = {
    description = "Push-to-talk on ${source} with the USB foot pedal";
    partOf = ["graphical-session.target"];
    wantedBy = ["graphical-session.target"];
    # The tray icon registers with the panel's StatusNotifierWatcher
    after = ["plasma-plasmashell.service" "pipewire-pulse.service"];
    serviceConfig = {
      ExecStart = "${pushToTalk}/bin/foot-pedal-push-to-talk ${vendorId} ${productId} ${source} ${pactl}";
      # Never leave the mic muted when the tray stops
      ExecStopPost = "${pactl} set-source-mute ${source} 0";
      Restart = "on-failure";
      Slice = "app.slice";
    };
  };
}
