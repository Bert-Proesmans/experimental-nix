{ config, lib, ... }:
let
  cfg = config.proesmans.deploy;
  self = config.proesmans.facts.self;
  stateRoot = config.proesmans.ephemeral.stateRoot;

  # A services.openssh.hostKeys entry as its path and the ssh-keygen arguments sshd-keygen uses for it.
  # REF; nixos/modules/services/networking/ssh/sshd.nix
  #
  # NOTE; ssh-keygen has no long flags.
  hostKey = comment: key: {
    inherit (key) path;
    args = [
      "-t" # Key type
      key.type
      "-C" # Comment
      (key.comment or comment)
    ]
    ++ lib.optionals (key ? bits) [
      "-b" # Key size, bits
      (toString key.bits)
    ]
    ++ lib.optionals (key ? rounds) [
      "-a" # KDF rounds
      (toString key.rounds)
    ]
    ++ lib.optional (key.openSSHFormat or false) "-o"; # OpenSSH private key format
  };

  # In a sudo rule: refuse every argument.
  #
  # WARN; Until nushell releases a complete fix, `--help;<command>` as an argument runs the command as root.
  emptyArgs = ''""'';

  # NOTE; The installer has no preservation mounts: deploy.nu (link-preserved) recreates these below /mnt before
  # nixos-install.
  preserved =
    if stateRoot == null then
      {
        directories = [ ];
        files = [ ];
      }
    else
      let
        preserveAt = config.preservation.preserveAt.${stateRoot};
      in
      {
        directories = map (entry: {
          path = entry.directory;
          inherit (entry) mode;
        }) (lib.filter (entry: entry.how != "_intermediate") preserveAt.directories);
        files = map (entry: entry.file) preserveAt.files;
      };
in
{
  options.proesmans.deploy.helpers = lib.mkOption {
    type = lib.types.listOf lib.types.package;
    default = [ ];
    description = ''
      Programs that help install and update the host. A helper MUST take its input from stdin.
    '';
  };

  options.proesmans.deploy.hostKeyFile = lib.mkOption {
    type = lib.types.str;
    readOnly = true;
    default = "/var/lib/secrets/host-key";
    description = ''
      Where the host keeps its host private key, which decrypts its secrets (modules/secrets). A host with a TPM holds it
      as a systemd credential sealed to that TPM, any other host as it is.
    '';
  };

  options.proesmans.deploy.manifest = lib.mkOption {
    readOnly = true;
    description = ''
      Everything deploy.nu reads of this host, in one evaluation of `<host>.nix -A system.config.proesmans.deploy.manifest`.
      Change it together with parse-host-manifest of deploy.nu, which checks its shape.
    '';
    default = {
      facts = self;
      secrets = map (secret: {
        inherit (secret)
          name
          rotate
          generate
          length
          ;
      }) (lib.attrValues config.proesmans.secrets);
      # Where the host keeps its state: the state root of an ephemeral root, else the root itself.
      stateRoot = lib.defaultTo "/" stateRoot;
      inherit (cfg) hostKeyFile;
      inherit preserved;
      inherit (config.proesmans.encrypt) volumeKeys;
      sshHostKeys = map (hostKey config.proesmans.facts.hostName) config.services.openssh.hostKeys;
      binding =
        if self.encrypted then { inherit (config.proesmans.encrypt.unlock.binding) sss unarmed; } else null;
    };
  };

  config = {
    environment.systemPackages = cfg.helpers;

    # The pre-switch checks of the system, for update.nu and boot-system to run with the action that follows.
    #
    # NOTE; `switch-to-configuration check` runs them with the action check, which nixpkgs treats like switch: it refuses
    # a changed switch inhibitor (eg; another dbus implementation) that boot accepts.
    system.systemBuilderCommands = ''
      ln --symbolic ${config.system.preSwitchChecksScript} $out/pre-switch-checks
    '';

    ## Builder account
    #
    # The account for deploy.nu and update.nu to log in with on a running host. As root it runs the helpers, and nothing
    # else.
    users.users.builder = {
      isSystemUser = true;
      group = config.users.groups.builder.name;
      # NOTE; security.sudo-rs.execWheelOnly lets only members of wheel execute sudo.
      extraGroups = [ config.users.groups.wheel.name ];
      # Without this, a system user gets nologin as its shell and every command sent over ssh fails.
      useDefaultShell = true;
      # TODO; Authorize the login key of the deployer.
      openssh.authorizedKeys.keys = [ ];
    };
    users.groups.builder = { };

    # Lets builder run each helper as root without a password.
    #
    # WARN; Keep this the path that the deploy scripts call. sudo compares paths, and does not notice that this one is a
    # link to the program in the package of the helper: with lib.getExe here, it refuses the call.
    #
    # REF; https://github.com/trifectatechfoundation/sudo-rs/blob/v0.2.16/src/common/resolve.rs#L305-L317
    security.sudo-rs.extraRules = [
      {
        users = [ config.users.users.builder.name ];
        runAs = "root";
        commands = map (helper: {
          command = "/run/current-system/sw/bin/${helper.meta.mainProgram} ${emptyArgs}";
          options = [ "NOPASSWD" ];
        }) cfg.helpers;
      }
    ];

    # WARN; Without this, sudo hands over the PATH of builder, and a helper finds in it what its own packages lack:
    # clevis looks for a program clevis-luks, so builder could put one there that runs as root.
    security.sudo-rs.extraConfig = ''
      Defaults:${config.users.users.builder.name} secure_path="/run/current-system/sw/bin"
    '';
  };
}
