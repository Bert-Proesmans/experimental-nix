# Code and documentation style: Bert Proesmans' NixOS host configurations

## Summary

Each host configuration reads like a field notebook. A file configures one function of one host, such as backups, the database or TLS termination. Next to each value it records why the value was chosen, what broke on the way there, how to operate the service, and where the knowledge came from. The code is plain NixOS: few abstractions, data written inline, and duplication accepted. The comments do most of the work. A comment that gives background, warns, records a failure, links a source, gives tuning advice or points elsewhere opens with an uppercase tag (`NOTE;`, `WARN;`, `ERROR;`, `REF;`, `HELP;`, `SEEALSO;`). Short plain descriptions and comments at the end of a value line usually carry none. About one non-blank line in four is a comment. The prose is technical, candid and conversational. The author writes English as a second language (his first is Dutch): there are about 50 misspellings and some broken grammar.

The counts in this document cover the host configurations as of September 2026: `all.nix` (the file that defines every host), the folders of six hosts, and the `archive/` folders of retired files and hosts. All of these are described under Layout. That is 80 `.nix` files and about 10,600 lines. Two counts are narrower: the comment ratio leaves out the top-level `archive/` of retired hosts, and the spelling counts leave out every `archive/`. The author's reusable NixOS modules (the shared modules and profiles) are not counted. This document describes them only where host files use them.

## Layout

- The flake's `nixosConfigurations` output comes from one file, `all.nix`. The flake has other outputs too, such as its NixOS modules. `all.nix` holds a `lib.nixosSystem` call per host, and each call combines three parts:
  - The shared modules. These are the author's own NixOS modules, kept in the same flake. They declare options under the `proesmans` namespace, and an option like `proesmans.<feature>.enable` turns on a bundle of settings. Examples: `proesmans.internationalisation.be-azerty.enable` sets the Belgian keyboard and locale. `proesmans.sopsSecrets.enable` sets up secret decryption with sops-nix, and its `sshHostkeyControl` sub-option also has sops manage the SSH host key. Larger bundles, called profiles (hypervisor, virtual machine, remote machine), are also NixOS modules in the flake, but they are not loaded by default and have no enable option. `all.nix` passes every module an extra argument named `flake` (through `specialArgs`), an attribute set holding the flake's inputs, some of its outputs and the profiles. A host that wants a profile adds `flake.profiles.<name>`, for example `flake.profiles.hypervisor`, to the `imports` of its `configuration.nix`.
  - A small inline module. It forces `networking.hostName` to the attribute name of the host, so the two cannot drift apart. It sets `proesmans.facts.self` to the host's own facts (see `facts.nix` below). It also sets `_file = __curPos.file;`, so that evaluation errors name the file the inline module is written in.
  - The host's own `configuration.nix`.
- Every host has its own folder:
  - `configuration.nix` holds an alphabetical `imports` list, then feature switches (`proesmans.<feature>.enable = true;`), users and one-off units. It ends with a fixed footer. The footer puts `system.stateVersion`, which is boilerplate that a reader can skip, below everything that is specific to the host:
    ```nix
    # Ignore below
    # Consistent defaults accross all machine configurations.
    system.stateVersion = "24.05";
    ```
  - `facts.nix` holds data about a host: mostly what other hosts read, such as addresses, domain and service ports, plus a few identifiers that only the host itself uses, such as the ZFS `hostId`. The flake collects every host's `facts.nix` into one attribute set and checks it against an option schema in a shared module. Every host then sees all of it as `config.proesmans.facts.<host>`, and its own entry also as `config.proesmans.facts.self`. The fields that the schema declares come first in the file. A declared `service.<name>` entry holds a port and a `uri` function that takes an address, so another host can build the URI from whichever address it reaches this host on. In the example below, the service is the replication port of Kanidm, the identity provider. A `## FREEFORM ##` marker then opens a last section of fields that the schema does not declare, such as `hostId`. The schema accepts those as plain strings:
    ```nix
    { ... }:
    {
      hostName = "nas";
      domainName = "internal.example.org";
      host.tailscale.address = "100.64.0.10";
      service.kanidm-replication = rec {
        port = 8444;
        uri = addr: "repl://${addr}:${toString port}";
      };

      ## FREEFORM ##
      # Generated with `head -c4 /dev/urandom | od -A none -t x4`
      hostId = "525346fb";
    }
    ```
  - `hardware-configuration.nix`, `disks.nix` for partitioning and ZFS tuning, and `filesystems.nix` for datasets and mounts.
  - One file per function: `backup.nix`, `database.nix`, `identity.nix`, `tls-termination.nix`, `dns.nix`, and so on.
  - Secrets are encrypted with sops (sops-nix) and lie next to the files that use them. Each host has a `secrets.encrypted.yaml` with one value per key. sops encrypts only the values and leaves the key names readable. When the key names are private as well, for example a JSON file keyed by real usernames for the identity provider, the whole file is encrypted as one binary blob (`<service>-extra.encrypted.json`).
