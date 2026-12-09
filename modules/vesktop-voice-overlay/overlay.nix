# The overlay window: a GTK4 layer-shell surface that shows who in the
# current voice channel is speaking. It receives the voice state from the
# Vencord plugin over a Unix socket in $XDG_RUNTIME_DIR.
{
  lib,
  rustPlatform,
  pkg-config,
  wrapGAppsHook4,
  gtk4,
  gtk4-layer-shell,
  src,
}:
rustPlatform.buildRustPackage {
  pname = "vesktop-voice-overlay";
  inherit ((lib.importTOML "${src}/overlay/Cargo.toml").package) version;

  inherit src;
  sourceRoot = "source/overlay";
  cargoLock.lockFile = "${src}/overlay/Cargo.lock";

  nativeBuildInputs = [pkg-config wrapGAppsHook4];
  buildInputs = [gtk4 gtk4-layer-shell];

  meta = {
    description = "Wayland voice activity overlay for Vesktop";
    homepage = "https://github.com/Roddygithub/discord-voice-overlay";
    license = lib.licenses.gpl3Only;
    mainProgram = "vesktop-voice-overlay";
  };
}
