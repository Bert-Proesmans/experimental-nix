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
      Whether to keep /var/lib/systemd (the random seed, the timer stamps), /var/lib/nixos (the allocated uids and gids,
      so files on the state root keep their owner) and /var/log (the journal, cap it with
      services.journald.settings.Journal).
    '';
  };

  config = lib.mkIf (cfg.stateRoot != null) {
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
          how = "symlink";
          configureParent = true;
          # Creates the file empty when it is missing. The first boot fills it: PID 1 generates an id and writes it
          # through the symlink, straight to the state root.
          # WARN; D-Bus breaks if this symlink points to nothing.
          #
          # NOTE; Decision(2026-12-25): units that only run at the first boot (ConditionFirstBoot=yes) are not supported
          # on a host with an ephemeral root, they never run. An empty file means "not the first boot" to systemd.
          # The alternative is a file with the text "uninitialized", as the preservation examples do. systemd then keeps
          # the id in RAM until those units are done, which takes an override of systemd-machine-id-commit.service to
          # get it to the state root. No host has a unit that needs it, and deploy.nu installs a host with its id
          # already in place.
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
