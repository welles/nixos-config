# Red Dead Redemption 2 (Rockstar Games Launcher version) on Proton-GE via
# umu-launcher
#
# `red-dead-redemption-2` and a menu entry. The game is bought and
# downloaded through the Rockstar Games Launcher, which needs a Rockstar
# account, so Nix only provides the launcher script: it runs the Rockstar
# Games Launcher with umu-run and the Proton-GE build from nixpkgs in its own
# prefix. Nothing of the game ends up in the Nix store (and with that in the
# public Cachix cache).
#
# On the first start (no Rockstar Games Launcher in the prefix yet) the
# script downloads the launcher's installer from Rockstar and runs it; sign
# in afterwards and install the game (~120 GB) from the launcher into the
# default folder. Every later start opens the launcher, which keeps the game
# up to date and starts it. Starting it again while it runs only shows a
# notification instead of a second Wine session in the same prefix.
#
# ~/.local/share/red-dead-redemption-2 holds the Proton prefix (game, launcher,
# Social Club login and saves:
# prefix/drive_c/users/steamuser/Documents/Rockstar Games) and the menu
# icon; ~/.local/share/umu (umu-state.nix) holds the Steam Linux Runtime
# umu-run downloads on the first start.
{
  config,
  lib,
  pkgs,
  user,
  persistRoot,
  ...
}: let
  pname = "red-dead-redemption-2";
  inherit (config.users.users.${user}) home;

  launcher = pkgs.writeShellApplication {
    name = pname;
    runtimeInputs = [
      pkgs.umu-launcher
      pkgs.coreutils
      pkgs.curl
      pkgs.findutils
      pkgs.icoutils
      pkgs.libnotify
      pkgs.util-linux
    ];
    text = ''
      installer_url="https://gamedownloads.rockstargames.com/public/installer/Rockstar-Games-Launcher.exe"
      base="''${XDG_DATA_HOME:-$HOME/.local/share}/${pname}"
      rockstar="$base/prefix/drive_c/Program Files/Rockstar Games"
      launcher="$rockstar/Launcher/Launcher.exe"
      game="$rockstar/Red Dead Redemption 2/RDR2.exe"
      mkdir -p "$base/prefix"

      notify() {
        echo "${pname}: $1" >&2
        notify-send --app-name="Red Dead Redemption 2" --icon="$base/icon.png" "Red Dead Redemption 2" "$1" 2>/dev/null || true
      }

      # One instance at a time: every umu-run starts its own container with
      # its own wineserver, so a second start (e.g. while the launcher sits
      # in the tray or restarts itself through LauncherPatcher.exe) would run
      # two Wine sessions in the same prefix. The lock fd is inherited by
      # umu-run and the Wine processes, so it is held until all of them exit.
      exec 9>"$base/.lock"
      if ! flock --nonblock 9; then
        notify "The Rockstar Games Launcher is already running (it may be in the system tray)."
        exit 0
      fi

      export WINEPREFIX="$base/prefix"
      export PROTONPATH="${pkgs.proton-ge-bin.steamcompattool}"
      # Not the umu database id umu-1174180: umu-run exports its number as
      # SteamAppId/SteamGameId, and RDR2.exe then takes itself for the Steam
      # version and fails with "Steam failed to initialize". Its protonfix
      # only adds -fullscreen -vulkan, which would land on the launcher.
      export GAMEID="umu-default"
      export STORE="none"

      # Wine creates some directories with mode 000 (it maps Windows ACLs
      # that deny access to the Unix mode), among them the launcher's
      # Launcher/swap folder. The launcher then cannot write its update
      # chunks there and fails with "Failed to update the Rockstar Games
      # Launcher (code 241)". Give the owner access back before the start
      # and every 2 s while it runs, since Wine recreates such folders.
      fix_permissions() {
        find "$WINEPREFIX/drive_c" -type d -perm 000 -exec chmod u+rwx {} + 2>/dev/null || true
      }

      if [ ! -f "$launcher" ]; then
        notify "Installing the Rockstar Games Launcher ..."
        setup="$base/Rockstar-Games-Launcher.exe"
        if ! curl -fL --progress-bar --output "$setup" "$installer_url"; then
          rm -f "$setup"
          notify "Downloading the Rockstar Games Launcher failed."
          exit 1
        fi
        umu-run "$setup" || true
        rm -f "$setup"
        if [ ! -f "$launcher" ]; then
          notify "The Rockstar Games Launcher was not installed."
          exit 1
        fi
      fi

      # Menu icon from the game's executable, once the game is installed
      icon="$base/icon.png"
      if [ ! -s "$icon" ] && [ -f "$game" ]; then
        ico=$(mktemp --suffix=.ico)
        if ! wrestool --extract --type=14 "$game" >"$ico" 2>/dev/null ||
          ! icotool --extract --index=1 --output="$icon" "$ico" 2>/dev/null; then
          rm -f "$icon"
        fi
        rm -f "$ico"
      fi

      fix_permissions
      # Without the lock fd, so the watcher's last sleep does not hold the
      # lock after the launcher has exited
      (
        exec 9>&-
        while sleep 2; do fix_permissions; done
      ) &
      watcher=$!
      cd "$(dirname "$launcher")"
      status=0
      umu-run "$launcher" "$@" || status=$?
      kill "$watcher" 2>/dev/null || true
      exit "$status"
    '';
  };

  desktopItem = pkgs.makeDesktopItem {
    name = pname;
    desktopName = "Red Dead Redemption 2";
    comment = "Open-world western by Rockstar Games";
    exec = pname;
    icon = "${home}/.local/share/${pname}/icon.png";
    categories = ["Game"];
    startupWMClass = "rdr2.exe";
  };
in {
  imports = [../umu-state.nix];

  environment.systemPackages = [launcher desktopItem];

  environment.persistence = lib.mkIf (persistRoot != null) {
    ${persistRoot}.users.${user}.directories = [".local/share/${pname}"];
  };
}
