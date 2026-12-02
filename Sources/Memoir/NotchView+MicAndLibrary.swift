import AVFoundation
import SwiftUI

extension NotchView {
    // MARK: - Pemilih mikrofon (Online)

    /// Muncul saat mic Online menyala: dropdown pilih mikrofon, dan meter untuk melihat suaranya masuk.
    var onlineMicRow: some View {
        HStack(spacing: 8) {
            Menu {
                Picker("", selection: Binding(
                    get: { model.onlineMicID ?? "" },
                    set: { model.onlineMicID = $0.isEmpty ? nil : $0 }
                )) {
                    Text(L10n.systemDefaultMic).tag("")
                    ForEach(model.mics) { mic in
                        Text(mic.name).tag(mic.id)
                    }
                }
                .pickerStyle(.inline)
                .labelsHidden()
            } label: {
                HStack(spacing: 4) {
                    Image(systemName: "mic").font(.system(size: 9))
                    Text(model.onlineMicName)
                        .font(.system(size: 10, weight: .medium))
                        .lineLimit(1)
                        .frame(maxWidth: 150, alignment: .leading)
                    // Ruang untuk panah dropdown (digambar di luar label, lihat overlay di bawah).
                    Color.clear.frame(width: 9, height: 1)
                }
                .foregroundColor(.white.opacity(0.8))
                .padding(.horizontal, 8).padding(.vertical, 4)
                .background(Capsule().fill(Color.white.opacity(0.1)))
                .contentShape(Capsule())
            }
            .menuStyle(.button)
            .buttonStyle(.plain)
            .menuIndicator(.hidden)
            .fixedSize()
            .overlay(alignment: .trailing) {
                Image(systemName: "chevron.down")
                    .font(.system(size: 8, weight: .bold))
                    .foregroundColor(.white.opacity(0.7))
                    .padding(.trailing, 8)
                    .allowsHitTesting(false)
            }
            .help(L10n.onlineMicPickerHelp)

            if model.micPermission == .authorized {
                MicLevelMeter(meter: model.micPreviewLevel, active: model.isMicPreviewActive)
                    .frame(maxWidth: .infinity)
            } else if model.micPermission == .notDetermined {
                Spacer(minLength: 0)
                Button(L10n.enableButton) { model.requestMicPermissionForPreview() }
                    .buttonStyle(.notch)
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundColor(.white.opacity(0.85))
                    .padding(.horizontal, 8).padding(.vertical, 3)
                    .background(Capsule().fill(Color.white.opacity(0.12)))
            } else {
                Spacer(minLength: 0)
                Button(L10n.openSettingsButton) { model.openMicPrivacySettings() }
                    .buttonStyle(.notch)
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundColor(.orange.opacity(0.9))
                    .padding(.horizontal, 8).padding(.vertical, 3)
                    .background(Capsule().fill(Color.white.opacity(0.12)))
            }
        }
        .padding(.horizontal, 10).padding(.vertical, 6)
        .surface(9)
    }

    // MARK: - Pemilih mikrofon (Offline)

