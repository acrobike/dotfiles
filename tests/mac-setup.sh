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
  'list --formula') echo demo ;;
  'list --cask') echo demo-app ;;
  --cellar) echo /test/Cellar ;;
  --caskroom) echo /test/Caskroom ;;
  bundle*) touch "$HOME/../installs"; exit 2 ;;
  *) exit 2 ;;
esac
FAKE
chmod +x "$fixture/bin/brew"

inventory() {
  before=$(find "$HOME" "$MAC_SETUP_MANIFEST_DIR" -type f -exec cksum {} + | sort)
  ./mac-setup inventory > "$fixture/inventory"
  grep -Fq '/test/Cellar/demo' "$fixture/inventory"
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

case "${1:-all}" in
  inventory) inventory ;;
  manifests) manifests ;;
  all) inventory; manifests ;;
  *) exit 2 ;;
esac
