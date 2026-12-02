{ inputs }:
# SEEALSO; https://noogle.dev
(import (inputs.nixos + "/lib")).extend (
  final: _prev: {
    # WARN; Extend by namespacing additional functionality to not clobber symbols used by upstream/downstream code!

    # Includes runTest and evalModules helpers.
    nixos = import (inputs.nixos + "/nixos/lib") { lib = final; };

    # Package functions, to be instantiated with callPackage.
    build-support = {
      writeNushellApplication = import ./build-support/write-nushell-application.nix;
    };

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
        // {
          modules = [
            # Makes our package functions available as pkgs.<name>.
            {
              nixpkgs.overlays = [
                (pkgs: _: {
                  writeNushellApplication = pkgs.callPackage final.build-support.writeNushellApplication { };
                })
              ];
            }
          ]
          ++ (newArgs.modules or [ ]);
        }
      );
  }
)
