# Runs the real `build-next` service definition in two VMs:
# - `builder` has `--dryrun` appended to its command line;
# - `live` runs the unit as in production, including the announcement through the real notify module, and builds a
#   trivial ci.nix.
# Everything else of the unit (user, state/cache directories, sandboxing, ordering, ...) is the production definition,
# so this is the place to iterate on service hardening:
#   nix-build ci.nix -A tests.build-next
#   $(nix-build ci.nix -A tests.build-next.driverInteractive)/bin/nixos-test-driver
#
# GitHub and Discord are impersonated by the `api` node, which serves the REST endpoints the script uses over TLS as
# api.github.com and accepts webhook posts as discord.com, logging the request bodies per channel. Delivery is
# asynchronous: the test waits for it.
{ inputs, lib }:
let
  pkgs = import inputs.nixos { };

  repository = "Bert-Proesmans/experimental-nix"; # Must match the arguments in build-next.nix
  branch = "next";
  commit = "0123456789abcdef0123456789abcdef01234567";
  tree = "fedcba9876543210fedcba9876543210fedcba98";

  # Never real webhooks; the tokens must stay out of the unit properties and the journal. Discord paths of the log and the
  # alert channel start with 1 and 2.
  webhookToken = "webhook-secret-token";
  webhookFiles = {
    log = "/run/secrets/discord-log-webhook"; # Provisioned out of band, like real secrets.
    alert = "/run/secrets/discord-alert-webhook";
  };

  # Private CA plus a leaf for api.github.com and discord.com, so that the script validates a certificate as it does in
  # production.
  certs =
    pkgs.runCommand "impersonation-certs"
      {
        nativeBuildInputs = [ pkgs.openssl ];
      }
      ''
        mkdir $out
        cd $out
        openssl req -x509 -newkey rsa:2048 -nodes -keyout ca.key -out ca.pem -days 36500 \
          -subj "/CN=build-next-test-ca" \
          -addext "basicConstraints=critical,CA:TRUE" -addext "keyUsage=critical,keyCertSign"
        openssl req -newkey rsa:2048 -nodes -keyout leaf.key -out leaf.csr -subj "/CN=api.github.com"
        printf 'subjectAltName=DNS:api.github.com,DNS:discord.com\nbasicConstraints=CA:FALSE\n' > ext
        openssl x509 -req -in leaf.csr -CA ca.pem -CAkey ca.key -CAcreateserial -out leaf.pem -days 36500 -extfile ext
      '';

  # The repository content; the smallest derivation that builds without anything but the shell of the sandbox.
  ciNix = pkgs.writeText "ci.nix" ''
    builtins.derivation {
      name = "build-next-test-probe";
      system = builtins.currentSystem;
      builder = "/bin/sh";
      args = [ "-c" "echo built > $out" ];
    }
  '';

  commitJson = pkgs.writeText "commit.json" (
    builtins.toJSON {
      sha = commit;
      commit.tree.sha = tree;
    }
  );

  # Web root laid out as the GitHub REST API paths requested by the script.
  apiRoot =
    pkgs.runCommand "github-api"
      {
        nativeBuildInputs = [
          pkgs.gnutar
          pkgs.gzip
        ];
      }
      ''
        api=$out/repos/${repository}
        mkdir -p $api/commits $api/tarball source
        cp ${commitJson} $api/commits/${branch}
        cp ${ciNix} source/ci.nix
        tar --create --gzip --owner=0 --group=0 --file $api/tarball/${commit} source
      '';

  # The production unit, plus the given command line arguments.
  builderNode =
    extraArgs:
    { nodes, ... }:
    {
      imports = [
        ../modules/notify
        ../modules/personality/builder/build-next.nix
      ];

      security.pki.certificateFiles = [ "${certs}/ca.pem" ];
      networking.hosts.${nodes.api.networking.primaryIPAddress} = [
        "api.github.com"
        "discord.com"
      ];

      # The only deviation from the production unit.
      services.build-next.extraArgs = extraArgs;
    };
