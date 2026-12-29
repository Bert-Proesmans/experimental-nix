{
  config,
  lib,
  pkgs,
  utils,
  ...
}:
let
  # WARN; The database of Immich stores these paths!
  immichStatePath = "/var/lib/immich";
  immichExternalStatePath = "/var/lib/immich-external"; # external libraries
  cachePath = "/var/cache/immich-storage";

  buddy = config.proesmans.facts.hosts.buddy;

  # NOTE; Holds no secrets, so it lives in the nix store: the private key is a credential of the unit below.
  #
  # WARN; rclone keeps the pending uploads in a cache directory named after this remote (buddy) and the path it mounts.
  # Renaming either one strands them.
  rcloneConfig = pkgs.writeText "rclone.conf" ''
    [buddy]
    type = sftp
    host = ${buddy.tailscaleAddress}
    port = ${toString buddy.services.ssh.port}
    user = gale
    key_file = ''${CREDENTIALS_DIRECTORY}/${config.proesmans.secrets.buddy-ssh-key.name}
    # ERROR; rclone refuses all of /etc/ssh/ssh_known_hosts over the ssh-mldsa44-ed25519 keys in it, so the sshd host key
    # of buddy stands here.
    #
    # WARN; An empty value turns the check of that key off. Until deploy.nu has installed buddy this holds "missing",
    # which rclone refuses to parse.
    host_keys = ${lib.findFirst (lib.hasPrefix "ssh-ed25519 ") "missing" buddy.sshHostPublicKeys}
    # buddy offers SFTP only, so rclone must leave out the shell commands it would run there
    shell_type = none
    # The number of 32 KiB requests in flight per file. The default of 64 fills the ~5 Mbps uplink of buddy with data
    # nobody asked for. In a VM at 5 Mbps and 15 ms, a seek in a video took 19 seconds and 18 MiB with 64, 6 seconds and
    # 8 MiB with 4.
    concurrency = 4
  '';
in
{
  # NOTE; The ids of immich on freddy, written out because rclone (below) only takes numbers.
  users.users.immich.uid = 987;
  users.groups.immich.gid = 983;

  proesmans.secrets.buddy-ssh-key = {
    generate = "ssh-key";
  };

  # NOTE; Outside the backup: buddy holds the media, this only holds what is on its way there or was read recently.
  #
  # WARN; A video of ~10 GiB or more fails, whatever nginx lets through: an upload lies here whole until buddy has it.
  disko.devices.zpool.zroot.datasets = {
    "encryptionroot/immich-storage" = {
      type = "zfs_fs";
      options = {
        mountpoint = cachePath;
        # Includes the files below. A full cache leaves the space of the database alone.
        quota = "10G";
        # ERROR; rclone deletes a pending upload when it cannot write the metadata of that file, eg over a full quota;
        # vfs cache: removed cache file as item.open failed on _createFile, remove cache data/metadata files
        # The metadata gets space of its own here, so it stays writable while the files below fill the quota.
        refreservation = "128M";
      };
    };
    # The files themselves
    "encryptionroot/immich-storage/vfs" = {
      type = "zfs_fs";
      options.mountpoint = "${cachePath}/vfs";
    };
  };

  systemd.services.immich-storage = {
    description = "Immich media on buddy";
    documentation = [ "man:rclone(1)" ];
    wantedBy = [ "multi-user.target" ];
    after = [ config.systemd.services.tailscaled.name ];
    secrets = [ config.proesmans.secrets.buddy-ssh-key.name ];
    # WARN; Without the datasets, the cache would fill the tmpfs root.
    unitConfig.AssertPathIsMountPoint = [
      cachePath
      "${cachePath}/vfs"
    ];
    serviceConfig = {
      Type = "notify"; # Active means mounted
      # Only root enters the empty directory below the mount, so Immich fails to write there once the mount is gone. This
      # runs before every start, because tmpfiles hands the directory to immich while nothing is mounted.
      ExecStartPre = "${lib.getExe' pkgs.coreutils "install"} --directory --owner=root --group=root --mode=0000 ${immichStatePath}";
      ExecStart = utils.escapeSystemdExecArgs [
        (lib.getExe pkgs.rclone)
        "mount"
        "buddy:/" # The Immich dataset, buddy shows nothing else
        immichStatePath
        "--config=${rcloneConfig}"
        "--log-level=INFO"
        "--timeout=15s" # Idle connection
        # The mount shows every file as owned by immich. The kernel then checks the permissions, because allow-other
        # alone opens the pictures to every account of this host.
        "--allow-other"
        "--default-permissions"
        "--uid=${toString config.users.users.immich.uid}"
        "--gid=${toString config.users.groups.immich.gid}"
        "--umask=0077"
        "--cache-dir=${cachePath}"
        # Files are read and written locally, uploads continue in the background and after a restart.
        # ERROR; Immich cannot take a new upload while buddy is offline, because it makes a directory for each one and
        # rclone creates directories on buddy at once.
        # mkdir: cannot create directory ‘/var/lib/immich/upload/newdir’: Input/output error
        #
        # WARN; A crash of this host loses the uploads of its last ~5 seconds, because rclone never flushes: fsync does
        # nothing on its mounts, and ZFS writes to the disk every 5 seconds. A power loss of buddy loses the same, because
        # rclone sees those files as uploaded.
        "--vfs-cache-mode=full"
        # NOTE; Files that are open or waiting for upload stay, so the cache can grow past this for a while.
        "--vfs-cache-max-size=8G"
        "--vfs-cache-max-age=48h"
        # The size of the first request, doubled for every next one. The default of 128M fetches more than anyone asked
        # for: a read of 1 MB and a seek transferred 3.1 MB, against 1.3 MB with 512K.
        "--vfs-read-chunk-size=512K"
      ];
      # Starts Immich again after the mount was gone, because bindsTo stopped it.
      # WARN; Keep this out of wants=: that also asks for Immich while the mount is still failing, whose own dependency
      # then restarts the mount right away, without RestartSec between the tries.
      ExecStartPost = "${lib.getExe' config.systemd.package "systemctl"} start --no-block ${config.systemd.services.immich-server.name}";
      # A killed rclone leaves a dead mount behind that blocks the next start.
      ExecStopPost = "-${lib.getExe' pkgs.util-linux "umount"} --lazy --quiet ${immichStatePath}";
      SuccessExitStatus = 143; # Exit code of rclone on SIGTERM
      # Keeps trying for as long as buddy is offline.
      Restart = "always";
      RestartSec = "30s";
    };
  };

  systemd.services.immich-server = {
    # NOTE; bindsTo starts the service that mounts, and stops Immich along with it. RequiresMountsFor has no mount unit to
    # start, so it only orders after a mount that systemd already sees.
    bindsTo = [ config.systemd.services.immich-storage.name ];
    after = [ config.systemd.services.immich-storage.name ];
    # The external libraries lie on the same mount. Immich reads them through the path in its database, which is
    # read-only here.
    serviceConfig.BindReadOnlyPaths =
      assert config.services.immich.mediaLocation == immichStatePath;
      "${immichStatePath}/external:${immichExternalStatePath}";
  };

  # Loaded before the kernel module lock (modules/personality/common.nix).
  boot.kernelModules = [ "fuse" ];
}
