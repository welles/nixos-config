# Desktop over RDP
#
# xrdp starts a desktop session (`xrdpSession`) per RDP login on port 3389.
# A user can't be logged in locally and over RDP at the same time, so don't
# combine this with autologin.nix. Sound over RDP: xrdp-audio.nix.
#
# The TLS certificate lives in /var/lib/xrdp instead of /etc/xrdp and is
# persisted on impermanence hosts, so RDP clients keep trusting it.
#
# The RDP login unlocks the GNOME keyring with the login password (and creates
# it with that password if it doesn't exist yet). A keyring created earlier
# with a different password has to be changed to the login password once
# (Seahorse) or deleted (~/.local/share/keyrings).
#
# Each RDP connection brings its own monitor, which the desktop registers with
# colord. polkit only allows that without a password in an active local
# session, which an RDP session isn't, so every connection asked for the
# password ("Legitimierung ist zur Erstellung eines farbverwalteten Geräts
# notwendig"). The user may manage colord devices and profiles without it.
#
# `services.xrdp.extraConfDirCommands` takes only one definition, so modules
# that change xrdp's config files add their commands to `xrdpConfDirCommands`
# instead, which collects them all. Likewise, patches to xrdp go into
# `xrdpPatches`, as `services.xrdp.package` takes only one definition too.
# Changes to xorgxrdp, the X server modules of the sessions, go into
# `xorgxrdpOverrides`; sesman.ini then starts the sessions with the result,
# `xorgxrdp`.
#
# On every RDP connection xorgxrdp sets the session's keyboard layout to the
# one the client reports. Clients that report none (keylayout 0) get US, which
# then also applies to KasmVNC (kasmvnc-xrdp-mirror.nix), as it types into the
# same session. So xrdp ignores the client's layout and always uses
# services.xserver.xkb.layout (keyboard.nix).
{
  config,
  lib,
  pkgs,
  user,
  persistRoot,
  xrdpSession,
  ...
}: let
  # RDP keyboard layout ids (KLIDs) of the X11 layouts in xrdp_keyboard.ini
  # that hosts use
  rdpKeylayouts = {
    de = "0x00000407";
    us = "0x00000409";
  };
  xkbLayout = config.services.xserver.xkb.layout;
in {
  options = {
    xrdpConfDirCommands = lib.mkOption {
      type = lib.types.lines;
      default = "";
      description = "Commands run on xrdp's config directory ($out), from every module";
    };

    xrdpPatches = lib.mkOption {
      type = lib.types.listOf lib.types.path;
      default = [];
      description = "Patches applied to xrdp, from every module";
    };

    xorgxrdpOverrides = lib.mkOption {
      type = lib.types.listOf (lib.types.functionTo lib.types.attrs);
      default = [];
      description = "overrideAttrs functions applied to xorgxrdp, from every module";
    };

    xorgxrdp = lib.mkOption {
      type = lib.types.package;
      readOnly = true;
      default =
        lib.foldl (pkg: f: pkg.overrideAttrs f) config.services.xrdp.package.xorgxrdp
        config.xorgxrdpOverrides;
      description = "xorgxrdp with `xorgxrdpOverrides` applied, as the sessions use it";
    };
  };

  config = {
    assertions = [
      {
        assertion = rdpKeylayouts ? ${xkbLayout};
        message = "xrdp.nix: add the RDP keylayout id of the X11 layout \"${xkbLayout}\" to rdpKeylayouts";
      }
    ];

    xrdpConfDirCommands = lib.mkMerge [
      # Before the other modules' commands, which then see the result in
      # sesman.ini
      (lib.mkIf (config.xorgxrdpOverrides != []) (lib.mkBefore ''
        substituteInPlace $out/sesman.ini \
          --replace-fail ${config.services.xrdp.package.xorgxrdp} ${config.xorgxrdp}
      ''))
      ''
        substituteInPlace $out/xrdp.ini \
          --replace-fail '#xrdp.override_keylayout=0x00000409' \
            'xrdp.override_keylayout=${rdpKeylayouts.${xkbLayout} or "0x00000409"}'
      ''
    ];

    services.xrdp = {
      enable = true;
      package = pkgs.xrdp.overrideAttrs (old: {
        patches = (old.patches or []) ++ config.xrdpPatches;
      });
      openFirewall = true;
      defaultWindowManager = xrdpSession;
      sslCert = "/var/lib/xrdp/cert.pem";
      sslKey = "/var/lib/xrdp/key.pem";
      extraConfDirCommands = config.xrdpConfDirCommands;
    };

    security.pam.services.xrdp-sesman.enableGnomeKeyring = true;

    security.polkit.extraConfig = ''
      polkit.addRule(function(action, subject) {
        if (action.id.indexOf("org.freedesktop.color-manager.") == 0 &&
            subject.user == "${user}") {
          return polkit.Result.YES;
        }
      });
    '';

    environment.persistence = lib.mkIf (persistRoot != null) {
      ${persistRoot}.directories = ["/var/lib/xrdp"];
    };
  };
}