in
{
  name = "build-next";
  hostPkgs = pkgs;

  # Nested KVM (Hyper-V guest) hangs the L2 boot on L1 kernels 6.18 and newer, see
  # https://github.com/NixOS/nixpkgs/issues/571838. Remove when that is fixed.
  defaults.virtualisation.qemu.options = [ "-cpu max,-kvmclock" ];
  defaults.boot.kernelParams = [ "lapic=notscdeadline" ];

  defaults.nixpkgs.overlays = [
    (final: _: {
      writeNushellApplication = final.callPackage lib.build-support.writeNushellApplication { };
    })
  ];

  nodes = {
    api =
      { ... }:
      {
        services.nginx = {
          enable = true;
          # Raw, so that the log is the JSON documents that were posted.
          commonHttpConfig = "log_format webhook escape=none '$request_body';";
          virtualHosts = {
            "api.github.com" = {
              onlySSL = true;
              sslCertificate = "${certs}/leaf.pem";
              sslCertificateKey = "${certs}/leaf.key";
              root = apiRoot;
              # GitHub types its answers; the script's `from json` needs a text body, not octet-stream.
              locations."/repos/${repository}/commits/".extraConfig = "default_type application/json;";
            };

            "discord.com" = {
              onlySSL = true;
              sslCertificate = "${certs}/leaf.pem";
              sslCertificateKey = "${certs}/leaf.key";
              # nginx only reads the request body when it proxies the request, which is the only way to log it.
              locations."/api/webhooks/1/" = {
                proxyPass = "http://127.0.0.1:8081";
                extraConfig = "access_log /var/log/nginx/discord-log.log webhook;";
              };
              locations."/api/webhooks/2/" = {
                proxyPass = "http://127.0.0.1:8081";
                extraConfig = "access_log /var/log/nginx/discord-alert.log webhook;";
              };
            };

            # Answers as Discord does to a webhook post: no content.
            "webhook-sink" = {
              listen = [
                {
                  addr = "127.0.0.1";
                  port = 8081;
                }
              ];
              locations."/".return = "204";
            };
          };
        };
        networking.firewall.allowedTCPPorts = [ 443 ];
      };

    # Production unit that is told to only evaluate. Announcing every successful run is not what a dry run is for, so
    # the production wiring does not use it with --dryrun and this node does not announce.
    builder = builderNode [ "--dryrun" ];

    # Production unit that builds and announces.
    live =
      { ... }:
      {
        imports = [ (builderNode [ ]) ];
        services.build-next.notify.enable = true;
        services.notify = {
          enable = true;
          discord.log.webhookUrlFile = webhookFiles.log;
          discord.alert.webhookUrlFile = webhookFiles.alert;
        };
      };
  };

  testScript = ''
    import json

    start_all()
    api.wait_for_unit("nginx.service")
    for machine in [builder, live]:
        machine.wait_for_unit("multi-user.target")
    live.succeed("install -d -m 0700 /run/secrets")
    live.succeed("echo 'https://discord.com/api/webhooks/1/${webhookToken}-log' > ${webhookFiles.log}")
    live.succeed("echo 'https://discord.com/api/webhooks/2/${webhookToken}-alert' > ${webhookFiles.alert}")
    live.succeed("chmod 0600 /run/secrets/*")

    def journal(machine, unit="build-next.service"):
        return machine.succeed(f"journalctl --unit {unit} --no-pager --output cat")

    # The log is the posted JSON documents back to back; the script does not post them on a single line.
    def webhook_posts(channel):
        log = api.succeed(f"cat /var/log/nginx/discord-{channel}.log || true")
        decoder = json.JSONDecoder()
        posts = []
        position = log.find("{")
        while position != -1:
            post, end = decoder.raw_decode(log, position)
            posts.append(post)
            position = log.find("{", end)
        return posts

    def announcements():
        return live.succeed("journalctl --unit 'notify-log@build-next.service' --no-pager --output cat | grep -c 'Deactivated successfully' || true")

    with subtest("unit carries the production definition plus --dryrun"):
        unit = builder.succeed("systemctl cat build-next.service")
        assert "--dryrun" in unit, unit
        assert "--branch" in unit, unit

    with subtest("the announcement is a unit relationship, and the build unit has no part in the webhooks"):
        assert "notify-log@build-next.service" in live.succeed("systemctl show build-next.service --property OnSuccess")
        for machine in [builder, live]:
            unit = machine.succeed("systemctl cat build-next.service") + machine.succeed("systemctl show build-next.service")
            assert "LoadCredential" not in unit, unit
            assert "${webhookToken}" not in unit, unit
        live.fail("runuser -u build-next -- cat ${webhookFiles.log}")
        live.fail("runuser -u build-next -- cat ${webhookFiles.alert}")

    # A failing oneshot makes `systemctl start` fail.
    with subtest("dry run succeeds, twice, because the marker is not consulted"):
        for _ in range(2):
            builder.succeed("systemctl start build-next.service")
            log = journal(builder)
            assert "${tree}" in log, log
            assert "was already built" not in log, log

    with subtest("nothing was built or recorded by the dry run"):
        log = journal(builder)
        assert "will be built" in log, log
        builder.fail("test -e /var/lib/build-next/built-fingerprint")
        builder.fail("test -e /var/cache/build-next/result")

    with subtest("a successful build is recorded and announced once, on the log channel"):
        live.succeed("systemctl start build-next.service")
        assert "${tree}" in live.succeed("cat /var/lib/build-next/built-fingerprint")
        live.succeed("test -L /var/cache/build-next/result")
        api.wait_until_succeeds("test -s /var/log/nginx/discord-log.log")
        (post,) = webhook_posts("log")
        content = post["content"]
        assert content.startswith("build-next.service: success\n"), content
        assert "${branch}" in content, content
        assert "${repository}" in content, content
        assert "${builtins.substring 0 7 tree}" in content, content
        assert "${builtins.substring 0 7 commit}" in content, content
        assert "https://github.com/${repository}/commit/${commit}" in content, content
        assert webhook_posts("alert") == []
        live.wait_until_succeeds("test -z \"$(find /var/spool/notify -type f)\"")

    with subtest("an already built tree is a success that is not announced"):
        live.succeed("systemctl start build-next.service")
        assert "was already built" in journal(live), journal(live)
        assert "Result=success" in live.succeed("systemctl show build-next.service --property Result")
        # The report unit ran, and chose not to send anything
        live.wait_until_succeeds("test $(journalctl --unit notify-log@build-next.service --no-pager --output cat | grep -c 'Deactivated successfully') -eq 2")
        assert len(webhook_posts("log")) == 1, webhook_posts("log")

    # The build is what the unit is about; a notification that cannot be sent must not turn a good build into a failed unit.
    with subtest("an unusable notification socket leaves the build recorded and the unit successful"):
        live.succeed("rm /var/lib/build-next/built-fingerprint")
        live.succeed("systemctl stop notify.socket")
        live.succeed("systemctl start build-next.service")
        assert "${tree}" in live.succeed("cat /var/lib/build-next/built-fingerprint")
        live.wait_until_succeeds("systemctl is-failed notify-log@build-next.service")
        assert len(webhook_posts("log")) == 1, webhook_posts("log")
        live.succeed("systemctl start notify.socket")

    with subtest("the build unit runs in a chroot"):
        assert "/run/confinement/build-next.service" in live.succeed("systemctl show --property RootDirectory build-next.service")

    with subtest("report the exposure of the units"):
        for unit in ["build-next.service", "notify-drain.service", "notify-log@build-next.service"]:
            print(unit, live.succeed(f"systemd-analyze security {unit} --no-pager | tail -1"))

    with subtest("the tokens are nowhere to be seen"):
        for machine_log in [live.succeed("journalctl --no-pager --output cat"), live.succeed("systemctl cat notify-drain.service") + live.succeed("systemctl show notify-drain.service")]:
            assert "${webhookToken}" not in machine_log, machine_log
  '';
}
