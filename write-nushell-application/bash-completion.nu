# Generate a bash completion script for the main commands of a nushell script.
#
# Use it in a nushell that sourced the script, so its commands are in scope;
#   source script.nu
#   use bash-completion.nu generate-bash-completion
#   scope commands | generate-bash-completion script
#
# The result completes `main` and `main <subcommand>` commands with their subcommands and `--long`/`-short` flags,
# anything else with file names.
#
# NOTE; The generated function is built on the bash-completion API (2.12 and later): _comp_initialize, _comp_compgen.
# ASSUMPTION; It is loaded by bash-completion itself, which is the only loader of share/bash-completion/completions.

# Quote a word for bash: single quotes never expand.
def bash-quote []: string -> string {
    $"'($in | str replace --all "'" "'\\''")'"
}

# The --long and -short flags of a command; --help and -h are implicit for every custom command.
def command-flags [command: record]: nothing -> list<string> {
    # NOTE; signatures holds one parameter list per input type.
    $command.signatures
    | values
    | flatten
    | where {|parameter| $parameter.parameter_type? in [switch named] and ($parameter.parameter_name? | is-not-empty) }
    | each {|parameter|
        [$"--($parameter.parameter_name)"] ++ (if ($parameter.short_flag? | is-empty) { [] } else { [$"-($parameter.short_flag)"] })
    }
    | flatten
    | union ["--help" "-h"]
}

# Bash completion script of program, from the output of `scope commands`.
export def generate-bash-completion [
    program: string # Command name to complete
]: table -> string {
    # A path is the words after main, "" for main itself.
    let commands = $in
        | where {|command| $command.type == "custom" and ($command.name == "main" or ($command.name | str starts-with "main ")) }
        | each {|command| { path: ($command.name | str replace --regex '^main ?' ""), flags: (command-flags $command) } }
    # Every prefix of a path is a node, so `main a b` completes `a` even without a `main a`.
    let paths = $commands.path
        | each {|path| if $path == "" { [] } else { $path | split row " " } }
        | each {|words| 0..($words | length) | each {|count| $words | first $count | str join " " } }
        | flatten
        | uniq
        | sort
    let node_cases = $paths | each {|path|
        let subcommands = $paths
            | where {|other| $other != "" and ($other | split row " " | drop | str join " ") == $path }
            | each {|other| $other | split row " " | last }
        let flags = $commands | where path == $path | get flags | flatten
        $"        ($path | bash-quote)\) subcommands=($subcommands | str join ' ' | bash-quote) flags=($flags | str join ' ' | bash-quote) ;;"
    }
    let subcommand_paths = $paths | where {|path| $path != "" } | each { bash-quote }
    let known_paths = if ($subcommand_paths | is-empty) { [] } else { [$"            ($subcommand_paths | str join '|')\) path=$candidate ;;"] }
    # Bash function names allow letters, digits and _ only.
    let function = $"_comp_cmd_($program | str replace --all --regex '[-.]' '_')"

    [
        "# shellcheck shell=bash"
        $"($function)\() {"
        '    local cur prev words cword comp_args'
        '    _comp_initialize -- "$@" || return'
        ''
        '    # The subcommand path: the words before the cursor that extend it to a known path; flags are skipped.'
        '    local path="" candidate i'
        '    for ((i = 1; i < cword; i++)); do'
        '        [[ ${words[i]} == -* ]] && continue'
        '        candidate=${path:+$path }${words[i]}'
        '        case $candidate in'
        ...$known_paths
        '        esac'
        '    done'
        ''
        '    local subcommands="" flags=""'
        '    case $path in'
        ...$node_cases
        '    esac'
        '    if [[ $cur == -* ]]; then'
        '        _comp_compgen -- -W "$flags"'
        '    else'
        '        _comp_compgen -- -W "$subcommands" || _comp_compgen_filedir'
        '    fi'
        '} &&'
        $"    complete -F ($function) ($program | bash-quote)"
        ''
    ] | str join "\n"
}
