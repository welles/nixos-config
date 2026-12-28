{hostname, ...}: {
  imports = [
    # Bundles
    ../../bundles/archive-tools.nix
    ../../bundles/base.nix
    ../../bundles/containers.nix
    ../../bundles/desktop-kde.nix
    ../../bundles/dev-tools.nix
    ../../bundles/disk-tools.nix
    ../../bundles/dotnet-dev.nix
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
    ./disk-configuration.nix
    ./hardware-configuration.nix
    ../../modules/nvidia-dynamic-boost.nix
    ../../modules/nvidia-power-brake-clock-cap.nix
    ../../modules/nvidia-prime-offload.nix
    ../../modules/zfs-grub-boot.nix

    # Networking
    ../../modules/avahi.nix
    ../../modules/networkmanager.nix
    ../../modules/networkmanager-skip-wait-online.nix
    ../../modules/wireguard-home.nix

    # Desktop environment
    ../../modules/flatpak.nix
    ../../modules/plasma-hot-corners.nix
    ../../modules/plasma-lid-ignore-on-ac.nix
    ../../modules/plasma-night-color.nix
    ../../modules/plasma-no-logout-confirmation.nix
    ../../modules/plasma-no-screen-autolock.nix
    ../../modules/plasma-panel.nix
    ../../modules/plasma-power-ac.nix
    ../../modules/plasma-power-battery.nix
    ../../modules/plasma-touchpad-no-disable-while-typing.nix
    ../../modules/printer-brother-mfc-j5345dw
    ../../modules/printing.nix
    ../../modules/removable-media.nix

    # Shell & user environment
    ../../modules/packages/yazi.nix

    # System
    ../../modules/nix-ld.nix
    ../../modules/no-hibernate.nix
    ../../modules/windows-gaming-vm

    # Services & hardware
    ../../modules/fprintd.nix
    ../../modules/home-assistant-api
    ../../modules/kwallet-sops-unlock.nix
    ../../modules/rclone
    ../../modules/user-password-plaintext.nix

    # Packages
    ../../modules/packages/antigravity.nix
    ../../modules/packages/azure-cli.nix
    ../../modules/packages/calibre.nix
    ../../modules/packages/chatgpt.nix
    ../../modules/packages/claude-code.nix
    ../../modules/packages/claude-desktop.nix
    ../../modules/claude-desktop-accounts.nix
    ../../modules/packages/codex.nix
    ../../modules/packages/easyeffects.nix
    ../../modules/packages/fsearch.nix
    ../../modules/packages/gh.nix
    ../../modules/packages/libinput.nix
    ../../modules/packages/libreoffice.nix
    ../../modules/packages/naps2.nix
    ../../modules/packages/obs-studio.nix
    ../../modules/packages/powershell.nix
    ../../modules/packages/remmina.nix
    ../../modules/packages/solaar.nix
    ../../modules/steam-nvidia-offload.nix
  ];

  networking.hostName = hostname;
  networking.hostId = "54af8977";
  hardware.nvidia.prime = {
    intelBusId = "PCI:0:2:0";
    nvidiaBusId = "PCI:1:0:0";
  };
  sops.defaultSopsFile = ./secrets.yaml;
  system.stateVersion = "26.11";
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
    nextcloudUrl = "https://nextcloud.welles.app";
    homeWireguardAddress = {
      ipv4 = "10.0.6.2";
      ipv6 = "fdcc:e6dd:c616:f6a8::2";
    };
    touchpads = [
      {
        name = "SYNA2BA6:00 06CB:CF00 Touchpad";
        vendorId = "06cb";
        productId = "cf00";
      }
    ];
    windowsGamingVm = {
      gpuPciAddresses = ["0000:01:00.0" "0000:01:00.1"];
      memoryGiB = 16;
      diskSize = "300G";
      # The performance cores; the efficiency cores stay with Linux
      cpus = [0 1 2 3 4 5 6 7];
      threadsPerCore = 1;
      emulatorCpus = "8-19";
      cpuFeatures = [];
      laptopGpu = true;
      onlyGpu = false;
      usbDevices = [];
    };
  };
}
