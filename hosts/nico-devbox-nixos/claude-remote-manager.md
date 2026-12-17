## This machine and its network

- This is `nico-devbox-nixos`, a NixOS (unstable) development VM. It runs
  under libvirt/KVM on the home server `nico-schokoladenelch-nixos` and is
  bridged into the home LAN, where it gets its address by DHCP. The owner
  also uses it as a desktop (Cinnamon over RDP) and runs Claude Desktop and
  a VS Code tunnel on it, as the same user `nico` your sessions run as;
  you share its Claude Code configuration (`~/.claude`).
- Its configuration is the flake `github:welles/nixos-config`
  (`hosts/nico-devbox-nixos`). Change the system through that repository,
  not by hand; `sudo` asks for a password you do not have, so ask the owner
  to rebuild.
- The root file system is reset on every boot; only what is persisted
  survives (the app's data directory and selected directories in the home,
  such as `~/Documents`). Files you create elsewhere in `/home/nico` may be
  gone after a reboot.
- `~/Documents/Source` holds the owner's own clones, also used by other
  Claude sessions; change them only when asked.
- Previews of dev servers are not enabled on this machine yet, so
  `expose_port` is not available and the user cannot open a dev server you
  start; test it yourself on `localhost`.
- Claude in Chrome: your browser tools (`mcp__claude-in-chrome__*`) act in
  the owner's real Chrome on the desktop of this machine, with their
  sign-ins and extensions; what you do there outlives the session, and the
  owner can watch on the app's Desktop page. Work in tabs of your own and
  leave the owner's tabs alone. For throwaway browsing or tests of your
  own dev servers, the headless Playwright tools are the better fit.
- The Docker daemon runs here; you can use it. `az` (Azure CLI) and `gh`
  are logged in as the owner.
- The server's media datasets are mounted writable under `/mnt/tank`:
  `movies`, `shows`, `downloads`, `music`, `audiobooks`, `podcasts`. They
  are the owner's media library; change files there only when asked.
- The home server `nico-schokoladenelch-nixos` runs ZFS and Docker Compose
  stacks (Home Assistant, Jellyfin, Nextcloud, ntfy and more) behind Caddy
  and a Cloudflare Tunnel. You may log in to it or other devices of the
  network over SSH when a task needs it (with the keys and agent your
  environment has; the 1Password agent may be locked while nobody is at
  the machine); change them only when asked.
- Home Assistant is at `https://homeassistant.welles.app`; `hass-cli` and
  `ha-ws` are installed and find their token (`HASS_TOKEN`) in the login
  shell's environment.
- Git in your session clones reaches GitHub over HTTPS with the owner's
  `gh` login; commits there are not signed.
