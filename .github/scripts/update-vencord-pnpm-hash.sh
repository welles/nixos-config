#!/usr/bin/env bash
#
# Refreshes the hash of Vencord's pnpm dependencies in
# modules/vesktop-voice-overlay/vencord.nix after the `vencord` flake input
# moved. The hash only changes when Vencord's pnpm-lock.yaml does, so most
# runs leave the file alone.

set -euo pipefail

readonly FILE="modules/vesktop-voice-overlay/vencord.nix"

fail() {
	echo "error: $*" >&2
	exit 1
}

[[ -f $FILE ]] || fail "run this script from the repository root (${FILE} not found)"

# The same call as in modules/vesktop-voice-overlay/default.nix, on the
# nixpkgs the desktop host is built from.
readonly EXPR='
  let
    flake = builtins.getFlake (toString ./.);
    pkgs = flake.inputs.nixpkgs-unstable.legacyPackages.x86_64-linux;
  in
    (pkgs.callPackage ./modules/vesktop-voice-overlay/vencord.nix {
      vencordSrc = flake.inputs.vencord;
      overlaySrc = flake.inputs.discord-voice-overlay;
    }).pnpmDeps
'

build_deps() {
	nix build --impure --no-link --expr "$EXPR" 2>&1
}

mapfile -t current < <(sed -nE 's/^[[:space:]]*outputHash = "([^"]+)";$/\1/p' "$FILE")
[[ ${#current[@]} -eq 1 ]] ||
	fail "expected exactly one hash in ${FILE}, found ${#current[@]}"

if output=$(build_deps); then
	echo 'Vencord pnpm dependency hash is up to date.'
	exit 0
fi

new=$(sed -nE 's/^[[:space:]]*got:[[:space:]]+(sha256-[A-Za-z0-9+/=]+)$/\1/p' <<<"$output")
[[ -n $new ]] || {
	printf '%s\n' "$output" >&2
	fail 'building the Vencord pnpm dependencies failed for another reason than the hash'
}

sed -i "s|outputHash = \"${current[0]}\";|outputHash = \"${new}\";|" "$FILE"
build_deps >/dev/null || fail "the Vencord pnpm dependencies still do not build with ${new}"
echo "Vencord pnpm dependency hash: ${current[0]} -> ${new}"
