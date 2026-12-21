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

  virtualisation.hypervGuest.enable = true;

  # Software watchdog.
  # NOTE; kvm-intel or kvm-amd loads by itself: udev matches the vmx or svm flag of the CPU.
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
  # NOTE; mkForce, because the profile sets it to true at normal priority; a plain false conflicts with that.
  networking.networkmanager.enable = lib.mkForce false;

  # The account of the installed hosts (common.nix) stays off the installer.
  users.users.bert-proesmans.enable = false;

  # The operator logs in as nixos, the account of the installer.
  users.users.nixos.openssh.authorizedKeys.keys = [
    "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIDOs8kDMMm/QFeELt79EG9akdfX7dlfRuTezwVEqbPsM bert@B-PC"
    "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAILEeQ/KEIWbUKBc4bhZBUHsBB0yJVZmBuln8oSVrtcA5 bert@B-PC"
    "ecdsa-sha2-nistp384 AAAAE2VjZHNhLXNoYTItbmlzdHAzODQAAAAIbmlzdHAzODQAAABhBH5WVNyRTAFtADaEkqN1rJQfgzJ2uDBfRFFeE1Y8FojCmnBZp2cNyycU45P7kApraFXJmUUDHfxDPlwd5b1eNwMXD2Ua1C089zaUR6K8YxUvYlSs8JzYubhRp8XfcPmuhQ== bert+admin@DESKTOP-A2BI391"
  ];
  # deploy.nu and nixos-anywhere run sudo non-interactively as nixos.
  security.sudo-rs.extraRules = [
    {
      users = [ config.users.users.nixos.name ];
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

  documentation.enable = lib.mkForce false;
  documentation.nixos.enable = lib.mkForce false;
  documentation.man.man-db.enable = lib.mkForce false;
  nix.registry = lib.mkForce { };
  system.extraDependencies = lib.mkForce [ ];
  environment.defaultPackages = lib.mkForce [ ];

  # Ignore below
  # Consistent defaults across all machine configurations.
  system.stateVersion = config.system.nixos.release;
}
