# Swap on the extra virtio disk with serial "swap" that libvirt-vm.nix gives
# a guest with `swapSize` set. Random encryption: the disk is formatted as
# swap with a fresh key on every boot, so it needs no manual mkswap and
# nothing swapped out survives a reboot. Discards hand freed pages back to
# the host's sparse zvol. Lower priority than zram (zram-swap.nix), the same
# as the default of disk swap.
#
# The disk only appears after the host was deployed with `swapSize` and the
# VM was stopped and started again (a reboot from inside keeps the old
# domain). Until then nothing fails: the swap is `nofail`, so boot is not
# ordered after it, and the mkswap service of the random encryption only
# runs once the disk exists; without it, its job and the swap's give up in
# the background after systemd's default device timeout (90s) as
# "dependency failed", not as failed units. zram still provides swap
# meanwhile. No shorter timeout: it would apply to the /dev/mapper device,
# which only appears after cryptsetup and mkswap, and on a slow boot would
# silently leave the guest without disk swap.
{
  lib,
  utils,
  ...
}: let
  device = "/dev/disk/by-id/virtio-swap";
  deviceUnit = "${utils.escapeSystemdPath device}.device";
  # As nixos/modules/config/swap.nix names it (swapDevices.*.deviceName)
  mkswapService = "mkswap-${lib.replaceStrings ["\\"] [""] (utils.escapeSystemdPath device)}";
in {
  swapDevices = [
    {
      inherit device;
      randomEncryption = {
        enable = true;
        allowDiscards = true;
      };
      discardPolicy = "both";
      options = ["nofail"];
    }
  ];

  systemd.services.${mkswapService} = {
    bindsTo = [deviceUnit];
    after = [deviceUnit];
  };
}
