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
      Programs that help install and update the host. The builder account may run each of them as root without
      arguments. Helpers must read their inputs from stdin.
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
      secrets = map (secret: { inherit (secret) name rotate generate; }) (
        lib.attrValues config.proesmans.secrets
      );
      # Where the host keeps its state: the state root of an ephemeral root, else the root itself.
      stateRoot = lib.defaultTo "/" stateRoot;
      inherit preserved;
      inherit (config.proesmans.encrypt) volumeKeys;
      sshHostKeys = map (hostKey config.proesmans.facts.hostName) config.services.openssh.hostKeys;
      binding =
        if self.encrypted then
          { inherit (config.proesmans.encrypt.unlock.binding) sss unarmed gate; }
        else
          null;
    };
  };

  config = {
    environment.systemPackages = cfg.helpers;

    ## Builder account
    #
    # The automation account for updating hosts. As root it runs only the helpers.
    users.users.builder = {
      isSystemUser = true;
      group = config.users.groups.builder.name;
      # NOTE; security.sudo-rs.execWheelOnly lets only members of wheel execute sudo.
      extraGroups = [ config.users.groups.wheel.name ];
      # Without this, a system user gets nologin as its shell and every command sent over ssh fails.
      useDefaultShell = true;
      # TODO; Authorize the login key of the deployer as "restrict ssh-ed25519 ..": the deploy scripts and nix copy only
      # run commands.
      openssh.authorizedKeys.keys = [ ];
    };
    users.groups.builder = { };

    # Lets builder run each helper as root without a password.
    #
    # NOTE; The helpers are allowed by their path in /run/current-system/sw/bin (environment.systemPackages), because
    # it stays the same across updates. A /nix/store path changes with every update of a helper, and the deploy scripts
    # would have to resolve it before each call: needless complexity.
    #
    # WARN; The `""` refuses every argument, because nushell can run part of an argument as code: up to 0.117.0,
    # `--help;<command>` runs the command as root.
    security.sudo-rs.extraRules = [
      {
        users = [ config.users.users.builder.name ];
        runAs = "root";
        commands = map (helper: {
          command = ''/run/current-system/sw/bin/${helper.meta.mainProgram} ""'';
          options = [ "NOPASSWD" ];
        }) cfg.helpers;
      }
    ];

    # WARN; Without this, sudo hands over the PATH of builder. A program that a helper misses in its own packages then
    # comes from there and runs as root, eg clevis-luks, which clevis looks for and no package has.
    security.sudo-rs.extraConfig = ''
      Defaults:${config.users.users.builder.name} secure_path="/run/current-system/sw/bin"
    '';
  };
}
