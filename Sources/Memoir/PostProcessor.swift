import AVFoundation

/// Menggabungkan track audio (suara meeting + mic) jadi satu, lalu membungkus ulang ke .mp4
/// tanpa re-encode video, supaya file bisa diputar di player mana pun.
enum PostProcessor {
    struct Failure: Error {}

    /// Selalu mengembalikan file yang bisa dipakai: .mp4 hasil akhir, atau .mov mentah bila proses gagal.
    static func finalize(raw: URL, final: URL, extraAudio: URL? = nil, extraOffset: Double = 0) async -> URL {
        let fm = FileManager.default
        let mixURL = raw.deletingPathExtension().appendingPathExtension("mix.m4a")
        defer { try? fm.removeItem(at: mixURL) }
        do {
            try? fm.removeItem(at: final)
            try await process(raw: raw, mixURL: mixURL, final: final, extraAudio: extraAudio, extraOffset: extraOffset)
            try? fm.removeItem(at: raw)
            if let extraAudio { try? fm.removeItem(at: extraAudio) }
            return final
        } catch {
            Log.post.error("finalize gagal, memakai .mov mentah: \(error.localizedDescription, privacy: .public)")
            try? fm.removeItem(at: final)
            if let extraAudio { try? fm.removeItem(at: extraAudio) }
            return moveFallback(raw, to: final.deletingPathExtension().appendingPathExtension("mov"))
        }
    }

    private static func process(raw: URL, mixURL: URL, final: URL, extraAudio: URL?, extraOffset: Double) async throws {
        let asset = AVURLAsset(url: raw)
        let videoTracks = try await asset.loadTracks(withMediaType: .video)
        let rawAudio = try await asset.loadTracks(withMediaType: .audio)
        let extraAsset = extraAudio.map { AVURLAsset(url: $0) }
        let lateAudio: [AVAssetTrack]
        if let extraAsset {
            lateAudio = (try? await extraAsset.loadTracks(withMediaType: .audio)) ?? []
        } else {
            lateAudio = []
        }

        let offset = CMTime(seconds: max(extraOffset, 0), preferredTimescale: 48_000)
        let items = rawAudio.map { ($0, CMTime.zero) } + lateAudio.map { ($0, offset) }

        guard (items.count >= 2 || !lateAudio.isEmpty), let video = videoTracks.first else {
            guard let session = AVAssetExportSession(asset: asset, presetName: AVAssetExportPresetPassthrough) else {
                throw Failure()
            }
            try await run(session, to: final, type: .mp4)
            return
        }

        // 1) Mix semua track audio jadi satu file AAC (track pertama = suara sumber, sisanya mic).
        try await mixAndExportM4A(system: Array(rawAudio.prefix(1)), mic: Array(rawAudio.dropFirst()),
                                  lateMic: lateAudio, lateShift: offset, to: mixURL)

        // 2) Video asli (tanpa re-encode) + audio hasil mix -> .mp4
        let videoRange = try await video.load(.timeRange)
        try await muxVideo(video, range: videoRange, videoAt: videoRange.start, audioFrom: mixURL, to: final)
    }

    // MARK: - Online, cuma audio

    /// .mov sementara (suara sumber + mic) -> satu .m4a. Gagal -> .mov mentah dipindah ke samping `final`.
    static func finalizeAudio(raw: URL, final: URL, extraAudio: URL? = nil, extraOffset: Double = 0) async -> URL {
        let fm = FileManager.default
        let rawAsset = AVURLAsset(url: raw)
        let rawTracks = (try? await rawAsset.loadTracks(withMediaType: .audio)) ?? []
        let extraAsset = extraAudio.map { AVURLAsset(url: $0) }
        let lateTracks: [AVAssetTrack]
        if let extraAsset {
            lateTracks = (try? await extraAsset.loadTracks(withMediaType: .audio)) ?? []
        } else {
            lateTracks = []
        }
        try? fm.removeItem(at: final)
        if !lateTracks.isEmpty || rawTracks.count > 1 {
            let offset = CMTime(seconds: max(extraOffset, 0), preferredTimescale: 48_000)
            if await attempt("mixAndExportM4A", {
                try await mixAndExportM4A(system: Array(rawTracks.prefix(1)), mic: Array(rawTracks.dropFirst()),
                                          lateMic: lateTracks, lateShift: offset, to: final)
            }) {
                try? fm.removeItem(at: raw)
                if let extraAudio { try? fm.removeItem(at: extraAudio) }
                return final
            }
        } else if !rawTracks.isEmpty, await attempt("exportAudio", { try await exportAudio(rawTracks, to: final, mix: false) }) {
            try? fm.removeItem(at: raw)
            return final
        }
        if let extraAudio { try? fm.removeItem(at: extraAudio) }
        return moveFallback(raw, to: final.deletingPathExtension().appendingPathExtension("mov"))
    }

