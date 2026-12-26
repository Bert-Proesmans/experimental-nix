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
# : Whether the script will inherit the PATH from its parent environment. Needs `inheritEnv`, because PATH is one of
#   the variables of that environment.
#
#   _Default:_ the value of `inheritEnv`
#
# `inheritEnv` (Bool, _optional_)
#
# : Whether the script will inherit the environment variables of its parent. Without them only `runtimeInputs`,
#   `runtimeEnv` and what nushell sets itself (eg; PWD) are set.
#
#   WARN; The script drops the variables as its first statement: nushell itself still starts with them.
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
# : Extra arguments to pass to `stdenv.mkDerivation` of the script, not of the returned derivation that adds the
#   completion.
#
#   Certain derivation attributes are also set internally, so overriding those could cause problems.
#
# `bashCompletion` (String, _optional_)
#
# : A bash completion script for the application, installed with `installShellCompletion` as
#   `share/bash-completion/completions/<name>.bash`. Replaces the generated one.
#
# `autoComplete` (Bool, _optional_)
#
# : Whether to generate a bash completion script when `bashCompletion` is not given, with `./bash-completion.nu`. The
#   script is `source`d at build time (top level statements run, `main` does not) and its `main` and
#   `main <subcommand>` commands are completed with their subcommands and `--long`/`-short` flags; anything else
#   completes file names. The completion needs bash-completion 2.12 or later, which loads it.
#
#   With neither `bashCompletion` nor `autoComplete`, no completion is installed.
#
#   _Default:_ `true`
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
  writeText,
  runCommand,
  installShellFiles,
  bash,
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
  inheritEnv ? true,
  inheritPath ? inheritEnv,
  bashCompletion ? null,
  autoComplete ? true,
}@args:
assert lib.assertMsg (
  inheritPath -> inheritEnv
) "writeNushellApplication ${name}: inheritPath = true needs inheritEnv = true";
let
  nu = lib.getExe nushell;

  # NOTE; JSON strings are valid nushell double quoted strings (which never interpolate) for everything but control characters.
  nuString = value: builtins.toJSON (toString value);
  nuList = values: "[ ${lib.concatMapStringsSep " " nuString values} ]";

  # nushell's PATH is a list of directories instead of a colon separated string.
  binPaths = map (package: "${lib.getBin package}/bin") runtimeInputs;

  finalMeta = {
    mainProgram = name;
  }
  // meta;

  scriptDrv = writeTextFile {
    pos = builtins.unsafeGetAttrPos "name" args;
    inherit
      name
      passthru
      derivationArgs
      ;
    meta = finalMeta;
    executable = true;
    destination = "/bin/${name}";
    allowSubstitutes = true;
    preferLocalBuild = false;

    # NOTE; `nu --no-config-file` as interpreter: a script must not depend on the config of whoever runs it.
    # NOTE; The kernel hands everything after the interpreter over as one argument, so there is room for one flag.
    text = ''
      #!${nu} --no-config-file
    ''
    # NOTE; nushell refuses to hide the variables named here. It sets them itself.
    + lib.optionalString (!inheritEnv) ''
      hide-env ...($env | reject --optional config CURRENT_FILE FILE_PWD PWD | columns)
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
  };

  # NOTE; --commands, not a script file: nu calls the main of a script file, which the source just defined.
  generatedCompletion = runCommand "${name}-completion.bash" { } ''
    HOME="$TMPDIR" ${nu} --no-config-file --commands ${lib.escapeShellArg ''
      source ${nuString "${scriptDrv}/bin/${name}"}
      use ${nuString "${./bash-completion.nu}"} generate-bash-completion
      scope commands | generate-bash-completion ${nuString name}
    ''} > "$out"
  '';

  completion =
    if bashCompletion != null then
      writeText "${name}-completion.bash" bashCompletion
    else if autoComplete then
      generatedCompletion
    else
      null;
in
runCommand name
  {
    pos = builtins.unsafeGetAttrPos "name" args;
    inherit passthru;
    meta = finalMeta;
    nativeBuildInputs = [ installShellFiles ];
  }
  (
    ''
      mkdir --parents "$out/bin"
      ln --symbolic ${scriptDrv}/bin/${lib.escapeShellArg name} "$out/bin/"${lib.escapeShellArg name}
    ''
    + lib.optionalString (completion != null) ''
      ${lib.getExe bash} -n ${completion}
      installShellCompletion --cmd ${lib.escapeShellArg name} --bash ${completion}
    ''
  )
