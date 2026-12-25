import AppKit
import AVFoundation

extension RecorderModel {
    // MARK: - Daftar rekaman

    func reloadLibrary() {
        let keys: [URLResourceKey] = [.contentModificationDateKey, .fileSizeKey, .isRegularFileKey]
        let urls = (try? FileManager.default.contentsOfDirectory(at: Self.recordingsDir,
                                                                 includingPropertiesForKeys: keys,
                                                                 options: [.skipsHiddenFiles])) ?? []
        let exts: Set<String> = ["m4a", "mp4", "mov", "webm", "mp3", "wav", "aac"]
        let files = urls.compactMap { url -> RecordingFile? in
            guard exts.contains(url.pathExtension.lowercased()),
                  let values = try? url.resourceValues(forKeys: Set(keys)), values.isRegularFile == true
            else { return nil }
            return RecordingFile(url: url, date: values.contentModificationDate ?? .distantPast,
                                 size: Int64(values.fileSize ?? 0), duration: nil,
                                 markerCount: MarkerStore.count(for: url),
                                 hasTranscript: TranscriptStore.exists(for: url))
        }
        .sorted { $0.date > $1.date }
        library = Array(files.prefix(100))

        // Durasi dibaca belakangan supaya daftar langsung tampil.
        let pending = library
        Task {
            for file in pending where file.url.pathExtension.lowercased() != "webm" {
                guard let time = try? await AVURLAsset(url: file.url).load(.duration), time.seconds.isFinite,
                      let index = library.firstIndex(where: { $0.url == file.url }) else { continue }
                library[index].duration = time.seconds
            }
        }
    }

    var filteredLibrary: [RecordingFile] {
        let byType: [RecordingFile]
        switch libraryFilter {
        case .semua: byType = library
        case .audio: byType = library.filter(\.isAudio)
        case .video: byType = library.filter { !$0.isAudio }
        }
        let query = librarySearch.trimmingCharacters(in: .whitespaces)
        guard !query.isEmpty else { return byType }
        return byType.filter {
            $0.url.lastPathComponent.localizedCaseInsensitiveContains(query) || transcriptHits.contains($0.url)
        }
    }

    /// Pindahkan file ke Trash (masih bisa dikembalikan dari Trash).
    func delete(_ file: RecordingFile) {
        if playingURL == file.url { stopPlayback() }
        if openedRecording?.url == file.url { openedRecording = nil }
        cancelTranscript(file.url)
        do {
            try FileManager.default.trashItem(at: file.url, resultingItemURL: nil)
            try? FileManager.default.trashItem(at: MarkerStore.url(for: file.url), resultingItemURL: nil)
            try? FileManager.default.trashItem(at: TranscriptStore.url(for: file.url), resultingItemURL: nil)
            library.removeAll { $0.url == file.url }
            lastFiles.removeAll { $0 == file.url }
            message = L10n.trashedMessage(file.url.lastPathComponent)
        } catch {
            message = L10n.deleteFailedMessage(file.url.lastPathComponent, error: error.localizedDescription)
        }
    }