- Experiments live in the host folder of one development virtual machine. Each is a file `wip-<topic>.nix` in that folder, switched on and off by commenting its import in or out. A retired file of any host moves into an `archive/` folder inside that host's own folder. Retired hosts move into a top-level `archive/` folder. Disabled imports stay in the list as comments, for example `# ./web-security.nix`.

## Nix code style

- The code is formatted with nixfmt (RFC style). An argument set with three or more arguments is split over several lines. A module that uses no arguments still starts with `{ ... }:`.
- Inside a file, a `let` block at the top names most paths, addresses and host names that the file uses more than once. Paths are usually camelCase (`postgresStatePath`, `mariadbWalPath`). Host values are usually kebab-case (`fqdn-<host>`, `ip-<host>`).
- Units, users and groups that are defined elsewhere, by an upstream module or by another file, are referred to through the config instead of by typed-out name. For example, `config.systemd.services.kanidm.name` evaluates to `"kanidm.service"`. If the unit is renamed or removed, evaluation fails instead of silently pointing at nothing. About 100 such `config.<…>.name` references exist. Data about other hosts comes from the facts described above, for example `config.proesmans.facts.<host>.host.tailscale.address`.
- An inline `assert` ties a literal to the value it must match, so that evaluation stops if the two drift apart (19 cases). Two variants exist:
  - A literal that repeats a value set by another module is written out, and the assert compares it with `config.…`. The literal then appears twice on purpose, in the assert and in the value, rather than bound in `let`. In this reverse-proxy target for Immich, a self-hosted photo service, the assert checks that the service still listens on the address the proxy uses:
    ```nix
    proxyPass =
      assert config.services.immich.host == "127.0.0.1";
      "http://127.0.0.1:${toString config.services.immich.port}";
    ```
  - A value that must also be written in a derived form keeps its full form in a `let` binding, and the assert checks that the binding still matches what the derived literal assumes. `postgresStatePath = "/var/lib/postgresql";` is the mountpoint of the ZFS dataset that holds the Postgres data. `postgresql.service` lists `StateDirectory = [ "postgresql" … ]`, a name that systemd resolves relative to `/var/lib`. The author writes that name as a literal instead of deriving it from the binding, so `assert postgresStatePath == "/var/lib/postgresql";` sits in front of the list. If someone changes the binding, evaluation stops instead of the service and the mount silently using different directories.
- Changes to a unit that an upstream NixOS module defines are wrapped in `lib.mkIf config.services.<name>.enable`. They then disappear when the service is disabled, instead of leaving a half-defined unit.
- Lists are reset in two ways, and no rule says which one to use:
  - systemd's empty assignment. A `""` entry in a systemd list setting such as `RequiresMountsFor=` or `StateDirectory=` becomes an empty assignment in the generated unit file, which clears every value assigned before it. The author writes it as the first entry of the local list, to drop the values the upstream module sets:
    ```nix
    unitConfig.RequiresMountsFor = [
      "" # Reset
      mariadbStatePath
      mariadbWalPath
    ];
    ```
  - `lib.mkForce`, which replaces the merged Nix value, so the values from other modules never reach the result. Every use gets a comment that explains why the normal merge has to be overridden. For example, a minimal netboot image empties `system.extraDependencies` and `environment.defaultPackages` with this comment: "The mkForce is required to _reset_ the lists to empty! While the default behaviour is to make a union of all list components!"
- A long option string, such as mount options or rsync flags, is written as a Nix list with one flag per line. `lib.concatStringsSep` then joins the list. Most flags get a trailing comment. Flags whose meaning is obvious go without. This bind mount exposes Immich's "external library", a photo collection that the service may read but never change:
  ```nix
  options = lib.concatStringsSep "," [
    "ro" # Read-only external library
    "bind"
  ];
  ```
