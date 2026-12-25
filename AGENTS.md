# Dotfiles

This repository holds macOS shell and editor configuration and the Mac setup plan.

## Commands

- Existing syntax checks are `/bin/zsh -n .zshrc` and `/bin/bash -n .osx`.
- Run `git diff --check` before committing. Run the automated checks in the active plan as they are added.

## Plans

- Tracked feature plans live at the root as `PLAN-<feature>.md`.
- Continue numbering across plans. Use checkbox milestone headings and `M<n>: <title>` milestone commits.
- Decision log is `docs/DECISIONS.md`.
- `PLAN-mac-setup.md` (active) plans software and local model inventory and restore.

## Boundaries

- Stage files by explicit path. Preserve existing user edits. Do not push unless authorized or bypass a pre-push hook.
- Keep secrets, real personal or employer data, environment files, private config and raw inventories out of logs, tests and commits. Use synthetic fixtures with no real accounts.
- Treat the owner's Documents config and sibling local-llm repository as read-only.

## Workflow

- Read the active plan and work milestone by milestone. Run acceptance checks and the full available suite before marking the milestone complete and committing.
- Preserve acceptance criteria and expected values. Record judgment calls with date, milestone, decision and reason.
- Use the scope skill for non-trivial new work. Continue past nonblocking owner checks and report pending verification.
