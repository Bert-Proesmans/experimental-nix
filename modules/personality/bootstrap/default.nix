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

  # Software watchdog.
  boot.kernelModules = [ "softdog" ];
  # The serial console of the OCI A1 shape. On x86_64, pick the serial console in the boot menu.
  boot.kernelParams = lib.mkIf config.nixpkgs.hostPlatform.isAarch64 [ "console=ttyAMA0,115200" ];

  # NOTE; Installing a host with 1 GB of RAM (VM.Standard.E2.1.Micro) copies its closure through RAM, and a live image has
  # no disk to swap to. Compressed swap absorbs the peaks.
  zramSwap.enable = true;
  # NOTE; Pages in zram have no locality: the default of reading 8 pages per swap fault only pollutes the swap cache.
  boot.kernel.sysctl."vm.page-cluster" = 0; # 2^0 = 1 page per swap fault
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
}