- Shell code comes in two forms:
  - A standalone or reused script is a package built with `pkgs.writeShellApplication`, with its dependencies in `runtimeInputs`. It is then added to `environment.systemPackages` or called from a unit's `ExecStartPre`.
  - A short unit body is written inline as `script =`, with its dependencies in `path = [ … ]` and `enableStrictShellChecks = true`. Each entry of `path` carries a trailing comment that lists the commands the script uses from that package, for example `pkgs.coreutils # df cut tr`.

  Both forms write flags in long form (`mkdir --parents`, `ln --symbolic --force --no-target-directory`). A longer script opens with a banner inside the script text, framed by `###` lines, that lists what the script assumes:
  ```nix
  script = ''
    ###
    # Assumes storage is mounted and available!
    #
    # NOTE; The mount unit can be active but not functional, …
    ###
  '';
  ```
- A trailing comment on the value line gives the unit, says that a value is the default or "nothing" on purpose, or spells out what the value means. The lines below are collected from several files. `blocklist-refresh` is how often a DNS resolver reloads its blocklists, in seconds. `frequently`, `daily` and `recursive` are snapshot settings for sanoid, a ZFS snapshot tool: each number is how many snapshots of that kind to keep, and a "frequent" snapshot is taken every 15 minutes. `recordsize` is a ZFS dataset property, and `secure` belongs to an SMTP client:
  ```nix
  blocklist-refresh = 86400; # 24 hours
  frequently = 192; # 2 days @ 15 mins rate
  daily = 0; # none
  recursive = "zfs"; # ATOMIC
  recordsize = "128k"; # Default
  secure = true; # TLS ON
  ```
  `192 × 15 min` is 2 days. `daily = 0` keeps no daily snapshots. `recursive = "zfs"` makes sanoid snapshot the whole dataset tree in one ZFS transaction, so all snapshots are from the same instant. Elsewhere `recursive = true` appears with the comment `# NOT ATOMIC`, because it snapshots dataset by dataset. `secure = true` turns on TLS for an SMTP connection.
- A value that is set differently only for debugging carries a trailing `# DEBUG` (28 cases): `enable = false; # DEBUG`. A switch that is part of a maintenance procedure stays in the file as a commented-out line with its purpose. Immich normally allows only single sign-on, and its password login is turned on by hand for maintenance: `# passwordLogin.enabled = true; # Enable for maintenance work`.
- Naming in `let` (see above) is mostly limited to single repeated values such as paths, addresses and host names. Repeated structure, such as whole jobs or blocks, is usually not turned into functions or generated from lists: four nearly identical backup jobs in one file are written out one by one. One exception is a `let` binding `default-settings`, an attribute set of snapshot retention values that each dataset in the same file extends with `// { … }`. The only shared data that goes through `facts.nix` is addresses, domains and service ports. Other shared data is pasted into each host that needs it, instead of going into the facts or a shared module. The operator's SSH keys appear in several hosts. The identity provider (Kanidm) runs on two hosts that replicate to each other, and the long certificate each node uses to trust its replication partner is pasted where it is used.

## Comment conventions

Format: `# TAG; Capitalised sentence.` That is an uppercase tag, a semicolon, a space and then normal prose. Only the first line of a paragraph carries the tag, and its continuation lines carry none. A bare `#` line separates paragraphs inside a comment block, and each new paragraph may open with its own tag. A dated form, `TAG(YYYY-MM-DD);`, appears three times and dates a finding that may go stale: `ERROR(2026-07-25); Nested virtualization broken due to kvm vs virtio issues.`

Many comments carry no tag at all. These include short plain descriptions ("Allow for passwordless sudo"), headings, diagrams, command lead-ins, provenance lines and the footer. The line between `NOTE;` and an untagged comment is loose. An untagged comment mostly says in a few words what a line does. A `NOTE;` usually adds a reason or a fact the reader could not infer from the code, often over several lines.

Where something came from is marked in three ways. A link to documentation, an issue or code gets `REF;`. A configuration copied from elsewhere gets `SOURCE;` (once). A line that records the command or tool that produced a value stays untagged, for example "Generated with …" or a generator's own header.

Two bare markers have no semicolon. `# DEBUG` (28 cases) always ends a value line and has a fixed meaning, listed in the last table row. A bare `# TODO` appears three times: twice at the end of a line, and once on its own line. None of the three says what is left to do.

