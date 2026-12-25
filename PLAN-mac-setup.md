# PLAN: Mac software and model setup

Status: active
Parent plan: none
Depends on: none
Contracts: existing model paths used by dotfiles and the sibling local-llm launcher
Base commit: eb7a3e3bd01748519dba2d7e383e10b993eaa305

## 1. Goal and scope

Give the owner one command to see installed software and local model files, where they are, and whether they are covered by the setup manifests. A new Mac should be able to preview and restore reviewed software and selected models with a few commands. Personal documents, cloud files, arbitrary folder copying, dotfile installation, macOS preferences, and Ansible execution are outside scope.

## 2. Current setup and contracts

- Homebrew inventory returned 90 formulae and 14 casks from `brew list --formula` and `brew list --cask` on December 24, 2026. These counts describe one machine and must never be test expectations.
- `find ~/models -type f -name '*.gguf'` found 21 GGUF files. The sibling local-llm repo has `local_models.txt`, a download example in `readme.md`, and launcher paths in `profiles.json`. Consult these locally as evidence. The live inventory owns observed paths, `models.tsv` owns restore paths and provenance, and the launchers own runtime settings. The sibling repo is read-only and optional on the destination.
- Compare every model path used by the current `.zshrc` with the core manifest, including draft models. Compare sibling launcher paths when the repo is present and report unmatched paths. Treat absolute home paths as home-relative when they point into the current home. Report hard-coded username dependencies in the guide.
- The owner's private Geerling-style `~/Documents/config.yml` has package, cask and App Store settings alongside unrelated customization settings. Use the software sections only as optional input to the owner's one-time manifest review. Setup needs no YAML parser. Keep the file and raw inventory private. Do not read document contents during inventory.
- The README references missing `brew.sh` and `bootstrap.sh`. Correct the instructions in M2.
- No existing automated suite was found. Baseline passed `git diff --check`, `/bin/zsh -n .zshrc` and `/bin/bash -n .osx`. Local Hugging Face help confirms a JSON cache listing. The uv list command tried to write a cache lock and was blocked by the sandbox. M0 must check an isolated cache path or report the adapter unavailable.

## 3. Stack and files

- `mac-setup` is a macOS-compatible shell entry point. Use Homebrew Bundle for Homebrew installs and the installed Hugging Face CLI for downloads. Use built-in macOS tools where practical and verify on the system shell.
- `Brewfile` is the reviewed software list. Inventory distinguishes installed dependencies from approved entries. Review private Ansible software entries, currently installed packages and available provenance. Use Bundle for supported App Store entries only when approved and available on the destination. Report unsupported or signed-out cases with a manual step.
- `models.tsv` is editable plain text with a header. Columns are `group`, `source`, `repo`, `revision`, `file`, `destination`. For example, a synthetic copy row is `core<TAB>copy<TAB>-<TAB>-<TAB>example.gguf<TAB>example/example.gguf`. HF rows use source `hf`, a repository ID, verified immutable revision, and exact repository-relative filename. Copy rows use source `copy` and the destination-relative path under the supplied copy root.
- `tests/mac-setup.sh` runs isolated fixtures with a fake home, fake external commands and synthetic manifests. `README.md` documents operation.

## 4. Milestones

### [x] M0: Read-only installed software and model inventory [agent]

Implement `./mac-setup inventory` for Homebrew formulae and casks, App Store software when mas is available, global uv, npm and Cargo tools, the Hugging Face cache and model files under `~/models`. Include model companions and split weights found in that root. Report item, manager, best-known location and manifest status. Distinguish missing adapters, unavailable results and unknown install sources from empty results. Capture no tokens, command histories, shell environment dumps or raw private configuration. Do not source installers or inventory arbitrary user directories. Explain that direct curl installs without receipts may need a reviewed manual entry.

Files: `mac-setup`, `tests/mac-setup.sh`.

Acceptance: `bash tests/mac-setup.sh inventory` exits 0 and confirms path reporting, an unlisted model, an unavailable adapter, and unchanged fixture files. Before building each adapter, probe its local CLI against an isolated configuration where it needs to write. Keep outputs with private paths local and out of Git.

### [ ] M1: Reviewed software and model manifests [agent prepares; user reviews]

Implementation and synthetic checks passed. Owner review of the software, model entries and proposed exclusions is pending.

Implement `./mac-setup preview` for the approved software and core model group, with a group selector for `all`. Report absent items, planned operations and unresolved copy or manual entries. Draft software candidates from Homebrew and optionally the private config. Use individually reviewed manual instructions for software with no supported install source. Present the proposed restore list for owner review before declaring it approved. Development can continue on synthetic manifests during review.

Build core from the model references in the current aliases. Include optional projector files in the full list where identified and include companions in core when a core command requires them. Classify every observed model file as a verified HF entry, a copy entry, or excluded with an owner-reviewed reason. Verify source and exact revision using repository metadata and local receipts when available. A matching filename alone is insufficient provenance. Use copy entries where source verification fails.

