{ config, lib, ... }:
let
  cfg = config.services.crowdsec;
  centralCredentialsPath = "${cfg.settings.config.config_paths.data_dir}/online_api_credentials.yaml";
in
{
  services.crowdsec = {
    enable = true;
    autoUpdateService = true;

    hub = {
      collections = [
        "crowdsecurity/linux"
        "crowdsecurity/nginx"
      ];
      postoverflows = [
        "crowdsecurity/ipv6_to_range"
        "crowdsecurity/rdns"
      ];
    };

    settings = {
      # NOTE; journalctl prints syslog lines. Type syslog makes the parser take the program name from the line.
      acquisitions = [
        {
          source = "journalctl";
          journalctl_filter = [ "_SYSTEMD_UNIT=${config.systemd.services.sshd.name}" ];
          labels.type = "syslog";
        }
        {
          source = "journalctl";
          journalctl_filter = [ "_SYSTEMD_UNIT=${config.systemd.services.nginx.name}" ];
          labels.type = "syslog";
        }
      ];

      parsers.s02Enrich = [
        # NOTE; The scenario http-probing triggers after collecting multiple infringements.
        # This whitelist processor must run on _each_ log line to prevent the remediation!
        (import ./crowdsec/s02-immich-thumbnail-whitelist.nix)
      ];

      # Share alerts with, and get the community blocklist from, the Central API.
      config.api.server.online_client.credentials_path = centralCredentialsPath;
    };
  };

  # ERROR; cscli refuses to work while the file is missing. The setup of crowdsec registers this host when it is empty.
  systemd.tmpfiles.settings."20-crowdsec-central-api".${centralCredentialsPath}.f = {
    inherit (cfg) user group;
    mode = "0600";
  };

  # Drops the traffic of banned addresses. Registers itself with the local crowdsec.
  services.crowdsec-firewall-bouncer.enable = true;
  # Loaded before the kernel module lock (modules/lock-kernel-modules.nix).
  boot.kernelModules = [
    "ip_set_hash_net"
    "xt_set"
  ];

  # The registration, the active bans and the downloaded hub.
  preservation.preserveAt.${config.proesmans.ephemeral.stateRoot}.directories = [
    {
      directory =
        assert lib.hasPrefix "/var/lib/crowdsec" cfg.settings.config.config_paths.data_dir;
        "/var/lib/crowdsec";
      inherit (cfg) user group;
      mode = "0750";
    }
  ];
}