| Tag | Uses | Meaning |
|---|---|---|
| `NOTE;` | 274 | A background fact or reason the reader needs. |
| `WARN;` | 153 (+2 `WARNING;`) | A trap: a constraint the reader could break, or a consequence that is easy to miss. Example: "These paths are also hardcoded into the database and cannot be randomly changed!" |
| `ERROR;` | 120 | Something that went wrong or does not work, such as an upstream bug, a failed approach or an error message seen in the logs. It is not about errors in the code itself. The workaround usually follows. |
| `REF;` | 51 | A link to documentation, an issue, a discussion or a source line pinned to a commit. |
| `HELP;` | 41 | Advice for whoever retunes the value later. Example: "Re-enable prefetch on system with fast pools (like full ssd-array)". |
| `SEEALSO;` | 25 | A pointer to another file, option or command that belongs with this one. |
| `TODO;` | 24 | Open work, often naming what is still unknown. |
| `WORKAROUND;` | 5 | A numbered manual procedure with the exact commands. |
| `HINT;` | 4 | Like `HELP;`: a suggestion on how to use or tune something. The two are not clearly distinguished. |
| `PR;` | 1 | A link to an upstream pull request that a commented-out line waits for. |
| `TEMP;` | 1 | A quick fix that is meant to be removed. |
| `USAGE;` | 1 | The command to use the thing defined below it. |
| `EXAMPLE;` | 2 | A worked, step-by-step calculation with concrete inputs that shows how to derive a value. |
| `DOC;`, `SOURCE;` | 1 each | `DOC;` quotes upstream documentation. `SOURCE;` names where a configuration was copied from. |
| trailing `# DEBUG` | 28 | The value differs from production for debugging. |

Other habits:
- A command goes on its own comment line. The phrase that introduces it ends in a semicolon instead of a colon, usually "… with;" or "… using;":
  ```nix
  # Verify with;
  # sudo iptables -L INPUT -n --line-numbers
  #
  # Generate and store a new key using;
  # …
  ```
- Two heading forms exist:
  - `# @@ Topic @@` opens a long design essay, usually at the top of a file. One disk configuration has five of these in a row: the disk layout, the ZFS pool, the datasets, and two on mounting.
  - `## Topic` followed by a bare `#` line splits a file into sections, for example one section each for Redis, MySQL and Postgres in a database file.

  Two other forms look similar but are not headings. `## FREEFORM ##` is a fixed marker that only appears in `facts.nix` (see Layout). The `###` lines frame a script's preamble (see Nix code style).
- ASCII diagrams show data flow and directory layout. This one shows the path of a DNS query through the local resolver. A name with a prefix (`++local`, `**remote`) is a branch label: a later line starts with that label and continues that branch. A trailing `*` means "continued on the next line that starts with `*`":
  ```nix
  # Servicing structure
  # [INGRESS] -> Divert local or not -> ++local / **remote
  # ++local -> Resolve /etc/hosts -> **remote
  # **remote -> Response cache component -> TTL modifier -> Client rate limiter -> *
  # * -> Query blocklist -> Query response blocklist -> IP response blocklist -> *
  # * -> Upstream rate limiter -> Upstream failover -> [EGRESS]
  ```
  A directory layout is written as one line per directory: the name, then what it holds, then where it is stored:
  ```nix
  # "library" => Originals are stored here => main dataset
  # "thumbs" => re-encoded material => cache dataset
  # "upload" => uploaded fragments => /var/tmp
  ```
- Shorthand: `eg` or `eg;` for "for example", `aka`, `iif` for "if and only if" (the usual spelling is `iff`), `=>` for "so" in prose and as a column separator in layout lists like the one above, `<-` pointing at one line of pasted output, `~` for "about", and `(?)` for doubt. Emphasis uses `_underscores_` and capitals (`_not_`, `MUST`, `DO NOT`).

## Documentation diligence

Comments make up 2272 of 8392 non-blank lines (27%). The following gets written down:

