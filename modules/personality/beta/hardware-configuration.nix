# Bare metal.
# - CPU: Intel 6000 series
# - RAM: 16 GiB
# - Disk: 256 GB SSD, 3x 4 TB HDD for ZFS
{
  imports = [ ../bare-metal.nix ];

  nixpkgs.hostPlatform = "x86_64-linux";

  hardware.cpu.intel.updateMicrocode = true;
}
