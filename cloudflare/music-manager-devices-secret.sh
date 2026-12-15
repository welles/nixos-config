#!/usr/bin/env bash
# Writes the service token of the Music Manager Android app (access.tf,
# music_manager_app) into the sops secret "music_manager" of the home server,
# as environment lines for the stack (modules/stacks/music_manager):
#
#   MusicManager__Devices__phone__ClientId=…
#   MusicManager__Devices__phone__ClientSecret=…
#
# The web app shows it, with MusicManager__AppApiKey, as the app's connection
# QR code (Einstellungen → Android-App). Other lines of the secret (e.g.
# MusicManager__AppApiKey) are kept. Run it after every `./tofu.sh apply` that
# rotates the token, then commit hosts/nico-schokoladenelch-nixos/secrets.yaml
# and deploy.
#
# Usage: ./music-manager-devices-secret.sh
set -euo pipefail

cd "$(dirname "$0")"
secrets_file=../hosts/nico-schokoladenelch-nixos/secrets.yaml
device=phone

# The age key file may only be readable by root: read it once (as tofu.sh does)
if [[ -n ${SOPS_AGE_KEY_FILE:-} && ! -r $SOPS_AGE_KEY_FILE ]]; then
	SOPS_AGE_KEY="$(sudo cat "$SOPS_AGE_KEY_FILE")"
	export SOPS_AGE_KEY
	unset SOPS_AGE_KEY_FILE
fi

id="$(./tofu.sh output -raw music_manager_app_access_client_id)"
secret="$(./tofu.sh output -raw music_manager_app_access_client_secret)"
if [[ -z $id || -z $secret ]]; then
	echo "No service token in the tofu output" >&2
	exit 1
fi

existing="$(sops decrypt --extract '["music_manager"]' "$secrets_file" 2>/dev/null || true)"
kept="$(grep -v '^MusicManager__Devices__' <<<"$existing" | sed '/^$/d' || true)"
devices="$(printf 'MusicManager__Devices__%s__ClientId=%s\nMusicManager__Devices__%s__ClientSecret=%s' \
	"$device" "$id" "$device" "$secret")"

printf '%s\n%s\n' "$kept" "$devices" | sed '/^$/d' | jq -Rs . |
	sops set --value-stdin "$secrets_file" '["music_manager"]'

echo "Secret \"music_manager\" updated: $device"
