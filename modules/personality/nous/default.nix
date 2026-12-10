{
  config,
  inputs,
  lib,
  pkgs,
  ...
}:
{
  imports = [
    ./hardware-configuration.nix
    ./filesystems.nix
  ];

  system.stateVersion = "26.05";

  # Agents change fast: take them from the unstable nixpkgs input, the rest of the system stays on the stable one.
  nixpkgs.overlays = [
    (
      final: _prev:
      let
        latest = import inputs.nixpkgs {
          localSystem.system = final.stdenv.hostPlatform.system;
          config.allowUnfreePredicate = pkg: builtins.elem (lib.getName pkg) [ "claude-code" ];
        };
      in
      {
        inherit (latest) claude-code omp;
      }
    )
  ];

  users.users.bert-proesmans = {
    # Keeps the user the owner of its preserved files (~/.config, ~/.local) across boots: they store a numeric uid,
    # and /var/lib/nixos, which remembers the allocated uids, is not persisted.
    uid = 1000;
    extraGroups = [
      "kvm"
      config.users.groups.coders.name
    ];
  };
  users.groups.coders = { };

  # --- ephemeral ---
  fileSystems."/persistent".neededForBoot = true;
  # /etc, and with it /etc/passwd, is rebuilt at every boot, so users are only what this configuration says.
  users.mutableUsers = false;

  # "uninitialized" makes systemd generate an id on the first boot; systemd-machine-id-commit then persists it.
  # REF; https://nix-community.github.io/preservation/examples.html
  boot.initrd.systemd.tmpfiles.settings.preservation."/sysroot/persistent/etc/machine-id".f = {
    argument = "uninitialized";
  };
  # The transient id is mounted on the symlink target, not on /etc/machine-id. "" resets all conditions.
  systemd.services.systemd-machine-id-commit = {
    unitConfig.ConditionPathIsMountPoint = [
      ""
      "/persistent/etc/machine-id"
    ];
    serviceConfig.ExecStart = [
      ""
      "${config.systemd.package}/bin/systemd-machine-id-setup --commit --root /persistent"
    ];
  };

  # Entries with inInitrd are set up in the initrd, the others in stage 2 where user names resolve.
  preservation = {
    enable = true;
    preserveAt."/persistent" = {
      # sshd-keygen writes a missing host key through its symlink.
      files = [
        {
          file = "/etc/machine-id";
          inInitrd = true;
          how = "symlink";
          configureParent = true;
        }
      ]
      ++ map (key: {
        file = key.path;
        how = "symlink";
        configureParent = true;
      }) config.services.openssh.hostKeys;
      users.bert-proesmans.directories = [
        {
          directory = ".config";
          mode = "0700";
        }
        {
          directory = ".local";
          mode = "0700";
        }
      ];
    };
  };

  # --- limits ---
  # 8 GiB of RAM (hardware-configuration.nix). ASSUMPTION; zram compresses 2:1.
  # zram of 50% uncompressed takes at most 25% of the RAM; RAM and a full zram hold 125% uncompressed.
  zramSwap.memoryPercent = 50;
  # oomd kills once RAM and swap are both 70% used; zram then takes 17.5% of the RAM.
  systemd.oomd.settings.OOM.SwapUsedLimit = "70%";
  # Caps, uncompressed: / 35% (filesystems.nix), /tmp 10%, /dev/shm 5%, /run 5%, nix-daemon 45% + 10% swap = 110%.
  # The tmpfs caps (55%) stay below the 70% kill point.
  # TEMPORARY; the caps should add up to at most 100%.

  systemd.services.nix-daemon.serviceConfig = {
    MemoryHigh = "40%";
    MemoryMax = "45%";
    MemorySwapMax = "10%";
  };

  services.journald.settings.Journal = {
    Storage = "volatile";
    RuntimeMaxUse = "256M";
    RuntimeMaxFileSize = "32M";
    MaxFileSec = "1day";
    MaxRetentionSec = "3day";
    RuntimeKeepFree = "128M";
  };

  systemd.coredump.settings.Coredump.Storage = "none";

  boot.tmp.useTmpfs = true;
  boot.tmp.tmpfsSize = "10%";
  boot.devShmSize = "5%";
  # Journal 256M + RuntimeKeepFree 128M fit in 5% (410M).
  boot.runSize = "5%";

  nix.settings = {
    min-free = 2 * 1024 * 1024 * 1024;
    max-free = 10 * 1024 * 1024 * 1024;
  };

  services.openssh = {
    enable = true;
    # Remote development; editors use sftp for file transfers.
    allowSFTP = true;
    settings = {
      PasswordAuthentication = false;
      KbdInteractiveAuthentication = false;
      AuthenticationMethods = "publickey";
      # Editors tunnel through port forwarding.
      AllowTcpForwarding = "yes";
      # Use the client's git/ssh keys on this host.
      AllowAgentForwarding = "yes";
      AllowStreamLocalForwarding = "no";
      X11Forwarding = false;
    };
  };

  # Shared code in /srv/projects: new files keep the directory's group (setgid) and get a default ACL.
  # Repositories that already exist need once: git config core.sharedRepository group
  systemd.tmpfiles.rules =
    let
      group = config.users.groups.coders.name;
      dir = "/srv/projects";
    in
    [
      "d ${dir} 2770 root ${group} - -"
      "A+ ${dir} - - - - group:${group}:rwx"
      "A+ ${dir} - - - - default:group:${group}:rwx"
    ];

  environment.sessionVariables = {
    XDG_CACHE_HOME = "$HOME/.cache";
    XDG_CONFIG_HOME = "$HOME/.config";
    XDG_DATA_HOME = "$HOME/.local/share";
    XDG_STATE_HOME = "$HOME/.local/state";
    GIT_AUTHOR_NAME = "Bert-and-Bot";
    GIT_AUTHOR_EMAIL = "bot@proesmans.eu";
    GIT_COMMITTER_NAME = "Bert-and-Bot";
    GIT_COMMITTER_EMAIL = "bot@proesmans.eu";
  };

  # gh answers git's credential requests for github.com and gist.github.com with its stored login.
  programs.git = {
    enable = true;
    config.credential = {
      "https://github.com".helper = "!${lib.getExe pkgs.gh} auth git-credential";
      "https://gist.github.com".helper = "!${lib.getExe pkgs.gh} auth git-credential";
    };
  };

  environment.systemPackages = [
    pkgs.gh
    (pkgs.symlinkJoin {
      name = "agents-wrapped";
      paths = [
        pkgs.claude-code
        pkgs.omp
      ];
      nativeBuildInputs = [ pkgs.makeShellWrapper ];
      # WARN; '--set' would expand $HOME at build time (/homeless-shelter). '--run' expands it at runtime.
      postBuild = ''
        wrapProgram $out/bin/claude \
          --run 'export CLAUDE_CONFIG_DIR="$XDG_CONFIG_HOME/claude"' \
          --set-default CLAUDE_CODE_DISABLE_AUTO_MEMORY 1 \
          --set-default CLAUDE_CODE_ENABLE_TASKS 0

        # PI_CONFIG_DIR is relative to $HOME: '.config/omp' ends up under XDG_CONFIG_HOME.
        wrapProgram $out/bin/omp \
          --set-default PI_CONFIG_DIR '.config/omp'
      '';
    })
    pkgs.nushell
    pkgs.nil
    pkgs.nixfmt
    pkgs.clang-tools
    (pkgs.python3.withPackages (p: [ p.virtualenv ]))
    pkgs.rustc
    pkgs.cargo
    pkgs.rustfmt
    pkgs.clippy
    pkgs.rust-analyzer
  ];
}
