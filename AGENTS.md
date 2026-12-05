# AGENTS.md

## Working on the code

### What simple programming means

- linear code free of orthogonal concerns
- maximize usage of the systemd state machine
- use systemd for the plumbing (aka composition)
- bash scripts for input/output redirection and/or direct executable execution, nushell for everything else

### Keep information dynamic

- clearly mark assumptions
- verify assumptations while guaranteeing development progress and light system resource usage
- environment-related information can be hardcoded if prepended by a guard-clause
- constraints and direction changes, so do facts which might need reevaluation

## Testing pitfalls

### Detect the environment first

Check whether the host you are running on is a Hyper-V guest: `systemd-detect-virt` prints `microsoft` there.

- If it prints `microsoft`, VM tests run nested and the Hyper-V section below applies.
- Otherwise ignore the Hyper-V section. Do not apply its workaround to the environment you are running in.

### Hyper-V only: nested VM tests hang

Applies only when `systemd-detect-virt` reports `microsoft`.

Nested VM tests hang at boot on L1 kernels 6.18+ (upstream: https://github.com/NixOS/nixpkgs/issues/571838, a TSC/kvmclock problem).

Symptom: kernel output reaches `Run /init` and the ACPI LNK IRQ lines, then the driver repeats `Guest root shell did not produce any data yet... systemctl status backdoor.service` forever.

Environment variables do not reach the nix sandbox, so the workaround must be set inside the test definition:

```nix
defaults.virtualisation.qemu.options = [ "-cpu max,-kvmclock" ];
defaults.boot.kernelParams = [ "lapic=notscdeadline" ];
```

- Verified on the Hyper-V host: with these, `tests.build-next` boots all VMs and passes in about 33s.
- A VM test without them hangs on Hyper-V.
- Remove them once the upstream issue is fixed.
- Not verified on non-Hyper-V hosts.

### Running tests (any host)

- Wrap VM test runs in `timeout`, and run one at a time: `timeout 900 nix-build ci.nix -A tests.<name> --no-out-link`.
