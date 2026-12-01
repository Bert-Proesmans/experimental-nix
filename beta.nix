{
  # Version-pinned dependencies, managed through the "lon" CLI.
  # Override a source with a local checkout using; LON_OVERRIDE_<name>=/path/to/checkout nix build ...
  # REF; https://github.com/nikstur/lon
  inputs ? (import ./lon.nix),
}:
let
  lock = builtins.fromJSON (builtins.readFile ./lon.lock);
  lib = import ./lib.nix { inherit inputs; };
in
{
  # Setting outPath makes (toString self) work eg, "${self}/functionality.nix"
  outPath = ./.;

  # Build the system closure using; nix build -f beta.nix system.config.system.build.toplevel
  system = lib.nixosSystem {
    specialArgs = { inherit inputs lock; };
    modules = [
      # Upstream modules not part of nixpkgs.
      # Build the disk partitioning script using; nix build -f beta.nix system.config.system.build.diskoScript
      (inputs.disko + "/module.nix")

      # Reusable configuration, shared between all hosts.
      ./modules

      # Configuration shared between personalities.
      ./modules/personality/common.nix

      # Unique information of this host.
      ./modules/personality/beta/hardware-configuration.nix
      ./modules/personality/beta/filesystems.nix
      ./modules/personality/beta/openssh.nix

      (
        { config, ... }:
        {
          system.stateVersion = "26.05";
          networking.hostName = "beta";

          # Staged updates boot here, away from daily use.
          deploy.rebootWindow = "*-*-* 04:00:00";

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
