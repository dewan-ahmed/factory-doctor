# Integrating `factory-doctor` with Factory (Droid)

This guide wires `factory-doctor` into Factory Droid lifecycle hooks without
adding vendor logic to the `factory-doctor` binary.

Reference: [Factory Droid Hooks Guide](https://docs.factory.ai/cli/configuration/hooks-guide)

## Exit-code alignment

Factory Droid hooks use **exit code `2`** to block an operation, whereas
`factory-doctor check` exits `1` on a critical check failure and `2` on a
configuration error. Pass `--fail-exit-code 2` on blocking hooks so a critical
check failure blocks the agent cleanly.

## Setup

1. Generate a starter config in your repository root:

```sh
factory-doctor init --preset generic --output factory-doctor.json
```

2. Add `.factory/settings.json` (or `hooks.json`) using `$DROID_PROJECT_DIR`:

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
        "matcher": "",
        "hooks": [
          {
            "type": "command",
            "command": "factory-doctor check -c \"$DROID_PROJECT_DIR/factory-doctor.json\" --phase postflight --fail-exit-code 2"
          }
        ]
      }
    ]
  }
}
```

- `SessionStart` prints plain text (`--format text`, the default) so Droid sees
  environment readiness immediately.
- `Stop` runs post-flight gates (`diff`, `test_integrity`, `protected_paths`)
  and exits `2` on critical failures.
