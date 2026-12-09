{
  config,
  lib,
  pkgs,
  utils,
  ...
}:
let
  cfg = config.proesmans.integrity;

  integritysetup = lib.getExe' pkgs.cryptsetup "integritysetup";
  # The key file of an integrity device, on the keys volume.
  keyFile = device: "${config.proesmans.encrypt.keysDirectory}/${device.key.name}";
  mapperName = lib.removePrefix "/dev/mapper/";
  bitmapDevices = lib.filterAttrs (_: device: device.mode == "bitmap") cfg.devices;

  integrityFilesystems = lib.filter (
    volume: (volume.integrityKey or null) != null
  ) config.proesmans.disko.volumes;
in
{
  imports = [ ./nix-store.nix ];

  # Keyed hmac-sha256 dm-integrity devices below disko file systems, opened in the initrd through integritytab.
  #
  # NOTE; nixpkgs has no integritytab module.
  options.proesmans.integrity.devices = lib.mkOption {
    readOnly = true;
    description = ''
      The dm-integrity devices by name, collected from the disko file systems with integrityKey: device, the device
      that holds it, key, mode, and the mountpoint of its file system. A bitmap-mode device has uncleanMarker, a file
      that exists from its activation on when its bitmap was dirty: an unclean shutdown or an offline edit, so its
      contents need a check. Null for the other modes.'';
    default = lib.listToAttrs (
      map (
        filesystem:
        let
          name = mapperName filesystem.device;
        in
        lib.nameValuePair name {
          device = filesystem._integrityDevice;
          key = filesystem.integrityKey;
          mode = filesystem.integrityMode;
          inherit (filesystem) mountpoint;
          uncleanMarker =
            if filesystem.integrityMode == "bitmap" then "/run/integritysetup-${name}.unclean" else null;
        }
      ) integrityFilesystems
    );
  };

  config = lib.mkIf (cfg.devices != { }) {
    assertions = map (filesystem: {
      assertion = lib.hasPrefix "/dev/mapper/" filesystem.device;
      message = "The disko file system with integrityKey ${filesystem.integrityKey.name} has device ${filesystem.device}: it needs /dev/mapper/<name>, the dm-integrity device.";
    }) integrityFilesystems;
    boot.initrd.availableKernelModules = [
      "dm_integrity"
      "hmac" # hmac-sha256 tags
    ];
    boot.initrd.systemd = {
      contents."/etc/integritytab".text = lib.concatStrings (
        lib.mapAttrsToList (
          name: device: "${name} ${device.device} ${keyFile device} mode=${device.mode}\n"
        ) cfg.devices
      );
      storePaths = [
        "${config.boot.initrd.systemd.package}/lib/systemd/systemd-integritysetup"
        "${config.boot.initrd.systemd.package}/lib/systemd/system-generators/systemd-integritysetup-generator"
      ]
      # The initrd copies the unit scripts, not the programs they call.
      ++ lib.optional (bitmapDevices != { }) integritysetup; # dump, in the preStart of systemd-integritysetup@<name>
      additionalUpstreamUnits = [
        "integritysetup-pre.target"
        "integritysetup.target"
      ];
      # NOTE; The generator adds no mount dependency for the key file. Its dev-mapper-<name>.device.requires symlink
      # already pulls the service in for the file system.
      #
      # NOTE; A clean detach clears dirty_bitmap; set before the activation, it means an unclean shutdown or an offline
      # edit.
      services = lib.mapAttrs' (
        name: device:
        lib.nameValuePair "systemd-integritysetup@${utils.escapeSystemdPath name}" {
          overrideStrategy = "asDropin";
          unitConfig.RequiresMountsFor = keyFile device;
          # NOTE; The dump is assigned first: a failure inside the [[ ]] test would read as a clean bitmap and skip
          # the check, an assignment fails the unit (set -e).
          enableStrictShellChecks = lib.mkIf (device.uncleanMarker != null) true;
          preStart = lib.mkIf (device.uncleanMarker != null) ''
            dump=$(${integritysetup} dump ${device.device})
            if [[ "$dump" == *" dirty_bitmap "* ]]; then
              : > ${device.uncleanMarker}
            fi
          '';
        }
      ) cfg.devices;
      # NOTE; The device only appears after a possibly long tang wait or a typed passphrase. The cryptsetup generator
      # writes this drop-in for its devices, the integritysetup generator does not.
      units = lib.mapAttrs' (
        name: _:
        lib.nameValuePair "${utils.escapeSystemdPath "/dev/mapper/${name}"}.device" {
          overrideStrategy = "asDropin";
          text = ''
            [Unit]
            JobTimeoutSec=infinity
          '';
        }
      ) cfg.devices;
    };
  };
}
