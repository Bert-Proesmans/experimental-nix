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
    # Pinned: a numeric uid stored on persistent storage only keeps its owner if the uid does not change. Nothing of
    # this user is persisted today; /var/lib/nixos, which remembers allocated uids, is not persisted either.
    uid = 1000;
    extraGroups = [
      "kvm"
      config.users.groups.coders.name
    ];
  };
  users.groups.coders = { };

  # --- ephemeral ---
  # /etc, and with it /etc/passwd, is rebuilt at every boot, so users are only what this configuration says.
  users.mutableUsers = false;

  # "uninitialized" makes systemd generate an id on the first boot; systemd-machine-id-commit then persists it.
  # REF; https://nix-community.github.io/preservation/examples.html
  boot.initrd.systemd.tmpfiles.settings.preservation."/sysroot/persistent/etc/machine-id".f = {
    argument = "uninitialized\n";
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

  # Only the identity of the host survives a reboot: its machine id and its ssh host keys. deploy.nu writes them below
  # stateRoot.
  # Entries with inInitrd are set up in the initrd, the others in stage 2.
  proesmans.deploy.stateRoot = "/persistent";
  preservation = {
    enable = true;
    preserveAt."/persistent".files = [
      {
        file = "/etc/machine-id";
        inInitrd = true;
        how = "symlink";
        configureParent = true;
        # D-Bus breaks if this symlink points to nothing.
        createLinkTarget = true;
      }
    ]
    # sshd-keygen writes a missing host key through its symlink.
    ++ map (key: {
      file = key.path;
      how = "symlink";
      configureParent = true;
    }) config.services.openssh.hostKeys;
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

  # Remote development in the browser. The port is opened through facts.toml.
  # WARN; no authentication; assumes the host sits on an isolated network.
  services.code-server = {
    enable = true;
    host = "0.0.0.0";
    port = 4444;
    auth = "none";
    disableTelemetry = true;
    disableUpdateCheck = true;
    extraGroups = [ config.users.groups.coders.name ];

    package = pkgs.vscode-with-extensions.override {
      # The upstream release binary: nixpkgs' code-server is not cached by Hydra (2026-10).
      vscode = pkgs.callPackage ./code-server-bin.nix { };
      vscodeExtensions = [
        pkgs.vscode-extensions.jnoortheen.nix-ide
        pkgs.vscode-extensions.rust-lang.rust-analyzer
        pkgs.vscode-extensions.thenuprojectcontributors.vscode-nushell-lang
      ];
    };

    # The nushell extension runs its language server as `nu --lsp`.
    extraPackages = [ pkgs.nushell ];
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
    pkgs.nil # Nix LSP
    pkgs.nixfmt # nixfmt
    pkgs.clang-tools # clangd (LSP)
    (pkgs.python3.withPackages (p: [ p.virtualenv ]))
    # rust development tools
    pkgs.rustc
    pkgs.cargo
    pkgs.rustfmt
    pkgs.clippy
    pkgs.rust-analyzer # Rust LSP
  ];
}
