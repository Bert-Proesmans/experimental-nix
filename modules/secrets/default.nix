{
  config,
  lib,
  pkgs,
  ...
}:
let
  self = config.proesmans.facts.self;
  secrets = lib.attrValues config.proesmans.secrets;
  stateRoot = config.proesmans.ephemeral.stateRoot;

  # Where the host private key lies, sealed to the TPM of a host that has one. deploy.nu stores it at install, and with
  # push-host-key after a rotation.
  hostKeyFile = config.proesmans.deploy.hostKeyFile;
  # The decrypted secrets, from which the units load their credentials.
  store = "/run/credstore";
  # The unit that decrypts a secret into the store.
  secretUnit = name: "secret-${name}";
  # The encrypted value of a secret in the repository.
  ageFile = name: ../personality + "/${self.hostname}/secrets/${name}.age";
  # The encrypted value of a secret in the system.
  #
  # NOTE; A missing value fails the build of the system. Evaluation only warns, because ci.nix evaluates every host at
  # once and one missing value would stop all of them.
  encryptedValue =
    name:
    if builtins.pathExists (ageFile name) then
      "${ageFile name}"
    else
      pkgs.runCommand "${name}.age" { } ''
        echo "${self.hostname} declares the secret ${name}, which has no value: create it with maintainers/deploy.nu edit-secret or generate-secrets" >&2
        exit 1
      '';
  # The secrets without their encrypted value, the .age file of deploy.nu edit-secret or of its generation; right: the
  # ones deploy.nu does not generate.
  missingSecrets = lib.partition (secret: secret.generate == null) (
    lib.filter (secret: !builtins.pathExists (ageFile secret.name)) secrets
  );
  # The kinds of generate that take a length.
  lengthKinds = [
    "passphrase"
    "hex"
  ];
  # The kinds of generate that make a key pair, whose public key deploy.nu records in discovered.json.
  # SEEALSO; maintainers/deploy.nu, KEY_PAIR_KINDS
  keyPairKinds = [
    "nix-signing-key"
    "age-key"
    "ssh-key"
  ];
  # The key pairs with an encrypted private key, but without their public key.
  missingPublicKeys = lib.filter (
    secret:
    lib.elem secret.generate keyPairKinds
    && builtins.pathExists (ageFile secret.name)
    && secret.publicKey == null
  ) secrets;
  # The public keys discovered.json records for no generated key pair of this host.
  stalePublicKeys = lib.subtractLists (map (secret: secret.name) (
    lib.filter (secret: lib.elem secret.generate keyPairKinds) secrets
  )) (lib.attrNames self.secretPublicKeys);

  credentialName = lib.types.strMatching "[A-Za-z0-9_][A-Za-z0-9_-]*";
  # The units that load credentials, through systemd.<type>.<name>.secrets. NixOS declares no swap units: swapDevices
  # becomes fstab, whose generator sets no credentials.
  loaders = lib.attrValues config.systemd.services ++ config.systemd.mounts;
  # The credential names that a unit loads, but no proesmans.secrets entry has.
  unknownSecrets = lib.subtractLists (map (secret: secret.name) secrets) (
    lib.concatMap (unit: unit.secrets) loaders
  );
  # The IDs of the credentials that a unit passes in, from any module. "ID" or "ID:source".
  credentialIds =
    unit:
    let
      settings = unit.serviceConfig or unit.mountConfig;
    in
    map (entry: lib.head (lib.splitString ":" entry)) (
      lib.concatMap (option: lib.toList (settings.${option} or [ ])) [
        "LoadCredential"
        "LoadCredentialEncrypted"
        "SetCredential"
        "SetCredentialEncrypted"
      ]
    );

  # Lets a unit load proesmans.secrets entries, through the exec settings in its <section>.
  loadSecrets =
    section:
    { config, ... }:
    let
      names = lib.unique config.secrets;
      units = map (name: "${secretUnit name}.service") names;
    in
    {
      options.secrets = lib.mkOption {
        type = lib.types.listOf credentialName;
        default = [ ];
        example = lib.literalExpression "[ config.proesmans.secrets.discord-log-webhook.name ]";
        description = ''
          The proesmans.secrets entries, by credential name, that this unit loads as systemd credentials. A switch to a
          system with another value restarts the services that load it; a mount reads the new value when it next starts.
        '';
      };
      config = lib.mkIf (names != [ ]) {
        ${section}.LoadCredential = map (name: "${name}:${store}/${name}") names;
        after = units;
        # NOTE; systemd passes a restart of the secret unit on to the units that require it. That suits a service, but
        # would unmount a file system in use. The missing file still stops a mount that only wants the unit.
        requires = lib.mkIf (section == "serviceConfig") units;
        wants = lib.mkIf (section != "serviceConfig") units;
      };
    };

  storeHostKey = pkgs.writeShellApplication {
    name = "deploy-store-host-key";
    runtimeInputs = [
      config.systemd.package # systemd-creds
      pkgs.coreutils # install dirname cat chmod mv rm
      pkgs.rage # rage-keygen
    ];
    runtimeEnv = {
      HOST_KEY_FILE = hostKeyFile;
      HOST_KEY_TPM = if self.tpm then "1" else "0";
    };
    text = builtins.readFile ./store-host-key.sh;
  };
