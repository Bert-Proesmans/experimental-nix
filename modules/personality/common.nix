{
  inputs,
  lib,
  lock,
  ...
}:
{
  # --- boot health ---
  # A new generation gets 3 boots to turn healthy (health.target), else the loader skips it. See ../health.
  health.enable = true;
  boot.loader.systemd-boot.bootCounting.tries = 3;
  # Every host is managed over the network, a host that is not online cannot be reached to be fixed. With dhcpcd,
  # network-online.target is reached when it has a lease.
  systemd.targets.health = {
    requires = [ "network-online.target" ];
    after = [ "network-online.target" ];
  };

  # --- sudo ---
  security.sudo-rs = {
    enable = true;
    execWheelOnly = true;
    wheelNeedsPassword = true;
  };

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
