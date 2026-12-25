#!/bin/bash
# Build lalu pasang Memoir terbaru: aplikasi ke /Applications, ekstensi ke folder yang dipakai Chrome.
cd "$(dirname "$0")" || exit 1
mkdir -p build
echo "Build..."
if ! ./build.sh > build/hasil-build.txt 2>&1; then
  echo "Build gagal. Bilang saja ke Claude: gagal"
  exit 1
fi
rm -rf /Applications/Memoir.app && ditto build/Memoir.app /Applications/Memoir.app || { echo "Gagal menyalin ke Applications."; exit 1; }

EXT="$(defaults read local.memoir.app memoir.extensionDir 2>/dev/null)"
[ -n "$EXT" ] || EXT="$HOME/Documents/Memoir/ChromeExtension"
if [ "$(basename "$EXT")" = "ChromeExtension" ] && [ -f "$EXT/manifest.json" ]; then
  ditto ChromeExtension "$EXT" && echo "Ekstensi diperbarui di: $EXT"
fi

open /Applications/Memoir.app
open -a "Google Chrome" "chrome://extensions" 2>/dev/null
echo "Selesai. Terakhir: di halaman ekstensi Chrome, klik ikon muat ulang pada Memoir Bridge."
