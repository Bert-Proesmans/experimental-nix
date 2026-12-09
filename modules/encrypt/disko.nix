# The bridge between the disko layout and proesmans.encrypt: modules that add options to the disko types
# (proesmans.encrypt.diskoExtensions), and every volume of the layout to collect them from (proesmans.encrypt.diskoVolumes).
{
  config,
  lib,
  options,
  inputs,
  modulesPath,
  ...
}:
let
  cfg = config.proesmans.encrypt;

  # WARN; disko has no extension point for its types: diskoLib is a closed attribute set, and the types nest through its
  # own subType. So the diskoLib of disko's module.nix is rebuilt from a lib whose types.submodule appends the extension
  # of the type file.
  #
  # WARN; Assumes disko builds each type as lib.types.submodule [ ./types/<type>.nix hooks ] (mkSubType); a change there
  # shows as a missing extension option. module.nix builds diskoLib from the arguments below, checked by name.
  diskoTypes = "${inputs.disko}/lib/types";
  extendedLib = lib // {
    types = lib.types // {
      submodule =
        modules:
        let
          first = lib.head (lib.toList modules);
        in
        lib.types.submodule (
          lib.toList modules
          ++ lib.optional (lib.isPath first && toString (dirOf first) == diskoTypes) (
            cfg.diskoExtensions.${baseNameOf first} or { }
          )
        );
    };
  };
  makeDiskoLib = import (inputs.disko + "/lib");
  diskoLibArguments = [
    "canToggleSystemdInitrd"
    "eval-config"
    "lib"
    "makeTest"
    "qemu-common"
    "rootMountPoint"
  ];
  diskoLib =
    if lib.attrNames (lib.functionArgs makeDiskoLib) != diskoLibArguments then
      throw "modules/encrypt/disko.nix: disko's lib takes other arguments than ${toString diskoLibArguments}: mirror the diskoLib of its module.nix again"
    else
      makeDiskoLib {
        lib = extendedLib;
        rootMountPoint = config.disko.rootMountPoint;
        makeTest = import "${modulesPath}/../tests/make-test-python.nix";
        eval-config = import "${modulesPath}/../lib/eval-config.nix";
        qemu-common = import "${modulesPath}/../lib/qemu-common.nix";
        canToggleSystemdInitrd = diskoLib.systemdInitrdToggleable options;
      };

  children = nodes: if lib.isList nodes then nodes else lib.attrValues nodes;
  volumesBelow =
    node:
    [ node ]
    ++ lib.concatMap volumesBelow (
      lib.optional ((node.content or null) != null) node.content
      ++ children (node.partitions or [ ])
      ++ children (node.lvs or { })
      ++ children (node.datasets or { })
    );
in
{
  options.proesmans.encrypt = {
    diskoExtensions = lib.mkOption {
      type = lib.types.attrsOf lib.types.deferredModule;
      default = { };
      internal = true;
      description = "Modules added to the disko types, by the file name of the type in disko's lib/types, like luks.nix. Unconditional: diskoLib depends on them.";
    };
    diskoVolumes = lib.mkOption {
      readOnly = true;
      internal = true;
      description = "Every volume of the disko layout, depth first: the devices, partitions, contents, LVM volumes and ZFS datasets. Empty without the disko module (the bootstrap ISO).";
      default = lib.optionals (options ? disko) (
        lib.concatMap volumesBelow (
          lib.concatMap lib.attrValues (
            lib.attrValues (lib.filterAttrs (name: _: !lib.hasPrefix "_" name) config.disko.devices)
          )
        )
      );
    };
  };

  # NOTE; mkForce replaces the diskoLib of disko's module.nix: a module argument takes one definition only.
  config._module.args.diskoLib = lib.mkForce diskoLib;
}