1. **The reason, with numbers.** Tradeoffs are worked out next to the value. The comment on one media dataset weighs a 16 MiB ZFS recordsize on a RAIDZ1 pool of three hard disks. Each record is split over the pool's two data disks, with parity on the third, so each data disk reads half of it. The comment's own wording below, "2 disks (data + 1 parity)", is loose, but it means those two data disks:
   ```nix
   #   - HDD seek time is ~10 ms, reading 16MiB is ~130ms.
   #   - Records are split accross 2 disks (data + 1 parity (RAIDZ1)).
   # => Each disk is held for 75ms PER record.
   ```
   That is a 10 ms seek plus half of the 130 ms read. The comment then compares this with about 11 ms for the default 128 KiB record: IOPS drop by a factor of 7. It asks whether that worst case matters when an average NAS already answers in 150-250 ms, and doubts it. Next it estimates that 10 MiB records cost about 45 ms each, or 20-25 IOPS. That is about 25 media items per second, or 10 within the 400 ms target response time of a web request, and the author calls it "an OK(?) situation". (The 45 ms is the author's own rough figure; the model above would give about 50 ms.) The recordsize must be a power of two, so 10 MiB is not possible: the value is 8 MiB, the nearest power of two below 10 MiB.

   Other sizes get the same treatment. The hugepage pool is 1024 pages, and the comment notes that at the default 2 MiB page size this reserves 2 GiB of RAM for virtual machine guests. The size of a compressed swap device is explained in a comment tagged `EXAMPLE;`, on a test VM with 1 GB of RAM. It assumes a compression ratio of 10x, 40 MB of overhead (not further explained) and 1 GB of RAM, of which the system needs 600 MB. That leaves 400 MB for swap, and `(400 MB - 40 MB) × 10` gives a 3600 MB swap device. A `HELP;` right after it argues that the VM's services need only a few megabytes each, so realistically no more than 1 GB of swap is ever used, and that "the default settings are good enough". The computed 3600 MB is not used: the device keeps its default size of 50% of RAM, about 512 MB. The comments do not explain why 512 MB is enough when the `HELP;` expects up to 1 GB of swap to be used.
2. **Pitfalls, with evidence.** An `ERROR;` block quotes the journal or command output that led to the workaround, word for word. The kernel parameter `tsc=unstable` sits under the kernel's own clocksource warning, which ends in "TSC found unstable after boot, most likely due to broken BIOS. Use 'tsc=unstable'." Environment variables that move a service's cache directory sit under the journal lines in which the service fails to write to `/var/empty`.
3. **Links to sources.** `REF;` lines link to upstream documentation, to issues, and to source lines pinned to a commit. A pinned Postgres version cites the three upstream issues that force the pin. A TLS cipher configuration keeps the generator's header: "generated 2026-05-08, Mozilla Guideline v6.0".
4. **How to operate it.** A `WORKAROUND;` gives numbered steps with the exact commands. For example, the identity provider (Kanidm) is configured by a declarative provisioning module that cannot set the site's display name. The workaround lists how to recover the admin account and then set the display name by hand. Generated values state how they were generated: `# Generated with head -c4 /dev/urandom | od -A none -t x4`. Values with a fussy syntax name the command that checks them: `systemd-analyze calendar <pattern>`, `systemd-analyze timespan "<value>"`.
5. **Expiry and upkeep.** The Kanidm replication certificate is pasted next to "WARNING; Expires every 180 days!" and the command that renews it. The backup jobs leave a ZFS bookmark on the source for every dataset they send, and nothing prunes those bookmarks. The comment says so ("WARN; Bookmarks won't cleanup themselves!") and adds a `TODO;`.
6. **Data shapes.** The identity provider (Kanidm) is provisioned from a JSON file that is encrypted as a whole (the `<service>-extra.encrypted.json` from Layout). Its shape, with placeholder keys and values (`"<username>"`, `"<email>"`), is shown as a commented example, so the file can be extended without decrypting it first to look at it. The file has two top-level keys, `persons` and `groups`. The example also carries a trap: group membership must be listed under `groups.<name>.members`. A membership written only on the person entry is wiped when the provisioning tool applies the groups, because that step removes every member a group does not list.
7. **Dead ends and known instability.** A setting that was tried and failed stays as a commented-out line under an `ERROR;` that says why. For example, a database checksum option sits under "Disabling checksums is removed and not allowed". A FUSE filesystem that stayed in use despite hanging the machine carries a paragraph on how to reproduce the hang.
8. **What upstream options mean.** Terse upstream syntax is spelled out. Each short `smartd` directive is followed by the `smartctl` option it matches (`"-o on" # smartctl --offlineauto=on`). The comment on `-a` lists the eight checks it turns on.

Weak spots:
- Settings whose reason was lost: "NOTE(2025-12-02); I don't remember why I set this explicitly". The dated tag is fine; the missing reason is the problem.
- Comments that contradict the value next to them: "Max 200 requests per client subnet per minute" above `requests = 100;`.
- Comments copied instead of written once: `# WARN; See note above.` four times in a row, and the same NOTE pasted into two hosts.
- None of the three bare `# TODO` markers says what is left to do: `knownHosts = [ ]; # TODO ?`, one at the end of a commented-out line, and one on its own line under `# euuuhh...`.

## Grammar and voice

- **Register.** Technical and conversational. First person singular marks a judgement call: "I choose to not introduce additional I/O latency", "I'm not caring about path transformation", "I might be holding it wrong..". "We" stands for the system: "we're reserving 2GiB of RAM". `HELP;` comments address the reader directly: "Set this value equal to or less than the largest recordsize".
- **Candour.** Doubt is written down rather than hidden: "(?)", "(??)", "not sure which ones?", "seems", "Hopefully the replication coordinator feature is finished soon!" (a planned Kanidm feature that would replace the manual certificate renewal).
- **Affect.** Mostly neutral. There are dry asides ("kept in here for funsies"), the emoticon `--'` for a sigh, rare emoji (😅, 🤔) and occasional profanity ("doing something fucky wucky", "does some weird shit").
- **Punctuation.** Warnings often end in exclamation marks, sometimes with a space before them ("big no-no!", "To be backed up !"). An ellipsis is written as two dots, `..`, also at the end of a resigned remark ("I might be holding it wrong..").
- **Spelling.** About 50 misspellings spread over about 30 words: `accross` 8 times, `enveloppe` 4, `accomodate` 3, and `recordzise`, `postgrs`, `ofcourse`, `modificaton`, `dissapears`, `bandwith`, `agains`, `recusive` twice each. Single cases include `uniqe`, `seperately`, `overritten`, `persistance`, `partitionss`, `filsystem`, `comitted`, `occurences`, `Targetted`, `Surpress`, `succesful`, `absymall` and `recoved`. "Best practise" is used as a noun three times. In British spelling, *practise* is the verb and *practice* the noun.
- **Grammar.** Doubled or wrong words: "must be be resolvable", "This prevent the footgun", "Bookstack has does some weird shit", "servicei integrations". Comma splices and sentence fragments are common. The capitalisation after a tag varies, and `Note;` and `Note:` each appear once next to the usual `NOTE;`.
- **Language.** Comments are in English. Text shown to end users is deliberately in Dutch, for example the login button "Login met Proesmans account".

## How to imitate

1. One file per function per host. Keep imports alphabetical. Put `stateVersion` last, under the `# Ignore below` footer.
2. Name repeated paths, addresses and host names (`fqdn-<host>`, `ip-<host>`) in `let`. Refer to units, users and groups defined elsewhere through `config.<…>.name`. A literal that repeats a value from another module is written out and asserted against it, not bound in `let`. A binding whose value must also appear in a derived form gets an assert that ties the two together.
3. Tag a comment when it gives background or a reason the code does not show, warns, records a failure, cites a source, gives tuning advice or points elsewhere: `NOTE;` for background, `WARN;` for traps, `ERROR;` for what failed and why (with the quoted log), `REF;` for links to documentation, issues or code, `SOURCE;` for a configuration copied from elsewhere, `HELP;` for tuning advice, `SEEALSO;` for related places, `TODO;` for open work. Write `TAG; Capitalised sentence.` Date a finding that may go stale as `TAG(YYYY-MM-DD);`. Short plain descriptions and trailing value comments stay untagged. Mark debug values with a trailing `# DEBUG`. Write open work as a `TODO;` that says what is left, not as a bare `# TODO`.
4. Give the reason with numbers. Paste the evidence word for word. Give the command that generates, checks or repairs a value on its own comment line, after a lead-in that ends in a semicolon ("Verify with;", "Generate using;").
5. Write one flag per line, with a trailing comment unless the flag explains itself. Put the unit or "default" on the value line.
6. Keep the voice candid: first person for a judgement call, `(?)` for doubt, and at most a dry aside.

## Do not imitate

Misspellings and doubled words, profanity, comments that contradict their value, settings whose reason was lost, `See note above.` boilerplate, and `TODO` markers that do not say what is left to do.
