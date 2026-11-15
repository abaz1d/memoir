import AVFoundation

/// Menggabungkan track audio (suara meeting + mic) jadi satu, lalu membungkus ulang ke .mp4
/// tanpa re-encode video, supaya file bisa diputar di player mana pun.
enum PostProcessor {
    struct Failure: Error {}

    /// Selalu mengembalikan file yang bisa dipakai: .mp4 hasil akhir, atau .mov mentah bila proses gagal.
    static func finalize(raw: URL, final: URL) async -> URL {
        let fm = FileManager.default
        let mixURL = raw.deletingPathExtension().appendingPathExtension("mix.m4a")
        defer { try? fm.removeItem(at: mixURL) }
        do {
            try? fm.removeItem(at: final)
            try await process(raw: raw, mixURL: mixURL, final: final)
            try? fm.removeItem(at: raw)
            return final
        } catch {
            try? fm.removeItem(at: final)
            let fallback = final.deletingPathExtension().appendingPathExtension("mov")
            try? fm.removeItem(at: fallback)
            do {
                try fm.moveItem(at: raw, to: fallback)
                return fallback
            } catch {
                return raw
            }
        }
    }

    private static func process(raw: URL, mixURL: URL, final: URL) async throws {
        let asset = AVURLAsset(url: raw)
        let videoTracks = try await asset.loadTracks(withMediaType: .video)
        let audioTracks = try await asset.loadTracks(withMediaType: .audio)

        guard audioTracks.count >= 2, let video = videoTracks.first else {
            guard let session = AVAssetExportSession(asset: asset, presetName: AVAssetExportPresetPassthrough) else {
                throw Failure()
            }
            try await run(session, to: final, type: .mp4)
            return
        }

        // 1) Mix semua track audio jadi satu file AAC.
        let audioOnly = AVMutableComposition()
        for track in audioTracks {
            let range = try await track.load(.timeRange)
            guard range.duration > .zero,
                  let target = audioOnly.addMutableTrack(withMediaType: .audio,
                                                         preferredTrackID: kCMPersistentTrackID_Invalid)
            else { continue }
            try target.insertTimeRange(range, of: track, at: range.start)
        }
        guard let mixSession = AVAssetExportSession(asset: audioOnly, presetName: AVAssetExportPresetAppleM4A) else {
            throw Failure()
        }
        try? FileManager.default.removeItem(at: mixURL)
        try await run(mixSession, to: mixURL, type: .m4a)

        // 2) Video asli (tanpa re-encode) + audio hasil mix -> .mp4
        let mixAsset = AVURLAsset(url: mixURL)
        guard let mixTrack = try await mixAsset.loadTracks(withMediaType: .audio).first else { throw Failure() }
        let mixRange = try await mixTrack.load(.timeRange)
        let videoRange = try await video.load(.timeRange)

        let output = AVMutableComposition()
        guard let outVideo = output.addMutableTrack(withMediaType: .video, preferredTrackID: kCMPersistentTrackID_Invalid),
              let outAudio = output.addMutableTrack(withMediaType: .audio, preferredTrackID: kCMPersistentTrackID_Invalid)
        else { throw Failure() }
        try outVideo.insertTimeRange(videoRange, of: video, at: videoRange.start)
        try outAudio.insertTimeRange(mixRange, of: mixTrack, at: .zero)

        guard let session = AVAssetExportSession(asset: output, presetName: AVAssetExportPresetPassthrough) else {
            throw Failure()
        }
        try await run(session, to: final, type: .mp4)
    }

    // MARK: - Online, cuma audio

    /// .mov sementara (suara sumber + mic) -> satu .m4a. Gagal -> .mov mentah dipindah ke samping `final`.
    static func finalizeAudio(raw: URL, final: URL) async -> URL {
        let fm = FileManager.default
        let tracks = (try? await AVURLAsset(url: raw).loadTracks(withMediaType: .audio)) ?? []
        try? fm.removeItem(at: final)
        if !tracks.isEmpty, (try? await exportAudio(tracks, to: final, mix: tracks.count > 1)) != nil {
            try? fm.removeItem(at: raw)
            return final
        }
        let fallback = final.deletingPathExtension().appendingPathExtension("mov")
        try? fm.removeItem(at: fallback)
        return (try? fm.moveItem(at: raw, to: fallback)) != nil ? fallback : raw
    }

    // MARK: - Voice memo

