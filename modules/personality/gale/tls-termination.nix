{ config, pkgs, ... }:
let
  assetCachePath = "/var/cache/nginx/immich";

  immichAddress =
    assert config.services.immich.host == "127.0.0.1";
    "http://127.0.0.1:${toString config.services.immich.port}";

  # Keeps the answer for 30 days, whoever asked for it.
  #
  # WARN; Whoever knows the url of a cached asset gets it without logging in, like on the loadbalancers before. The
  # random asset id in the path (UUIDv4) is what protects it.
  cacheConfig = ''
    proxy_cache immich;
    # Immich marks every asset as private.
    proxy_ignore_headers Cache-Control Set-Cookie;
    proxy_hide_header Set-Cookie;
    proxy_cache_use_stale error timeout updating;
    # One request per asset goes to buddy, the others wait for its answer.
    proxy_cache_lock on;
    add_header X-Cache-Status $upstream_cache_status always;
  '';
in
{
  # The asset cache in RAM: a hit costs neither the disk of this host nor the uplink of buddy.
  # NOTE; noswap, because compressing WebP and VP9 into zram gains nothing.
  fileSystems.${assetCachePath} = {
    device = "tmpfs";
    fsType = "tmpfs";
    options = [
      "size=3G"
      "mode=0700"
      "uid=${toString config.users.users.nginx.uid}"
      "gid=${toString config.users.groups.nginx.gid}"
      "noswap"
      "nodev"
      "nosuid"
      "noexec"
    ];
  };

  # Ports 80 and 443 are opened through facts.nix.
  services.nginx = {
    enable = true;
    # NOTE; Builds nginx on our own, because the package of nixpkgs leaves out the slice module that the video cache
    # below needs.
    package = pkgs.nginx.override { withSlice = true; };
    recommendedOptimisation = true;
    recommendedTlsSettings = true;
    recommendedProxySettings = true;
    recommendedGzipSettings = true;

    appendHttpConfig = ''
      # Access logs in the journal, for crowdsec (web-security.nix)
      access_log syslog:server=unix:/dev/log;

      # NOTE; keys_zone holds ~8000 assets per MB. use_temp_path=off writes next to the cache, because nginx can then
      # rename a finished asset into place.
      proxy_cache_path ${assetCachePath} levels=1:2 keys_zone=immich:32m max_size=2800m inactive=30d use_temp_path=off;
    '';

    virtualHosts."pictures.proesmans.eu" = {
      forceSSL = true;
      enableACME = true;
      acmeRoot = null; # Validate through DNS, certificates.nix

      extraConfig = ''
        # allow large file uploads
        client_max_body_size 15G;

        # stream uploads straight to Immich, buffering would fill the root of this host
        proxy_request_buffering off;

        # increase body buffer to avoid limiting upload speed
        client_body_buffer_size 1024k;

        # increase timeouts for large uploads
        proxy_read_timeout 10m; # Wait on upstream
        proxy_send_timeout 10m; # Wait on client
        send_timeout       1h; # Websocket tunnel timeouts
      '';

      locations."/" = {
        proxyPass = immichAddress;
        proxyWebsockets = true;
      };

      locations."~ ^/api/assets/[^/]+/thumbnail" = {
        proxyPass = immichAddress;
        extraConfig = ''
          ${cacheConfig}
          proxy_cache_valid 200 30d;
        '';
      };

      # Video is cached in slices of 1 MiB.
      # NOTE; Without slices nginx fetches the whole file from the start before it answers a seek, over the ~5 Mbps
      # uplink of buddy. A long video could also fill the tmpfs, because nginx only evicts after writing.
      locations."~ ^/api/assets/[^/]+/video/playback" = {
        proxyPass = immichAddress;
        extraConfig = ''
          ${cacheConfig}
          slice 1m;
          proxy_set_header Range $slice_range;
          proxy_cache_key $scheme$proxy_host$request_uri$slice_range;
          proxy_cache_valid 200 206 30d;
        '';
      };

      # The web client; its file names change with their contents.
      locations."/_app/" = {
        proxyPass = immichAddress;
        extraConfig = ''
          ${cacheConfig}
          proxy_cache_valid 200 30d;
        '';
      };
    };
  };
}
