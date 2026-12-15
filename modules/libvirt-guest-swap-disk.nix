# Swap on the extra virtio disk with serial "swap" that libvirt-vm.nix gives
# a guest with `swapSize` set. Random encryption: the disk is formatted as
# swap with a fresh key on every boot, so it needs no manual mkswap and
# nothing swapped out survives a reboot. Discards hand freed pages back to
# the host's sparse zvol. Lower priority than zram (zram-swap.nix), the same
# as the default of disk swap.
#
# The disk only appears after the host was deployed with `swapSize` and the
# VM was stopped and started again (a reboot from inside keeps the old
# domain). Until then nothing waits for it or fails: the swap is `nofail`,
# and the mkswap service of the random encryption only runs once the disk
# exists (otherwise "dependency failed", not a failed unit). zram still
# provides swap meanwhile.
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
      options = ["nofail" "x-systemd.device-timeout=5s"];
    }
  ];

  systemd.services.${mkswapService} = {
    bindsTo = [deviceUnit];
    after = [deviceUnit];
  };
}
