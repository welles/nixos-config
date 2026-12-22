# libvirt/KVM
#
# libvirtd with QEMU (unprivileged) and virtiofsd for shared directories.
# Guests are not started by libvirt itself but by their own services (see
# libvirt-vm.nix), and shut down (instead of suspended to disk) when the host
# goes down. The user may use virsh and virt-manager (qemu+ssh://) without
# root.
{
  config,
  lib,
  pkgs,
  user,
  persistRoot,
  ...
}: {
  virtualisation.libvirtd = {
    enable = true;
    qemu = {
      runAsRoot = false;
      # virtiofsd for <filesystem> devices of the domains
      vhostUserPackages = [pkgs.virtiofsd];
    };
    onBoot = "ignore";
    onShutdown = "shutdown";
  };

  users.users.${user}.extraGroups = ["libvirtd"];

  # libvirt's tap devices of bridged guests
  networking.networkmanager.unmanaged = ["interface-name:vnet*"];

  # systemd cannot create its key where impermanence has put a link to a
  # file that does not exist yet, and libvirtd does not start without it. So
  # on the first boot create the key, copy it to the persist dataset and bind
  # it like impermanence does on every later boot.
  systemd.services.libvirt-credential-secret = lib.mkIf (persistRoot != null) {
    description = "Create systemd's credential key on the persist dataset";
    requiredBy = ["virt-secret-init-encryption.service" "libvirtd.service"];
    before = ["virt-secret-init-encryption.service" "libvirtd.service"];
    path = [config.systemd.package pkgs.util-linux];
    serviceConfig = {
      Type = "oneshot";
      RemainAfterExit = true;
    };
    script = ''
      secret=/var/lib/systemd/credential.secret
      persisted=${persistRoot}$secret
      if [ ! -s "$persisted" ]; then
        if [ -L "$secret" ]; then
          rm "$secret"
        fi
        systemd-creds setup
        mkdir -p "$(dirname "$persisted")"
        cp --preserve=mode,ownership "$secret" "$persisted.new"
        mv "$persisted.new" "$persisted"
        mount --bind "$persisted" "$secret"
      fi
    '';
  };

  environment.persistence = lib.mkIf (persistRoot != null) {
    ${persistRoot} = {
      # NVRAM (EFI variables) of the guests and libvirt's own state
      directories = ["/var/lib/libvirt"];
      # systemd's host key for encrypted credentials: libvirtd loads its
      # secrets-encryption-key (in /var/lib/libvirt/secrets) with
      # LoadCredentialEncrypted, which fails once the key it was encrypted
      # with is gone. Created by libvirt-credential-secret.service above.
      files = ["/var/lib/systemd/credential.secret"];
    };
  };
}
