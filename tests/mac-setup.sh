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

case "${1:-all}" in
  inventory|all) inventory ;;
  *) exit 2 ;;
esac
