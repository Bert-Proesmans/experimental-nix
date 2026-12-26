{ config, lib, ... }:
let
  stateRoot = config.proesmans.ephemeral.stateRoot;
in
{
  # @@ IMMICH media location @@
  # Immich expects these directories inside its state directory (services.immich.mediaLocation), each with a file .immich
  # that proves the mount works. All of them live on buddy, see pictures-storage.nix.
  # "library" => originals
  # "profile" => profile images
  # "thumbs" => re-encoded pictures
  # "encoded-video" => re-encoded video
  # "upload" => uploads before the storage template moves them into library
  # "backups" => empty, zrepl backs the database up (backup.nix)

  # Create or replace a value using;
  # maintainers/deploy.nu edit-secret gale <name>
  proesmans.secrets.immich-smtp = {
    rotate = "mail server on freddy: the password of account immich (mail-users.encrypted.yaml in Bert-Proesmans/nix)";
  };
  proesmans.secrets.immich-oauth-secret = {
    rotate = "Kanidm: kanidm system oauth2 reset-basic-secret photos, then show-basic-secret photos";
  };

  services.immich = {
    enable = true;
    host = "127.0.0.1"; # Reverse proxy only, tls-termination.nix
    mediaLocation = "/var/lib/immich";

    redis.enable = true;
    database.enable = true;

    # Used for interpreting timestamps without time zone
    environment.TZ = "Europe/Brussels";

    machine-learning = {
      enable = true;
      # ERROR; Matplotlib wants some kind of persistent cache
      # mkdir -p failed for path /var/empty/.config/matplotlib: [Errno 1] Operation not permitted: '/var/empty/.config'
      environment = {
        HOME = "/var/cache/immich/home";
        XDG_CONFIG_HOME = "/var/cache/immich/home/.config";
        MPLCONFIGDIR = "/var/cache/immich/home/.config";
      };
    };

    settings = {
      # NOTE; zrepl ships snapshots of the database to buddy every 15 minutes.
      backup.database.enabled = false;
      ffmpeg = {
        # WARN; Encode/Decode acceleration does not work on ORACLE Ampere hosts!
        accel = "disabled";
        accelDecode = false;
        cqMode = "auto"; # Attempt to "intelligently" apply constant quality mode factor
        targetAudioCodec = "aac"; # optimized for device compatibility
        targetResolution = "720"; # 720p, optimized for filesize
        targetVideoCodec = "vp9"; # optimized for device compatibility and size

        transcode = "bitrate"; # Transcode if above target bitrate or non-accepted codec/container
        # NOTE; A cold playback comes from buddy, over its uplink of ~5 Mbps.
        maxBitrate = "2000"; # kb/s absolute maximum for 720p (range 2000-4000)
        crf = 31; # Fidelity/Time factor, chosen for VP9, optimized for speed
        twoPass = true; # Transcode second pass optimized towards max bitrate
        preset = "fast"; # fast to veryslow for VP9

        acceptedAudioCodecs = [
          "aac"
          "opus"
        ];
        acceptedVideoCodecs = [
          "h264"
          "hevc"
          "vp9"
          "av1"
        ];
        acceptedContainers = [
          "mp4"
          "webm" # Optimized for device support
        ];
      };
      image = {
        thumbnail.format = "webp"; # optimized for size
        thumbnail.size = 250;
        preview.format = "webp"; # optimized for size
        preview.size = 1080;
        # optimized version while zooming (non-web-friendly formats only)
        fullsize.enabled = true;
        fullsize.format = "webp"; # optimized for size
      };
      library.scan.enabled = true;
      library.scan.cronExpression = "0 2 * * 1"; # Monday 02:00 (@configured timezone)
      logging.enabled = true;
      logging.level = "log";
      machineLearning.clip = {
        enabled = true;
        # Model optimized for good recall/time ratio in Dutch and English
        modelName = "ViT-B-16-SigLIP2__webli";
      };
      machineLearning.facialRecognition = {
        enabled = true;
        maxDistance = 0.45;
        minFaces = 5;
        # WARN; Another model requires recognizing _all_ detected faces again.
        modelName = "buffalo_l"; # Default
      };
      map.enabled = true;
      map.darkStyle = "https://tiles.immich.cloud/v1/style/dark.json";
      map.lightStyle = "https://tiles.immich.cloud/v1/style/light.json";
      newVersionCheck.enabled = false;
      notifications.smtp = {
        enabled = true;
        from = "Pictures | Proesmans.eu <pictures@proesmans.eu>";
        replyTo = "pictures@proesmans.eu";
        transport = {
          # TODO; Move to the mail server that replaces the one on freddy, before freddy retires.
          host = "freddy.omega.proesmans.eu";
          port = 465;
          secure = true; # TLS ON
          ignoreCert = false;
          username = "immich";
          password._secret = config.proesmans.secrets.immich-smtp.path;
        };
      };
      oauth = {
        enabled = true;
        autoRegister = true;
        buttonText = "Login met Proesmans account";
        clientId = "photos";
        clientSecret._secret = config.proesmans.secrets.immich-oauth-secret.path;
        defaultStorageQuota = 500; # GiB
        # ERROR; OpenID specification does not allow redirects for openid-configuration endpoint!
        issuerUrl = "https://idm.proesmans.eu/oauth2/openid/photos/.well-known/openid-configuration";
        mobileOverrideEnabled = false;
        mobileRedirectUri = "";
        profileSigningAlgorithm = "none";
        scope = "openid email profile";
        signingAlgorithm = "RS256";
        # NOTE; Immich currently ONLY applies these claims during account creation!
        # ERROR; storage label _must_ be unique for each user (or unset)!
        storageLabelClaim = "preferred_username";
        storageQuotaClaim = "immich_quota";
      };
      passwordLogin.enabled = false;
      # passwordLogin.enabled = true; # Enable for maintenance work
      reverseGeocoding.enabled = true;
      server.externalDomain = "https://pictures.proesmans.eu";
      server.loginPageMessage = "Proesmans fotos, klik op de knop onderaan om verder te gaan";
      server.publicUsers = true;
      storageTemplate.enabled = true;
      # 2024/2024-12[-06][ Sinterklaas]/IMG_001.jpg
      storageTemplate.template = "{{y}}/{{y}}-{{MM}}{{#if dd}}-{{dd}}{{else}}{{/if}}{{#if album}} {{{album}}}{{else}}{{/if}}/{{{filename}}}";
      trash.enabled = true;
      trash.days = 200;
      user.deleteDelay = 30; # days
    };
  };

  # NOTE; Upstream sets owner and mode of the state directory, here and below. rclone owns the mount and fixes both.
  systemd.tmpfiles.settings.immich = lib.mkForce { };
  systemd.services.immich-server = lib.mkIf config.services.immich.enable {
    # Loaded by path through the settings above; listed to restart Immich along with a changed value.
    secrets = [
      config.proesmans.secrets.immich-smtp.name
      config.proesmans.secrets.immich-oauth-secret.name
    ];
    serviceConfig.StateDirectory = lib.mkForce [ ];
  };

  # The machine learning models, ~2 GB that Immich downloads on first use.
  preservation.preserveAt.${stateRoot}.directories = [
    {
      directory =
        assert
          config.services.immich.machine-learning.environment.MACHINE_LEARNING_CACHE_FOLDER
          == "/var/cache/immich";
        "/var/cache/immich";
      user = config.users.users.immich.name;
      group = config.users.groups.immich.name;
      mode = "0750";
    }
  ];
}
