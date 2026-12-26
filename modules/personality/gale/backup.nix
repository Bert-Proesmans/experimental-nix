{ config, ... }:
let
  buddy = config.proesmans.facts.hosts.buddy;
in
{
  # Snapshots of the database every 15 minutes, sent to buddy over the tailnet.
  # SEEALSO; modules/personality/buddy/backup.nix, the receiving side
  #
  # Check using;
  # sudo zrepl status
  services.zrepl = {
    enable = true;
    settings.jobs = [
      {
        name = "gale_to_buddy";
        type = "push";
        connect = {
          type = "tcp";
          address = "${buddy.services.zrepl.host}:${toString buddy.services.zrepl.port}";
        };
        filesystems = {
          # The encryption root of its children, so a full restore brings the key hierarchy back as it was.
          "zroot/encryptionroot" = true;
          "zroot/encryptionroot/postgres<" = true;
        };
        # NOTE; encrypted sends raw like send.raw, and refuses a dataset that is not encrypted.
        send.encrypted = true;
        snapshotting = {
          type = "periodic";
          prefix = "zrepl_";
          interval = "15m";
        };
        pruning = {
          keep_sender = [
            # WARN; Snapshots pile up while buddy is offline, within the quota of zroot/encryptionroot. A database that
            # runs out of space needs buddy back, or this rule dropped.
            { type = "not_replicated"; }
            {
              type = "grid";
              grid = "16x15m | 12x1h"; # 4 hours, then half a day
              regex = "^zrepl_";
            }
          ];
          keep_receiver = [
            {
              type = "grid";
              grid = "192x15m | 14x1d"; # 2 days, then 2 weeks
              regex = "^zrepl_";
            }
          ];
        };
      }
    ];
  };
}
