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

  # HELP; Every module and host preserves what it needs itself, in preservation.preserveAt.<stateRoot>. Common entries of
  # directories for a host:
  #   { directory = "/var/lib/systemd"; inInitrd = true; }
  #     The credential host key (proesmans.secrets), the random seed, and the stamps that let Persistent= timers catch
  #     up after downtime. The whole directory, not its files: preservation creates a missing bind-mounted file empty,
  #     and systemd refuses an empty credential.secret and never replaces it. In a preserved directory systemd-creds
  #     makes the key on first use, and systemd-random-seed rewrites its seed in place.
  #     REF; https://github.com/systemd/systemd/blob/63511d7283d7d0e2a2fc28075481afaf1a7be8f5/src/shared/creds-util.c#L614-L616
  #   { directory = "/var/lib/nixos"; inInitrd = true; }
  #     The uids and gids NixOS allocated: files on the state root keep their numeric owner. inInitrd: the activation
  #     in the initrd creates the users. Without it, pin the uid and gid of every owner of a file on the state root.
  #   "/var/log"
  #     The journal, capped with services.journald.settings.Journal.
  options.proesmans.ephemeral.stateRoot = lib.mkOption {
    type = lib.types.nullOr lib.types.str;
    default = null;
    example = "/persistent";
    description = ''
      The file system where an ephemeral root keeps its state, which preservation brings back at boot; null for a root
      that keeps its state. Only the machine id and the ssh host keys are kept by default: modules and hosts add what
      they need to preservation.preserveAt.<stateRoot>. deploy.nu recreates those paths below /mnt before nixos-install.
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
    preservation.preserveAt.${cfg.stateRoot}.files = [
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
  };
}
