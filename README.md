# Memoir

Perekam meeting untuk macOS yang hidup di notch MacBook. Arahkan kursor ke notch untuk membuka menunya.

## Fitur

- **Meeting**: pilih sumber yang direkam, lalu video + suaranya + mic Anda jadi satu `.mp4`:
  - **Layar penuh**: satu layar utuh (panel Memoir tidak ikut terekam).
  - **Aplikasi**: semua jendela satu aplikasi.
  - **Jendela**: buka panah di samping aplikasi, pilih satu jendela.
  - **Tab browser** *(opsional)*: buka panah di samping Chrome (atau Edge/Brave/Arc), pilih satu tab.
    Butuh ekstensi di folder [`ChromeExtension`](ChromeExtension/README.md). Tab tetap terekam
    walau Anda pindah tab atau aplikasi. Semua mode lain tetap berjalan tanpa ekstensi.
- **Audio Mac**: hanya audio internal Mac (tanpa mic, tanpa video) ke `.m4a`.
- **Voice Memo**: satu atau beberapa mic ke `.m4a` (gabung / terpisah / keduanya), dengan jeda.
- **Cermin**: pratinjau kamera depan cepat dari notch sebelum masuk meeting (tidak direkam).
- **Penanda momen (Marker)**: tandai detik penting selama merekam untuk melompat cepat saat memutar ulang.
- **Mute / unmute mic** kapan pun selama merekam.
- Indikator merah + durasi + gelombang suara di samping notch selama merekam.
- **Transkrip offline** (berbasis `whisper.cpp`, model `whisper-large-v3-turbo-q8_0`, bahasa Indonesia + kosakata khusus):
  tombol gelembung teks di kartu rekaman. Model diunduh otomatis sekali saat pertama dipakai, berjalan di Mac ini,
  maksimal 2 antrean bersamaan. Hasilnya bisa dibaca sambil memutar rekaman (klik satu baris untuk lompat),
  disalin, atau diekspor sebagai `.txt`, `.srt`, maupun `.vtt`.

Hasil rekaman ada di `~/Movies/Memoir`.

## Instalasi

Butuh **macOS 14.0+**.

### Dari GitHub Releases (tanpa Xcode)

1. Unduh **`Memoir.dmg`** dari halaman **Releases**, buka, lalu seret **Memoir.app** ke folder **Applications**.
2. Karena aplikasi ini open-source dan belum di-notarize Apple Developer berbayar, saat pertama dibuka macOS akan menampilkan peringatan keamanan (*"Apple cannot check it for malicious software"* / *"unidentified developer"*):
   - Buka **System Settings → Privacy & Security**, gulir ke bagian **Security**, lalu klik **Open Anyway** di sebelah Memoir, kemudian konfirmasi **Open**.
   - Atau lewat Terminal (sekali saja):
     ```bash
     xattr -cr /Applications/Memoir.app
     ```
3. Setelah terbuka, **Setup Wizard** di dalam aplikasi akan langsung memandu Anda langkah demi langkah:
   - Memberikan izin **Screen & System Audio Recording**, **Microphone**, dan **Camera** (opsional).
   - Menentukan folder penyimpanan `ChromeExtension` (default di `~/Documents/Memoir/ChromeExtension`, bisa diganti) lalu memandu **Developer mode → Load unpacked** di Chrome secara interaktif — atau bisa klik **Lewati (Skip)** bila tidak butuh rekam 1 tab browser.

### Build dari Source

Butuh macOS 14+ dan Xcode (atau Command Line Tools):

```bash
./build.sh run
```

Untuk membuat paket rilis **`build/Memoir.dmg`** siap upload ke GitHub Releases:

```bash
./build.sh release
```

Untuk menjalankan unit test:

```bash
swift test
```

## Cara kerja rekam tab

```
Notch Memoir ──pilih tab──▶ Memoir ──socket lokal──▶ memoir-bridge ──native messaging──▶ Ekstensi
                                                                                         │
~/Movies/Memoir ◀── gabung dengan mic ◀── potongan rekaman per detik ◀──────────────────┘
```

- Saat Memoir jalan, ia menyalin dirinya ke `~/Library/Application Support/Memoir/memoir-bridge`
  dan mendaftarkannya sebagai native messaging host di setiap browser Chromium yang terpasang.
- Chrome menjalankan `memoir-bridge` saat ekstensi aktif. Program itu hanya meneruskan pesan ke
  Memoir lewat `~/Library/Application Support/Memoir/bridge.sock`.
- Saat Anda memilih tab dan menekan **Mulai Rekam**, Chrome menampilkan konfirmasi
  **"Rekam tab ini?"**. Konfirmasi ini wajib: Chrome tidak mengizinkan aplikasi lain memulai
  perekaman tab tanpa klik dari Anda di ekstensi.

## Catatan

- Mode **Jendela** merekam jendela, bukan tab: kalau Anda berganti tab di jendela itu, tab yang tampil
  ikut terekam. Untuk mengunci satu tab, pilih tabnya (butuh ekstensi).
- Jangan minimize jendela yang direkam (ke Dock), isinya berhenti diperbarui. Menutupinya dengan
  jendela lain atau pindah Space tidak masalah.
- Keluar lewat ikon Memoir di menu bar.

## Struktur

| File | Isi |
| --- | --- |
| `Main.swift` | Entry point, menu bar item, mode relay untuk Chrome |
| `Bridge.swift` | Sambungan ke ekstensi Chrome: socket lokal, relay, pendaftaran native host |
| `NotchController.swift` | Panel di notch + deteksi hover |
| `NotchView.swift` | UI SwiftUI (pemilih sumber, mic, status rekam) |
| `RecorderModel.swift` | State dan alur rekam (termasuk alur rekam tab) |
| `CaptureEngine.swift` | ScreenCaptureKit + mic + penulisan file |
| `PostProcessor.swift` | Mix audio + mic, bungkus ke `.mp4`, gabung rekaman tab |
| `Transcriber.swift` | Transkrip: data + penyimpanan, penyusun baris, mesin Apple Speech (`SpeechEngine`) |
| `RecorderModel+Transcript.swift` | Antrean transkrip (maks. 2 bersamaan), salin & simpan `.txt` |
| `AudioDevices.swift` | Daftar mikrofon dari Core Audio |
| `ChromeExtension/` | Ekstensi Memoir Bridge |
