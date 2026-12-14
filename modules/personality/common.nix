{
  config,
  inputs,
  lib,
  lock,
  pkgs,
  ...
}:
{
  imports = [
    ./nss-resolve.nix
    ./oom.nix
  ];

  # --- sudo ---
  security.sudo-rs = {
    enable = true;
    # Only wheel executes sudo, and a member of wheel types its password unless a rule of its own says otherwise.
    execWheelOnly = true;
  };
  # Only sudo-rs; the installer profile (bootstrap) enables classic sudo next to it.
  security.sudo.enable = false;

  # --- no wifi ---
  # No host uses wifi. Even so, something asks the kernel for nl80211 (the wifi netlink family) at boot, the kernel loads
  # cfg80211 under that alias, and cfg80211 warns that regulatory.db is missing. A blacklist stops loading by alias.
  boot.blacklistedKernelModules = [
    "cfg80211"
    "mac80211"
  ];
  # On by default with hardware.enableRedistributableFirmware (beta, bootstrap).
  hardware.wirelessRegulatoryDatabase = false;

  # --- Hyper-V guests ---
  # The hotadd rule of virtualisation.hypervGuest writes to every memory block and CPU on every boot. The kernel already
  # onlined the memory blocks at boot, and it answers a write of "online" to an online block with EINVAL, so udev logs a
  # warning per block. This rule only onlines what is still offline.
  # ASSUMPTION; nixpkgs ships its rule under this file name. Same name, added last (mkAfter): when the udev rules are
  # assembled, this file overwrites the nixpkgs one.
  services.udev.packages = lib.mkIf config.virtualisation.hypervGuest.enable (
    lib.mkAfter [
      (pkgs.writeTextFile {
        name = "hyperv-cpu-and-memory-hotadd-udev-rules";
        destination = "/etc/udev/rules.d/99-hyperv-cpu-and-memory-hotadd.rules";
        text = ''
          # Memory hotadd
          SUBSYSTEM=="memory", ACTION=="add", DEVPATH=="/devices/system/memory/memory[0-9]*", ATTR{state}=="offline", ATTR{state}="online"

          # CPU hotadd
          SUBSYSTEM=="cpu", ACTION=="add", DEVPATH=="/devices/system/cpu/cpu[0-9]*", ATTR{online}=="0", ATTR{online}="1"
        '';
      })
    ]
  );

  # --- resolved + mDNS ---
  services.resolved = {
    enable = true;
    settings.Resolve = {
      # Disabled in favour of mDNS
      LLMNR = false;
      # mDNS responder and resolver
      MulticastDNS = true;
      Domains = [ "~." ];
    };
  };

  # --- networking ---
  networking.useNetworkd = true;
  networking.useDHCP = true;

  # --- nix settings ---
  nix.settings = {
    connect-timeout = 5;
    log-lines = 25;
    experimental-features = [
      "nix-command"
      "flakes"
    ];
  };

  # Pin `nixpkgs` in the registry to the exact source this system was built from.
  nix.registry.nixpkgs.to = {
    type = "path";
    path = inputs.nixos;
    narHash = lock.sources.nixos.hash;
  };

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

  # --- locale (Belgium) ---
  # Force be-latin keymap (= BE-AZERTY-ISO)
  services.xserver.xkb.layout = lib.mkDefault "be";
  services.xserver.xkb.variant = lib.mkDefault ""; # Explicitly empty!
  # NOTE; Make CAPSLOCK behave like on Windows, print numbers instead of uppercased special characters.
  services.xserver.xkb.options = lib.mkDefault "caps:digits_row";
  console.useXkbConfig = true;

  time.timeZone = lib.mkDefault "Europe/Brussels";
  i18n = {
    defaultLocale = lib.mkDefault "en_GB.UTF-8";
    extraLocales = [
      "en_GB.UTF-8/UTF-8"
      "nl_BE.UTF-8/UTF-8"
    ];
    # REF; https://man.archlinux.org/man/locale.7
    extraLocaleSettings = {
      LC_NUMERIC = lib.mkDefault "nl_BE.UTF-8";
      LC_TIME = lib.mkDefault "nl_BE.UTF-8";
      LC_MONETARY = lib.mkDefault "nl_BE.UTF-8";
      LC_PAPER = lib.mkDefault "nl_BE.UTF-8";
      LC_NAME = lib.mkDefault "nl_BE.UTF-8";
      LC_ADDRESS = lib.mkDefault "nl_BE.UTF-8";
      LC_TELEPHONE = lib.mkDefault "nl_BE.UTF-8";
      LC_MEASUREMENT = lib.mkDefault "nl_BE.UTF-8";
      LC_IDENTIFICATION = lib.mkDefault "nl_BE.UTF-8";
    };
  };
}
