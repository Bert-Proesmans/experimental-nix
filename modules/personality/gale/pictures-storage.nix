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

  # ERROR; rclone refuses all of /etc/ssh/ssh_known_hosts over the one host key type that its SSH library lacks, so it
  # gets a file of its own.
  # couldn't parse known_hosts_file: knownhosts: /etc/ssh/ssh_known_hosts:5: ssh: unknown key algorithm: ssh-mldsa44-ed25519
  #
  # NOTE; Empty until deploy.nu has installed buddy, and rclone then refuses to connect.
  knownHosts = pkgs.writeText "buddy-known-hosts" (
    assert buddy.services.ssh.port == 22; # Any other port is written as [address]:port
    lib.concatMapStrings (key: "${buddy.tailscaleAddress} ${key}\n") (
      lib.filter (
        key: lib.hasPrefix "ssh-ed25519 " key || lib.hasPrefix "ssh-rsa " key
      ) buddy.sshHostPublicKeys
    )
  );

  # NOTE; Holds no secrets, so it lives in the nix store: the private key is a credential of the units below.
  rcloneConfig = pkgs.writeText "rclone.conf" ''
    [buddy]
    type = sftp
    host = ${buddy.tailscaleAddress}
    user = gale
    key_file = ''${CREDENTIALS_DIRECTORY}/${config.proesmans.secrets.buddy-ssh-key.name}
    known_hosts_file = ${knownHosts}
    # buddy offers SFTP only, so rclone must leave out the shell commands it would run there.
    shell_type = none
    md5sum_command = none
    sha1sum_command = none
    disable_hashcheck = true
  '';
