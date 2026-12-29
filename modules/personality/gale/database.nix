{ config, lib, ... }:
let
  postgresStatePath = "/var/lib/postgresql";
in
{
  ## Postgres
  #
  # Data files and write-ahead log (WAL) share one dataset, so every snapshot of it is a consistent database.
  disko.devices.zpool.zroot.datasets."encryptionroot/postgres" = {
    type = "zfs_fs";
    options = {
      mountpoint = postgresStatePath;
      # WARN; Keep this a multiple of the page size of postgres (8K), full_page_writes = off below depends on it: ZFS
      # writes a record whole or leaves the old one.
      recordsize = "8K";
      # ERROR; Leave primarycache at its default. With "metadata" a repeated scan of a 256 MB table took 1.29 s, against
      # 0.40 s: postgres reads from the ARC whatever its own 128 MB (shared_buffers) misses.

      # Counts the snapshots too. Worst case, when everything was rewritten between two of them;
      #   - The live database, and the monthly snapshot
      #   - The last snapshots that buddy and beta pulled, held while they are offline
      #   - Changes of 2 days, ~1G
      # => fits a database of 3.5G. The one on freddy was 0.6G in 2026.
      quota = "15G";
    };
  };

  services.postgresql = {
    enable = true;
    # NOTE; The package follows system.stateVersion (v18), the extensions come with services.immich.
    #
    # Move the database over from freddy (v16) while Immich is stopped on both hosts, using;
    # freddy: sudo -u postgres pg_dump --clean --if-exists --create immich > immich.sql
    # gale: sudo -u postgres psql --set ON_ERROR_STOP=on postgres < immich.sql
    initdbArgs = [
      "--encoding=UTF8"
      # NOTE; Sorts by byte order like on freddy, so an update of the C library leaves the order of an index alone.
      "--no-locale"
    ];
    settings.full_page_writes = "off";
  };

  # WARN; Without the dataset, postgres would set up an empty database on the tmpfs root.
  systemd.services.postgresql.unitConfig.AssertPathIsMountPoint =
    assert lib.hasPrefix "${postgresStatePath}/" config.services.postgresql.dataDir;
    postgresStatePath;

  ## Redis
  #
  # Holds the job queues of Immich.
  preservation.preserveAt.${config.proesmans.ephemeral.stateRoot}.directories = [
    {
      directory =
        assert config.services.redis.servers.immich.settings.dir == "/var/lib/redis-immich";
        "/var/lib/redis-immich";
      inherit (config.services.redis.servers.immich) user group;
      mode = "0700";
    }
  ];
}
