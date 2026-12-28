# Windows 11 gaming VM with the NVIDIA GPU passed through
#
# For games whose anti-cheat does not run under Wine/Proton (RedM/FiveM).
# Windows gets the real NVIDIA GPU (VFIO), its picture comes back into a
# window on the Linux desktop through Looking Glass, together with sound,
# keyboard and mouse (SPICE).
#
# The host needs a second GPU (usually the CPU's integrated one) that drives
# the desktop, virtualization and IOMMU enabled in the firmware (VT-x/SVM,
# VT-d/AMD-Vi), and a monitor or HDMI/DisplayPort dummy plug on the NVIDIA
# GPU, which otherwise renders no picture Looking Glass could capture. Hosts
# without a second GPU: see "Only one GPU" below.
#
# `windows-gaming` (also in the menu):
#   windows-gaming         start the VM, or reconnect to the running one
#   windows-gaming setup   the same with an emulated screen and the
#                          installation media, for installing Windows
#   windows-gaming stop    shut Windows down
#
# The GPU changes hands while the desktop runs: a libvirt hook makes KWin
# release it and unloads the NVIDIA driver before the VM starts, and loads
# the driver again after the VM has stopped. A driver in use is never forced
# out: if a program still uses the GPU, the VM does not start and the error
# names the program. While the VM runs, Linux has no NVIDIA GPU, monitors on
# its outputs are off and the computer does not suspend.
#
# Only one GPU (`onlyGpu = true`): Linux and Windows take turns. Starting the
# VM asks for confirmation, then ends the desktop session WITH ALL ITS
# PROGRAMS and gives Windows the GPU with its monitors and the USB devices in
# `usbDevices` (keyboard, mouse, headset). Shutting Windows down brings the
# login screen back. Looking Glass and SPICE are not used, and there is no
# setup window: the installation appears on the monitors.
#   - Linux keeps running without a screen: network, containers, services.
#   - If the VM does not start, the login screen returns; the reason is in
#     `journalctl -b -u 'windows-gaming@*'`.
#   - If Windows hangs or the screen stays black, press the computer's power
#     button briefly: Linux shuts down in an orderly way, but waits up to
#     five minutes for Windows.
#
# First installation (with onlyGpu, skip the Looking Glass parts; in step 3
# install the guest tools before the first normal start, for the network):
#   1. Download the Windows 11 ISO from Microsoft and copy it to
#      /var/lib/libvirt/images/windows-11.iso (readable for everyone).
#   2. `windows-gaming setup`. No disk is shown at first: "Load driver",
#      virtio-win CD, viostor\w11\amd64.
#   3. In Windows, run virtio-win-guest-tools.exe from the virtio-win CD
#      (network, input), then install NVIDIA's driver and the Looking Glass
#      host in the version of the client (looking-glass-client.version).
#   4. In Windows, set the resolution of the Linux screen (Settings, Display).
#      A dummy plug offers only the modes it knows; others, such as
#      ultrawide ones, need a custom resolution in the NVIDIA control panel.
#      Games need the same resolution: RDR2 and RedM pick a 16:9 one, which
#      leaves borders and moves the mouse pointer away from where it clicks.
#   5. With laptopGpu, Windows takes itself for a laptop, whose power button
#      does not shut down. `windows-gaming stop` needs, in PowerShell:
#        powercfg /setacvalueindex SCHEME_CURRENT SUB_BUTTONS PBUTTONACTION 3
#        powercfg /setdcvalueindex SCHEME_CURRENT SUB_BUTTONS PBUTTONACTION 3
#        powercfg /setactive SCHEME_CURRENT
#      "NVIDIA Platform Controllers and Framework" keeps failing in the device
#      manager, it needs the firmware of a real laptop.
#   6. Shut Windows down; from now on `windows-gaming`.
#
# With NVIDIA's driver installed, Windows may use only the GPU's screen. The
# setup window then stays on the boot logo although Windows runs: connect with
# `windows-gaming` as well.
#
# In the Looking Glass window, F12 captures and releases the mouse; F12 held
# down shows the other shortcuts.
#
# The VM does not hide from the guest that it is one. RedM and its anti-cheat
# accept that (tested 2026-12-22).
#
# Per host (`windowsGamingVm`):
#   gpuPciAddresses  every function of the GPU's IOMMU group, except bridges
#                    (e.g. ["0000:01:00.0" "0000:01:00.1"])
#   memoryGiB        memory of the VM
#   diskSize         size of the sparse zvol <pool>/vms/windows-gaming
#   cpus             host CPUs the VM's CPUs are pinned to, one each; with
#                    threadsPerCore = 2 list both threads of a core in a row
#   threadsPerCore   1, or 2 if `cpus` are SMT siblings
#   emulatorCpus     host CPUs for QEMU itself (e.g. "8-19")
#   cpuFeatures      extra CPU features; ["topoext"] on AMD with SMT
#   laptopGpu        whether the GPU is a laptop GPU, whose Windows driver
#                    needs a battery (battery.asl)
#   onlyGpu          whether the desktop runs on this GPU as well
#   usbDevices       "vendor:product" IDs of USB devices Windows gets while it
#                    runs (needed with onlyGpu, otherwise usually [])
{
  config,
  lib,
  pkgs,
  user,
  pool,
  windowsGamingVm,
  ...
}: let
  vm = windowsGamingVm;
  name = "windows-gaming";
  zvol = "${pool}/vms/${name}";
  windowsIso = "/var/lib/libvirt/images/windows-11.iso";
  spicePort = 5930;
  # Enough for 4K in SDR (width * height * 4 * 2 + 10 MiB, next power of two)
  sharedMemoryMiB = 128;

  lookingGlassClient = pkgs.looking-glass-client.overrideAttrs (old: {
    # B7 starts fullscreen with the size of a small window and KWin keeps it
    patches = (old.patches or []) ++ [./looking-glass-fullscreen.patch];
  });

  batteryTable = pkgs.runCommand "battery.aml" {nativeBuildInputs = [pkgs.acpica-tools];} ''
    iasl -p battery ${./battery.asl}
    mv battery.aml $out
  '';

  # "0000:01:00.0" -> <address .../>
  hostdev = address: let
    parts = builtins.match "([0-9a-f]{4}):([0-9a-f]{2}):([0-9a-f]{2})\\.([0-7])" address;
    part = builtins.elemAt parts;
  in ''
    <hostdev mode='subsystem' type='pci' managed='yes'>
      <source>
        <address domain='0x${part 0}' bus='0x${part 1}' slot='0x${part 2}' function='0x${part 3}'/>
      </source>
    </hostdev>
  '';

  cdrom = target: order: file: ''
    <disk type='file' device='cdrom'>
      <driver name='qemu' type='raw'/>
      <source file='${file}'>
        <seclabel model='dac' relabel='no'/>
      </source>
      <target dev='${target}' bus='sata'/>
      <readonly/>
      ${lib.optionalString (order != null) "<boot order='${toString order}'/>"}
    </disk>
  '';

  # "046d:c548" -> <hostdev>; an unplugged device does not stop the VM
  usbHostdev = id: let
    parts = lib.splitString ":" id;
  in ''
    <hostdev mode='subsystem' type='usb' managed='yes'>
      <source startupPolicy='optional'>
        <vendor id='0x${builtins.elemAt parts 0}'/>
        <product id='0x${builtins.elemAt parts 1}'/>
      </source>
    </hostdev>
  '';

  # Picture, sound, keyboard and mouse in a window of the Linux desktop
  windowDevices = setup: ''
    <graphics type='spice' port='${toString spicePort}' autoport='no' listen='127.0.0.1'>
      <listen type='address' address='127.0.0.1'/>
      <image compression='off'/>
    </graphics>
    <channel type='spicevmc'>
      <target type='virtio' name='com.redhat.spice.0'/>
    </channel>
    <sound model='ich9'>
      <audio id='1'/>
    </sound>
    <audio id='1' type='spice'/>
    <!-- Without an emulated screen the GPU's is the only one. Its fixed
         slot keeps the other devices where they are in both variants;
         otherwise Windows takes them for new hardware. -->
    <video>
      ${
      if setup
      then "<model type='vga'/><address type='pci' domain='0x0000' bus='0x00' slot='0x10' function='0x0'/>"
      else "<model type='none'/>"
    }
    </video>
    ${
      # No driver for virtio input before the guest tools are installed
      # The mouse stays on USB: with the virtio one, almost two of three clicks
      # never arrived in a busy game (measured on the host and in the game)
      if setup
      then "<input type='tablet' bus='usb'/>"
      else "<input type='mouse' bus='usb'/><input type='keyboard' bus='virtio'/>"
    }
  '';

  # The GPU's own monitors and the real USB devices
  directDevices = ''
    <controller type='usb' model='qemu-xhci' ports='15'/>
    <video><model type='none'/></video>
  '';

  lookingGlassMemory = ''
    <qemu:commandline>
      <qemu:arg value='-device'/>
      <qemu:arg value="{'driver':'ivshmem-plain','id':'shmem0','memdev':'looking-glass','bus':'pcie.0','addr':'0x11'}"/>
      <qemu:arg value='-object'/>
      <qemu:arg value="{'qom-type':'memory-backend-file','id':'looking-glass','mem-path':'/dev/kvmfr0','size':${toString (sharedMemoryMiB * 1024 * 1024)},'share':true}"/>
    </qemu:commandline>
  '';

  # Both variants are the same domain (name, UUID, EFI variables, TPM)
  domainXml = setup:
    pkgs.writeText "${name}${lib.optionalString setup "-setup"}.xml" ''
      <domain type='kvm' xmlns:qemu='http://libvirt.org/schemas/domain/qemu/1.0'>
        <name>${name}</name>
        <uuid>0b0f8d5e-5a3c-4a52-9c1c-7f2d6f3f1a11</uuid>
        <memory unit='GiB'>${toString vm.memoryGiB}</memory>
        <vcpu placement='static'>${toString (builtins.length vm.cpus)}</vcpu>
        <iothreads>1</iothreads>
        <cputune>
          ${lib.concatImapStringsSep "\n    " (i: cpu: "<vcpupin vcpu='${toString (i - 1)}' cpuset='${toString cpu}'/>") vm.cpus}
          <emulatorpin cpuset='${vm.emulatorCpus}'/>
          <iothreadpin iothread='1' cpuset='${vm.emulatorCpus}'/>
        </cputune>
        <os firmware='efi'>
          <type arch='x86_64' machine='q35'>hvm</type>
          <!-- Windows 11 requires firmware capable of Secure Boot -->
          <firmware>
            <feature enabled='yes' name='secure-boot'/>
            <feature enabled='no' name='enrolled-keys'/>
          </firmware>
          ${lib.optionalString vm.laptopGpu "<acpi><table type='raw'>${batteryTable}</table></acpi>"}
        </os>
        <features>
          <acpi/>
          <apic/>
          <hyperv mode='custom'>
            <relaxed state='on'/>
            <vapic state='on'/>
            <spinlocks state='on' retries='8191'/>
            <vpindex state='on'/>
            <runtime state='on'/>
            <synic state='on'/>
            <stimer state='on'/>
            <frequencies state='on'/>
          </hyperv>
          <smm state='on'/>
        </features>
        <cpu mode='host-passthrough' check='none' migratable='off'>
          <topology sockets='1' dies='1' cores='${toString (builtins.length vm.cpus / vm.threadsPerCore)}' threads='${toString vm.threadsPerCore}'/>
          <!-- The firmware puts large device memory at the top of the guest's
               address space, but the IOMMU may reach fewer bits than the CPU
               reports (Arrow Lake: 41 of 42). QEMU then aborts when it maps
               Looking Glass' memory for the GPU. 39 bits (512 GiB) are
               enough and reachable everywhere. -->
          <maxphysaddr mode='passthrough' limit='39'/>
          ${lib.concatMapStringsSep "\n    " (feature: "<feature policy='require' name='${feature}'/>") vm.cpuFeatures}
        </cpu>
        <clock offset='localtime'>
          <timer name='rtc' tickpolicy='catchup'/>
          <timer name='pit' tickpolicy='delay'/>
          <timer name='hpet' present='no'/>
          <timer name='hypervclock' present='yes'/>
        </clock>
        <on_poweroff>destroy</on_poweroff>
        <on_reboot>restart</on_reboot>
        <on_crash>destroy</on_crash>
        <pm>
          <suspend-to-mem enabled='no'/>
          <suspend-to-disk enabled='no'/>
        </pm>
        <devices>
          <emulator>/run/libvirt/nix-emulators/qemu-system-x86_64</emulator>
          <disk type='block' device='disk'>
            <driver name='qemu' type='raw' cache='none' io='native' discard='unmap' iothread='1'/>
            <source dev='/dev/zvol/${zvol}'/>
            <target dev='vda' bus='virtio'/>
            <boot order='${
        if setup
        then "2"
        else "1"
      }'/>
          </disk>
          ${lib.optionalString setup (cdrom "sda" 1 windowsIso + cdrom "sdb" null pkgs.virtio-win.src)}
          ${lib.concatMapStrings hostdev vm.gpuPciAddresses}
          <!-- QEMU's own NAT: independent of the host's firewall and bridges -->
          <interface type='user'>
            <mac address='52:54:00:c9:00:0b'/>
            <model type='virtio'/>
          </interface>
          <tpm model='tpm-crb'>
            <backend type='emulator' version='2.0'/>
          </tpm>
          ${
        if vm.onlyGpu
        then directDevices
        else windowDevices setup
      }
          ${lib.concatMapStrings usbHostdev vm.usbDevices}
          <!-- Ballooning stalls guests with passed-through devices -->
          <memballoon model='none'/>
        </devices>
        ${lib.optionalString (!vm.onlyGpu) lookingGlassMemory}
      </domain>
    '';

  # Runs as root in libvirtd; its stderr ends up in the error of `virsh start`
  gpuHook = pkgs.writeShellApplication {
    name = "${name}-gpu-hook";
    runtimeInputs = [pkgs.coreutils pkgs.gawk pkgs.gnugrep pkgs.kmod pkgs.lsof config.systemd.package];
    text = ''
      [[ "$1" == ${name} ]] || exit 0

      devices=(${lib.concatStringsSep " " vm.gpuPciAddresses})
      gpu="/sys/bus/pci/devices/''${devices[0]}"
      # Services that keep the driver in use, stopped while the VM runs
      services=(nvidia-powerd nvidia-persistenced nvidia-power-brake-clock-cap)
      stopped=/run/${name}-stopped-services
      only_gpu=${lib.boolToString vm.onlyGpu}
      inhibitor=${name}-inhibit-sleep

      # Tells KWin (udev events) that the GPU's DRM device is gone or back. It
      # manages the display (card) and the render node separately.
      announce() {
        local node nodes=("$gpu"/drm/renderD* "$gpu"/drm/card*)
        for node in "''${nodes[@]}"; do
          [[ -e "$node/uevent" ]] && echo "$1" >"$node/uevent"
        done
        udevadm settle --timeout=5 || true
      }

      # The text console draws on the GPU and keeps its driver in use
      console() {
        local vt
        for vt in /sys/class/vtconsole/vtcon*; do
          if grep -q "frame buffer" "$vt/name"; then
            echo "$1" >"$vt/bind" || true
          fi
        done
      }

      # Ends the desktop session with all its programs
      end_desktop() {
        local uid
        uid="$(id -u ${user})"
        # The login manager first, it would show a new login screen
        systemctl stop display-manager.service || true
        loginctl terminate-seat seat0 || true
        systemctl stop "user@$uid.service" || true
      }

      restore() {
        systemctl stop "$inhibitor" 2>/dev/null || true
        # libvirt hands the GPU back around the time this runs
        for _ in {1..20}; do
          [[ "$(readlink "$gpu/driver")" == */vfio-pci ]] || break
          sleep 0.5
        done
        if [[ -d /sys/module/nvidia_drm ]]; then
          "$only_gpu" || announce add
        else
          modprobe nvidia_drm
        fi
        modprobe nvidia_uvm || true
        if [[ -f "$stopped" ]]; then
          local service
          while read -r service; do
            systemctl start --no-block "$service" || true
          done <"$stopped"
          rm -f "$stopped"
        fi
        if "$only_gpu"; then
          console 1
          systemctl start --no-block display-manager.service || true
        fi
      }

      release_gpu() {
        local service
        : >"$stopped"
        for service in "''${services[@]}"; do
          if systemctl is-active --quiet "$service"; then
            echo "$service" >>"$stopped"
            systemctl stop "$service"
          fi
        done

        if "$only_gpu"; then
          end_desktop
          console 0
        fi

        [[ -d /sys/module/nvidia ]] || return 0
        local nodes=() node
        for node in /dev/nvidia* "$gpu"/drm/card* "$gpu"/drm/renderD*; do
          node="''${node/#"$gpu"\/drm//dev/dri}"
          [[ -c "$node" ]] && nodes+=("$node")
        done
        "$only_gpu" || announce remove
        # modprobe -r refuses modules in use, so nothing can crash here
        for _ in {1..20}; do
          modprobe -r nvidia_drm nvidia_uvm nvidia_modeset nvidia 2>/dev/null || true
          [[ -d /sys/module/nvidia ]] || return 0
          sleep 0.5
        done
        local users
        users="$(lsof -w "''${nodes[@]}" 2>/dev/null |
          awk 'NR > 1 {id = $1 " (" $2; sub("/dev/", "", $NF); if (!seen[id, $NF]++) files[id] = files[id] " " $NF}
            END {for (id in files) {printf "%s%s:%s)", sep, id, files[id]; sep = ", "}}')" || true
        echo "The NVIDIA GPU is still in use by: ''${users:-unknown}" >&2
        return 1
      }

      case "$2/$3" in
        prepare/begin)
          if ! release_gpu; then
            restore
            exit 1
          fi
          systemd-run --quiet --collect --unit="$inhibitor" \
            systemd-inhibit --what=sleep --who="Windows gaming VM" \
            --why="The VM uses the GPU" ${pkgs.coreutils}/bin/sleep infinity || true
          ;;
        release/end)
          restore
          ;;
      esac
    '';
  };

  launcher = pkgs.writeShellApplication {
    inherit name;
    runtimeInputs = [
      config.virtualisation.libvirtd.package
      pkgs.coreutils
      pkgs.libnotify
      lookingGlassClient
      pkgs.virt-viewer
    ];
    text = ''
      export LIBVIRT_DEFAULT_URI=qemu:///system

      fail() {
        echo "${name}: $1" >&2
        notify-send --app-name="Windows Gaming" --urgency=critical "Windows Gaming" "$1" 2>/dev/null || true
        exit 1
      }

      state() {
        LC_ALL=C virsh domstate ${name} 2>/dev/null || true
      }

      start() {
        [[ -c /dev/kvmfr0 ]] || fail "/dev/kvmfr0 is missing. Reboot once after installing the module."
        local output
        output="$(virsh define "$1" 2>&1)" || fail "$output"
        if ! output="$(virsh start ${name} "''${@:2}" 2>&1)"; then
          # libvirt puts the whole environment of the hook in front of it
          fail "''${output##*unexpected exit status 1: }"
        fi
      }

      case "''${1:-play}" in
        play)
          case "$(state)" in
            running) ;;
            "" | "shut off" | crashed) start ${domainXml false} ;;
            *) fail "The VM is $(state)." ;;
          esac
          exec looking-glass-client \
            app:shmFile=/dev/kvmfr0 \
            spice:host=127.0.0.1 spice:port=${toString spicePort} \
            win:title="Windows Gaming" win:fullScreen=yes \
            input:escapeKey=KEY_F12 input:rawMouse=yes
          ;;
        setup)
          [[ "$(state)" != running ]] || fail "The VM is already running. Shut it down first."
          [[ -r ${windowsIso} ]] || fail "The Windows ISO is missing: ${windowsIso}"
          # Paused until the window is open: the CD waits only a few seconds
          # for a key press
          start ${domainXml true} --paused
          virt-viewer --attach ${name} &
          sleep 3
          virsh resume ${name} >/dev/null
          wait
          ;;
        stop)
          virsh shutdown ${name}
          ;;
        *)
          echo "Usage: ${name} [play|setup|stop]" >&2
          exit 2
          ;;
      esac
    '';
  };

  # With only one GPU: runs in windows-gaming@.service, because starting the VM
  # ends the desktop session it was started from
  starter = pkgs.writeShellApplication {
    name = "${name}-start";
    runtimeInputs = [config.virtualisation.libvirtd.package];
    text = ''
      export LIBVIRT_DEFAULT_URI=qemu:///system
      case "$1" in
        play) xml=${domainXml false} ;;
        setup) xml=${domainXml true} ;;
        *) exit 2 ;;
      esac
      virsh define "$xml"
      virsh start ${name}
    '';
  };

  onlyGpuLauncher = pkgs.writeShellApplication {
    inherit name;
    runtimeInputs = [
      config.systemd.package
      config.virtualisation.libvirtd.package
      pkgs.coreutils
      pkgs.kdePackages.kdialog
    ];
    text = ''
      export LIBVIRT_DEFAULT_URI=qemu:///system

      fail() {
        echo "${name}: $1" >&2
        kdialog --title "Windows Gaming" --error "$1" 2>/dev/null || true
        exit 1
      }

      mode="''${1:-play}"
      case "$mode" in
        play) ;;
        setup) [[ -r ${windowsIso} ]] || fail "The Windows ISO is missing: ${windowsIso}" ;;
        stop) exec virsh shutdown ${name} ;;
        *)
          echo "Usage: ${name} [play|setup|stop]" >&2
          exit 2
          ;;
      esac

      # Everything that can be checked while there still is a desktop
      [[ -c /dev/kvm ]] || fail "Virtualization is disabled in the firmware."
      [[ -b /dev/zvol/${zvol} ]] || fail "The disk of the VM is missing: ${zvol}"
      state="$(LC_ALL=C virsh domstate ${name} 2>/dev/null || true)"
      case "$state" in
        "" | "shut off" | crashed) ;;
        *) fail "The VM is $state." ;;
      esac

      kdialog --title "Windows Gaming" --warningcontinuecancel \
        "Windows takes over the screen. This ends your session: all open programs are closed and unsaved work is lost." \
        --continue-label "Start Windows" || exit 0
      systemctl start --no-block "${name}@$mode.service" ||
        fail "The VM could not be started."
    '';
  };

  desktopItem = pkgs.makeDesktopItem {
    inherit name;
    desktopName = "Windows Gaming";
    comment = "Windows VM on the NVIDIA GPU";
    exec = name;
    icon = name;
    categories = ["Game"];
    keywords = ["VM" "RedM"];
  };

  icon = pkgs.runCommand "${name}-icon" {} ''
    install -Dm444 ${./icon.svg} $out/share/icons/hicolor/scalable/apps/${name}.svg
  '';
