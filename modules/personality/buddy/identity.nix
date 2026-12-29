{
  config,
  pkgs,
  proesmansLib,
  ...
}:
let
  # WARN; Kanidm fixes this path!
  kanidmStatePath = builtins.dirOf config.services.kanidm.server.settings.db_path;
  certificate = config.security.acme.certs."alpha.idm.proesmans.eu";
  inherit (config.proesmans.facts.self) services;
in
{
  # The writable Kanidm. Every other instance pulls from it and refuses changes.
  #
  # Bring the database over using;
  #   1. Stop the old server, and copy its whole directory. The WAL file belongs to the database.
  #      old buddy: sudo systemctl stop kanidm
  #      old buddy: sudo tar --create --file=kanidm.tar --directory=/var/lib/kanidm .
  #   2. Unpack it on this host, and start.
  #      buddy: sudo tar --extract --file=kanidm.tar --directory=/var/lib/kanidm
  #      buddy: sudo chown --recursive kanidm:kanidm /var/lib/kanidm
  #      buddy: sudo systemctl start kanidm
  # The database holds the domain and server ids, the replication key and the client secrets, so the read-only copies
  # continue as if nothing changed.
  #
  # Restoring an older copy, eg from beta (backup.nix), leaves the read-only copies ahead of this server. They keep their
  # data and follow no change until each one is refreshed using;
  # sudo -u kanidm kanidmd scripting refresh-replication-consumer -c /etc/kanidm/server.toml
  services.kanidm = {
    # WARN; Replication stops while the read-only copies run another minor version. Upgrade one minor version at a time,
    # and upgrade the copies right after.
    #
    # TODO; Upgrade to kanidm_1_12 when the read-only copies can follow, then drop the override. nixpkgs refuses
    # end-of-life versions.
    package = pkgs.kanidm_1_11.overrideAttrs (previous: {
      meta = previous.meta // {
        knownVulnerabilities = [ ];
      };
    });

    server.enable = true;
    server.settings = {
      bindaddress = "0.0.0.0:${toString services.kanidm.port}";
      # HELP; Every instance has the same domain and origin. Clients match the origin exactly.
      domain = "idm.proesmans.eu";
      origin = "https://idm.proesmans.eu";
      db_fs_type = "zfs"; # Pages of 64K
      online_backup.enabled = false; # ZFS snapshots, backup.nix

      # The load balancers 01-fart and 02-fart put the address of the visitor in front of the connection.
      http_client_address_info.proxy-v2 = [
        "100.127.116.49"
        "100.97.91.109"
      ];

      tls_chain = "${certificate.directory}/fullchain.pem";
      tls_key = "${certificate.directory}/key.pem";

      role = "WriteReplica";
      replication = {
        bindaddress = "0.0.0.0:${toString services.kanidm-replication.port}";
        # WARN; The replication certificate names this address, and freddy pins that certificate!
        origin = proesmansLib.uri services.kanidm-replication;

        # freddy
        "repl://100.106.207.116:8444" = {
          type = "allow-pull";
          # WARN; Expires on 2029-12-07!
          # Renew on freddy, then copy it here, using;
          # sudo -u kanidm kanidmd scripting renew-replication-certificate -c /etc/kanidm/server.toml
          consumer_cert = "MIIB9jCCAZygAwIBAgIBATAKBggqhkjOPQQDAjBMMRswGQYDVQQKDBJLYW5pZG0gUmVwbGljYXRpb24xLTArBgNVBAMMJDRhOTAyYzQxLWQwZGMtNGFmYy05Mzk4LWVlNjU1MzVhNDkwYzAeFw0yNTEyMDcyMTQwMjZaFw0yOTEyMDcyMTQwMjZaMEwxGzAZBgNVBAoMEkthbmlkbSBSZXBsaWNhdGlvbjEtMCsGA1UEAwwkNGE5MDJjNDEtZDBkYy00YWZjLTkzOTgtZWU2NTUzNWE0OTBjMFkwEwYHKoZIzj0CAQYIKoZIzj0DAQcDQgAEQrDNQOF2bGUqHSoLMERd-ik2lNVCAN61bIdtL5ZGBjsFd6U7Dj6eKHU-7UUPsIuodh1-ZaO9ay6sYG3NijDj8qNvMG0wDAYDVR0TAQH_BAIwADAOBgNVHQ8BAf8EBAMCBaAwHQYDVR0lBBYwFAYIKwYBBQUHAwEGCCsGAQUFBwMCMB0GA1UdDgQWBBTaOaPuXmtLDTJVv--VYBiQr9gHCTAPBgNVHREECDAGhwRkas90MAoGCCqGSM49BAMCA0gAMEUCIQDTbD5-yuqI4El3afCKy7afZAyE_GTfKqe_ePapEm6DXgIgfs99olCFJUaxjdiGi5POl7MWGJ_bTgnHS__i-wI-gvo=";
        };
      };
    };

    client.enable = true;
    client.settings.uri = "https://alpha.idm.proesmans.eu";

    # The database holds the secrets of the OAuth2 clients. Read or replace one using;
    # kanidm system oauth2 show-basic-secret photos
    # kanidm system oauth2 reset-basic-secret photos
    #
    # NOTE; Every start gives idm_admin a new random password. Get one to log in with using;
    # sudo -u kanidm kanidmd scripting recover-account -c /etc/kanidm/server.toml idm_admin
    provision = {
      enable = true;
      acceptInvalidCerts = true; # Talks to localhost, which the certificate does not name

      # WARN; Provisioning deletes every person it made before and no longer finds here, and the undeclared members of the
      # groups below!
      extraJsonFile = "/run/credentials/kanidm.service/${config.proesmans.secrets.kanidm-extra.name}";

      groups = {
        # ERROR; Do not declare idm_all_persons, provisioning attempts to delete all its members.

        "idm_service_desk" = { }; # Builtin, resets the credentials of others
        "debug.users" = { };
        "household.alpha" = { };
        "household.beta" = { };
        "immich.access" = { };
        "immich.quota.large" = { };
        "forgejo.users" = { };
        "forgejo.admins" = { };
      };
      persons."bert" = {
        displayName = "Bert Proesmans";
        mailAddresses = [ "bert@proesmans.eu" ];
        groups = [
          "idm_service_desk"
          "debug.users"
          "household.alpha"
          "immich.access"
          "immich.quota.large"
          "forgejo.users"
        ];
      };
      # Holds shared resources
      persons."proesmans-hub" = {
        displayName = "Proesmans HUB";
        mailAddresses = [ "proesmans@hub.proesmans.eu" ];
        groups = [ "immich.access" ];
      };

      systems.oauth2."photos" = {
        displayName = "Pictures";
        originLanding = "https://pictures.proesmans.eu/auth/login?autoLaunch=1";
        originUrl = [
          "https://pictures.proesmans.eu/auth/login"
          "https://alpha.pictures.proesmans.eu/auth/login"
          "https://omega.pictures.proesmans.eu/auth/login"
          "app.immich:///oauth-callback"
        ];
        # bert@proesmans.eu -> bert
        preferShortUsername = true;
        enableLegacyCrypto = true; # RS256
        scopeMaps."immich.access" = [
          "openid"
          "email"
          "profile"
        ];
        # NOTE; Immich ONLY applies this claim during account creation!
        claimMaps."immich_quota" = {
          joinType = "ssv"; # Immich requires a string
          valuesByGroup."immich.quota.large" = [ "1000" ]; # GB
        };
      };

      systems.oauth2."bookstack" = {
        displayName = "Wiki";
        # WARN; URLs must end with a forward slash if the path is empty!
        originLanding = "https://wiki.proesmans.eu/";
        originUrl = [
          "https://wiki.proesmans.eu/oidc/callback"
          "https://omega.wiki.proesmans.eu/oidc/callback"
        ];
        enableLegacyCrypto = true; # RS256
        scopeMaps."idm_all_persons" = [
          "openid"
          "email"
          "profile"
          "groups"
        ];
      };

      systems.oauth2."status" = {
        displayName = "Health dashboard";
        originLanding = "https://status.proesmans.eu/";
        originUrl = [
          "https://status.proesmans.eu/authorization-code/callback"
          "https://omega.status.proesmans.eu/authorization-code/callback"
        ];
        # ERROR; Gatus does not support PKCE.
        allowInsecureClientDisablePkce = true;
        scopeMaps."idm_all_persons" = [ "openid" ];
      };

      systems.oauth2."passwords" = {
        displayName = "Password manager";
        originLanding = "https://passwords.proesmans.eu/";
        originUrl = [
          "https://passwords.proesmans.eu/identity/connect/oidc-signin"
          "https://omega.passwords.proesmans.eu/identity/connect/oidc-signin"
        ];
        scopeMaps."idm_all_persons" = [
          "openid"
          "email"
          "profile"
          "offline_access" # Refresh token, ties the session to the lifetime of the account
        ];
      };

      systems.oauth2."gateway" = {
        displayName = "Security service";
        originLanding = "https://vouch.debug.localhost/";
        originUrl = [ "https://vouch.debug.localhost/auth" ];
        scopeMaps."debug.users" = [
          "openid"
          "email"
          "profile"
          "offline_access"
        ];
      };

      systems.oauth2."codeforge" = {
        displayName = "Code forge";
        originLanding = "https://forge.proesmans.eu/";
        originUrl = [
          "https://forge.proesmans.eu/user/oauth2/kanidm/callback"
          "https://omega.forge.proesmans.eu/user/oauth2/kanidm/callback"
        ];
        preferShortUsername = true; # Forgejo refuses an @ in the name
        scopeMaps."forgejo.users" = [
          "openid"
          "email"
          "profile"
          "ssh_publickeys"
        ];
        scopeMaps."forgejo.admins" = [ "admin" ];
      };
    };
  };

  # The other persons and the members of the groups, as JSON of kanidm-provision.
  # REF; https://github.com/oddlama/kanidm-provision?tab=readme-ov-file#json-schema
  #
  # ERROR; Membership goes in the toplevel "groups", because groups are provisioned after persons.
  # eg {"groups":{"immich.access":{"members":["ann"]}},"persons":{"ann":{"displayName":"Ann","present":true}}}
  proesmans.secrets.kanidm-extra = {
    rotate = "Yourself: the persons and group members to add, as JSON";
  };

  security.acme.certs."alpha.idm.proesmans.eu" = {
    extraDomainNames = [ "idm.proesmans.eu" ];
    group = config.users.groups.kanidm.name;
    reloadServices = [ config.systemd.services.kanidm.name ];
  };

  systemd.services.kanidm = {
    requires = [ "acme-${certificate.domain}.service" ];
    after = [ "acme-${certificate.domain}.service" ];
    secrets = [ config.proesmans.secrets.kanidm-extra.name ];
    # WARN; Without its database Kanidm starts as a new and empty domain!
    # Holds the server back until the restore, and when the dataset is not mounted.
    unitConfig.AssertPathExists = config.services.kanidm.server.settings.db_path;
  };

  disko.devices.zpool.storage.datasets."encrypted/sqlite" = {
    type = "zfs_fs";
    options = {
      canmount = "off";
      recordsize = "64K"; # One page of SQLite, see db_fs_type
    };
  };
  disko.devices.zpool.storage.datasets."encrypted/sqlite/kanidm" = {
    type = "zfs_fs";
    options.mountpoint = kanidmStatePath;
    options.refquota = "1G";
  };
}
