# sops-nix installs the regular secrets from the sops-install-secrets
# systemd unit instead of the setupSecrets activation script. In that mode
# it restarts the units listed in restartUnits/reloadUnits itself with
# systemctl. The activation-script path asks switch-to-configuration for
# that through /run/nixos/activation-{restart,reload}-list, which NixOS
# 26.05 deprecates ("restarting or reloading systemd units from the
# activation script is deprecated") and 26.11 removes.
#
# Secrets with neededForUsers are not affected: sops-nix keeps installing
# them from the setupSecretsForUsers activation script unless systemd-sysusers
# or userborn manage the users.
#
# Activation scripts can no longer depend on "setupSecrets" (it no longer
# exists), so a host with such a script (e.g. wireguard-home.nix) needs it
# moved to a systemd unit ordered after sops-install-secrets.service first.
{
  sops.useSystemdActivation = true;
}
