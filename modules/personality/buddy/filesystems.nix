let
  slogDisk = "/dev/disk/by-id/ata-M4-CT128M4SSD2_00000000114708FF549B";
in
{
  imports = [ ../../encrypt/storage.nix ];

  # Required by ZFS; must be unique per host (8 hex digits). Taken from buddy in the reference configuration.
  networking.hostId = "525346fb";

  disko.devices = {
    disk.main.device = "/dev/disk/by-id/nvme-INTEL_SSDPEKKW256G7_BTPY64630GRV256D";

    # WARN; An install imports the pool of the reference configuration too. Before the first install, and once the media
    # are copied (pictures.nix), wipe the four disks from the installer using;
    #   1. Clear the ZFS labels: partition 3 of each HDD, partition 1 of the SLOG.
    #      sudo zpool labelclear -f <disk>-part<number>
    #   2. Drop the partition table of each disk.
    #      sudo wipefs --all <disk>
    disk.storage-one.device = "/dev/disk/by-id/ata-WDC_WD40EFPX-68C6CN0_WD-WX22D93FVL17";
    disk.storage-two.device = "/dev/disk/by-id/ata-WDC_WD40EFRX-68N32N0_WD-WCC7K3VE4XDK";
    disk.storage-three.device = "/dev/disk/by-id/ata-WDC_WD40EFRX-68N32N0_WD-WCC7K0EYF88K";

    # The separate intent log (SLOG) of pool storage. Synchronous writes are few here, but each one on the HDDs takes
    # log blocks from the pool and frees them again. The SLOG keeps that fragmentation out of the pool.
    # NOTE; 4 GiB holds a few transaction groups of synchronous writes. The rest of the SSD stays unpartitioned as spare
    # area.
    # WARN; When the SLOG dies, the pool continues with the ZIL on the HDDs, but the next boot does not import the pool
    # until the dead SLOG is removed: do step 3 below on buddy before that boot. When it dies during a crash, the
    # last synchronous writes are lost.
    #
    # WARN; Steps 2 to 4 only ran in a VM so far, without the partitions of disk main.
    #
    # Install buddy after the SLOG died using;
    #   1. Put the path of the new SLOG in this file. Without a new one, never ran yet, take out `disk.slog` and
    #      `mode.topology.log`.
    #   2. Run the install. It stops, because the pool does not import: import it by hand on the installer, and load its
    #      key.
    #      installer: sudo zpool import -N -f -m storage
    #      installer: sudo zfs load-key -L file:///tmp/zfs-key storage/encrypted
    #   3. Find the GUID of the dead SLOG and remove it.
    #      installer: sudo zpool status -g storage
    #      installer: sudo zpool remove storage <guid>
    #   4. Add the new SLOG, if there is one, and run the install again.
    #      installer: sudo zpool add storage log /dev/disk/by-partlabel/disk-slog-zfs
    #   5. Check that each disk is there and ONLINE.
    #      buddy: sudo zpool status storage
    #
    # SEEALSO; modules/encrypt/storage.nix, the steps for a dead HDD
    disk.slog = {
      type = "disk";
      device = slogDisk;
      destroy = false; # Like the HDDs
      # Discards the SSD when it is blank, like disk main.
      preCreateHook = ''
        if ! blkid ${slogDisk} >&2; then
          blkdiscard ${slogDisk}
        fi
      '';

      content = {
        type = "gpt";

        partitions.zfs = {
          size = "4G";
          content = {
            type = "zfs";
            pool = "storage";
          };
        };
      };
    };

    zpool.storage.mode.topology.log = [ { members = [ "slog" ]; } ];
    # Synchronous writes go to the SLOG whole, the HDDs only see the transaction group commit.
    zpool.storage.rootFsOptions.logbias = "latency";

    # Pictures, video, music. This dataset only passes on its properties, the ones below it get mounted.
    zpool.storage.datasets."encrypted/media" = {
      type = "zfs_fs";
      options = {
        canmount = "off";
        # The largest record that is a power of two below 10 MiB. One HDD seek (~10 ms) then reads a whole picture
        # instead of 64 records of 128K; reading 8M holds the disk ~50 ms. ZFS checksums and caches whole records.
        recordsize = "8M";
        # Media hardly compresses. ZFS gives up early on incompressible records, the sidecar files still gain.
        compression = "zstd-3";
      };
    };
  };
}
