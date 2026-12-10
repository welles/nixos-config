#!/usr/bin/env bash
#
# Refreshes the hash of Vencord's pnpm dependencies in
# modules/vesktop-voice-overlay/vencord.nix after `nix flake update` moved
# the `vencord` input. The hash only changes when the dependencies do, so
# most runs leave the file alone.
#
# If the dependencies cannot be fetched (registry outage, a lockfile too new
# for nixpkgs' pnpm, ...), the `vencord` input is put back to the revision
# committed in HEAD's flake.lock and vencord.nix is left as it was, so the
# rest of the update can still land without breaking the desktop build. The
# script then exits non-zero so the run shows it.

set -euo pipefail

readonly FILE="modules/vesktop-voice-overlay/vencord.nix"
readonly LOCK="flake.lock"

fail() {
	echo "error: $*" >&2
	exit 1
}

[[ -f $FILE && -f $LOCK ]] || fail "run this script from the repository root (${FILE} not found)"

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

original=$(<"$FILE")

# Keeps Vencord at the committed revision and the file unchanged.
keep_previous_vencord() {
	local reason=$1
	local previous updated

	printf '%s\n' "$original" >"$FILE"
	previous=$(git show "HEAD:${LOCK}" | jq -ce '.nodes.vencord') ||
		fail "${reason}; HEAD's ${LOCK} has no vencord input to fall back to"
	updated=$(jq --argjson node "$previous" '.nodes.vencord = $node' "$LOCK")
	printf '%s\n' "$updated" >"$LOCK"
	echo "::error::Vencord stays at the committed revision: ${reason}" >&2
	exit 1
}

mapfile -t current < <(sed -nE 's/^[[:space:]]*outputHash = "([^"]+)";$/\1/p' "$FILE")
[[ ${#current[@]} -eq 1 ]] ||
	fail "expected exactly one outputHash in ${FILE}, found ${#current[@]}"

if output=$(build_deps); then
	echo 'Vencord pnpm dependency hash is up to date.'
	exit 0
fi

new=$(sed -nE 's/^[[:space:]]*got:[[:space:]]+(sha256-[A-Za-z0-9+/=]+)$/\1/p' <<<"$output")
if [[ -z $new ]]; then
	printf '%s\n' "$output" >&2
	keep_previous_vencord 'building its pnpm dependencies failed for another reason than the hash'
fi

sed -i "s|outputHash = \"${current[0]}\";|outputHash = \"${new}\";|" "$FILE"
if ! output=$(build_deps); then
	printf '%s\n' "$output" >&2
	keep_previous_vencord "its pnpm dependencies do not build with the reported hash ${new}"
fi
echo "Vencord pnpm dependency hash: ${current[0]} -> ${new}"