    var micPicker: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text(L10n.microphonesTitle)
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundColor(.white.opacity(0.7))
                Spacer()
                Text(L10n.selectedCount(model.selectedMicIDs.count))
                    .font(.system(size: 10))
                    .foregroundColor(.white.opacity(0.5))
                Button { model.resetMics() } label: {
                    Image(systemName: "arrow.counterclockwise").font(.system(size: 11))
                        .rotationEffect(.degrees(Double(model.micScanID) * -360))
                        .animation(.easeInOut(duration: 0.5), value: model.micScanID)
                        .frame(width: 24, height: 24).contentShape(Rectangle())
                }
                .buttonStyle(.notch)
                .accessibilityLabel(L10n.resetMicA11y)
                .help(L10n.resetMicHelp)
            }

            RoundedScrollView {
                VStack(spacing: 3) {
                    if model.mics.isEmpty {
                        Text(L10n.noMicrophonesFound)
                            .font(.system(size: 11))
                            .foregroundColor(.white.opacity(0.5))
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(8)
                    }
                    ForEach(model.mics) { mic in
                        let on = model.selectedMicIDs.contains(mic.id)
                        Button { model.toggleMic(mic.id) } label: {
                            HStack(spacing: 9) {
                                CheckboxMark(on: on)
                                Image(systemName: mic.icon)
                                    .font(.system(size: 11))
                                    .frame(width: 16)
                                    .foregroundColor(.white.opacity(on ? 0.85 : 0.5))
                                Text(mic.name)
                                    .font(.system(size: 12))
                                    .foregroundColor(.white.opacity(on ? 1 : 0.75))
                                    .lineLimit(1)
                                Spacer(minLength: 0)
                                if mic.isDefault {
                                    Text(L10n.defaultBadge)
                                        .font(.system(size: 9, weight: .semibold))
                                        .foregroundColor(.white.opacity(0.6))
                                        .padding(.horizontal, 6).padding(.vertical, 2)
                                        .background(Capsule().stroke(Color.white.opacity(0.25), lineWidth: 0.5))
                                }
                            }
                            .padding(.horizontal, 8).padding(.vertical, 5)
                            .background(RoundedRectangle(cornerRadius: 7)
                                .fill(on ? Color.white.opacity(0.09) : Color.clear))
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.notch)
                        .accessibilityAddTraits(on ? .isSelected : [])
                    }
                }
                .padding(3)
                .animation(.easeOut(duration: 0.15), value: model.selectedMicIDs)
            }
            .frame(height: model.micListHeight)
            .surface(9)

            micInputMeterRow

            if model.selectedMicIDs.count > 1 {
                HStack(spacing: 6) {
                    Text(L10n.outputTitle)
                        .font(.system(size: 11))
                        .foregroundColor(.white.opacity(0.6))
                    ForEach(MemoOutput.allCases) { option in
                        Button { model.memoOutput = option } label: {
                            Text(option.title)
                                .font(.system(size: 11, weight: .medium))
                                .frame(maxWidth: .infinity)
                                .padding(.vertical, 5)
                                .background(RoundedRectangle(cornerRadius: 7)
                                    .fill(model.memoOutput == option ? Color.white.opacity(0.22) : Color.white.opacity(0.07)))
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(.notch)
                        .accessibilityAddTraits(model.memoOutput == option ? .isSelected : [])
                    }
                }
            }
        }
    }

    @ViewBuilder
    private var micInputMeterRow: some View {
        VStack(spacing: 7) {
            if let name = model.previewMicName, (model.mics.count > 1 || model.selectedMicIDs.count > 1) {
                HStack(spacing: 4) {
                    Image(systemName: "waveform.path.ecg")
                        .font(.system(size: 9))
                        .foregroundColor(.white.opacity(0.45))
                    Text(L10n.monitoringMic(name))
                        .font(.system(size: 10))
                        .foregroundColor(.white.opacity(0.5))
                        .lineLimit(1)
                    Spacer(minLength: 0)
                }
            }
            if !model.mics.isEmpty {
                HStack(spacing: 8) {
                    HStack(spacing: 5) {
                        Image(systemName: "slider.horizontal.3")
                            .font(.system(size: 10))
                            .foregroundColor(.white.opacity(0.55))
                        Text(L10n.volumeTitle)
                            .font(.system(size: 11))
                            .foregroundColor(.white.opacity(0.7))
                            .lineLimit(1)
                    }
                    .frame(width: 90, alignment: .leading)

                    Image(systemName: "mic")
                        .font(.system(size: 9))
                        .foregroundColor(.white.opacity(0.45))

                    Slider(
                        value: Binding(
                            get: { Double(model.micInputVolume) },
                            set: { model.setMicInputVolume(Float($0)) }
                        ),
                        in: 0...1
                    )
                    .controlSize(.small)
                    .disabled(!model.canAdjustMicVolume)
                    .accessibilityLabel(L10n.volumeA11y)

                    Image(systemName: "mic.fill")
                        .font(.system(size: 10))
                        .foregroundColor(.white.opacity(model.canAdjustMicVolume ? 0.8 : 0.4))

                    Text("\(Int((model.micInputVolume * 100).rounded()))%")
                        .font(.system(size: 10).monospacedDigit())
                        .foregroundColor(.white.opacity(model.canAdjustMicVolume ? 0.65 : 0.35))
                        .frame(width: 44, alignment: .trailing)
                }
                .opacity(model.canAdjustMicVolume ? 1 : 0.55)
                .help(model.canAdjustMicVolume
                    ? L10n.volumeHelpSupported
                    : L10n.volumeHelpUnsupported)

                Divider().background(Color.white.opacity(0.08))
            }

            HStack(spacing: 8) {
                HStack(spacing: 5) {
                    Image(systemName: "mic.fill")
                        .font(.system(size: 10))
                        .foregroundColor(.white.opacity(0.55))
                    Text(L10n.intensityTitle)
                        .font(.system(size: 11))
                        .foregroundColor(.white.opacity(0.7))
                        .lineLimit(1)
                }
                .frame(width: 90, alignment: .leading)

                if model.micPermission == .authorized {
                    MicLevelMeter(meter: model.micPreviewLevel, active: model.isMicPreviewActive)
                        .frame(maxWidth: .infinity)
                } else if model.micPermission == .notDetermined {
                    Text(L10n.micTestPrompt)
                        .font(.system(size: 11))
                        .foregroundColor(.white.opacity(0.55))
                    Spacer(minLength: 0)
                    Button(L10n.enableButton) {
                        model.requestMicPermissionForPreview()
                    }
                    .buttonStyle(.notch)
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundColor(.white.opacity(0.85))
                    .padding(.horizontal, 8).padding(.vertical, 3)
                    .background(Capsule().fill(Color.white.opacity(0.12)))
                } else {
                    Text(L10n.micPermissionInactive)
                        .font(.system(size: 11))
                        .foregroundColor(.orange.opacity(0.9))
                    Spacer(minLength: 0)
                    Button(L10n.openSettingsButton) {
                        model.openMicPrivacySettings()
                    }
                    .buttonStyle(.notch)
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundColor(.white.opacity(0.85))
                    .padding(.horizontal, 8).padding(.vertical, 3)
                    .background(Capsule().fill(Color.white.opacity(0.12)))
                }
            }
        }
        .padding(.horizontal, 10).padding(.vertical, 7)
        .surface(9)
    }

    // MARK: - Daftar rekaman

    /// Daftar rekaman, atau detail satu rekaman (player + penanda + potong) bila dibuka.
    @ViewBuilder
    var libraryContent: some View {
        if let file = model.openedRecording {
            RecordingDetailView(model: model, file: file)
                .transition(.opacity)
        } else {
            libraryList.transition(.opacity)
        }
    }

    private var libraryList: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 6) {
                PanelBackButton { model.showingLibrary = false }
                Text(L10n.recordingsTitle).font(.system(size: 14, weight: .semibold))
                Spacer(minLength: 0)
                SegmentedPill(options: LibraryFilter.allCases,
                              selection: $model.libraryFilter,
                              horizontalPadding: 8,
                              title: \.title)
                Button { model.openFolder() } label: {
                    Image(systemName: "folder").font(.system(size: 11))
                        .frame(width: 24, height: 24).contentShape(Rectangle())
                }
                .buttonStyle(.notch)
                .accessibilityLabel(L10n.openFolderA11y)
                .help(L10n.openFolderHelp)
            }

            // Pencarian berdasarkan nama file (tanggal, jam, "audio", "memo", dll).
            HStack(spacing: 6) {
                Image(systemName: "magnifyingglass").font(.system(size: 11)).foregroundColor(.white.opacity(0.5))
                TextField(L10n.searchRecordingsPlaceholder, text: $model.librarySearch)
                    .textFieldStyle(.plain)
                    .font(.system(size: 12))
                if !model.librarySearch.isEmpty {
                    Button { model.librarySearch = "" } label: {
                        Image(systemName: "xmark.circle.fill").font(.system(size: 11))
                            .foregroundColor(.white.opacity(0.5))
                    }
                    .buttonStyle(.notch)
                    .accessibilityLabel(L10n.clearSearchRecordingsA11y)
                }
            }
            .padding(.horizontal, 9).padding(.vertical, 6)
            .surface(8, fill: 0.07)

            RoundedScrollView {
                LazyVStack(spacing: 4) {
                    if model.filteredLibrary.isEmpty {
                        Text(!model.librarySearch.isEmpty ? L10n.noMatchingRecordings
                             : L10n.noFilteredRecordings(model.libraryFilter))
                            .font(.system(size: 11))
                            .foregroundColor(.white.opacity(0.5))
                            .frame(maxWidth: .infinity)
                            .padding(.top, 40)
                    }
                    ForEach(model.filteredLibrary) { file in libraryRow(file) }
                }
                .padding(4)
                .animation(.easeOut(duration: 0.18), value: model.libraryFilter)
                .animation(.easeOut(duration: 0.18), value: model.library)
            }
            .frame(height: 420)
            .surface(9)
        }
    }

    private func libraryRow(_ file: RecordingFile) -> some View {
        let playing = model.playingURL == file.url
        return HStack(spacing: 10) {
            Button { model.togglePlay(file) } label: {
                Image(systemName: playing ? "stop.fill" : (file.isAudio ? "play.fill" : "play.rectangle.fill"))
                    .font(.system(size: 11))
                    .frame(width: 28, height: 28)
                    .background(Circle().fill(playing ? Color.accentColor : Color.white.opacity(0.1)))
                    .contentShape(Circle())
            }
            .buttonStyle(.notch)
            .accessibilityLabel(file.isAudio ? (playing ? L10n.stopPlaybackA11y : L10n.play) : L10n.openVideo)
            .help(file.isAudio ? (playing ? L10n.stop : L10n.play) : L10n.openVideo)

            Button {
                model.detailTab = .putar
                model.openedRecording = file
            } label: {
                VStack(alignment: .leading, spacing: 3) {
                    MarqueeText(text: file.title, font: .system(size: 12, weight: .medium), color: .white)
                    HStack(spacing: 5) {
                        Image(systemName: file.isAudio ? "waveform" : "film").font(.system(size: 9))
                        Text(Self.libraryMeta(file)).font(.system(size: 10))
                        if file.markerCount > 0 {
                            Label {
                                Text("\(file.markerCount)")
                            } icon: {
                                FlagMarkerIcon(size: 10)
                            }
                            .font(.system(size: 9, weight: .semibold))
                            .foregroundColor(.green)
                        }
                    }
                    .foregroundColor(.white.opacity(0.55))
                    if playing {
                        ProgressView(value: model.playProgress)
                            .progressViewStyle(.linear)
                            .tint(.accentColor)
                            .controlSize(.mini)
                            .transition(.opacity)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .contentShape(Rectangle())
            }
            .buttonStyle(.notch)
            .accessibilityLabel(L10n.openDetailsA11y(file.title))
            .help(L10n.openDetailsHelp)

            if confirmDelete == file.url {
                // Konfirmasi di baris itu sendiri (tidak pakai dialog).
                HStack(spacing: 4) {
                    Button { confirmDelete = nil } label: {
                        Text(L10n.cancel).font(.system(size: 10, weight: .semibold))
                            .padding(.horizontal, 8).padding(.vertical, 5)
                            .background(RoundedRectangle(cornerRadius: 6).fill(Color.white.opacity(0.12)))
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.notch)
                    Button {
                        confirmDelete = nil
                        model.delete(file)
                    } label: {
                        Text(L10n.delete).font(.system(size: 10, weight: .semibold))
                            .padding(.horizontal, 8).padding(.vertical, 5)
                            .background(RoundedRectangle(cornerRadius: 6).fill(Color.red))
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.notch)
                    .help(L10n.moveToTrashHelp)
                }
                .transition(.opacity.combined(with: .move(edge: .trailing)))
            } else {
                HStack(spacing: 0) {
                    transcriptButton(file)
                    Button { confirmDelete = file.url } label: {
                        Image(systemName: "trash").font(.system(size: 11))
                            .foregroundColor(.white.opacity(0.7))
                            .frame(width: 24, height: 24).contentShape(Rectangle())
                    }
                    .buttonStyle(.notch)
                    .accessibilityLabel(L10n.deleteTitleA11y(file.title))
                    .help(L10n.deleteMoveToTrashHelp)
                }
                .transition(.opacity)
            }
        }
        .padding(.horizontal, 8).padding(.vertical, 6)
        .background(RoundedRectangle(cornerRadius: 8)
            .fill(confirmDelete == file.url ? Color.red.opacity(0.14)
                  : playing ? Color.white.opacity(0.1) : Color.white.opacity(0.04)))
        .hairline(RoundedRectangle(cornerRadius: 8, style: .continuous))
        .animation(.easeOut(duration: 0.18), value: playing)
        .animation(.easeOut(duration: 0.18), value: confirmDelete)
    }

    /// Tombol transkrip di kartu: buat -> (antre / berjalan, klik = batal) -> buka hasilnya.
    private func transcriptButton(_ file: RecordingFile) -> some View {
        let job = model.transcriptJobs[file.url]
        let supported = RecorderModel.isPlayable(file.url)
        return Button { model.transcriptTapped(file) } label: {
            TranscriptBadge(job: job, done: file.hasTranscript)
                .frame(width: 24, height: 24).contentShape(Rectangle())
        }
        .buttonStyle(.notch)
        .disabled(!supported)
        .opacity(supported ? 1 : 0.3)
        .accessibilityLabel(Self.transcriptHelp(job, done: file.hasTranscript, supported: supported))
        .help(Self.transcriptHelp(job, done: file.hasTranscript, supported: supported))
    }

    private static func transcriptHelp(_ job: TranscriptJob?, done: Bool, supported: Bool) -> String {
        guard supported else { return L10n.transcriptUnsupported }
        guard let job else { return done ? L10n.openTranscript : L10n.createTranscriptHint }
        switch job {
        case .queued: return L10n.transcriptQueuedHelp
        case .downloading(let progress): return L10n.transcriptDownloadingHelp(Int(progress * 100))
        case .preparing: return L10n.transcriptPreparingHelp
        case .running(let progress): return L10n.transcriptRunningHelp(Int(progress * 100))
        case .failed(let reason): return L10n.transcriptFailedHelp(reason)
        }
    }

    private static let libraryDateID: DateFormatter = {
        let f = DateFormatter()
        f.locale = Locale(identifier: "id_ID")
        f.dateFormat = "d MMM, HH.mm"
        return f
    }()

    private static let libraryDateEN: DateFormatter = {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US")
        f.dateFormat = "MMM d, HH:mm"
        return f
    }()

    private static func libraryMeta(_ file: RecordingFile) -> String {
        let formatter = L10n.isIndonesian ? libraryDateID : libraryDateEN
        var parts = [formatter.string(from: file.date)]
        if let d = file.duration {
            let t = Int(d.rounded())
            parts.append(t >= 3600 ? String(format: "%d:%02d:%02d", t / 3600, (t / 60) % 60, t % 60)
                                   : String(format: "%d:%02d", t / 60, t % 60))
        }
        parts.append(ByteCountFormatter.string(fromByteCount: file.size, countStyle: .file))
        parts.append(file.url.pathExtension.uppercased())
        return parts.joined(separator: " · ")
    }
}

/// Meter batang bertahap + pembacaan dB ringan berbasis Canvas untuk pratinjau volume mikrofon.
private struct MicLevelMeter: View {
    let meter: AudioLevel
    let active: Bool
    @State private var tracker = PeakTracker()
    @AppStorage("memoir.language") private var langRaw = AppLanguage.system.rawValue
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private final class PeakTracker {
        var peak: Double = 0
        var holdUntil: Date = .distantPast
        var lastDate: Date?

        func update(level: Double, now: Date) -> Double {
            let dt = min(max(now.timeIntervalSince(lastDate ?? now), 0), 0.2)
            lastDate = now
            if level >= peak {
                peak = level
                holdUntil = now.addingTimeInterval(0.45)
            } else if now >= holdUntil {
                peak = max(level, peak - dt * 0.65)
            }
            return peak
        }
    }

    var body: some View {
        let silentLabel = L10n.meterSilentLabel
        let dbValue = Int((min(max(meter.value, 0), 1) * 50 - 50).rounded())
        let readout = !active ? "" : (meter.value < 0.03 ? silentLabel : "\(dbValue) dB")
        // Dengan "Kurangi gerakan", meter tetap diperbarui (lebih jarang) supaya level tetap terbaca.
        TimelineView(.animation(minimumInterval: reduceMotion ? 0.2 : 1.0 / 30, paused: !active)) { ctx in
            Canvas { context, size in
                let level = Double(min(max(active ? meter.value : 0, 0), 1))
                let peak = active ? tracker.update(level: level, now: ctx.date) : 0
                let readoutWidth: CGFloat = 44
                let barsWidth = max(size.width - readoutWidth - 6, 40)
                let count = 30
                let gap: CGFloat = 2
                let barWidth = max((barsWidth - gap * CGFloat(count - 1)) / CGFloat(count), 1.5)
                let corner = min(1.5, barWidth / 2)
                let activeBars = Int((level * Double(count)).rounded(.up))
                let peakBars = Int((peak * Double(count)).rounded(.up))
                let peakIdx = peak > 0.03 ? min(max(peakBars - 1, 0), count - 1) : -1
                let barHeight = min(size.height, 10)
                let top = (size.height - barHeight) / 2

                for i in 0..<count {
                    let ratio = Double(i + 1) / Double(count)
                    let rect = CGRect(
                        x: CGFloat(i) * (barWidth + gap),
                        y: top,
                        width: barWidth,
                        height: barHeight
                    )
                    let path = Path(roundedRect: rect, cornerRadius: corner)
                    let zone = Self.zoneColor(for: ratio)
                    let isLit = (i < activeBars && level > 0.02) || i == peakIdx
                    context.fill(path, with: .color(zone.opacity(isLit ? 0.95 : 0.14)))
                }

                let db = Int((level * 50 - 50).rounded())
                let label = level < 0.03 ? silentLabel : "\(db) dB"
                let labelColor: Color
                if level < 0.03 {
                    labelColor = .white.opacity(0.45)
                } else if level > 0.58 {
                    labelColor = Self.zoneColor(for: level)
                } else {
                    labelColor = .white.opacity(0.8)
                }
                let resolved = context.resolve(
                    Text(label)
                        .font(.system(size: 10).monospacedDigit())
                        .foregroundColor(labelColor)
                )
                context.draw(resolved, at: CGPoint(x: size.width, y: size.height / 2), anchor: .trailing)
            }
        }
        .frame(height: 14)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(L10n.meterLevelA11y)
        .accessibilityValue(readout)
    }

    /// Skala warna studio dari kiri ke kanan: hijau aman -> kuning -> oranye -> merah klip.
    private static func zoneColor(for ratio: Double) -> Color {
        if ratio <= 0.58 { return Color(red: 0.22, green: 0.80, blue: 0.44) }
        if ratio <= 0.76 { return Color(red: 0.96, green: 0.78, blue: 0.16) }
        if ratio <= 0.90 { return Color(red: 0.98, green: 0.48, blue: 0.14) }
        return Color(red: 0.96, green: 0.24, blue: 0.24)
    }
}
