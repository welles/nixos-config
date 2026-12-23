# The apps published through a Cloudflare Tunnel: the home server's
# (tunnel.tf) or the devbox's (devbox.tf). Every entry of `local.apps` gets a
# route in its tunnel, the DNS record pointing at that tunnel and a Cloudflare
# Access application in front of it. The login the apps share is in
# access.tf. The few in `local.public_apps` get a route and a DNS record only:
# everybody on the internet reaches them.

locals {
  account_id = "db8195291393053498a467a4bb121326"
  team_name  = "nicowelles"

  zone_ids = {
    "welles.app" = "3916ab52aa0fc88684379017fd7088ee"
  }

  # hostname:                 public hostname, in the zone `zone`
  # tunnel:                   the tunnel that publishes it (local.tunnel_ids)
  # service:                  where that tunnel's cloudflared sends the requests
  # session_duration:         how long a login to the app lasts
  # policies:                 Access policies (keys of local.policy_ids), in
  #                           order of precedence
  # disable_chunked_encoding: for origins that cannot take chunked requests
  # bypass_paths:             exact paths that reach the app without Access
  #                           (for callers that cannot log in and that the
  #                           app authenticates itself, e.g. webhooks); one
  #                           ending in "/*" covers everything below it
  apps = {
    streamfab = {
      hostname                 = "streamfab.welles.app"
      zone                     = "welles.app"
      tunnel                   = "schokoladenelch"
      service                  = "http://localhost:50211"
      session_duration         = "24h"
      policies                 = ["google_email"]
      disable_chunked_encoding = null
      bypass_paths             = []
    }
    musicfab = {
      hostname                 = "musicfab.welles.app"
      zone                     = "welles.app"
      tunnel                   = "schokoladenelch"
      service                  = "http://localhost:50221"
      session_duration         = "24h"
      policies                 = ["google_email"]
      disable_chunked_encoding = null
      bypass_paths             = []
    }
    music-manager = {
      hostname                 = "music-manager.welles.app"
      zone                     = "welles.app"
      tunnel                   = "schokoladenelch"
      service                  = "http://localhost:50200"
      session_duration         = "12h"
      policies                 = ["google_email", "symfonium", "music_manager_app"]
      disable_chunked_encoding = null
      # Songs and covers for Cast speakers (JBL Link): the speaker cannot send
      # a service token; the URLs are signed by the app and checked by the
      # server (MusicManager's CastEndpoints)
      bypass_paths = ["/cast/*"]
    }
    # Claude Remote Manager, the stack claude_remote_manager on the home
    # server (modules/stacks/), on its loopback port, through the server's
    # tunnel. The app verifies the Access token itself against this
    # application's audience (CF_ACCESS_AUD in its compose file). A long
    # session, as the installed web app would otherwise end up at the login
    # page every day; hence its own policy, since a policy's session duration
    # overrides the application's.
    claude-remote-manager = {
      hostname                 = "claude.welles.app"
      zone                     = "welles.app"
      tunnel                   = "schokoladenelch"
      service                  = "http://localhost:50020"
      session_duration         = "720h"
      policies                 = ["google_email_long_session"]
      disable_chunked_encoding = null
      bypass_paths             = []
    }
    # Notes, the stack notes on the home server (modules/stacks/), on its
    # loopback port. The browser logs in with Google (long session, as for
    # the installed web app above); the Android and desktop apps send the
    # service token of their device (access.tf). The server verifies the
    # Access JWT itself against this application's audience.
    notes = {
      hostname                 = "notes.welles.app"
      zone                     = "welles.app"
      tunnel                   = "schokoladenelch"
      service                  = "http://localhost:50240"
      session_duration         = "720h"
      policies                 = ["google_email_long_session", "notes_devices"]
      disable_chunked_encoding = null
      bypass_paths             = []
    }
    # Weight Tracker, the stack weight_tracker on the home server
    # (modules/stacks/), on its loopback port. The browser logs in with
    # Google (long session, as for the installed web app above); the Android
    # app sends the service token of its device (access.tf). The server
    # verifies the Access JWT itself against this application's audience.
    weight-tracker = {
      hostname                 = "weight.welles.app"
      zone                     = "welles.app"
      tunnel                   = "schokoladenelch"
      service                  = "http://localhost:50260"
      session_duration         = "720h"
      policies                 = ["google_email_long_session", "weight_tracker_devices"]
      disable_chunked_encoding = null
      bypass_paths             = []
    }
    # Finance Manager, the stack finance_manager on the home server
    # (modules/stacks/), on its loopback port. The browser logs in with
    # Google (long session, as for the installed web app above); the server
    # verifies the Access JWT itself against this application's audience.
    finance-manager = {
      hostname                 = "finance.welles.app"
      zone                     = "welles.app"
      tunnel                   = "schokoladenelch"
      service                  = "http://localhost:50280"
      session_duration         = "720h"
      policies                 = ["google_email_long_session"]
      disable_chunked_encoding = null
      bypass_paths             = []
    }
    # Control center of the home server (modules/control-center): update,
    # reboot and power off the server and its VMs. The web server checks the
    # Access JWT itself; put this application's audience into the server's
    # controlCenterAccess (`./tofu.sh output access_audiences`).
    control-center = {
      hostname                 = "control.welles.app"
      zone                     = "welles.app"
      tunnel                   = "schokoladenelch"
      service                  = "http://localhost:50250"
      session_duration         = "24h"
      policies                 = ["google_email"]
      disable_chunked_encoding = null
      # Web app manifest and icons: phones fetch them without the Access
      # cookie when installing the page as an app (server.py's PUBLIC)
      bypass_paths = [
        "/manifest.webmanifest",
        "/icon.svg",
        "/icon-rounded.svg",
        "/icon-192.png",
        "/icon-512.png",
        "/icon-maskable-512.png",
        "/apple-touch-icon.png",
        "/favicon.ico",
      ]
    }
  }

  # Apps open to everybody, WITHOUT Cloudflare Access: only for services that
  # are made for strangers and hold nothing private. Same attributes as above,
  # as far as they apply.
  public_apps = {
    # Character creator for a friend's gaming group, the stack arcane_codex
    # on the home server (modules/stacks/). Only the rulebook in it is
    # protected, by a password the app checks itself.
    arcane-codex = {
      hostname = "arcane-codex.welles.app"
      zone     = "welles.app"
      tunnel   = "schokoladenelch"
      service  = "http://localhost:50290"
    }
  }

  # One entry per path of local.apps' bypass_paths, keyed "<app><path>"
  bypass_paths = merge([
    for key, app in local.apps : {
      for path in app.bypass_paths : "${key}${path}" => {
        app  = key
        path = path
        # cloudflared's path regex: the exact path, or everything below it
        regex = (endswith(path, "/*")
          ? "^${replace(trimsuffix(path, "*"), ".", "\\.")}"
        : "^${replace(path, ".", "\\.")}$")
      }
    }
  ]...)

  tunnel_ids = {
    schokoladenelch = cloudflare_zero_trust_tunnel_cloudflared.schokoladenelch.id
    devbox          = cloudflare_zero_trust_tunnel_cloudflared.devbox.id
  }

  # The ingress rules of each tunnel's apps, for its tunnel config: first the
  # bypass paths, exactly that path (or, for "/*", everything below it),
  # without cloudflared's Access check
  # (Access lets these requests through without a token; the app
  # authenticates them itself), then the apps, whose requests cloudflared
  # itself rejects unless they passed the app's Access policies, and last the
  # public apps, without any check
  app_ingress = {
    for tunnel in keys(local.tunnel_ids) : tunnel => concat(
      [
        for bypass in local.bypass_paths : {
          hostname = local.apps[bypass.app].hostname
          path     = bypass.regex
          service  = local.apps[bypass.app].service
          origin_request = {
            disable_chunked_encoding = local.apps[bypass.app].disable_chunked_encoding
          }
        } if local.apps[bypass.app].tunnel == tunnel
      ],
      [
        for key, app in local.apps : {
          hostname = app.hostname
          service  = app.service
          origin_request = {
            access = {
              aud_tag   = [cloudflare_zero_trust_access_application.app[key].aud]
              required  = true
              team_name = local.team_name
            }
            disable_chunked_encoding = app.disable_chunked_encoding
          }
        } if app.tunnel == tunnel
      ],
      [
        for app in local.public_apps : {
          hostname = app.hostname
          service  = app.service
        } if app.tunnel == tunnel
      ],
    )
  }

  policy_ids = {
    google_email              = cloudflare_zero_trust_access_policy.google_email.id
    google_email_long_session = cloudflare_zero_trust_access_policy.google_email_long_session.id
    symfonium                 = cloudflare_zero_trust_access_policy.symfonium.id
    music_manager_app         = cloudflare_zero_trust_access_policy.music_manager_app.id
    notes_devices             = cloudflare_zero_trust_access_policy.notes_devices.id
    weight_tracker_devices    = cloudflare_zero_trust_access_policy.weight_tracker_devices.id
  }
}

