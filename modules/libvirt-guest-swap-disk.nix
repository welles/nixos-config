# Swap on the extra virtio disk with serial "swap" that libvirt-vm.nix gives
# a guest with `swapSize` set. Random encryption: the disk is formatted as
# swap with a fresh key on every boot, so it needs no manual mkswap and
# nothing swapped out survives a reboot. Discards hand freed pages back to
# the host's sparse zvol. Lower priority than zram (zram-swap.nix), the same
# as the default of disk swap.
_: {
  swapDevices = [
    {
      device = "/dev/disk/by-id/virtio-swap";
      randomEncryption = {
        enable = true;
        allowDiscards = true;
      };
      discardPolicy = "both";
    }
  ];
}
