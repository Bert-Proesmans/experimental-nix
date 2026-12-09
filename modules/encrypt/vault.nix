# The disk layout of an encrypted host (facts: encrypted = true):
#
#   volume       | protection                                  | opened by                        | mounted at
#   -------------|---------------------------------------------|----------------------------------|-----------------
#   keys         | LUKS2, aes-xts + hmac-sha256 (authenticated)| the root key: tang, or the       | /run/volume-keys,
#                |                                             | recovery passphrase (console)    | in the initrd only
#   persistent   | LUKS2, aes-xts + hmac-sha256 (authenticated)| data key persistent-key          | /persistent
#   nix          | dm-integrity, keyed hmac-sha256, bitmap mode| data key nix-key (integrity)     | /nix
#   /            | tmpfs                                       |                                  | /
{
  config,
  lib,
  pkgs,
  ...
}:
let
  cfg = config.proesmans.encrypt;
  self = config.proesmans.facts.self;
in
{
  options.proesmans.encrypt.keysDirectory = lib.mkOption {
    type = lib.types.str;
    readOnly = true;
    default = "/run/volume-keys";
    description = "Where the keys volume is mounted read-only in the initrd; data key `<name>` is `<keysDirectory>/<name>`. Closed by seal-vault.service before the switch to the host OS.";
  };

  config = lib.mkIf self.encrypted {
    assertions = [
      {
        assertion = config.boot.initrd.luks.devices ? keys;
        message = "${self.hostname} is encrypted, but has no LUKS volume named keys: the volume that holds its data keys.";
      }
      {
        assertion = lib.elem "tries=0" (config.boot.initrd.luks.devices.keys.crypttabExtraOpts or [ ]);
        message = "${self.hostname} is encrypted, but its LUKS volume named keys lacks tries=0 (crypttabExtraOpts): the default of 3 tries drops into the emergency shell of the initrd instead of waiting on the console.";
      }
      {
        assertion = lib.all (volume: (volume.content.format or null) == "ext4") (
          lib.filter (volume: volume.type == "luks" && volume.name == "keys") config.proesmans.disko.volumes
        );
        message = "${self.hostname} is encrypted, but its LUKS volume named keys does not hold ext4: the keys mount and the postCreateHook of modules/disko/fs-keyvault.nix mount it as ext4.";
      }
    ];

    # NOTE; LUKS2 with hmac-sha256 runs on dm-integrity as well.
    boot.initrd.availableKernelModules = [
      "dm_integrity"
      "authenc"
      "hmac"
    ];
    # NOTE; systemd-cryptsetup keeps an accepted passphrase, from tang or typed, in the user keyring of root for 150s, past
    # the switch to the host OS. The keys volume is the only volume that asks, so the cache serves nothing.
    boot.initrd.luks.devices.keys.crypttabExtraOpts = [ "password-cache=no" ];
    # NOTE; No wantedBy: every unit that reads a data key requires this mount (RequiresMountsFor= on the key file),
    # which pulls it in.
    boot.initrd.systemd.mounts = [
      {
        what = "/dev/mapper/keys";
        where = cfg.keysDirectory;
        type = "ext4";
        options = lib.concatStringsSep "," [
          "ro"
          "nodev"
          "nosuid"
          "noexec"
        ];
        unitConfig.DefaultDependencies = false;
      }
    ];

    ## Close the keys volume before the switch to the host OS
    boot.initrd.systemd.services.seal-vault = {
      description = "Close the keys volume";
      # NOTE; Literal: initrd-cleanup.service and emergency.target come from the upstream systemd units.
      requiredBy = [ "initrd-cleanup.service" ];
      before = [ "initrd-cleanup.service" ];
      after = [ config.boot.initrd.systemd.targets.initrd.name ];
      unitConfig = {
        DefaultDependencies = false;
        ConditionPathIsMountPoint = cfg.keysDirectory;
        # WARN; When the keys volume does not close, the boot stops in the initrd.
        OnFailure = "emergency.target";
        OnFailureJobMode = "replace-irreversibly";
      };
      serviceConfig = {
        Type = "oneshot";
        # The close takes milliseconds; a hang fails the boot instead of holding it forever.
        TimeoutStartSec = "30s";
        # The binaries the initrd carries for systemd and its LUKS volumes.
        ExecStart = [
          "${config.boot.initrd.systemd.package.util-linux}/bin/umount ${cfg.keysDirectory}"
          "${config.boot.initrd.systemd.package}/bin/systemd-cryptsetup detach keys"
        ];
      };
    };

    ## Wait on the console
    #
    # NOTE; The unlock waits forever on purpose: no tang server up and nobody typing is a state to sit in, not to fail.
    # The host layout sets tries=0 on the keys volume, and boot.initrd.luks.timeout (which powers off) stays unset.

    # NOTE; The initrd has no logind, so a host waiting for its passphrase would ignore the power button.
    # tiny-power-button makes the kernel tell PID 1 to power off.
    boot.initrd.kernelModules = [ "tiny-power-button" ];

    # WARN; tiny-power-button survives the switch root and keeps the button: logind never sees it (HandlePowerKey=,
    # inhibitors). Swap it for button.
    systemd.services.power-button-handover = {
      # NOTE; Literal: sysinit.target and systemd-udev-trigger.service come from the upstream systemd units.
      wantedBy = [ "sysinit.target" ];
      before = [
        "sysinit.target"
        # Before coldplug, so udev binds the ACPI device to button
        "systemd-udev-trigger.service"
      ];
      unitConfig = {
        DefaultDependencies = false;
        ConditionPathExists = "/sys/module/tiny_power_button";
      };
      serviceConfig = {
        Type = "oneshot";
        RemainAfterExit = true;
      };
      path = [
        pkgs.kmod # modprobe
      ];
      enableStrictShellChecks = true;
      script = ''
        modprobe --remove tiny_power_button
        modprobe button
      '';
    };
  };
}
