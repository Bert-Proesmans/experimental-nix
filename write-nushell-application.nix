# `writeNushellApplication` is `writeShellApplication` for nushell.
#
# `writeNushellApplication` has the following arguments:
#
# `name` (String)
#
# : The name of the script to write.
#
# `text` (String)
#
# : The nushell script's text.
#
# `runtimeInputs` (List of derivations or strings, _optional_)
#
# : Inputs to add to the script's `$env.PATH` at runtime.
#
#   Each element can either be a normal derivation, or a string containing a path, in which case it will be suffixed
#   with `/bin` to create a `PATH` expression (see `lib.strings.makeBinPath` for more information).
#
# `runtimeEnv` (Attribute set, _optional_)
#
# : Extra environment variables to set at runtime. Values are coerced to strings.
#
# `checkPhase` (String, _optional_)
#
# : The `checkPhase` to run.
#
#   The script path will be given as `$target` in the `checkPhase`.
#
#   _Default behavior:_ run `nu-check` (check syntax but don't execute commands). It does linting with `nu-lint` (experimental linter).
#
# `inheritPath` (Bool, _optional_)
#
# : Whether the script will inherit the PATH from its parent environment.
#
#   _Default:_ `true`
#
# `meta` (Attribute set, _optional_)
#
# : `stdenv.mkDerivation`'s `meta` argument
#
# `passthru` (Attribute set, _optional_)
#
# : `stdenv.mkDerivation`'s `passthru` argument
#
# `derivationArgs` (Attribute set, _optional_)
#
# : Extra arguments to pass to `stdenv.mkDerivation`
#
#   Certain derivation attributes are also set internally, so overriding those could cause problems.
#
# Example: the following nushell application can refer to `hello` directly, rather than needing to write
# `${hello}/bin/hello`
#
#   writeNushellApplication {
#     name = "greet";
#
#     runtimeInputs = [ hello ];
#     runtimeEnv.GREETING = "hi";
#
#     text = ''
#       def main [] { ^hello --greeting $env.GREETING }
#     '';
#   }
#
{
  lib,
  writeTextFile,
  nushell,
  nu-lint,
}:
{
  name,
  text,
  runtimeInputs ? [ ],
  runtimeEnv ? null,
  meta ? { },
  passthru ? { },
  checkPhase ? null,
  derivationArgs ? { },
  inheritPath ? true,
}@args:
let
  nu = lib.getExe nushell;

  # NOTE; JSON strings are valid nushell double quoted strings (which never interpolate) for everything but control characters.
  nuString = value: builtins.toJSON (toString value);
  nuList = values: "[ ${lib.concatMapStringsSep " " nuString values} ]";

  # nushell's PATH is a list of directories instead of a colon separated string.
  binPaths = map (package: "${lib.getBin package}/bin") runtimeInputs;
in
writeTextFile {
  pos = builtins.unsafeGetAttrPos "name" args;
  inherit
    name
    passthru
    derivationArgs
    ;
  meta = {
    mainProgram = name;
  }
  // meta;
  executable = true;
  destination = "/bin/${name}";
  allowSubstitutes = true;
  preferLocalBuild = false;

  # NOTE; `nu --no-config-file` as interpreter: a script must not depend on the config of whoever runs it.
  text = ''
    #!${nu} --no-config-file
  ''
  + lib.optionalString (runtimeEnv != null) ''
    load-env {
    ${lib.concatMapAttrsStringSep "" (key: value: "  ${nuString key}: ${nuString value}\n") runtimeEnv}}
  ''
  + ''
    $env.PATH = ${if inheritPath then "(${nuList binPaths} ++ $env.PATH)" else nuList binPaths}

    ${text}
  '';

  checkPhase =
    if checkPhase == null then
      ''
        runHook preCheck
        target="$target" ${nu} --no-config-file --commands 'nu-check --debug $env.target'
        ${lib.getExe nu-lint} "$target"
        runHook postCheck
      ''
    else
      checkPhase;
}
