{
  # Version-pinned dependencies, managed through the "lon" CLI.
  # Override a source with a local checkout using; LON_OVERRIDE_<name>=/path/to/checkout nix build ...
  # REF; https://github.com/nikstur/lon
  sources ? (import ./lon.nix),
}:
let
  lock = builtins.fromJSON (builtins.readFile ./lon.lock);

  # Collection of helper methods.
  # SEEALSO; https://noogle.dev
  lib = (import (sources.nixos + "/lib")).extend (
    final: _prev: {
      # WARN; Extend by namespacing additional functionality to not clobber symbols used by upstream/downstream code!

      # Includes runTest and evalModules helpers.
      nixos = import (sources.nixos + "/nixos/lib") { lib = final; };
    }
  );

  _nixosSystemFunc = import (sources.nixos + "/nixos/lib/eval-config.nix");
  # Function that wraps system configuration into something to be eval'ed and built.
  nixosSystem =
    newArgs:
    _nixosSystemFunc (
      {
        inherit lib;
        system = null; # Deprecated
        pkgs = null; # Deprecated
      }
      // newArgs
    );
in
{
  # Setting outPath makes (toString self) work eg, "${self}/functionality.nix"
  outPath = ./.;

  # Build the system closure using; nix build -f beta.nix system.config.system.build.toplevel
  system = nixosSystem {
    specialArgs = { inherit sources lock; };
    modules = [
      # Upstream modules not part of nixpkgs.
      # Build the disk partitioning script using; nix build -f beta.nix system.config.system.build.diskoScript
      (sources.disko + "/module.nix")

      # Reusable configuration, shared between all hosts.
      ./modules

      # Unique information of this host.
      ./personality/beta/hardware-configuration.nix
      ./personality/beta/filesystems.nix

      (
        { config, ... }:
        {
          system.stateVersion = "26.05";
          networking.hostName = "beta";

          users.users.bert-proesmans = {
            isNormalUser = true;
            description = "Bert Proesmans";
            extraGroups = [
              "wheel" # Enable 'sudo' for the user
              "systemd-journal" # Read the systemd service journal without sudo
            ];
            openssh.authorizedKeys.keys = [
              "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIDOs8kDMMm/QFeELt79EG9akdfX7dlfRuTezwVEqbPsM bert@B-PC"
              "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAILEeQ/KEIWbUKBc4bhZBUHsBB0yJVZmBuln8oSVrtcA5 bert@B-PC"
            ];
          };
        }
      )
    ];
  };
}