    /// Audio diputar langsung di notch; video dibuka di aplikasi bawaan.
    func togglePlay(_ file: RecordingFile) {
        if playingURL == file.url { stopPlayback(); return }
        stopPlayback()
        guard file.isAudio, let audio = try? AVAudioPlayer(contentsOf: file.url) else {
            NSWorkspace.shared.open(file.url)
            return
        }
        player = audio
        audio.play()
        playingURL = file.url
        playProgress = 0
        playTimer = Timer.scheduledTimer(withTimeInterval: 0.2, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.tickPlayback() }
        }
    }

    private func tickPlayback() {
        guard let audio = player else { return }
        if !audio.isPlaying { stopPlayback(); return }
        playProgress = audio.duration > 0 ? audio.currentTime / audio.duration : 0
    }

    func stopPlayback() {
        player?.stop()
        player = nil
        playTimer?.invalidate()
        playTimer = nil
        playingURL = nil
        playProgress = 0
    }

    // MARK: - Detail rekaman: player, penanda, potong

    /// Format yang bisa diputar & dipotong AVFoundation (WebM tidak).
    static func isPlayable(_ url: URL) -> Bool {
        playableExtensions.contains(url.pathExtension.lowercased())
    }

    nonisolated static let playableExtensions: Set<String> = ["mp4", "mov", "m4a", "mp3", "wav", "aac"]

    /// Player hanya dibuat saat detail dibuka, dan dilepas saat ditutup (tidak makan RAM saat idle).
    func setupDetailPlayer() {
        if let detailObserver { detailPlayer?.removeTimeObserver(detailObserver) }
        detailObserver = nil
        detailPlayer?.pause()
        detailPlayer = nil
        detailTime = 0
        detailDuration = 0
        detailPlaying = false
        detailMuted = false
        trimming = false
        detailMarkers = []
        detailTranscript = nil

        guard let file = openedRecording else {
            detailTab = .putar
            return
        }
        stopPlayback()
        detailMarkers = MarkerStore.load(for: file.url)
        detailTranscript = TranscriptStore.load(for: file.url)
        guard Self.isPlayable(file.url) else { return }

        let player = AVPlayer(url: file.url)
        player.isMuted = detailMuted
        detailPlayer = player
        detailObserver = player.addPeriodicTimeObserver(forInterval: CMTime(value: 1, timescale: 10), queue: .main) {
            [weak self] time in
            Task { @MainActor in
                guard let self, self.detailPlayer === player else { return }
                self.detailTime = time.seconds.isFinite ? time.seconds : 0
                self.detailPlaying = player.rate != 0
            }
        }
        Task {
            guard let duration = try? await AVURLAsset(url: file.url).load(.duration), duration.seconds.isFinite,
                  self.detailPlayer === player else { return }
            self.detailDuration = duration.seconds
            self.trimStart = 0
            self.trimEnd = duration.seconds
        }
    }

    func toggleDetailPlay() {
        guard let player = detailPlayer else { return }
        if player.rate != 0 {
            player.pause()
        } else {
            if detailDuration > 0, detailTime >= detailDuration - 0.1 { seekDetail(to: 0) }
            player.playImmediately(atRate: detailRate)
        }
        detailPlaying = player.rate != 0
    }

    func cycleDetailRate() {
        let rates: [Float] = [1.0, 1.5, 2.0]
        let nextIndex = (rates.firstIndex(of: detailRate).map { ($0 + 1) % rates.count }) ?? 0
        detailRate = rates[nextIndex]
        if detailPlaying { detailPlayer?.rate = detailRate }
    }

    func toggleDetailMute() {
        detailMuted.toggle()
        detailPlayer?.isMuted = detailMuted
    }

    func seekDetail(to seconds: Double) {
        let target = min(max(seconds, 0), max(detailDuration, 0))
        detailTime = target
        detailPlayer?.seek(to: CMTime(seconds: target, preferredTimescale: 600),
                           toleranceBefore: .zero, toleranceAfter: .zero)
    }

    func skipDetail(by delta: Double) {
        seekDetail(to: detailTime + delta)
    }

    /// Lompat ke penanda lalu putar.
    func jump(to marker: Marker) {
        seekDetail(to: marker.time)
        detailPlayer?.playImmediately(atRate: detailRate)
        detailPlaying = true
    }

    /// Simpan potongan [trimStart, trimEnd]. `replace` = ganti file asli (yang asli masuk Trash).
    func saveTrim(replace: Bool) {
        guard let file = openedRecording, !trimBusy, trimEnd - trimStart >= 1 else { return }
        trimBusy = true
        detailPlayer?.pause()
        let start = trimStart, end = trimEnd
        let markers = detailMarkers
        let transcript = detailTranscript
        Task {
            let fm = FileManager.default
            let ext = file.url.pathExtension
            let name = file.url.deletingPathExtension().lastPathComponent
            let temp = fm.temporaryDirectory.appendingPathComponent("memoir-trim-\(UUID().uuidString).\(ext)")
            do {
                try await PostProcessor.trim(file.url, start: start, end: end, to: temp)
                let trimSuffix = L10n.trimCopySuffix
                var dest = file.url.deletingLastPathComponent().appendingPathComponent("\(name) (\(trimSuffix)).\(ext)")
                if replace {
                    cancelTranscript(file.url)
                    try fm.trashItem(at: file.url, resultingItemURL: nil)
                    try? fm.trashItem(at: MarkerStore.url(for: file.url), resultingItemURL: nil)
                    try? fm.trashItem(at: TranscriptStore.url(for: file.url), resultingItemURL: nil)
                    dest = file.url
                } else {
                    var n = 2
                    while fm.fileExists(atPath: dest.path) {
                        dest = file.url.deletingLastPathComponent().appendingPathComponent("\(name) (\(trimSuffix) \(n)).\(ext)")
                        n += 1
                    }
                }
                try fm.moveItem(at: temp, to: dest)
                // Penanda ikut digeser ke waktu baru.
                let shifted = markers.filter { $0.time >= start && $0.time <= end }
                    .map { Marker(id: $0.id, time: $0.time - start, label: $0.label) }
                MarkerStore.save(shifted, for: dest)
                // Transkrip ikut digeser, jadi potongannya tidak perlu ditranskrip ulang.
                if let transcript { TranscriptStore.save(transcript.trimmed(start: start, end: end), for: dest) }
                message = replace ? L10n.trimReplacedMessage(dest.lastPathComponent) : L10n.savedSingleMessage(dest.lastPathComponent)
                trimBusy = false
                reloadLibrary()
                openedRecording = library.first { $0.url == dest }
                // "Ganti asli": URL-nya tetap sama, jadi player, penanda, dan transkrip dimuat ulang di sini.
                if replace { setupDetailPlayer() }
            } catch {
                try? fm.removeItem(at: temp)
                message = L10n.trimFailedMessage(error.localizedDescription)
                trimBusy = false
            }
        }
    }

    func reveal(_ file: RecordingFile) {
        NSWorkspace.shared.activateFileViewerSelecting([file.url])
    }

    func openFolder() {
        let existing = lastFiles.filter { FileManager.default.fileExists(atPath: $0.path) }
        if !existing.isEmpty {
            NSWorkspace.shared.activateFileViewerSelecting(existing)
        } else {
            NSWorkspace.shared.open(Self.recordingsDir)
        }
    }
}
