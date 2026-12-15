{ lib, ... }:
{
  # --- ssh ---
  # The pinned host keys of the git forges, for every account including root (nix fetching over ssh).
  # The published host keys, checked 2026-12-09 against ssh-keyscan and the documentation of each forge:
  # https://api.github.com/meta, https://docs.gitlab.com/user/gitlab_com/#ssh-known_hosts-entries,
  # https://man.sr.ht/git.sr.ht/#ssh-host-keys, https://docs.codeberg.org/security/ssh-fingerprint/
  programs.ssh.knownHosts = {
    "github.com".publicKey =
      "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIOMqqnkVzrm0SdG6UOoqKLsabgH5C9okWi0dh2l9GKJl";
    "gitlab.com".publicKey =
      "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIAfuCHKVTjquxvt6CM6tdG4SLp1Btn/nOeHHE5UOzRdf";
    "git.sr.ht".publicKey =
      "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIMZvRd4EtM7R+IHVMWmDkVU3VLQTSwQDSAvW0t2Tkj60";
    "codeberg.org".publicKey =
      "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIIVIC02vnjFyL+I4RHfvIGNtOgJMe769VTF1VR4EB3ZB";
  };

  # No ssh listeners on VSOCK; skipping the generator is the only way to stop it creating them.
  systemd.generators.systemd-ssh-generator = lib.mkDefault "/dev/null";
}
