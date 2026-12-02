import AppKit

extension RecorderModel {
    // MARK: - Pemulihan & ruang disk

    /// Dipanggil sekali saat app dibuka: pulihkan sisa rekaman yang terputus.
    func recoverInterruptedRecordings() {
        let recovered = Recovery.recoverInterrupted(into: Self.recordingsDir)
        guard !recovered.isEmpty else { return }
        message = L10n.recoveredRecordingsMessage(recovered.count)
        if showingLibrary { reloadLibrary() }
    }

    /// Cek ruang disk selagi merekam (dipanggil dari timer rekaman, tiap ±10 detik).
    func checkDiskWhileRecording() {
        guard phase == .recording else { return }
        let bytes = DiskGuard.lowestAvailable(folder: Self.recordingsDir)
        switch DiskGuard.level(forAvailable: bytes) {
        case .critical:
            Log.capture.error("ruang disk hampir habis (\(bytes ?? 0) byte), rekaman dihentikan")
            stop { [weak self] in
                guard let self else { return }
                self.message = [self.message, L10n.diskFullStoppedMessage].compactMap { $0 }.joined(separator: " ")
            }
        case .low:
            guard !diskWarned else { return }
            diskWarned = true
            message = L10n.diskLowWarning(gigabytes: Double(bytes ?? 0) / 1_073_741_824)
        case .ok:
            break
        }
    }
}
