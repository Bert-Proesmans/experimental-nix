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
  # The units that load each credential, by credential name.
  units = lib.listToAttrs (
    map (
      secret:
      lib.nameValuePair secret.name (map (unit: config.systemd.services.${unit}.name) secret.services)
    ) secrets
  );

  storeCredential = pkgs.writeNushellApplication {
    name = "deploy-store-credential";
    runtimeInputs = [
      config.systemd.package # systemd-creds systemctl
      pkgs.coreutils # install wc chmod mv
    ];
    runtimeEnv = {
      CREDENTIAL_STORE = store;
      CREDENTIAL_KEY = key;
      CREDENTIAL_UNITS = builtins.toJSON units;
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
      The secrets that services running on this host need to do their work: API tokens, webhook URLs, passwords. The
      listed services load each one as a systemd credential.
      SEEALSO; maintainers/deploy.nu (edit-secret, push-secrets), which stores and delivers the values.
    '';
    type = lib.types.attrsOf (
      lib.types.submodule (
        { name, ... }:
        {
          options = {
            name = lib.mkOption {
              type = lib.types.strMatching "[A-Za-z0-9_][A-Za-z0-9_-]*";
              description = "The name of the credential, by which services load it. Defaults to the attribute name.";
            };
            rotate = lib.mkOption {
              type = lib.types.str;
              example = "Discord: channel settings, Integrations, Webhooks, copy the URL of the webhook";
              description = "Where the issuer rotates the value; reset-all-secrets prints it.";
            };
            services = lib.mkOption {
              type = lib.types.listOf lib.types.str;
              default = [ ];
              example = [ "notify-drain" ];
              description = "The units (without .service) that load the credential.";
            };
          };
          config.name = lib.mkDefault name;
        }
      )
    );
  };

  config = lib.mkMerge [
    {
      assertions = [
        {
          assertion = lib.allUnique (map (secret: secret.name) secrets);
          message = "proesmans.secrets: two entries share a credential name: ${
            toString (map (secret: secret.name) secrets)
          }";
        }
        {
          assertion =
            secrets == [ ]
            || stateRoot == null
            || lib.any (entry: entry.directory == dirOf hostSecret) (
              config.preservation.preserveAt.${stateRoot}.directories
            );
          message = "proesmans.secrets: the credentials need the host key ${hostSecret}, but ${config.proesmans.facts.hostName} does not preserve ${dirOf hostSecret}: add it to preservation.preserveAt.${stateRoot}.directories (modules/ephemeral.nix).";
        }
      ];

      systemd.services = lib.mkMerge (
        lib.concatMap (
          secret:
          map (unit: {
            ${unit} = {
              serviceConfig.LoadCredentialEncrypted = [ "${secret.name}:${store}/${secret.name}" ];
              # NOTE; Literal: tpm2.target comes from the upstream systemd units, config.systemd.targets has no tpm2 entry.
              after = lib.mkIf self.tpm [ "tpm2.target" ];
            };
          }) secret.services
        ) secrets
      );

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
