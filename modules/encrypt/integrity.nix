# Standalone dm-integrity devices, a keyed hmac-sha256 tag per sector: a disko filesystem with integrityKey lies on
# /dev/mapper/<name>, on the device its parent gives. The initrd opens it from /etc/integritytab with the data key from
# the keys volume (vault.nix). nixpkgs has no integritytab module: this is the plumbing luksroot.nix does for crypttab.
{
  config,
  lib,
  pkgs,
  utils,
  ...
}:
let
  cfg = config.proesmans.encrypt;

  integritysetup = lib.getExe' pkgs.cryptsetup "integritysetup";
  # The key file of an integrity device, on the keys volume.
  keyFile = device: "${cfg.keysDirectory}/${device.key.name}";
  mapperName = lib.removePrefix "/dev/mapper/";
  # The marker of an activation with a dirty bitmap, read by nix-store-repair.
  uncleanMarker = name: "/run/integritysetup-${name}.unclean";

  # SEEALSO; ./nix-store-integrity-watch.nu
  integrityWatch = pkgs.writeNushellApplication {
    name = "nix-store-integrity-watch";
    runtimeInputs = [
      config.systemd.package # journalctl systemctl
    ];
    runtimeEnv.VERIFY_UNIT = config.systemd.services.nix-store-verify.name;
    text = builtins.readFile ./nix-store-integrity-watch.nu;
  };

  ## The extension of the disko filesystem type: format and open the dm-integrity device below it
  #
  filesystem =
    { config, device, ... }:
    let
      name = mapperName config.device;
      key = config.integrityKey;
      # integritytab derives the HMAC key length from the size of the key file, so the format uses that length.
      keySize = if key.generate == "hex" then key.length * 2 else key.length;
      # WARN; After an unclean shutdown, bitmap mode recalculates the tags of the regions its bitmap marks dirty, with the
      # key. Superblock and bitmap are not authenticated: an offline writer can mark regions dirty and have its own data
      # signed at the next activation. Linux 875a7161fe15 guards that in journal and direct mode only, so an activation
      # with a dirty bitmap forces a repair (nix-store-repair).
      args = lib.concatStringsSep " " (
        [
          "--integrity hmac-sha256" # Keyed tag per sector
          "--integrity-key-file ${key.installerPath}"
          "--integrity-key-size ${toString keySize}" # bytes
        ]
        ++ {
          journal = [ ]; # Default
          bitmap = [ "--integrity-bitmap-mode" ];
          direct = [ "--integrity-no-journal" ];
        }
        .${config.integrityMode}
      );
      open = ''
        if [ ! -e /dev/mapper/${name} ]; then ${integritysetup} open ${args} ${device} ${name}; fi
      '';
    in
    {
      options = {
        integrityMode = lib.mkOption {
          type = lib.types.enum [
            "journal"
            "bitmap"
            "direct"
          ];
          default = "journal"; # Crash safe: data and tags are written twice
          description = "How the dm-integrity device keeps tags and data consistent across a crash; the `mode=` of integritytab(5).";
        };
        integritySectorSize = lib.mkOption {
          type = lib.types.enum [
            512
            1024
            2048
            4096
          ];
          default = 4096;
          description = "The sector size of the dm-integrity device in bytes, one tag per sector. Set at format.";
        };
        integrityKey = lib.mkOption {
          type = lib.types.nullOr (lib.types.submodule ./volume-key.nix);
          default = null;
          description = "The data key of the dm-integrity device below this file system, whose device is then /dev/mapper/<name>. See proesmans.encrypt.volumeKeys.";
        };
        # NOTE; disko does not hand options that start with _ to its scripts.
        _integrityDevice = lib.mkOption {
          internal = true;
          readOnly = true;
          default = device;
          description = "The device that holds the dm-integrity device: the one the parent gives.";
        };
      };
      # NOTE; The dump guard mirrors disko's own `cryptsetup isLuks` check. The format keeps the default full wipe: HMAC
      # volumes must not use recalculation.
      config = lib.mkIf (key != null) {
        preCreateHook = ''
          if ! ${integritysetup} dump ${device} >/dev/null 2>&1; then
            ${integritysetup} format --batch-mode ${args} --sector-size ${toString config.integritySectorSize} ${device}
          fi
          ${open}
        '';
        preMountHook = open;
      };
    };

  integrityFilesystems = lib.filter (volume: (volume.integrityKey or null) != null) cfg.diskoVolumes;
