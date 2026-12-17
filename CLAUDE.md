# Project guidelines

The maintainers load a shared way of working for all Bingle repositories (issues, worktrees and the pull request flow) from their own Claude settings. This file holds what is specific to this repository. It wins where the two differ.

## Repository

- Private. Issues for this work are tracked in bingle_admin (see #180), not here.
- The default branch is `master`. The root checkout holds it and is never altered directly.
- Do all development in a worktree under `.claude/worktrees/`, through branch → PR → review → merge.

## Layout (planned)

- `pi/`: the Raspberry Pi setup script, the mode engine and the configurator.
- `aws/`: the CloudFormation stack and its script.
- `docs/modes/`: one page per mode, with what the app should report.

## Conventions

- Shell scripts are bash, start with `set -euo pipefail`, and pass `shellcheck`.
- Any shell command in docs, PRs or issues is a single line with no backslash continuations.
- Don't use Title Case in comments. Expand acronyms on first use in documents.
- The AWS stack is TestNet only, has no SSH, and exposes no management API to the internet. `down` deletes everything it created.
- Never commit secrets: WireGuard private keys, account passphrases or AWS credentials. Keep them out of the repository (for example in `~/.config/natlab/`).
- Temporary and output files go in `tmp/`, which is gitignored.
