{ config, lib, ... }:
let
  inherit (config.proesmans.facts) self;
  inherit (config.proesmans.facts.hosts) gale;

  # NOTE; gale without tailscaleAddress has not joined the tailnet yet: the sink appears once its facts.nix has one.
  receives = gale.tailscaleAddress != null;
in
{
  # Snapshots of the media, and the landing zone for the database of gale, which arrives over the tailnet.
  # SEEALSO; modules/personality/gale/backup.nix, the sending side
  #
  # WARN; The media have no second copy: the snapshots bring back deleted files, a lost pool loses everything.
  #
  # Check using;
  # sudo zrepl status
  services.zrepl = {
    enable = true;
    settings.jobs = [
      {
        name = "media";
        type = "snap";
        filesystems = {
          "storage/encrypted/media/immich<" = true;
          "storage/encrypted/media/immich-external<" = true;
        };
        snapshotting = {
          type = "periodic";
          prefix = "zrepl_";
          interval = "1h";
        };
        pruning.keep = [
          {
            type = "grid";
            grid = "24x1h | 14x1d"; # 1 day, then 2 weeks
            regex = "^zrepl_";
          }
        ];
      }
    ]
    ++ lib.optional receives {
      name = "gale_sink";
      type = "sink";
      serve = {
        type = "tcp";
        listen = "${self.services.zrepl.host}:${toString self.services.zrepl.port}"; # Opened through facts.nix
        listen_freebind = true; # The address only exists once tailscaled has connected
        clients.${gale.tailscaleAddress} = "gale"; # Lands in storage/backup/gale
      };
      # WARN; Never take snapshots below it: gale can only send to a dataset whose last snapshot is its own.
      root_fs = "storage/backup";
      recv = {
        # The parents of the received datasets stay unencrypted, because this host has no key of gale.
        placeholder.encryption = "off";
        # Inherit mountpoint=none, so a backup never mounts over a path of this host.
        properties."inherit" = [ "mountpoint" ];
      };
    };
  };
}
