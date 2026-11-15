import SwiftUI

private struct PageHeightKey: PreferenceKey {
    static var defaultValue: [RecordingMode: CGFloat] = [:]
    static func reduce(value: inout [RecordingMode: CGFloat], nextValue: () -> [RecordingMode: CGFloat]) {
        value.merge(nextValue()) { $1 }
    }
}

private struct ExpandedHeightKey: PreferenceKey {
    static var defaultValue: CGFloat = 0
    static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) { value = max(value, nextValue()) }
}

struct NotchView: View {
    @ObservedObject var model: RecorderModel
    /// File yang sedang dikonfirmasi untuk dihapus dari daftar rekaman.
    @State var confirmDelete: URL?
    @State private var pageHeights: [RecordingMode: CGFloat] = [:]

    private var size: CGSize { model.expanded ? model.expandedSize : model.collapsedSize }
    private var topRadius: CGFloat { model.expanded ? 12 : 6 }
    private var bottomRadius: CGFloat { model.expanded ? 22 : 9 }

    var body: some View {
        ZStack(alignment: .top) {
            NotchShape(topRadius: topRadius, bottomRadius: bottomRadius)
                .fill(Color.black)
                .frame(width: size.width + topRadius * 2, height: size.height)
            // Umpan balik penanda momen: tepi notch menyala hijau sebentar.
            NotchShape(topRadius: topRadius, bottomRadius: bottomRadius)
                .stroke(Color.green, lineWidth: 2)
                .frame(width: size.width + topRadius * 2, height: size.height)
                .opacity(model.markFlash == nil ? 0 : 1)
                .animation(.easeOut(duration: 0.25), value: model.markFlash)
                .allowsHitTesting(false)

            if model.expanded {
                expandedContent
                    .padding(.top, model.topInset + 6)
                    .padding(.horizontal, 16)
                    .padding(.bottom, 14)
                    .frame(width: size.width, alignment: .top)
                    .fixedSize(horizontal: false, vertical: true)
                    .background(GeometryReader { geo in
                        Color.clear.preference(key: ExpandedHeightKey.self, value: geo.size.height)
                    })
                    .onPreferenceChange(ExpandedHeightKey.self) { model.recordMeasuredHeight($0) }
                    .transition(Motion.panelContent)
                if model.hasNotch {
                    NetworkStatsView(monitor: model.network, notchWidth: model.notchSize.width,
                                     height: model.topInset)
                        .frame(width: size.width)
                        .transition(Motion.panelContent)
                }
            } else if model.phase != .idle {
                collapsedIndicator
                    .frame(width: size.width, height: size.height)
                    .transition(Motion.panelContent)
            }

            // Klik dua kali di baris notch (dari ping sampai kecepatan internet) saat merekam = tandai momen.
            // Hanya ada selama merekam, jadi tidak memakan apa pun saat idle.
            if model.expanded && model.phase == .recording {
                Color.white.opacity(0.001)
                    .frame(width: size.width, height: max(model.topInset, 12))
                    .contentShape(Rectangle())
                    .onTapGesture(count: 2) { model.addMarker() }
                    .help("Klik dua kali: tandai momen")
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .ignoresSafeArea()
        .environment(\.colorScheme, .dark)
        .animation(Motion.spring, value: model.phase)
        .animation(Motion.spring, value: model.mode)
        .animation(Motion.spring, value: model.pickerTab)
        .animation(Motion.spring, value: model.openedApp)
        .animation(Motion.spring, value: model.audioOnly)
        .animation(Motion.spring, value: model.showsPreview)
        .animation(Motion.spring, value: model.showingLibrary)
        .animation(Motion.spring, value: model.showingSettings)
        .animation(Motion.spring, value: model.mutedSpeech)
    }

    // MARK: - Tertutup (sedang merekam)

    private var collapsedIndicator: some View {
        HStack(spacing: 6) {
            // PiP kecil di sisi kiri notch.
            if model.showsPreview {
                pipImage(iconSize: 9)
                    .frame(width: 44, height: max(model.collapsedSize.height - 6, 14))
            }
            if model.phase == .saving || model.phase == .waiting {
                ProgressView().controlSize(.small).scaleEffect(0.6)
            } else {
                if model.isPaused {
                    Image(systemName: "pause.fill").font(.system(size: 9)).foregroundColor(.orange)
                } else {
                    BlinkingDot(color: .red, size: 8, active: model.blinkIndicator)
                }
                if model.isMuted && model.activeUsesMic {
                    Image(systemName: "mic.slash.fill").font(.system(size: 10)).foregroundColor(.orange)
                        .modifier(Pulse(active: model.mutedSpeech))
                }
            }
            // Saat menunggu/menyimpan wave disembunyikan supaya teks status muat.
            if !model.showsPreview && model.phase == .recording {
                WaveView(meter: model.meter, active: !model.isPaused)
                    .frame(width: 44, height: 14)
            }
            Spacer(minLength: 0)
            if model.showsPreview {
                WaveView(meter: model.meter, active: model.phase == .recording && !model.isPaused)
                    .frame(width: 30, height: 14)
            }
            Group {
                if let mark = model.markFlash {
                    Label(mark.timeText, systemImage: "mappin")
                        .foregroundColor(.green)
                } else if model.mutedSpeech {
                    Text("Mic mute")
                        .foregroundColor(.orange)
                        .modifier(Pulse(active: true))
                } else {
                    Text(model.phase == .saving ? "Menyimpan" : model.phase == .waiting ? "Cek Chrome" : model.elapsedText)
                        .foregroundColor(.white)
                        .lineLimit(1)
                        .fixedSize()
                }
            }
            .font(.system(size: 11, weight: .medium).monospacedDigit())
            .transition(.opacity)
        }
        .padding(.horizontal, model.showsPreview ? 8 : 14)
        .animation(.easeOut(duration: 0.2), value: model.markFlash)
        .animation(.easeOut(duration: 0.2), value: model.mutedSpeech)
    }

    /// Gambar live dari yang sedang direkam; ikon kamera selama gambar pertama belum datang.
    private func pipImage(iconSize: CGFloat) -> some View {
        ZStack {
            Color.white.opacity(0.08)
            if let image = model.preview {
                Image(nsImage: image).resizable().aspectRatio(contentMode: .fit)
            } else {
                Image(systemName: "video.fill")
                    .font(.system(size: iconSize))
                    .foregroundColor(.white.opacity(0.45))
            }
        }
        .clipShape(RoundedRectangle(cornerRadius: iconSize > 12 ? 10 : 4))
    }

    // MARK: - Terbuka

    @ViewBuilder
    private var expandedContent: some View {
        VStack(alignment: .leading, spacing: 10) {
            Group {
                switch model.phase {
                case .idle:
                    if model.showingSettings {
                        SettingsPanel(model: model).transition(.opacity)
                    } else if model.showingLibrary {
                        libraryContent.transition(.opacity)
                    } else {
                        idleContent.transition(.opacity)
                    }
                case .waiting: waitingContent
                case .recording: recordingContent
                case .saving: savingContent
                }
            }
            .id(model.phase)
            .transition(Motion.phaseChange)
            if model.phase == .idle || model.message != nil {
                footer
            }
        }
        .foregroundColor(.white)
    }

    private static let tabFill = Color(white: 0.17)
    private static let tabFoot: CGFloat = 8

    private var idleContent: some View {
        let modes = RecordingMode.allCases
        let current = modes.firstIndex(of: model.mode) ?? 0
        let last = modes.count - 1
        return VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 0) {
                ForEach(Array(modes.enumerated()), id: \.element) { index, mode in
                    let selected = index == current
                    Button { model.mode = mode } label: {
                        HStack(spacing: 5) {
                            Image(systemName: mode.icon).font(.system(size: 11))
                            Text(mode.title).font(.system(size: 12, weight: .medium))
                        }
                        .foregroundColor(selected ? .white : .white.opacity(0.55))
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 8)
                        .background {
                            if selected {
                                BrowserTabShape(foot: Self.tabFoot, top: 9,
                                                leftFoot: index != 0, rightFoot: index != last)
                                    .fill(Self.tabFill)
                            }
                        }
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                }
            }
            pager(current: current, last: last)
        }
    }

