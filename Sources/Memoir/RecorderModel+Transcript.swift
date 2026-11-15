import AppKit

extension RecorderModel {
    // MARK: - Transkrip (ucapan -> teks, bahasa Indonesia)
    //
    // Antrean asinkron: paling banyak `maxTranscripts` berjalan bersamaan, sisanya menunggu giliran.
    // Pekerjaannya sendiri berjalan di luar main thread dengan prioritas rendah (lihat `SpeechEngine`),
    // jadi notch dan perekaman tidak ikut berat. Main thread hanya menerima kemajuan tiap ±1%.

    /// Tombol transkrip di kartu rekaman: buat, batalkan, coba lagi, atau buka hasilnya.
    func transcriptTapped(_ file: RecordingFile) {
        if let job = transcriptJobs[file.url] {
            if job.isFailed { startTranscript(file.url) } else { cancelTranscript(file.url) }
        } else if file.hasTranscript {
            detailTab = .transkrip
            openedRecording = file
        } else {
            startTranscript(file.url)
        }
    }

    func startTranscript(_ url: URL) {
        // Sudah antre atau sedang berjalan.
        if let job = transcriptJobs[url], !job.isFailed { return }
        guard Self.isPlayable(url) else {
            message = "Format \(url.pathExtension.uppercased()) belum bisa ditranskrip."
            return
        }
        transcriptJobs[url] = .queued
        transcriptQueue.append(url)
        pumpTranscripts()
    }

    func cancelTranscript(_ url: URL) {
        transcriptQueue.removeAll { $0 == url }
        transcriptJobs[url] = nil
        // Slotnya baru kosong setelah task benar-benar berhenti (lihat finishTranscript).
        transcriptTasks[url]?.cancel()
    }

    /// Mulai pekerjaan berikutnya selama masih ada slot kosong.
    private func pumpTranscripts() {
        while transcriptTasks.count < transcriptLimit,
              // Lewati file yang task lamanya (baru dibatalkan) belum selesai berhenti.
              let index = transcriptQueue.firstIndex(where: { transcriptTasks[$0] == nil }) {
            runTranscript(transcriptQueue.remove(at: index))
        }
    }

    private func runTranscript(_ url: URL) {
        transcriptJobs[url] = .preparing
        transcriptTasks[url] = Task.detached(priority: .utility) { [weak self] in
            var transcript: Transcript?
            var failure: String?
            var busy = false
            do {
                transcript = try await SpeechEngine.transcribe(url) { [weak self] progress in
                    Task { @MainActor [weak self] in self?.transcriptProgress(url, progress) }
                }
            } catch {
                failure = SpeechEngine.describe(error)
                busy = SpeechEngine.isBusy(error)
            }
            let cancelled = Task.isCancelled
            await self?.finishTranscript(url, transcript: transcript, failure: failure,
                                         busy: busy, cancelled: cancelled)
        }
    }

    private func transcriptProgress(_ url: URL, _ progress: Double) {
        guard transcriptTasks[url] != nil, let job = transcriptJobs[url] else { return }
        switch job {
        case .preparing:
            transcriptJobs[url] = .running(progress)
        case .running(let old) where progress > old:
            transcriptJobs[url] = .running(progress)
        default:
            break
        }
    }

    private func finishTranscript(_ url: URL, transcript: Transcript?, failure: String?,
                                  busy: Bool, cancelled: Bool) {
        transcriptTasks[url] = nil
        defer { pumpTranscripts() }
        // Dibatalkan pengguna: statusnya sudah dibersihkan (atau sudah diantrekan ulang).
        guard !cancelled else { return }

        let name = url.lastPathComponent
        if let transcript {
            transcriptJobs[url] = nil
            // Rekamannya bisa saja sudah dihapus selagi diproses.
            guard FileManager.default.fileExists(atPath: url.path) else { return }
            TranscriptStore.save(transcript, for: url)
            if let index = library.firstIndex(where: { $0.url == url }) { library[index].hasTranscript = true }
            if openedRecording?.url == url { detailTranscript = transcript }
            message = transcript.segments.isEmpty
                ? "Transkrip kosong: tidak ada ucapan yang dikenali di \(name)."
                : "Transkrip selesai: \(name)"
        } else if busy, !transcriptTasks.isEmpty {
            // macOS menolak sesi kedua: mulai sekarang kerjakan satu per satu, yang ini antre lagi.
            transcriptLimit = 1
            transcriptJobs[url] = .queued
            transcriptQueue.insert(url, at: 0)
        } else {
            transcriptJobs[url] = .failed(failure ?? "Transkrip gagal.")
            message = "Transkrip gagal: \(name)"
        }
    }

    // MARK: - Transkrip di detail rekaman

    /// Lompat ke detik tertentu lalu putar (klik satu baris transkrip).
    func playDetail(from seconds: Double) {
        seekDetail(to: seconds)
        detailPlayer?.play()
        detailPlaying = detailPlayer != nil
    }

    func copyTranscript() {
        guard let transcript = detailTranscript else { return }
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(transcript.plainText, forType: .string)
        message = "Transkrip disalin."
    }

    /// Simpan sebagai .txt di sebelah rekamannya, lalu tampilkan di Finder.
    func exportTranscript(_ file: RecordingFile) {
        guard let transcript = detailTranscript else { return }
        let dest = file.url.deletingPathExtension().appendingPathExtension("txt")
        do {
            try transcript.plainText.write(to: dest, atomically: true, encoding: .utf8)
            message = "Tersimpan: \(dest.lastPathComponent)"
            NSWorkspace.shared.activateFileViewerSelecting([dest])
        } catch {
            message = "Gagal menyimpan transkrip: \(error.localizedDescription)"
        }
    }
}
