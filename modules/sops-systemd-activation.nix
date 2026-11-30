# sops-nix installs the regular secrets from the sops-install-secrets
# systemd unit instead of the setupSecrets activation script. In that mode
# it restarts the units listed in restartUnits/reloadUnits itself with
# systemctl. The activation-script path asks switch-to-configuration for
# that through /run/nixos/activation-{restart,reload}-list, which NixOS
# 26.05 deprecates ("restarting or reloading systemd units from the
# activation script is deprecated") and 26.11 removes.
#
# The restarts run as `systemctl --no-block try-restart`: the switch does
# not wait for them and does not fail if one fails, and a unit that is not
# running stays stopped. Check `systemctl --failed` after changing secrets.
#
# Secrets with neededForUsers are not affected: sops-nix keeps installing
# them from the setupSecretsForUsers activation script unless systemd-sysusers
# or userborn manage the users. So they must not set restartUnits or
# reloadUnits, or the deprecated list files come back.
#
# There is no setupSecrets activation script in this mode: anything that
# needs the regular secrets is a systemd unit ordered after
# sops-install-secrets.service (see wireguard-home.nix), not an activation
# script with deps = ["setupSecrets"].
{
  sops.useSystemdActivation = true;
}
