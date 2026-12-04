#!/bin/sh
# build/Apus.app を /Applications に入れ、端末から `apus .` で開けるようにする
set -eu
cd "$(dirname "$0")/.."
[ -d build/Apus.app ] || scripts/bundle.sh
rm -rf /Applications/Apus.app
cp -R build/Apus.app /Applications/Apus.app
BIN_DIR="${APUS_BIN_DIR:-$HOME/.local/bin}"
mkdir -p "$BIN_DIR"
cat > "$BIN_DIR/apus" <<'SH'
#!/bin/sh
# apus [フォルダかファイル]  — Apus で開く
target="${1:-.}"
exec open -a Apus "$(cd "$(dirname "$target")" && pwd)/$(basename "$target")"
SH
chmod +x "$BIN_DIR/apus"
echo "Installed /Applications/Apus.app and $BIN_DIR/apus"
