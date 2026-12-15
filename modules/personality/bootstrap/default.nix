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

  nixpkgs.hostPlatform = "x86_64-linux";
  system.stateVersion = config.system.nixos.release;

  virtualisation.hypervGuest.enable = true;

  # kvm-intel or kvm-amd loads by itself: udev matches the vmx or svm flag of the CPU.
  boot.kernelModules = [ "softdog" ];
  boot.initrd.systemd.emergencyAccess = true;
  boot.kernelParams = [
    "zswap.enabled=1"
    "zswap.max_pool_percent=50"
    "zswap.compressor=zstd"
    "zswap.zpool=zsmalloc"
  ];
  boot.zfs.forceImportRoot = false;

  # The installer profile enables NetworkManager; common.nix uses networkd.
  networking.networkmanager.enable = lib.mkForce false;

  # The account of the installed hosts (common.nix) stays off the installer.
  users.users.bert-proesmans.enable = false;

  # The operator logs in as nixos, the account of the installer.
  users.users.nixos.openssh.authorizedKeys.keys = [
    "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIDOs8kDMMm/QFeELt79EG9akdfX7dlfRuTezwVEqbPsM bert@B-PC"
    "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAILEeQ/KEIWbUKBc4bhZBUHsBB0yJVZmBuln8oSVrtcA5 bert@B-PC"
  ];
  # deploy.nu and nixos-anywhere run sudo non-interactively as nixos.
  security.sudo-rs.extraRules = [
    {
      users = [ "nixos" ];
      commands = [
        {
          command = "ALL";
          options = [
            "NOPASSWD"
            "SETENV"
          ];
        }
      ];
    }
  ];

  isoImage.squashfsCompression = "zstd -Xcompression-level 15";
  documentation.enable = lib.mkForce false;
  documentation.nixos.enable = lib.mkForce false;
  documentation.man.man-db.enable = lib.mkForce false;
  # The installer channel already ships a nixpkgs; drop the copy that common.nix pins.
  nix.registry = lib.mkForce { };
  system.extraDependencies = lib.mkForce [ ];
  environment.defaultPackages = lib.mkForce [ ];
}
