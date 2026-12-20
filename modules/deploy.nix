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
      Programs deploy.nu runs as root on the target, as <system profile>/bin/<meta.mainProgram>: with sudo on a running
      host, through nixos-enter in the installer.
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
      secrets = map (secret: { inherit (secret) name rotate; }) (lib.attrValues config.proesmans.secrets);
      # Where the host keeps its state: the state root of an ephemeral root, else the root itself.
      stateRoot = lib.defaultTo "/" stateRoot;
      inherit preserved;
      inherit (config.proesmans.encrypt) volumeKeys;
      sshHostKeys = map (hostKey config.proesmans.facts.hostName) config.services.openssh.hostKeys;
      binding =
        if self.encrypted then { inherit (config.proesmans.encrypt.unlock.binding) sss unarmed; } else null;
    };
  };

  # The installer chroot runs the helpers from the installed profile.
  config.environment.systemPackages = cfg.helpers;
}
