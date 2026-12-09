#!/usr/bin/env nix
#! nix shell nixpkgs#nushell nixpkgs#nix nixpkgs#gnutar nixpkgs#gzip --command nu --no-config-file

# Build every machine configuration and test of a GitHub branch, once per tree hash. Exits 1 when a build fails.
# Asks the GitHub API for the head of the branch, then downloads and unpacks that commit.
@example "Build the next branch of a repository" "with-env { STATE_DIRECTORY: /var/lib/build-next, CACHE_DIRECTORY: /var/cache/build-next } { ./build-next.nu --repository owner/repo --branch next }"
def main [
    --repository: string # GitHub repository as <owner>/<name> (required)
    --branch: string # Branch to build (required)
] {
    if $repository == null or $branch == null {
        error make { msg: "--repository and --branch are required" }
    }
    # NOTE; Both end up in a URL path.
    if not ($repository =~ '^[A-Za-z0-9_.-]+/[A-Za-z0-9_.-]+$') {
        error make { msg: $"--repository must be <owner>/<name>, got '($repository)'" }
    }
    if not ($branch =~ '^[A-Za-z0-9_./-]+$') {
        error make { msg: $"--branch contains unsupported characters: '($branch)'" }
    }

    let state_dir = $env.STATE_DIRECTORY
    let cache_dir = $env.CACHE_DIRECTORY
    let source = $cache_dir | path join "source"
    let marker = $state_dir | path join "built-fingerprint"
    let out_link = $cache_dir | path join "result"

    let api = $"https://api.github.com/repos/($repository)"
    let headers = ["Accept" "application/vnd.github+json" "X-GitHub-Api-Version" "2022-11-28"]

    let head = http get --raw --headers $headers $"($api)/commits/($branch)" | from json
    let tree = $head.commit.tree.sha

    # No marker yet reads as nothing built.
    let built = if ($marker | path exists) { open --raw $marker | str trim } else { "" }

    if $built == $tree {
        print $"($branch) tree ($tree) was already built"
        return
    }

    print $"($branch) tree ($tree) differs from built tree '($built)'"

    # NOTE; Download by commit hash: the branch may move in the meantime.
    rm --recursive --force $source
    mkdir $source
    http get --raw --headers $headers $"($api)/tarball/($head.sha)"
        | ^tar --extract --gzip --directory $source --strip-components=1 --no-same-owner --no-same-permissions

    cd $source
    try {
        # --keep-going reports every failure, not only the first.
        #
        # NOTE; The out links are GC roots: they keep the outputs of the last successful build alive. A failed build creates no out links.
        ^nix-build ci.nix --keep-going --out-link $out_link
    } catch {|err|
        print --stderr $err.msg
        $tree | save --force $marker
        exit 1
    }

    $tree | save --force $marker

    # NOTE; `<5>` makes notify announce the success with this line.
    # SEEALSO; modules/notify, option systemd.services.<name>.notify.success
    let short_commit = $head.sha | str substring 0..<7
    let short_tree = $tree | str substring 0..<7
    print $"<5>Built `($branch)` of ($repository): commit `($short_commit)`, tree `($short_tree)` <https://github.com/($repository)/commit/($head.sha)>"
}
