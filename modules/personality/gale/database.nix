{ config, lib, ... }:
let
  postgresStatePath = "/var/lib/postgresql";
  stateRoot = config.proesmans.ephemeral.stateRoot;
in
{
  ## Postgres
  #
  # Data files and write-ahead log (WAL) share one dataset, so every snapshot of it is a consistent database.
  disko.devices.zpool.zroot.datasets."encryptionroot/postgres" = {
    type = "zfs_fs";
    options = {
      mountpoint = postgresStatePath;
      # WARN; Keep this equal to the page size of postgres (8K). ZFS writes a record whole or leaves the old one, which
      # makes full_page_writes = off below safe.
      recordsize = "8K";
      # Postgres caches the data itself (shared_buffers + page cache), the ARC keeps the metadata.
      primarycache = "metadata";
      # Guaranteed space within the quota of encryptionroot: a full media cache leaves the database running.
      reservation = "4G";
    };
  };

  services.postgresql = {
    enable = true;
    enableTCPIP = false; # Unix socket only
    # NOTE; The package follows system.stateVersion (v18), the extensions come with services.immich. freddy runs v16:
    # move the data over with pg_dumpall, whose dump a newer version reads.
    initdbArgs = [
      "--encoding=UTF8"
      # NOTE; Sorts by byte order like on freddy, because an update of the C library then never changes the order of an
      # index.
      "--no-locale"
    ];
    settings.full_page_writes = "off";
  };

  systemd.services.postgresql = lib.mkIf config.services.postgresql.enable {
    # WARN; Without the dataset, postgres would set up an empty database on the tmpfs root.
    unitConfig.AssertPathIsMountPoint =
      assert lib.hasPrefix "${postgresStatePath}/" config.services.postgresql.dataDir;
      postgresStatePath;
  };

  ## Redis
  #
  # Holds the job queues of Immich.
  preservation.preserveAt.${stateRoot}.directories = [
    {
      directory =
        assert config.services.redis.servers.immich.settings.dir == "/var/lib/redis-immich";
        "/var/lib/redis-immich";
      user = config.services.redis.servers.immich.user;
      group = config.services.redis.servers.immich.group;
      mode = "0700";
    }
  ];
}
