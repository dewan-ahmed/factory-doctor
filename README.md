<p align="center">
  <img src="docs/assets/hero.svg"
       alt="factory-doctor: preflight and post-flight gates for AI agents"
       width="100%">
</p>

<p align="center">
  <a href="https://github.com/dewan-ahmed/factory-doctor/actions">
    <img src="https://github.com/dewan-ahmed/factory-doctor/actions/workflows/ci.yml/badge.svg"
         alt="CI">
  </a>
  <a href="https://github.com/dewan-ahmed/factory-doctor/releases">
    <img src="https://img.shields.io/github/v/release/dewan-ahmed/factory-doctor?include_prereleases&amp;label=releases"
         alt="Releases">
  </a>
  <a href="LICENSE">
    <img src="https://img.shields.io/badge/license-MIT-blue.svg"
         alt="MIT License">
  </a>
</p>

# factory-doctor

Fast, deterministic **preflight** and **post-flight** checks for AI coding
agents and software factories.

`factory-doctor` catches missing tools, broken credentials, unreachable
services, and leaky sandboxes *before* an agent burns tokens—and catches
oversized diffs, deleted or skipped tests, and unauthorized workflow edits
*before* a PR opens. It is a single native V binary, strictly vendor-neutral,
runs locally in milliseconds, and emits stable JSON, JUnit XML, and GitHub
Actions annotations.

- **2-minute start:** `factory-doctor init` →
  `factory-doctor check --phase preflight`
- **Guides:** [Devin](docs/integrations/devin.md) ·
  [Factory (Droid)](docs/integrations/factory.md) ·
  [GitHub / GitLab profiles](examples/profiles/README.md)