Files: `mac-setup`, `Brewfile`, `models.tsv`, `tests/mac-setup.sh`.

Acceptance: `bash tests/mac-setup.sh manifests` exits 0 and verifies selection for core and all, duplicate destination and traversal rejection, unknown group handling, copy reporting, and zero install calls during preview.

### [x] M2: Restore commands and setup guide [agent prepares; user runs new-Mac check]

Implementation and synthetic checks passed. Fresh-Mac verification remains pending.

Implement `./mac-setup restore packages` and `./mac-setup restore models core` (also accepts `all`). Homebrew and the private repo are first-time prerequisites. Use approved sources only and avoid automatic upgrades, cleanup and uninstalls. Missing Homebrew or HF must produce a usable next step. Document manual or sign-in steps for approved software when applicable.

Model restore stages files before publishing, skips completed files with matching restore provenance, and reports a conflict for an existing file of uncertain identity. Retry interrupted transfers without accepting partial files. Prevent overlapping restores to the same destination. Never overwrite existing models automatically. Print copy requirements and support an explicitly supplied source directory. Show available size information in preview. Explicit model restore is the opt-in to download. Keep package and model failures independently actionable.

Files: `mac-setup`, `tests/mac-setup.sh`, `README.md`.

Acceptance: `bash tests/mac-setup.sh restore` exits 0 and verifies initial restore, no repeated install or download for completed items, interrupted transfer and retry, existing-file conflict, copy restore and safe overlapping calls. Run `bash tests/mac-setup.sh all`, original shell syntax checks and `git diff --check` before the milestone commit.

USER STEP, nonblocking for implementation: on the new Mac, obtain the repo and install Homebrew using the guide. Run `./mac-setup preview`, `./mac-setup restore packages`, `./mac-setup restore models core`, then `./mac-setup inventory`. Expected result is that selected items are present or are identified individually with a manual action. The elapsed time depends on download sizes and connection speed. If the check fails, reopen M2 with the affected item and status. Record new-Mac verification as pending until it occurs.

## 5. Tests, access and maintenance

### Git privacy gate

Keep sensitive package names, private model entries and raw inventories outside the checkout by default. If the build uses in-repo paths for optional private inputs or saved inventories, add narrow ignore rules while preserving the owner's existing .gitignore edits. Verify each exact path with `git check-ignore -v -- <private-path>` (exit 0) and `git ls-files -- <private-path>` (no output). Verify `git check-ignore -- Brewfile models.tsv` exits 1. Run these checks before staging or committing any manifest and after changing an ignore rule.

.gitignore protects untracked paths. It cannot hide a sensitive package name inside a tracked manifest or remove an already-tracked file. Before each manifest commit, compare the staged manifest entries with the owner's approved shareable list and fail if any entry is unapproved or references a private source. Add a synthetic fixture that confirms an unapproved package triggers the gate without printing the private entry. If a private path is already tracked, stop staging and tell the owner before attempting any history changes. Apply this gate even for a private remote.

- Use fakes for all test installs and downloads. Real inventory probes are development diagnostics with no live-count assertions. Before committing, inspect the explicitly staged paths for private config, inventories, home directories, credentials and nonpublic URLs. Stage named files only.
- Source verification may need outbound access to Homebrew sources and Hugging Face metadata. If unavailable, preserve local discovery, mark affected entries pending or use a copy entry, and continue fixture validation. No live download is required during development. Destination writes are needed only for an explicit restore.
- The owner reviews the actual manifests in M1 before adoption. Missing provenance never blocks inventory or fixture work. Optional access to the private config and sibling notes improves reconciliation and does not block implementation.
- Document clone and copied-folder setup paths, prerequisites and side effects, how to add or remove an approved entry, how to rerun inventory after installing software, how to distinguish installed items from planned items, and how to handle gaps and conflicts. Inventory never rewrites manifests. No scheduled jobs.
- Existing edits to `.gitconfig`, `.gitignore` and `.zshrc` are owner work. The plan starts from the recorded base with those edits present. Use the current alias references for review and leave all three paths outside plan and feature commits.

## Appendix: Changes from interview

| Draft assumption | Owner clarification | Plan change |
| --- | --- | --- |
| Capture or restore everything detected | Restore a reviewed list | Keep inventory and restore manifests separate. |
| Model format was open | Owner wants a plain text list | Use TSV with core and all selection. |
| Private config could supply extra folder locations | Config is Geerling-style and scope is software and model files | Use software sections for the review when useful. Exclude document and arbitrary folder discovery. |

## Appendix: Changes from review

| Issue | Evidence | Fix |
| --- | --- | --- |
| Stale setup commands | README names two scripts absent from tracked files | Replace affected instructions in M2. |
| Existing launcher uses hard-coded paths and companion files | Dotfiles aliases and sibling profiles use home-specific model paths | Preserve relative model layout and compare alias references to core. |
| Some discovery tools need writable state | uv list could not create a sandboxed cache lock | Probe with isolated writable state or report unavailable. |
| Existing user edits | `git status --short` shows three modified dotfiles | Exclude those files from feature commits. |
