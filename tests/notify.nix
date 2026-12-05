# Runs the real `notify` module in a VM against a scriptable fake Discord (`server`):
#   nix-build ci.nix -A tests.notify
#   $(nix-build ci.nix -A tests.notify.driverInteractive)/bin/nixos-test-driver
#
# The fake impersonates discord.com over TLS (private CA, so the delivery validates a certificate as in production) and
# logs every request with the status it answers. How it answers is switched from the test script through
# /run/discord-mode:   204 | 500 | 404 | 429 | hang | delay (a slow 204)
# Nothing is started by hand except the units under test: delivery is driven by the socket and the path unit, and
# retried by the restarts of the delivery service.
{ inputs, lib }:
let
  pkgs = import inputs.nixos { };

  # Never real webhooks; the tokens must stay out of the journal and the unit properties.
  logToken = "log-secret-token";
  alertToken = "alert-secret-token";
  logPath = "/api/webhooks/1/${logToken}";
  alertPath = "/api/webhooks/2/${alertToken}";
  webhookFiles = {
    log = "/run/secrets/discord-log-webhook"; # Provisioned out of band, like real secrets.
    alert = "/run/secrets/discord-alert-webhook";
  };

  certs =
    pkgs.runCommand "impersonation-certs"
      {
        nativeBuildInputs = [ pkgs.openssl ];
      }
      ''
        mkdir $out
        cd $out
        openssl req -x509 -newkey rsa:2048 -nodes -keyout ca.key -out ca.pem -days 36500 \
          -subj "/CN=notify-test-ca" \
          -addext "basicConstraints=critical,CA:TRUE" -addext "keyUsage=critical,keyCertSign"
        openssl req -newkey rsa:2048 -nodes -keyout leaf.key -out leaf.csr -subj "/CN=discord.com"
        printf 'subjectAltName=DNS:discord.com\nbasicConstraints=CA:FALSE\n' > ext
        openssl x509 -req -in leaf.csr -CA ca.pem -CAkey ca.key -CAcreateserial -out leaf.pem -days 36500 -extfile ext
      '';

  fakeDiscord = pkgs.writeText "fake-discord.py" ''
    import http.server, json, os, ssl, time

    class Handler(http.server.BaseHTTPRequestHandler):
        def do_POST(self):
            body = self.rfile.read(int(self.headers["Content-Length"])).decode("utf-8")
            mode = open("/run/discord-mode").read().split()[0] if os.path.exists("/run/discord-mode") else "204"
            status = 204 if mode == "delay" else 200 if mode == "hang" else int(mode)
            # Logged on arrival, so that a request that hangs is logged too.
            with open("/var/log/discord.log", "a") as log:
                log.write(json.dumps({"path": self.path, "body": body, "status": status}) + "\n")
            if mode == "hang":
                time.sleep(3600)
            if mode == "delay":
                time.sleep(4)
            reply = b"" if status == 204 else json.dumps({"message": "fake error " + str(status), "code": 1}).encode()
            self.send_response(status)
            self.send_header("Content-Type", "application/json")
            # Without a length the body ends with the connection, which curl reports as a failure on TLS.
            self.send_header("Content-Length", str(len(reply)))
            self.end_headers()
            self.wfile.write(reply)

        def log_message(self, *args):
            pass

    server = http.server.ThreadingHTTPServer(("0.0.0.0", 443), Handler)
    server.daemon_threads = True
    context = ssl.SSLContext(ssl.PROTOCOL_TLS_SERVER)
    context.load_cert_chain("${certs}/leaf.pem", "${certs}/leaf.key")
    server.socket = context.wrap_socket(server.socket, server_side=True)
    server.serve_forever()
  '';