in
{
  options.proesmans.encrypt.integrity = lib.mkOption {
    readOnly = true;
    description = "The dm-integrity devices by name, collected from the disko file systems with integrityKey: device, the device that holds it, key, and mode.";
    default = lib.listToAttrs (
      map (
        filesystem:
        lib.nameValuePair (mapperName filesystem.device) {
          device = filesystem._integrityDevice;
          key = filesystem.integrityKey;
          mode = filesystem.integrityMode;
        }
      ) integrityFilesystems
    );
  };

  config = lib.mkMerge [
    {
      proesmans.encrypt.diskoExtensions."filesystem.nix" = filesystem;
      assertions = map (filesystem: {
        assertion = lib.hasPrefix "/dev/mapper/" filesystem.device;
        message = "The disko file system with integrityKey ${filesystem.integrityKey.name} has device ${filesystem.device}: it needs /dev/mapper/<name>, the dm-integrity device.";
      }) integrityFilesystems;
    }

    (lib.mkIf (cfg.integrity != { }) {
      boot.initrd.availableKernelModules = [
        "dm_integrity"
        "hmac" # hmac-sha256 tags
      ];
      boot.initrd.systemd = {
        contents."/etc/integritytab".text = lib.concatStrings (
          lib.mapAttrsToList (
            name: device: "${name} ${device.device} ${keyFile device} mode=${device.mode}\n"
          ) cfg.integrity
        );
        storePaths = [
          "${config.boot.initrd.systemd.package}/lib/systemd/systemd-integritysetup"
          "${config.boot.initrd.systemd.package}/lib/systemd/system-generators/systemd-integritysetup-generator"
          # The initrd copies the unit scripts, not the programs they call.
          integritysetup # dump, in the preStart of systemd-integritysetup@<name>
        ];
        additionalUpstreamUnits = [
          "integritysetup-pre.target"
          "integritysetup.target"
        ];
        # NOTE; The generator adds no mount dependency for the key file. Its dev-mapper-<name>.device.requires symlink
        # already pulls the service in for the file system.
        #
        # NOTE; A clean detach clears dirty_bitmap; set before the activation, it means an unclean shutdown or an offline
        # edit.
        services =
          lib.mapAttrs' (
            name: device:
            lib.nameValuePair "systemd-integritysetup@${utils.escapeSystemdPath name}" {
              overrideStrategy = "asDropin";
              unitConfig.RequiresMountsFor = keyFile device;
              # NOTE; The dump is assigned first: a failure inside the [[ ]] test would read as a clean bitmap and skip
              # the repair, an assignment fails the unit (set -e).
              enableStrictShellChecks = true;
              preStart = lib.mkIf (device.mode == "bitmap") ''
                dump=$(${integritysetup} dump ${device.device})
                if [[ "$dump" == *" dirty_bitmap "* ]]; then
                  : > ${uncleanMarker name}
                fi
              '';
            }
          ) cfg.integrity
          // lib.optionalAttrs (lib.any (device: device.mode == "bitmap") (lib.attrValues cfg.integrity)) {
            ## Repair the store before the switch to it, after an activation with a dirty bitmap
            #
            # WARN; Assumes the store is the only standalone dm-integrity device.
            #
            # NOTE; The kernel signed whatever the dirty regions hold; only the NAR hashes of the Nix database tell.
            # --repair substitutes every path whose contents differ, --max-jobs 0 fails a path no substituter has instead
            # of building it.
            # NOTE; Only nix-store runs chrooted in /sysroot, so its paths are those of the host OS. It is the nix of this
            # system with its nix.conf and CA bundle, all in the closure on /sysroot/nix: the initrd carries no nix.
            # NOTE; A loop, not Restart=: a failed start job of a Restart= service fails initrd.target too. Like the
            # unlock, it waits forever, until the network and the substituters allow a full repair.
            nix-store-repair = {
              description = "Repair the Nix store after an activation with a dirty dm-integrity bitmap";
              requiredBy = [ config.boot.initrd.systemd.targets.initrd.name ];
              before = [ config.boot.initrd.systemd.targets.initrd.name ];
              # NOTE; Literal: network-online.target comes from the upstream systemd units.
              wants = [ "network-online.target" ];
              after = [ "network-online.target" ];
              unitConfig = {
                ConditionPathExistsGlob = uncleanMarker "*";
                RequiresMountsFor = "/sysroot/nix";
              };
              environment = {
                NIX_CONF_DIR = "${config.system.build.etc}/etc/nix";
                NIX_SSL_CERT_FILE = config.security.pki.caBundle;
                NIX_REMOTE = "local";
                HOME = "/tmp";
              };
              # What nix needs inside /sysroot, in the private mount namespace of the unit: the API file systems, /tmp, and
              # an /etc that holds only the resolver of the initrd, so nothing lands in the /etc of the system.
              serviceConfig = {
                Type = "oneshot";
                BindPaths = [
                  "/dev:/sysroot/dev"
                  "/proc:/sysroot/proc"
                ];
                TemporaryFileSystem = [
                  "/sysroot/etc"
                  "/sysroot/tmp"
                ];
                BindReadOnlyPaths = [ "-/run/systemd/resolve/stub-resolv.conf:/sysroot/etc/resolv.conf" ];
              };
              # NOTE; No path: chroot and sleep are in /bin of the initrd (coreutils). A path would replace /bin in PATH.
              enableStrictShellChecks = true;
              script = ''
                until chroot /sysroot ${config.nix.package}/bin/nix-store --verify --check-contents --repair --max-jobs 0; do
                  echo "nix-store-repair: the store is not repaired, retrying in 60s" >&2
                  sleep 60
                done
              '';
            };
          };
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
        ) cfg.integrity;
      };

      ## A dm-integrity checksum failure on the store starts one verify
      #
      # dm-integrity only fails the read (EIO) that hits a bad sector and logs a kernel line. The verify turns that into a
      # failed unit whose log names the damaged store paths; it does not repair. Repair using;
      # nix-store --verify --check-contents --repair
      systemd.services.nix-store-verify = {
        description = "Verify the Nix store after a dm-integrity checksum failure";
        requires = [ config.systemd.sockets.nix-daemon.name ];
        after = [ config.systemd.sockets.nix-daemon.name ];
        # NOTE; The global /nix/store mount is read-only; the daemon works in its own namespace.
        environment.NIX_REMOTE = "daemon";
        # One run per 6 h, so a program re-reading a bad file cannot loop the verify.
        startLimitIntervalSec = 21600; # 6 hours
        startLimitBurst = 1;
        serviceConfig = {
          Type = "oneshot";
          Nice = 19;
          IOSchedulingClass = "idle";
        };
        path = [
          config.nix.package # nix-store
        ];
        enableStrictShellChecks = true;
        script = ''
          nix-store --verify --check-contents
        '';
      };
      # Starts the verify on each checksum failure in the kernel log.
      #
      # WARN; Assumes the store is the only standalone dm-integrity device. The AEAD volumes report through dm-crypt as
      # "INTEGRITY AEAD ERROR", which does not match.
      systemd.services.nix-store-integrity-watch = {
        description = "Start nix-store-verify on dm-integrity checksum failures";
        wantedBy = [ config.systemd.targets.multi-user.name ];
        serviceConfig = {
          ExecStart = lib.getExe integrityWatch;
          Restart = "always";
        };
      };
    })
  ];
}
