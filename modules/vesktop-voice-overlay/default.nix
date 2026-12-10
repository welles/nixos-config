# Vesktop Voice Overlay
#
# Shows who in the current Discord voice channel is speaking, on top of
# everything else (games included), like Discord's own in-game overlay on
# Windows. https://github.com/Roddygithub/discord-voice-overlay
#
# Two parts:
# - A Vencord plugin (VesktopVoiceOverlay) inside Vesktop reads the voice
#   state and sends it over a Unix socket in $XDG_RUNTIME_DIR.
# - A small GTK4 layer-shell app draws it as a click-through overlay.
#
# Vencord cannot load plugins at runtime, so Vesktop runs a Vencord built
# from the `vencord` flake input with the plugin compiled in, instead of the
# self-updating download (see modules/packages/vesktop.nix). Vencord updates
# therefore arrive with the flake input update.
#
# Position, monitor and display options are in Vesktop under Settings →
# Vencord → Plugins → VesktopVoiceOverlay. Exclusive fullscreen games can
# cover the overlay; borderless fullscreen works.
{
  inputs,
  pkgs,
  ...
}: let
  overlaySrc = inputs.discord-voice-overlay;

  vencord = pkgs.callPackage ./vencord.nix {
    vencordSrc = inputs.vencord;
    inherit overlaySrc;
  };

  overlay = pkgs.callPackage ./overlay.nix {src = overlaySrc;};
in {
  imports = [../packages/vesktop.nix];

  home-manager.sharedModules = [
    {
      programs.vesktop = {
        # Vesktop's own "Vencord location" setting (state.json `vencordDir`)
        # would take precedence over the packaged Vencord and keep Vesktop on
        # an old build after updates, so the packaged one always wins.
        package =
          (pkgs.vesktop.override {
            withSystemVencord = true;
            inherit vencord;
          }).overrideAttrs (old: {
            postPatch =
              (old.postPatch or "")
              + ''
                substituteInPlace src/main/vencordFilesDir.ts \
                  --replace-fail 'State.store.vencordDir || ' ""
              '';
          });
        vencord = {
          useSystem = true;
          # Merged into the writable settings file (mutableSettings), so
          # the plugin options chosen in the app are kept.
          settings.plugins.VesktopVoiceOverlay.enabled = true;
        };
      };

      # A Home Manager unit, so `nixos-rebuild switch` restarts it when the
      # overlay changes (systemd.user.startServices).
      systemd.user.services.vesktop-voice-overlay = {
        Unit = {
          Description = "Discord voice overlay for Vesktop";
          PartOf = ["graphical-session.target"];
          After = ["graphical-session.target"];
          # It needs a Wayland compositor with layer-shell; without one it
          # would only crash-loop.
          ConditionEnvironment = "WAYLAND_DISPLAY";
        };
        Service = {
          ExecStart = "${overlay}/bin/vesktop-voice-overlay";
          Restart = "always";
          RestartSec = 2;
        };
        Install.WantedBy = ["graphical-session.target"];
      };
    }
  ];
}
