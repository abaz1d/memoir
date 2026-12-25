#!/bin/bash
# Build, jalankan, lalu catat pemakaian CPU & memori Memoir selama 4 menit.
# Hasil: build/hasil-cek.txt
cd "$(dirname "$0")" || exit 1
mkdir -p build
OUT="build/hasil-cek.txt"
date > "$OUT"
ls -ld /Applications/Memoir.app >> "$OUT" 2>&1

echo "1/2  Build dan buka Memoir..."
if ! ./build.sh run > build/hasil-build.txt 2>&1; then
  echo "BUILD GAGAL" >> "$OUT"
  echo "Build gagal. Bilang saja ke Claude: gagal"
  exit 1
fi
sleep 6
PID="$(pgrep -x Memoir | head -n 1)"
if [ -z "$PID" ]; then
  echo "MEMOIR TIDAK JALAN" >> "$OUT"
  echo "Memoir tidak terbuka. Bilang saja ke Claude: gagal"
  exit 1
fi
ps -o comm= -p "$PID" >> "$OUT"

echo "2/2  Sekarang rekam satu tab Chrome. Biarkan sampai skrip ini selesai (4 menit)."
echo "detik cpu idlew power memori" >> "$OUT"
START=$SECONDS
while [ $((SECONDS - START)) -lt 240 ]; do
  if ! kill -0 "$PID" 2>/dev/null; then echo "MEMOIR TERTUTUP" >> "$OUT"; break; fi
  STAT="$(top -l 2 -s 1 -pid "$PID" -stats cpu,idlew,power 2>/dev/null | tail -n 1)"
  MEM="$(footprint "$PID" 2>/dev/null | sed -n 's/.*Footprint: \([0-9.]* [KMG]*B\).*/\1/p' | head -n 1)"
  echo "$((SECONDS - START)) $STAT $MEM" >> "$OUT"
  printf '\r     %3d detik   memori %s      ' "$((SECONDS - START))" "$MEM"
  sleep 8
done
heap -s "$PID" 2>/dev/null | grep -A 12 "CLASS_NAME" >> "$OUT"
echo
echo "Selesai. Rekamannya boleh dihentikan. Bilang saja ke Claude: selesai"
