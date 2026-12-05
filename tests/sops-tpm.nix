# The `secrets.tpmSealedAgeKey` module in VMs with a software TPM (swtpm), modelled on `systemd-credentials-tpm2` in nixpkgs:
#   nix-build ci.nix -A tests.sops-tpm
#   $(nix-build ci.nix -A tests.sops-tpm.driverInteractive)/bin/nixos-test-driver
#
# Design: see modules/secrets/sops-tpm. The age identity of the machine is sealed to the TPM
# (`systemd-creds encrypt --with-key=tpm2`), sops-install-secrets.service loads it with LoadCredentialEncrypted= and sops-nix
# does the rest. What is shown here:
#   machine  seals the key, installs secrets from it at boot and after a reboot, hands the secret to a consumer through
#            LoadCredential=, has no plaintext key on disk or in /run, and picks up a rotated value without sealing again
#   other    a second VM with its own TPM state: the copied sealed credential (a copied VHDX) is useless there
#   notpm    the same configuration without a TPM: what the failure looks like to the health module
#
# The age key that is generated here is TEST-ONLY material, made in a derivation and visible in the Nix store of whoever
# builds this test. Never reuse the approach for a real key: those come out of age-keygen on the machine or its source of truth.
#
# Software TPM state: the test driver runs each VM from its own state directory (vm-state-<name>), and the start script
# keeps the swtpm state in `<system.name>-swtpm` in there. A shutdown() and start() of a machine keeps the directory, so the
# TPM keeps its seed: sealed credentials survive the reboots below. Another machine has another directory, hence another TPM.
{ inputs, lib }:
let
  pkgs = import inputs.nixos { };

  # Never real webhooks.
  webhooks = {
    v1 = "https://discord.example/api/webhooks/1/first-secret-token";
    v2 = "https://discord.example/api/webhooks/1/second-secret-token";
  };

  # The age identity of the machine ("key" output, for the test script only) and the secrets it can decrypt ("out" output,
  # in the configuration of the machines). Encrypted at build time, like a repo would hold them.
  fixtures =
    pkgs.runCommand "sops-fixtures"
      {
        outputs = [
          "out"
          "key"
        ];
        nativeBuildInputs = [
          pkgs.age
          pkgs.sops
        ];
      }
      ''
        export HOME=$TMPDIR
        mkdir $out
        age-keygen -o $key
        recipient=$(age-keygen -y $key)
        ${lib.concatMapAttrsStringSep "\n" (version: url: ''
          echo 'webhook: ${url}' > plain.yaml
          sops encrypt --age "$recipient" plain.yaml > $out/${version}.yaml
        '') webhooks}
      '';

  credentialFile = "/var/lib/sops-nix/age-key.cred";
  consumerSaw = "/run/consumer-saw";
