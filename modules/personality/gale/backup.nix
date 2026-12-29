{
  imports = [ ../../backup/source.nix ];

  proesmans.backup.source = {
    dataset = "zroot/encryptionroot/postgres";
    pullers = [
      "buddy"
      "beta"
    ];
  };

  # Snapshots of the database every 15 minutes. buddy and beta pull them over the tailnet, encrypted.
  # SEEALSO; modules/backup/pull.nix, the pulling side
  #
  # Restore as root using;
  #   1. Receive a snapshot next to the database, open it with volume-keys/zfs-key.age (decrypted with the master
  #      private key), and look inside before anything is destroyed. Both must fit in the pool.
  #      Pipe the output of the first command into the second, eg over ssh;
  #      buddy: zfs send --raw storage/backup/gale/postgres@<snapshot>
  #      gale: zfs receive -o mountpoint=/mnt/restored -o recordsize=8K zroot/encryptionroot/postgres-restored
  #      gale: zfs load-key -L file://<path of the key> zroot/encryptionroot/postgres-restored
  #      gale: zfs change-key -i zroot/encryptionroot/postgres-restored
  #      gale: zfs mount zroot/encryptionroot/postgres-restored
  #   2. Stop everything that uses the database, and swap the two.
  #      buddy, beta: systemctl stop syncoid-gale-postgres.timer
  #      gale: systemctl stop sanoid.timer immich-server postgresql.target
  #      gale: zfs set mountpoint=none zroot/encryptionroot/postgres
  #      gale: zfs rename zroot/encryptionroot/postgres zroot/encryptionroot/postgres-old
  #      gale: zfs rename zroot/encryptionroot/postgres-restored zroot/encryptionroot/postgres
  #      gale: zfs set mountpoint=/var/lib/postgresql zroot/encryptionroot/postgres
  #   3. Move the copies aside, because buddy and beta refuse the new key data of the restored database. The next pull
  #      makes a full copy.
  #      buddy, beta: zfs rename storage/backup/gale/postgres storage/backup/postgres-before-restore
  #   4. Start again.
  #      gale: systemctl restart zfs-backup-permissions
  #      gale: systemctl start postgresql.target immich-server sanoid.timer
  #      buddy, beta: systemctl start syncoid-gale-postgres.timer
  #   5. Drop the old database once the restored one works. The snapshots that buddy or beta still holds have a count above
  #      0 in the list.
  #      gale: zfs list -t snapshot -o name,userrefs zroot/encryptionroot/postgres-old
  #      gale: zfs release syncoid_buddy <held snapshot>
  #      gale: zfs release syncoid_beta <held snapshot>
  #      gale: zfs destroy -r zroot/encryptionroot/postgres-old
  #      gale: zfs set quota=15G zroot/encryptionroot/postgres
  #   6. Once buddy and beta have pulled a new copy: destroy the copies moved aside, because nothing prunes them.
  #      Release the held snapshot first, like in step 5.
  #      buddy, beta: zfs destroy -r storage/backup/postgres-before-restore
  #
  # WARN; deploy.nu reset-all-secrets deletes the zfs-key, and the next install of gale makes a new one. The copies on
  # buddy and beta only open with the old one: keep it, and the old master private key, for as long as you want those.
  services.sanoid = {
    enable = true;
    interval = "*:00/15";
    datasets."zroot/encryptionroot/postgres" = {
      autosnap = true;
      autoprune = true;
      # NOTE; Prunes whether or not the snapshots were pulled, else they fill the quota of the database while buddy or beta
      # is offline, and stop the database. syncoid holds the last one it pulled, so the next pull continues from
      # there. An outage of more than 2 days loses the restore points in between.
      # HELP; Lower this count when the quota gets tight.
      frequently = 192; # 2 days @ 15 mins rate
      hourly = 0; # none
      daily = 0; # none
      # WARN; Keeps the blocks of up to a month ago, at most one more copy of the database within the same quota.
      monthly = 1; # 1 month @ 1 month rate, buddy and beta keep more of them
    };
  };
}