    // MARK: - Voice memo

    /// Mengubah .mov sementara (satu track per mic) jadi file .m4a sesuai pilihan hasil.
    /// `base` = folder + nama dasar tanpa ekstensi. Selalu mengembalikan minimal satu file.
    static func finalizeMemo(raw: URL, base: URL, names: [String], output: MemoOutput) async -> [URL] {
        var results: [URL] = []
        let rawAsset = AVURLAsset(url: raw)
        let tracks = (try? await rawAsset.loadTracks(withMediaType: .audio)) ?? []

        if tracks.count == 1 {
            let url = withSuffix(base, " (memo).m4a")
            if await attempt("exportAudio", { try await exportAudio(tracks, to: url, mix: false) }) { results.append(url) }
        } else if tracks.count > 1 {
            if output != .terpisah {
                let url = withSuffix(base, " (memo).m4a")
                if await attempt("exportAudio", { try await exportAudio(tracks, to: url, mix: true) }) { results.append(url) }
            }
            if output != .gabung {
                var used: [String: Int] = [:]
                for (i, track) in tracks.enumerated() {
                    var name = i < names.count ? names[i] : "Mic \(i + 1)"
                    name = name.replacingOccurrences(of: "/", with: "-").replacingOccurrences(of: ":", with: "-")
                    used[name, default: 0] += 1
                    if used[name]! > 1 { name += " \(used[name]!)" }
                    let url = withSuffix(base, " (memo - \(name)).m4a")
                    if await attempt("exportAudio", { try await exportAudio([track], to: url, mix: false) }) { results.append(url) }
                }
            }
        }

        if results.isEmpty {
            // Gagal diproses: simpan file mentahnya supaya rekaman tidak hilang.
            return [moveFallback(raw, to: withSuffix(base, " (memo).mov"))]
        }
        try? FileManager.default.removeItem(at: raw)
        return results
    }

    // MARK: - Tab browser (direkam ekstensi Chrome)

    /// `tab`: rekaman tab dari ekstensi (.mp4 atau .webm). `mic`: .mov sementara berisi track mic.
    /// Kalau bisa, keduanya digabung jadi satu .mp4; kalau tidak, disimpan berdampingan.
    /// `micOffset`: berapa detik mic mulai merekam setelah rekaman tab dimulai.
    static func finalizeTab(tab: URL?, ext: String, mic: URL?, micOffset: Double, base: URL) async -> [URL] {
        // AVURLAsset menolak membuka ekstensi .part dari bridge, jadi ubah dulu ke ekstensi aslinya.
        let typedTab = normalizeTabExtension(tab, ext: ext)
        // Mic terpisah diekspor dulu, sebelum file mic dihapus oleh proses penggabungan.
        var stem: URL?
        if MixSettings.keepMicStem, let mic {
            stem = await exportMicStem(raw: nil, extraAudio: mic, to: withSuffix(base, " (mic).m4a"))
        }
        var files = await finalizeTabCore(tab: typedTab, ext: ext, mic: mic, micOffset: micOffset, base: base)
        if let stem, !files.contains(stem) { files.append(stem) }
        return files
    }

    private static func normalizeTabExtension(_ tab: URL?, ext: String) -> URL? {
        guard let tab, !ext.isEmpty, tab.pathExtension.lowercased() != ext.lowercased() else { return tab }
        let dest = tab.deletingPathExtension().appendingPathExtension(ext)
        try? FileManager.default.removeItem(at: dest)
        return (try? FileManager.default.moveItem(at: tab, to: dest)) != nil ? dest : tab
    }