    /// Mengubah .mov sementara (satu track per mic) jadi file .m4a sesuai pilihan hasil.
    /// `base` = folder + nama dasar tanpa ekstensi. Selalu mengembalikan minimal satu file.
    static func finalizeMemo(raw: URL, base: URL, names: [String], output: MemoOutput) async -> [URL] {
        let fm = FileManager.default
        func file(_ suffix: String) -> URL {
            base.deletingLastPathComponent().appendingPathComponent(base.lastPathComponent + suffix)
        }
        var results: [URL] = []
        let tracks = (try? await AVURLAsset(url: raw).loadTracks(withMediaType: .audio)) ?? []

        if tracks.count == 1 {
            let url = file(" (memo).m4a")
            if (try? await exportAudio(tracks, to: url, mix: false)) != nil { results.append(url) }
        } else if tracks.count > 1 {
            if output != .terpisah {
                let url = file(" (memo).m4a")
                if (try? await exportAudio(tracks, to: url, mix: true)) != nil { results.append(url) }
            }
            if output != .gabung {
                var used: [String: Int] = [:]
                for (i, track) in tracks.enumerated() {
                    var name = i < names.count ? names[i] : "Mic \(i + 1)"
                    name = name.replacingOccurrences(of: "/", with: "-").replacingOccurrences(of: ":", with: "-")
                    used[name, default: 0] += 1
                    if used[name]! > 1 { name += " \(used[name]!)" }
                    let url = file(" (memo - \(name)).m4a")
                    if (try? await exportAudio([track], to: url, mix: false)) != nil { results.append(url) }
                }
            }
        }

        if results.isEmpty {
            // Gagal diproses: simpan file mentahnya supaya rekaman tidak hilang.
            let fallback = file(" (memo).mov")
            try? fm.removeItem(at: fallback)
            if (try? fm.moveItem(at: raw, to: fallback)) != nil { return [fallback] }
            return [raw]
        }
        try? fm.removeItem(at: raw)
        return results
    }

    private static func exportAudio(_ tracks: [AVAssetTrack], to url: URL, mix: Bool) async throws {
        let composition = AVMutableComposition()
        for track in tracks {
            let range = try await track.load(.timeRange)
            guard range.duration > .zero,
                  let target = composition.addMutableTrack(withMediaType: .audio,
                                                           preferredTrackID: kCMPersistentTrackID_Invalid)
            else { continue }
            try target.insertTimeRange(range, of: track, at: range.start)
        }
        try? FileManager.default.removeItem(at: url)
        // Satu track: salin apa adanya (tanpa encode ulang). Beberapa track: AppleM4A sekaligus me-mix.
        if !mix, let session = AVAssetExportSession(asset: composition, presetName: AVAssetExportPresetPassthrough),
           (try? await run(session, to: url, type: .m4a)) != nil {
            return
        }
        try? FileManager.default.removeItem(at: url)
        guard let session = AVAssetExportSession(asset: composition, presetName: AVAssetExportPresetAppleM4A) else {
            throw Failure()
        }
        try await run(session, to: url, type: .m4a)
    }

    // MARK: - Tab browser (direkam ekstensi Chrome)

    /// `tab`: rekaman tab dari ekstensi (.mp4 atau .webm). `mic`: .mov sementara berisi track mic.
    /// Kalau bisa, keduanya digabung jadi satu .mp4; kalau tidak, disimpan berdampingan.
    /// `micOffset`: berapa detik mic mulai merekam setelah rekaman tab dimulai.
    static func finalizeTab(tab: URL?, ext: String, mic: URL?, micOffset: Double, base: URL) async -> [URL] {
        let fm = FileManager.default
        func file(_ suffix: String) -> URL {
            base.deletingLastPathComponent().appendingPathComponent(base.lastPathComponent + suffix)
        }

        // Tab, cuma audio: suara tab (+ mic) -> satu .m4a.
        if let tab, ext == "m4a" {
            let final = file(" (audio).m4a")
            try? fm.removeItem(at: final)
            if (try? await mixTabAudio(tab: tab, mic: mic, micOffset: micOffset, to: final)) != nil {
                try? fm.removeItem(at: tab)
                if let mic { try? fm.removeItem(at: mic) }
                return [final]
            }
            try? fm.removeItem(at: final)
        }

        if let tab, let mic, ext == "mp4" {
            let final = file(".mp4")
            let mixURL = fm.temporaryDirectory.appendingPathComponent("memoir-mix-\(UUID().uuidString).m4a")
            try? fm.removeItem(at: final)
            let merged = (try? await mergeTab(tab: tab, mic: mic, micOffset: micOffset, mixURL: mixURL, final: final)) != nil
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
            let dest = file(ext == "m4a" ? " (audio).m4a" : ".\(ext)")
            try? fm.removeItem(at: dest)
            if (try? fm.moveItem(at: tab, to: dest)) != nil { results.append(dest) } else { results.append(tab) }
        }
        if let mic {
            let dest = file(" (mic).m4a")
            let tracks = (try? await AVURLAsset(url: mic).loadTracks(withMediaType: .audio)) ?? []
            if !tracks.isEmpty, (try? await exportAudio(tracks, to: dest, mix: tracks.count > 1)) != nil {
                try? fm.removeItem(at: mic)
                results.append(dest)
            } else {
                let fallback = file(" (mic).mov")
                try? fm.removeItem(at: fallback)
                if (try? fm.moveItem(at: mic, to: fallback)) != nil { results.append(fallback) }
            }
        }
        return results
    }