in
{
  name = "notify";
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
    server =
      { ... }:
      {
        systemd.services.fake-discord = {
          wantedBy = [ "multi-user.target" ];
          serviceConfig.ExecStart = "${pkgs.python3}/bin/python3 ${fakeDiscord}";
        };
        networking.firewall.allowedTCPPorts = [ 443 ];
      };

    client =
      { config, nodes, ... }:
      {
        imports = [ ../modules/notify ];

        security.pki.certificateFiles = [ "${certs}/ca.pem" ];
        networking.hosts.${nodes.server.networking.primaryIPAddress} = [ "discord.com" ];

        services.notify = {
          enable = true;
          discord.log.webhookUrlFile = webhookFiles.log;
          discord.alert.webhookUrlFile = webhookFiles.alert;
        };
        # Retrying after a minute is for production; the test is not going to wait for that.
        systemd.services.notify-drain.serviceConfig.RestartSec = lib.mkForce "4s";

        # A producer is a member of the group of the socket, nothing else.
        users.users.alice = {
          isNormalUser = true;
          extraGroups = [ config.users.groups.notify.name ];
        };
        users.users.bob.isNormalUser = true;
        environment.systemPackages = [ config.services.notify.package ];

        systemd.services.flaky = {
          serviceConfig.Type = "oneshot";
          script = "echo boom; exit 1";
          onFailure = [ "notify-alert@%N.service" ];
        };
      };
  };

  testScript = ''
    import json
    import shlex
    import time

    def as_user(user, command):
        return f"su {user} -c {shlex.quote(command)}"

    def send(channel, text, user="alice"):
        client.succeed(as_user(user, f"notify {channel} " + shlex.quote(text)))

    def sink():
        log = server.succeed("cat /var/log/discord.log || true")
        return [json.loads(line) for line in log.splitlines()]

    def posts(path):
        return [(json.loads(r["body"])["content"], r["status"]) for r in sink() if r["path"] == path]

    def mode(setting):
        server.succeed(f"echo {setting} > /run/discord-mode")

    def spool():
        return client.succeed("find /var/spool/notify -type f").split()

    def wait_for(condition, what):
        for _ in range(90):
            if condition():
                return
            time.sleep(1)
        raise AssertionError(f"timed out waiting for {what}")

    start_all()
    server.wait_for_unit("fake-discord.service")
    server.wait_for_open_port(443)
    client.wait_for_unit("multi-user.target")
    client.succeed("install -d -m 0700 /run/secrets")
    client.succeed("echo 'https://discord.com${logPath}' > ${webhookFiles.log}")
    client.succeed("echo 'https://discord.com${alertPath}' > ${webhookFiles.alert}")
    client.succeed("chmod 0600 /run/secrets/*")

    with subtest("messages go to the webhook of their channel, as a safe payload, the alert first"):
        # Stored while nothing delivers
        client.succeed("systemctl stop notify-drain.path")
        texts = [
            "quotes \"double\" and 'single'",
            "backslash \\ and a literal \\n and \\u0041",
            "multi\nline\n\ttabbed",
            "-n looks like an option, `code` and ```block``` and <https://example.com>",
            "unicode: \u00e9 \u65e5\u672c\u8a9e \U0001F600 \U0001F1EF\U0001F1F5",
            "@everyone @here <@123456789>",
            "a" * 2000,
            "\U0001F600" * 2001,
        ]
        for text in texts:
            send("log", text)
        send("alert", "the alert")
        assert len(spool()) == len(texts) + 1, spool()
        assert sink() == [], sink()

        client.succeed("systemctl start notify-drain.path")
        wait_for(lambda: len(sink()) == len(texts) + 1, "all messages")
        assert sink()[0]["path"] == "${alertPath}", sink()
        # Nothing but the content and the empty mention list, so nothing in the text can ping anyone.
        for request in sink():
            assert list(json.loads(request["body"])) == ["content", "allowed_mentions"], request
            assert json.loads(request["body"])["allowed_mentions"] == {"parse": []}, request
        expected = texts[:-1] + ["\U0001F600" * 1999 + "\u2026"]
        assert posts("${logPath}") == [(text, 204) for text in expected], posts("${logPath}")
        assert posts("${alertPath}") == [("the alert", 204)], posts("${alertPath}")
        wait_for(lambda: spool() == [], "an empty spool")

    for failure in ["500", "429"]:
        with subtest(f"a {failure} leaves the message, and the restarts of the service deliver it once"):
            mode(failure)
            send("log", f"retry {failure}")
            wait_for(lambda: len(posts("${logPath}")) > 0 and posts("${logPath}")[-1] == (f"retry {failure}", int(failure)), "the failure")
            assert len(spool()) == 1, spool()
            mode("204")
            wait_for(lambda: spool() == [], "the delivery")
            assert posts("${logPath}").count((f"retry {failure}", 204)) == 1, posts("${logPath}")

    with subtest("a message that is rejected for good is dropped"):
        mode("404")
        before = len(sink())
        send("log", "rejected")
        wait_for(lambda: spool() == [], "the message to be dropped")
        time.sleep(6)  # Longer than the restart delay
        assert len(sink()) == before + 1, sink()[before:]
        journal = client.succeed("journalctl --unit notify-drain.service --no-pager --output cat")
        assert "Discord rejected a log message, HTTP 404" in journal and "fake error 404" in journal, journal

    with subtest("a hanging request ends at its timeout, the message stays and is delivered later"):
        mode("hang")
        before = len(sink())
        send("log", "hang")
        wait_for(lambda: len(sink()) == before + 1, "the request")
        # The delivery runs now, in a chroot (`confinement`) that holds what it opted in to, which is all there is to see
        pid = client.succeed("systemctl show --property MainPID --value notify-drain.service").strip()
        def view(path):
            return sorted(client.succeed(f"ls -A /proc/{pid}/root{path}").split())
        # root and usr are empty mount points
        assert view("") == ["dev", "etc", "nix", "proc", "root", "run", "sys", "tmp", "usr", "var"], view("")
        assert view("/etc") == ["hosts", "nsswitch.conf", "resolv.conf", "ssl"], view("/etc")
        assert view("/etc/ssl/certs") == ["ca-certificates.crt"], view("/etc/ssl/certs")
        assert view("/var") == ["spool", "tmp"], view("/var")
        assert view("/var/spool") == ["notify"], view("/var/spool")
        assert view("/run/credentials") == ["notify-drain.service"], view("/run/credentials")
        wait_for(lambda: "no answer from Discord: I/O error nu::shell::io::timed_out" in client.succeed("journalctl --unit notify-drain.service --no-pager"), "the timeout")
        assert len(spool()) == 1, spool()
        mode("204")
        wait_for(lambda: spool() == [], "the delivery")

    with subtest("a message stored while the delivery runs is delivered too"):
        mode("delay")
        before = len(sink())
        send("log", "first")
        wait_for(lambda: len(sink()) == before + 1, "the first request")
        send("log", "second")
        mode("204")
        wait_for(lambda: spool() == [], "both messages")
        sent = [content for content, _ in posts("${logPath}")]
        assert sent.count("first") == 1 and sent.count("second") == 1, sent

    with subtest("the ingress rejects what is not a message, and stores nothing"):
        before = len(sink())
        client.fail(as_user("alice", "notify bogus hello"))
        client.fail(as_user("alice", "notify log \"\""))
        client.fail(as_user("alice", "notify log ' '"))
        client.fail(as_user("alice", "notify log \"$(head -c 20000 /dev/zero | tr '\\0' a)\""))
        client.fail(as_user("alice", "printf 'log' | socat -t 5 - UNIX-CONNECT:/run/notify.sock | grep -x ok"))
        assert spool() == [], spool()
        assert len(sink()) == before, sink()[before:]
        # The reason is in the journal, the content of the message is not
        ingress = client.succeed("journalctl --no-pager --output cat")
        for reason in ["the first line must be the channel", "the message is blank", "longer than 16384 bytes"]:
            assert reason in ingress, reason
        assert "aaaaaaaaaa" not in ingress

    with subtest("only members of the group can use the socket, and nobody reads the spool or the webhooks"):
        assert client.succeed("stat -c '%U:%G %a' /run/notify.sock").strip() == "root:notify 660"
        client.fail(as_user("bob", "notify log nope"))
        assert spool() == [], spool()
        send("log", "spooled", user="alice")
        for user in ["alice", "bob"]:
            client.fail(as_user(user, "ls /var/spool/notify"))
            client.fail(as_user(user, "cat ${webhookFiles.log}"))
        wait_for(lambda: spool() == [], "the delivery")

    with subtest("a failing unit reports to the alert channel"):
        client.fail("systemctl start flaky.service")
        wait_for(lambda: len(posts("${alertPath}")) == 2, "the alert")
        content = posts("${alertPath}")[-1][0]
        assert content == "flaky.service: exit-code\nboom", content

    with subtest("every instance of a template gets its own chroot"):
        for unit in ["notify@x.service", "notify-log@x.service", "notify-alert@y.service"]:
            root = client.succeed(f"systemctl show --property RootDirectory --value {unit}").strip()
            assert root == f"/run/confinement/{unit}", root

    with subtest("report the exposure of the units"):
        for unit in ["notify-drain.service", "notify@x.service", "notify-log@x.service"]:
            print(unit, client.succeed(f"systemd-analyze security {unit} --no-pager | tail -1"))

    with subtest("the webhook tokens are nowhere to be seen"):
        client.succeed("journalctl --no-pager --output cat > /tmp/journal")
        units = client.succeed("systemctl cat notify-drain.service notify.socket 'notify@.service' notify-drain.path")
        units += client.succeed("systemctl show notify-drain.service notify.socket")
        for text in [client.succeed("cat /tmp/journal"), units]:
            assert "${logToken}" not in text and "${alertToken}" not in text, text
        assert "LoadCredential=log:${webhookFiles.log}" in units, units
  '';
}