    private static func finalizeTabCore(tab: URL?, ext: String, mic: URL?, micOffset: Double, base: URL) async -> [URL] {
        let fm = FileManager.default

        // Tab, cuma audio: suara tab (+ mic) -> satu .m4a.
        if let tab, ext == "m4a" {
            let final = withSuffix(base, " (audio).m4a")
            try? fm.removeItem(at: final)
            if await attempt("mixTabAudio", { try await mixTabAudio(tab: tab, mic: mic, micOffset: micOffset, to: final) }) {
                try? fm.removeItem(at: tab)
                if let mic { try? fm.removeItem(at: mic) }
                return [final]
            }
            try? fm.removeItem(at: final)
        }

        if let tab, let mic, ext == "mp4" {
            let final = withSuffix(base, ".mp4")
            let mixURL = fm.temporaryDirectory.appendingPathComponent("memoir-mix-\(UUID().uuidString).m4a")
            try? fm.removeItem(at: final)
            let merged = await attempt("mergeTab", { try await mergeTab(tab: tab, mic: mic, micOffset: micOffset, mixURL: mixURL, final: final) })
            try? fm.removeItem(at: mixURL)
            if merged {
                try? fm.removeItem(at: tab)
                try? fm.removeItem(at: mic)
                return [final]
            }
            try? fm.removeItem(at: final)
        }

        var results: [URL] = []
        if let tab {
            let dest = withSuffix(base, ext == "m4a" ? " (audio).m4a" : ".\(ext)")
            results.append(moveFallback(tab, to: dest))
        }
        if let mic {
            let dest = withSuffix(base, " (mic).m4a")
            let micAsset = AVURLAsset(url: mic)
            let tracks = (try? await micAsset.loadTracks(withMediaType: .audio)) ?? []
            if !tracks.isEmpty, await attempt("exportAudio", { try await exportAudio(tracks, to: dest, mix: tracks.count > 1) }) {
                try? fm.removeItem(at: mic)
                results.append(dest)
            } else {
                results.append(moveFallback(mic, to: withSuffix(base, " (mic).mov")))
            }
        }
        return results
    }

    private static func mergeTab(tab: URL, mic: URL, micOffset: Double, mixURL: URL, final: URL) async throws {
        let tabAsset = AVURLAsset(url: tab)
        guard let video = try await tabAsset.loadTracks(withMediaType: .video).first else { throw Failure() }
        // 1) Suara tab + mic dicampur jadi satu AAC.
        try await mixTabAudio(tab: tab, mic: mic, micOffset: micOffset, to: mixURL)
        // 2) Video tab (tanpa re-encode) + audio campuran -> .mp4
        let videoRange = try await video.load(.timeRange)
        guard videoRange.duration > .zero else { throw Failure() }
        try await muxVideo(video, range: videoRange, videoAt: .zero, audioFrom: mixURL, to: final)
    }

    /// Campur suara tab + mic (mic digeser `micOffset` detik, sesuai jeda mulainya) jadi satu .m4a.
    private static func mixTabAudio(tab: URL, mic: URL?, micOffset: Double, to url: URL) async throws {
        let tabAsset = AVURLAsset(url: tab)
        let tabAudio = try await tabAsset.loadTracks(withMediaType: .audio)
        let micAsset = mic.map { AVURLAsset(url: $0) }
        var micAudio: [AVAssetTrack] = []
        if let micAsset { micAudio = try await micAsset.loadTracks(withMediaType: .audio) }
        guard !(tabAudio + micAudio).isEmpty else { throw Failure() }

        let offset = CMTime(seconds: max(micOffset, 0), preferredTimescale: 48_000)
        try await mixAndExportM4A(system: tabAudio, mic: [], lateMic: micAudio, lateShift: offset, to: url)
    }

    /// Gabungkan suara sumber dan mic; bila terdeteksi bocoran speaker pada mic, redam otomatis.
    private static func mixAndExportM4A(system: [AVAssetTrack], mic: [AVAssetTrack],
                                        lateMic: [AVAssetTrack], lateShift: CMTime, to url: URL) async throws {
        do {
            if try await AudioBleedSuppressor.mixIfBleedDetected(
                system: system, mic: mic, lateMic: lateMic,
                lateShift: lateShift, micGain: MixSettings.micGain, to: url
            ) {
                return
            }
        } catch {
            Log.post.error("bleed-suppressor fallback ke mix standar: \(error.localizedDescription, privacy: .public)")
        }
        let composition = AVMutableComposition()
        let items = mixItems(system: system, mic: mic, lateMic: lateMic, lateShift: lateShift)
        let mix = try await insertMixedAudioTracks(items, into: composition)
        try await exportM4A(composition, to: url, audioMix: mix)
    }