in
{
  options.proesmans.secrets = lib.mkOption {
    default = { };
    description = ''
      The secrets that services running on this host need to do their work: API tokens, webhook URLs, passwords. A unit
      loads one as a systemd credential through systemd.<services|mounts>.<name>.secrets.

      The system carries the values in encrypted form (modules/personality/<host>/secrets/<name>.age), and the host
      decrypts them early in the boot with its host private key. A changed value reaches the host like any other change
      of its configuration, and an older generation keeps the values it was built with.
      SEEALSO; maintainers/deploy.nu (edit-secret, generate-secrets), which stores and generates the values.
    '';
    type = lib.types.attrsOf (
      lib.types.submodule (
        { name, config, ... }:
        {
          options = {
            name = lib.mkOption {
              type = credentialName;
              default = name;
              description = "The name of the credential, by which units load it.";
            };
            rotate = lib.mkOption {
              type = lib.types.nullOr lib.types.str;
              default = null;
              example = "Discord: channel settings, Integrations, Webhooks, copy the URL of the webhook";
              description = ''
                Where the issuer rotates the value; reset-all-secrets prints it. For a value owned outside this
                repository, like an API token, which deploy.nu edit-secret stores. Set exactly one of rotate and
                generate.
              '';
            };
            generate = lib.mkOption {
              type = lib.types.nullOr (lib.types.enum (lengthKinds ++ keyPairKinds));
              default = null;
              example = "nix-signing-key";
              description = ''
                The kind of value deploy.nu generates while the repository has none (generate-secrets, install), for a
                value this repository owns. To replace it, delete the .age file and run generate-secrets;
                reset-all-secrets generates every one anew. Set exactly one of rotate and generate.
                  passphrase       random letters and digits, length is the number of characters
                  hex              random bytes as lowercase hex, length is the number of bytes
                  nix-signing-key  a nix store signing key (secret-key-files), named <host>-<YYYYMMDD> after the day it
                                   was made; WARN, a second one made that day gets the same name
                  age-key          an age private key (an identity)
                  ssh-key          an ed25519 OpenSSH private key without passphrase, commented <host>-<name>
                The key pairs keep their public key in publicKey.
              '';
            };
            length = lib.mkOption {
              type = lib.types.nullOr lib.types.ints.positive;
              default = null;
              description = "The characters of a generated passphrase, or the bytes of a generated hex value; only for those.";
            };
            publicKey = lib.mkOption {
              type = lib.types.nullOr lib.types.str;
              readOnly = true;
              default =
                if lib.elem config.generate keyPairKinds then
                  self.secretPublicKeys.${config.name} or null
                else
                  null;
              defaultText = lib.literalMD "`config.proesmans.facts.self.secretPublicKeys.<name>` of a key pair, or null";
              description = ''
                The public key of a generated key pair, which deploy.nu records in the discovered.json of the host
                (facts secretPublicKeys, which other hosts read); null until it is generated, and for other kinds.
              '';
            };
            path = lib.mkOption {
              type = lib.types.str;
              readOnly = true;
              default = "${store}/${config.name}";
              defaultText = lib.literalMD "the decrypted value, readable by root";
              description = ''
                The file with the decrypted value, for an upstream option that takes the path of a secret and hands it to
                its unit as a credential. List the secret in systemd.services.<name>.secrets of that unit too: that orders
                the unit after the decryption, and restarts it along with a changed value.
              '';
            };
          };
        }
      )
    );
  };

  # WARN; systemd hands no credentials to the commands of a socket unit: it accepts LoadCredential= there and ignores it.
  # REF; https://github.com/systemd/systemd/blob/v262/src/core/socket.c (socket_spawn)
  options.systemd.services = lib.mkOption {
    type = lib.types.attrsOf (lib.types.submodule (loadSecrets "serviceConfig"));
  };
  options.systemd.mounts = lib.mkOption {
    type = lib.types.listOf (lib.types.submodule (loadSecrets "mountConfig"));
  };

  config = lib.mkMerge [
    {
      assertions = [
        {
          assertion = lib.allUnique (map (secret: secret.name) secrets);
          message = "proesmans.secrets: two entries share a credential name: ${
            toString (
              lib.unique (
                lib.filter (name: lib.count (secret: secret.name == name) secrets > 1) (
                  map (secret: secret.name) secrets
                )
              )
            )
          }";
        }
        {
          assertion = lib.all (secret: secret.name != "host-key") secrets;
          message = "proesmans.secrets: ${self.hostname} names a secret host-key, the name of its host key pair: they share modules/personality/${self.hostname}/secrets/<name>.age.";
        }
        {
          assertion = lib.all (secret: (secret.rotate == null) != (secret.generate == null)) secrets;
          message = "proesmans.secrets: every secret sets exactly one of rotate (a value owned elsewhere) and generate (a value deploy.nu makes), these do not: ${
            toString (
              map (secret: secret.name) (
                lib.filter (secret: (secret.rotate == null) == (secret.generate == null)) secrets
              )
            )
          }";
        }
        {
          assertion = lib.all (
            secret: lib.elem secret.generate lengthKinds == (secret.length != null)
          ) secrets;
          message = "proesmans.secrets: length goes with generate = passphrase or hex, and only with those.";
        }
        {
          assertion = unknownSecrets == [ ];
          message = "systemd.<type>.<name>.secrets: every entry must be the credential name of a proesmans.secrets entry, these are not: ${toString unknownSecrets}";
        }
      ]
      ++ map (unit: {
        assertion = lib.all (name: lib.count (id: id == name) (credentialIds unit) == 1) unit.secrets;
        message = "systemd.<type>.<name>.secrets: ${unit.name} also passes in one of ${toString unit.secrets} through another LoadCredential*/SetCredential* entry: give the secret another credential name (proesmans.secrets.<name>.name) or drop that entry.";
      }) loaders;

      warnings =
        lib.optional (missingSecrets.right != [ ])
          "proesmans.secrets: ${self.hostname} declares secrets without a value, create them with maintainers/deploy.nu edit-secret ${self.hostname} <name>: ${
            toString (map (secret: secret.name) missingSecrets.right)
          }"
        ++
          lib.optional (missingSecrets.wrong != [ ])
            "proesmans.secrets: ${self.hostname} declares generated secrets without a value yet, maintainers/deploy.nu generate-secrets ${self.hostname} makes them (install does too): ${
              toString (map (secret: secret.name) missingSecrets.wrong)
            }"
        ++
          lib.optional (missingPublicKeys != [ ])
            "proesmans.secrets: ${self.hostname} has key pairs without their public key, restore it with git or delete their .age file and run maintainers/deploy.nu generate-secrets ${self.hostname}: ${
              toString (map (secret: secret.name) missingPublicKeys)
            }"
        ++
          lib.optional (stalePublicKeys != [ ])
            "proesmans.secrets: the discovered.json of ${self.hostname} records public keys of no generated key pair, remove them from its secretPublicKeys: ${toString stalePublicKeys}";

      proesmans.deploy.helpers = [ storeHostKey ];
    }

    # NOTE; Also without secrets, because install stores the host private key on every host: the first secret is then a
    # change of the configuration only.
    (lib.mkIf (stateRoot != null) {
      preservation.preserveAt.${stateRoot}.directories = [
        {
          directory = dirOf hostKeyFile;
          mode = "0700";
        }
      ];
    })

    (lib.mkIf (secrets != [ ]) {
      # WARN; A file system of its own, because the kernel swaps the pages of /run out, on some hosts to a disk that is
      # not encrypted.
      systemd.mounts = [
        {
          description = "Decrypted secrets";
          what = "tmpfs";
          where = store;
          type = "tmpfs";
          options = lib.concatStringsSep "," [
            "mode=0700"
            "noswap"
            "nodev"
            "nosuid"
            "noexec"
          ];
          unitConfig.DefaultDependencies = false;
          conflicts = [ "umount.target" ];
          before = [ "umount.target" ];
        }
      ];

      systemd.services = lib.listToAttrs (
        map (
          { name, ... }:
          lib.nameValuePair (secretUnit name) {
            description = "Decrypt the secret ${name}";
            # NOTE; Literal: these targets come from the upstream systemd units, config.systemd.targets has no entry for
            # them.
            wantedBy = [ "sysinit.target" ];
            before = [
              "sysinit.target"
              "shutdown.target"
            ];
            conflicts = [ "shutdown.target" ];
            after = lib.mkIf self.tpm [ "tpm2.target" ];
            unitConfig = {
              DefaultDependencies = false;
              RequiresMountsFor = [
                store
                hostKeyFile
              ];
            };
            # WARN; Keep this off: a switch would stop this unit and start it again. The stop takes the services that
            # require it along, and only a restart brings them back.
            stopIfChanged = false;
            serviceConfig = {
              Type = "oneshot";
              RemainAfterExit = true;
              UMask = "0077";
              # NOTE; %d is the credential directory of this unit. The file holds two keys after a rotation of the host
              # key pair, and rage tries both.
              ${if self.tpm then "LoadCredentialEncrypted" else "LoadCredential"} = "host-key:${hostKeyFile}";
              ExecStart = "${lib.getExe pkgs.rage} --decrypt --identity %d/host-key --output ${store}/${name} ${encryptedValue name}";
              # NOTE; Runs after a failed start as well, so a value that does not decrypt leaves no older one behind.
              ExecStopPost = "${lib.getExe' pkgs.coreutils "rm"} --force ${store}/${name}";
            };
          }
        ) secrets
      );
    })
  ];
}
