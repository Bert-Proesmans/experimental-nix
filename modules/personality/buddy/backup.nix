{
  imports = [
    ../../backup/pull.nix
    ../../backup/source.nix
  ];

  # The photos. beta pulls the snapshots over the tailnet, encrypted, once it has the first copy.
  # SEEALSO; modules/personality/beta/backup.nix, how to make the first copy
  #
  # Restore after buddy lost its pool, using;
  #   1. Bring beta next to the newly installed buddy, stop everything that uses the photos, and move the empty dataset
  #      of the install aside.
  #      gale: systemctl stop immich-storage
  #      beta: systemctl stop syncoid-buddy-immich.timer
  #      buddy: systemctl stop sanoid.timer
  #      buddy: zfs set mountpoint=none storage/encrypted/media/immich
  #      buddy: zfs rename storage/encrypted/media/immich storage/encrypted/media/immich-empty
  #   2. Copy the newest snapshot back, on the workstation. Continue an interruption like in the first copy, the other
  #      way around.
  #      ssh beta.local sudo zfs send --raw storage/backup/buddy/immich@<snapshot> | ssh buddy.local sudo zfs receive -s storage/encrypted/media/immich
  #   3. Open it with volume-keys/zfs-key.age of the lost buddy (decrypted with the master private key), and hand it over
  #      to the key of the new one.
  #      buddy: zfs load-key -L file://<path of the key> storage/encrypted/media/immich
  #      buddy: zfs change-key -i storage/encrypted/media/immich
  #      buddy: zfs set mountpoint=/storage/immich storage/encrypted/media/immich
  #   4. Look inside, and start again.
  #      buddy: systemctl restart zfs-backup-permissions immich-media-layout
  #      buddy: systemctl start sanoid.timer sanoid
  #      gale: systemctl start immich-storage
  #   5. beta refuses the new key data: accept it, as described in modules/zfs-key-guard.nix. Moving the copies aside
  #      would take a new first copy.
  #      beta: systemctl start syncoid-buddy-immich.timer
  #   6. Drop the empty dataset.
  #      buddy: zfs destroy -r storage/encrypted/media/immich-empty
  proesmans.backup.source = {
    dataset = "storage/encrypted/media/immich";
    pullers = [ "beta" ];
  };

  # Bring back deleted files, from any hour of the last 2 weeks, and up to a year back when a monthly snapshot has them.
  services.sanoid = {
    enable = true;
    # WARN; Sanoid prunes a snapshot once it is older than count x period and more than count of its type exist. The clock
    # of this host decides the age.
    # NOTE; Counts left out get the defaults of sanoid, not 0.
    datasets."storage/encrypted/media/immich" = {
      autosnap = true;
      autoprune = true;
      # NOTE; beta keeps 1 day of these. A pull that breaks halfway continues from one of them, up to 2 weeks later.
      hourly = 336; # 2 weeks @ 1 hour rate
      daily = 14; # 2 weeks @ 1 day rate
      # NOTE; A deleted file keeps its space until the last snapshot that has it is gone.
      monthly = 12; # 1 year @ 1 month rate
    };
  };
}
