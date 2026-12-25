# Decisions

- 2026-12-24, M0. Used the system Bash and Ruby for structured CLI output and filesystem handling. The uv and npm probes succeeded with isolated caches. Cargo could not open its receipt under the sandbox, so a failed adapter is reported as unavailable.

- 2026-12-24, M1. Kept the proposed software, raw inventory, and model dispositions in a private review folder outside the checkout. The local evidence did not establish repository identity and revision for the model payloads, so the proposal uses copy rows. The tracked manifests are empty pending approval of shareable entries.

- 2026-12-24, M2. Model restore locks the model root, stages transfers on the same filesystem and publishes by creating a hard link that fails if the destination exists. A receipt records the manifest entry and staged file digest so retries can distinguish completed files from conflicts. The fresh-Mac check remains pending.

- 2026-12-24, after M2. Committed the separate Git fetch-pruning and local tool ignore settings. Kept the shell changes local because the edited shell configuration contains machine-specific paths and sources a file that may be absent on a fresh Mac.

- 2026-12-24, after M2. Moved machine-specific aliases to the owner's home-only shell file and kept the shared prompt in the checkout. The shared shell configuration loads both local files only when readable so it works on a fresh Mac.
