# Bare metal.
# - CPU: AMD APU with Radeon Vega 3 graphics (raven)
# - RAM: 16 GiB
# - Disk: 256 GB Intel 600p NVMe SSD, 128 GB Crucial M4 SATA SSD (ZFS log), 3x 4 TB WD Red HDD for ZFS (filesystems.nix)
# REF; https://github.com/Bert-Proesmans/nix/tree/main/flake/nixosConfigurations/buddy
{
  imports = [ ../bare-metal.nix ];

  nixpkgs.hostPlatform = "x86_64-linux";

  hardware.cpu.amd.updateMicrocode = true;

  # ERROR; The kernel found the TSC unstable after boot (skew against the HPET watchdog), most likely a broken BIOS;
  #   clocksource: Clocksource 'tsc' skewed 882210 ns (0 ms) over watchdog 'hpet' interval of 503380178 ns (503 ms)
  #   TSC found unstable after boot, most likely due to broken BIOS. Use 'tsc=unstable'.
  boot.kernelParams = [ "tsc=unstable" ];

  # Wake-on-LAN by magic packet, wake buddy at b4:2e:99:15:33:a6 (the NIC in the reference configuration).
  # NOTE; Only the first matching link file applies. This one matches the physical NICs before 99-default.link does, so it
  # repeats the policies of that file: the interfaces keep their names.
  systemd.network.links."10-ethernet" = {
    matchConfig = {
      Type = "ether";
      Kind = "!*"; # Virtual interfaces have a kind, like bridge or macvlan
    };
    linkConfig = {
      NamePolicy = "keep kernel database onboard slot path";
      AlternativeNamesPolicy = "database onboard slot path mac";
      MACAddressPolicy = "persistent";
      WakeOnLan = "magic";
    };
  };
}
