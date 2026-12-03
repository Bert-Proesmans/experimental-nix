# Runs the real `build-next` service definition in a VM, with `--dryrun` appended to its command line.
# Everything else of the unit (user, state/cache directories, sandboxing, ordering, ...) is the production definition,
# so this is the place to iterate on service hardening:
#   nix-build ci.nix -A tests.build-next
#   $(nix-build ci.nix -A tests.build-next.driverInteractive)/bin/nixos-test-driver
#
# GitHub is impersonated by the `api` node, which serves the REST endpoints the script uses over TLS as api.github.com.
{ inputs, lib }:
let
  pkgs = import inputs.nixos { };

  repository = "Bert-Proesmans/experimental-nix"; # Must match the arguments in build-next.nix
  branch = "next";
  commit = "0123456789abcdef0123456789abcdef01234567";
  tree = "fedcba9876543210fedcba9876543210fedcba98";

  # Private CA plus a leaf for api.github.com, so that the script validates a certificate as it does in production.
  certs =
    pkgs.runCommand "api-github-certs"
      {
        nativeBuildInputs = [ pkgs.openssl ];
      }
      ''
        mkdir $out
        cd $out
        openssl req -x509 -newkey rsa:2048 -nodes -keyout ca.key -out ca.pem -days 36500 \
          -subj "/CN=build-next-test-ca" \
          -addext "basicConstraints=critical,CA:TRUE" -addext "keyUsage=critical,keyCertSign"
        openssl req -newkey rsa:2048 -nodes -keyout api.key -out api.csr -subj "/CN=api.github.com"
        printf 'subjectAltName=DNS:api.github.com\nbasicConstraints=CA:FALSE\n' > ext
        openssl x509 -req -in api.csr -CA ca.pem -CAkey ca.key -CAcreateserial -out api.pem -days 36500 -extfile ext
      '';

  # The repository content; nothing to build with, `--dryrun` must not try to.
  ciNix = pkgs.writeText "ci.nix" ''
    builtins.derivation {
      name = "build-next-test-probe";
      system = builtins.currentSystem;
      builder = "/bin/false";
    }
  '';

  commitJson = pkgs.writeText "commit.json" (
    builtins.toJSON {
      sha = commit;
      commit.tree.sha = tree;
    }
  );

  # Web root laid out as the GitHub REST API paths requested by the script.
  apiRoot = pkgs.runCommand "github-api" { nativeBuildInputs = [ pkgs.gnutar pkgs.gzip ]; } ''
    api=$out/repos/${repository}
    mkdir -p $api/commits $api/tarball source
    cp ${commitJson} $api/commits/${branch}
    cp ${ciNix} source/ci.nix
    tar --create --gzip --owner=0 --group=0 --file $api/tarball/${commit} source
  '';
in
{
  name = "build-next";
  hostPkgs = pkgs;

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
          virtualHosts."api.github.com" = {
            onlySSL = true;
            sslCertificate = "${certs}/api.pem";
            sslCertificateKey = "${certs}/api.key";
            root = apiRoot;
            # GitHub types its answers; the script's `from json` needs a text body, not octet-stream.
            locations."/repos/${repository}/commits/".extraConfig = "default_type application/json;";
          };
        };
        networking.firewall.allowedTCPPorts = [ 443 ];
      };

    builder =
      { nodes, ... }:
      {
        imports = [ ../modules/personality/builder/build-next.nix ];

        security.pki.certificateFiles = [ "${certs}/ca.pem" ];
        networking.hosts.${nodes.api.networking.primaryIPAddress} = [ "api.github.com" ];

        # The only deviation from the production unit.
        services.build-next.extraArgs = [ "--dryrun" ];
      };
  };

  testScript = ''
    api.start()
    builder.start()
    api.wait_for_unit("nginx.service")
    builder.wait_for_unit("multi-user.target")

    with subtest("unit carries the production definition plus --dryrun"):
        unit = builder.succeed("systemctl cat build-next.service")
        assert "--dryrun" in unit, unit
        assert "--branch" in unit, unit

    # A failing oneshot makes `systemctl start` fail.
    with subtest("dry run succeeds, twice, because the marker is not consulted"):
        for _ in range(2):
            builder.succeed("systemctl start build-next.service")
            journal = builder.succeed("journalctl --unit build-next.service --no-pager --output cat")
            assert "${tree}" in journal, journal
            assert "was already built" not in journal, journal

    with subtest("nothing was built and nothing was recorded"):
        journal = builder.succeed("journalctl --unit build-next.service --no-pager --output cat")
        assert "will be built" in journal, journal
        builder.fail("test -e /var/lib/build-next/built-fingerprint")
        builder.fail("test -e /var/cache/build-next/result")
  '';
}
