{ config, lib, ... }:
let
  inherit (config.proesmans.facts.self.services.https) ipv6;
  immichAddress =
    assert config.services.immich.host == "127.0.0.1";
    "http://127.0.0.1:${toString config.services.immich.port}";
in
{
  # Nginx starts without its IPv6 address, so a fault in IPv6 leaves IPv4 up.
  boot.kernel.sysctl."net.ipv6.ip_nonlocal_bind" = 1;

  # The cache of thumbnails and previews in RAM: a hit costs neither the disk of this host nor the uplink of buddy.
  fileSystems."/var/cache/nginx/immich" = {
    device = "tmpfs";
    fsType = "tmpfs";
    options = [
      "size=3G"
      "mode=0700"
      "uid=${toString config.users.users.nginx.uid}"
      "gid=${toString config.users.groups.nginx.gid}"
      "noswap" # Compressing WebP into zram gains nothing
      "nodev"
      "nosuid"
      "noexec"
    ];
  };

  # facts.nix opens ports 80 and 443.
  services.nginx = {
    enable = true;
    recommendedOptimisation = true;
    recommendedTlsSettings = true;
    recommendedProxySettings = true;
    recommendedGzipSettings = true;

    # Stores its files in /var/cache/nginx/immich, the tmpfs above.
    proxyCachePath.immich = {
      enable = true;
      keysZoneName = "immich";
      keysZoneSize = "32m"; # ~8000 assets per MB
      maxSize = "2800m";
      inactive = "30d";
    };

    appendHttpConfig = ''
      # Sends the access log to the journal, where crowdsec reads it (web-security.nix).
      # NOTE; nohostname, because journald expects the program name first and otherwise leaves both in the message.
      access_log syslog:server=unix:/dev/log,nohostname;
    '';

    virtualHosts."pictures.proesmans.eu" = {
      listenAddresses = [ "0.0.0.0" ] ++ lib.optional (ipv6 != null) "[${ipv6}]";
      forceSSL = true;
      enableACME = true;
      acmeRoot = null; # Validate through DNS, certificates.nix

      extraConfig = ''
        # Large videos. The cache of rclone sets a lower limit, pictures-storage.nix.
        client_max_body_size 15G;

        # Streams uploads straight to Immich, buffering would fill the tmpfs root of this host.
        proxy_request_buffering off;

        # The default of 16k limits the upload speed.
        client_body_buffer_size 1024k;

        # WARN; Keep this 0: nginx would write a download that the client reads slowly to the tmpfs root of this host.
        proxy_max_temp_file_size 0;

        # The time between two reads or writes, not of the whole transfer
        proxy_read_timeout 10m; # Immich answers
        proxy_send_timeout 10m; # Immich takes in the upload
        send_timeout 1h; # The client reads on, eg after pausing a video
      '';

      locations."/" = {
        proxyPass = immichAddress;
        proxyWebsockets = true;
      };

      # Thumbnails and previews, cached for up to 30 days. The full-size copies that Immich makes of eg HEIC pictures
      # share this path, the originals pass uncached.
      #
      # WARN; Whoever knows the url of a cached asset gets it without logging in, also after the asset was deleted, locked
      # or no longer shared. The random asset id in the path (UUIDv4) is what protects it.
      #
      # NOTE; proxy_cache_lock stays off. Parallel requests for an uncached asset then all go to Immich, but cost the
      # uplink of buddy one transfer, because rclone fetches a file once for all its readers.
      #
      # NOTE; Video goes straight to Immich, because rclone keeps the played parts on the disk of this host
      # (pictures-storage.nix).
      locations."~ ^/api/assets/[^/]+/thumbnail" = {
        proxyPass = immichAddress;
        extraConfig = ''
          proxy_cache immich;
          proxy_cache_valid 200 30d;
          # Immich marks every asset as private, which would keep it out of the cache.
          proxy_ignore_headers Cache-Control Set-Cookie;
          proxy_hide_header Set-Cookie;
          proxy_cache_use_stale error timeout updating;
          add_header X-Cache-Status $upstream_cache_status always;
        '';
      };
    };
  };
}
