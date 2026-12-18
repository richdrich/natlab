# Project guidelines

The maintainers may load a shared way of working (issues, worktrees and the pull request flow) from their own Claude settings. This file holds what is specific to this repository. It wins where the two differ.

## Repository

- Public. Never put private details (home addresses, prefixes, passphrases, host names) in this repository, its issues or its PRs.
- The default branch is `master`. The root checkout holds it and is never altered directly.
- Do all development in a worktree under `.claude/worktrees/`, through branch → PR → review → merge.

## Layout

- `pi/`: the Raspberry Pi lab router (`pi/natlab`) and its guide.
- `aws/`: the entry node: the CloudFormation stack (`natlab_aws.yaml`), its agent (`natlab-entry`) and the script that creates, attaches and deletes it (`natlab_aws.sh`), with its guide.
- `docs/modes/` (planned): one page per mode, with what the app should report.

## Testing

- `shellcheck pi/natlab aws/natlab-entry aws/natlab_aws.sh` must pass.
- Run `sudo natlab selftest` on the Pi after any change to the mode engine, and before a PR is marked ready. With an entry node attached, it also checks the aws-* presets.
- The AWS stack: `aws cloudformation validate-template` must pass, and changes to it or the agent need an `up` and a selftest run.

## Conventions

- Shell scripts are bash, start with `set -euo pipefail`, and pass `shellcheck`.
- Any shell command in docs, PRs or issues is a single line with no backslash continuations.
- Don't use Title Case in comments. Expand acronyms on first use in documents.
- The AWS stack carries test traffic only, has no inbound SSH, and exposes no management API to the internet (the Pi reaches the agent only through the tunnel). `down` deletes everything it created.
- Never commit secrets: WireGuard private keys, account passphrases or AWS credentials. Keep them out of the repository (for example in `~/.config/natlab/`).
- Temporary and output files go in `tmp/`, which is gitignored.
