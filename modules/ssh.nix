{ config, lib, ... }:
let
  sshHosts = lib.filterAttrs (_: host: host.services ? ssh) config.proesmans.facts.hosts;

  # The sshd host keys deploy.nu recorded in the discovered.json of each host, so nobody has to trust them on first use.
  # A host without recorded keys gets no entry: ssh still asks there.
  # WARN; Every install makes new host keys: the other hosts refuse the reinstalled host until they run a system built
  # with its new discovered.json.
  fleetKnownHosts = lib.concatMapAttrs (
    name: host:
    let
      ssh = host.services.ssh;
      # NOTE; ssh looks up a host on a port other than 22 as [host]:port first, then as the bare host.
      knownName = if ssh.port == 22 then ssh.host else "[${ssh.host}]:${toString ssh.port}";
    in
    # NOTE; An entry of programs.ssh.knownHosts holds a single key, so the keys of a host are numbered.
    lib.listToAttrs (
      lib.imap0 (
        index: publicKey:
        lib.nameValuePair "${name}-${toString index}" {
          hostNames = [ knownName ];
          inherit publicKey;
        }
      ) host.sshHostPublicKeys
    )
  ) sshHosts;
in
{
  ## SSH
  #
  # The pinned host keys of the fleet and of the git forges, for every account including root.
  # REF; https://api.github.com/meta
  # REF; https://docs.gitlab.com/user/gitlab_com/#ssh-known_hosts-entries
  # REF; https://man.sr.ht/git.sr.ht/#ssh-host-keys
  # REF; https://docs.codeberg.org/security/ssh-fingerprint/
  programs.ssh.knownHosts = fleetKnownHosts // {
    "github.com".publicKey =
      "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIOMqqnkVzrm0SdG6UOoqKLsabgH5C9okWi0dh2l9GKJl";
    "gitlab.com".publicKey =
      "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIAfuCHKVTjquxvt6CM6tdG4SLp1Btn/nOeHHE5UOzRdf";
    "git.sr.ht".publicKey =
      "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIMZvRd4EtM7R+IHVMWmDkVU3VLQTSwQDSAvW0t2Tkj60";
    "codeberg.org".publicKey =
      "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIIVIC02vnjFyL+I4RHfvIGNtOgJMe769VTF1VR4EB3ZB";
  };

  # NOTE; No ssh listeners on VSOCK; skipping the generator is the only way to stop it creating them.
  systemd.generators.systemd-ssh-generator = lib.mkDefault "/dev/null";
}
