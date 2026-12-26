# Current Workarounds

Temporary fixes for problems outside this repository (nixpkgs, upstream
software, NixOS defaults). Each entry says how to tell whether the workaround
is still needed, so it can be removed once the cause is gone.

When removing a workaround, delete its entry here in the same commit.

## SourceGit fails to push individual commits and can miss repository updates

- **Where** `modules/packages/sourcegit.nix`
- **Added** 2026-12-17
- **Problem** SourceGit 2026.21 looks up the remote by branch name when
  pushing an individual commit. The dialog silently fails before Git runs.
  It also ignores filesystem watcher buffer overflows.
- **Workaround** Apply the changes from [nixpkgs PR #574243](https://github.com/NixOS/nixpkgs/pull/574243)
  to install SourceGit 2026.25 with StbImageSharp 2.30.16 on hosts using
  the `git-gui` bundle.
- **Remove when** `nix eval --raw .#nixosConfigurations.nixos-wsl-nixos.pkgs.sourcegit.version`
  reports 2026.25 or newer. Remove only the version override. The pull
  patch below is independent.

## SourceGit can show stale branches and history after a successful pull

- **Where** `modules/packages/sourcegit.nix` and
  `modules/packages/sourcegit-refresh-after-pull.patch`
- **Added** 2026-12-18
- **Problem** SourceGit 2026.25 still relies on filesystem notifications
  to refresh the repository after a pull. If no notification arrives, the
  branch and commit graph can show the old HEAD until the user presses F5.
- **Workaround** Call `MarkBranchesDirtyManually()` after a successful pull
  to reload branches, commits, working copy changes and worktrees. Keep
  applying this patch when nixpkgs catches up to 2026.25.
- **Remove when** Upstream refreshes the repository after a successful pull
  independently of filesystem notifications. Verify with an unpatched build
  by disabling the watcher in a test repository and pulling a fast-forward.
  The branch and graph should show the new HEAD without F5.

## Python 3.14: documentation build doesn't find search_scorer.js

- **Where:** `modules/packages/python3.nix`
- **Added:** 2026-12-26
- **Problem:** nixpkgs runs Sphinx from the root of the Python source, but
  `Doc/conf.py` names `tools/static/search_scorer.js` relative to `Doc/`. The
  `doc` output of Python 3.14.11 fails to build and with it every host that
  installs `python3` (`nixos-wsl-nixos`, `nico-devbox-nixos`).
- **Workaround:** Python gets a `doc` output built with the corrected path.
  Python itself is not rebuilt.
- **Remove when:** the documentation builds without the override:
  `nix build --no-link .#nixosConfigurations.nixos-wsl-nixos.pkgs.python3.doc`

## mcp-nixos: a fastmcp test fails with the current mcp 1.x

- **Where:** `modules/packages/mcp-nixos.nix`
- **Added:** 2026-12-26
- **Problem:** The fastmcp 3.4.7 test `test_storage_data_structure` compares
  the stored OAuth client with a fixed snapshot. The mcp library now adds the
  field `issuer`, so the test fails and with it the build of mcp-nixos.
- **Workaround:** mcp-nixos gets a fastmcp that skips this one test.
- **Remove when:** the package builds without the override:
  `nix build --no-link .#nixosConfigurations.nico-thinkbook-nixos.pkgs.mcp-nixos`

## Mission Center: build fails with Cargo 1.100

- **Where:** `modules/packages/mission-center.nix`
- **Added:** 2026-12-26
- **Problem:** Cargo 1.100 changed the layout of its build directory. The
  nvtop source nixpkgs puts there is no longer found, so the build tries to
  download it and fails without network access.
- **Workaround:** Puts nvtop into the new directory, the same change as in
  [nixpkgs PR #607267](https://github.com/NixOS/nixpkgs/pull/607267).
- **Remove when:** that PR is in the pinned nixpkgs, i.e. the package builds
  without the override:
  `nix build --no-link .#nixosConfigurations.nico-thinkbook-nixos.pkgs.mission-center`

## Solaar: hid-parser needs flit-core 3

- **Where:** `modules/packages/solaar.nix`
- **Added:** 2026-12-26
- **Problem:** hid-parser 0.1.0 requires `flit_core<4`, but nixpkgs' default
  is flit-core 4, so hid-parser fails to build and with it Solaar on every
  host that has it (ThinkPad, ThinkBook, desktop).
- **Workaround:** Solaar gets a hid-parser built with `flit-core_3`, the same
  change as in [nixpkgs PR #607160](https://github.com/NixOS/nixpkgs/pull/607160).
- **Remove when:** that PR is in the pinned nixpkgs. The override then fails
  to evaluate, because hid-parser no longer takes `flit-core`. Check with
  `nix build --no-link .#nixosConfigurations.nico-thinkbook-nixos.pkgs.solaar`,
  which builds the package without the override.

## TeamSpeak 6 client: beta5.2 tarball removed upstream

- **Where:** `modules/packages/teamspeak6-client.nix`
- **Added:** 2026-12-15
- **Problem:** nixpkgs packages `teamspeak6-client` 6.0.0-beta5.2, but
  TeamSpeak deleted that pre-release from its download server. The fetch
  fails with 404, so every host with the `voice-chat` bundle (ThinkPad,
  ThinkBook, desktop) fails to build.
- **Workaround:** While nixpkgs is on 6.0.0-beta5.2, the module overrides
  the package to 6.0.0-beta5.3, fetched from an Internet Archive snapshot
  (same source as NixOS/nixpkgs#601375).
- **Remove when:** NixOS/nixpkgs#601375 (or a later update) is in the pinned
  nixpkgs, i.e.
  `nix eval --raw .#nixosConfigurations.nico-thinkpad-nixos.pkgs.teamspeak6-client.version`
  no longer prints `6.0.0-beta5.2`. The override is inactive then anyway.

## Server: Intel I225/I226 network card hangs

- **Where:** `modules/pcie-aspm-off.nix`, `modules/igc-eee-off.nix`
  (imported by `hosts/nico-schokoladenelch-nixos`)
- **Added:** 2026-11-17
- **Problem:** About six minutes after boot the server's network card
  (`igc`, `enp6s0`) logged "NETDEV WATCHDOG: transmit queue 3 timed out" and
  "Reset adapter", after which several CPUs reported soft lockups and the
  server stopped responding. PCIe power management (ASPM) and Energy
  Efficient Ethernet (EEE) are the usual triggers for this on I225/I226.
- **Workaround:** Boots with `pcie_aspm=off` and turns EEE off for every
  `igc` interface when it appears.
- **Remove when:** The hang turns out to have another cause, or the server
  runs stable for weeks without both modules. Check
  `journalctl -k | grep -iE 'igc|NETDEV WATCHDOG|soft lockup'` after
  removing them.

## hass-cli: `raw ws` fails on Python 3.14

- **Where:** `modules/home-assistant-api/default.nix`,
  `modules/home-assistant-api/ha-ws.py`
- **Added:** 2026-11-12
- **Problem:** hass-cli 1.0.0 on Python 3.14 aborts every WebSocket command
  with "RuntimeError: There is no current event loop in thread
  'MainThread'", because it still calls `asyncio.get_event_loop()`.
- **Workaround:** The module ships its own `ha-ws` script, which sends one
  WebSocket command with `HASS_SERVER`/`HASS_TOKEN` and prints the result.
- **Remove when:** `hass-cli raw ws get_config` prints the configuration in
  a shell with `HASS_SERVER`/`HASS_TOKEN` set (e.g. after a hass-cli update
  in nixpkgs). Then drop `ha-ws` and use `hass-cli raw ws` instead.

## Chrome: standalone app windows hide unread counts

- **Where:** `modules/google-chat-unread-title/content.js`
- **Added:** 2026-11-12
- **Problem:** Chrome 157 shows only the installed app name for a single
  standalone PWA window unless the page title starts with that name.
  Cinnamon's window list therefore loses Gmail's unread count and the count
  supplied by the Google Chat extension.
- **Workaround:** The extension starts page titles with `Google Chat` or
  `Gmail`, followed by the unread count and original page title. Gmail is
  included in the extension's content-script matches.
- **Remove when:** Chrome includes page titles for single standalone app
  windows again. Check `WebAppBrowserController::GetTitle()` in
  `chrome/browser/ui/web_applications/web_app_browser_controller.cc`, or set
  a PWA's `document.title` to `Posteingang (3)` and check that `xprop
  _NET_WM_NAME` on its window includes `(3)`.

## Keeper Secrets Manager Core: requires urllib3 2.8

- **Where:** `modules/packages/keeper-commander/keeper-secrets-manager-core.nix`
- **Added:** 2026-11-30
- **Problem:** keeper-secrets-manager-core 18.0.0 requires `urllib3>=2.8.0`,
  but nixpkgs still has urllib3 2.7.0, so `pythonRuntimeDepsCheck` fails the
  build (and with it Keeper Commander on `nixos-wsl-nixos`).
- **Workaround:** `pythonRelaxDeps = ["urllib3"]` accepts the older urllib3.
- **Remove when:** nixpkgs has urllib3 2.8.0 or newer. Check with
  `nix eval --raw .#nixosConfigurations.nixos-wsl-nixos.pkgs.python3Packages.urllib3.version`
  after a flake update.

## video2x: GCC 16 defaults to C++20

- **Where:** `modules/packages/video2x.nix`
- **Added:** 2026-10-02
- **Problem:** Under C++20, `path::u8string()` returns `std::u8string`, which
  fmt/spdlog refuse to format, so video2x fails to build with GCC 16.
- **Workaround:** Builds with `-fno-char8_t` to restore the pre-C++20 `char`
  behaviour.
- **Remove when:** The unpatched `pkgs.video2x` builds again, e.g. it is in
  the binary cache:
  `nix path-info --store https://cache.nixos.org $(nix eval --raw .#nixosConfigurations.nico-desktop-nixos.pkgs.video2x.outPath)`

## Wine needs `/var/lib/dbus/machine-id`

- **Where:** `modules/wine-machine-id.nix` (imported by `modules/packages/bottles.nix`,
  `modules/packages/musicfab.nix` and `modules/packages/streamfab.nix`)
- **Added:** 2026-10-21
- **Problem:** Wine reads the SMBIOS system UUID only from
  `/var/lib/dbus/machine-id`, which NixOS does not create. Every prefix then
  reports the placeholder UUID `deaddead-…`, and StreamFab's key server hands
  out keys that do not decrypt (error 605).
- **Workaround:** A tmpfiles rule links `/var/lib/dbus/machine-id` to
  `/etc/machine-id`.
- **Remove when:** NixOS creates `/var/lib/dbus/machine-id` itself, or Wine
  falls back to `/etc/machine-id`.

## DVDFab programs: Wine's PulseAudio driver busy-loops in MIDI

- **Where:** `modules/packages/dvdfab/mk-launcher.nix` (MusicFab, StreamFab)
- **Added:** 2026-11-10
- **Problem:** `winepulse.drv` does not implement the MIDI unix calls, so
  `midi_notify_wait` returns at once and mmdevapi's `notify_thread` spins
  forever. MusicFab then hangs on its splash screen ("Accessing server
  information") at 100 % CPU. Still the case in Wine 11.21.
- **Workaround:** The launcher sets `HKCU\Software\Wine\Drivers` `Audio` to
  `alsa` (winealsa implements MIDI; ALSA's default device goes to
  PulseAudio).
- **Remove when:** winepulse implements the MIDI calls or mmdevapi stops the
  notify thread on `STATUS_NOT_IMPLEMENTED` (`dlls/mmdevapi/main.c`,
  `notify_thread`). Check by deleting the `Audio` value in the prefix and
  starting `musicfab`.

## DVDFab programs: gamma changes kill them under xrdp

- **Where:** `modules/packages/dvdfab/mk-launcher.nix` (MusicFab, StreamFab)
- **Added:** 2026-11-10
- **Problem:** The X server of an xrdp session answers
  `XF86VidModeSetGamma` with `BadValue`; Xlib treats that as fatal and ends
  the whole process. StreamFab (with its GPU code in the main process) died
  right after start.
- **Workaround:** The launcher sets `HKCU\Software\Wine\X11 Driver`
  `UseXVidMode` to `N`.
- **Remove when:** the programs only run on a local X server (no xrdp), or
  xorgxrdp accepts gamma requests. Check by deleting the value in the prefix
  and starting `streamfab --in-process-gpu` in an RDP session.

## DVDFab programs: Noto Color Emoji crashes Qt's font fallback

- **Where:** `modules/packages/dvdfab/mk-launcher.nix` (MusicFab, StreamFab)
- **Added:** 2026-12-11
- **Problem:** Noto Color Emoji (from NixOS's default fonts) has only colour
  bitmaps. Wine's outline text metrics for it are incomplete, and Qt 5's
  Windows font database crashes in `QString::fromWCharArray` reading the
  family name from them. MusicFab died with an access violation in
  `Qt5Core.dll` whenever the options were opened, as Qt went through all
  fonts looking for a fallback.
- **Workaround:** The launcher sets `FONTCONFIG_FILE` to a file that includes
  `/etc/fonts/fonts.conf` and rejects `NotoColorEmoji*`, so Wine doesn't see
  the font.
- **Remove when:** Wine fills the outline metrics of bitmap-only fonts, or
  the programs move to a Qt that copes. Check by starting `musicfab` with
  `FONTCONFIG_FILE` unset and opening the options.

## MusicFab: blank page after dialogs (cross-process rendering)

- **Where:** `modules/packages/musicfab.nix` (StreamFab doesn't need it)
- **Added:** 2026-11-10
- **Problem:** Chromium's GPU process draws into MusicFab's window from
  another process, which Wine does not keep in the window's surface. After
  the converter dialog closes or the window is covered, the Spotify page
  stays blank or stale until something in it changes.
- **Workaround:** The launcher starts MusicFab with `--in-process-gpu`.
- **Remove when:** Wine retains cross-process child window rendering. Check by
  starting MusicFab without the argument, opening a playlist, cancelling the
  converter dialog and seeing whether the page is still drawn.

## RTX 50 GPUs can get stuck in D3cold when passed through to a VM

- **Where:** `modules/windows-gaming-vm/default.nix`
- **Added:** 2026-12-22
- **Problem:** While `vfio-pci` holds an RTX 50 GPU, it can fail to wake up
  from runtime sleep ("Unable to change power state from D3cold to D0,
  device inaccessible"), see the [Level1Techs thread](https://forum.level1techs.com/t/rtx-50-series-vfio-passthrough-and-unable-to-change-power-state-from-d3cold-to-d0-device-inaccessible/244090).
  Set as a precaution, not reproduced on our hosts.
- **Workaround:** `options vfio-pci disable_idle_d3=1` keeps the GPU awake
  while `vfio-pci` holds it. The NVIDIA driver's own power saving is not
  affected.
- **Remove when:** the VM starts several times in a row without the option
  and `journalctl -k -g D3cold` stays empty.

## Looking Glass B7 starts in a corner instead of fullscreen

- **Where:** `modules/windows-gaming-vm/default.nix` and
  `modules/windows-gaming-vm/looking-glass-fullscreen.patch`
- **Added:** 2026-12-22
- **Problem:** On Wayland the client's first picture has the default window
  size (1024x768) even with `win:fullScreen=yes`. KWin then keeps that size,
  so the picture fills only the top left corner of the screen.
- **Workaround:** The patch waits for the size KWin asks for before the first
  picture is drawn.
- **Remove when:** nixpkgs has Looking Glass B8, which waits by itself (the
  patch then no longer applies). Host and client must have the same version,
  so update the host in Windows as well.
