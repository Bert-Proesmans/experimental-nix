{ config, ... }:
{
  # Immich expects these directories inside its state directory (services.immich.mediaLocation), each with a file .immich
  # that proves the mount works. All of them live on buddy.
  # SEEALSO; modules/personality/gale/pictures-storage.nix
  # "library" => originals
  # "profile" => profile images
  # "thumbs" => re-encoded pictures
  # "encoded-video" => re-encoded video
  # "upload" => uploads before the storage template moves them into library
  # "backups" => empty, sanoid and syncoid back the database up (backup.nix)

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

    # Used for interpreting timestamps without time zone
    environment.TZ = "Europe/Brussels";

    # Holds what differs from the defaults of Immich, and the defaults that must not change along with an update.
    # REF; https://github.com/immich-app/immich/blob/v3.4.2/server/src/dtos/config.dto.ts (defaults)
    settings = {
      # NOTE; buddy and beta pull snapshots of the database, one for every 15 minutes (backup.nix).
      backup.database.enabled = false;
      # NOTE; This check reads originals for an hour every night, all of them over the uplink of buddy. The weekly scrub on
      # buddy finds rot on its disks.
      # WARN; Gale can overwrite library and upload, and no check finds that damage.
      integrityChecks.checksumFiles.enabled = false;
      # WARN; Leave hardware acceleration at its default (disabled), it does not work on ORACLE Ampere hosts!
      ffmpeg = {
        targetVideoCodec = "vp9"; # Optimized for device compatibility and size

        # Transcodes what is above the maximum bitrate, or in a codec or container outside the accepted ones below
        transcode = "bitrate";
        # NOTE; A cold playback comes from buddy, over its uplink of ~5 Mbps.
        # HELP; 2000 to 4000 suits the default resolution of 720p.
        maxBitrate = "2000"; # kb/s
        # Quality against time, chosen for VP9 and optimized for speed
        crf = 31;
        # The second pass aims at the maximum bitrate
        twoPass = true;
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
        preview.format = "webp"; # Optimized for size
        preview.size = 1080;
        # Shown while zooming, for formats that browsers cannot show
        fullsize.enabled = true;
        fullsize.format = "webp"; # Optimized for size
      };
      # WARN; A scan while buddy is offline moves every external picture to the trash, and the next scan brings them back.
      # After an outage on Monday night, start one by hand: Administration > External Libraries > Scan All Libraries.
      library.scan.cronExpression = "0 2 * * 1"; # Monday 02:00 (@configured timezone)
      # Model optimized for good recall/time ratio in Dutch and English
      machineLearning.clip.modelName = "ViT-B-16-SigLIP2__webli";
      machineLearning.facialRecognition = {
        maxDistance = 0.45;
        minFaces = 5;
        # WARN; Another model requires recognizing _all_ detected faces again.
        modelName = "buffalo_l"; # Default
      };
      notifications.smtp = {
        enabled = true;
        from = "Pictures | Proesmans.eu <pictures@proesmans.eu>";
        replyTo = "pictures@proesmans.eu";
        transport = {
          # TODO; Move to the mail server that replaces the one on freddy, before freddy retires.
          host = "freddy.omega.proesmans.eu";
          port = 465;
          secure = true; # TLS ON
          username = "immich";
          password._secret = config.proesmans.secrets.immich-smtp.path;
        };
      };
      oauth = {
        enabled = true;
        buttonText = "Login met Proesmans account";
        clientId = "photos";
        clientSecret._secret = config.proesmans.secrets.immich-oauth-secret.path;
        defaultStorageQuota = 500; # GiB
        # ERROR; OpenID specification does not allow redirects for openid-configuration endpoint!
        issuerUrl = "https://idm.proesmans.eu/oauth2/openid/photos/.well-known/openid-configuration";
        # NOTE; Kanidm hands out these claims. Immich currently ONLY applies them during account creation!
        # ERROR; storage label _must_ be unique for each user (or unset)!
        storageLabelClaim = "preferred_username";
        storageQuotaClaim = "immich_quota";
      };
      passwordLogin.enabled = false;
      # passwordLogin.enabled = true; # Enable for maintenance work
      server.externalDomain = "https://pictures.proesmans.eu";
      server.loginPageMessage = "Proesmans fotos, klik op de knop onderaan om verder te gaan";
      storageTemplate.enabled = true;
      # 2024/2024-12[-06][ Sinterklaas]/IMG_001.jpg
      storageTemplate.template = "{{y}}/{{y}}-{{MM}}{{#if dd}}-{{dd}}{{else}}{{/if}}{{#if album}} {{{album}}}{{else}}{{/if}}/{{{filename}}}";
      trash.days = 200;
      user.deleteDelay = 30; # days
    };
  };

  # The machine learning models, ~2 GB that Immich downloads on first use.
  preservation.preserveAt.${config.proesmans.ephemeral.stateRoot}.directories = [
    {
      directory =
        assert
          config.services.immich.machine-learning.environment.MACHINE_LEARNING_CACHE_FOLDER
          == "/var/cache/immich";
        "/var/cache/immich";
      user = config.users.users.immich.name;
      group = config.users.groups.immich.name;
    }
  ];
}
