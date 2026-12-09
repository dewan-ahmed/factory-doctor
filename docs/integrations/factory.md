# Integrating `factory-doctor` with Factory (Droid)

This guide wires `factory-doctor` into Factory Droid lifecycle hooks without
adding vendor logic to the `factory-doctor` binary.

Reference: [Factory Droid Hooks Guide](https://docs.factory.ai/cli/configuration/hooks-guide)

## Exit codes, stderr, and loop prevention

Three Droid hook details matter when wiring a blocking `Stop` hook:

1. **Exit code `2` blocks, and Droid reads the reason from `stderr`.** Pass
   `--fail-exit-code 2 --report-stream stderr` so critical check failures exit
   `2` *and* send the report to `stderr` where Droid can act on it.
2. **Promote post-flight checks to `"critical": true`.** The `generic` starter
   preset sets post-flight checks to `"critical": false` so first runs never
   fail unexpectedly; non-critical failures are warnings and exit `0`. Flip the
   post-flight gates you want to enforce (`test_integrity`, `protected_paths`,
   `diff`) to `"critical": true` before expecting `Stop` to block.
3. **Guard against infinite `Stop` loops.** Droid does not cap consecutive
   `Stop` hook blocks. Read `stop_hook_active` from the hook's stdin JSON and
   allow the stop on a re-entry pass so an unfixable failure (such as an
   intentional protected-path edit) does not loop forever.

## Setup

1. Generate a starter config in your repository root and set `"critical": true`
   on the post-flight checks you want to enforce:

```sh
factory-doctor init --preset generic --output factory-doctor.json
```

   Keep `factory-doctor.json` listed in `protected_paths.include` (included by
   default in `generic`) to catch accidental edits, and read the config from
   `origin/main` in the `Stop` wrapper (or enforce the same gate in CI) so an
   agent cannot weaken its own policy in the working tree.

2. Add a small wrapper script at `.factory/hooks/postflight-stop.sh`
   (`chmod +x`):

```sh
#!/usr/bin/env sh
set -eu

# Exit 0 on re-entry so a Stop block cannot loop forever.
payload=$(cat)
if printf '%s' "$payload" | grep -q '"stop_hook_active"[[:space:]]*:[[:space:]]*true'; then
  exit 0
fi

repo_root=$(git rev-parse --show-toplevel 2>/dev/null || printf '%s' "${DROID_PROJECT_DIR:-.}")
# Prefer the base-branch policy so working-tree edits cannot weaken the gate.
tmp_cfg=$(mktemp)
trap 'rm -f "$tmp_cfg"' EXIT
if git -C "$repo_root" show origin/main:factory-doctor.json >"$tmp_cfg" 2>/dev/null; then
  cfg="$tmp_cfg"
else
  cfg="$repo_root/factory-doctor.json"
fi
factory-doctor check \
  -c "$cfg" \
  --phase postflight \
  --fail-exit-code 2 \
  --report-stream stderr
```

   (`DROID_PROJECT_DIR` may point to a subdirectory rather than the Git root,
   so resolving `git rev-parse --show-toplevel` keeps the config path stable.)

3. Wire the hooks in `.factory/settings.json` (note: standalone `hooks.json`
   uses the inner event keys directly without the outer `"hooks"` wrapper):

```json
{
  "hooks": {
    "SessionStart": [
      {
        "matcher": "",
        "hooks": [
          {
            "type": "command",
            "command": "factory-doctor check -c \"$DROID_PROJECT_DIR/factory-doctor.json\" --phase preflight"
          }
        ]
      }
    ],
    "Stop": [
      {
        "hooks": [
          {
            "type": "command",
            "command": "\"$(git rev-parse --show-toplevel)/.factory/hooks/postflight-stop.sh\""
          }
        ]
      }
    ]
  }
}
```

- `SessionStart` prints plain text to `stdout` (`--format text`, the default)
  so Droid sees environment readiness immediately.
- `Stop` runs post-flight gates (`diff`, `test_integrity`, `protected_paths`),
  writes the report to `stderr`, exits `2` on critical failures, and exits `0`
  on `stop_hook_active: true`.