in
{
  name = "sops-tpm";
  hostPkgs = pkgs;
  node.specialArgs = { inherit inputs; };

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
    machine =
      { config, ... }:
      {
        imports = [ ../modules/secrets/sops-tpm ];
        virtualisation.tpm.enable = true;
        # With a TPM2 in the firmware tables, as on Hyper-V, systemd waits for the TPM at boot by itself. This VM has none.
        boot.kernelParams = [ "systemd.tpm2_wait=true" ];

        secrets.tpmSealedAgeKey.enable = true;
        sops.defaultSopsFile = "${fixtures}/v1.yaml";
        sops.validateSopsFiles = false; # Validation reads the file at evaluation: the fixtures are built, not in the repo.
        sops.secrets.webhook = { };

        # Reads the secret the way the notification module would: as a credential of its own unit.
        systemd.services.consumer = {
          serviceConfig = {
            Type = "oneshot";
            LoadCredential = "webhook:${config.sops.secrets.webhook.path}";
          };
          script = ''cp "$CREDENTIALS_DIRECTORY/webhook" ${consumerSaw}'';
        };

        # A deploy of a rotated value: the same configuration with another sops file.
        specialisation.rotated.configuration.sops.defaultSopsFile = lib.mkForce "${fixtures}/v2.yaml";

        # Looks at the credential while the installer has it. Nothing that is secret is written down.
        systemd.services.sops-install-secrets.serviceConfig.ExecStartPost = lib.singleton (pkgs.writeShellScript "probe" ''
          file=$CREDENTIALS_DIRECTORY/sops-age-key
          printf '%s\n' "$CREDENTIALS_DIRECTORY" "$(stat -c '%a %U' "$file")" "$(stat -f -c %T "$CREDENTIALS_DIRECTORY")" \
            "$(head -c 10 "$file")" > /run/installer-probe
        '');
      };

    other =
      { ... }:
      {
        virtualisation.tpm.enable = true;
      };

    notpm =
      { ... }:
      {
        imports = [ ../modules/secrets/sops-tpm ];
        secrets.tpmSealedAgeKey.enable = true;
        sops.defaultSopsFile = "${fixtures}/v1.yaml";
        sops.validateSopsFiles = false;
        sops.secrets.webhook = { };
        systemd.services.consumer = {
          serviceConfig.Type = "oneshot";
          serviceConfig.LoadCredential = "webhook:/run/secrets/webhook";
          script = "true";
        };
      };
  };

  testScript = ''
    import hashlib
    import pathlib

    key = pathlib.Path("${fixtures.key}").read_text()
    secret_line = next(line for line in key.splitlines() if line.startswith("AGE-SECRET-KEY-1"))
    cred = "${credentialFile}"
    saw = "${consumerSaw}"

    def consumer_saw(machine):
        machine.succeed("systemctl start consumer")
        return machine.succeed(f"cat {saw}").strip()

    start_all()
    for node in (machine, other, notpm):
        node.wait_for_unit("multi-user.target")

    with subtest("the guest has a TPM that systemd can use"):
        # "partial": the driver, the subsystem and the libraries are there, but QEMU's SeaBIOS has no TPM2 firmware table.
        # Hyper-V has, and then this is "yes".
        support = machine.execute("systemd-analyze has-tpm2")[1]
        for part in ("+driver", "+system", "+subsystem", "+libraries"):
            assert part in support, support
        machine.succeed("test -e /dev/tpmrm0")

    with subtest("before sealing, nothing is installed and the consumer has no secret (a fresh machine)"):
        machine.fail(f"test -e {cred}")
        machine.fail("systemctl is-active sops-install-secrets")
        machine.fail("test -e /run/secrets/webhook")
        machine.fail("systemctl start consumer")

    with subtest("sealing: from stdin to the credential file, the key is not written anywhere"):
        machine.succeed(f"seal-sops-age-key <<'EOF'\n{key}EOF")
        machine.succeed(f"test -s {cred}")
        machine.fail("seal-sops-age-key <<< 'not a key'")

    with subtest("the installer decrypts with the credential, and the consumer gets the secret"):
        machine.succeed("systemctl restart sops-install-secrets")
        machine.succeed("systemctl is-active sops-install-secrets")
        assert consumer_saw(machine) == "${webhooks.v1}"
        # The secret is for root only: the consumer got it as a credential.
        assert machine.succeed("stat -c '%a %U' /run/secrets/webhook").strip() == "400 root"

    with subtest("the installer saw the key in a private credentials directory, readable by root only"):
        probe = machine.succeed("cat /run/installer-probe").splitlines()
        machine.log(repr(probe))
        assert probe[0] == "/run/credentials/sops-install-secrets.service"
        assert probe[1] == "400 root"
        assert probe[3] == "# created:"

    with subtest("the plaintext key is on no disk and, after the installer, not in /run"):
        machine.succeed("sync")
        assert machine.succeed(f"find / -xdev -type f -exec grep -lF '{secret_line}' {{}} + || true").strip() == ""
        machine.fail(f"grep -aF '{secret_line}' /dev/vda")
        in_run = machine.succeed(f"grep -rlF '{secret_line}' /run || true").strip()
        assert in_run == "", in_run
        machine.fail("test -e /run/credentials/sops-install-secrets.service/sops-age-key")

    with subtest("the sealed credential survives a reboot: secrets are installed at boot"):
        sealed = machine.succeed(f"sha256sum < {cred}")
        machine.shutdown()
        machine.start()
        machine.wait_for_unit("multi-user.target")
        machine.succeed("systemctl is-active sops-install-secrets")
        assert machine.succeed(f"sha256sum < {cred}") == sealed
        assert consumer_saw(machine) == "${webhooks.v1}"

    with subtest("the sealed credential is useless on another TPM, and bound to its name"):
        b64 = machine.succeed(f"base64 -w0 < {cred}")
        other.succeed(f"echo {b64} | base64 -d > /root/age-key.cred")
        assert other.succeed("sha256sum < /root/age-key.cred") == machine.succeed(f"sha256sum < {cred}")
        # The copied VHDX: same file, other TPM.
        other.fail("systemd-creds decrypt --name=sops-age-key /root/age-key.cred -")
        # The same TPM decrypts it, as root can on the machine itself (what sealing does not protect against).
        opened = machine.succeed(f"systemd-creds decrypt --name=sops-age-key {cred} - | sha256sum").split()[0]
        # Nushell drops the final newline of what it reads from stdin; sops-nix adds its own.
        assert opened == hashlib.sha256(key.rstrip("\n").encode()).hexdigest()
        machine.fail(f"systemd-creds decrypt --name=other-name {cred} -")

    with subtest("a rotated value reaches the consumer after a deploy, without sealing again"):
        sealed = machine.succeed(f"sha256sum < {cred}")
        machine.succeed("/run/current-system/specialisation/rotated/bin/switch-to-configuration test")
        assert consumer_saw(machine) == "${webhooks.v2}"
        assert machine.succeed(f"sha256sum < {cred}") == sealed

    with subtest("without a TPM nothing is installed and the consumer gets no secret"):
        # The first boot of a machine that was not sealed yet, which is also what a lost credential looks like.
        notpm.fail("systemctl is-active sops-install-secrets")
        notpm.fail("test -e /dev/tpmrm0")
        # A copy of the sealed credential on a machine that has no TPM (a restored backup on other hardware).
        notpm.succeed(f"mkdir -p {cred.rsplit('/', 1)[0]}")
        notpm.succeed(f"echo {b64} | base64 -d > {cred}")
        notpm.shutdown()
        notpm.start()
        notpm.wait_for_unit("multi-user.target")
        state = notpm.succeed("systemctl show sops-install-secrets -p ActiveState -p Result -p ExecMainStatus")
        notpm.log(state)
        # 243/CREDENTIALS: systemd could not set up the credential, so the installer never ran. This is what a health check
        # sees: the unit failed, and there is no /run/secrets.
        for fact in ("ActiveState=failed", "Result=exit-code", "ExecMainStatus=243"):
            assert fact in state, state
        notpm.fail("test -e /run/secrets/webhook")
        notpm.fail("systemctl start consumer")
        # It got as far as the TPM (not "no such file"): the credential exists and the device does not.
        journal = notpm.succeed("journalctl -b -u sops-install-secrets --no-pager")
        notpm.log(journal)
        assert "/dev/tpmrm0" in journal
  '';
}
