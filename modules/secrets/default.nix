{
  config,
  lib,
  pkgs,
  ...
}:
let
  self = config.proesmans.facts.self;
  secrets = lib.attrValues config.proesmans.secrets;

  store = "/var/lib/credstore.encrypted";
  key = if self.tpm then "host+tpm2" else "host";
  # The helpers also run in the installer chroot, before preservation brings the state of an ephemeral root back: they
  # work below stateRoot. The units read the credentials at their own paths.
  helperStore = config.proesmans.deploy.stateRoot + store;
  # The key of --with-key=host, which systemd-creds makes when it is missing.
  hostSecret = config.proesmans.deploy.stateRoot + "/var/lib/systemd/credential.secret";
  # The units that load each credential, by credential name.
  units = lib.mapAttrs (
    _: secret: map (unit: config.systemd.services.${unit}.name) secret.services
  ) config.proesmans.secrets;

  storeCredential = pkgs.writeNushellApplication {
    name = "deploy-store-credential";
    runtimeInputs = [
      config.systemd.package # systemd-creds systemctl
      pkgs.coreutils # install wc chmod mv
    ];
    runtimeEnv = {
      CREDENTIAL_STORE = helperStore;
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
    runtimeEnv.CREDENTIAL_STORE = helperStore;
    text = builtins.readFile ./list-credentials.sh;
  };

  removeCredential = pkgs.writeNushellApplication {
    name = "deploy-remove-credential";
    runtimeEnv.CREDENTIAL_STORE = helperStore;
    text = builtins.readFile ./remove-credential.nu;
  };
in
{
  options.proesmans.secrets = lib.mkOption {
    default = { };
    description = ''
      External secrets, issued by a third party: modules/personality/<host>/secrets/<name>.age, encrypted to the host age
      key (secrets/host-key.recipient; that key is encrypted to modules/secrets/master.recipients), pushed to the host by
      deploy.nu as systemd credentials. Services load them with LoadCredentialEncrypted.
    '';
    type = lib.types.attrsOf (
      lib.types.submodule (
        { name, ... }:
        {
          options = {
            name = lib.mkOption {
              type = lib.types.strMatching "[A-Za-z0-9_][A-Za-z0-9_-]*";
              default = name;
              readOnly = true;
              description = "The name of the credential.";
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
        }
      )
    );
  };

  config = {
    systemd.services = lib.mkMerge (
      lib.concatMap (
        secret:
        map (unit: {
          ${unit} = {
            serviceConfig.LoadCredentialEncrypted = [ "${secret.name}:${store}/${secret.name}" ];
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
  };
}
