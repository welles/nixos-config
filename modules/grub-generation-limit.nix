# Limits how many generations GRUB keeps on the boot partition
#
# GRUB copies the kernel and initrd of every generation to /boot. With the
# NVIDIA driver in the initrd (nvidia-early-kms.nix) that is about 180 MB per
# generation, so a 1 GB partition fills up after five. GRUB copies the new
# generation before it removes the old ones, so there must always be room for
# one more than the limit.
#
# Older generations stay in the Nix store until they are garbage collected;
# they are only missing from the boot menu.
_: {
  boot.loader.grub.configurationLimit = 3;
}
