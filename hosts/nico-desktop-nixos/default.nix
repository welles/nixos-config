{hostname, ...}: {
  imports = [
    # Bundles
    ../../bundles/android-dev.nix
    ../../bundles/archive-tools.nix
    ../../bundles/base.nix
    ../../bundles/containers.nix
    ../../bundles/desktop-kde.nix
    ../../bundles/dev-tools.nix
    ../../bundles/disk-tools.nix
    ../../bundles/git-gui.nix
    ../../bundles/hardware-tools.nix
    ../../bundles/image-editing.nix
    ../../bundles/impermanence-zfs.nix
    ../../bundles/java-dev.nix
    ../../bundles/music-tagging.nix
    ../../bundles/nix-dev.nix
    ../../bundles/onepassword.nix
    ../../bundles/sops-admin.nix
    ../../bundles/system-monitoring.nix
    ../../bundles/video-tools.nix
    ../../bundles/voice-chat.nix

    # Hardware & boot
    ../../modules/zfs-grub-boot.nix
    ../../modules/grub-generation-limit.nix
    ./disk-configuration.nix
    ./hardware-configuration.nix
    ../../modules/logitech-wheel.nix
    ../../modules/nvidia-base.nix
    ../../modules/nvidia-early-kms.nix
    ../../modules/nvidia-proprietary-kernel-module.nix

    # Networking
    ../../modules/minecraft-server-port.nix
    ../../modules/networkmanager.nix
    ../../modules/networkmanager-skip-wait-online.nix

    # Desktop environment
    ../../modules/plasma-no-screen-autolock.nix
    ../../modules/plasma-panel.nix
    ../../modules/plasma-power-ac.nix

    # Shell & user environment
    ../../modules/packages/yazi.nix

    # System
    ../../modules/nix-ld.nix
    ../../modules/no-hibernate.nix
    ../../modules/minecraft-modding.nix
    ../../modules/windows-gaming-vm

    # Services & hardware
    ../../modules/easyeffects-voice-mic.nix
    ../../modules/foot-pedal-push-to-talk
    ../../modules/vesktop-voice-overlay
    ../../modules/home-assistant-api
    ../../modules/removable-media.nix
    ../../modules/unifi-api
    ../../modules/user-password-plaintext.nix

    # Packages
    ../../modules/packages/antigravity.nix
    ../../modules/packages/azure-cli.nix
    ../../modules/packages/calibre.nix
    ../../modules/packages/chatgpt.nix
    ../../modules/packages/cheat-engine.nix
    ../../modules/packages/claude-code.nix
    ../../modules/packages/claude-desktop.nix
    ../../modules/claude-desktop-accounts.nix
    ../../modules/packages/codex.nix
    ../../modules/packages/fsearch.nix
    ../../modules/packages/gh.nix
    ../../modules/packages/jdk21.nix
    ../../modules/packages/libreoffice.nix
    ../../modules/packages/naps2.nix
    ../../modules/packages/obs-studio.nix
    ../../modules/packages/occt.nix
    ../../modules/packages/powershell.nix
    ../../modules/packages/prismlauncher.nix
    ../../modules/packages/red-dead-redemption-2.nix
    ../../modules/packages/remmina.nix
    ../../modules/packages/solaar.nix
    ../../modules/packages/steam.nix
    ../../modules/packages/streamcontroller.nix
    ../../modules/packages/voices-of-the-void.nix

    # Scripts
    ../../modules/scripts/search-tmdb
    ../../modules/scripts/toggle-screens
  ];

  networking.hostName = hostname;
  networking.hostId = "7e6301e4";
  sops.defaultSopsFile = ./secrets.yaml;
  system.stateVersion = "26.05";
  _module.args = {
    claudeAccounts = [
      {
        id = "privat";
        name = "Privat";
      }
      {
        id = "stamm-phoenix";
        name = "Stamm Phoenix";
      }
    ];
    user = "nico";
    persistRoot = "/persist";
    sopsAgeKeyFile = "/persist/var/lib/sops-nix/key.txt";
    pool = "main";
    userDescription = "Nico Welles";
    userEmail = "nico@welles.email";
    sshSigningKey = "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIOKIfp1vknvLG8NUOIq6BAh8rIAq96kU+bbem0HtopQL";
    onePasswordVaults = ["Persönlich" "Schokoladenelch"];
    passwordConfig = {};
    extraGroups = ["wheel"];
    homeAssistantUrl = "https://homeassistant.welles.app";
    unifiUrl = "https://unifi";
    windowsGamingVm = {
      gpuPciAddresses = ["0000:09:00.0" "0000:09:00.1"];
      memoryGiB = 32;
      diskSize = "220G";
      # One half of the 5950X (cores that share their L3 cache), both threads
      # of each core
      cpus = [0 16 1 17 2 18 3 19 4 20 5 21 6 22 7 23];
      threadsPerCore = 2;
      emulatorCpus = "8-15,24-31";
      cpuFeatures = ["topoext"];
      laptopGpu = false;
      onlyGpu = true;
      usbDevices = [
        "046d:c548" # Logitech receiver (keyboard and mouse)
        "046d:0b1c" # Logitech A50 headset
      ];
    };
  };
}
