{ inputs }:
# SEEALSO; https://noogle.dev
(import (inputs.nixos + "/lib")).extend (
  final: _prev: {
    # WARN; Extend by namespacing additional functionality to not clobber symbols used by upstream/downstream code!

    # Includes runTest and evalModules helpers.
    nixos = import (inputs.nixos + "/nixos/lib") { lib = final; };

    # Intentionally shadows the upstream nixosSystem function.
    nixosSystem =
      newArgs:
      import (inputs.nixos + "/nixos/lib/eval-config.nix") (
        {
          lib = final;
          system = null; # Deprecated
          pkgs = null; # Deprecated
        }
        // newArgs
      );
  }
)
