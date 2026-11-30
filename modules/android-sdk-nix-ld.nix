# Native tools from the Android SDK that Android Studio downloads into
# ~/Android/Sdk run outside its FHS wrapper when started from a shell or by
# Gradle/agents: the emulator (`emulator -avd …`) and the Android Auto Desktop
# Head Unit (`extras/google/auto/desktop-head-unit`). Provide the libraries
# they expect at FHS paths via nix-ld (the build tools such as aapt2 already
# run with the base set). The emulator's Qt TIFF plugin wants libtiff.so.5,
# which nixpkgs no longer has; it is not needed. ANDROID_HOME points Gradle
# and the SDK command-line tools at the SDK.
{pkgs, ...}: {
  imports = [./nix-ld.nix];

  programs.nix-ld.libraries = with pkgs; [
    # emulator
    libbsd
    libpng
    libpulseaudio
    libice
    libsm
    # desktop-head-unit
    libcxx
  ];

  home-manager.sharedModules = [
    ({config, ...}: {
      home.sessionVariables.ANDROID_HOME = "${config.home.homeDirectory}/Android/Sdk";
    })
  ];
}
