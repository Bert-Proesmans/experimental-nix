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

  # The operator logs in as nixos, the account of the installer, with the keys and terminal of the installed hosts.
  users.users.nixos.openssh.authorizedKeys = {
    inherit (config.users.users.bert-proesmans.openssh.authorizedKeys) keys;
  };
  # deploy.nu authorizes its login key with ssh-copy-id, which falls back to the password set with passwd on the
  # installer console.
  services.openssh.settings = {
    PasswordAuthentication = lib.mkForce true;
    AuthenticationMethods = lib.mkForce "publickey password"; # Either one
  };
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
