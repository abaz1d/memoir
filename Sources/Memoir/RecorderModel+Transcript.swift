import AppKit

extension RecorderModel {
    // MARK: - Transkrip (ucapan -> teks, bahasa Indonesia)
    //
    // Antrean asinkron: paling banyak `maxTranscripts` berjalan bersamaan, sisanya menunggu giliran.
    // Pekerjaannya sendiri berjalan di luar main thread dengan prioritas rendah (lihat `WhisperEngine`),
    // jadi notch dan perekaman tidak ikut berat. Main thread hanya menerima pembaruan tahap/persen.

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
            message = L10n.transcriptUnsupportedMessage(url.pathExtension.uppercased())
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
            var cancelled = false
            do {
                transcript = try await WhisperEngine.transcribe(url) { [weak self] stage in
                    Task { @MainActor [weak self] in self?.transcriptProgress(url, stage) }
                }
            } catch is CancellationError {
                cancelled = true
            } catch {
                cancelled = Task.isCancelled
                if !cancelled { failure = WhisperEngine.describe(error) }
            }
            await self?.finishTranscript(url, transcript: transcript, failure: failure,
                                         cancelled: cancelled || Task.isCancelled)
        }
    }

    private func transcriptProgress(_ url: URL, _ stage: TranscriptStage) {
        guard transcriptTasks[url] != nil, let job = transcriptJobs[url] else { return }
        switch (job, stage) {
        case (_, .downloading(let progress)):
            if case .downloading(let old) = job, progress <= old { break }
            transcriptJobs[url] = .downloading(progress)
        case (.downloading, .preparing), (.queued, .preparing):
            transcriptJobs[url] = .preparing
        case (.preparing, .running(let progress)), (.downloading, .running(let progress)):
            transcriptJobs[url] = .running(progress)
        case (.running(let old), .running(let progress)) where progress > old:
            transcriptJobs[url] = .running(progress)
        default:
            break
        }
    }

    private func finishTranscript(_ url: URL, transcript: Transcript?, failure: String?, cancelled: Bool) {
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
                ? L10n.transcriptEmptyResultMessage(name)
                : L10n.transcriptDoneMessage(name)
        } else {
            transcriptJobs[url] = .failed(failure ?? L10n.transcriptFailedGeneric)
            message = L10n.transcriptFailedMessage(name)
        }
    }

    // MARK: - Cari di isi transkrip

    /// Dipanggil tiap `librarySearch` berubah: cari teks di transkrip semua rekaman (di luar main thread,
    /// ditunda sebentar supaya tidak jalan di tiap ketukan huruf).
    func scheduleTranscriptSearch() {
        transcriptSearchTask?.cancel()
        let query = librarySearch.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !query.isEmpty else {
            if !transcriptHits.isEmpty { transcriptHits = [] }
            return
        }
        transcriptSearchTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 250_000_000)
            guard let self, !Task.isCancelled else { return }
            let urls = self.library.filter(\.hasTranscript).map(\.url)
            let hits = await Task.detached(priority: .utility) { () -> Set<URL> in
                var found = Set<URL>()
                for url in urls {
                    if Task.isCancelled { break }
                    guard let transcript = TranscriptStore.load(for: url) else { continue }
                    if transcript.segments.contains(where: {
                        $0.text.range(of: query, options: [.caseInsensitive, .diacriticInsensitive]) != nil
                    }) { found.insert(url) }
                }
                return found
            }.value
            guard !Task.isCancelled else { return }
            self.transcriptHits = hits
        }
    }

    // MARK: - Transkrip di detail rekaman

    /// Lompat ke detik tertentu lalu putar (klik satu baris transkrip).
    func playDetail(from seconds: Double) {
        seekDetail(to: seconds)
        detailPlayer?.playImmediately(atRate: detailRate)
        detailPlaying = detailPlayer != nil
    }

    func copyTranscript() {
        guard let transcript = detailTranscript else { return }
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(transcript.plainText, forType: .string)
        message = L10n.transcriptCopiedMessage
    }

    /// Simpan sebagai .txt / .srt / .vtt di sebelah rekamannya, lalu tampilkan di Finder.
    func exportTranscript(_ file: RecordingFile, format: TranscriptFormat = .txt) {
        guard let transcript = detailTranscript else { return }
        let dest = file.url.deletingPathExtension().appendingPathExtension(format.rawValue)
        do {
            try transcript.text(as: format).write(to: dest, atomically: true, encoding: .utf8)
            message = L10n.savedSingleMessage(dest.lastPathComponent)
            NSWorkspace.shared.activateFileViewerSelecting([dest])
        } catch {
            message = L10n.transcriptSaveFailedMessage(error.localizedDescription)
        }
    }
}
