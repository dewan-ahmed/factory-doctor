# Example Bootstrap Profiles

These files are **forge-specific example profiles** built purely from standard
`factory-doctor` check kinds (`env`, `http`, `command`, `manual`). The
`factory-doctor` binary itself remains 100% vendor-neutral and does not embed
provider logic.

## Included examples

- `github.json`: checks Git author identity, `SOURCE_CONTROL_TOKEN`, GitHub
  repository API read access, and default branch protection over HTTPS.
- `gitlab.json`: checks Git author identity, `SOURCE_CONTROL_TOKEN`, GitLab
  project API read access, and protected branches over HTTPS.

## Usage

Copy the example closest to your forge, replace the placeholder repository path
(`owner/repo` or `group%2Fproject`), and run:

```sh
export SOURCE_CONTROL_TOKEN="..."
factory-doctor bootstrap --profile factory-bootstrap.json
```
