# The backup of gale, and what every host that pulls backups shares.
{
  config,
  lib,
  pkgs,
  ...
}:
let
  inherit (config.networking) hostName;
  inherit (config.proesmans.facts) self;
  inherit (config.proesmans.facts.hosts) gale;
  galeBackup = "storage/backup/gale/postgres";

  checkPull =
    target:
    pkgs.writeShellApplication {
      name = "check-pull";
      runtimeInputs = [ config.boot.zfs.package ];
      text = ''
        # WARN; syncoid forgets the older hold when a pull breaks halfway, and sanoid cannot prune a held snapshot.
        zfs list -H -t snapshot -o name -s createtxg ${target} | xargs --delimiter='\n' zfs holds -H |
          sed --quiet 's/\tsyncoid_${hostName}\t.*//p' | head --lines=-1 |
          xargs --delimiter='\n' --no-run-if-empty zfs release syncoid_${hostName}

        # A pull also succeeds when the other host takes no snapshots anymore.
        # NOTE; ZFS records this time by the clock of this host, whatever the date of the snapshot.
        changed=$(zfs get -Hp -o value snapshots_changed ${target})
        if [ $(($(date +%s) - changed)) -gt 7200 ]; then
          echo "<3>The last new snapshot in ${target} came at $(date --date="@$changed")"
          exit 1
        fi
      '';
    };
in
{
  imports = [ ../zfs-key-guard.nix ];

  services.sanoid = {
    enable = true;
    # NOTE; Whatever gale sends, its older snapshots stay until their own age is up: dates and names of new ones do not
    # count, and more of them only delay the pruning.
    datasets.${galeBackup} = {
      # WARN; Never take snapshots here: gale can only continue from the last snapshot it sent.
      autosnap = false;
      autoprune = true;
      frequently = 1344; # 14 days @ 15 mins rate
      hourly = 0; # none
      daily = 0; # none
      monthly = 12; # 1 year @ 1 month rate
    };
  };

  # Copies of the database snapshots on gale. The pull appears once facts.nix of both hosts has a tailscaleAddress.
  # SEEALSO; modules/personality/gale/backup.nix, how to restore
  #
  # NOTE; Root on gale can stop the backups, but cannot delete a copy, nor lock one with a new encryption key.
  # SEEALSO; modules/zfs-key-guard.nix, what to do when a pull fails on a new key
  #
  # Check using;
  # sudo systemctl start syncoid-gale-postgres && zfs list -t snapshot ${galeBackup}
  #
  # TODO; Enable together with the tailscaleAddress of gale, because the pull does not evaluate without the key pair. Make
  # one for each host using;
  # maintainers/deploy.nu generate-secrets buddy
  # maintainers/deploy.nu generate-secrets beta
  #
  # proesmans.secrets.gale-ssh-key.generate = "ssh-key";
  services.syncoid = {
    enable = true;
    interval = "hourly";
    localTargetAllow = [
      "receive:append" # Adds snapshots, never replaces or destroys them. Requires create and mount
      "create"
      "mount"
      "hold"
      "release"
    ];
    commonArgs = [
      "--no-sync-snap" # Sends the snapshots of sanoid
      # Holds the last pulled snapshot on both hosts, so an outage of any length continues from there.
      #
      # WARN; A pull that breaks halfway leaves newer snapshots here without a hold. When the source prunes those before
      # the next pull (gale: 2 days, buddy: 14 days), every pull fails until this host goes back to a snapshot that the
      # source still has.
      # Recover using;
      # sudo zfs rollback -r <target>@<snapshot>
      #
      # WARN; A snapshot dated in the future (wrong clock on the source) ends the pulls, because syncoid sorts by date.
      # If the source took another snapshot after it, they fail at once.
      # If it is the last one, they fail from 2 hours later (checkPull).
      # Recover using;
      #   1. Destroy the snapshot on the source using;
      #      sudo zfs release syncoid_<this host> <snapshot>; sudo zfs destroy <snapshot>
      #   2. If it arrived here, go back to the snapshot before it using;
      #      sudo zfs release syncoid_<this host> <snapshot>; sudo zfs rollback -r <previous snapshot>
      "--use-hold"
      "--no-rollback" # Not permitted, see localTargetAllow
      # An interrupted transfer starts over. Continuing it takes the same snapshot on the source, and getting rid of it a
      # permission to destroy.
      "--no-resume"
      "--compress=none" # Encrypted data does not compress
      "--sshoption=ServerAliveInterval=60" # Notices a dead connection
    ];
    commands = lib.mkIf (self.tailscaleAddress != null && gale.tailscaleAddress != null) {
      gale-postgres = {
        source = "${hostName}@${gale.tailscaleAddress}:zroot/encryptionroot/postgres";
        target = galeBackup;
        sendOptions = "w"; # ra(w)
        sshKey = "\${CREDENTIALS_DIRECTORY}/${config.proesmans.secrets.gale-ssh-key.name}";
        extraArgs = [ "--sshoption=HostKeyAlias=${gale.services.ssh.host}" ]; # Name in programs.ssh.knownHosts
        service.secrets = [ config.proesmans.secrets.gale-ssh-key.name ];
      };
    };
  };

  systemd.services = lib.mapAttrs' (
    name: command:
    lib.nameValuePair "syncoid-${name}" {
      # The boot health check ends first, so an offline source leaves the new generation healthy.
      after = [ "boot-complete.target" ];
      serviceConfig = {
        Type = "oneshot"; # Runs ExecStartPost after the pull
        # NOTE; Must run as root (+), because the sandbox of syncoid leaves other commands without a directory to run in.
        ExecStartPost = "+${lib.getExe (checkPull command.target)}";
      };
    }
  ) config.services.syncoid.commands;

  disko.devices.zpool.storage.datasets."backup/gale" = {
    type = "zfs_fs";
    options = {
      canmount = "off";
      # Back of envelope calculation;
      #   - A copy takes ~2.6x its size on gale, because blocks of 4K are small for raidz1 with sectors of 8K.
      #   - 4G database x 2.6 x 13 copies (12 monthlies + the last one), each rewritten in full
      # => ~140G, plus 14 days of changes
      quota = "200G";
    };
  };
}
