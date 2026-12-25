#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
fixture=$(mktemp -d)
trap 'rm -rf "$fixture"' EXIT
export HOME="$fixture/home"
export MAC_SETUP_MANIFEST_DIR="$fixture/manifests"
export PATH="$fixture/bin:/usr/bin:/bin"
mkdir -p "$HOME/models/subdir" "$fixture/bin" "$MAC_SETUP_MANIFEST_DIR"
printf 'fixture' > "$HOME/models/subdir/example.gguf"
printf 'companion' > "$HOME/models/subdir/config.json"
cat > "$fixture/bin/brew" <<'FAKE'
#!/bin/bash
case "$*" in
  'list --formula --full-name') printf 'demo\ndemo-dependency\n' ;;
  'list --formula --full-name --no-installed-on-request') echo demo-dependency ;;
  'list --cask --full-name') echo demo-app ;;
  --cellar) echo /test/Cellar ;;
  --caskroom) echo /test/Caskroom ;;
  bundle\ check\ --no-upgrade\ --file=*)
    test -f "$HOME/../packages-installed" ;;
  bundle\ install\ --no-upgrade\ --file=*)
    test "$HOMEBREW_NO_AUTO_UPDATE" = 1 && test "$HOMEBREW_NO_INSTALL_CLEANUP" = 1 || exit 3
    echo install >> "$HOME/../installs"
    touch "$HOME/../packages-installed" ;;
  *) exit 2 ;;
esac
FAKE
chmod +x "$fixture/bin/brew"

inventory() {
  cat > "$fixture/bin/hf" <<'FAKE'
#!/bin/bash
test "$*" = 'cache ls --format json' || exit 1
echo '[{"id":"model/demo/cache","repo_id":"demo/cache","repo_type":"model"}]'
FAKE
  chmod +x "$fixture/bin/hf"
  export HF_HUB_CACHE="$HOME/fixture-hf-cache"
  before=$(find "$HOME" "$MAC_SETUP_MANIFEST_DIR" -type f -exec cksum {} + | sort)
  ./mac-setup inventory > "$fixture/inventory"
  grep -Fq '/test/Cellar/demo' "$fixture/inventory"
  grep -Fq "/test/Cellar/demo-dependency"$'\tunlisted (installed as a dependency)' "$fixture/inventory"
  grep -Fq "$HF_HUB_CACHE/models--demo--cache" "$fixture/inventory"
  grep -Fq '/test/Caskroom/demo-app' "$fixture/inventory"
  grep -Fq "$HOME/models/subdir/example.gguf"$'\tunlisted (source unknown)' "$fixture/inventory"
  grep -Fq "$HOME/models/subdir/config.json" "$fixture/inventory"
  grep -Fq $'mas\t-\tunavailable (adapter missing)' "$fixture/inventory"
  after=$(find "$HOME" "$MAC_SETUP_MANIFEST_DIR" -type f -exec cksum {} + | sort)
  test "$before" = "$after"
  echo 'inventory passed'
}

make_manifests() {
  cat > "$MAC_SETUP_MANIFEST_DIR/Brewfile" <<'BREW'
brew "demo"
cask "missing-app"
# manual: Review the synthetic tool's vendor setup instructions.
BREW
  printf '%s\n' \
    $'group\tsource\trepo\trevision\tfile\tdestination' \
    $'core\tcopy\t-\t-\tweights/example.gguf\tweights/example.gguf' \
    $'optional\thf\tdemo/weights\t0123456789012345678901234567890123456789\textra.gguf\tweights/extra.gguf' \
    > "$MAC_SETUP_MANIFEST_DIR/models.tsv"
}

reject() {
  local expected=$1
  shift
  if "$@" > "$fixture/rejected" 2>&1; then
    echo 'Expected failure' >&2
    exit 1
  fi
  grep -Fq "$expected" "$fixture/rejected"
}

