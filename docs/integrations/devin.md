# Integrating `factory-doctor` with Devin

Devin runs repository setup and verification commands defined in its
environment setup or blueprint (such as `lint` and `test` steps) rather than
lifecycle hooks. Devin inspects the output of those commands before committing.

Reference: [Devin Setup and Environment](https://docs.devin.ai/work-with-devin/setup-and-environment)

## Setup

1. Generate a starter config in your repository root:

```sh
factory-doctor init --preset generic --output factory-doctor.json
```

2. Add `factory-doctor` to your Devin blueprint or repository setup commands:

```sh
# Environment verification (preflight)
factory-doctor check --config factory-doctor.json --phase preflight

# Lint / pre-commit verification (postflight)
factory-doctor check --config factory-doctor.json --phase postflight
```

## Sandbox notes (Ubuntu 22.04 x86_64)

Devin session VMs run Ubuntu 22.04 (`x86_64`). When writing expected-denial
checks (`"expect": "fail"`), use explicit Linux paths (for example
`/home/ubuntu/.ssh/id_ed25519` or restricted internal endpoints) and mark
environment-specific checks `"critical": false` if developers also run the same
config on macOS or Windows.
