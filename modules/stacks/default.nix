# Docker Compose Stack Orchestration
#
# Declarative management of Docker Compose stacks as systemd services.
# Each stack definition specifies:
#   - enabled: whether the stack should be deployed
#   - secrets: sops-nix secret names required by the stack
#   - proxies: domain-to-port mappings for Caddy reverse proxy
#   - redirects (optional): old-domain-to-new-domain mappings; Caddy serves a
#     permanent redirect and Cloudflare DDNS still keeps the old domain resolving
#   - backup.enable: whether to back up this stack with restic
#   - backup.paths: host paths to include in the backup
#   - tmpfiles (optional): systemd-tmpfiles rules for the stack's host paths,
#     e.g. data directories owned by a container's non-root user
#
# For enabled stacks, this module automatically:
#   1. Copies the docker-compose.yaml to /etc/docker-compose/<name>/
#   2. Creates a systemd service that runs `docker compose up`
#   3. Provisions sops secrets (accessible to the docker group)
#   4. Configures Caddy virtual hosts and Cloudflare DDNS for proxied domains
#   5. Lists the stack and its compose services in
#      /etc/docker-compose/stacks.json (the control center's stack status)
#   6. (If backup enabled) Creates a daily 3am restic backup timer that stops
#      the stack, backs up to B2 bucket schokoladenelch-<name>, and restarts.
#      Requires a sops secret "restic-<name>" with restic env vars.
#
# Domains that only need to resolve to the server's public IP (no Caddy
# reverse proxy, e.g. game servers) go into `dnsOnlyDomains`.
{
  config,
  pkgs,
  lib,
  ...
}: let
  stacks = {
    audiobookshelf = {
      enabled = true;
      secrets = [];
      proxies = {
        "audiobookshelf.welles.app" = 50170;
      };
      backup = {
        enable = false;
        paths = [];
      };
    };
    ark_server = {
      enabled = false;
      secrets = ["ark_server"];
      proxies = {};
      backup = {
        enable = false;
        paths = [];
      };
    };
    dockge = {
      enabled = false;
      secrets = [];
      proxies = {};
      backup = {
        enable = false;
        paths = [];
      };
    };
    forgejo = {
      enabled = true;
      secrets = ["forgejo"];
      proxies = {
        "forgejo.welles.app" = 50140;
      };
      backup = {
        enable = false;
        paths = [];
      };
    };
    drydock = {
      enabled = false;
      secrets = [];
      proxies = {};
      backup = {
        enable = false;
        paths = [];
      };
    };
    jdownloader = {
      enabled = true;
      secrets = ["jdownloader"];
      proxies = {};
      backup = {
        enable = false;
        paths = [];
      };
    };
    musicbrainz_picard = {
      enabled = false;
      secrets = ["musicbrainz_picard"];
      proxies = {};
      backup = {
        enable = false;
        paths = [];
      };
    };
    guacamole = {
      enabled = false;
      secrets = [
        "guacamole_app"
        "guacamole_db"
      ];
      proxies = {};
      backup = {
        enable = false;
        paths = [];
      };
    };
    insurgency_sandstorm = {
      enabled = false;
      secrets = [];
      composeSecrets = ["insurgency_sandstorm"];
      proxies = {};
      backup = {
        enable = false;
        paths = [];
      };
    };
    jellyfin = {
      enabled = true;
      secrets = [];
      proxies = {
        "jellyfin.welles.app" = 50010;
        "accounts.jellyfin.welles.app" = 50011;
        "requests.jellyfin.welles.app" = 50012;
      };
      redirects = {
        "jellyfin-accounts.welles.app" = "accounts.jellyfin.welles.app";
        "jellyfin-requests.welles.app" = "requests.jellyfin.welles.app";
      };
      backup = {
        enable = false;
        paths = [];
      };
    };
    kasm = {
      enabled = false;
      secrets = ["kasm"];
      proxies = {};
      backup = {
        enable = false;
        paths = [];
      };
    };
    musicfab = {
      enabled = true;
      secrets = [];
      # No Caddy proxy: the manager (which also shows MusicFab's noVNC) is
      # published through the Cloudflare Tunnel behind Cloudflare Access
      # (cloudflare/apps.tf).
      proxies = {};
      backup = {
        enable = false;
        paths = [];
      };
    };
    claude_remote_manager = {
      enabled = true;
      secrets = [];
      # No Caddy proxy: the app is published through the Cloudflare Tunnel
      # behind Cloudflare Access (cloudflare/apps.tf). No secrets: the app
      # generates its keys in its data directory; logins live in the home
      # volume.
      proxies = {};
      backup = {
        enable = false;
        paths = [];
      };
    };
    music_manager = {
      enabled = true;
      # API keys and the app's service token
      # (cloudflare/music-manager-devices-secret.sh), as environment lines
      secrets = ["music_manager"];
      # No Caddy proxy: the app has no login and is published through the
      # Cloudflare Tunnel behind Cloudflare Access instead.
      proxies = {};
      backup = {
        enable = false;
        paths = [];
      };
    };
    navidrome = {
      enabled = false;
      secrets = ["navidrome"];
      proxies = {
        "navidrome.welles.app" = 50030;
      };
      backup = {
        enable = false;
        paths = [];
      };
    };
    nextcloud = {
      enabled = true;
      secrets = ["nextcloud"];
      proxies = {
        "nextcloud.welles.app" = 50100;
      };
      backup = {
        enable = false;
        paths = [];
      };
    };
    home_assistant = {
      enabled = true;
      secrets = [];
      # Onboarding must be done before the proxy is enabled: a fresh
      # instance lets anyone create the owner account.
      proxies = {
        "homeassistant.welles.app" = 50190;
      };
      backup = {
        enable = false;
        paths = [];
      };
    };
    movie_stick = {
      enabled = true;
      # Each device logs in with its own Jellyfin account: no secret
      secrets = [];
      # Home network only: no Caddy, no DDNS, no tunnel (port 50230 on all
      # interfaces for the family VLAN)
      proxies = {};
      # Data and cache directories owned by the image's user (APP_UID of
      # the .NET images); Docker would create missing ones owned by root
      tmpfiles = [
        "d /mnt/bucket/movie_stick/data 0750 1654 1654 -"
        "d /mnt/tank/movie_stick/cache 0750 1654 1654 -"
      ];
      # The database only holds what the devices can send again; the cache
      # can be made again
      backup = {
        enable = false;
        paths = [];
      };
    };
    arcane_codex = {
      enabled = true;
      # The password of the rulebook lies next to the PDF, see the compose file
      secrets = [];
      # No Caddy proxy: published through the Cloudflare Tunnel, open to
      # everybody (public_apps in cloudflare/apps.tf)
      proxies = {};
      # Rulebook PDF and password, put there by hand; owned by the image's
      # user (node)
      tmpfiles = ["d /mnt/bucket/arcane_codex/rulebook 0750 1000 1000 -"];
      # Only holds the copy of a PDF the owner has elsewhere
      backup = {
        enable = false;
        paths = [];
      };
    };
    notes = {
      enabled = true;
      # Device service tokens (cloudflare/notes-devices-secret.sh) and the
      # Anthropic API key (Notes__Ai__ApiKey), as environment lines
      secrets = ["notes"];
      # No Caddy proxy: published through the Cloudflare Tunnel behind
      # Cloudflare Access (cloudflare/apps.tf), which is the app's only login.
      proxies = {};
      # Data directory owned by the image's user (APP_UID of the .NET
      # images); Docker would create a missing one owned by root
      tmpfiles = ["d /mnt/bucket/notes/data 0750 1654 1654 -"];
      backup = {
        enable = false;
        paths = [];
      };
    };
    finance_manager = {
      enabled = true;
      # Enable Banking application (EnableBanking__ApplicationId and its key
      # EnableBanking__PrivateKey, the PEM with \n), as environment lines
      secrets = ["finance_manager"];
      # No Caddy proxy: published through the Cloudflare Tunnel behind
      # Cloudflare Access (cloudflare/apps.tf), which is the app's only login.
      proxies = {};
      # Data directory owned by the image's user (APP_UID of the .NET
      # images); Docker would create a missing one owned by root
      tmpfiles = ["d /mnt/bucket/finance_manager/data 0750 1654 1654 -"];
      backup = {
        enable = false;
        paths = [];
      };
    };
    weight_tracker = {
      enabled = true;
      # Device service tokens (cloudflare/weight-tracker-devices-secret.sh)
      # and the Anthropic API key (WeightTracker__Ai__ApiKey), as
      # environment lines
      secrets = ["weight_tracker"];
      # No Caddy proxy: published through the Cloudflare Tunnel behind
      # Cloudflare Access (cloudflare/apps.tf), which is the app's only login.
      proxies = {};
      # Data directory owned by the image's user (APP_UID of the .NET
      # images); Docker would create a missing one owned by root
      tmpfiles = ["d /mnt/bucket/weight_tracker/data 0750 1654 1654 -"];
      backup = {
        enable = false;
        paths = [];
      };
    };
    ntfy = {
      enabled = true;
      secrets = [];
      proxies = {
        "ntfy.welles.app" = 50180;
      };
      backup = {
        enable = false;
        paths = [];
      };
    };
    streamfab = {
      enabled = true;
      secrets = ["streamfab"];
      # No Caddy proxy: the manager (which also shows StreamFab's noVNC) is
      # published through the Cloudflare Tunnel behind Cloudflare Access
      # (cloudflare/apps.tf).
      proxies = {};
      backup = {
        enable = false;
        paths = [];
      };
    };
    webtop = {
      enabled = false;
      secrets = [];
      proxies = {};
      backup = {
        enable = false;
        paths = [];
      };
    };
    # RedM server (github.com/welles/red-dead-server). Game port 50270 is opened
    # in hosts/nico-schokoladenelch-nixos/stacks.nix; the private image is
    # pulled with the login of modules/ghcr-login.nix.
    red_dead_server = {
      enabled = true;
      secrets = ["red_dead_server"];
      proxies = {};
      # Caught script errors, owned by the image's user (redm)
      tmpfiles = ["d /mnt/bucket/red_dead_server/faultlog 0750 999 999 -"];
      backup = {
        enable = false;
        paths = [];
      };
    };
    windmill = {
      enabled = false;
      secrets = ["windmill"];
      proxies = {
        "windmill.welles.app" = 50150;
      };
      backup = {
        enable = false;
        paths = [];
      };
    };
    windows = {
      enabled = false;
      secrets = ["windows"];
      proxies = {};
      backup = {
        enable = false;
        paths = [];
      };
    };
  };

  dnsOnlyDomains = [
    "mc.welles.games"
    # RedM server, stack red_dead_server (port 50270)
    "redm.welles.games"
    # WireGuard server on the router (WAN2), see modules/wireguard-home.nix
    "vpn.welles.app"
  ];

  activeStacks = lib.filterAttrs (_name: cfg: cfg.enabled) stacks;

  # The stacks this host should run and the services of each compose file,
  # for tools that report what is missing rather than only what Docker
  # shows (modules/nixos-control): /etc/docker-compose/stacks.json
  stacksManifest =
    pkgs.runCommand "docker-compose-stacks.json" {
      nativeBuildInputs = [pkgs.yq-go pkgs.jq];
    } ''
      {
        ${lib.concatMapStrings (name: ''
        yq -o=json -I=0 '{
          "name": "${name}",
          "unit": "docker-compose-${name}.service",
          "project": (.name // "${name}"),
          "services": [.services | to_entries | .[] | {
            "service": .key,
            "container": (.value.container_name // null),
            "oneshot": ((.value.restart // "no") == "no")
          }]
        }' ${./${name}/docker-compose.yaml}
      '') (lib.attrNames activeStacks)}
      } | jq -s . > $out
    '';

  createStackConfig = name: cfg:
    lib.mkMerge [
      {
        environment.etc."docker-compose/${name}/docker-compose.yaml".source = ./${name}/docker-compose.yaml;

        systemd.tmpfiles.rules = cfg.tmpfiles or [];

        systemd.services."docker-compose-${name}" = {
          description = "Docker Compose Stack - ${name}";
          restartTriggers = [./${name}/docker-compose.yaml];
          requires = ["docker.service"];
          after =
            ["docker.service"]
            ++ (map (secret: "sops-nix-secret-${secret}.service") cfg.secrets)
            ++ (map (secret: "sops-nix-secret-${secret}.service") (cfg.composeSecrets or []));
          wantedBy = ["multi-user.target"];

          script = ''
            ${pkgs.docker}/bin/docker compose -f /etc/docker-compose/${name}/docker-compose.yaml up --remove-orphans --pull always
          '';

          preStop = ''
            ${pkgs.docker}/bin/docker compose -f /etc/docker-compose/${name}/docker-compose.yaml down
          '';

          serviceConfig =
            {
              Restart = "always";
              # Longer than RULES.md's stop_grace_period (2m), which
              # `docker compose down` in preStop waits for
              TimeoutStopSec = 150;
            }
            // lib.optionalAttrs ((cfg.composeSecrets or []) != []) {
              EnvironmentFile = map (s: config.sops.secrets.${s}.path) (cfg.composeSecrets or []);
            };
        };
      }

      (lib.mkIf (cfg.secrets != []) {
        sops.secrets = lib.genAttrs cfg.secrets (_secretName: {
          owner = "root";
          group = "docker";
          mode = "0440";
          restartUnits = ["docker-compose-${name}.service"];
        });
      })

      (lib.mkIf ((cfg.composeSecrets or []) != []) {
        sops.secrets = lib.genAttrs (cfg.composeSecrets or []) (_secretName: {
          owner = "root";
          group = "root";
          mode = "0400";
          restartUnits = ["docker-compose-${name}.service"];
        });
      })

      (lib.mkIf cfg.backup.enable {
        sops.secrets."restic-${name}" = {
          owner = "root";
          group = "root";
          mode = "0400";
        };

        systemd = {
          services = {
            "restic-backup-${name}" = {
              description = "Restic Backup - ${name}";
              requires = ["docker.service"];
              after = ["docker.service"];
              unitConfig.OnFailure = "restic-backup-notify-${name}.service";

              serviceConfig = {
                Type = "oneshot";
                EnvironmentFile = config.sops.secrets."restic-${name}".path;
              };

              script = let
                docker = "${pkgs.docker}/bin/docker";
                restic = "${pkgs.restic}/bin/restic";
                flock = "${pkgs.util-linux}/bin/flock";
                composefile = "/etc/docker-compose/${name}/docker-compose.yaml";
                repo = "s3:https://s3.eu-central-003.backblazeb2.com/schokoladenelch-${name}";
                pathArgs = lib.concatMapStringsSep " " (p: lib.escapeShellArg p) cfg.backup.paths;
              in ''
                exec ${flock} /run/lock/restic-backup.lock ${pkgs.bash}/bin/bash -c '
                  ${docker} compose -f ${composefile} down

                  ${restic} -r ${repo} snapshots > /dev/null 2>&1 || ${restic} -r ${repo} init

                  ${restic} -r ${repo} backup ${pathArgs}

                  ${docker} compose -f ${composefile} up -d --remove-orphans
                '
              '';

              preStop = let
                docker = "${pkgs.docker}/bin/docker";
                composefile = "/etc/docker-compose/${name}/docker-compose.yaml";
              in ''
                ${docker} compose -f ${composefile} up -d --remove-orphans
              '';
            };

            "restic-backup-notify-${name}" = {
              description = "Restic Backup Failure Notification - ${name}";
              serviceConfig.Type = "oneshot";
              script = let
                sendmail = "${pkgs.msmtp}/bin/sendmail";
              in ''
                ${sendmail} -t <<EOF
                To: nico@welles.email
                From: noreply@welles.email
                Subject: [restic] Backup failed for stack ${name}

                The restic backup for docker compose stack "${name}" failed.

                Host: $(${pkgs.hostname}/bin/hostname)
                Time: $(date --iso-8601=seconds)

                Journal output (last 50 lines):
                $(journalctl -u restic-backup-${name}.service -n 50 --no-pager)
                EOF
              '';
            };
          };

          timers."restic-backup-${name}" = {
            description = "Daily Restic Backup Timer - ${name}";
            wantedBy = ["timers.target"];
            timerConfig = {
              OnCalendar = "*-*-* 03:00:00";
              Persistent = true;
            };
          };
        };
      })

      (lib.mkIf (cfg.proxies != {} || (cfg.redirects or {}) != {}) {
        services = {
          caddy = {
            enable = true;
            virtualHosts = lib.mkMerge [
              (lib.mapAttrs (_domain: port: {
                  extraConfig = ''
                    header Strict-Transport-Security "max-age=15552000; includeSubDomains; preload"
                    reverse_proxy 127.0.0.1:${toString port}
                  '';
                })
                cfg.proxies)
              (lib.mapAttrs (_domain: target: {
                  extraConfig = ''
                    redir https://${target}{uri} permanent
                  '';
                })
                (cfg.redirects or {}))
            ];
          };
        };
      })
    ];
  proxiedStacks = lib.filterAttrs (_: cfg: cfg.proxies != {}) activeStacks;
  caddyDomains = lib.concatMap (cfg: lib.attrNames cfg.proxies ++ lib.attrNames (cfg.redirects or {})) (lib.attrValues activeStacks);
  ddnsDomains = caddyDomains ++ dnsOnlyDomains;
in
  lib.mkMerge (
    lib.mapAttrsToList createStackConfig activeStacks
    ++ [
      {environment.etc."docker-compose/stacks.json".source = stacksManifest;}
      (lib.mkIf (ddnsDomains != []) {
        services.cloudflare-dyndns = {
          enable = true;
          apiTokenFile = config.sops.secrets."cloudflare-ddns-token".path;
          domains = ddnsDomains;
        };

        # Wait for internet connectivity before updating DNS records
        systemd.services.cloudflare-dyndns = {
          after = ["network-online.target"];
          wants = ["network-online.target"];
        };
      })
      # AAAA records for the domains Caddy serves. The IPv4 records point at
      # the router's IPv4 (WAN2, Starlink has CGNAT); IPv6 reaches the server
      # directly through Starlink. Only Caddy's domains: the router lets
      # ports 80 and 443 in over IPv6, not the game servers' ports. The
      # NixOS module sets A and AAAA records for the same domains, so this
      # is a unit of its own with the same hardening.
      (lib.mkIf (caddyDomains != []) {
        systemd.services.cloudflare-dyndns-ipv6 = {
          description = "CloudFlare Dynamic DNS Client (IPv6)";
          after = ["network-online.target"];
          wants = ["network-online.target"];
          startAt = "*:0/5";
          # `environment` quotes the value; the domains are separated by spaces
          environment.CLOUDFLARE_DOMAINS = lib.concatStringsSep " " caddyDomains;
          serviceConfig = {
            Type = "simple";
            DynamicUser = true;
            StateDirectory = "cloudflare-dyndns-ipv6";
            LoadCredential = ["apiToken:${config.sops.secrets."cloudflare-ddns-token".path}"];
            ExecStart = "${pkgs.cloudflare-dyndns}/bin/cloudflare-dyndns --api-token-file \${CREDENTIALS_DIRECTORY}/apiToken --cache-file /var/lib/cloudflare-dyndns-ipv6/ip.cache -no-4 -6";
          };
        };
      })
      {
        systemd.services.caddy = {
          after =
            ["cloudflare-dyndns.service"]
            ++ map (name: "docker-compose-${name}.service") (lib.attrNames proxiedStacks);
          wants = ["cloudflare-dyndns.service"];
        };
      }
    ]
  )
