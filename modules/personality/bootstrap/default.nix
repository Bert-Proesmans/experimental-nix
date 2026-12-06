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
  networking.hostName = "bootstrap";

  virtualisation.hypervGuest.enable = true;

  boot.kernelModules = [
    "softdog"
    "kvm-amd"
    "kvm-intel"
  ];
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
  networking.useNetworkd = true;
  networking.useDHCP = true;
  # resolved answers mDNS only on links that enable it too; networkd defaults to off per link.
  systemd.network.networks."99-ethernet-default-dhcp".networkConfig.MulticastDNS = true;
  networking.firewall.allowedUDPPorts = [ 5353 ];

  environment.etc."systemd/dnssd/ssh.dnssd".text = ''
    [Service]
    Name=%H
    Type=_ssh._tcp
    Port=22
  '';
  systemd.services.systemd-resolved.reloadTriggers = [ config.environment.etc."systemd/dnssd/ssh.dnssd".source ];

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
