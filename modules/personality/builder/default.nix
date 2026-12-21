{ config, ... }:
{
  imports = [
    ./filesystems.nix
    ./hardware-configuration.nix
    ./build-next.nix
  ];

  ## Signing
  #
  # NOTE; Nix signs every path it builds here, so the other hosts accept those paths from the binary cache and from
  # an account they do not trust, once modules/binary-cache lists the public key.
  #
  # Make the key pair using;
  # maintainers/deploy.nu generate-secrets builder
  #
  # WARN; Nix signs a path only when it builds it, and another host refuses a system that needs an unsigned one. After
  # an install and after every new key pair, sign what the store already holds using;
  # sudo nix store sign --all --key-file /run/keys/nix-signing-key
  #
  # Replace the key pair in this order;
  #   1. Delete secrets/nix-signing-key.age, make the new key pair, and add its public key to publicKeys of
  #      modules/binary-cache.
  #   2. Update every other host and reboot it. It then trusts both keys.
  #   3. Update builder, which signs with the new key from then on, and sign its store.
  #   4. Remove the old public key and update every host.
  # WARN; A host that skips step 2 refuses everything builder builds after step 3.
  proesmans.secrets.nix-signing-key.generate = "nix-signing-key";
  # WARN; Every build on this host fails while this file is missing, eg until deploy.nu push-host-key has stored the
  # host private key. Reboot after that, because the host decrypts its secrets at boot.
  # WARN; Only root can read this file, so a build by any other account in a store of its own always fails. Build there
  # using;
  # nix build --store <folder> --option secret-key-files "" …
  nix.settings.secret-key-files = [ config.proesmans.secrets.nix-signing-key.path ];

  services.openssh = {
    enable = true;
    allowSFTP = false;
    settings = {
      PasswordAuthentication = false;
      KbdInteractiveAuthentication = false;
      AuthenticationMethods = "publickey";
      AllowTcpForwarding = "no";
      AllowAgentForwarding = "no";
      AllowStreamLocalForwarding = "no";
      X11Forwarding = false;
    };
  };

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
