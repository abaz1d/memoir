# Memoir Bridge (ekstensi Chrome)

Penghubung antara Chrome dan aplikasi Memoir. Semua pilihan tetap di notch Memoir;
ekstensi ini hanya:

- mengirim daftar tab yang terbuka ke Memoir,
- meminta satu klik pada ikon Memoir untuk mengizinkan tab itu direkam,
- merekam tab itu dan mengirim hasilnya ke Memoir (disimpan di `~/Movies/Memoir`).

Tab tetap terekam walau Anda pindah tab, pindah aplikasi, atau jendela Chrome tertutup jendela lain.

## Pasang (sekali saja)

1. Jalankan Memoir sekali (buka `Memoir.app` atau `./build.sh run`). Memoir mendaftarkan dirinya ke Chrome secara otomatis.
2. Jika menginstal dari `Memoir.dmg`, salin dulu folder `ChromeExtension` ke folder permanen (misalnya `Documents`) agar tidak hilang saat DMG di-eject.
3. Buka `chrome://extensions`, nyalakan **Developer mode**.
4. **Load unpacked** → pilih folder `ChromeExtension` tersebut.
5. Pin ikon Memoir (gelombang suara biru ke merah muda) di toolbar: klik ikon puzzle, lalu pin **Memoir Bridge**.

Dalam ±30 detik ikon tidak lagi menampilkan tanda **!** abu-abu, artinya sudah tersambung.
Kalau ingin langsung, klik tombol muat ulang (↻) ekstensi di `chrome://extensions`.

ID ekstensi selalu `neplfdlhkfgdbfpplbainciicpfecejh` (dikunci oleh `key` di manifest).
Memoir hanya menerima sambungan dari ID ini.

## Pakai

1. Arahkan kursor ke notch → **Online** → buka Chrome → pilih tab → **Rekam**.
2. Chrome maju ke depan. Jendelanya meredup dan ikon Memoir disorot di toolbar.
3. Klik ikon itu sekali, atau tekan shortcut-nya (bawaan ⌥⇧M). Rekaman langsung mulai, tanpa popup.
4. Berhenti dari notch atau dari popup ekstensi.

Ikon belum di-pin? Memoir menyorot area tombol puzzle dulu, lalu baris **Memoir Bridge** begitu menunya terbuka.

Merekam lagi tab yang sama tidak perlu klik lagi, selama tabnya belum ditutup atau pindah ke situs lain.
Klik ini aturan Chrome: perekaman tab harus diizinkan langsung oleh Anda. Halaman bawaan browser
(`chrome://`, Chrome Web Store) tidak bisa direkam.

Shortcut bisa diganti di `chrome://extensions/shortcuts`.

## Browser yang didukung

| Browser | Rekam satu tab | Sorotan ikon |
| --- | --- | --- |
| Chrome, Edge, Brave, Chromium | Ya | Ikon, puzzle, dan baris menu |
| Arc, Vivaldi | Ya | Ikon saja; sisanya petunjuk tertulis |
| Opera | Belum didaftarkan otomatis | – |
| Safari, Firefox | Tidak (tidak punya `tabCapture`) | – |

Untuk browser yang tidak didukung, pakai mode Jendela, Aplikasi, atau Layar penuh.

## Arti ikon

| Ikon | Arti |
| --- | --- |
| Ikon tanpa badge | Terhubung ke Memoir |
| `!` abu-abu | Aplikasi Memoir belum terhubung |
| Lingkaran merah muda | Menunggu klik Anda untuk mulai merekam |
| `…` oranye | Hitung mundur berjalan |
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
| `manifest.json` | Izin: `tabCapture`, `offscreen`, `nativeMessaging`, `tabs`, `activeTab`, `scripting`, `alarms`, `storage` |
| `background.js` | Sambungan ke Memoir, daftar tab, izin rekam, ikon dan badge |
| `popup.html/.css/.js` | Status sambungan dan kontrol saat merekam |
| `annotate.js` | Corat-coret di dalam tab |
| `offscreen.html/.js` | `MediaRecorder` yang merekam tab dan mengirim potongan per detik |
