# Enter a shell with maintainers/deploy.nu and maintainers/update.nu on PATH, with bash completion, using;
# nix-shell
#
# Or with the nix3 command line using;
# nix develop -f shell.nix
{
  inputs ? (import ./lon.nix),
}:
let
  pkgs = import inputs.nixos {
    # NOTE; Empty, like ci.nix: the shell must not depend on the nixpkgs config of whoever enters it.
    config = { };
    overlays = [ (import ./lib.nix { inherit inputs; }).packagesOverlay ];
  };

  deploy = pkgs.writeNushellApplication {
    name = "deploy.nu";
    text = builtins.readFile ./maintainers/deploy.nu;
    runtimeInputs = with pkgs; [
      coreutils
      findutils
      gnugrep
      gnused
      nix
      nixos-anywhere
      openssh
      rage
      git
    ];
  };

  update = pkgs.writeNushellApplication {
    name = "update.nu";
    text = builtins.readFile ./maintainers/update.nu;
    runtimeInputs = with pkgs; [
      coreutils # test, for nixos-rebuild
      nix
      openssh
      nixos-rebuild-ng
      git
    ];
  };
in
pkgs.mkShellNoCC {
  packages = [
    deploy
    update
  ];

  # The completion is built on the bash-completion API and is found by its .bash suffix, which bash-completion loads
  # since 2.12; load the nixpkgs one when the interactive shell has none, or an older one.
  # NOTE; Unset BASH_COMPLETION_VERSINFO counts as version 0.0 in the arithmetic.
  shellHook = ''
    if [[ $- == *i* ]] && (( BASH_COMPLETION_VERSINFO[0] * 100 + BASH_COMPLETION_VERSINFO[1] < 212 )); then
      source ${pkgs.bash-completion}/share/bash-completion/bash_completion
    fi
  '';
}
