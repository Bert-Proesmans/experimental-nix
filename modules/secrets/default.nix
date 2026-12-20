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

  store = "/var/lib/credstore.encrypted";
  key = if self.tpm then "host+tpm2" else "host";
  # The key of --with-key=host, which systemd-creds makes when it is missing.
  hostSecret = "/var/lib/systemd/credential.secret";

  credentialName = lib.types.strMatching "[A-Za-z0-9_][A-Za-z0-9_-]*";
  # The units that load credentials, through systemd.<type>.<name>.secrets. NixOS declares no swap units: swapDevices
  # becomes fstab, whose generator sets no credentials.
  loaders =
    lib.attrValues config.systemd.services
    ++ lib.attrValues config.systemd.sockets
    ++ config.systemd.mounts;
  # The credential names that a unit loads, but no proesmans.secrets entry has.
  unknownSecrets = lib.subtractLists (map (secret: secret.name) secrets) (
    lib.concatMap (unit: unit.secrets) loaders
  );
  # The IDs of the credentials that a unit passes in, from any module. "ID" or "ID:source".
  credentialIds =
    unit:
    let
      settings = unit.serviceConfig or unit.socketConfig or unit.mountConfig;
    in
    map (entry: lib.head (lib.splitString ":" entry)) (
      lib.concatMap (option: lib.toList (settings.${option} or [ ])) [
        "LoadCredential"
        "LoadCredentialEncrypted"
        "SetCredential"
        "SetCredentialEncrypted"
      ]
    );
  # The units to restart after each credential changes, by credential name: the services that load it, and its
  # restartUnits.
  restart = lib.listToAttrs (
    map (
      secret:
      lib.nameValuePair secret.name (
        lib.unique (
          map (service: service.name) (
            lib.filter (service: lib.elem secret.name service.secrets) (lib.attrValues config.systemd.services)
          )
          ++ secret.restartUnits
        )
      )
    ) secrets
  );

  # Lets a unit load proesmans.secrets entries, through the exec settings in its <section>.
  loadSecrets =
    section:
    { config, ... }:
    {
      options.secrets = lib.mkOption {
        type = lib.types.listOf credentialName;
        default = [ ];
        example = lib.literalExpression "[ config.proesmans.secrets.discord-log-webhook.name ]";
        description = ''
          The proesmans.secrets entries, by credential name, that this unit loads as systemd credentials. A service
          restarts when one of them changes; another unit reads the new value when it next starts, unless the
          restartUnits of the secret list it.
        '';
      };
      config = lib.mkIf (config.secrets != [ ]) {
        ${section}.LoadCredentialEncrypted = map (name: "${name}:${store}/${name}") (
          lib.unique config.secrets
        );
        # NOTE; Literal: tpm2.target comes from the upstream systemd units, config.systemd.targets has no tpm2 entry.
        after = lib.mkIf self.tpm [ "tpm2.target" ];
      };
    };

  storeCredential = pkgs.writeNushellApplication {
    name = "deploy-store-credential";
    runtimeInputs = [
      config.systemd.package # systemd-creds systemctl
      pkgs.coreutils # install wc chmod mv
    ];
    runtimeEnv = {
      CREDENTIAL_STORE = store;
      CREDENTIAL_KEY = key;
      CREDENTIAL_UNITS = builtins.toJSON restart;
      SYSTEMD_CREDENTIAL_SECRET = hostSecret;
    };
    text = builtins.readFile ./store-credential.nu;
  };

  listCredentials = pkgs.writeShellApplication {
    name = "deploy-list-credentials";
    runtimeInputs = [
      pkgs.coreutils # sort
      pkgs.findutils
    ];
    runtimeEnv.CREDENTIAL_STORE = store;
    text = builtins.readFile ./list-credentials.sh;
  };

  removeCredential = pkgs.writeNushellApplication {
    name = "deploy-remove-credential";
    runtimeEnv.CREDENTIAL_STORE = store;
    text = builtins.readFile ./remove-credential.nu;
  };
in
{
  options.proesmans.secrets = lib.mkOption {
    default = { };
    description = ''
      The secrets that services running on this host need to do their work: API tokens, webhook URLs, passwords. A unit
      loads one as a systemd credential through systemd.<services|sockets|mounts>.<name>.secrets.
      SEEALSO; maintainers/deploy.nu (edit-secret, push-secrets), which stores and delivers the values.
    '';
    type = lib.types.attrsOf (
      lib.types.submodule (
        { name, ... }:
        {
          options = {
            name = lib.mkOption {
              type = credentialName;
              default = name;
              description = "The name of the credential, by which units load it.";
            };
            rotate = lib.mkOption {
              type = lib.types.str;
              example = "Discord: channel settings, Integrations, Webhooks, copy the URL of the webhook";
              description = "Where the issuer rotates the value; reset-all-secrets prints it.";
            };
            restartUnits = lib.mkOption {
              # NOTE; A systemd unit name that cannot read as an option (leading -) or a glob (*?[) to systemctl.
              type = lib.types.listOf (lib.types.strMatching "[A-Za-z0-9:_.\\\\][A-Za-z0-9@:_.\\\\-]*\\.[a-z]+");
              default = [ ];
              example = lib.literalExpression "[ config.systemd.sockets.nix-daemon.name ]";
              description = ''
                The units to restart after the value changes, besides the services that load it; by full unit name, of
                any type.
              '';
            };
          };
        }
      )
    );
  };

  # NOTE; The unit types that take LoadCredentialEncrypted=.
  options.systemd.services = lib.mkOption {
    type = lib.types.attrsOf (lib.types.submodule (loadSecrets "serviceConfig"));
  };
  options.systemd.sockets = lib.mkOption {
    type = lib.types.attrsOf (lib.types.submodule (loadSecrets "socketConfig"));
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
          assertion =
            secrets == [ ]
            || stateRoot == null
            || lib.any (entry: entry.directory == dirOf hostSecret) (
              config.preservation.preserveAt.${stateRoot}.directories
            );
          message = "proesmans.secrets: the credentials need the host key ${hostSecret}, but ${self.hostname} does not preserve ${dirOf hostSecret}: enable proesmans.ephemeral.preserveCommon or add it to preservation.preserveAt.${stateRoot}.directories.";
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

      proesmans.deploy.helpers = [
        storeCredential
        listCredentials
        removeCredential
      ];
    }

    (lib.mkIf (secrets != [ ] && stateRoot != null) {
      preservation.preserveAt.${stateRoot}.directories = [
        {
          directory = store;
          mode = "0700";
        }
      ];
    })
  ];
}
