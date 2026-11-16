import AppKit
import AVFoundation

extension RecorderModel {
    // MARK: - Rekam tab browser (lewat ekstensi Chrome)

    func requestTab(bundleID: String, tabID: Int, base: URL, micEnabled: Bool, audioOnly: Bool) {
        let requestID = UUID().uuidString
        let part = FileManager.default.temporaryDirectory.appendingPathComponent("memoir-tab-\(requestID).part")
        guard bridge.requestCapture(bundleID: bundleID, tabID: tabID, requestID: requestID,
                                    fileURL: part, audioOnly: audioOnly,
                                    maxHeight: resolution.tabMaxHeight) else {
            phase = .idle
            message = L10n.browserNotConnectedMessage
            return
        }
        tabSession = TabSession(requestID: requestID, bundleID: bundleID, tabID: tabID, base: base, micEnabled: micEnabled)
        activeSource = .tab(bundleID: bundleID, tabID: tabID)
        activeMode = .tab
        activeAudioOnly = audioOnly
        preview = nil
        activeAnnotationTarget = .none
        activeAnnotationDisplayID = nil
        annotation.strokes = []
        annotation.draft = nil
        annotation.isTabMode = !audioOnly
        if audioOnly && annotation.isActive {
            annotation.deactivate(clearStrokes: true)
        }
        phase = .waiting
        // Bawa browser ke depan supaya popup konfirmasi terlihat.
        NSRunningApplication.runningApplications(withBundleIdentifier: bundleID).first?.activate()
    }

    func handleTabStatus(_ status: Bridge.Status) {
        guard let session = tabSession, session.requestID == status.requestID else { return }
        switch status.state {
        case "recording":
            guard phase == .waiting else { return }
            activeAnnotationTarget = .none
            activeAnnotationDisplayID = nil
            annotation.isTabMode = !activeAudioOnly
            annotation.tabStrokeCount = 0
            annotation.tabSupported = true
            if activeAudioOnly && annotation.isActive {
                annotation.deactivate(clearStrokes: true)
            } else if annotation.isActive {
                annotation.syncAll()
            }
            beginRecordingClock()
            tabStartedAt = Date()
            micOffset = 0
            if session.micEnabled { Task { await startTabMic(requestID: session.requestID) } }
        case "cancelled":
            endTabSession(message: L10n.tabCancelledMessage)
        case "error":
            endTabSession(message: status.message ?? L10n.tabFailedFallbackMessage)
        default:
            break
        }
    }

    /// Mic Anda direkam Memoir sendiri, lalu digabung dengan rekaman tab saat disimpan.
    func startTabMic(requestID: String) async {
        guard let mic = AVCaptureDevice.default(for: .audio) else {
            activeUsesMic = false
            message = L10n.tabMicMissingMessage
            return
        }
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("memoir-mic-\(UUID().uuidString).mov")
        engine.setMuted(isMuted)
        engine.setPaused(isPaused)
        let offset = recordingTime
        do {
            try await engine.start(source: .microphones([mic.uniqueID]), outputURL: url)
            engine.setMuted(isMuted)
            engine.setPaused(isPaused)
            micOffset = offset
        } catch {
            activeUsesMic = false
            message = L10n.tabMicFailedMessage
            return
        }
        // Rekaman tab keburu selesai saat mic baru menyala.
        if tabSession?.requestID != requestID { _ = await engine.stop() }
    }

    func handleTabFinished(requestID: String, file: URL?, ext: String, error: String?) {
        guard let session = tabSession, session.requestID == requestID else {
            if let file { try? FileManager.default.removeItem(at: file) }
            return
        }
        invalidateTimers()
        phase = .saving
        meter.value = 0

        Task {
            let mic = await engine.stop()
            let files = await PostProcessor.finalizeTab(tab: file, ext: ext, mic: mic, micOffset: micOffset, base: session.base)
            tabSession = nil
            report(files, note: error)
            finishToIdle()
        }
    }

    func endTabSession(message text: String) {
        invalidateTimers()
        tabSession = nil
        activeSource = nil
        message = text
        finishToIdle()
    }
}
