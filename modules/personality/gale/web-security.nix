{ config, lib, ... }:
let
  cfg = config.services.crowdsec;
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
      # Two matches on the same field are alternatives, so this reads the log of both units.
      acquisitions = [
        {
          source = "journalctl";
          journalctl_filter = [
            "_SYSTEMD_UNIT=${config.systemd.services.sshd.name}"
            "_SYSTEMD_UNIT=${config.systemd.services.nginx.name}"
          ];
          labels.type = "syslog";
        }
      ];

      parsers.s02Enrich = [
        # NOTE; The scenario http-probing bans over several log lines together, so the whitelist drops _each_ of them.
        (import ./crowdsec/s02-immich-thumbnail-whitelist.nix)
      ];

      # Shares alerts with the Central API, which hands out the community blocklist in return. The setup of crowdsec
      # registers this host there.
      config.api.server.online_client.credentials_path =
        "${cfg.settings.config.config_paths.data_dir}/online_api_credentials.yaml";

      # NOTE; Upstream copies ~130 MB of notification plugins to this path. Its default lies below /etc, where they would
      # take half of the tmpfs root of this host.
      config.config_paths.plugin_dir = "/var/lib/crowdsec/plugins";
    };
  };

  # NOTE; The setup and the hub update fail while the servers of crowdsec are unreachable, the bouncer while crowdsec is
  # down. nixpkgs starts only crowdsec again.
  # NOTE; Every try of the first three holds multi-user.target. Overlapping tries at a shorter interval last past the 5
  # minutes of the boot check (modules/health).
  # WARN; The boot check passes a unit that waits for its next try, also over an error in its configuration.
  systemd.services.crowdsec-setup.serviceConfig = {
    Restart = "on-failure";
    RestartSec = 600; # 10 minutes
    TimeoutStartSec = 90; # systemd gives a oneshot no limit
  };
  systemd.services.crowdsec.serviceConfig.RestartSec = lib.mkForce 600; # 10 minutes
  systemd.services.crowdsec-firewall-bouncer.serviceConfig = {
    Restart = "always";
    RestartSec = 600; # 10 minutes
  };
  systemd.services.crowdsec-update-hub.serviceConfig = {
    Restart = "on-failure";
    RestartSec = 600; # 10 minutes
  };

  # Drops the traffic of banned addresses. Registers itself with the local crowdsec.
  services.crowdsec-firewall-bouncer.enable = true;
  # Loaded before the kernel module lock (modules/personality/common.nix), because the bouncer sets up its firewall rules
  # when the first ban arrives.
  boot.kernelModules = [
    "ip_set_hash_net"
    "xt_comment"
    "xt_set"
  ];

  # The registration, the active bans, the downloaded hub and the plugins.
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
