{
  config,
  inputs,
  lib,
  lock,
  ...
}:
{
  # --- sudo ---
  security.sudo-rs = {
    enable = true;
    # Only wheel executes sudo, and a member of wheel types its password unless a rule of its own says otherwise.
    execWheelOnly = true;
  };
  # Only sudo-rs; the installer profile (bootstrap) enables classic sudo next to it.
  security.sudo.enable = false;

  ## Operator account
  #
  users.users.bert-proesmans = {
    isNormalUser = true;
    description = "Bert Proesmans";
    extraGroups = [
      config.users.groups.wheel.name # Enable 'sudo' for the user
      config.users.groups.systemd-journal.name # Read the systemd service journal without sudo
    ];
    openssh.authorizedKeys.keys = [
      "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIDOs8kDMMm/QFeELt79EG9akdfX7dlfRuTezwVEqbPsM bert@B-PC"
      "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAILEeQ/KEIWbUKBc4bhZBUHsBB0yJVZmBuln8oSVrtcA5 bert@B-PC"
    ];
  };

  security.sudo-rs.extraRules = lib.mkIf config.users.users.bert-proesmans.enable [
    {
      users = [ config.users.users.bert-proesmans.name ];
      commands = [
        {
          command = "ALL";
          options = [
            "NOPASSWD"
            "SETENV"
          ];
        }
      ];
    }
  ];

  # --- no wifi ---
  # No host uses wifi. Even so, something asks the kernel for nl80211 (the wifi netlink family) at boot, the kernel loads
  # cfg80211 under that alias, and cfg80211 warns that regulatory.db is missing. A blacklist stops loading by alias.
  boot.blacklistedKernelModules = [
    "cfg80211"
    "mac80211"
  ];
  # On by default with hardware.enableRedistributableFirmware (beta, bootstrap).
  hardware.wirelessRegulatoryDatabase = false;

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