in
{
  # NOTE; The ids of immich on freddy, which buddy also gives to the files (modules/personality/buddy/pictures.nix).
  users.users.immich.uid = 987;
  users.groups.immich.gid = 983;

  proesmans.secrets.buddy-ssh-key = {
    generate = "ssh-key";
  };

  # NOTE; Outside the backup: buddy holds the media, this only holds what is on its way there or was read recently.
  #
  # WARN; An upload lies here whole until buddy has it. The quota of encryptionroot minus the reservation of postgres
  # leaves 6 GiB (filesystems.nix), so a larger video fails, whatever nginx lets through.
  disko.devices.zpool.zroot.datasets."encryptionroot/immich-storage" = {
    type = "zfs_fs";
    options.mountpoint = cachePath;
  };

  systemd.services.immich-storage = {
    description = "Immich media on buddy";
    documentation = [ "man:rclone(1)" ];
    wantedBy = [ "multi-user.target" ];
    wants = [ "network-online.target" ];
    after = [
      "network-online.target"
      config.systemd.services.tailscaled.name
    ];
    secrets = [ config.proesmans.secrets.buddy-ssh-key.name ];
    # Keep trying for as long as buddy is offline.
    startLimitIntervalSec = 0;
    # WARN; Without the dataset, the cache would fill the tmpfs root.
    unitConfig.AssertPathIsMountPoint = cachePath;
    serviceConfig = {
      Type = "notify"; # Active means mounted
      # Only root enters the empty directory below the mount, so nothing writes there while buddy is offline.
      ExecStartPre = "${lib.getExe' pkgs.coreutils "mkdir"} --parents --mode=0000 ${immichStatePath}";
      ExecStart = utils.escapeSystemdExecArgs [
        (lib.getExe pkgs.rclone)
        "mount"
        "buddy:/storage/immich"
        immichStatePath
        "--config=${rcloneConfig}"
        "--log-systemd"
        "--log-level=INFO"
        "--contimeout=60s" # Connection setup
        "--timeout=15s" # Idle connection
        # The mount shows every file as owned by immich. The kernel then checks the permissions, because allow-other
        # alone opens the pictures to every account of this host.
        # NOTE; rclone only takes numeric ids.
        "--allow-other"
        "--default-permissions"
        "--uid=${toString config.users.users.immich.uid}"
        "--gid=${toString config.users.groups.immich.gid}"
        "--umask=0077"
        "--cache-dir=${cachePath}"
        # Files are read and written locally, uploads continue in the background and after a restart.
        "--vfs-cache-mode=full"
        # NOTE; Files that are open or waiting for upload stay, so the cache can grow past this for a while.
        "--vfs-cache-max-size=4G"
        "--vfs-cache-max-age=48h"
        "--vfs-write-back=5s" # Wait after the last close before the upload starts
        # A fixed size answers statfs without asking buddy, which hangs while it is offline.
        "--vfs-disk-space-total-size=5T"
        # Small parallel reads keep the connection responsive on the ~5 Mbps uplink of buddy.
        "--vfs-read-chunk-size=512K"
        "--vfs-read-chunk-streams=4"
      ];
      # Starts Immich again after buddy was gone, because bindsTo stopped it.
      # WARN; Keep this out of wants=: that also asks for Immich while the mount is still failing, whose own dependency
      # then restarts the mount right away, without RestartSec between the tries.
      ExecStartPost = "${lib.getExe' config.systemd.package "systemctl"} start --no-block ${config.systemd.services.immich-server.name}";
      # A killed rclone leaves a dead mount behind that blocks the next start.
      ExecStopPost = "-${lib.getExe' pkgs.util-linux "umount"} --lazy --quiet ${immichStatePath}";
      Restart = "always";
      RestartSec = "30s";
      TimeoutStopSec = "3min";
    };
  };

  systemd.services.immich-external-storage = {
    description = "Immich external libraries on buddy";
    documentation = [ "man:rclone(1)" ];
    wantedBy = [ "multi-user.target" ];
    wants = [ "network-online.target" ];
    after = [
      "network-online.target"
      config.systemd.services.tailscaled.name
    ];
    secrets = [ config.proesmans.secrets.buddy-ssh-key.name ];
    # Keep trying for as long as buddy is offline.
    startLimitIntervalSec = 0;
    serviceConfig = {
      Type = "notify"; # Active means mounted
      ExecStartPre = "${lib.getExe' pkgs.coreutils "mkdir"} --parents --mode=0000 ${immichExternalStatePath}";
      ExecStart = utils.escapeSystemdExecArgs [
        (lib.getExe pkgs.rclone)
        "mount"
        "buddy:/storage/immich-external"
        immichExternalStatePath
        "--config=${rcloneConfig}"
        "--log-systemd"
        "--log-level=INFO"
        "--contimeout=60s" # Connection setup
        "--timeout=15s" # Idle connection
        "--allow-other"
        "--default-permissions"
        "--uid=${toString config.users.users.immich.uid}"
        "--gid=${toString config.users.groups.immich.gid}"
        "--umask=0077"
        "--read-only"
        "--vfs-cache-mode=off"
      ];
      ExecStopPost = "-${lib.getExe' pkgs.util-linux "umount"} --lazy --quiet ${immichExternalStatePath}";
      Restart = "always";
      RestartSec = "30s";
    };
  };

  systemd.services.immich-server = lib.mkIf config.services.immich.enable {
    # NOTE; bindsTo starts the service that mounts, and stops Immich along with it. RequiresMountsFor alone only orders
    # after a mount that systemd already sees, because no mount unit exists that it could start.
    unitConfig.RequiresMountsFor =
      assert config.services.immich.mediaLocation == immichStatePath;
      [ immichStatePath ];
    bindsTo = [ config.systemd.services.immich-storage.name ];
    wants = [ config.systemd.services.immich-external-storage.name ];
    after = [
      config.systemd.services.immich-storage.name
      config.systemd.services.immich-external-storage.name
    ];
  };

  # Loaded before the kernel module lock (modules/lock-kernel-modules.nix).
  boot.kernelModules = [ "fuse" ];
}
