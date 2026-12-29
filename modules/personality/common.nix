{
  config,
  inputs,
  lib,
  lock,
  ...
}:
{
  ## Sudo
  #
  security.sudo-rs = {
    enable = true;
    # Only members of wheel may execute sudo. What each of them may run takes a rule of its own.
    execWheelOnly = true;
  };
  # NOTE; Only sudo-rs; the installer profile (bootstrap) enables classic sudo next to it.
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
    openssh.authorizedKeys.keys =
      let
        sshd = config.services.openssh.settings;
        # The operator needs a terminal on every host, and forwarding only where sshd allows it: on the hosts for remote
        # development (devlin, nous), whose editors tunnel through it.
        keyOptions = lib.concatStringsSep "," (
          [
            "restrict" # Nothing but commands, unless allowed below
            "pty"
          ]
          ++ lib.optional (sshd.AllowTcpForwarding != "no") "port-forwarding"
          ++ lib.optional (sshd.AllowAgentForwarding == "yes") "agent-forwarding"
        );
      in
      map (key: "${keyOptions} ${key}") [
        "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIDOs8kDMMm/QFeELt79EG9akdfX7dlfRuTezwVEqbPsM bert@B-PC"
        "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAILEeQ/KEIWbUKBc4bhZBUHsBB0yJVZmBuln8oSVrtcA5 bert@B-PC"
        "ecdsa-sha2-nistp384 AAAAE2VjZHNhLXNoYTItbmlzdHAzODQAAAAIbmlzdHAzODQAAABhBH5WVNyRTAFtADaEkqN1rJQfgzJ2uDBfRFFeE1Y8FojCmnBZp2cNyycU45P7kApraFXJmUUDHfxDPlwd5b1eNwMXD2Ua1C089zaUR6K8YxUvYlSs8JzYubhRp8XfcPmuhQ== bert+admin@DESKTOP-A2BI391"
      ];
  };

  security.sudo-rs.extraRules = lib.mkMerge [
    # NOTE; The sudo-rs module lets every member of wheel run every command, and has no option to leave that rule out.
    # The last rule that matches wins: this one follows it (mkOrder 600) and cancels it. Rules of accounts come later.
    (lib.mkOrder 601 [
      {
        groups = [ config.users.groups.wheel.name ];
        commands = [ "!ALL" ];
      }
    ])
    (lib.mkIf config.users.users.bert-proesmans.enable [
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
    ])
  ];

  ## SSH server
  #
  # Public keys only, no SFTP, no forwarding. A host that needs more _must_ override with mkForce.
  services.openssh = {
    enable = true;
    allowSFTP = false;
    settings = {
      PasswordAuthentication = false;
      KbdInteractiveAuthentication = false;
      AuthenticationMethods = "publickey";
      AllowTcpForwarding = "no";
      X11Forwarding = false;
      AllowAgentForwarding = "no";
      AllowStreamLocalForwarding = "no";
    };
  };

  ## Health
  #
  # A generation that fails to boot gives way to an older one. The live image (deploy = "none") has only one.
  #
  # WARN; A fallback stays silent when the older generation has proesmans.services.notify off.
  proesmans.health.enable = config.proesmans.facts.self.deploy != "none";

  ## Kernel modules
  #
  # Module loading locks once the boot is done.
  #
  # NOTE; The live image (deploy = "none") stays unlocked, because installing a host needs modules of disks and
  # filesystems.
  # WARN; Whatever needs a new module after that fails until a reboot, eg a USB device or an update that adds one. List
  # the modules a service loads late in boot.kernelModules.
  security.lockKernelModules = config.proesmans.facts.self.deploy != "none";

  ## No wifi
  #
  # NOTE; No host uses wifi. Even so, systemd-networkd looks up nl80211 (the wifi netlink family) every time it starts.
  # WARN; A blacklist only stops loading by alias. A module that depends on cfg80211 or mac80211 (any wifi driver) still
  # loads them as its dependencies, and so does an explicit modprobe by name.
  boot.blacklistedKernelModules = [
    "cfg80211"
    "mac80211"
  ];
  # NOTE; On by default with hardware.enableRedistributableFirmware = true.
  hardware.wirelessRegulatoryDatabase = false;

  ## No containers
  #
  # NOTE; No host uses systemd-nspawn. NixOS installs its service template on every host.
  systemd.suppressedSystemUnits = [ "systemd-nspawn@.service" ];

  ## Resolved
  #
  services.resolved = {
    enable = true;
    settings.Resolve = {
      # Disabled in favour of mDNS
      LLMNR = false;
      # NOTE; MulticastDNS is up to modules/mdns, which turns it on where a host or a peer of its domain uses .local.
      Domains = [ "~." ];
    };
  };

  ## Networking
  #
  networking.useNetworkd = true;
  networking.useDHCP = true;

  ## Nix settings
  #
  nix.settings = {
    connect-timeout = 5; # seconds, to a binary cache; default 15
    log-lines = 25; # Default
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

  ## Locale (Belgium)
  #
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
