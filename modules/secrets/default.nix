{
  config,
  lib,
  pkgs,
  ...
}:
let
  self = config.proesmans.hosts.${config.proesmans.host};
  secrets = lib.attrValues config.proesmans.secrets;

  store = "/var/lib/credstore.encrypted";
  key = if self.tpm then "host+tpm2" else "host";
  # deploy.nu passes the name as an argument of a root helper: anything but these characters could leave the store.
  common = ''
    const STORE = ${builtins.toJSON store}

    def check-name [name: string] {
      if $name !~ '^[A-Za-z0-9_-]+$' {
        error make { msg: "a credential name is letters, digits, - and _" }
      }
    }
  '';

  storeCredential = pkgs.writeNushellApplication {
    name = "deploy-store-credential";
    runtimeInputs = [
      config.systemd.package
      pkgs.coreutils
    ];
    text = ''
      ${common}

      # The secret on stdin goes straight to systemd-creds.
      def main [name: string] {
        let file = $STORE | path join $name
        let new = $"($file).new"
        try {
          check-name $name
          # 0700 directory: files inside are private however systemd-creds creates them.
          ^install -d -m 0700 $STORE
          ^systemd-creds encrypt --with-key=${key} $"--name=($name)" - $new
          # A round trip proves the key works on this machine; the plaintext only crosses a pipe to wc.
          let size = ^systemd-creds decrypt $"--name=($name)" $new - | ^wc --bytes | str trim | into int
          if $size == 0 {
            error make { msg: $"($name) is empty or does not decrypt" }
          }
          ^chmod 0600 $new
          ^mv -f $new $file
        } catch {|error|
          rm --force $new
          print --stderr $"deploy-store-credential: ($error.msg)"
          exit 1
        }
      }
    '';
  };

  listCredentials = pkgs.writeShellApplication {
    name = "deploy-list-credentials";
    runtimeInputs = [
      pkgs.coreutils
      pkgs.findutils
    ];
    text = ''
      store=${lib.escapeShellArg store}
      if [ -d "$store" ]; then
        find "$store" -mindepth 1 -maxdepth 1 -type f ! -name '*.new' -printf '%f\n' | sort
      fi
    '';
  };

  removeCredential = pkgs.writeNushellApplication {
    name = "deploy-remove-credential";
    text = ''
      ${common}

      def main [name: string] {
        check-name $name
        rm --force ($STORE | path join $name)
      }
    '';
  };
in
{
  options.proesmans.secrets = lib.mkOption {
    default = { };
    description = ''
      External secrets, issued by a third party: age files encrypted to modules/secrets/master.recipients, pushed to the
      host by deploy.nu as systemd credentials. Services load them with LoadCredentialEncrypted.
    '';
    type = lib.types.attrsOf (
      lib.types.submodule (
        { name, ... }:
        {
          options = {
            name = lib.mkOption {
              type = lib.types.strMatching "[A-Za-z0-9_-]+";
              default = name;
              readOnly = true;
              description = "The name of the credential.";
            };
            file = lib.mkOption {
              type = lib.types.path;
              example = lib.literalExpression "./secrets/discord-log-webhook.age";
              description = ''
                ./secrets/<name>.age in the personality folder of the host.
                Never interpolate it into a string: that copies it to the store, and the file may not exist yet.
              '';
            };
            rotate = lib.mkOption {
              type = lib.types.nullOr lib.types.str;
              default = null;
              example = "Discord: channel settings, Integrations, Webhooks, copy the URL of the webhook";
              description = "Where the issuer rotates the value; regenerate-all-secrets prints it. Required.";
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
    assertions = map (secret: {
      assertion = secret.rotate != null;
      message = "proesmans.secrets.${secret.name}: an external secret says where to rotate it, set rotate.";
    }) secrets;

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

    proesmans.deployUser.helpers = [
      storeCredential
      listCredentials
      removeCredential
    ];
  };
}