- **Updates:**
  [Releases](https://github.com/dewan-ahmed/factory-doctor/releases) ·
  [Issues](https://github.com/dewan-ahmed/factory-doctor/issues)

---

## See it in action

### Devin — Blueprint preflight & post-flight gate

Verifies sandbox readiness and expected denials (`expect: "fail"`) at setup,
then catches skipped tests (`@pytest.mark.skip`) and `.github/workflows/**`
edits before commit—with optional `--format github` annotations for CI.
Links: [Devin guide](docs/integrations/devin.md) ·
[asciinema cast](docs/assets/demo-devin.cast).

![factory-doctor Devin terminal workflow demo](docs/assets/demo-devin.svg)

Live recording inside the Devin webapp (`app.devin.ai`):

![factory-doctor live inside the Devin webapp](docs/assets/demo-devin.gif)

### Factory (Droid) — Live `SessionStart` & blocking `Stop` hook

Recorded live inside Factory Droid CLI (`v1.30.0`) and the Factory web UI
(`app.factory.ai`): `SessionStart` runs preflight checks on startup, then when
Droid adds `@pytest.mark.skip`, the `Stop` hook
(`--fail-exit-code 2 --report-stream stderr`) blocks with the `test_integrity`
failure on `stderr` until Droid removes the skip and the gate exits `0`.
Links: [Factory guide](docs/integrations/factory.md) ·
[asciinema cast](docs/assets/demo-factory.cast).

![factory-doctor live inside Factory Droid CLI](docs/assets/demo-factory.gif)

Live recording inside the Factory web UI (`app.factory.ai`):

![factory-doctor live inside Factory web UI](docs/assets/demo-factory-ui.gif)

---

## Why `factory-doctor`?

| Stage | Failure mode | How `factory-doctor` catches it |
| --- | --- | --- |
| **Preflight** | Missing tools, bad tokens, TLS/DNS errors, leaky SSH keys | `command`, `file`, `env`, `http`, `tcp`, `dns`, `git_remote`, `expect: "fail"` |
| **Post-flight** | Huge diffs, skipped or deleted tests, workflow/CODEOWNERS edits | `diff`, `test_integrity`, `protected_paths` (tracked + untracked) |
| **Onboarding** | Missing secrets, scopes, spend limits, or audit trails | `bootstrap` automated probes + `manual` sign-offs (`--strict`) |
| **Hooks & CI** | Blocking exit `2`, CI annotations, strict run budgets | `--fail-exit-code N`, `--format text\|json\|junit\|github`, `--deadline-ms` |

---

## Quickstart (2 minutes)

### 1. Build the single native binary

Install the V version pinned in `.v-version`, then build:

```sh
v -prod -o factory-doctor .
```

### 2. Generate a starter config

All placeholder-dependent checks default to `"critical": false`, so your first
run succeeds cleanly out of the box:

```sh
./factory-doctor init --preset generic --output factory-doctor.json
```

### 3. Run preflight & post-flight gates

```sh
# Session start: tools, files, egress, and sandbox denial assertions
./factory-doctor check --config factory-doctor.json --phase preflight

# Before opening a PR: diff size, test integrity, and protected paths
./factory-doctor check --config factory-doctor.json --phase postflight

# CI / automation output
./factory-doctor check --config factory-doctor.json --format json
./factory-doctor check --config factory-doctor.json --format junit
./factory-doctor check --config factory-doctor.json --format github
```

Exit codes are stable:

- `0`: all critical checks passed.
- `1`: at least one critical check failed (remappable with `--fail-exit-code N`).
- `2`: invalid arguments or configuration.

---

## Status

Early development. The configuration and output schema can change before
version 1.0. Watch [GitHub Releases](https://github.com/dewan-ahmed/factory-doctor/releases)
for release notes and prebuilt updates.

## Checks

- `http`: require an endpoint to return an expected status, with optional
  `expect_content_type`, `expect_body_contains` (case-sensitive), and
  `forbid_body_contains` (case-insensitive, returns `forbidden_body_matched`,
  which also counts as an expected denial under `expect: "fail"`) to catch
  proxy block pages. Body inspection is capped at the first 64 KiB.
- `command`: run a command with literal arguments and a timeout.
- `git_remote`: confirm a Git remote and optional ref are accessible.
- `file`: confirm a local file or directory is readable.
- `env`: confirm an environment variable is set without printing its value.
- `tcp`: open a TCP connection to `host:port`, then close it without sending
  data.
- `dns`: confirm a hostname resolves to at least one address, with optional
  `forbid_ips` and `expect_ips` (IPv4/IPv6 or CIDR — list both IPv4 and IPv6
  sinkhole ranges on dual-stack hosts; `dns_sinkholed` also counts as an
  expected denial under `expect: "fail"`).
- `disk`: confirm a path or mount has at least `min_free_mb` MiB or
  `min_free_pct` percent free (`low_disk_space` on breach).
- `directory_budget`: enforce a recursive directory size cap (`max_mb`),
  direct child cap (`max_entries`), or stale subdirectory cap
  (`max_stale_dirs` + `stale_after_hours`, heuristic based on directory mtime),
  skipping symlinks and warning (`partial_scan`) if unreadable subdirectories
  were skipped.
- `instruction_budget`: measure combined byte size of matched instruction and
  rule files (`include`/`exclude` globs, pruning excluded directories during
  traversal) against `max_bytes`, `warn_bytes`, and `max_file_bytes` (default
  phase `any`; `require_non_empty` defaults to `true` and fails on zero matches
  or empty files) to catch silent prompt truncation.
- `git_health`: verify a local Git repository or worktree is healthy before an
  agent runs — detects stale `.git/*.lock` files (`check_locks`, older than
  `stale_lock_seconds`, default `60`), optional
  `git fsck --connectivity-only --no-dangling` (`check_fsck`, set a larger
  `timeout_ms` on large repos), tracked path length limits (`max_path_length`),
  and `core.longpaths` (`require_longpaths`, checked on Windows only).
- `secret_refs`: lint a config file (e.g. `.mcp.json`) for `${env:NAME}`,
  `${NAME}`, and (when `match_bare_vars` is true, default) `$UPPER_VAR`
  placeholders (ignoring escaped `$$VAR`) whose backing env vars are unset,
  start with `forbid_prefixes`, or are shorter than `min_length` (never prints
  secret values). When `include` globs are set, `forbid_prefixes` and
  `min_length` apply only to matching variable names while unset references are
  always checked. `env` checks also accept `forbid_prefixes` and `min_length`.
- `diff`: fail when the change against a base ref is too large to review.
  `target` is the base ref, and at least one of `max_files` or `max_lines`
  (added plus deleted) is required. The check compares the merge base with
  the working tree, so uncommitted tracked changes count too. Binary files
  and `exclude` globs (`*.lock`, `testdata/**`) are skipped. A failure has
  code `diff_too_large` and names the three largest files, so an agent knows
  what to split before it opens a PR:

  ```json
  {"name": "reviewable-change", "kind": "diff", "target": "origin/main",
   "max_files": 20, "max_lines": 400, "exclude": ["*.lock"]}
  ```
- `test_integrity`: fail when a change against `target` (a base ref) deletes
  or renames away test files (`test_files_deleted`), adds net skip/focus
  markers in test files (`test_markers_added`), adds net linter/type
  suppressions (`suppressions_added`), or (opt-in heuristic via
  `"rules": ["assertion_drop"]`) drops net assertions in test files
  (`assertions_removed`). Default rules are `deleted_tests`, `skip_markers`,
  `focus_markers`, and `suppressions` (`suppressions` scans all non-excluded
  files, so exclude docs or pattern tables if they contain literal suppression
  strings). Unlike `diff` (which inspects tracked files only to preserve
  existing counts), `test_integrity` scans untracked non-ignored files by
  default so newly created test files with focus/skip markers are caught before
  `git add`; set `"include_untracked": false` to opt out. Custom test globs can
  be set with `include` and paths skipped with `exclude`:

  ```json
  {"name": "test-integrity", "kind": "test_integrity", "target": "origin/main",
   "exclude": ["testdata/**"]}
  ```
- `protected_paths`: fail with `protected_path_changed` when tracked changes
  (comparing both old and new paths on renames/copies) or untracked non-ignored
  files match any glob in required `include` without matching `exclude`. Set
  `"critical": false` to emit a reviewer signal, or keep `"critical": true` to
  block unattended merges. Untracked files are scanned by default; set
  `"include_untracked": false` to opt out:

  ```json
  {"name": "protect-ci", "kind": "protected_paths", "target": "origin/main",
   "include": [".github/workflows/**", "CODEOWNERS"]}
  ```

Checks marked `"critical": false` produce warnings instead of a failing exit
code.

Checks marked `"expect": "fail"` pass only when the underlying check fails.
Use them to prove that a sandbox or CI runner blocks access it should not
have, such as host credentials or unapproved network egress:

```json
{
  "name": "Host SSH keys are hidden",
  "kind": "file",
  "target": "/home/agent/.ssh",
  "expect": "fail"
}
```

A denied check reports `blocked_as_expected`. A check that unexpectedly
succeeds reports `unexpectedly_allowed` and fails the run when critical. For
`http`, any response counts as allowed, whatever its status.

Only failures that show denial count: `file_not_found` or `file_not_readable`
for `file`, `http_request_failed` for `http`, a failed or timed-out command for
`command` and `git_remote`, and a missing executable for `command`. Anything
else, such as `git` not being installed for a `git_remote` check, reports
`inconclusive_denial` and is treated as a failure. `"expect": "fail"` is only
supported for access checks (`http`, `command`, `git_remote`, `file`, `tcp`,
and `dns`); configuring it on `diff` checks fails config validation.

## Build

Install the V version in `.v-version`, then run:

```sh
v -prod -o factory-doctor .
```

## Use

```sh
cp examples/factory-doctor.json factory-doctor.json
./factory-doctor check
./factory-doctor check --config factory-doctor.json --json
```

Exit codes are stable:

- `0`: all critical checks passed.
- `1`: at least one critical check failed.
- `2`: invalid arguments or configuration.

## Authenticated HTTP checks

`http` checks verify TLS certificates against the system CA bundle, or the
file named by `SSL_CERT_FILE`. To trust a private or corporate CA, for example
behind a TLS inspection proxy, set `ca_file` to a PEM bundle. It is added to
the system bundle, so public endpoints keep working.

To prove that the factory's credentials work, send headers whose values
reference environment variables:

```json
{
  "name": "Artifact registry",
  "kind": "http",
  "target": "https://registry.example.com/v2/",
  "headers": { "Authorization": "Bearer ${env:REGISTRY_TOKEN}" },
  "ca_file": "/etc/ssl/certs/corp-ca.pem",
  "expect_status": 200,
  "timeout_ms": 3000
}
```

`${env:NAME}` is expanded only in header values. An unset or empty variable
fails the check with `missing_env` and names the variable. Header values never
appear in human or JSON output. Literal values work, but keep secrets out of
configuration files. Headers require an `https://` target, and checks with
headers do not follow redirects, so a credential is never sent in plaintext or
carried to another host. Values are also scrubbed from error messages. A
`Cookie` header is sent as request cookies (`"Cookie": "session=${env:SESSION}"`).
Up to 32 headers are supported.

An untrusted certificate fails with `tls_verification_failed`, and a CA bundle
that cannot be loaded fails with `tls_configuration_invalid`. A `ca_file` that
is unreadable or has no PEM certificate fails configuration validation with
exit code `2`. On Windows, HTTPS checks use the Windows certificate store and
`ca_file` is not supported; add a private CA to the store instead.

## Network checks

`tcp` and `dns` checks catch firewall, egress allowlist, private DNS zone, and
VPN problems for dependencies that do not speak HTTP, such as databases,
caches, brokers, and SSH Git hosts. They use the standard library and need no
`nc`, `dig`, or `nslookup` on the runner.

```json
[
  {
    "name": "Postgres reachable",
    "kind": "tcp",
    "target": "db.internal.example.com:5432",
    "timeout_ms": 2000
  },
  {
    "name": "Internal registry resolves",
    "kind": "dns",
    "target": "registry.internal.example.com",
    "args": ["ipv4"],
    "timeout_ms": 1000
  }
]
```

A `tcp` target must include a port. Wrap IPv6 literals in brackets, as in
`[::1]:5432`. Configuration validation rejects other forms with exit code `2`.
A `dns` check can list required address families, `ipv4` or `ipv6`, in `args`.

Failure codes are `dns_resolution_failed`, `tcp_connect_refused`,
`tcp_connect_timeout`, `tcp_connect_failed` (for example, network unreachable),
`dns_family_missing`, and `invalid_target`. With `"expect": "fail"`, a
resolution failure, refusal, timeout, or connect failure counts as denied. A
missing address family is inconclusive, because the name still resolved.

## Configuration

```json
{
  "version": 1,
  "checks": [
    {
      "name": "Source repository",
      "kind": "git_remote",
      "target": "https://github.com/example/project",
      "args": ["HEAD"],
      "timeout_ms": 5000
    },
    {
      "name": "Factory API",
      "kind": "http",
      "target": "https://factory.example.com/health",
      "expect_status": 200,
      "timeout_ms": 3000
    }
  ]
}
```

Command arguments are passed literally without a shell. Do not put credentials
in configuration files. Use the target tool's environment or workload identity
support.

## Phases

Each check belongs to a `phase`: `preflight`, `postflight`, or `any`. When
omitted, diff-family checks (`diff`, `test_integrity`, `protected_paths`)
default to `postflight` and all other checks default to `preflight`.

Run the full file, or filter to a single phase with `--phase`:

```sh
# Session start: verify tools, egress, and sandbox denials
factory-doctor check --config factory-doctor.json --phase preflight

# Before opening a PR: verify diff size, test integrity, and protected paths
factory-doctor check --config factory-doctor.json --phase postflight
```

Checks marked `"phase": "any"` run in both `preflight` and `postflight`.
Reports include a top-level `phase` (`"all"`, `"preflight"`, or `"postflight"`)
and each check's effective `phase`. Filtering to a phase with zero matching
checks exits with code `2`.

## Output formats

Both `check` and `bootstrap` support `--format text|json|junit|github`
(`--json` remains an alias for `--format json`; passing conflicting flags exits
`2`):

- `text` (default): human-readable summary.
- `json`: machine-readable report.
- `junit`: JUnit XML (`<testsuite name="factory-doctor">`) for CI test tabs.
- `github`: GitHub Actions workflow annotations (`::error`, `::warning`) plus
  the summary line.

```yaml
- name: Post-flight checks
  run: ./factory-doctor check --config factory-doctor.json --phase postflight --format github
```

## Time budget

Checks run one at a time by default. To run several at once and put a hard
upper bound on the whole run, set `concurrency` and `deadline_ms` at the top
level of the config, or pass `--concurrency N` and `--deadline-ms N`. Flags win
over the config file.

```json
{
  "version": 1,
  "concurrency": 8,
  "deadline_ms": 15000,
  "checks": []
}
```

Results keep configuration order whatever order checks finish in. When the
deadline passes, each check's `timeout_ms` is clipped to the time left, running
commands are killed with their process group, and checks that are still
running or never started report status `skipped` with code
`deadline_exceeded`. A skipped critical check fails the run, and a skipped
non-critical check warns. The run returns at most 500 ms after the deadline,
which gives killed commands time to exit. Exit codes do not change.

The JSON report adds `duration_ms` for the whole run, `critical` on each check,
and `skipped` in `summary`:

```json
{
  "version": 1,
  "status": "fail",
  "duration_ms": 15004,
  "checks": [
    {
      "name": "Internal API",
      "kind": "http",
      "target": "https://api.internal.example.com/health",
      "expect": "pass",
      "status": "skipped",
      "code": "deadline_exceeded",
      "message": "deadline exceeded",
      "duration_ms": 15000,
      "critical": true
    }
  ],
  "summary": { "total": 1, "passed": 0, "warned": 0, "failed": 0, "skipped": 1 }
}
```

## Bootstrap readiness

`factory-doctor bootstrap` checks whether a new software factory has the setup
agents need before the first session: identities, secrets, source control,
connectors, environments, network access, agent instructions, model defaults,
budgets, audit trails, and review policy.

```sh
./factory-doctor bootstrap init
./factory-doctor bootstrap
./factory-doctor bootstrap --profile factory-bootstrap.json --json
./factory-doctor bootstrap --strict
```

`bootstrap init` writes a starter profile from
`examples/factory-bootstrap.json` to `factory-bootstrap.json`. It refuses to
replace an existing file unless `--force` is set. Edit the profile for your
factory, then commit it with your environment setup.

Each requirement has a category, a reason, next-step guidance, and a `verify`
method. Automated methods reuse the access check kinds above (`env`, `http`,
`command`, `git_remote`, `file`, `tcp`, `dns`), including `headers`, `ca_file`,
and `expect: "fail"` for sandbox denial assertions (`blocked_as_expected` maps
to `pass`, while `unexpectedly_allowed` and `inconclusive_denial` map to
`missing` when required or `warn` when recommended). `manual` requirements
cannot be verified locally; set
`"confirmed": true` once the team has completed them.

```json
{
  "version": 1,
  "name": "Platform factory",
  "requirements": [
    {
      "id": "secrets.source-control-token",
      "category": "secrets",
      "name": "Source control token",
      "rationale": "Agents need repository access without stored credentials.",
      "guidance": "Expose a least-privilege token as SOURCE_CONTROL_TOKEN.",
      "verify": { "kind": "env", "target": "SOURCE_CONTROL_TOKEN" }
    },
    {
      "id": "source_control.api-auth",
      "category": "source_control",
      "name": "Authenticated API access",
      "guidance": "Verify token scope against the repository API over HTTPS.",
      "verify": {
        "kind": "http",
        "target": "https://api.github.com/repos/owner/repo",
        "headers": {
          "Authorization": "Bearer ${env:SOURCE_CONTROL_TOKEN}"
        }
      }
    },
    {
      "id": "environments.no-host-ssh-keys",
      "category": "environments",
      "name": "Host SSH keys are not mounted",
      "guidance": "Do not mount personal SSH keys into agent sandboxes.",
      "verify": {
        "kind": "file",
        "target": "/home/agent/.ssh/id_ed25519",
        "expect": "fail"
      }
    },
    {
      "id": "budgets.spend-limits",
      "category": "budgets",
      "name": "Spend limits and alerts",
      "guidance": "Set per-session or per-team limits and alerts.",
      "verify": { "kind": "manual" },
      "confirmed": true
    }
  ]
}
```

Supported categories are `identity`, `secrets`, `source_control`,
`connectors`, `environments`, `network`, `agents`, `models`, `budgets`,
`observability`, and `policy`. Requirements are required by default; set
`"required": false` for recommendations.

Results are `pass`, `missing`, `warn`, or `manual`. The overall status is
`ready`, `action_required`, or `not_ready`. Bootstrap exits `1` when a required
item is missing, and with `--strict` also when any warning or manual item is
open. Invalid profiles exit `2`.

The profile describes capabilities, not vendor setup. It does not create
accounts, store credentials, or change factory settings. Vendor-specific setup
steps belong in each requirement's `guidance` and `docs_url`.

## Design principles

- Vendor-neutral checks and schemas.
- No credentials in output.
- Deterministic results and exit codes.
- Millisecond startup and a single native binary.
- Useful from a terminal, CI step, or agent hook.

## Starter config and integration guides

Generate a vendor-neutral starter config (`factory-doctor.json`) where all
placeholder-dependent checks default to `"critical": false`:

```sh
./factory-doctor init --preset generic --output factory-doctor.json
./factory-doctor init --list-presets
```

For hook runners that block on a specific non-zero exit code and read failure
reasons from `stderr` (such as Factory Droid `Stop` hooks on exit `2`), use
`--fail-exit-code` and `--report-stream stderr`:

```sh
./factory-doctor check \
  --config factory-doctor.json \
  --phase postflight \
  --fail-exit-code 2 \
  --report-stream stderr
```

Platform-specific setup guides live outside the binary under
`docs/integrations/`:

- [Factory (Droid)](docs/integrations/factory.md)
- [Devin](docs/integrations/devin.md)

## JSON Schemas

Structural JSON Schema (draft 2020-12) contracts are published under `schema/`
and embedded in the binary (per-kind semantic rules such as `diff` limits and
`http`-only `headers` are enforced by the CLI validator):

- `schema/config.schema.json` (`factory-doctor schema config`)
- `schema/bootstrap-profile.schema.json` (`factory-doctor schema profile`)
- `schema/report.schema.json` (`factory-doctor schema report`)
- `schema/bootstrap-report.schema.json` (`factory-doctor schema bootstrap-report`)

## License

MIT
