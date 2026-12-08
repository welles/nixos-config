# Push-to-talk with the USB foot pedal 413d:2107 (no-name, sold as PCsensor/
# "FootSwitch"): the microphone (the default source) stays muted and opens
# only while the pedal is held down. A tray icon shows the state and switches
# between push-to-talk and an always-open mic, like Discord's input mode;
# `push-to-talk-toggle` (also in the app menu, for a KDE shortcut or a Stream
# Deck button) does the same.
#
# Vesktop has no global keybinds, so its own push-to-talk only works while its
# window has focus. Muting the mic in PipeWire instead works in every app,
# also behind EasyEffects (set Vesktop's input mode to voice activity). The
# real mic is muted, not EasyEffects' virtual source: PipeWire passes a
# virtual source's signal straight through and ignores its mute.
#
# The pedal shows up as keyboard, mouse and joystick. The service grabs all of
# its input devices exclusively, so whatever key it is programmed to send never
# reaches the focused window; any key or button press counts as "talk".
{
  lib,
  pkgs,
  user,
  persistRoot,
  ...
}: let
  stateDir = "foot-pedal-push-to-talk";
  vendorId = "413d";
  productId = "2107";
  # Followed by the tray when it changes
  source = "@DEFAULT_SOURCE@";
  unit = "foot-pedal-push-to-talk.service";
  pactl = "${pkgs.pulseaudio}/bin/pactl";

  python = pkgs.python3.withPackages (ps: [ps.evdev ps.pyqt6]);
  pushToTalk = pkgs.stdenvNoCC.mkDerivation {
    pname = "foot-pedal-push-to-talk";
    version = "1";
    dontUnpack = true;
    nativeBuildInputs = [pkgs.qt6.wrapQtAppsHook];
    buildInputs = [pkgs.qt6.qtbase];
    # The hook only wraps ELF binaries on its own, so the script is wrapped
    # explicitly. The KDE platform theme (icons, colors) still comes from the
    # session's QT_PLUGIN_PATH, which Plasma imports into the systemd user
    # manager.
    dontWrapQtApps = true;
    installPhase = ''
      runHook preInstall
      install -Dm755 ${./push_to_talk.py} "$out/bin/foot-pedal-push-to-talk"
      substituteInPlace "$out/bin/foot-pedal-push-to-talk" \
        --replace-fail '#!/usr/bin/env python3' '#!${python}/bin/python3'
      runHook postInstall
    '';
    postFixup = ''
      wrapQtApp "$out/bin/foot-pedal-push-to-talk"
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

  # Lifts the mutes the tray left (recorded in its state directory), also
  # after a crash; a mute set by the user is kept. Sources that cannot be
  # unmuted now (e.g. PipeWire already gone at logout) stay recorded and are
  # unmuted by the tray at its next start.
  unmuteOnStop = pkgs.writeShellScript "foot-pedal-push-to-talk-unmute" ''
    state="$STATE_DIRECTORY/muted"
    [ -s "$state" ] || exit 0
    left=""
    lifted=""
    while IFS= read -r name; do
      [ -n "$name" ] || continue
      if ${pactl} set-source-mute "$name" 0; then
        lifted=1
      else
        left="$left$name
    "
      fi
    done < "$state"
    # WirePlumber saves a mute change only after 1 s and drops a pending
    # save when it exits (reboot, logout). The unit is ordered after
    # wireplumber.service, so WirePlumber keeps running until this has
    # finished; wait for the save before the record is cleared, otherwise
    # the mute could come back at the next boot with nothing to lift it.
    [ -z "$lifted" ] || sleep 1.5
    printf '%s' "$left" > "$state.new" && mv "$state.new" "$state"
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
  # pactl and pipewire-pulse.service
  imports = [../pipewire.nix];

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
    description = "Push-to-talk on the microphone with the USB foot pedal";
    partOf = ["graphical-session.target"];
    wantedBy = ["graphical-session.target"];
    # The tray icon registers with the panel's StatusNotifierWatcher. Being
    # ordered after the audio services also makes them stop only after
    # this unit's ExecStopPost has unmuted (and WirePlumber saved that).
    after = [
      "plasma-plasmashell.service"
      "pipewire-pulse.service"
      "wireplumber.service"
    ];
    serviceConfig = {
      # Ready once the SIGUSR1 handler is installed, so push-to-talk-toggle
      # (is-active) never signals it too early
      Type = "notify";
      ExecStart = "${pushToTalk}/bin/foot-pedal-push-to-talk ${vendorId} ${productId} ${source} ${pactl}";
      # The mode; kept across crash restarts, reset at logout
      RuntimeDirectory = stateDir;
      RuntimeDirectoryPreserve = "restart";
      # The sources the tray muted (~/.local/state/…). WirePlumber keeps a
      # mute across reboots, so this record has to survive them as well.
      StateDirectory = stateDir;
      # Never leave the mic muted when the tray stops
      # "-": PipeWire may already be gone at logout
      ExecStopPost = "-${unmuteOnStop}";
      Restart = "on-failure";
      # Slow enough that a fast-failing start stays below the start limit
      # (5 in 10 s); the mic is unmuted meanwhile
      RestartSec = 5;
      Slice = "app.slice";
    };
  };

  environment.persistence = lib.mkIf (persistRoot != null) {
    ${persistRoot}.users.${user}.directories = [".local/state/${stateDir}"];
  };
}
