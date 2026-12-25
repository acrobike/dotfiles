# TZ's dotfiles
(Added May 18, 2026 with no changes)

![Screenshot of my shell prompt](https://i.imgur.com/EkEtphC.png)

## Set up software and local models on a Mac

Run these commands from the root of this repository. `mac-setup` uses the system Bash and Ruby that ship with macOS.

1. Clone your dotfiles repository using its Git URL, or copy the entire checkout to the new Mac and open a terminal in that folder. Keep `mac-setup`, `mac-setup.rb`, `Brewfile`, and `models.tsv` together.
2. Install Homebrew using the instructions on [brew.sh](https://brew.sh/) and follow its shell setup steps so `brew --version` works. If your reviewed models include Hugging Face entries, install `hf` with `brew install hf` or include it in your reviewed Brewfile. For gated repositories, sign in with `hf auth login` after obtaining access.
3. Review the manifests before restore. The checked-in templates are empty pending approval. To use privately approved copies, put both files in a separate directory and set `MAC_SETUP_MANIFEST_DIR` for the terminal session.

   ```bash
   export MAC_SETUP_MANIFEST_DIR="$HOME/path-to-reviewed-manifests"
   ```

4. Preview, restore, and verify.

   ```bash
   ./mac-setup preview
   ./mac-setup restore packages
   ./mac-setup restore models core
   ./mac-setup inventory
   ```

   Preview shows installed or absent packages and planned model operations. Inventory reports what is actually present, including unlisted dependencies, global tools, cache entries, and files under `~/models`. An unavailable adapter means the command was missing, failed, or timed out. A direct installation without a package receipt may need a reviewed manual entry.

### Copy model files from the old Mac

Keep the old machine's `models` directory layout on the drive or in the folder you supply. For each copy row, the `file` column is relative to that source folder and the `destination` column is relative to `~/models` on the new Mac.

```bash
./mac-setup preview core --copy-from "/Volumes/Transfer/models"
./mac-setup restore models core --copy-from "/Volumes/Transfer/models"
```

Use `all` in place of `core` for the full selection, including optional split weights and projector files listed in your manifest. Preview reports byte counts for files it can size locally. Explicit model restore is the opt-in to download. It can consume network bandwidth and disk space. A failed transfer can be retried with the same command. Model restore serializes runs and records provenance under `~/models/.mac-setup`. It skips files that still match their receipts. If an existing file conflicts, move it aside yourself before retrying. Keep the state directory with the restored files if you migrate them together.

Check your shell aliases and any sibling local-llm launcher on the destination. Model paths under `~/models` retain their layout. Update any launcher path hard-coded to the old username or Homebrew prefix. The sibling repository is optional.

### Set up local shell settings

The repository's `.zshrc` contains the shared prompt and loads optional local settings. The machine-specific aliases and paths live at `~/.zshrc.local` on the existing Mac. Keep that file outside the checkout and transfer it privately.

If you already have `~/.zshrc` on the new Mac, keep it and add this line to load the shared configuration. Adjust the path if you put the checkout elsewhere.

```zsh
source "$HOME/code/dotfiles/.zshrc"
```

If you have no `~/.zshrc`, link the shared file from your checkout instead:

```bash
ln -s "$HOME/code/dotfiles/.zshrc" "$HOME/.zshrc"
```

Place your private shell settings at `~/.zshrc.local` and open a new terminal. The shared configuration also loads `~/.local/bin/env` when readable. This file can be created by your local tool installer.

### Keep private setup files separate

On the existing Mac, the reviewed setup files are in `~/mac-setup-reviewed`. Transfer only the private `Brewfile` and `models.tsv` there on the new Mac if you want to use those manifests. Set `MAC_SETUP_MANIFEST_DIR="$HOME/mac-setup-reviewed"` with `export` as shown above. Keep `inventory.tsv` and `review.txt` in your private backup. The setup commands only read the two manifests.

### Maintain the reviewed lists


- Add or remove individual `brew "formula"`, `cask "name"`, `tap "owner/repo"`, or `mas "App Name", id: 123` declarations in `Brewfile`. For unsupported software, use a `# manual: ...` line with reviewed instructions. Bundle installs missing dependencies with upgrades and cleanup disabled. For App Store entries, install `mas` and sign in to the App Store with an account that can acquire the selected app. If Bundle cannot install the app, install it manually and rerun inventory.
- Keep the header in `models.tsv`. Separate columns with tabs. Rows are `core` or `optional`. Use `hf` with a verified repository ID, full immutable commit SHA, and exact repository-relative filename. Use `copy` with `-` for the repo and revision when you have a local file and its upstream provenance is uncertain. Add every required companion file as its own row.
- Rerun `./mac-setup preview all` after changing a list and `./mac-setup inventory` after installing. Keep private manifests and raw inventory outside the checkout. Before committing manifest changes, stage only the reviewed shareable files and run `./mac-setup check-shareable /path/to/owner-approved-shareable-files`.

A fresh-Mac check passes when selected items appear in inventory or each unresolved item has a manual action. Fresh-Mac verification is pending. These commands cover software and local models. Dotfile installation and macOS preferences are outside this workflow.

## Feedback

Suggestions/improvements
[welcome](https://github.com/mathiasbynens/dotfiles/issues)!

## Author

| [![twitter/mathias](http://gravatar.com/avatar/24e08a9ea84deb17ae121074d0f17125?s=70)](http://twitter.com/mathias "Follow @mathias on Twitter") |
|---|
| [Mathias Bynens](https://mathiasbynens.be/) |

## Thanks to…

* @ptb and [his _macOS Setup_ repository](https://github.com/ptb/mac-setup)
* [Ben Alman](http://benalman.com/) and his [dotfiles repository](https://github.com/cowboy/dotfiles)
* [Cătălin Mariș](https://github.com/alrra) and his [dotfiles repository](https://github.com/alrra/dotfiles)
* [Gianni Chiappetta](https://butt.zone/) for sharing his [amazing collection of dotfiles](https://github.com/gf3/dotfiles)
* [Jan Moesen](http://jan.moesen.nu/) and his [ancient `.bash_profile`](https://gist.github.com/1156154) + [shiny _tilde_ repository](https://github.com/janmoesen/tilde)
* Lauri ‘Lri’ Ranta for sharing [loads of hidden preferences](https://web.archive.org/web/20161104144204/http://osxnotes.net/defaults.html)
* [Matijs Brinkhuis](https://matijs.brinkhu.is/) and his [dotfiles repository](https://github.com/matijs/dotfiles)
* [Nicolas Gallagher](http://nicolasgallagher.com/) and his [dotfiles repository](https://github.com/necolas/dotfiles)
* [Sindre Sorhus](https://sindresorhus.com/)
* [Tom Ryder](https://sanctum.geek.nz/) and his [dotfiles repository](https://sanctum.geek.nz/cgit/dotfiles.git/about)
* [Kevin Suttle](http://kevinsuttle.com/) and his [dotfiles repository](https://github.com/kevinSuttle/dotfiles) and [macOS-Defaults project](https://github.com/kevinSuttle/macOS-Defaults), which aims to provide better documentation for [`~/.macos`](https://mths.be/macos)
* [Haralan Dobrev](https://hkdobrev.com/)
* Anyone who [contributed a patch](https://github.com/mathiasbynens/dotfiles/contributors) or [made a helpful suggestion](https://github.com/mathiasbynens/dotfiles/issues)
