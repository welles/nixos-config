# Who may log in to the apps: the identity provider, the group of allowed
# addresses and the service token for clients that cannot log in.

variable "access_emails" {
  description = "Addresses that may log in to the apps (TF_VAR_access_emails in secrets.yaml)"
  type        = list(string)
  sensitive   = true
}

variable "google_client_id" {
  description = "OAuth client ID of the Google login (TF_VAR_google_client_id in secrets.yaml)"
  type        = string
  sensitive   = true
}

resource "cloudflare_zero_trust_access_identity_provider" "google" {
  account_id = local.account_id
  name       = "Google"
  type       = "google"

  config = {
    client_id    = var.google_client_id
    pkce_enabled = true
  }

  # Cloudflare never returns the client secret, so it is not kept here. Check
  # that the Google login still works after any change to this resource.
  lifecycle {
    ignore_changes = [config.client_secret]
  }
}

resource "cloudflare_zero_trust_access_group" "google_email" {
  account_id = local.account_id
  name       = "Google E-Mail"

  include = [
    for email in var.access_emails : {
      email = { email = email }
    }
  ]
}

# The service token Symfonium sends instead of a login. It is not managed
# here: the provider cannot import it without sending an update, and its
# secret, which only Symfonium has, must not be put at risk for that.
locals {
  symfonium_service_token_id = "e63e7ef2-9d66-47c1-bc45-02c549b7c067"
}

# The service token the Music Manager Android app sends instead of a login
# (policy "music_manager_app" on music-manager.welles.app).
# ./music-manager-devices-secret.sh puts it into the home server's secret
# "music_manager"; the web app then shows it, with MusicManager__AppApiKey, as
# the app's connection QR code (Einstellungen → Android-App). By hand:
#
#   ./tofu.sh output -raw music_manager_app_access_client_id
#   ./tofu.sh output -raw music_manager_app_access_client_secret
resource "cloudflare_zero_trust_access_service_token" "music_manager_app" {
  account_id = local.account_id
  name       = "Music Manager Android"
  duration   = "forever"
}

output "music_manager_app_access_client_id" {
  value = cloudflare_zero_trust_access_service_token.music_manager_app.client_id
}

output "music_manager_app_access_client_secret" {
  value     = cloudflare_zero_trust_access_service_token.music_manager_app.client_secret
  sensitive = true
}

# One service token per device running the Notes apps (policy
# "notes_devices" on notes.welles.app). Revoke a device by removing it here.
# After an apply that changes them, ./notes-devices-secret.sh puts them into
# the home server's secret "notes"; the web app then shows each device's
# connection QR code (Einstellungen → Geräte). By hand:
#
#   ./tofu.sh output -json notes_access_client_ids
#   ./tofu.sh output -json notes_access_client_secrets
locals {
  notes_devices = toset([
    "phone",
    "nico-desktop-nixos",
    "nico-thinkpad-nixos",
    "nico-thinkbook-nixos",
    "nico-devbox-nixos",
  ])
}

resource "cloudflare_zero_trust_access_service_token" "notes" {
  for_each = local.notes_devices

  account_id = local.account_id
  name       = "Notes ${each.key}"
  duration   = "forever"
}

output "notes_access_client_ids" {
  value = { for device, token in cloudflare_zero_trust_access_service_token.notes : device => token.client_id }
}

output "notes_access_client_secrets" {
  value     = { for device, token in cloudflare_zero_trust_access_service_token.notes : device => token.client_secret }
  sensitive = true
}

# One service token per device running the Weight Tracker app (policy
# "weight_tracker_devices" on weight.welles.app). Revoke a device by removing
# it here. After an apply that changes them, ./weight-tracker-devices-secret.sh
# puts them into the home server's secret "weight_tracker"; the web app then
# shows each device's connection QR code (Einstellungen → Geräte).
locals {
  weight_tracker_devices = toset(["phone"])
}

resource "cloudflare_zero_trust_access_service_token" "weight_tracker" {
  for_each = local.weight_tracker_devices

  account_id = local.account_id
  name       = "Weight Tracker ${each.key}"
  duration   = "forever"
}

output "weight_tracker_access_client_ids" {
  value = { for device, token in cloudflare_zero_trust_access_service_token.weight_tracker : device => token.client_id }
}

output "weight_tracker_access_client_secrets" {
  value     = { for device, token in cloudflare_zero_trust_access_service_token.weight_tracker : device => token.client_secret }
  sensitive = true
}
