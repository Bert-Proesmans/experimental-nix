{
  config,
  lib,
  pkgs,
  ...
}:
let
  self = config.proesmans.facts.self;
  # The folder of this host in modules/personality, which is also its name for deploy.nu.
  inherit (config.proesmans.facts) hostName;
  secrets = lib.attrValues config.proesmans.secrets;
  stateRoot = config.proesmans.ephemeral.stateRoot;

  # Where the host private key lies, sealed to the TPM of a host that has one. deploy.nu stores it at install, and with
  # push-host-key after a rotation.
  hostKeyFile = "/var/lib/secrets/host-key";
  # The decrypted secrets, from which the services load their credentials.
  #
  # NOTE; NixOS mounts a ramfs here (boot.specialFileSystems), whose pages the kernel never swaps out. /run around it is
  # a tmpfs, and some hosts swap to a disk that is not encrypted.
  store = "/run/keys";
  # The unit that decrypts a secret into the store.
  secretUnit = name: "secret-${name}";
  # The encrypted value of a secret in the repository.
  #
  # NOTE; Only the host itself can encrypt values for SetCredentialEncrypted=. With age, its public key is enough.
  ageFile = name: ../personality + "/${hostName}/secrets/${name}.age";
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
        echo "${hostName} declares the secret ${name}, which has no value: create it with maintainers/deploy.nu edit-secret or generate-secrets" >&2
        exit 1
      '';
  hasValue = secret: builtins.pathExists (ageFile secret.name);
  missingSecrets = lib.filter (secret: !hasValue secret) secrets;
  # The secrets that set both or neither of rotate and generate.
  ambiguousSecrets = lib.filter (
    secret: (secret.rotate == null) == (secret.generate == null)
  ) secrets;
  keyPairs = lib.filter (secret: secret.generate != null) secrets;
  # The key pairs with an encrypted private key, but without their public key.
  missingPublicKeys = lib.filter (
    secret: hasValue secret && !(self.secretPublicKeys ? ${secret.name})
  ) keyPairs;
  # The names in secretPublicKeys of discovered.json that belong to no key pair of this host.
  stalePublicKeys = lib.subtractLists (map (secret: secret.name) keyPairs) (
    lib.attrNames self.secretPublicKeys
  );

  # The IDs of the credentials that a service passes in, from any module. "ID" or "ID:source".
  credentialIds =
    service:
    map (entry: lib.head (lib.splitString ":" entry)) (
      lib.concatMap (option: lib.toList (service.serviceConfig.${option} or [ ])) [
        "LoadCredential"
        "LoadCredentialEncrypted"
        "SetCredential"
        "SetCredentialEncrypted"
      ]
    );

  # Lets a service load proesmans.secrets entries as credentials.
  loadSecrets =
    { config, ... }:
    let
      # Includes the secrets that an upstream module loads through their path.
      units = map (secret: "${secretUnit secret.name}.service") (
        lib.filter (
          secret:
          lib.any (lib.hasSuffix ":${secret.path}") (lib.toList (config.serviceConfig.LoadCredential or [ ]))
        ) secrets
      );
    in
    {
      options.secrets = lib.mkOption {
        type = lib.types.listOf (lib.types.enum (map (secret: secret.name) secrets));
        default = [ ];
        example = lib.literalExpression "[ config.proesmans.secrets.discord-log-webhook.name ]";
        description = ''
          The proesmans.secrets entries, by name, that this service loads as systemd credentials. A switch to a system
          with another value restarts the service.
        '';
      };
      config = {
        serviceConfig = lib.mkIf (config.secrets != [ ]) {
          LoadCredential = map (name: "${name}:${store}/${name}") (lib.unique config.secrets);
        };
        after = units;
        # NOTE; systemd passes a restart of the secret unit on to the services that require it.
        requires = units;
      };
    };

  storeHostKey = pkgs.writeNushellApplication {
    name = "deploy-store-host-key";
    runtimeInputs = [
      config.systemd.package # systemd-creds
      pkgs.coreutils # install cat chmod mv
      pkgs.rage # rage-keygen
    ];
    runtimeEnv = {
      HOST_KEY_FILE = hostKeyFile;
      HOST_KEY_TPM = if self.tpm then "1" else "0";
    };
    text = builtins.readFile ./store-host-key.nu;
  };
