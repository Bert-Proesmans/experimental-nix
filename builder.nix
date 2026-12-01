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

  # Build the system closure using; nix build -f builder.nix system.config.system.build.toplevel
  system = lib.nixosSystem {
    specialArgs = { inherit inputs lock; };
    modules = [
      # Upstream modules not part of nixpkgs.
      # Build the disk partitioning script using; nix build -f builder.nix system.config.system.build.diskoScript
      (inputs.disko + "/module.nix")

      # Reusable configuration, shared between all hosts.
      ./modules

      # Configuration shared between personalities.
      ./modules/personality/common.nix

      # Unique information of this host.
      ./modules/personality/builder/hardware-configuration.nix
      ./modules/personality/builder/filesystems.nix
      ./modules/personality/builder/openssh.nix

      (
        { config, ... }:
        {
          system.stateVersion = "26.05";
          networking.hostName = "builder";

          # Dedicated build and rollout host; its own updates reboot before the evening rollout runs start.
          deploy.rebootWindow = "*-*-* 17:30:00";
          rollout = {
            enable = true;
            repoUrl = "https://github.com/Bert-Proesmans/nix-encore";
            canary = "devlin";
            fleet = [ "beta" ];
          };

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
