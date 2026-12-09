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
    ({
      config,
      lib,
      ...
    }: {
      # A Vencord location chosen in Vesktop's settings (state.json
      # `vencordDir`) takes precedence over the packaged one, and would keep
      # Vesktop on an old build after updates.
      home.activation.vesktopUseSystemVencord = lib.hm.dag.entryAfter ["writeBoundary"] ''
        state=${lib.escapeShellArg "${config.xdg.configHome}/vesktop/state.json"}
        if [[ -f $state ]] && ${pkgs.jq}/bin/jq -e 'has("vencordDir")' "$state" >/dev/null; then
          tmp=$(mktemp "$state.XXXXXX")
          ${pkgs.jq}/bin/jq 'del(.vencordDir)' "$state" >"$tmp"
          run mv "$tmp" "$state"
        fi
      '';

      programs.vesktop = {
        package = pkgs.vesktop.override {inherit vencord;};
        vencord = {
          useSystem = true;
          # Merged into the writable settings file (mutableSettings), so
          # the plugin options chosen in the app are kept.
          settings.plugins.VesktopVoiceOverlay.enabled = true;
        };
      };
    })
  ];

  systemd.user.services.vesktop-voice-overlay = {
    description = "Discord voice overlay for Vesktop";
    partOf = ["graphical-session.target"];
    wantedBy = ["graphical-session.target"];
    after = ["graphical-session.target"];
    serviceConfig = {
      ExecStart = "${overlay}/bin/vesktop-voice-overlay";
      Restart = "always";
      RestartSec = 2;
    };
  };
}