    // MARK: - Potong awal/akhir

    /// Potong tanpa re-encode (passthrough). Untuk video, titik awal bisa maju ke keyframe terdekat.
    static func trim(_ url: URL, start: Double, end: Double, to dest: URL) async throws {
        let asset = AVURLAsset(url: url)
        guard let session = AVAssetExportSession(asset: asset, presetName: AVAssetExportPresetPassthrough) else {
            throw Failure()
        }
        session.timeRange = CMTimeRange(start: CMTime(seconds: start, preferredTimescale: 600),
                                        end: CMTime(seconds: end, preferredTimescale: 600))
        let type: AVFileType
        switch url.pathExtension.lowercased() {
        case "m4a": type = .m4a
        case "mov": type = .mov
        default: type = .mp4
        }
        try? FileManager.default.removeItem(at: dest)
        try await run(session, to: dest, type: type)
    }

    // MARK: - Helper bersama

    private static func withSuffix(_ base: URL, _ suffix: String) -> URL {
        base.deletingLastPathComponent().appendingPathComponent(base.lastPathComponent + suffix)
    }

    // MARK: - Penguatan mic & mic terpisah

    typealias MixItem = (track: AVAssetTrack, shift: CMTime, gain: Float)

    /// Susun daftar track untuk di-mix: suara sumber 100%, mic sesuai `MixSettings.micGain`.
    static func mixItems(system: [AVAssetTrack], mic: [AVAssetTrack],
                         lateMic: [AVAssetTrack], lateShift: CMTime) -> [MixItem] {
        let gain = MixSettings.micGain
        var items: [MixItem] = []
        for track in system { items.append((track, .zero, 1)) }
        for track in mic { items.append((track, .zero, gain)) }
        for track in lateMic { items.append((track, lateShift, gain)) }
        return items
    }

    /// Seperti `insertAudioTracks`, tapi tiap track punya penguatan sendiri. Mengembalikan nil bila semuanya 1×.
    private static func insertMixedAudioTracks(_ items: [MixItem],
                                               into composition: AVMutableComposition) async throws -> AVAudioMix? {
        var parameters: [AVMutableAudioMixInputParameters] = []
        for item in items {
            let range = try await item.track.load(.timeRange)
            guard range.duration > .zero,
                  let target = composition.addMutableTrack(withMediaType: .audio,
                                                           preferredTrackID: kCMPersistentTrackID_Invalid)
            else { continue }
            try target.insertTimeRange(range, of: item.track, at: range.start + item.shift)
            if item.gain != 1 {
                let params = AVMutableAudioMixInputParameters(track: target)
                params.setVolume(item.gain, at: .zero)
                parameters.append(params)
            }
        }
        guard !parameters.isEmpty else { return nil }
        let mix = AVMutableAudioMix()
        mix.inputParameters = parameters
        return mix
    }

    /// `…/Memoir 2026-12-02 14.30.00 · Judul.mp4` -> `…/Memoir 2026-12-02 14.30.00 · Judul (mic).m4a`.
    static func micStemURL(for final: URL) -> URL {
        var name = final.deletingPathExtension().lastPathComponent
        let audioSuffix = " (audio)"
        if name.hasSuffix(audioSuffix) { name = String(name.dropLast(audioSuffix.count)) }
        return final.deletingLastPathComponent().appendingPathComponent(name + " (mic).m4a")
    }

    /// Simpan suara mic saja (tanpa penguatan) sebagai .m4a terpisah. Di .mov mentah, track pertama
    /// adalah suara sumber dan dilewati. nil bila tidak ada track mic atau ekspornya gagal.
    static func exportMicStem(raw: URL?, extraAudio: URL?, extraOffset: Double = 0, to url: URL) async -> URL? {
        let rawAsset = raw.map { AVURLAsset(url: $0) }
        let extraAsset = extraAudio.map { AVURLAsset(url: $0) }
        var items: [MixItem] = []
        if let rawAsset {
            let tracks = (try? await rawAsset.loadTracks(withMediaType: .audio)) ?? []
            for track in tracks.dropFirst() { items.append((track, .zero, 1)) }
        }
        if let extraAsset {
            let tracks = (try? await extraAsset.loadTracks(withMediaType: .audio)) ?? []
            let offset = CMTime(seconds: max(extraOffset, 0), preferredTimescale: 48_000)
            for track in tracks { items.append((track, offset, 1)) }
        }
        guard !items.isEmpty else { return nil }
        let composition = AVMutableComposition()
        let ok = await attempt("micStem", {
            _ = try await insertMixedAudioTracks(items, into: composition)
            try await exportM4A(composition, to: url)
        })
        return ok ? url : nil
    }

