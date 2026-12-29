{
  config,
  lib,
  pkgs,
  ...
}:
let
  secretName = channel: "discord-${channel}-webhook";

  # The script of each channel, which sets $text or exits when there is nothing to tell.
  #
  # NOTE; systemd also starts notify-alert@ when a dependency of the unit failed, and before every automatic restart. Only
  # a unit that stays failed, or keeps retrying for 30 minutes, is worth an alert.
  messages = {
    alert = ''
      # NOTE; This run remembers the outage, because starting a running unit does nothing. It stays until the unit is
      # back, so an outage is one message.
      #
      # Holds while the unit waits for its next try, or started again within the last minute.
      retrying() {
        restarts=$(systemctl show --property NRestarts --value "$MONITOR_UNIT")
        sleep 60
        [ "$(systemctl show --property ActiveState --value "$MONITOR_UNIT")" = activating ] ||
          [ "$(systemctl show --property NRestarts --value "$MONITOR_UNIT")" != "$restarts" ]
      }
      until systemctl is-failed --quiet "$MONITOR_UNIT" || [ "$SECONDS" -ge 1800 ]; do # 30 minutes
        retrying || systemctl is-failed --quiet "$MONITOR_UNIT" || exit 0
      done
      # Programs often log more lines after the error, eg syncoid logs its ssh command.
      line=$(journalctl --quiet --output cat --lines 1 --priority err "_SYSTEMD_INVOCATION_ID=$MONITOR_INVOCATION_ID")
      if [ -z "$line" ]; then
        line=$(journalctl --quiet --output cat --lines 1 "_SYSTEMD_INVOCATION_ID=$MONITOR_INVOCATION_ID")
      fi
      text="$MONITOR_UNIT: $MONITOR_SERVICE_RESULT''${line:+: $line}"
    '';
    log = ''
      line=$(journalctl --quiet --output cat --lines 1 --priority notice "_SYSTEMD_INVOCATION_ID=$MONITOR_INVOCATION_ID")
      if [ -z "$line" ]; then
        exit 0
      fi
      text="$MONITOR_UNIT: $line"
    '';
  };
in
{
  options.proesmans.services.notify.enable =
    lib.mkEnableOption ''
      messages to Discord about the services of this host. The alert channel hears about every service that fails and stays
      failed, or keeps retrying for 30 minutes, with the last line it logged at error or louder, or else its last line.

      A service reports success to the log channel with `onSuccess = [ "notify-log@%n.service" ]`. The message is the last
      line it logged at notice or louder, eg `echo "<5>built 3 trees"`; without such a line the success is silent'';

  config = lib.mkIf config.proesmans.services.notify.enable {
    # Create or replace a value using;
    # maintainers/deploy.nu edit-secret <host> <name>
    proesmans.secrets = lib.mapAttrs' (
      channel: _:
      lib.nameValuePair (secretName channel) {
        rotate = "Discord, server of the ${channel} channel: Server Settings > Integrations > Webhooks, delete the webhook of ${config.proesmans.facts.hostName}, New Webhook for the ${channel} channel, Copy Webhook URL";
      }
    ) messages;

    # Every service gets the drop-in in service.d. The empty file with the same name takes it away from the handlers and
    # from the secret that notify-alert@ requires, so their failure does not start another handler.
    # REF; https://www.freedesktop.org/software/systemd/man/latest/systemd.unit.html#Examples (Example 3)
    systemd.packages = [
      (pkgs.linkFarm "notify-drop-ins" {
        "lib/systemd/system/service.d/notify.conf" = pkgs.writeText "notify.conf" ''
          [Unit]
          OnFailure=notify-alert@%n.service
        '';
        "lib/systemd/system/notify-alert@.service.d/notify.conf" = pkgs.emptyFile;
        "lib/systemd/system/notify-log@.service.d/notify.conf" = pkgs.emptyFile;
        "lib/systemd/system/secret-${secretName "alert"}.service.d/notify.conf" = pkgs.emptyFile;
      })
    ];

    systemd.services = lib.mapAttrs' (
      channel: message:
      lib.nameValuePair "notify-${channel}@" {
        description = "Tell the ${channel} channel about %i";
        wants = [ "network-online.target" ];
        after = [ "network-online.target" ];
        secrets = [ (secretName channel) ];
        # WARN; A crash loop starts this unit several times within seconds. A start limit would drop the last start, the
        # one that finds the service failed.
        startLimitIntervalSec = 0;
        restartIfChanged = false; # A switch starts it again without the MONITOR_ variables of the failed service
        path = [
          pkgs.curl
          pkgs.jq
        ];
        enableStrictShellChecks = true;
        script = ''
          # A service in a crash loop comes to rest, and journald stores the last lines of the run.
          sleep 10
          ${message}
          # NOTE; curl reads the webhook URL, a secret, from the file. It retries by itself on HTTP 429 and 5xx.
          #
          # ERROR; Without --output behind --url, curl saves the answer in a file named after the token, because the URL
          # comes from a file. That write fails after Discord accepted the message, so the loop sends it every minute!
          #
          # WARN; Keep this unit out of the failed state, because a failed unit during boot makes the boot unhealthy
          # (modules/health). Without an answer the loop tries again; the journal has an answer of HTTP 4xx or 5xx (22).
          until
            jq --null-input --arg text "$text" '{ content: $text[:2000], allowed_mentions: { parse: [] } }' |
              curl \
                --silent \
                --show-error \
                --fail-with-body \
                --max-time 15 \
                --retry 10 \
                --json @- \
                --url "@$CREDENTIALS_DIRECTORY/${secretName channel}" \
                --output - || [ $? -eq 22 ]
          do
            sleep 60
          done
          ${lib.optionalString (channel == "alert") ''
            while ! systemctl is-failed --quiet "$MONITOR_UNIT" && retrying; do :; done
          ''}
        '';
        serviceConfig = {
          # NOTE; The start job of a oneshot lasts as long as its script, and systemd reports `starting` until the jobs of
          # the boot are done.
          Type = "exec";
          DynamicUser = true;
          SupplementaryGroups = [ config.users.groups.systemd-journal.name ];
        };
      }
    ) messages;
  };
}
