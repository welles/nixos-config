# Compressed swap in RAM (zram, zstd) in front of any disk swap: memory-hungry
# builds (Gradle/Kotlin daemons, Android Studio) compress roughly 3:1, so
# half the RAM as zram holds about that much again before anything has to go
# to the slower disk swap, which stays as the fallback (lower priority).
_: {
  zramSwap = {
    enable = true;
    algorithm = "zstd";
    memoryPercent = 50;
    # Above disk swap partitions (priority -2 by default)
    priority = 100;
  };

  # Recommended for zram (kernel docs, Fedora/ChromeOS): swapping to RAM is
  # cheap, so swap anonymous pages early instead of dropping page cache, and
  # don't read ahead neighbouring pages, which only makes sense on disks.
  boot.kernel.sysctl = {
    "vm.swappiness" = 180;
    "vm.page-cluster" = 0;
  };
}
