# Memoir Bridge (ekstensi Chrome)

Penghubung antara Chrome dan aplikasi Memoir. Semua pilihan tetap di notch Memoir;
ekstensi ini hanya:

- mengirim daftar tab yang terbuka ke Memoir,
- menampilkan konfirmasi **"Rekam tab ini?"** saat Anda memilih tab di Memoir,
- merekam tab itu dan mengirim hasilnya ke Memoir (disimpan di `~/Movies/Memoir`).

Tab tetap terekam walau Anda pindah tab, pindah aplikasi, atau jendela Chrome tertutup jendela lain.

## Pasang (sekali saja)

1. Jalankan Memoir sekali (buka `Memoir.app` atau `./build.sh run`). Memoir mendaftarkan dirinya ke Chrome secara otomatis.
2. Jika menginstal dari `Memoir.dmg`, salin dulu folder `ChromeExtension` ke folder permanen (misalnya `Documents`) agar tidak hilang saat DMG di-eject.
3. Buka `chrome://extensions`, nyalakan **Developer mode**.
4. **Load unpacked** → pilih folder `ChromeExtension` tersebut.
5. Pin ikon Memoir (lingkaran merah) di toolbar.

Dalam ±30 detik ikon tidak lagi menampilkan tanda **!** abu-abu, artinya sudah tersambung.
Kalau ingin langsung, klik tombol muat ulang (↻) ekstensi di `chrome://extensions`.

ID ekstensi selalu `neplfdlhkfgdbfpplbainciicpfecejh` (dikunci oleh `key` di manifest).
Memoir hanya menerima sambungan dari ID ini.

## Pakai

1. Arahkan kursor ke notch → tab **Meeting** → buka panah di samping Chrome → pilih tab → **Mulai Rekam**.
2. Chrome maju ke depan, tab itu diaktifkan, dan popup **"Rekam tab ini?"** muncul di ikon Memoir.
3. Klik **Rekam**. Notch mulai menghitung waktu.
4. Berhenti dari notch (**Stop & Simpan**) atau dari popup ekstensi.

Kalau popup bilang **"Satu klik lagi"**: Chrome minta izin langsung dari Anda. Klik ikon Memoir
di toolbar, lalu **Rekam**. (Aturan Chrome: perekaman tab harus dimulai dari klik pada ekstensi.)

## Arti badge di ikon

| Badge | Arti |
| --- | --- |
| `!` abu-abu | Aplikasi Memoir belum terhubung |
| `?` oranye | Ada permintaan rekam, menunggu konfirmasi Anda |
| `REC` merah | Sedang merekam |

## Hasil

- MP4 + mic Anda → digabung jadi satu `Memoir <tanggal jam>.mp4`.
- Kalau Chrome merekam dalam WebM, atau penggabungan gagal, hasilnya dua file berdampingan:
  `Memoir <tanggal jam>.webm` (tab) dan `Memoir <tanggal jam> (mic).m4a`.
  QuickTime tidak bisa membuka WebM; pakai Chrome, VLC, atau IINA.

## Kalau tidak tersambung

- Pastikan Memoir sedang jalan.
- Cek file `~/Library/Application Support/Google/Chrome/NativeMessagingHosts/local.memoir.bridge.json` ada.
- Log ekstensi: `chrome://extensions` → Memoir Bridge → **service worker** → Console.

## Struktur

| File | Isi |
| --- | --- |
| `manifest.json` | Izin: `tabCapture`, `offscreen`, `nativeMessaging`, `tabs`, `activeTab`, `alarms` |
| `background.js` | Sambungan ke Memoir, daftar tab, alur konfirmasi, badge |
| `popup.html/.css/.js` | Konfirmasi "Rekam tab ini?" |
| `offscreen.html/.js` | `MediaRecorder` yang merekam tab dan mengirim potongan per detik |