    /// Isi panel tiap mode berjajar horizontal; ganti tab = isi lama geser keluar, isi baru geser masuk.
    private func pager(current: Int, last: Int) -> some View {
        let inset: CGFloat = 12
        let width = model.expandedSize.width - 32
        let modes = RecordingMode.allCases
        let height = (pageHeights[model.mode] ?? (model.mode == .tab ? 426 : 62)) + inset * 2
        let shape = PanelShape(topLeft: current == 0 ? 0 : 12, topRight: current == last ? 0 : 12, bottom: 14)
        return ZStack(alignment: .topLeading) {
            ForEach(Array(modes.enumerated()), id: \.element) { index, mode in
                page(for: mode)
                    .frame(width: width - inset * 2, alignment: .topLeading)
                    .fixedSize(horizontal: false, vertical: true)
                    .background(GeometryReader { geo in
                        Color.clear.preference(key: PageHeightKey.self, value: [mode: geo.size.height])
                    })
                    .padding(inset)
                    .offset(x: CGFloat(index - current) * width)
                    .allowsHitTesting(index == current)
            }
        }
        .onPreferenceChange(PageHeightKey.self) { pageHeights.merge($0) { $1 } }
        .frame(width: width, height: height, alignment: .topLeading)
        .background(shape.fill(Self.tabFill))
        .clipShape(shape)
    }

