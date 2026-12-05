#!/usr/bin/env nu

# Build every machine configuration and test of a branch of a GitHub repository, once per tree hash.
# The head of the branch is retrieved from the GitHub REST API and its source tarball is downloaded and unpacked.
#
# Exits 1 when a build fails, and 3 when there was nothing to build because the tree was built before
#
@example "Build the next branch of a repository" "with-env { STATE_DIRECTORY: /var/lib/build-next, CACHE_DIRECTORY: /var/cache/build-next } { ./build-next.nu --repository owner/repo --branch next }"
def main [
    --repository: string # GitHub repository as <owner>/<name> (required)
    --branch: string # Branch to build (required)
    --dryrun # Only evaluate; do not build, do not record the tree as built
] {
    if $repository == null or $branch == null {
        error make { msg: "--repository and --branch are required" }
    }
    # Both end up in a URL path.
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
    let headers = [Accept "application/vnd.github+json" X-GitHub-Api-Version "2022-11-28"]

    # Fact challenger: tree hash of the branch head.
    let head = http get --raw --headers $headers $"($api)/commits/($branch)" | from json
    let tree = $head.commit.tree.sha

    # Fact expectation: tree hash that was built last; a missing file reads as empty.
    let built = if ($marker | path exists) { open --raw $marker | str trim } else { "" }

    if not $dryrun and $built == $tree {
        print $"($branch) tree ($tree) was already built"
        # Not 0, so that whatever follows a successful run can tell this one from a build.
        exit 3
    }

    print $"($branch) tree ($tree) differs from built tree '($built)'"

    # Download the exact commit by hash, which is more precise.
    rm --recursive --force $source
    mkdir $source
    http get --raw --headers $headers $"($api)/tarball/($head.sha)"
        | ^tar --extract --gzip --directory $source --strip-components=1 --no-same-owner --no-same-permissions

    cd $source
    let success = try {
        if $dryrun {
            ^nix-build ci.nix --keep-going --dry-run
        } else {
            # --keep-going reports all failures
            # The out links are GC roots (result, result-2, ...); they keep the outputs of the last successful build alive.
            ^nix-build ci.nix --keep-going --out-link $out_link
        }
        true
    } catch {|err|
        print --stderr $err.msg
        false
    }

    if not $dryrun { $tree | save --force $marker }

    if not $success { exit 1 }

    if not $dryrun {
        # The last line of the run; it is what is announced when the unit succeeds.
        let short_commit = $head.sha | str substring 0..<7
        let short_tree = $tree | str substring 0..<7
        print $"Built `($branch)` of ($repository): commit `($short_commit)`, tree `($short_tree)` <https://github.com/($repository)/commit/($head.sha)>"
    }
}
