{ config, lib, ... }:
let
  token = config.proesmans.secrets.cloudflare-proesmans-key;

  # The services of the whole fleet with an IPv6 address, one entry per DNS name.
  records = lib.pipe config.proesmans.facts.hosts [
    lib.attrValues
    (lib.concatMap (host: lib.attrValues host.services))
    (lib.filter (service: service.ipv6 != null))
    (map (service: {
      inherit (service) host ipv6;
    }))
    lib.unique
  ];

  # The updater wants an address in two halves: the subnet once, the other four groups per name.
  groups = record: lib.splitString ":" record.ipv6;
  subnets = lib.unique (map (record: lib.concatStringsSep ":" (lib.take 4 (groups record))) records);
  hostId = record: "0:0:0:0:${lib.concatStringsSep ":" (lib.drop 4 (groups record))}";
in
{
  # NOTE; An outage of Cloudflare or a refused token shows only in the journal. The unit stays active, and tries again
  # every 5 minutes.
  #
  # WARN; The updater keeps the record of a service that left the facts.
  # Delete it in the Cloudflare console, search on the comment below.
  services.cloudflare-ddns = {
    enable = records != [ ];
    credentialsFile = "/dev/null"; # Required, the token comes as a credential
    provider.ipv4 = "none";
    provider.ipv6 =
      assert lib.length subnets == 1;
      "static:${lib.head subnets}::/64";
    # eg pictures.proesmans.eu{hostid6=0:0:0:0:3::443}
    ip6Domains =
      assert lib.allUnique (map (record: record.host) records);
      map (record: "${record.host}{hostid6=${hostId record}}") records;
    recordComment = "Managed by cloudflare-ddns on gale";
  };
  systemd.services.cloudflare-ddns = lib.mkIf config.services.cloudflare-ddns.enable {
    secrets = [ token.name ]; # DNS WRITE on zone proesmans.eu
    environment = {
      CLOUDFLARE_API_TOKEN_FILE = "%d/${token.name}";
      # NOTE; The updater changes and deletes only the records with this comment.
      # WARN; Visitors reach either address when a handmade AAAA record has the same name!
      # Delete the handmade record before setting ipv6Suffix of the service.
      MANAGED_RECORDS_COMMENT_REGEX = "^${config.services.cloudflare-ddns.recordComment}$";
    };
  };
}