    private func page(for mode: RecordingMode) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(mode == .tab && model.audioOnly
                 ? "Meeting online: cuma suara dari sumber yang dipilih"
                 : mode.hint)
                .font(.system(size: 11))
                .foregroundColor(.white.opacity(0.55))

            if mode == .tab {
                sourcePicker
                audioOnlyToggle
            }
            if mode == .voiceMemo { micPicker }

            HStack(spacing: 8) {
                if mode == .tab { onlineMicButton }
                NotchActionButton(fill: .red) {
                    model.start()
                } label: {
                    HStack(spacing: 6) {
                        Image(systemName: "record.circle.fill")
                        Text("Mulai Rekam").font(.system(size: 13, weight: .semibold))
                    }
                }
                .disabled(mode == .tab && model.selectedSource == nil)
                .opacity(mode == .tab && model.selectedSource == nil ? 0.4 : 1)
            }
        }
    }

    // MARK: - Menunggu konfirmasi di browser

    private var waitingContent: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 10) {
                ProgressView().controlSize(.small)
                Text("Menunggu Anda di Chrome")
                    .font(.system(size: 14, weight: .semibold))
            }
            VStack(alignment: .leading, spacing: 8) {
                waitingStep(1) {
                    HStack(spacing: 5) {
                        Text("Klik ikon")
                        ZStack(alignment: .topTrailing) {
                            Circle().fill(Color.red).frame(width: 12, height: 12)
                            Circle().fill(Color.orange).frame(width: 7, height: 7).offset(x: 3, y: -3)
                        }
                        Text("Memoir di toolbar Chrome")
                    }
                }
                waitingStep(2) { Text("Tekan Rekam") }
            }
            .font(.system(size: 12))
            .padding(10)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(RoundedRectangle(cornerRadius: 9).fill(Color.white.opacity(0.06)))
            NotchActionButton(fill: Color.white.opacity(0.18)) {
                model.stop()
            } label: {
                Text("Batal").font(.system(size: 13, weight: .semibold))
            }
        }
        .padding(.top, 4)
    }

    private func waitingStep<Content: View>(_ number: Int, @ViewBuilder _ content: () -> Content) -> some View {
        HStack(spacing: 8) {
            Text("\(number)")
                .font(.system(size: 10, weight: .bold))
                .frame(width: 18, height: 18)
                .background(Circle().fill(Color.white.opacity(0.14)))
            content().foregroundColor(.white.opacity(0.85))
        }
    }

    private var audioOnlyToggle: some View {
        HStack(spacing: 9) {
            Image(systemName: "waveform").font(.system(size: 12)).foregroundColor(.white.opacity(0.75))
            Text("Audio saja").font(.system(size: 12, weight: .semibold))
            Toggle("", isOn: $model.audioOnly)
                .toggleStyle(.switch)
                .labelsHidden()
                .controlSize(.small)
            Spacer(minLength: 0)
            // Resolusi file rekaman. Preview di notch tetap versi kecil.
            if !model.audioOnly {
                SegmentedPill(options: VideoResolution.allCases,
                              selection: $model.resolution,
                              horizontalPadding: 7,
                              title: \.title)
                    .help("Resolusi rekaman")
                    .transition(.opacity.combined(with: .move(edge: .trailing)))
            }
        }
        .animation(.easeOut(duration: 0.18), value: model.resolution)
        .padding(.horizontal, 10).padding(.vertical, 6)
        .background(RoundedRectangle(cornerRadius: 9).fill(Color.white.opacity(0.05)))
    }

    /// Online: ikutkan mic Anda juga (default mati).
    private var onlineMicButton: some View {
        NotchActionButton(fill: model.onlineMic ? Color.accentColor : Color.white.opacity(0.12), compact: true) {
            model.onlineMic.toggle()
        } label: {
            Image(systemName: model.onlineMic ? "mic.fill" : "mic.slash.fill")
                .frame(width: 18)
                .foregroundColor(model.onlineMic ? .white : .white.opacity(0.5))
        }
        .help(model.onlineMic ? "Mic ikut direkam — klik untuk mematikan" : "Mic tidak direkam — klik untuk ikut merekam suara Anda")
    }

    private var recordingContent: some View {
        let label = model.activeLabel
        return VStack(alignment: .leading, spacing: 12) {
            // Preview besar di tengah saat notch di-hover.
            if model.showsPreview {
                pipImage(iconSize: 22)
                    .frame(maxWidth: .infinity)
                    .frame(height: 200)
            }
            if model.mutedSpeech {
                HStack(spacing: 8) {
                    Image(systemName: "mic.slash.fill").foregroundColor(.orange)
                    Text("Anda sedang bicara, tapi mic masih mute")
                        .font(.system(size: 12, weight: .medium))
                    Spacer(minLength: 0)
                    Button { model.toggleMute() } label: {
                        Text("Unmute")
                            .font(.system(size: 11, weight: .semibold))
                            .padding(.horizontal, 10).padding(.vertical, 5)
                            .background(RoundedRectangle(cornerRadius: 7).fill(Color.orange))
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                }
                .padding(.horizontal, 10).padding(.vertical, 6)
                .background(RoundedRectangle(cornerRadius: 9).fill(Color.orange.opacity(0.18)))
                .modifier(Pulse(active: true))
                .transition(.opacity)
            }
            HStack(spacing: 8) {
                if model.isPaused {
                    Image(systemName: "pause.fill").font(.system(size: 11)).foregroundColor(.orange)
                } else {
                    BlinkingDot(color: .red, size: 10, active: model.blinkIndicator)
                }
                Text(model.elapsedText)
                    .font(.system(size: 22, weight: .semibold).monospacedDigit())
                    .fixedSize()
                // Gelombang memenuhi sisa ruang di antara timer dan label mode.
                WaveView(meter: model.meter, active: !model.isPaused)
                    .frame(maxWidth: .infinity)
                    .frame(height: 22)
                    .padding(.horizontal, 6)
                Label(label.title, systemImage: label.icon)
                    .font(.system(size: 11))
                    .foregroundColor(.white.opacity(0.6))
                    .fixedSize()
            }
            HStack(spacing: 8) {
                pauseButton
                if model.activeUsesMic { micButton(compact: true) }
                NotchActionButton(fill: Color.white.opacity(0.18)) {
                    model.stop()
                } label: {
                    HStack(spacing: 6) {
                        Image(systemName: "stop.fill")
                        Text("Stop & Simpan").font(.system(size: 13, weight: .semibold))
                    }
                }
            }
        }
    }

    private var savingContent: some View {
        HStack(spacing: 10) {
            ProgressView().controlSize(.small)
            Text("Menyimpan rekaman…").font(.system(size: 13))
        }
        .padding(.top, 8)
    }

    private var pauseButton: some View {
        NotchActionButton(fill: model.isPaused ? Color.orange.opacity(0.85) : Color.white.opacity(0.18)) {
            model.togglePause()
        } label: {
            HStack(spacing: 6) {
                Image(systemName: model.isPaused ? "play.fill" : "pause.fill")
                Text(model.isPaused ? "Lanjut" : "Jeda").font(.system(size: 13, weight: .semibold))
            }
        }
    }

    private func micButton(compact: Bool) -> some View {
        NotchActionButton(fill: model.isMuted ? Color.orange.opacity(0.85) : Color.white.opacity(0.18), compact: compact) {
            model.toggleMute()
        } label: {
            HStack(spacing: 6) {
                Image(systemName: model.isMuted ? "mic.slash.fill" : "mic.fill")
                if !compact {
                    Text(model.isMuted ? "Unmute" : "Mute").font(.system(size: 13, weight: .semibold))
                }
            }
        }
        .help(model.isMuted ? "Mic mati — klik untuk menyalakan" : "Mic nyala — klik untuk mematikan")
    }

    private var footer: some View {
        HStack(spacing: 8) {
            if let message = model.message {
                MarqueeText(text: message)
            } else {
                Spacer(minLength: 0)
            }
            if model.phase == .idle {
                let inPanel = model.showingLibrary || model.showingSettings
                if !inPanel {
                    Button { model.showingSettings = true } label: {
                        Image(systemName: "gearshape")
                            .font(.system(size: 11, weight: .medium))
                            .padding(5)
                            .background(Circle().fill(Color.white.opacity(0.12)))
                            .contentShape(Circle())
                    }
                    .buttonStyle(.plain)
                    .help("Pengaturan")
                }
                Button {
                    if inPanel {
                        model.showingLibrary = false
                        model.showingSettings = false
                    } else {
                        model.showingLibrary = true
                    }
                } label: {
                    Label(inPanel ? "Kembali" : "Rekaman", systemImage: inPanel ? "chevron.left" : "list.bullet")
                        .font(.system(size: 10, weight: .medium))
                        .padding(.horizontal, 8).padding(.vertical, 4)
                        .background(Capsule().fill(Color.white.opacity(0.12)))
                        .contentShape(Capsule())
                }
                .buttonStyle(.plain)
                .fixedSize()
            }
        }
    }
}