    private static func mergeTab(tab: URL, mic: URL, micOffset: Double, mixURL: URL, final: URL) async throws {
        guard let video = try await AVURLAsset(url: tab).loadTracks(withMediaType: .video).first else { throw Failure() }

        // 1) Suara tab + mic dicampur jadi satu AAC.
        try await mixTabAudio(tab: tab, mic: mic, micOffset: micOffset, to: mixURL)

        // 2) Video tab (tanpa re-encode) + audio campuran -> .mp4
        guard let mixTrack = try await AVURLAsset(url: mixURL).loadTracks(withMediaType: .audio).first else {
            throw Failure()
        }
        let mixRange = try await mixTrack.load(.timeRange)
        let videoRange = try await video.load(.timeRange)
        guard videoRange.duration > .zero else { throw Failure() }

        let output = AVMutableComposition()
        guard let outVideo = output.addMutableTrack(withMediaType: .video, preferredTrackID: kCMPersistentTrackID_Invalid),
              let outAudio = output.addMutableTrack(withMediaType: .audio, preferredTrackID: kCMPersistentTrackID_Invalid)
        else { throw Failure() }
        try outVideo.insertTimeRange(videoRange, of: video, at: .zero)
        try outAudio.insertTimeRange(mixRange, of: mixTrack, at: .zero)

        guard let session = AVAssetExportSession(asset: output, presetName: AVAssetExportPresetPassthrough) else {
            throw Failure()
        }
        try await run(session, to: final, type: .mp4)
    }

    /// Campur suara tab + mic (mic digeser `micOffset` detik, sesuai jeda mulainya) jadi satu .m4a.
    private static func mixTabAudio(tab: URL, mic: URL?, micOffset: Double, to url: URL) async throws {
        let tabAudio = try await AVURLAsset(url: tab).loadTracks(withMediaType: .audio)
        var micAudio: [AVAssetTrack] = []
        if let mic { micAudio = try await AVURLAsset(url: mic).loadTracks(withMediaType: .audio) }
        guard !(tabAudio + micAudio).isEmpty else { throw Failure() }

        let audioMix = AVMutableComposition()
        let offset = CMTime(seconds: max(micOffset, 0), preferredTimescale: 48_000)
        for (track, shift) in tabAudio.map({ ($0, CMTime.zero) }) + micAudio.map({ ($0, offset) }) {
            let range = try await track.load(.timeRange)
            guard range.duration > .zero,
                  let target = audioMix.addMutableTrack(withMediaType: .audio,
                                                        preferredTrackID: kCMPersistentTrackID_Invalid)
            else { continue }
            try target.insertTimeRange(range, of: track, at: range.start + shift)
        }
        guard let session = AVAssetExportSession(asset: audioMix, presetName: AVAssetExportPresetAppleM4A) else {
            throw Failure()
        }
        try? FileManager.default.removeItem(at: url)
        try await run(session, to: url, type: .m4a)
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

    private static func run(_ session: AVAssetExportSession, to url: URL, type: AVFileType) async throws {
        session.outputURL = url
        session.outputFileType = type
        await withCheckedContinuation { (cont: CheckedContinuation<Void, Never>) in
            session.exportAsynchronously { cont.resume() }
        }
        guard session.status == .completed else { throw session.error ?? Failure() }
    }
}
