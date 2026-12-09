{ ... }:
{
  imports = [
    ./filesystems.nix
    ./hardware-configuration.nix
  ];

  proesmans.integrity.nixStore.enable = true;

  # TODO; Replace the examples with the real datasets of this host. They inherit the key of <pool>/encrypted, and ZFS
  # mounts them at their mountpoint property (filesystems.nix).
  disko.devices.zpool.data.datasets = {
    "encrypted/logs" = {
      type = "zfs_fs";
      options.mountpoint = "/srv/logs";
    };
    "encrypted/apps" = {
      type = "zfs_fs";
      options.mountpoint = "/srv/apps";
    };
  };

  services.openssh = {
    enable = true;
    allowSFTP = false;
    settings = {
      PasswordAuthentication = false;
      KbdInteractiveAuthentication = false;
      AuthenticationMethods = "publickey";
      AllowTcpForwarding = "no";
      X11Forwarding = false;
      AllowAgentForwarding = "no";
      AllowStreamLocalForwarding = "no";
    };
  };

  # Ignore below
  # Consistent defaults across all machine configurations.
  system.stateVersion = "26.05";
}
