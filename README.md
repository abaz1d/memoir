# Memoir

Perekam meeting untuk macOS yang hidup di notch MacBook. Arahkan kursor ke notch untuk membuka menunya.

## Fitur

- **Meeting**: pilih sumber yang direkam, lalu video + suaranya + mic Anda jadi satu `.mp4`:
  - **Layar penuh**: satu layar utuh (panel Memoir tidak ikut terekam).
  - **Aplikasi**: semua jendela satu aplikasi.
  - **Jendela**: buka panah di samping aplikasi, pilih satu jendela.
  - **Tab browser**: buka panah di samping Chrome (atau Edge/Brave/Arc), pilih satu tab.
    Butuh ekstensi di folder [`ChromeExtension`](ChromeExtension/README.md). Tab tetap terekam
    walau Anda pindah tab atau aplikasi.
- **Audio Mac**: hanya audio internal Mac (tanpa mic, tanpa video) ke `.m4a`.
- **Voice Memo**: satu atau beberapa mic ke `.m4a` (gabung / terpisah / keduanya), dengan jeda.
- **Mute / unmute mic** kapan pun selama merekam.
- Indikator merah + durasi + gelombang suara di samping notch selama merekam.
- **Transkrip** (ucapan jadi teks, bahasa Indonesia): tombol gelembung teks di kartu rekaman.
  Diproses di Mac ini oleh model bawaan macOS (butuh macOS 26+), berjalan di latar belakang,
  paling banyak 2 sekaligus dan sisanya antre. Hasilnya bisa dibaca sambil memutar rekaman
  (klik satu baris untuk lompat), disalin, atau disimpan sebagai `.txt`.

Hasil rekaman ada di `~/Movies/Memoir`.

## Build

Butuh macOS 13+ dan Xcode (atau Command Line Tools).

```bash
./build.sh run
```

Saat pertama dipakai, izinkan **Microphone** dan **Screen & System Audio Recording**
(System Settings → Privacy & Security), lalu buka ulang Memoir.

Untuk rekam tab browser, pasang juga ekstensinya: lihat [`ChromeExtension/README.md`](ChromeExtension/README.md).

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
