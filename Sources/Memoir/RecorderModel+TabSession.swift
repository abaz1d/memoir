import AppKit
import AVFoundation
import SwiftUI

extension RecorderModel {
    // MARK: - Rekam tab browser (lewat ekstensi Chrome)

    func requestTab(bundleID: String, tabID: Int, base: URL, micEnabled: Bool, audioOnly: Bool) {
        let requestID = UUID().uuidString
        let part = Recovery.workFile("memoir-tab-\(requestID).part")
        guard bridge.requestCapture(bundleID: bundleID, tabID: tabID, requestID: requestID,
                                    fileURL: part, audioOnly: audioOnly,
                                    maxHeight: resolution.tabMaxHeight,
                                    deferStart: countdownDelay.rawValue > 0) else {
            phase = .idle
            message = L10n.browserNotConnectedMessage
            return
        }
        tabSession = TabSession(requestID: requestID, bundleID: bundleID, tabID: tabID, base: base, micEnabled: micEnabled)
        activeSource = .tab(bundleID: bundleID, tabID: tabID)
        activeMode = .tab
        activeAudioOnly = audioOnly
        setPreview(nil)
        activeAnnotationTarget = .none
        activeAnnotationDisplayID = nil
        annotation.strokes = []
        annotation.draft = nil
        annotation.isTabMode = !audioOnly
        if audioOnly && annotation.isActive {
            annotation.deactivate(clearStrokes: true)
        }
        phase = .waiting
    }

    func handleTabStatus(_ status: Bridge.Status) {
        guard let session = tabSession, session.requestID == status.requestID else { return }
        switch status.state {
        case "confirm":
            // Tab ini belum punya izin: bawa browser ke depan dan sorot ikon yang harus diklik.
            guard phase == .waiting else { return }
            NSRunningApplication.runningApplications(withBundleIdentifier: session.bundleID).first?.activate()
            let hint = ToolbarGuide.Hint(shortcut: status.shortcut, isOnToolbar: status.isOnToolbar,
                                         topHeight: status.topHeight.map { CGFloat($0) })
            ToolbarGuide.shared.show(bundleID: session.bundleID, hint: hint) { [weak self] in self?.stop() }
        case "confirmed":
            guard phase == .waiting else { return }
            let delay = countdownDelay.rawValue
            if delay > 0 {
                startCountdown(seconds: delay) { [weak self] in
                    guard let self, let current = self.tabSession, current.requestID == session.requestID else { return }
                    self.bridge.beginTabRecording(requestID: current.requestID)
                }
            } else {
                bridge.beginTabRecording(requestID: session.requestID)
            }
        case "recording":
            guard phase == .waiting || phase == .countdown else { return }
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
            syncTabControlState()
            syncTabPreviewDetail()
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
        guard let mic = onlineMicDevice() else {
            activeUsesMic = false
            message = L10n.tabMicMissingMessage
            syncTabControlState()
            return
        }
        let url = Recovery.workFile("memoir-mic-\(UUID().uuidString).mov")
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
            syncTabControlState()
            return
        }
        // Rekaman tab keburu selesai saat mic baru menyala.
        if tabSession?.requestID != requestID { _ = await engine.stop() }
    }

    func syncTabPreviewDetail() {
        guard let session = tabSession, phase == .recording, !activeAudioOnly else { return }
        bridge.sendPreviewDetail(open: expanded, requestID: session.requestID)
    }

    func syncTabControlState() {
        guard let session = tabSession, phase == .recording else { return }
        bridge.sendControlState([
            "paused": isPaused,
            "muted": !activeUsesMic || isMuted,
            "usesMic": activeUsesMic,
            "annotating": annotation.isActive,
            "canAnnotate": canAnnotateInRecording,
            "tool": annotation.tool.rawValue,
            "color": annotation.color.rawValue,
            "canUndo": annotation.canUndo,
            "hasStrokes": annotation.hasStrokes,
            "markFlash": markFlash != nil,
            "elapsed": recordingTime,
        ], requestID: session.requestID)
    }

    func handleTabControl(requestID: String, payload: [String: Any]) {
        guard let session = tabSession, session.requestID == requestID, phase == .recording, !isDiscarding else { return }
        guard let action = payload["action"] as? String else { return }
        switch action {
        case "togglePause":
            togglePause()
        case "toggleMute":
            toggleMute()
        case "mark":
            addMarker()
        case "discard":
            discard()
        case "stop":
            stop()
        case "toggleAnnotate":
            toggleAnnotation()
        case "annotateTool":
            if let raw = payload["tool"] as? String {
                if raw == AnnotationTool.pointer.rawValue {
                    annotation.selectPointer()
                } else if let tool = AnnotationTool(rawValue: raw) {
                    annotation.selectDrawingTool(tool)
                }
            }
        case "annotateColor":
            if let raw = payload["color"] as? String, let color = AnnotationColor(rawValue: raw) {
                annotation.selectColor(color)
            }
        case "annotateUndo":
            annotation.undo()
        case "annotateClear":
            annotation.clear()
        case "annotateClose":
            withAnimation(Motion.spring) {
                annotation.deactivate(clearStrokes: true)
            }
        default:
            break
        }
        syncTabControlState()
    }

    func handleTabFinished(requestID: String, file: URL?, ext: String, error: String?) {
        guard let session = tabSession, session.requestID == requestID else {
            if let file { try? FileManager.default.removeItem(at: file) }
            return
        }
        invalidateTimers()
        phase = .saving

        Task {
            if let error, !error.isEmpty {
                Log.bridge.error("rekaman tab selesai dengan catatan: \(error, privacy: .public)")
            }
            let mic = await engine.stop()
            let files = await PostProcessor.finalizeTab(tab: file, ext: ext, mic: mic, micOffset: micOffset, base: session.base)
            tabSession = nil
            report(files, note: error)
            finishToIdle()
        }
    }

    func endTabSession(message text: String) {
        invalidateTimers()
        countdownRemaining = 0
        tabSession = nil
        activeSource = nil
        message = text
        finishToIdle()
    }
}