# Login with Google, for the addresses in the group "Google E-Mail"
resource "cloudflare_zero_trust_access_policy" "google_email" {
  account_id       = local.account_id
  name             = "Google E-Mail"
  decision         = "allow"
  session_duration = "24h"

  include = [{
    group = { id = cloudflare_zero_trust_access_group.google_email.id }
  }]

  require = [{
    login_method = { id = cloudflare_zero_trust_access_identity_provider.google.id }
  }]
}

# The same login, valid for 30 days
resource "cloudflare_zero_trust_access_policy" "google_email_long_session" {
  account_id       = local.account_id
  name             = "Google E-Mail (30 days)"
  decision         = "allow"
  session_duration = "720h"

  include = [{
    group = { id = cloudflare_zero_trust_access_group.google_email.id }
  }]

  require = [{
    login_method = { id = cloudflare_zero_trust_access_identity_provider.google.id }
  }]
}

# Lets everyone through, without a login; only for the bypass paths
resource "cloudflare_zero_trust_access_policy" "bypass" {
  account_id = local.account_id
  name       = "Bypass"
  decision   = "bypass"

  include = [{
    everyone = {}
  }]
}

# Symfonium cannot log in interactively and sends a service token instead
resource "cloudflare_zero_trust_access_policy" "symfonium" {
  account_id = local.account_id
  name       = "Symfonium Service Token"
  decision   = "non_identity"

  include = [{
    service_token = { token_id = local.symfonium_service_token_id }
  }]

  # Empty, but the dashboard created the policy with it
  connection_rules = { rdp = {} }
}

