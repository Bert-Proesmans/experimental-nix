# REF; https://github.com/Bert-Proesmans/nix/blob/main/flake/homeModules/users/bert-proesmans/default.nix
{
  lib,
  osConfig,
  pkgs,
  ...
}:
let
  # Every other host with ssh, by its host name: `ssh builder`.
  sshPeers = lib.filterAttrs (_: host: host.services ? ssh) (
    removeAttrs osConfig.proesmans.facts.hosts [ osConfig.proesmans.facts.hostName ]
  );

  smartEditor = pkgs.writeShellApplication {
    name = "smart-editor";
    runtimeInputs = [ pkgs.vim ];
    text = ''
      fallback() {
        exec vim \
          -N \
          -u NONE \
          -i NONE \
          -n \
          --noplugin \
          --cmd 'set nobackup nowritebackup noswapfile noundofile viminfo= history=0 nomodeline backspace=indent,eol,start' \
          -- "$@"
      }

      # Manual override for ultra-sensitive edits: NO_VSCODE_EDITOR=1 sops file.yaml
      if [[ -n "''${NO_VSCODE_EDITOR:-}" ]]; then
        fallback "$@"
      fi

      # Optional: automatically keep known secret/RAM-temp paths inside vim
      # for arg in "$@"; do
      #   case "$arg" in
      #     /dev/shm/*|*.sops.*|*.age) fallback "$@" ;;
      #   esac
      # done

      # Require an active VS Code Remote CLI IPC socket (avoids stale tmux sockets)
      if [[ -z "''${VSCODE_IPC_HOOK_CLI:-}" || ! -S "''${VSCODE_IPC_HOOK_CLI}" ]]; then
        fallback "$@"
      fi

      # Ensure `code` resolves to the remote-cli shim
      vscode_bin="$(command -v code || true)"
      if [[ -z "''${vscode_bin}" || "''${vscode_bin}" != *remote-cli* ]]; then
        fallback "$@"
      fi

      exec "''${vscode_bin}" --wait -- "$@"
    '';
  };
in
{
  home.packages = [
    pkgs.dust
    pkgs.mdcat
    # rga searches PDFs, archives and office documents by running rg, so it shares the ripgrep config.
    pkgs.ripgrep-all
  ];

  home.sessionVariables = {
    EDITOR = lib.getExe smartEditor;
    VISUAL = lib.getExe smartEditor;
  };

  home.keyboard.options = [
    # CAPS-LOCK -> CONTROL
    "ctrl:nocaps"
    # SHIFT-L + SHIFT-R -> CAPS LOCK
    "shift:both_capslock"
  ];

  programs.bash.enable = true;
  programs.bash.shellOptions = [
    "histappend"
    "checkwinsize"
    "extglob"
    "globstar"
    # Warn if closing shell with running jobs.
    "checkjobs"
    # Ignore minor misspellings of the cd argument.
    "cdspell"
  ];
  # ls-like aliases come from eza.
  programs.bash.shellAliases = {
    ".." = "cd ..";
    cat = "bat --paging=never";
    gc = "git commit";
    ga = "git commit --amend";
  };

  # Activate the development environment when entering project folders.
  programs.direnv = {
    enable = true;
    nix-direnv.enable = true;
    config.global = {
      load_dotenv = true;
      strict_env = true;
      warn_timeout = "5s";
      hide_env_diff = true;
    };
  };

  programs.ssh.enable = true;
  programs.ssh.enableDefaultConfig = false;
  programs.ssh.settings = lib.mapAttrs' (
    _: host:
    lib.nameValuePair host.hostname {
      HostName = host.services.ssh.host;
      Port = host.services.ssh.port;
      HashKnownHosts = false;
      ForwardAgent = false;
    }
  ) sshPeers;

  programs.atuin.enable = true;
  programs.atuin.settings = {
    update_check = false;
    dialect = "uk";
    enter_accept = true;
    prefers_reduced_motion = true;
    filter_mode_shell_up_key_binding = "directory";
  };

  programs.bat.enable = true;
  programs.bat.extraPackages = [ pkgs.bat-extras.batman ];
  programs.bat.config.theme = "Visual Studio Dark+";
  programs.broot.enable = true;
  programs.eza.enable = true;
  programs.eza.git = true;
  programs.fzf.enable = true;
  # Leaves Ctrl-R to atuin.
  programs.fzf.historyWidget.command = "";
  programs.fd.enable = true;
  programs.fd.ignores = [
    ".git/"
    "*.bak"
  ];
  programs.fd.extraOptions = [
    "--hidden"
    "--ignore-case"
    "--absolute-path"
  ];
  programs.ripgrep.enable = true;
  programs.ripgrep.arguments = [
    "--hidden"
    # NOTE; rg follows the user gitignore.
    "--max-columns=150" # Characters
    "--max-columns-preview"
    "--smart-case"
  ];
  # Enables command 'tldr'
  programs.tealdeer.enable = true;
  programs.tealdeer.settings = {
    updates.auto_update = true;
    display.use_pager = true;
  };

  programs.git = {
    enable = true;
    settings = {
      user.name = "Bert Proesmans";
      user.email = "bproesmans@hotmail.com";
      log.date = "iso";
      init.defaultBranch = "master";
      commit.verbose = true;
      push.autoSetupRemote = true;
      pull.rebase = true;
      help.autocorrect = 10; # Tenths of a second, so 1 second
      branch.sort = "-committerdate";
      tag.sort = "taggerdate";
      diff.algorithm = "histogram";
      # Give detected moves a different color.
      diff.colorMoved = "default";
      diff.colorMovedWS = "allow-indentation-change";
      # Conflicts also show the common ancestor.
      merge.conflictstyle = "zdiff3";
      # Squash `git commit --fixup <commit>` into its target, and stash and move the branches along.
      rebase.autosquash = true;
      rebase.autostash = true;
      rebase.updateRefs = true;
      # Remember conflict resolutions and re-apply them on similar conflicts.
      rerere.enabled = true;
      commit.gpgSign = false;
      tag.gpgSign = false;
      transfer.fsckobjects = true;
      fetch.fsckobjects = true;
      receive.fsckObjects = true;
    };
    signing.format = "ssh";
    ignores = [
      # Dotfiles and dot directories, except the git ones.
      ".*"
      "!.gitignore"
      "!.gitkeep"
      "*.pdb"
      "*.qcow2"
      # 'result' can be a directory or a file symlink and is a generic name, so only the one at the root.
      "/result"
      "debug/"
      "target/"
    ];
  };

  programs.delta = {
    enable = true;
    enableGitIntegration = true;
    options.interactive.keep-plus-minus-markers = false;
  };

  editorconfig.enable = true;
  editorconfig.settings = {
    "*" = {
      charset = "utf-8";
      end_of_line = "lf";
      trim_trailing_whitespace = true;
      insert_final_newline = true;
      max_line_width = 130; # Characters
      indent_style = "tab";
      indent_size = 2;
    };
    # WARN; nixfmt ignores editorconfig.
    # REF; https://github.com/NixOS/nixfmt/blob/master/standard.md#editor-config
    "*.nix".indent_style = "space";
    "*.rsc".indent_style = "space";
  };

  # Ignore below
  # Consistent defaults across all machine configurations.
  # WARN; The release of the first activation on this host; read the home-manager release notes before raising it.
  home.stateVersion = "26.11";
}
