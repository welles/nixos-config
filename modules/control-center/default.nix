# Control center
#
# A web page to keep this server and its libvirt VMs (`libvirtVms`) up to
# date and to restart them: status (NixOS generation and commit, pending
# reboot, failed units, ZFS, UPS, Docker stacks with their CPU and memory),
# diff, switch and boot (modules/nixos-control's nixos-deploy) shown as they
# run: phases, build and download progress, package and unit changes and the
# recommendation, with the raw log below; live logs of the Docker
# containers; reboot and power off of the
# server, start, resume, shut down, reboot and force off of the VMs.
#
#   - control-center.service (server.py, web/): unprivileged web server
#     on 127.0.0.1:${port}, published by the Cloudflare Tunnel behind
#     Cloudflare Access (cloudflare/apps.tf). It checks Access's JWT itself
#     against `controlCenterAccess` (teamDomain; audience: the application's
#     AUD tag, `./tofu.sh output access_audiences`). While the audience is
#     null, the web server refuses every request. Only the web app manifest
#     and the icons are public, so phones can install the page as an app.
#   - control-center-helper.service (helper.py): runs as root behind the
#     socket /run/control-center-helper.sock, which only the web server may
#     use, and accepts only the fixed commands above: `nixos-control`
#     (modules/nixos-control) on the server directly, in the VMs through the
#     QEMU guest agent, and virsh for the VMs themselves. A VM therefore
#     needs modules/nixos-control and the guest agent (services.qemuGuest).
#   - Jellyfin (`controlCenterJellyfin`, or null): before a reboot or power
#     off the page shows who plays something on Jellyfin (`url`, with the API
#     key in the sops secret `apiKeySecret`, made in Jellyfin's dashboard
#     under API keys). A reboot while someone watches waits a minute and
#     tells their devices; if Jellyfin can't be asked, the page asks first.
{
  config,
  lib,
  pkgs,
  libvirtVms,
  controlCenterAccess,
  controlCenterJellyfin,
  ...
}: let
  port = 50250;
  socket = "/run/control-center-helper.sock";
  vms = builtins.toJSON (lib.attrNames libvirtVms);

  helper = pkgs.writers.writePython3Bin "control-center-helper" {
    flakeIgnore = ["E501"];
  } (builtins.readFile ./helper.py);

  # The page, its web app manifest and the icons (PNGs rendered from the SVGs)
  site =
    pkgs.runCommand "control-center-site" {
      nativeBuildInputs = [pkgs.resvg];
    } ''
      mkdir $out
      cp ${./web}/* $out/
      resvg -w 192 -h 192 ${./web/icon-rounded.svg} $out/icon-192.png
      resvg -w 512 -h 512 ${./web/icon-rounded.svg} $out/icon-512.png
      resvg -w 512 -h 512 ${./web/icon.svg} $out/icon-maskable-512.png
      resvg -w 180 -h 180 ${./web/icon.svg} $out/apple-touch-icon.png
    '';

  jellyfin = controlCenterJellyfin;

  server = pkgs.writers.writePython3Bin "control-center" {
    libraries = [pkgs.python3Packages.pyjwt pkgs.python3Packages.cryptography];
    flakeIgnore = ["E501"];
  } (builtins.readFile ./server.py);
in {
  imports = [
    # The server's own diff, switch and boot units
    ../nixos-control
  ];

  sops.secrets = lib.mkIf (jellyfin != null) {
    # LoadCredential copies the key at the start: a new key needs a restart
    ${jellyfin.apiKeySecret}.restartUnits = ["control-center.service"];
  };

  users = {
    users.control-center = {
      isSystemUser = true;
      group = "control-center";
    };
    groups.control-center = {};
  };

  systemd.sockets.control-center-helper = {
    description = "Socket of the control center's privileged helper";
    wantedBy = ["sockets.target"];
    listenStreams = [socket];
    socketConfig = {
      SocketUser = "root";
      SocketGroup = "control-center";
      SocketMode = "0660";
    };
  };

  systemd.services = {
    control-center-helper = {
      description = "Privileged helper of the control center";
      requires = ["control-center-helper.socket"];
      after = ["control-center-helper.socket" "libvirtd.service"];
      path = [config.virtualisation.libvirtd.package pkgs.systemd];
      environment.CONTROL_CENTER_VMS = vms;
      serviceConfig = {
        ExecStart = lib.getExe helper;
        Restart = "on-failure";
      };
    };

    control-center = {
      description = "Control center web server";
      wantedBy = ["multi-user.target"];
      wants = ["network-online.target"] ++ lib.optional (jellyfin != null) "sops-install-secrets.service";
      after = ["network-online.target" "control-center-helper.socket"] ++ lib.optional (jellyfin != null) "sops-install-secrets.service";
      environment = {
        CONTROL_CENTER_PORT = toString port;
        SSL_CERT_FILE = "/etc/ssl/certs/ca-certificates.crt";
        CONTROL_CENTER_HELPER_SOCKET = socket;
        CONTROL_CENTER_ROOT = site;
        CONTROL_CENTER_VMS = vms;
        CONTROL_CENTER_ACCESS_TEAM_DOMAIN = controlCenterAccess.teamDomain;
        CONTROL_CENTER_ACCESS_AUDIENCE =
          if controlCenterAccess.audience == null
          then ""
          else controlCenterAccess.audience;
        CONTROL_CENTER_JELLYFIN_URL =
          if jellyfin == null
          then ""
          else jellyfin.url;
      };
      serviceConfig = {
        ExecStart = lib.getExe server;
        User = "control-center";
        Group = "control-center";
        Restart = "always";
        RestartSec = "5s";
        LoadCredential = lib.optional (jellyfin != null) "jellyfin-api-key:${config.sops.secrets.${jellyfin.apiKeySecret}.path}";
        # Needs nothing but the network and the helper's socket
        CapabilityBoundingSet = "";
        LockPersonality = true;
        NoNewPrivileges = true;
        PrivateDevices = true;
        PrivateTmp = true;
        ProtectClock = true;
        ProtectControlGroups = true;
        ProtectHome = true;
        ProtectHostname = true;
        ProtectKernelLogs = true;
        ProtectKernelModules = true;
        ProtectKernelTunables = true;
        ProtectSystem = "strict";
        RestrictAddressFamilies = ["AF_UNIX" "AF_INET" "AF_INET6"];
        RestrictNamespaces = true;
        RestrictRealtime = true;
        SystemCallArchitectures = "native";
        SystemCallFilter = ["@system-service" "~@privileged"];
      };
    };
  };
}
