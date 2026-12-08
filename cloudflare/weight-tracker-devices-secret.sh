#!/usr/bin/env bash
# Writes the Weight Tracker service tokens of all devices (access.tf,
# weight_tracker_devices) into the sops secret "weight_tracker" of the home
# server, as environment lines for the stack (modules/stacks/weight_tracker):
#
#   WeightTracker__Devices__<device>__ClientId=…
#   WeightTracker__Devices__<device>__ClientSecret=…
#
# The web app shows them as connection QR codes (Einstellungen → Geräte).
# Other lines of the secret (e.g. WeightTracker__Ai__ApiKey) are kept. Run it
# after every `./tofu.sh apply` that adds, removes or rotates a device, then
# commit hosts/nico-schokoladenelch-nixos/secrets.yaml and deploy.
#
# Usage: ./weight-tracker-devices-secret.sh
set -euo pipefail

cd "$(dirname "$0")"
secrets_file=../hosts/nico-schokoladenelch-nixos/secrets.yaml

# The age key file may only be readable by root: read it once (as tofu.sh does)
if [[ -n ${SOPS_AGE_KEY_FILE:-} && ! -r $SOPS_AGE_KEY_FILE ]]; then
	SOPS_AGE_KEY="$(sudo cat "$SOPS_AGE_KEY_FILE")"
	export SOPS_AGE_KEY
	unset SOPS_AGE_KEY_FILE
fi

ids="$(./tofu.sh output -json weight_tracker_access_client_ids)"
secrets="$(./tofu.sh output -json weight_tracker_access_client_secrets)"

existing="$(sops decrypt --extract '["weight_tracker"]' "$secrets_file" 2>/dev/null || true)"
kept="$(grep -v '^WeightTracker__Devices__' <<<"$existing" | sed '/^$/d' || true)"
devices="$(jq -rn --argjson ids "$ids" --argjson secrets "$secrets" '
	$ids | keys[] as $d
	| "WeightTracker__Devices__\($d)__ClientId=\($ids[$d])", "WeightTracker__Devices__\($d)__ClientSecret=\($secrets[$d])"')"

printf '%s\n%s\n' "$kept" "$devices" | sed '/^$/d' | jq -Rs . |
	sops set --value-stdin "$secrets_file" '["weight_tracker"]'

echo "Secret \"weight_tracker\" updated: $(jq -r 'keys | join(", ")' <<<"$ids")"