manifests() {
  make_manifests
  ./mac-setup preview > "$fixture/core"
  grep -Fq $'formula\tdemo\tinstalled' "$fixture/core"
  grep -Fq $'cask\tmissing-app\tabsent' "$fixture/core"
  grep -Fq 'supply copy source for weights/example.gguf' "$fixture/core"
  grep -Fq 'manual' "$fixture/core"
  if grep -Fq 'extra.gguf' "$fixture/core"; then exit 1; fi
  ./mac-setup preview all > "$fixture/all"
  grep -Fq 'download demo/weights/extra.gguf' "$fixture/all"
  reject 'model group must be core or all' ./mac-setup preview unknown
  tail -1 "$MAC_SETUP_MANIFEST_DIR/models.tsv" >> "$MAC_SETUP_MANIFEST_DIR/models.tsv.tmp"
  cat "$MAC_SETUP_MANIFEST_DIR/models.tsv.tmp" >> "$MAC_SETUP_MANIFEST_DIR/models.tsv"
  reject 'duplicate model destination' ./mac-setup preview
  make_manifests
  printf '%s\n' $'optional\tcopy\t-\t-\t../unsafe\t../unsafe' >> "$MAC_SETUP_MANIFEST_DIR/models.tsv"
  reject 'invalid model entry' ./mac-setup preview
  test ! -e "$fixture/installs"

  make_manifests
  mkdir "$fixture/shareable" "$fixture/approved"
  cp mac-setup mac-setup.rb "$fixture/shareable/"
  cp "$MAC_SETUP_MANIFEST_DIR/"{Brewfile,models.tsv} "$fixture/approved/"
  cp "$fixture/approved/"{Brewfile,models.tsv} "$fixture/shareable/"
  printf '%s\n' 'brew "synthetic-unapproved"' >> "$fixture/shareable/Brewfile"
  (
    cd "$fixture/shareable"
    git init -q
    git add -- Brewfile models.tsv
    reject 'differs from the owner-approved' ./mac-setup check-shareable "$fixture/approved"
    if grep -Fq 'synthetic-unapproved' "$fixture/rejected"; then exit 1; fi
    cp "$fixture/approved/Brewfile" Brewfile
    git add -- Brewfile
    ./mac-setup check-shareable "$fixture/approved" > /dev/null
  )
  echo 'manifests passed'
}

restore() {
  make_manifests
  ./mac-setup restore packages > "$fixture/package-restore"
  ./mac-setup restore packages > "$fixture/package-repeat"
  test "$(cat "$fixture/installs")" = install
  grep -Fq 'Selected packages already installed.' "$fixture/package-repeat"
  cat > "$fixture/bin/hf" <<'FAKE'
#!/bin/bash
set -eu
test "$#" -eq 8 && test "$1" = download && test "$2" = --revision &&
  test "$3" = 0123456789012345678901234567890123456789 &&
  test "$4" = --local-dir && test "$6" = -- && test "$7" = demo/weights || exit 3
echo download >> "$HOME/../downloads"
if test -f "$HOME/../interrupt"; then
  printf partial > "$5/$8"
  exit 1
fi
if test -f "$HOME/../hold"; then
  touch "$HOME/../transfer-started"
  retries=0
  while test ! -f "$HOME/../release"; do
    sleep 0.05
    retries=$((retries + 1))
    test "$retries" -lt 200 || exit 2
  done
fi
printf complete > "$5/$8"
FAKE
  chmod +x "$fixture/bin/hf"
  mkdir -p "$fixture/copies/weights"
  printf copied > "$fixture/copies/weights/example.gguf"
  ./mac-setup preview core --copy-from "$fixture/copies" > "$fixture/copy-preview"
  grep -Fq '6 bytes' "$fixture/copy-preview"
  reject 'supply --copy-from DIRECTORY' ./mac-setup restore models core
  ./mac-setup restore models core --copy-from "$fixture/copies" > "$fixture/copied"
  test "$(cat "$HOME/models/weights/example.gguf")" = copied
  rm "$fixture/copies/weights/example.gguf"
  ./mac-setup restore models core > "$fixture/copy-repeat"
  grep -Fq 'already restored' "$fixture/copy-repeat"

  printf unknown > "$HOME/models/weights/extra.gguf"
  reject 'existing file conflicts' ./mac-setup restore models all
  test "$(cat "$HOME/models/weights/extra.gguf")" = unknown
  test ! -e "$fixture/downloads"
  rm "$HOME/models/weights/extra.gguf"
  touch "$fixture/interrupt"
  reject 'download failed' ./mac-setup restore models all
  test ! -e "$HOME/models/weights/extra.gguf"
  test "$(cat "$fixture/downloads")" = download
  rm "$fixture/interrupt"

  touch "$fixture/hold"
  ./mac-setup restore models all > "$fixture/retry" 2>&1 &
  local pid=$! retries=0
  while test ! -f "$fixture/transfer-started"; do
    sleep 0.05
    retries=$((retries + 1))
    if test "$retries" -ge 100; then
      cat "$fixture/retry" >&2
      exit 1
    fi
  done
  reject 'another model restore is active' ./mac-setup restore models all
  test ! -e "$HOME/models/weights/extra.gguf"
  touch "$fixture/release"
  wait "$pid"
  test "$(cat "$HOME/models/weights/extra.gguf")" = complete
  ./mac-setup restore models all > "$fixture/download-repeat"
  grep -Fq $'weights/extra.gguf\talready restored' "$fixture/download-repeat"
  test "$(cat "$fixture/downloads")" = $'download\ndownload'
  printf modified > "$HOME/models/weights/extra.gguf"
  reject 'existing file conflicts' ./mac-setup restore models all
  test "$(cat "$HOME/models/weights/extra.gguf")" = modified
  echo 'restore passed'
}

case "${1:-all}" in
  inventory) inventory ;;
  manifests) manifests ;;
  restore) restore ;;
  all) inventory; manifests; restore ;;
  *) exit 2 ;;
esac
