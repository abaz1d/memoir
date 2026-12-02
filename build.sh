#!/bin/bash
# Build Memoir.app  ->  ./build.sh          (build saja)
#                       ./build.sh run      (build lalu jalankan)
#                       ./build.sh release  (paket ad-hoc Memoir.dmg berisi app, ekstensi & panduan)
set -euo pipefail
cd "$(dirname "$0")"

MODE="${1:-}"
swift build -c release
BIN_DIR="$(swift build -c release --show-bin-path)"
BIN="$BIN_DIR/Memoir"
FW="$BIN_DIR/whisper.framework"
[[ -d "$FW" ]] || FW=".build/artifacts/memoir/whisper/whisper.xcframework/macos-arm64_x86_64/whisper.framework"
APP="build/Memoir.app"

pkill -x Memoir 2>/dev/null || true
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources" "$APP/Contents/Frameworks"
cp "$BIN" "$APP/Contents/MacOS/Memoir"
ditto "$FW" "$APP/Contents/Frameworks/whisper.framework"
cp Resources/Info.plist "$APP/Contents/Info.plist"
cp Resources/AppIcon.icns "$APP/Contents/Resources/AppIcon.icns"
cp Resources/StatusIcon.png "$APP/Contents/Resources/StatusIcon.png"
ditto ChromeExtension "$APP/Contents/Resources/ChromeExtension"
find "$APP/Contents/Resources/ChromeExtension" -name '.DS_Store' -delete
chmod -R a+rX "$APP/Contents/Resources/ChromeExtension"

# Pakai sertifikat Apple (Developer ID / Apple Development) bila tersedia supaya izin
# Screen Recording/Mic tetap bertahan antar build di TCC macOS; fallback ke sertifikat lokal.
ensure_identity() {
  local apple_id
  apple_id="$(security find-identity -v -p codesigning 2>/dev/null | sed -nE 's/.*"((Developer ID Application|Apple Development):[^"]*)".*/\1/p' | head -n 1)"
  if [[ -n "$apple_id" ]]; then
    echo "$apple_id"; return
  fi
  local name="Memoir Dev"
  if security find-identity -v -p codesigning 2>/dev/null | grep -q "\"$name\""; then
    echo "$name"; return
  fi
  echo "Membuat sertifikat code-signing lokal '$name' (sekali saja)..." >&2
  local tmp; tmp="$(mktemp -d)"
  cat > "$tmp/o.cnf" <<CNF
[req]
distinguished_name=dn
x509_extensions=ext
prompt=no
[dn]
CN=$name
[ext]
keyUsage=critical,digitalSignature
extendedKeyUsage=critical,codeSigning
CNF
  /usr/bin/openssl req -x509 -newkey rsa:2048 -nodes -days 3650 -config "$tmp/o.cnf" \
    -keyout "$tmp/k.pem" -out "$tmp/c.pem" >/dev/null 2>&1
  /usr/bin/openssl pkcs12 -export -inkey "$tmp/k.pem" -in "$tmp/c.pem" \
    -out "$tmp/m.p12" -passout pass:memoir >/dev/null 2>&1
  security import "$tmp/m.p12" -k "$HOME/Library/Keychains/login.keychain-db" \
    -P memoir -T /usr/bin/codesign >/dev/null
  security add-trusted-cert -r trustRoot -p codeSign \
    -k "$HOME/Library/Keychains/login.keychain-db" "$tmp/c.pem" >/dev/null 2>&1 || true
  rm -rf "$tmp"
  echo "$name"
}

if [[ "$MODE" == "release" ]]; then
  SIGN_ID="${MEMOIR_SIGN_ID:--}"
else
  SIGN_ID="${MEMOIR_SIGN_ID:-$(ensure_identity || echo -)}"
fi
echo "Sign dengan: $SIGN_ID"
sign_bundle() {
  local id="$1"
  codesign --force --sign "$id" "$APP/Contents/Frameworks/whisper.framework" &&
  codesign --force --sign "$id" "$APP"
}
sign_bundle "$SIGN_ID" || {
  echo "Sign dengan '$SIGN_ID' gagal, pakai ad-hoc." >&2
  sign_bundle -
}

echo "OK -> $APP"
if [[ "$MODE" == "run" ]]; then
  open "$APP"
elif [[ "$MODE" == "release" ]]; then
  STAGE="$(mktemp -d)"
  trap 'rm -rf "$STAGE"' EXIT
  ditto "$APP" "$STAGE/Memoir.app"
  ln -s /Applications "$STAGE/Applications"
  cat > "$STAGE/Cara Buka (Open Anyway).txt" <<'TXT'
MEMOIR — CARA BUKA PERTAMA KALI (macOS 14+)
===========================================

1. Seret "Memoir.app" ke folder "Applications".
2. Buka "Memoir.app" dari Applications.
3. Jika macOS menampilkan peringatan ("Apple cannot check it for malicious software"
   / "unidentified developer"), klik Done/Cancel lalu:
   - Buka: System Settings -> Privacy & Security
   - Gulir ke bagian Security, klik "Open Anyway" di sebelah Memoir -> "Open".
   (Atau jalankan sekali di Terminal: xattr -cr /Applications/Memoir.app)
4. Setelah terbuka, Setup Wizard di dalam aplikasi akan memandu izin macOS dan
   pemasangan ekstensi Chrome langkah demi langkah.
TXT
  rm -f build/Memoir.dmg build/Memoir-ChromeExtension.zip
  hdiutil create -volname "Memoir" -srcfolder "$STAGE" -ov -format UDZO build/Memoir.dmg >/dev/null
  echo "OK -> build/Memoir.dmg"
fi
