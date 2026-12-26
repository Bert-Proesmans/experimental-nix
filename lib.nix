{ inputs }:
# NOTE; Merging with lib.extend is discouraged upstream.
# SEEALSO; nixpkgs-upstream lib/default.nix
let
  packagesOverlay = pkgs: _: {
    # NOTE; Empty config and overlays: without them, nixpkgs reads the ones of whoever evaluates.
    unstable = import inputs.nixpkgs {
      localSystem.system = pkgs.stdenv.hostPlatform.system;
      config = { };
      overlays = [ ];
    };
    # TODO; Take the nushell of the stable nixpkgs once that is newer than 0.118.0, which still runs the command in
    # `-- --a=(<command>)`. The unstable nixpkgs gets the fixes for script arguments that run as code first.
    # REF; https://github.com/nushell/nushell/issues/19484
    writeNushellApplication = pkgs.callPackage ./write-nushell-application {
      inherit (pkgs.unstable) nushell;
    };
  };

  # NOTE; Overlays at initial construction time of 'pkgs' (aka nixpkgs evaluation) do not impact evaluation time, but
  # every overlay added on top requires a complete re-evaluation!
  # Here I'm trying to be clever and only inject if strictly necessary.
  overlayModule =
    {
      config,
      lib,
      options,
      ...
    }:
    {
      nixpkgs.overlays = lib.mkIf (
        options.nixpkgs.pkgs.isDefined -> !(config.nixpkgs.pkgs ? writeNushellApplication)
      ) [ packagesOverlay ];
    };

  # The functions of this repository for its modules, which get them as the module argument proesmansLib.
  proesmansLib = {
    # The uri of a service fact (modules/facts/schema.nix): <scheme>://<host>:<port><path>.
    #
    # NOTE; nixpkgs lib has no uri builder.
    # NOTE; RFC 3986: an IPv6 address in a uri goes in brackets; only an IPv6 address holds a colon.
    uri =
      {
        scheme,
        host,
        port,
        path ? "",
        ...
      }:
      let
        authority = if builtins.match ".*:.*" host != null then "[${host}]" else host;
      in
      "${scheme}://${authority}:${toString port}${path}";
  };
in
{
  inherit packagesOverlay;

  # lib.nixosSystem of the nixpkgs flake, for a non-flake checkout.
  nixosSystem =
    args:
    import (inputs.nixos + "/nixos/lib/eval-config.nix") (
      args
      // {
        system = null; # Deprecated
        pkgs = null; # Deprecated

        modules = [ overlayModule ] ++ (args.modules or [ ]);
        specialArgs = (args.specialArgs or { }) // {
          inherit proesmansLib;
        };
      }
    );
}