in
{
  options.proesmans.secrets = lib.mkOption {
    default = { };
    description = ''
      The secrets that services running on this host need to do their work: API tokens, webhook URLs, passwords, private
      keys. A service loads one as a systemd credential through systemd.services.<name>.secrets.

      The system carries the values in encrypted form (modules/personality/<host>/secrets/<name>.age), and the host
      decrypts them early in the boot with its host private key. A changed value reaches the host like any other change
      of its configuration, and an older generation keeps the values it was built with.
      See maintainers/deploy.nu (edit-secret, generate-secrets), which stores and generates the values.
    '';
    type = lib.types.attrsOf (
      lib.types.submodule (
        { name, config, ... }:
        {
          options = {
            name = lib.mkOption {
              type = lib.types.strMatching "[A-Za-z0-9_][A-Za-z0-9_-]*";
              readOnly = true;
              default = name;
              description = "The name of the credential, by which services load it.";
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
              type = lib.types.nullOr (
                lib.types.enum [
                  "nix-signing-key"
                  "ssh-key"
                ]
              );
              default = null;
              example = "nix-signing-key";
              description = ''
                The kind of key pair deploy.nu generates while the repository has none (generate-secrets, install), for a
                value this repository owns. The public key becomes the fact secretPublicKeys.<name> of the host. To
                replace the key pair, delete the .age file and run generate-secrets; reset-all-secrets generates every
                one anew. Set exactly one of rotate and generate.
                  nix-signing-key  a nix store signing key (secret-key-files), named <host>-<YYYYMMDDhhmmss> after the
                                   time it was made
                  ssh-key          an ed25519 OpenSSH private key without passphrase, commented <host>-<name>
              '';
            };
            path = lib.mkOption {
              type = lib.types.str;
              readOnly = true;
              default = "${store}/${config.name}";
              defaultText = lib.literalMD "the decrypted value, readable by root";
              description = ''
                The file with the decrypted value, readable by root, for an upstream option that takes the path of a
                secret. A service that loads it with LoadCredential restarts along with a changed value.
              '';
            };
          };
        }
      )
    );
  };

  # WARN; systemd hands no credentials to the commands of a socket unit: it accepts LoadCredential= there and
  # ignores it.
  # REF; https://github.com/systemd/systemd/blob/v262/src/core/socket.c (socket_spawn)
  options.systemd.services = lib.mkOption {
    type = lib.types.attrsOf (lib.types.submodule loadSecrets);
  };

  config = lib.mkMerge [
    {
      assertions = [
        {
          assertion = lib.all (secret: secret.name != "host-key") secrets;
          message = "proesmans.secrets: ${hostName} names a secret host-key, the name of its host key pair: they share modules/personality/${hostName}/secrets/<name>.age.";
        }
        {
          assertion = ambiguousSecrets == [ ];
          message = "proesmans.secrets: ${hostName} declares secrets that set both or neither of rotate and generate: ${
            toString (map (secret: secret.name) ambiguousSecrets)
          }. To fix this, set only rotate for a value issued elsewhere, or only generate for a key pair that deploy.nu makes.";
        }
      ]
      ++ map (service: {
        assertion = lib.all (name: lib.count (id: id == name) (credentialIds service) == 1) service.secrets;
        message = "systemd.services.<name>.secrets: ${service.name} also passes in one of ${toString service.secrets} through another LoadCredential*/SetCredential* entry: rename the secret or drop that entry.";
      }) (lib.attrValues config.systemd.services);

      warnings =
        lib.optional (missingSecrets != [ ])
          "proesmans.secrets: ${hostName} declares secrets without a value: ${
            toString (map (secret: secret.name) missingSecrets)
          }. To fix this, make the key pairs with maintainers/deploy.nu generate-secrets ${hostName}, and store each other value with maintainers/deploy.nu edit-secret ${hostName} <name>."
        ++
          lib.optional (missingPublicKeys != [ ])
            "proesmans.secrets: ${hostName} has key pairs without a recorded public key: ${
              toString (map (secret: secret.name) missingPublicKeys)
            }. To fix this, restore its discovered.json with git, or delete their .age files and run maintainers/deploy.nu generate-secrets ${hostName}."
        ++
          lib.optional (stalePublicKeys != [ ])
            "proesmans.secrets: the discovered.json of ${hostName} records public keys that belong to none of its key pairs: ${toString stalePublicKeys}. To fix this, remove them from secretPublicKeys in that file.";

      proesmans.deploy.helpers = [ storeHostKey ];
    }

    # NOTE; A host without secrets keeps this directory too, because install stores its host private key there. Its
    # first secret then only needs an update.
    (lib.mkIf (stateRoot != null) {
      preservation.preserveAt.${stateRoot}.directories = [
        {
          directory = dirOf hostKeyFile;
          mode = "0700";
        }
      ];
    })

    (lib.mkIf (secrets != [ ]) {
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
              RequiresMountsFor = [ hostKeyFile ];
            };
            # WARN; Keep this off. With it on, a switch stops this unit and starts it again: the stop takes along the
            # services that require it, and the start only brings back the ones that a target wants.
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
