{
  imports = [
    ./filesystems.nix
    ./hardware-configuration.nix
    ./build-next.nix
  ];

  ## Signing
  #
  # maintainers/update.nu push signs the systems it sends, so the other hosts accept them.
  # WARN; Keep this key out of nix.settings.secret-key-files. The nix daemon would then sign every build, also those of
  # the unmerged branch next (build-next.nix), and the other hosts would accept them.
  # SEEALSO; modules/binary-cache, which reads the public key from discovered.json
  #
  # Make the key pair using;
  # maintainers/deploy.nu generate-secrets builder
  #
  # Replace the key pair in this order;
  #   1. Copy the current public key into publicKeys of modules/binary-cache, delete secrets/nix-signing-key.age, and make
  #      the new key pair.
  #   2. Update every other host and reboot it. It then trusts both keys.
  #   3. Update builder. A push signs with the new key from then on.
  #   4. Remove the copied public key and update every host.
  # WARN; A host that skips step 2 refuses every push after step 3.
  #
  # TODO; Enable, then make the key pair. Until then maintainers/update.nu push has no key to sign with.
  #
  # proesmans.secrets.nix-signing-key.generate = "nix-signing-key";

  # NOTE; nix-build evaluates ci.nix in this unit, outside the cgroup of the nix-daemon that runs the builds.
  #
  # WARN; Assumes these limits fit; they are not measured. Check using;
  # systemctl show build-next --property=MemoryPeak
  systemd.services.build-next.serviceConfig = {
    MemoryHigh = "40%"; # of physical RAM
    MemoryMax = "50%"; # of physical RAM
  };

  # Ignore below
  # Consistent defaults across all machine configurations.
  system.stateVersion = "26.11";
}