in {
  imports = [../libvirtd.nix];

  assertions = [
    {
      assertion = lib.mod (builtins.length vm.cpus) vm.threadsPerCore == 0;
      message = "windowsGamingVm.cpus must hold every thread of each core.";
    }
    {
      assertion = vm.onlyGpu -> vm.usbDevices != [];
      message = "windowsGamingVm.onlyGpu needs a keyboard and a mouse in usbDevices.";
    }
  ];

  environment.systemPackages = [
    (
      if vm.onlyGpu
      then onlyGpuLauncher
      else launcher
    )
    desktopItem
    icon
  ];

  boot = {
    # Shared memory for the picture, as DMA buffer
    extraModulePackages = lib.mkIf (!vm.onlyGpu) [config.boot.kernelPackages.kvmfr];
    kernelModules = lib.optional (!vm.onlyGpu) "kvmfr" ++ ["vfio-pci"];
    # disable_idle_d3: see CURRENT_WORKAROUNDS.md (RTX 50 stuck in D3cold)
    extraModprobeConfig = ''
      ${lib.optionalString (!vm.onlyGpu) "options kvmfr static_size_mb=${toString sharedMemoryMiB}"}
      options vfio-pci disable_idle_d3=1
    '';
  };

  services.udev.extraRules = lib.mkIf (!vm.onlyGpu) ''
    SUBSYSTEM=="kvmfr", OWNER="${user}", GROUP="qemu-libvirtd", MODE="0660"
  '';

  # A program that has loaded NVIDIA's EGL or Vulkan driver once keeps the
  # GPU open until it exits, even after closing everything properly. KWin
  # cannot exit while the desktop runs, so it only gets Mesa's drivers.
  # Programs KWin starts itself (global shortcuts) may inherit this.
  systemd.user.services.plasma-kwin_wayland = lib.mkIf (!vm.onlyGpu) {
    overrideStrategy = "asDropin";
    enableDefaultPath = false;
    environment = {
      __EGL_VENDOR_LIBRARY_FILENAMES = "/run/opengl-driver/share/glvnd/egl_vendor.d/50_mesa.json";
      VK_LOADER_DRIVERS_DISABLE = "nvidia_icd*";
    };
  };

  virtualisation.libvirtd = {
    qemu = {
      swtpm.enable = true;
      # NixOS' default (namespaces) and libvirt's default devices + kvmfr0
      verbatimConfig = ''
        namespaces = []
        cgroup_device_acl = [
          "/dev/null", "/dev/full", "/dev/zero",
          "/dev/random", "/dev/urandom",
          "/dev/ptmx", "/dev/kvm",
          "/dev/userfaultfd"${lib.optionalString (!vm.onlyGpu) '', "/dev/kvmfr0"''}
        ]
      '';
    };
    hooks.qemu.${name} = lib.getExe gpuHook;
  };

  # The user may start exactly these two services without a password
  security.polkit.extraConfig = lib.mkIf vm.onlyGpu ''
    polkit.addRule(function(action, subject) {
      if (action.id == "org.freedesktop.systemd1.manage-units" &&
          subject.user == "${user}" &&
          action.lookup("verb") == "start" &&
          (action.lookup("unit") == "${name}@play.service" ||
           action.lookup("unit") == "${name}@setup.service")) {
        return polkit.Result.YES;
      }
    });
  '';

  systemd = {
    services."${name}@" = lib.mkIf vm.onlyGpu {
      description = "Start the Windows gaming VM (%i)";
      after = ["libvirtd.service"];
      serviceConfig = {
        Type = "oneshot";
        ExecStart = "${lib.getExe starter} %i";
      };
    };
    tmpfiles.rules = ["d /var/lib/libvirt/images 0711 root root -"];
    services."${name}-disk" = {
      description = "Create the disk of the Windows gaming VM";
      wantedBy = ["multi-user.target"];
      after = ["zfs.target"];
      path = [config.boot.zfs.package];
      serviceConfig = {
        Type = "oneshot";
        RemainAfterExit = true;
      };
      script = ''
        if ! zfs list ${zvol} >/dev/null 2>&1; then
          zfs create -p -s -V ${vm.diskSize} -o volmode=dev -o com.sun:auto-snapshot=false ${zvol}
        fi
      '';
    };
  };
}
