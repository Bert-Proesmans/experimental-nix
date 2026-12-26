{
  config,
  inputs,
  lib,
  ...
}:
let
  cfg = config.proesmans.ephemeral;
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
    fileSystems.${cfg.stateRoot}.neededForBoot = true;

    # NOTE; /etc, /etc/passwd included, is rebuilt at every boot. Stable ids need /var/lib/nixos.
    users.mutableUsers = false;

    # NOTE; "uninitialized" makes systemd generate an id on the first boot; systemd-machine-id-commit then persists it.
    # REF; https://nix-community.github.io/preservation/examples.html
    boot.initrd.systemd.tmpfiles.settings.preservation."/sysroot${cfg.stateRoot}/etc/machine-id".f = {
      argument = "uninitialized\n";
    };
    # NOTE; The transient id is mounted on the symlink target, not on /etc/machine-id.
    systemd.services.systemd-machine-id-commit = {
      unitConfig.ConditionPathIsMountPoint = [
        "" # Reset
        "${cfg.stateRoot}/etc/machine-id"
      ];
      serviceConfig.ExecStart = [
        "" # Reset
        "${config.systemd.package}/bin/systemd-machine-id-setup --commit --root ${cfg.stateRoot}"
      ];
    };

    # Entries with inInitrd are set up in the initrd, the others in stage 2.
    preservation.enable = true;
    preservation.preserveAt.${cfg.stateRoot} = {
      files = [
        {
          file = "/etc/machine-id";
          inInitrd = true;
          how = "symlink";
          configureParent = true;
          # WARN; D-Bus breaks if this symlink points to nothing.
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