    /// Jalankan satu langkah pemrosesan; kegagalannya dicatat di log (bukan ditelan diam-diam).
    private static func attempt(_ label: String, _ body: () async throws -> Void) async -> Bool {
        do {
            try await body()
            return true
        } catch {
            Log.post.error("\(label, privacy: .public) gagal: \(error.localizedDescription, privacy: .public)")
            return false
        }
    }

    private static func moveFallback(_ raw: URL, to fallback: URL) -> URL {
        Log.post.notice("menyimpan file mentah: \(fallback.lastPathComponent, privacy: .public)")
        let fm = FileManager.default
        try? fm.removeItem(at: fallback)
        return (try? fm.moveItem(at: raw, to: fallback)) != nil ? fallback : raw
    }

    private static func insertAudioTracks(_ items: [(track: AVAssetTrack, shift: CMTime)],
                                          into composition: AVMutableComposition) async throws {
        for (track, shift) in items {
            let range = try await track.load(.timeRange)
            guard range.duration > .zero,
                  let target = composition.addMutableTrack(withMediaType: .audio,
                                                           preferredTrackID: kCMPersistentTrackID_Invalid)
            else { continue }
            try target.insertTimeRange(range, of: track, at: range.start + shift)
        }
    }

    private static func exportAudio(_ tracks: [AVAssetTrack], to url: URL, mix: Bool) async throws {
        let composition = AVMutableComposition()
        try await insertAudioTracks(tracks.map { ($0, .zero) }, into: composition)
        try? FileManager.default.removeItem(at: url)
        // Satu track: salin apa adanya (tanpa encode ulang). Beberapa track: AppleM4A sekaligus me-mix.
        if !mix, let session = AVAssetExportSession(asset: composition, presetName: AVAssetExportPresetPassthrough),
           (try? await run(session, to: url, type: .m4a)) != nil {
            return
        }
        try await exportM4A(composition, to: url)
    }

    private static func exportM4A(_ composition: AVAsset, to url: URL, audioMix: AVAudioMix? = nil) async throws {
        guard let session = AVAssetExportSession(asset: composition, presetName: AVAssetExportPresetAppleM4A) else {
            throw Failure()
        }
        session.audioMix = audioMix
        try? FileManager.default.removeItem(at: url)
        try await run(session, to: url, type: .m4a)
    }

    private static func muxVideo(_ video: AVAssetTrack, range videoRange: CMTimeRange, videoAt: CMTime,
                                 audioFrom mixURL: URL, to final: URL) async throws {
        let mixAsset = AVURLAsset(url: mixURL)
        guard let mixTrack = try await mixAsset.loadTracks(withMediaType: .audio).first else {
            throw Failure()
        }
        let mixRange = try await mixTrack.load(.timeRange)
        let output = AVMutableComposition()
        guard let outVideo = output.addMutableTrack(withMediaType: .video, preferredTrackID: kCMPersistentTrackID_Invalid),
              let outAudio = output.addMutableTrack(withMediaType: .audio, preferredTrackID: kCMPersistentTrackID_Invalid)
        else { throw Failure() }
        try outVideo.insertTimeRange(videoRange, of: video, at: videoAt)
        try outAudio.insertTimeRange(mixRange, of: mixTrack, at: .zero)

        guard let session = AVAssetExportSession(asset: output, presetName: AVAssetExportPresetPassthrough) else {
            throw Failure()
        }
        try await run(session, to: final, type: .mp4)
    }

    private static func run(_ session: AVAssetExportSession, to url: URL, type: AVFileType) async throws {
        session.outputURL = url
        session.outputFileType = type
        await withCheckedContinuation { (cont: CheckedContinuation<Void, Never>) in
            session.exportAsynchronously { cont.resume() }
        }
        guard session.status == .completed else { throw session.error ?? Failure() }
    }
}
