# Bare metal.
# - CPU: AMD APU with Radeon Vega 3 graphics (raven)
# - RAM: 16 GiB
# - Disk: 256 GB Intel 600p NVMe SSD, 128 GB Crucial M4 SATA SSD (ZFS log), 3x 4 TB WD Red HDD for ZFS (filesystems.nix)
# REF; https://github.com/Bert-Proesmans/nix/tree/main/flake/nixosConfigurations/buddy
{ config, lib, ... }:
{
  nixpkgs.hostPlatform = "x86_64-linux";

  boot.initrd.availableKernelModules = [
    "ahci"
    "nvme"
    "sd_mod"
    "usbhid"
    "xhci_pci"
    # WARN; Assumes the NIC is one of these common drivers. The initrd needs it to reach its tang peers. Check using;
    # lspci -k
    "e1000e"
    "igb"
    "r8169"
  ];
  # NOTE; (Nested) virtualization: kvm-intel or kvm-amd loads by itself, udev matches the vmx or svm flag of the CPU.
  # Listing both in boot.kernelModules made the one that does not match fail with a warning on every boot.

  boot.loader.systemd-boot.enable = true;
  boot.loader.efi.canTouchEfiVariables = lib.mkDefault true;

  hardware.enableRedistributableFirmware = true; # Also holds the blobs of amdgpu.
  hardware.cpu.amd.updateMicrocode = true;

  # ERROR; The kernel found the TSC unstable after boot (skew against the HPET watchdog), most likely a broken BIOS;
  #   clocksource: Clocksource 'tsc' skewed 882210 ns (0 ms) over watchdog 'hpet' interval of 503380178 ns (503 ms)
  #   TSC found unstable after boot, most likely due to broken BIOS. Use 'tsc=unstable'.
  boot.kernelParams = [ "tsc=unstable" ];

  # amdgpu is in the kernel; Mesa (radeonsi, RADV) brings VA-API and Vulkan. The Vega 3 decodes and encodes H.264 and
  # HEVC, check with;
  # vainfo --display drm --device /dev/dri/renderD128
  #
  # NOTE; No LD_LIBRARY_PATH: libva and libglvnd look in /run/opengl-driver by themselves (driverdir of libva.pc), and
  # environment.variables never reaches a systemd service anyway.
  hardware.graphics.enable = true;

  # NOTE; Transparent huge pages are madvise already (CONFIG_TRANSPARENT_HUGEPAGE_MADVISE). No static huge pages
  # (vm.nr_hugepages): a reserved page is lost to everything else, including the ARC, and no guest asks for them yet.
  # HELP; Reserve them with the guests that back their RAM with huge pages, sized to the sum of their RAM.

  # Compressed cache in front of the swap partition (filesystems.nix); its shrinker moves cold pages on to the disk.
  # NOTE; The module leaves out zswap.zpool on kernel 6.18+, which only has zsmalloc.
  # REF; https://docs.kernel.org/admin-guide/mm/zswap.html
  boot.zswap.enable = true;

  boot.kernel.sysctl = {
    # Swap and file IO cost the same on the shared SSD.
    # HELP; zswap hits are cheaper still; raise towards 133 only if they dominate.
    "vm.swappiness" = 100;
    # No swap readahead: zswap decompresses per page, and the NVMe SSD has no seek penalty to amortise.
    "vm.page-cluster" = 0; # 2^0 = 1 page per swap fault
    # Absolute caps instead of 10%/20% of available memory, so a write-out to /nix cannot queue ahead of swap IO.
    # NOTE; ZFS keeps its own dirty data limit (zfs_dirty_data_max); these only apply to ext4 on /nix and /persistent.
    "vm.dirty_background_bytes" = 256 * 1024 * 1024; # 256 MiB
    "vm.dirty_bytes" = 2 * 1024 * 1024 * 1024; # 2 GiB
  };

  # Wake-on-LAN by magic packet.
  # NOTE; The link file replaces 99-default.link for this NIC, so it repeats its policies: the interface keeps the name it
  # gets everywhere else. PermanentMACAddress, because a bridge or macvlan on top copies the current MAC.
  #
  # WARN; Assumes the permanent MAC of the onboard NIC, from the facts of buddy in the reference configuration. Checked
  # against discovered.json once deploy.nu has filled it in (assertions below).
  systemd.network.links."10-lan" = {
    matchConfig.PermanentMACAddress = "b4:2e:99:15:33:a6";
    linkConfig = {
      NamePolicy = "keep kernel database onboard slot path";
      AlternativeNamesPolicy = "database onboard slot path mac";
      MACAddressPolicy = "persistent";
      WakeOnLan = "magic";
      Alias = "Internet uplink";
      # An extra name, next to the ones of AlternativeNamesPolicy: `ip link show main`.
      AlternativeName = "main";
    };
  };

  assertions = [
    {
      assertion =
        config.proesmans.facts.self.nics == { }
        || lib.any (nic: nic.mac == config.systemd.network.links."10-lan".matchConfig.PermanentMACAddress) (
          lib.attrValues config.proesmans.facts.self.nics
        );
      message = "${config.proesmans.facts.self.hostname}: no NIC in discovered.json has MAC ${
        config.systemd.network.links."10-lan".matchConfig.PermanentMACAddress
      }, Wake-on-LAN would match nothing; update systemd.network.links.\"10-lan\" in hardware-configuration.nix.";
    }
  ];
}
