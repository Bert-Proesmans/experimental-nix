{
  config,
  lib,
  modulesPath,
  ...
}:
{
  imports = [ (modulesPath + "/profiles/qemu-guest.nix") ];

  # WARN; Assumes UEFI boot (always on A1, must be selected on the image of an E2.1.Micro) and a paravirtualized SCSI boot
  # volume that shows up as /dev/sda.
  boot.loader.systemd-boot.enable = true;
  boot.loader.efi.canTouchEfiVariables = false;
  boot.loader.efi.efiSysMountPoint = "/boot"; # Default
  boot.initrd.availableKernelModules = [
    "virtio_scsi"
    "sd_mod"
  ];
  # The serial and VNC consoles of OCI; aarch64 has ttyAMA0 as serial port. The serial consoles run at 115200 baud.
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

  # The encrypted layout of modules/encrypt (vault.nix); nix takes the rest of the boot volume.
  proesmans.ephemeral.stateRoot = "/persistent";
  # SEEALSO; modules/ephemeral.nix, which explains these entries.
  preservation.preserveAt.${config.proesmans.ephemeral.stateRoot}.directories = [
    {
      directory = "/var/lib/systemd";
      inInitrd = true;
    }
    {
      directory = "/var/lib/nixos";
      inInitrd = true;
    }
    "/var/log"
  ];
  # NOTE; mkDefault: oci-hardware-slim.nix caps the journal lower.
  services.journald.settings.Journal = {
    SystemMaxUse = lib.mkDefault "250M";
    MaxRetentionSec = lib.mkDefault "4day";
  };
  disko.devices.nodev."/" = {
    fsType = "tmpfs";
    mountOptions = [
      "size=256M" # Of RAM, at most
      "mode=0755"
      "nodev"
    ];
  };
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
            "umask=0077" # Files and directories for root only
          ];
        };
      };
      partitions.keys = {
        size = "128M";
        content = {
          type = "luks";
          name = "keys";
          # The recovery passphrase, the root key of the host. The data keys of the other volumes lie on this one.
          key = {
            name = "luks-recovery";
            generate = "passphrase";
            length = 44; # characters
          };
          # NOTE; pbkdf2 is fine: the passphrases and keys are generated securely at random, not chosen by a person.
          # WARN; No allow-discards: per the kernel docs, discarded blocks get a forgeable filler tag.
          extraFormatArgs = [
            "--type"
            "luks2"
            "--cipher"
            "aes-xts-plain64"
            "--integrity" # Authenticated encryption
            "hmac-sha256"
            "--sector-size"
            "4096" # bytes
            "--pbkdf"
            "pbkdf2"
          ];
          # Keep asking for the passphrase: the default of 3 tries drops into the emergency shell of the initrd.
          settings.crypttabExtraOpts = [ "tries=0" ];
          # No mountpoint: the initrd mounts it at keysDirectory itself.
          content = {
            type = "filesystem";
            format = "ext4";
          };
        };
      };
      partitions.persistent = {
        size = "4G";
        content = {
          type = "luks";
          name = "persistent";
          key = {
            name = "persistent-key";
            generate = "hex";
            length = 32; # bytes
          };
          # NOTE; pbkdf2 is fine: the passphrases and keys are generated securely at random, not chosen by a person.
          # WARN; No allow-discards: per the kernel docs, discarded blocks get a forgeable filler tag.
          extraFormatArgs = [
            "--type"
            "luks2"
            "--cipher"
            "aes-xts-plain64"
            "--integrity" # Authenticated encryption
            "hmac-sha256"
            "--sector-size"
            "4096" # bytes
            "--pbkdf"
            "pbkdf2"
          ];
          content = {
            type = "filesystem";
            format = "ext4";
            mountpoint = config.proesmans.ephemeral.stateRoot;
            mountOptions = [
              "noatime"
              "lazytime"
              "nodev"
              "nosuid"
            ];
          };
        };
      };
      # NOTE; No allow-discards: per the kernel docs, discarded blocks get a forgeable filler tag.
      partitions.nix = {
        size = "100%";
        content = {
          type = "filesystem";
          device = "/dev/mapper/nix";
          format = "ext4";
          mountpoint = "/nix";
          mountOptions = [
            "noatime"
            "lazytime"
            "nodev"
            "nosuid"
            "commit=60" # Journal commit interval, seconds
          ];
          integrityMode = "bitmap"; # One write; nix-store-repair recovers the store after an unclean shutdown
          integrityKey = {
            name = "nix-key";
            generate = "hex";
            length = 32; # bytes
          };
        };
      };
    };
  };

  # Ignore below
  # Consistent defaults across all machine configurations.
  system.stateVersion = "26.11";
}
