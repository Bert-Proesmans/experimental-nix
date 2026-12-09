{
  lib,
  config,
  modulesPath,
  ...
}:
{
  imports = [
    (modulesPath + "/installer/cd-dvd/installation-cd-minimal.nix")
  ];

  system.stateVersion = config.system.nixos.release;

  # The aarch64 image is for OCI (gale): no Hyper-V, no kvm-amd/kvm-intel.
  virtualisation.hypervGuest.enable = config.nixpkgs.hostPlatform.isx86_64;

  boot.kernelModules = [
    "softdog"
  ]
  ++ lib.optionals config.nixpkgs.hostPlatform.isx86_64 [
    "kvm-amd"
    "kvm-intel"
  ];
  boot.initrd.systemd.emergencyAccess = true;
  boot.kernelParams = [
    # zram is the only swap device, zswap in front of it would compress every page twice. The kernel leaves zswap off
    # (CONFIG_ZSWAP_DEFAULT_ON unset); this holds when that default changes.
    "zswap.enabled=0"
  ]
  # aarch64 has no VGA, only the serial port.
  ++ lib.optional config.nixpkgs.hostPlatform.isAarch64 "console=ttyAMA0,115200";

  # The image runs from RAM, and installing a 1 GB host (VM.Standard.E2.1.Micro) copies the closure through it. A live
  # image has no disk to swap to; compressed RAM swap absorbs the peaks.
  zramSwap.enable = true;
  # zram pages have no locality, so reading ahead 8 pages per swap fault only pollutes the swap cache.
  boot.kernel.sysctl."vm.page-cluster" = 0;
  boot.zfs.forceImportRoot = false;

  # The installer profile enables NetworkManager; common.nix uses networkd.
  networking.networkmanager.enable = lib.mkForce false;

  users.users.nixos.openssh.authorizedKeys.keys = [
    "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIDOs8kDMMm/QFeELt79EG9akdfX7dlfRuTezwVEqbPsM bert@B-PC"
    "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAILEeQ/KEIWbUKBc4bhZBUHsBB0yJVZmBuln8oSVrtcA5 bert@B-PC"
  ];

  # The installer profile enables classic sudo next to the sudo-rs of common.nix.
  security.sudo.enable = false;

  isoImage.squashfsCompression = "zstd -Xcompression-level 15";
  documentation.enable = lib.mkForce false;
  documentation.nixos.enable = lib.mkForce false;
  documentation.man.man-db.enable = lib.mkForce false;
  # The installer channel already ships a nixpkgs; drop the copy that common.nix pins.
  nix.registry = lib.mkForce { };
  system.extraDependencies = lib.mkForce [ ];
  environment.defaultPackages = lib.mkForce [ ];
}
