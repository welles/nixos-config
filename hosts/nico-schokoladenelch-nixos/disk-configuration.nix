# Server Disk Layout (Disko)
#
# 6-disk ZFS setup managed declaratively by disko:
#
# "bucket" pool (SSD mirror / RAID1):
#   - WD Black SN850X 1TB + SK Hynix P41 1TB
#   - Datasets: root (ephemeral), nix, persist, apps, docker
#   - Each SSD has its own ESP (mirrored boot) and 32GB swap
#
# "tank" pool (HDD RAIDZ1 / ~48TB raw, ~32TB usable):
#   - 4x Toshiba MG08 16TB enterprise drives
#   - Datasets: movies, shows, music, ark_server_backups
{
  disko.devices = {
    disk = {
      # -----------------------------------------------------------------------
      # THE SSD MIRROR (OS, Apps, Docker, Persistence)
      # -----------------------------------------------------------------------
      ssd1 = {
        type = "disk";
        device = "/dev/disk/by-id/nvme-WD_BLACK_SN850X_HS_1000GB_24051E800825";
        content = {
          type = "gpt";
          partitions = {
            # Primary Boot Partition
            ESP = {
              size = "1G";
              type = "EF00";
              content = {
                type = "filesystem";
                format = "vfat";
                mountpoint = "/boot";
                mountOptions = ["umask=0077"];
              };
            };
            # Swap Partition
            swap = {
              size = "32G";
              content = {
                type = "swap";
                discardPolicy = "both";
                resumeDevice = true;
              };
            };
            # ZFS Mirror Part 1
            zfs = {
              size = "100%";
              content = {
                type = "zfs";
                pool = "bucket";
              };
            };
          };
        };
      };

      ssd2 = {
        type = "disk";
        device = "/dev/disk/by-id/nvme-SKHynix_HFS001TEM4X182N_5ME4N00541020650D";
        content = {
          type = "gpt";
          partitions = {
            # Fallback Boot Partition
            ESP = {
              size = "1G";
              type = "EF00";
              content = {
                type = "filesystem";
                format = "vfat";
                mountpoint = "/boot-fallback";
                mountOptions = ["umask=0077"];
              };
            };
            # Swap Partition
            swap = {
              size = "32G";
              content = {
                type = "swap";
                discardPolicy = "both";
                resumeDevice = false;
              };
            };
            # ZFS Mirror Part 2
            zfs = {
              size = "100%";
              content = {
                type = "zfs";
                pool = "bucket";
              };
            };
          };
        };
      };

      # -----------------------------------------------------------------------
      # THE HDD ARRAY (Mass Storage)
      # -----------------------------------------------------------------------
      hdd1 = {
        type = "disk";
        device = "/dev/disk/by-id/ata-TOSHIBA_MG08ACA16TE_44S0A028FVGG";
        content = {
          type = "gpt";
          partitions = {
            zfs = {
              size = "100%";
              content = {
                type = "zfs";
                pool = "tank";
              };
            };
          };
        };
      };
      hdd2 = {
        type = "disk";
        device = "/dev/disk/by-id/ata-TOSHIBA_MG08ACA16TE_44S0A02LFVGG";
        content = {
          type = "gpt";
          partitions = {
            zfs = {
              size = "100%";
              content = {
                type = "zfs";
                pool = "tank";
              };
            };
          };
        };
      };
      hdd3 = {
        type = "disk";
        device = "/dev/disk/by-id/ata-TOSHIBA_MG08ACA16TE_44S0A0DFFVGG";
        content = {
          type = "gpt";
          partitions = {
            zfs = {
              size = "100%";
              content = {
                type = "zfs";
                pool = "tank";
              };
            };
          };
        };
      };
      hdd4 = {
        type = "disk";
        device = "/dev/disk/by-id/ata-TOSHIBA_MG08ACA16TE_44S0A0NQFVGG";
        content = {
          type = "gpt";
          partitions = {
            zfs = {
              size = "100%";
              content = {
                type = "zfs";
                pool = "tank";
              };
            };
          };
        };
      };
    };

    # -----------------------------------------------------------------------
    # ZFS POOL DEFINITIONS
    # -----------------------------------------------------------------------
    zpool = {
      # --- The SSD Pool ---
      bucket = {
        type = "zpool";
        mode = "mirror"; # Creates the RAID 1
        options = {
          ashift = "12";
          autotrim = "on"; # Critical for SSD longevity
        };
        rootFsOptions = {
          compression = "lz4";
          acltype = "posixacl";
          xattr = "sa";
          "com.sun:auto-snapshot" = "false"; # Disable global snapshots
          mountpoint = "none";
          canmount = "off";
        };

        datasets = {
          # The Ephemeral Root (Wiped on boot)
          "root" = {
            type = "zfs_fs";
            mountpoint = "/";
            options.mountpoint = "legacy";
          };
          # The Nix Store (Must persist)
          "nix" = {
            type = "zfs_fs";
            mountpoint = "/nix";
            options.mountpoint = "legacy";
          };
          # The Safe Haven (Your SSH keys and config)
          "persist" = {
            type = "zfs_fs";
            mountpoint = "/mnt/bucket/persist";
            options = {
              mountpoint = "legacy";
              "com.sun:auto-snapshot" = "true";
            };
          };
          # Your Docker Data
          "apps" = {
            type = "zfs_fs";
            mountpoint = "/mnt/bucket/apps";
            options = {
              mountpoint = "legacy";
              "com.sun:auto-snapshot" = "true";
            };
          };
          "jdownloader" = {
            type = "zfs_fs";
            mountpoint = "/mnt/bucket/jdownloader";
            options = {
              mountpoint = "legacy";
              "com.sun:auto-snapshot" = "true";
            };
          };
          "musicbrainz_picard" = {
            type = "zfs_fs";
            mountpoint = "/mnt/bucket/musicbrainz_picard";
            options = {
              mountpoint = "legacy";
              "com.sun:auto-snapshot" = "true";
            };
          };
          "music_manager" = {
            type = "zfs_fs";
            mountpoint = "/mnt/bucket/music_manager";
            options = {
              mountpoint = "legacy";
              "com.sun:auto-snapshot" = "true";
            };
          };
          "streamfab" = {
            type = "zfs_fs";
            mountpoint = "/mnt/bucket/streamfab";
            options = {
              mountpoint = "legacy";
              "com.sun:auto-snapshot" = "true";
            };
          };
          "musicfab" = {
            type = "zfs_fs";
            mountpoint = "/mnt/bucket/musicfab";
            options = {
              mountpoint = "legacy";
              "com.sun:auto-snapshot" = "true";
            };
          };
          "forgejo" = {
            type = "zfs_fs";
            mountpoint = "/mnt/bucket/forgejo";
            options = {
              mountpoint = "legacy";
              "com.sun:auto-snapshot" = "true";
            };
          };
          "windmill" = {
            type = "zfs_fs";
            mountpoint = "/mnt/bucket/windmill";
            options = {
              mountpoint = "legacy";
              "com.sun:auto-snapshot" = "true";
            };
          };
          "insurgency_sandstorm" = {
            type = "zfs_fs";
            mountpoint = "/mnt/bucket/insurgency_sandstorm";
            options = {
              mountpoint = "legacy";
              "com.sun:auto-snapshot" = "true";
            };
          };
          "audiobookshelf" = {
            type = "zfs_fs";
            mountpoint = "/mnt/bucket/audiobookshelf";
            options = {
              mountpoint = "legacy";
              "com.sun:auto-snapshot" = "true";
            };
          };
          "home_assistant" = {
            type = "zfs_fs";
            mountpoint = "/mnt/bucket/home_assistant";
            options = {
              mountpoint = "legacy";
              "com.sun:auto-snapshot" = "true";
            };
          };
          "ntfy" = {
            type = "zfs_fs";
            mountpoint = "/mnt/bucket/ntfy";
            options = {
              mountpoint = "legacy";
              "com.sun:auto-snapshot" = "true";
            };
          };
          "claude_remote_manager" = {
            type = "zfs_fs";
            mountpoint = "/mnt/bucket/claude_remote_manager";
            options = {
              mountpoint = "legacy";
              "com.sun:auto-snapshot" = "true";
            };
          };
          "notes" = {
            type = "zfs_fs";
            mountpoint = "/mnt/bucket/notes";
            options = {
              mountpoint = "legacy";
              "com.sun:auto-snapshot" = "true";
            };
          };
          "movie_stick" = {
            type = "zfs_fs";
            mountpoint = "/mnt/bucket/movie_stick";
            options = {
              mountpoint = "legacy";
              "com.sun:auto-snapshot" = "true";
            };
          };
          "arcane_codex" = {
            type = "zfs_fs";
            mountpoint = "/mnt/bucket/arcane_codex";
            options = {
              mountpoint = "legacy";
              "com.sun:auto-snapshot" = "true";
            };
          };
          "weight_tracker" = {
            type = "zfs_fs";
            mountpoint = "/mnt/bucket/weight_tracker";
            options = {
              mountpoint = "legacy";
              "com.sun:auto-snapshot" = "true";
            };
          };
          "finance_manager" = {
            type = "zfs_fs";
            mountpoint = "/mnt/bucket/finance_manager";
            options = {
              mountpoint = "legacy";
              "com.sun:auto-snapshot" = "true";
            };
          };
          "red_dead_server" = {
            type = "zfs_fs";
            mountpoint = "/mnt/bucket/red_dead_server";
            options = {
              mountpoint = "legacy";
              "com.sun:auto-snapshot" = "true";
            };
          };
          # Docker images, containers and volumes. Not snapshotted: images can
          # be pulled again, and snapshots kept deleted layers for months.
          "docker" = {
            type = "zfs_fs";
            mountpoint = "/var/lib/docker";
            options = {
              mountpoint = "legacy";
              "com.sun:auto-snapshot" = "false";
            };
          };
          # Disks of libvirt VMs (modules/libvirt-vm.nix); the zvols are
          # created sparse by libvirt-vm-<name>.service on an existing system
          "vms" = {
            type = "zfs_fs";
            options.mountpoint = "none";
          };
          "vms/nico-devbox-nixos" = {
            type = "zfs_volume";
            size = "256G";
            extraArgs = ["-s"];
            options = {
              volmode = "dev";
              "com.sun:auto-snapshot" = "false";
            };
          };
        };
      };

      # --- The HDD Pool ---
      tank = {
        type = "zpool";
        mode = "raidz1"; # 1 Parity Drive
        options = {
          ashift = "12";
        };
        rootFsOptions = {
          compression = "lz4";
          acltype = "posixacl";
          xattr = "sa";
          "com.sun:auto-snapshot" = "false";
          mountpoint = "none";
          canmount = "off";
        };

        datasets = {
          "movies" = {
            type = "zfs_fs";
            mountpoint = "/mnt/tank/movies";
            options = {
              mountpoint = "legacy";
              "com.sun:auto-snapshot" = "true";
            };
          };

          "shows" = {
            type = "zfs_fs";
            mountpoint = "/mnt/tank/shows";
            options = {
              mountpoint = "legacy";
              "com.sun:auto-snapshot" = "true";
            };
          };

          "music" = {
            type = "zfs_fs";
            mountpoint = "/mnt/tank/music";
            options = {
              mountpoint = "legacy";
              "com.sun:auto-snapshot" = "true";
            };
          };

          "music_v2" = {
            type = "zfs_fs";
            mountpoint = "/mnt/tank/music_v2";
            options = {
              mountpoint = "legacy";
              "com.sun:auto-snapshot" = "true";
            };
          };

          # Movie Stick's transcoded files: up to 500 GB that can be made
          # again, so not snapshotted
          "movie_stick" = {
            type = "zfs_fs";
            mountpoint = "/mnt/tank/movie_stick";
            options = {
              mountpoint = "legacy";
              "com.sun:auto-snapshot" = "false";
            };
          };

          "ark_server_backups" = {
            type = "zfs_fs";
            mountpoint = "/mnt/tank/ark_server_backups";
            options = {
              mountpoint = "legacy";
              "com.sun:auto-snapshot" = "true";
            };
          };

          "nextcloud" = {
            type = "zfs_fs";
            mountpoint = "/mnt/tank/nextcloud";
            options = {
              mountpoint = "legacy";
              "com.sun:auto-snapshot" = "true";
            };
          };

          "downloads" = {
            type = "zfs_fs";
            mountpoint = "/mnt/tank/downloads";
            options = {
              mountpoint = "legacy";
              "com.sun:auto-snapshot" = "true";
            };
          };
          "forgejo_lfs" = {
            type = "zfs_fs";
            mountpoint = "/mnt/tank/forgejo_lfs";
            options = {
              mountpoint = "legacy";
              "com.sun:auto-snapshot" = "true";
            };
          };
          "audiobooks" = {
            type = "zfs_fs";
            mountpoint = "/mnt/tank/audiobooks";
            options = {
              mountpoint = "legacy";
              "com.sun:auto-snapshot" = "true";
            };
          };
          "podcasts" = {
            type = "zfs_fs";
            mountpoint = "/mnt/tank/podcasts";
            options = {
              mountpoint = "legacy";
              "com.sun:auto-snapshot" = "true";
            };
          };
        };
      };
    };
  };

  # Mounted in the initrd, like the persist dataset.
  fileSystems."/mnt/bucket/apps".neededForBoot = true;
}
