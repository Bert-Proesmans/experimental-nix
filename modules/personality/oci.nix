{
  config,
  lib,
  modulesPath,
  ...
}:
let
  luks = import ../unlock/luks.nix;
in
{
  # GOTCHA; the Always Free shapes (VM.Standard.E2.1.Micro: x86_64, 1 GB RAM; VM.Standard.A1.Flex: aarch64) have no TPM,
  # and a VCN has no multicast. So peers find each other through the internal DNS names of the VCN (the domain and
  # hostname facts), not mDNS.
  imports = [ (modulesPath + "/profiles/qemu-guest.nix") ];

  # ASSUMPTION; UEFI boot (always on A1, must be selected on the image of an E2.1.Micro) and a paravirtualized SCSI boot
  # volume that shows up as /dev/sda.
  boot.loader.systemd-boot.enable = true;
  boot.loader.efi.canTouchEfiVariables = false;
  boot.loader.efi.efiSysMountPoint = "/boot";
  boot.initrd.availableKernelModules = [
    "virtio_scsi"
    "sd_mod"
  ];
  # The serial and VNC consoles of OCI; aarch64 has ttyAMA0 as serial port.
  boot.kernelParams = [
    "console=tty1"
  ]
  ++ (
    if config.nixpkgs.hostPlatform.isAarch64 then
      [ "console=ttyAMA0,115200" ]
    else
      [ "console=ttyS0,115200" ]
  );

  # The NTP server of OCI.
  networking.timeServers = [ "169.254.169.254" ];

  # The E2.1.Micro has 1 GB of RAM, too little for the initrd (clevis, sshd) and the system without compressed swap.
  zramSwap.enable = true;

  # The Nix store takes the rest of the boot volume; its size is in the hardware-configuration.nix of each host.
  disko.devices.disk.main = {
    type = "disk";
    device = "/dev/sda";
    content = {
      type = "gpt";
      partitions.esp = {
        name = "ESP";
        size = "512M";
        type = "EF00";
        content = {
          type = "filesystem";
          format = "vfat";
          mountpoint = "/boot";
          mountOptions = [
            "nosuid"
            "nodev"
            "noexec"
            "umask=0077"
          ];
        };
      };
      partitions.root = {
        name = "root";
        size = "16G";
        content = luks "cryptroot" {
          type = "filesystem";
          format = "ext4";
          mountpoint = "/";
          mountOptions = [
            "noatime"
            "nodev"
          ];
        };
      };
      partitions.nix = {
        name = "nix";
        size = "100%";
        content = luks "cryptnix" {
          type = "filesystem";
          format = "ext4";
          mountpoint = "/nix";
          mountOptions = [
            "noatime"
            "nodev"
            "nosuid"
            "commit=60"
          ];
        };
      };
    };
  };

  services.openssh = {
    enable = true;
    allowSFTP = false;
    settings = {
      PasswordAuthentication = false;
      KbdInteractiveAuthentication = false;
      AuthenticationMethods = "publickey";
      AllowTcpForwarding = "no";
      AllowAgentForwarding = "no";
      AllowStreamLocalForwarding = "no";
      X11Forwarding = false;
    };
  };

  boot.initrd.network.ssh.authorizedKeys =
    config.users.users.bert-proesmans.openssh.authorizedKeys.keys;

  system.stateVersion = "26.05";
}
