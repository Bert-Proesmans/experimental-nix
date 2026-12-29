{
  imports = [ ../../encrypt/storage.nix ];

  # Required by ZFS; must be unique per host (8 hex digits).
  # Generate using;
  # openssl rand -hex 4
  networking.hostId = "d918f084";

  # TODO; Fill in the disks of beta, find their names on the installer using;
  # ls -l /dev/disk/by-id/
  #
  # WARN; Fill in all four at once. An install stops at the first TODO, and disk main is wiped before the HDDs.
  disko.devices.disk = {
    main.device = "/dev/disk/by-id/TODO-main";
    storage-one.device = "/dev/disk/by-id/TODO-storage-one";
    storage-two.device = "/dev/disk/by-id/TODO-storage-two";
    storage-three.device = "/dev/disk/by-id/TODO-storage-three";
  };
}
