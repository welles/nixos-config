{hostname, ...}: {
  imports = [
    # Bundles
    ../../bundles/base.nix
    ../../bundles/containers.nix
    ../../bundles/dev-tools.nix
    ../../bundles/dotnet-dev.nix
    ../../bundles/git-gui.nix
    ../../bundles/sops-admin.nix

    # Hardware & boot
    ./hardware-configuration.nix

    # Desktop environment: Cinnamon over RDP (port 3390, see wsl.nix);
    # without xrdp-audio.nix, as WSLg brings its own PulseAudio server
    ../../modules/cinnamon-panel-windows
    ../../modules/cinnamon-screenshot-shortcut.nix
    ../../modules/cinnamon-window-positions
    ../../modules/xrdp.nix
    ../../modules/keeper-autostart.nix
    ../../modules/google-chat-unread-title
    ../../modules/chrome-pwa-autostart.nix
    ../../modules/chrome-pwa-external-links
    ../../modules/chrome-pwa-tray

    # Secrets
    ../../modules/atlassian-mcp-authorization.nix
    ../../modules/ntfy-api-token.nix
    ../../modules/primeui-license-key.nix
    ../../modules/sops-age-key.nix
    ../../modules/teamcity-token.nix
    ../../modules/youtrack-mcp-token.nix

    # Shell & user environment
    ../../modules/packages/mercurial.nix
    ./mercurial.nix
    ../../modules/packages/yazi.nix

    # System
    ../../modules/ld-library-path-libstdcxx.nix
    ../../modules/mentz-root-ca
    ../../modules/nix-ld-dev-libraries.nix

    # Services & hardware
    ../../modules/podman.nix
    ../../modules/timetracker.nix
    ../../modules/wsl.nix
    ../../modules/wsl-windows-gpu-driver.nix

    # Packages
    ../../modules/packages/awscli2.nix
    ../../modules/packages/bruno.nix
    ../../modules/packages/chatgpt.nix
    ../../modules/packages/claude-code.nix
    ../../modules/packages/codex.nix
    ../../modules/packages/headlamp.nix
    ../../modules/packages/hoppscotch.nix
    ../../modules/packages/k0sctl.nix
    ../../modules/packages/k9s.nix
    ../../modules/packages/kdePackages-konsole.nix
    ../../modules/packages/keeper.nix
    ../../modules/packages/keeper-commander
    ../../modules/packages/kind.nix
    ../../modules/packages/kubectl.nix
    ../../modules/packages/kubelogin-oidc.nix
    ../../modules/packages/kubernetes-helm.nix
    ../../modules/packages/kubeseal.nix
    ../../modules/packages/microsoft-edge.nix
    ../../modules/packages/notes.nix
    ../../modules/packages/nuke.nix
    ../../modules/packages/openssl.nix
    ../../modules/packages/perl.nix
    ../../modules/packages/podman-desktop.nix
    ../../modules/packages/python3.nix
    #../../modules/packages/solidtime-desktop.nix
    ../../modules/packages/tortoisehg.nix
  ];

  networking.hostName = hostname;
  sops.defaultSopsFile = ./secrets.yaml;
  system.stateVersion = "25.11";
  _module.args = {
    user = "nixos";
    userDescription = "Nico Welles";
    userEmail = "welles@mentz.net";
    passwordConfig = {hashedPassword = "$6$3BGVF3pHFaYKQrs1$Ac6nlm55Mi.80KdRhvlr9wk4V80X/CE2cof8YRba5Mz6Kqgzl8uzq.Bd78qKh8Tsq4FGQuRsmhedOVlH.Zuvx1";};
    extraGroups = ["wheel"];
    persistRoot = null;
    sopsAgeKeyFile = "/var/lib/sops-nix/key.txt";
    timetrackerDevRepo = "/home/nixos/timetracker";
  };
}
