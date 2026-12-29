{ config, lib, ... }:
let
  inherit (config.proesmans.facts) self;
  inherit (config.proesmans.facts.hosts) buddy;
  photos = "storage/backup/buddy/immich";
in
{
  # The database of gale
  imports = [ ../../backup/pull.nix ];

  # The second copy of the photos on buddy, readable with the zfs-key of buddy only.
  # SEEALSO; modules/personality/buddy/backup.nix, how to restore
  #
  # WARN; Make the first copy by hand, before facts.nix has a tailscaleAddress! syncoid starts over after an
  # interruption, and pulls over the uplink of buddy (~5 Mbps), which the viewers of the pictures share: ~40 days for 2 TiB.
  #
  # First copy while beta stands next to buddy, ~6 hours for 2 TiB on 1 Gbps. Run it on a workstation on that network that
  # logs in on both as bert-proesmans, because buddy accepts the account beta from the tailnet only. The data passes
  # through the workstation, encrypted. The history on beta starts with this one snapshot.
  #   1. Pick the newest snapshot, and hold it, so an interruption can last for days.
  #      ssh buddy.local zfs list -H -t snapshot -o name -s creation storage/encrypted/media/immich | tail -1
  #      ssh buddy.local sudo zfs hold syncoid_beta storage/encrypted/media/immich@<snapshot>
  #   2. Copy it.
  #      ssh buddy.local sudo zfs send --raw storage/encrypted/media/immich@<snapshot> | ssh beta.local sudo zfs receive -s storage/backup/buddy/immich
  #   3. After every interruption, continue.
  #      token=$(ssh beta.local zfs get -H -o value receive_resume_token storage/backup/buddy/immich)
  #      ssh buddy.local sudo zfs send -t "$token" | ssh beta.local sudo zfs receive -s storage/backup/buddy/immich
  #   4. Hold it on beta too.
  #      ssh beta.local sudo zfs hold syncoid_beta storage/backup/buddy/immich@<snapshot>
  #   5. Fill in the tailscaleAddress, and deploy beta, buddy and gale. Move beta once this shows a newer snapshot;
  #      ssh beta.local sudo systemctl start syncoid-buddy-immich
  #      ssh beta.local zfs list -t snapshot storage/backup/buddy/immich
  #
  # TODO; Enable together with the tailscaleAddress of beta (step 5), because the pull does not evaluate without the key
  # pair. Make it using;
  # maintainers/deploy.nu generate-secrets beta
  #
  # proesmans.secrets.buddy-ssh-key.generate = "ssh-key";
  services.syncoid.commands.buddy-immich = lib.mkIf (self.tailscaleAddress != null) {
    source = "beta@${buddy.tailscaleAddress}:storage/encrypted/media/immich";
    target = photos;
    sendOptions = "w"; # ra(w)
    sshKey = "\${CREDENTIALS_DIRECTORY}/${config.proesmans.secrets.buddy-ssh-key.name}";
    extraArgs = [ "--sshoption=HostKeyAlias=${buddy.services.ssh.host}" ]; # Name in programs.ssh.knownHosts
    service.secrets = [ config.proesmans.secrets.buddy-ssh-key.name ];
  };

  # NOTE; Whatever buddy sends, the older snapshots stay until their own age is up.
  services.sanoid.datasets.${photos} = {
    # WARN; Never take snapshots here: buddy can only continue from the last snapshot it sent.
    autosnap = false;
    autoprune = true;
    hourly = 24; # 1 day @ 1 hour rate
    daily = 14; # 2 weeks @ 1 day rate
    monthly = 12; # 1 year @ 1 month rate
  };

  disko.devices.zpool.storage.datasets."backup/buddy" = {
    type = "zfs_fs";
    options = {
      canmount = "off";
      # Leaves ~1T of the pool to the database, whatever buddy sends.
      quota = "6T";
    };
  };
}
