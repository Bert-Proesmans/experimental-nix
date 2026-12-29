{
  config,
  inputs,
  lib,
  ...
}:
let
  cfg = config.proesmans.ephemeral;

  # Units that run at the first boot only.
  # NOTE; Evaluation sees no unit files of packages. The two that systemd ships are listed by name.
  # WARN; A unit file from systemd.packages passes unseen.
  firstBootUnits =
    let
      inherit (config.systemd) units;
      upstream = lib.intersectLists config.systemd.additionalUpstreamSystemUnits [
        "systemd-firstboot.service"
        "systemd-homed-firstboot.service"
      ];
      defined = lib.attrNames (lib.filterAttrs (_: unit: lib.hasInfix "FirstBoot=" unit.text) units);
      isActive =
        name: units.${name}.enable or true && !lib.elem name config.systemd.suppressedSystemUnits;
    in
    lib.filter isActive (lib.unique (upstream ++ defined));
in
{
  imports = [ (inputs.preservation + "/module.nix") ];

  options.proesmans.ephemeral.stateRoot = lib.mkOption {
    type = lib.types.nullOr lib.types.str;
    default = null;
    example = "/persistent";
    description = ''
      The file system where an ephemeral root keeps its state, which preservation brings back at boot; null for a root
      that keeps its state. The machine id and the ssh host keys are always kept, see preserveCommon for more: modules
      and hosts add what they need to preservation.preserveAt.<stateRoot>. deploy.nu recreates those paths below /mnt
      before nixos-install.
    '';
  };

  options.proesmans.ephemeral.preserveCommon = lib.mkOption {
    type = lib.types.bool;
    default = true;
    description = ''
      Whether to keep these locations on the state root:
      - /var/lib/systemd: the random seed, the timer stamps and the key of encrypted credentials (credential.secret)
      - /var/lib/nixos: the allocated uids and gids, so files on the state root keep their owner
      - /var/log: the journal, cap it with services.journald.settings.Journal
    '';
  };

  config = lib.mkIf (cfg.stateRoot != null) {
    assertions = [
      {
        assertion = firstBootUnits == [ ];
        message = "proesmans.ephemeral: ${lib.concatStringsSep ", " firstBootUnits} depends on ConditionFirstBoot= or AssertFirstBoot=, but no boot counts as the first one here. See /etc/machine-id in modules/ephemeral.nix.";
      }
    ];

    fileSystems.${cfg.stateRoot}.neededForBoot = true;

    # NOTE; /etc, /etc/passwd included, is rebuilt at every boot. Stable ids need /var/lib/nixos.
    users.mutableUsers = false;

    # Entries with inInitrd are set up in the initrd, the others in stage 2.
    preservation.enable = true;
    preservation.preserveAt.${cfg.stateRoot} = {
      files = [
        {
          file = "/etc/machine-id";
          inInitrd = true;
          # NOTE; systemd-machine-id-commit.service fails on a file that is bind mounted from a disk.
          how = "symlink";
          configureParent = true;
          # Creates the file empty when it is missing. PID 1 generates an id at the first boot, and writes it through the
          # symlink to the state root.
          #
          # WARN; D-Bus breaks if this symlink points to nothing.
          #
          # NOTE; Units with ConditionFirstBoot=yes never run, because an empty file means "not the first boot" to
          # systemd. The assertion above refuses them, and deploy.nu installs a host with its id already in place.
          # HELP; To support them, put the text "uninitialized" in the file, and override
          # systemd-machine-id-commit.service so the id reaches the state root.
          # REF; https://www.freedesktop.org/software/systemd/man/latest/machine-id.html#First%20Boot%20Semantics
          # REF; https://nix-community.github.io/preservation/examples.html
          createLinkTarget = true;
        }
      ]
      # sshd-keygen writes a missing host key through its symlink.
      ++ map (key: {
        file = key.path;
        how = "symlink";
        configureParent = true;
      }) config.services.openssh.hostKeys;
      directories = lib.mkIf cfg.preserveCommon [
        {
          # NOTE; The whole directory: preservation creates a missing bind-mounted file empty, and systemd refuses an
          # empty credential.secret.
          # REF; https://github.com/systemd/systemd/blob/63511d7283d7d0e2a2fc28075481afaf1a7be8f5/src/shared/creds-util.c#L614-L616
          directory = "/var/lib/systemd";
          inInitrd = true;
        }
        {
          directory = "/var/lib/nixos";
          # The activation in the initrd creates the users.
          inInitrd = true;
        }
        "/var/log"
      ];
    };
  };
}
