{ config, lib, ... }:
let
  cfg = config.proesmans.deploy;
  self = config.proesmans.facts.self;
  # A services.openssh.hostKeys entry (free-form attrs) as its path and the ssh-keygen options NixOS uses for it.
  # REF; nixos/modules/services/networking/ssh/sshd.nix, the sshd-keygen service
  #
  # NOTE; ssh-keygen has no long-form flags.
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
in
{
  options.proesmans.deploy.stateRoot = lib.mkOption {
    type = lib.types.str;
    default = "";
    example = "/persistent";
    description = ''
      Where an ephemeral root keeps its state, which the host brings back at boot (preservation): the installer writes the
      machine-id and the sshd host keys below it, the credential helpers keep the store and its host key there.
    '';
  };

  options.proesmans.deploy.helpers = lib.mkOption {
    type = lib.types.listOf lib.types.package;
    default = [ ];
    description = ''
      Root-owned programs that maintainers/deploy.nu runs as root on the target, as <system profile>/bin/<meta.mainProgram>:
      with sudo on a running host, through nixos-enter in the installer.
    '';
  };

  options.proesmans.deploy.manifest = lib.mkOption {
    readOnly = true;
    description = ''
      Everything maintainers/deploy.nu reads of this host, in one evaluation of
      `<host>.nix -A system.config.proesmans.deploy.manifest`. deploy.nu checks its shape (parse-host-manifest): change both
      together.
    '';
    default = {
      facts = self;
      secrets = map (secret: { inherit (secret) name rotate; }) (lib.attrValues config.proesmans.secrets);
      inherit (cfg) stateRoot;
      sshHostKeys = map (hostKey config.proesmans.facts.hostName) config.services.openssh.hostKeys;
    };
  };

  # The installer chroot runs the helpers from the installed profile.
  config.environment.systemPackages = cfg.helpers;
}
