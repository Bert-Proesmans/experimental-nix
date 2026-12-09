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
  boot.kernelParams = [
    "zswap.enabled=0"
  ]
  # aarch64 has no VGA, only the serial port.
  ++ lib.optional config.nixpkgs.hostPlatform.isAarch64 "console=ttyAMA0,115200";

  # NOTE; The image runs from RAM, and installing a 1 GB host (VM.Standard.E2.1.Micro) copies the closure through it. A
  # live image has no disk to swap to; compressed RAM swap absorbs the peaks.
  zramSwap.enable = true;
  # NOTE; Pages in zram have no locality, so reading ahead 8 pages per swap fault only pollutes the swap cache.
  boot.kernel.sysctl."vm.page-cluster" = 0; # 2^0 = 1 page per swap fault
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