# The Music Manager Android app sends its service token (access.tf)
resource "cloudflare_zero_trust_access_policy" "music_manager_app" {
  account_id = local.account_id
  name       = "Music Manager Android Service Token"
  decision   = "non_identity"

  include = [{
    service_token = { token_id = cloudflare_zero_trust_access_service_token.music_manager_app.id }
  }]
}

# The Notes apps send their device's service token (access.tf)
resource "cloudflare_zero_trust_access_policy" "notes_devices" {
  account_id = local.account_id
  name       = "Notes Devices"
  decision   = "non_identity"

  include = [
    for token in cloudflare_zero_trust_access_service_token.notes : {
      service_token = { token_id = token.id }
    }
  ]
}

# The Weight Tracker app sends its device's service token (access.tf)
resource "cloudflare_zero_trust_access_policy" "weight_tracker_devices" {
  account_id = local.account_id
  name       = "Weight Tracker Devices"
  decision   = "non_identity"

  include = [
    for token in cloudflare_zero_trust_access_service_token.weight_tracker : {
      service_token = { token_id = token.id }
    }
  ]
}

resource "cloudflare_zero_trust_access_application" "app" {
  for_each = local.apps

  account_id = local.account_id
  name       = each.value.hostname
  type       = "self_hosted"
  domain     = each.value.hostname

  destinations = [{
    type = "public"
    uri  = each.value.hostname
  }]

  allowed_idps              = [cloudflare_zero_trust_access_identity_provider.google.id]
  auto_redirect_to_identity = true
  session_duration          = each.value.session_duration
  app_launcher_visible      = false

  enable_binding_cookie      = true
  http_only_cookie_attribute = true
  same_site_cookie_attribute = "lax"
  options_preflight_bypass   = false

  policies = [
    for index, policy in each.value.policies : {
      id         = local.policy_ids[policy]
      precedence = index + 1
    }
  ]
}

# The bypass paths: an Access application of their own, scoped to the path,
# which takes precedence over the app's application for that path
resource "cloudflare_zero_trust_access_application" "bypass" {
  for_each = local.bypass_paths

  account_id = local.account_id
  name       = "${local.apps[each.value.app].hostname}${each.value.path}"
  type       = "self_hosted"
  domain     = "${local.apps[each.value.app].hostname}${each.value.path}"

  destinations = [{
    type = "public"
    uri  = "${local.apps[each.value.app].hostname}${each.value.path}"
  }]

  app_launcher_visible = false

  policies = [{
    id         = cloudflare_zero_trust_access_policy.bypass.id
    precedence = 1
  }]
}

# The Application Audience (AUD) tag of every app, for apps that check the
# Access token themselves (e.g. CF_ACCESS_AUD of
# modules/stacks/claude_remote_manager): ./tofu.sh output access_audiences
output "access_audiences" {
  value = {
    for key, app in cloudflare_zero_trust_access_application.app : key => app.aud
  }
}

resource "cloudflare_dns_record" "app" {
  for_each = local.apps

  zone_id = local.zone_ids[each.value.zone]
  name    = each.value.hostname
  type    = "CNAME"
  content = "${local.tunnel_ids[each.value.tunnel]}.cfargotunnel.com"
  proxied = true
  ttl     = 1
}

resource "cloudflare_dns_record" "public_app" {
  for_each = local.public_apps

  zone_id = local.zone_ids[each.value.zone]
  name    = each.value.hostname
  type    = "CNAME"
  content = "${local.tunnel_ids[each.value.tunnel]}.cfargotunnel.com"
  proxied = true
  ttl     = 1
}
