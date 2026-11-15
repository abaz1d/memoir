import AppKit
import SwiftUI

struct NotchShape: Shape {
    var topRadius: CGFloat
    var bottomRadius: CGFloat

    var animatableData: AnimatablePair<CGFloat, CGFloat> {
        get { AnimatablePair(topRadius, bottomRadius) }
        set {
            topRadius = newValue.first
            bottomRadius = newValue.second
        }
    }

    func path(in r: CGRect) -> Path {
        let total = topRadius + bottomRadius
        let scale = total > 0 ? min(1, min(r.height / total, (r.width / 2) / total)) : 1
        let topRad = topRadius * scale
        let bottomRad = bottomRadius * scale

        var p = Path()
        p.move(to: CGPoint(x: r.minX, y: r.minY))
        p.addLine(to: CGPoint(x: r.maxX, y: r.minY))
        p.addArc(center: CGPoint(x: r.maxX, y: r.minY + topRad), radius: topRad,
                 startAngle: .degrees(270), endAngle: .degrees(180), clockwise: true)
        p.addLine(to: CGPoint(x: r.maxX - topRad, y: r.maxY - bottomRad))
        p.addArc(center: CGPoint(x: r.maxX - topRad - bottomRad, y: r.maxY - bottomRad), radius: bottomRad,
                 startAngle: .degrees(0), endAngle: .degrees(90), clockwise: false)
        p.addLine(to: CGPoint(x: r.minX + topRad + bottomRad, y: r.maxY))
        p.addArc(center: CGPoint(x: r.minX + topRad + bottomRad, y: r.maxY - bottomRad), radius: bottomRad,
                 startAngle: .degrees(90), endAngle: .degrees(180), clockwise: false)
        p.addLine(to: CGPoint(x: r.minX + topRad, y: r.minY + topRad))
        p.addArc(center: CGPoint(x: r.minX, y: r.minY + topRad), radius: topRad,
                 startAngle: .degrees(0), endAngle: .degrees(270), clockwise: true)
        p.closeSubpath()
        return p
    }
}

/// Bentuk tab browser: sudut atas membulat, "kaki" cekung di bawah yang menyatu dengan panel.
struct BrowserTabShape: Shape {
    var foot: CGFloat = 8
    var top: CGFloat = 9
    var leftFoot = true
    var rightFoot = true

    func path(in r: CGRect) -> Path {
        let fl = leftFoot ? foot : 0
        let fr = rightFoot ? foot : 0
        var p = Path()
        p.move(to: CGPoint(x: r.minX, y: r.maxY))
        if leftFoot {
            p.addArc(center: CGPoint(x: r.minX, y: r.maxY - foot), radius: foot,
                     startAngle: .degrees(90), endAngle: .degrees(0), clockwise: true)
        }
        p.addLine(to: CGPoint(x: r.minX + fl, y: r.minY + top))
        p.addArc(center: CGPoint(x: r.minX + fl + top, y: r.minY + top), radius: top,
                 startAngle: .degrees(180), endAngle: .degrees(270), clockwise: false)
        p.addLine(to: CGPoint(x: r.maxX - fr - top, y: r.minY))
        p.addArc(center: CGPoint(x: r.maxX - fr - top, y: r.minY + top), radius: top,
                 startAngle: .degrees(270), endAngle: .degrees(360), clockwise: false)
        if rightFoot {
            p.addLine(to: CGPoint(x: r.maxX - fr, y: r.maxY - foot))
            p.addArc(center: CGPoint(x: r.maxX, y: r.maxY - foot), radius: foot,
                     startAngle: .degrees(180), endAngle: .degrees(90), clockwise: true)
        } else {
            p.addLine(to: CGPoint(x: r.maxX, y: r.maxY))
        }
        p.closeSubpath()
        return p
    }
}

/// Panel konten di bawah tab; sudut atas yang bersinggungan dengan tab aktif di ujung dibuat siku.
struct PanelShape: Shape {
    var topLeft: CGFloat
    var topRight: CGFloat
    var bottom: CGFloat

    func path(in r: CGRect) -> Path {
        var p = Path()
        p.move(to: CGPoint(x: r.minX + topLeft, y: r.minY))
        p.addLine(to: CGPoint(x: r.maxX - topRight, y: r.minY))
        if topRight > 0 {
            p.addArc(center: CGPoint(x: r.maxX - topRight, y: r.minY + topRight), radius: topRight,
                     startAngle: .degrees(270), endAngle: .degrees(360), clockwise: false)
        }
        p.addLine(to: CGPoint(x: r.maxX, y: r.maxY - bottom))
        p.addArc(center: CGPoint(x: r.maxX - bottom, y: r.maxY - bottom), radius: bottom,
                 startAngle: .degrees(0), endAngle: .degrees(90), clockwise: false)
        p.addLine(to: CGPoint(x: r.minX + bottom, y: r.maxY))
        p.addArc(center: CGPoint(x: r.minX + bottom, y: r.maxY - bottom), radius: bottom,
                 startAngle: .degrees(90), endAngle: .degrees(180), clockwise: false)
        p.addLine(to: CGPoint(x: r.minX, y: r.minY + topLeft))
        if topLeft > 0 {
            p.addArc(center: CGPoint(x: r.minX + topLeft, y: r.minY + topLeft), radius: topLeft,
                     startAngle: .degrees(180), endAngle: .degrees(270), clockwise: false)
        }
        p.closeSubpath()
        return p
    }
}

/// Animasi gelombang: bergerak cepat dan tinggi saat merekam, rata dan pelan saat diam.
/// Gelombang yang tingginya mengikuti level suara yang benar-benar masuk ke rekaman.
/// Diam / mute = garis hampir rata; ada suara = gelombang naik.
/// Checkbox gaya macOS: kotak membulat, terisi biru dengan centang putih saat aktif.
struct CheckboxMark: View {
    var on: Bool

    var body: some View {
        ZStack {
            RoundedRectangle(cornerRadius: 4, style: .continuous)
                .fill(on ? Color.accentColor : Color.white.opacity(0.06))
            RoundedRectangle(cornerRadius: 4, style: .continuous)
                .strokeBorder(on ? Color.clear : Color.white.opacity(0.35), lineWidth: 1)
            Image(systemName: "checkmark")
                .font(.system(size: 9, weight: .bold))
                .foregroundColor(.white)
                .scaleEffect(on ? 1 : 0.4)
                .opacity(on ? 1 : 0)
        }
        .frame(width: 15, height: 15)
        .animation(.spring(response: 0.22, dampingFraction: 0.7), value: on)
    }
}

struct WaveView: View {
    var meter: AudioLevel
    var active: Bool
    var color: Color = .red

    /// Keadaan gerak antar-frame. Fase dijumlahkan per frame (bukan waktu × kecepatan) supaya
    /// gelombang tidak melompat saat kecepatannya berubah; level dihaluskan per frame.
    private final class WaveMotion {
        var phase: Double = 0
        var level: Double = 0
        var last: Date?
    }

    @State private var motion = WaveMotion()

    var body: some View {
        // 60 fps sudah mulus; tidak perlu mengikuti 120 Hz layar ProMotion.
        TimelineView(.animation(minimumInterval: 1.0 / 60.0)) { ctx in
            Canvas { gc, size in
                let m = motion
                let dt = min(max(ctx.date.timeIntervalSince(m.last ?? ctx.date), 0), 0.1)
                m.last = ctx.date

                // Level target dihaluskan: naik agak cepat, turun pelan.
                let target = active ? Double(meter.value) : 0
                let rate = target > m.level ? 14.0 : 5.0
                m.level += (target - m.level) * min(1, dt * rate)
                // Kecepatan ikut level, fase dijumlahkan supaya geraknya mulus.
                m.phase += dt * (2.2 + 7 * m.level)

                let level = CGFloat(m.level)
                let amp = size.height * (0.05 + 0.43 * level)
                let width = max(size.width, 1)
                for i in 0..<3 {
                    var p = Path()
                    let phase = m.phase + Double(i) * 0.9
                    let freq = 0.14 + Double(i) * 0.05
                    let scale: CGFloat = 1 - CGFloat(i) * 0.25
                    // Titik tiap 2 pt (titik terakhir tepat di ujung kanan).
                    let steps = max(Int((width / 2).rounded(.up)), 1)
                    for step in 0...steps {
                        let x = min(CGFloat(step) * 2, width)
                        // Ujung kiri-kanan meruncing supaya terlihat seperti gelombang suara.
                        let edge = sin(Double.pi * Double(x) / Double(width))
                        let y = size.height / 2 + CGFloat(sin(Double(x) * freq + phase) * edge) * amp * scale
                        if step == 0 { p.move(to: CGPoint(x: x, y: y)) } else { p.addLine(to: CGPoint(x: x, y: y)) }
                    }
                    let opacity = (0.4 + 0.55 * Double(min(level * 4, 1))) - Double(i) * 0.25
                    gc.stroke(p, with: .color(color.opacity(opacity)),
                              style: StrokeStyle(lineWidth: 1.5, lineCap: .round, lineJoin: .round))
                }
            }
        }
    }
}

private struct PageHeightKey: PreferenceKey {
    static var defaultValue: [RecordingMode: CGFloat] = [:]
    static func reduce(value: inout [RecordingMode: CGFloat], nextValue: () -> [RecordingMode: CGFloat]) {
        value.merge(nextValue()) { $1 }
    }
}

/// Teks satu baris yang berjalan (marquee) bila terlalu panjang, bukan dipotong "…".
struct MarqueeText: View {
    let text: String
    var font: Font = .system(size: 10)
    var color: Color = .white.opacity(0.6)
    /// Kecepatan geser (point per detik).
    var speed: CGFloat = 32

    private let gap: CGFloat = 40
    @State private var textWidth: CGFloat = 0
    @State private var boxWidth: CGFloat = 0
    @State private var running = false

    private var overflows: Bool { textWidth > boxWidth + 1 }

    var body: some View {
        // Dasar selebar ruang yang tersedia (lebar idealnya kecil). Teks yang bergerak ada di overlay,
        // jadi seberapa pun panjang teksnya, ia tidak pernah melebarkan panel.
        Text("Ag").font(font).lineLimit(1).hidden()
            .frame(minWidth: 0, maxWidth: .infinity, alignment: .leading)
            .overlay(alignment: .leading) {
                HStack(spacing: gap) {
                    Text(text).font(font).fixedSize()
                    if overflows { Text(text).font(font).fixedSize() }
                }
                .foregroundColor(color)
                .offset(x: overflows && running ? -(textWidth + gap) : 0)
                .animation(overflows && running
                           ? .linear(duration: Double((textWidth + gap) / speed)).delay(1.2).repeatForever(autoreverses: false)
                           : .linear(duration: 0),
                           value: running)
            }
            .clipped()
            .mask(
                HStack(spacing: 0) {
                    LinearGradient(colors: [.clear, .black], startPoint: .leading, endPoint: .trailing)
                        .frame(width: overflows ? 8 : 0)
                    Color.black
                    LinearGradient(colors: [.black, .clear], startPoint: .leading, endPoint: .trailing)
                        .frame(width: overflows ? 12 : 0)
                }
            )
        .background(GeometryReader { geo in
            Color.clear.preference(key: MarqueeBoxWidth.self, value: geo.size.width)
        })
        .background(
            Text(text).font(font).fixedSize().hidden()
                .background(GeometryReader { geo in
                    Color.clear.preference(key: MarqueeTextWidth.self, value: geo.size.width)
                })
        )
        .onPreferenceChange(MarqueeBoxWidth.self) { boxWidth = $0 }
        .onPreferenceChange(MarqueeTextWidth.self) { textWidth = $0 }
        .onAppear { restart() }
        .onChange(of: text) { _ in restart() }
    }

    private func restart() {
        running = false
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) { running = true }
    }
}

private struct MarqueeBoxWidth: PreferenceKey {
    static var defaultValue: CGFloat = 0
    static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) { value = nextValue() }
}

private struct MarqueeTextWidth: PreferenceKey {
    static var defaultValue: CGFloat = 0
    static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) { value = nextValue() }
}

/// Berkedip pelan (untuk peringatan "mic masih mute").
struct Pulse: ViewModifier {
    var active: Bool
    @State private var dim = false

    func body(content: Content) -> some View {
        content
            .opacity(active && dim ? 0.35 : 1)
            .animation(active ? .easeInOut(duration: 0.9).repeatForever(autoreverses: true) : .default, value: dim)
            .onAppear { dim = true }
    }
}

/// Satu sumber untuk semua animasi notch, supaya geraknya seragam.
enum Motion {
    static let spring = Animation.spring(response: 0.38, dampingFraction: 0.86)

    /// Isi panel: muncul sesudah notch mulai melebar, hilang cepat saat menutup.
    static let panelContent = AnyTransition.asymmetric(
        insertion: .opacity.combined(with: .scale(scale: 0.97, anchor: .top)),
        removal: .opacity)

    static let phaseChange = AnyTransition.opacity

    static func slide(from edge: Edge) -> AnyTransition {
        .asymmetric(insertion: .move(edge: edge).combined(with: .opacity),
                    removal: .move(edge: edge).combined(with: .opacity))
    }
}

struct NotchView: View {
    @ObservedObject var model: RecorderModel
    /// File yang sedang dikonfirmasi untuk dihapus dari daftar rekaman.
    @State private var confirmDelete: URL?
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
                    .frame(width: size.width, height: size.height, alignment: .top)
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
                } else if model.phase == .waiting {
                    // Ikon browser yang dituju menggantikan tulisan "Cek Chrome".
                    if let icon = model.waitingBrowserIcon {
                        Image(nsImage: icon).resizable().interpolation(.high)
                            .frame(width: 18, height: 18)
                    } else {
                        Image(systemName: "globe").foregroundColor(.white)
                    }
                } else {
                    Text(model.phase == .saving ? "Menyimpan" : model.elapsedText)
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
            Spacer(minLength: 0)
            footer
        }
        .foregroundColor(.white)
    }

    private static let tabFill = Color(white: 0.17)
    private static let tabFoot: CGFloat = 8

    private var idleContent: some View {
        let modes = RecordingMode.visible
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
        let modes = RecordingMode.visible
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
                Button { model.start() } label: {
                    HStack(spacing: 6) {
                        Image(systemName: "record.circle.fill")
                        Text("Mulai Rekam").font(.system(size: 13, weight: .semibold))
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 9)
                    .background(RoundedRectangle(cornerRadius: 10).fill(Color.red))
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .disabled(mode == .tab && model.selectedSource == nil)
                .opacity(mode == .tab && model.selectedSource == nil ? 0.4 : 1)
            }
        }
    }

    // MARK: - Pilih sumber (gaya Discord: Aplikasi / Layar Penuh, kartu bergambar)

    private static let gridColumns = [GridItem(.flexible(), spacing: 8), GridItem(.flexible(), spacing: 8)]

    private var sourcePicker: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 4) {
                pickerTabButton(.apps, title: "Aplikasi", icon: "macwindow.on.rectangle")
                pickerTabButton(.screens, title: "Layar Penuh", icon: "display")
                Spacer(minLength: 0)
                Button { model.refreshSources(promptIfNeeded: true) } label: {
                    Image(systemName: "arrow.clockwise").font(.system(size: 11))
                        .padding(5).contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help("Muat ulang daftar")
            }

            Group {
                if model.pickerTab == .screens {
                    screensGrid.transition(Motion.slide(from: .trailing))
                } else if let app = model.openedAppItem {
                    appDetail(app).id(app.id).transition(Motion.slide(from: .trailing))
                } else {
                    appsGrid.transition(Motion.slide(from: .leading))
                }
            }
            .frame(height: 264)
            .frame(maxWidth: .infinity)
            .background(RoundedRectangle(cornerRadius: 9).fill(Color.white.opacity(0.05)))
            .clipShape(RoundedRectangle(cornerRadius: 9))

            HStack(spacing: 5) {
                Image(systemName: model.selectionLabel == nil ? "circle.dashed" : "checkmark.circle.fill")
                    .font(.system(size: 10))
                    .foregroundColor(model.selectionLabel == nil ? .white.opacity(0.4) : .green)
                MarqueeText(text: model.selectionLabel ?? "Belum ada yang dipilih",
                            color: .white.opacity(0.65))
                    .id(model.selectionLabel ?? "")
                    .transition(.opacity)
            }
            .animation(.easeOut(duration: 0.18), value: model.selectionLabel)
        }
    }

    private func pickerTabButton(_ tab: PickerTab, title: String, icon: String) -> some View {
        let active = model.pickerTab == tab
        return Button {
            model.pickerTab = tab
        } label: {
            HStack(spacing: 5) {
                Image(systemName: icon).font(.system(size: 10))
                Text(title).font(.system(size: 11, weight: .semibold))
            }
            .foregroundColor(active ? .white : .white.opacity(0.5))
            .padding(.horizontal, 10).padding(.vertical, 5)
            .background(RoundedRectangle(cornerRadius: 7).fill(active ? Color.white.opacity(0.14) : Color.clear))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    private var screensGrid: some View {
        ScrollView {
            LazyVGrid(columns: Self.gridColumns, spacing: 10) {
                ForEach(model.displays) { item in
                    let id = SourceID.display(item.id)
                    sourceCard(selected: model.selectedSource == id, image: model.thumbnail(id),
                               icon: symbol("display"), title: item.name) {
                        model.selectedSource = id
                    }
                }
            }
            .padding(8)
        }
    }

    private var appsGrid: some View {
        ScrollView {
            if model.apps.isEmpty {
                Text("Tidak ada aplikasi ditemukan. Tekan ↻.")
                    .font(.system(size: 11))
                    .foregroundColor(.white.opacity(0.5))
                    .frame(maxWidth: .infinity)
                    .padding(.top, 40)
            }
            LazyVGrid(columns: Self.gridColumns, spacing: 10) {
                ForEach(model.apps) { app in
                    let id = SourceID.app(app.id)
                    let opens = model.hasChildren(app)
                    // Aplikasi dengan beberapa jendela / tab dibuka dulu; selain itu langsung dipilih.
                    sourceCard(selected: model.selectedSource.map { belongs($0, to: app) } ?? false,
                               image: model.thumbnail(id), icon: appIcon(app), title: app.name,
                               badge: opens ? appBadge(app) : nil) {
                        if opens { model.openedApp = app.id } else { model.selectedSource = id }
                    }
                }
            }
            .padding(8)
        }
    }

    private func appBadge(_ app: AppItem) -> String {
        if let source = model.tabSource(for: app) { return "\(source.tabs.count) tab" }
        if app.windows.count > 1 { return "\(app.windows.count) jendela" }
        return "Buka"
    }

    /// Apakah sumber yang dipilih ada di dalam aplikasi ini (aplikasinya, jendelanya, atau tabnya).
    private func belongs(_ source: SourceID, to app: AppItem) -> Bool {
        switch source {
        case .app(let pid): return pid == app.id
        case .window(let wid): return app.windows.contains { $0.id == wid }
        case .tab(let bundle, _): return bundle == (model.tabSource(for: app)?.key ?? app.bundleID)
        case .display: return false
        }
    }

    // MARK: Isi satu aplikasi: seluruh aplikasi, jendela-jendelanya, dan tab (browser)

    private func appDetail(_ app: AppItem) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 6) {
                Button { model.openedApp = nil } label: {
                    HStack(spacing: 3) {
                        Image(systemName: "chevron.left").font(.system(size: 10, weight: .semibold))
                        Text("Aplikasi").font(.system(size: 11))
                    }
                    .foregroundColor(.white.opacity(0.7))
                    .padding(.vertical, 4).padding(.horizontal, 4)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                Spacer(minLength: 12)
                appIcon(app).frame(width: 14, height: 14)
                Text(app.name).font(.system(size: 12, weight: .semibold)).lineLimit(1)
            }
            .padding(.horizontal, 10).padding(.top, 8).padding(.bottom, 6)

            ScrollView {
                VStack(alignment: .leading, spacing: 8) {
                    if let source = model.tabSource(for: app) {
                        tabsSection(source.tabs, key: source.key)
                    } else if Browsers.isChromium(app.bundleID) {
                        connectBox(app)
                    }

                    sectionLabel("Jendela")
                    LazyVGrid(columns: Self.gridColumns, spacing: 10) {
                        let whole = SourceID.app(app.id)
                        sourceCard(selected: model.selectedSource == whole, image: model.thumbnail(whole),
                                   icon: appIcon(app), title: "Seluruh \(app.name)") {
                            model.selectedSource = whole
                        }
                        ForEach(app.windows) { window in
                            let id = SourceID.window(window.id)
                            sourceCard(selected: model.selectedSource == id, image: model.thumbnail(id),
                                       icon: symbol("macwindow"), title: window.title) {
                                model.selectedSource = id
                            }
                        }
                    }
                }
                .padding(8)
            }
        }
    }

    private func tabsSection(_ tabs: [BrowserTab], key: String) -> some View {
        let windowIDs = tabs.map(\.windowID).reduce(into: [Int]()) { if !$0.contains($1) { $0.append($1) } }
        return VStack(alignment: .leading, spacing: 4) {
            sectionLabel("Tab · \(tabs.count)")
            ForEach(Array(windowIDs.enumerated()), id: \.element) { index, windowID in
                let inWindow = tabs.filter { $0.windowID == windowID }
                if windowIDs.count > 1 {
                    Text("Jendela \(index + 1) · \(inWindow.count) tab")
                        .font(.system(size: 9, weight: .semibold))
                        .foregroundColor(.white.opacity(0.4))
                        .padding(.leading, 4).padding(.top, index == 0 ? 0 : 4)
                }
                ForEach(inWindow) { tab in tabRow(tab, bundleID: key) }
            }
            Text("Tab dari profil Chrome lain belum muncul? Pasang ekstensi Memoir di profil itu juga.")
                .font(.system(size: 9))
                .foregroundColor(.white.opacity(0.35))
                .padding(.leading, 4).padding(.top, 2)
        }
    }

    private func tabRow(_ tab: BrowserTab, bundleID: String) -> some View {
        let id = SourceID.tab(bundleID: bundleID, tabID: tab.id)
        let selected = model.selectedSource == id
        return Button { model.selectedSource = id } label: {
            HStack(spacing: 8) {
                favicon(tab).frame(width: 14, height: 14)
                VStack(alignment: .leading, spacing: 1) {
                    Text(tab.title).font(.system(size: 12)).lineLimit(1)
                    Text(tab.host).font(.system(size: 10)).foregroundColor(.white.opacity(0.45)).lineLimit(1)
                }
                Spacer(minLength: 0)
                if tab.audible {
                    Image(systemName: "speaker.wave.2.fill").font(.system(size: 9)).foregroundColor(.white.opacity(0.6))
                }
                if tab.active {
                    Text("aktif")
                        .font(.system(size: 9, weight: .semibold))
                        .foregroundColor(.white.opacity(0.6))
                        .padding(.horizontal, 6).padding(.vertical, 2)
                        .background(Capsule().stroke(Color.white.opacity(0.25), lineWidth: 0.5))
                }
                Image(systemName: selected ? "checkmark.circle.fill" : "circle")
                    .font(.system(size: 12))
                    .foregroundColor(selected ? .green : .white.opacity(0.3))
            }
            .padding(.horizontal, 8).padding(.vertical, 5)
            .background(RoundedRectangle(cornerRadius: 7)
                .fill(selected ? Color.white.opacity(0.14) : Color.white.opacity(0.03)))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    @ViewBuilder
    private func favicon(_ tab: BrowserTab) -> some View {
        if let url = tab.favIconURL {
            AsyncImage(url: url) { image in
                image.resizable().interpolation(.high)
            } placeholder: {
                symbol("globe")
            }
        } else {
            symbol("globe")
        }
    }

    /// Kartu bergambar: thumbnail live di atas, ikon + nama di bawah.
    private func sourceCard(selected: Bool, image: NSImage?, icon: AnyView, title: String,
                            badge: String? = nil, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            VStack(alignment: .leading, spacing: 5) {
                ZStack(alignment: .bottomTrailing) {
                    ZStack {
                        Color.white.opacity(0.06)
                        if let image {
                            Image(nsImage: image).resizable().aspectRatio(contentMode: .fit)
                                .transition(.opacity)
                        } else {
                            icon.frame(width: 28, height: 28).opacity(0.6)
                                .transition(.opacity)
                        }
                    }
                    .animation(.easeOut(duration: 0.25), value: image != nil)
                    .frame(maxWidth: .infinity)
                    .frame(height: 96)
                    .clipShape(RoundedRectangle(cornerRadius: 7))
                    .overlay(RoundedRectangle(cornerRadius: 7)
                        .strokeBorder(selected ? Color.green : Color.white.opacity(0.08), lineWidth: selected ? 2 : 1))
                    .scaleEffect(selected ? 1 : 0.985)
                    .animation(.spring(response: 0.25, dampingFraction: 0.8), value: selected)

                    if let badge {
                        HStack(spacing: 2) {
                            Text(badge)
                            Image(systemName: "chevron.right")
                        }
                        .font(.system(size: 9, weight: .semibold))
                        .padding(.horizontal, 6).padding(.vertical, 3)
                        .background(Capsule().fill(Color.black.opacity(0.75)))
                        .padding(5)
                    }
                }
                HStack(spacing: 5) {
                    icon.frame(width: 14, height: 14)
                    Text(title).font(.system(size: 11, weight: .medium)).lineLimit(1)
                }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    /// Browser belum tersambung: penjelasan + tombol Hubungkan.
    private func connectBox(_ app: AppItem) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Tab \(app.name) belum tersambung. Pastikan ekstensi Memoir (folder ChromeExtension) terpasang, lalu klik Hubungkan.")
                .font(.system(size: 10))
                .foregroundColor(.white.opacity(0.6))
                .fixedSize(horizontal: false, vertical: true)
            VStack(alignment: .leading, spacing: 2) {
                ForEach(model.bridgeInfo, id: \.self) { line in
                    Text(line)
                        .font(.system(size: 9, design: .monospaced))
                        .foregroundColor(.white.opacity(0.45))
                        .lineLimit(1)
                }
            }
            Button { model.reconnectBridge() } label: {
                HStack(spacing: 5) {
                    Image(systemName: "link").font(.system(size: 10, weight: .semibold))
                    Text("Hubungkan").font(.system(size: 11, weight: .semibold))
                }
                .padding(.horizontal, 10).padding(.vertical, 5)
                .background(RoundedRectangle(cornerRadius: 7).fill(Color.accentColor))
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
        }
        .padding(8)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 7).fill(Color.white.opacity(0.06)))
    }

    private func noteBox(_ text: String) -> some View {
        Text(text)
            .font(.system(size: 10))
            .foregroundColor(.white.opacity(0.6))
            .padding(8)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(RoundedRectangle(cornerRadius: 7).fill(Color.white.opacity(0.06)))
    }

    private func sectionLabel(_ text: String) -> some View {
        Text(text.uppercased())
            .font(.system(size: 9, weight: .semibold))
            .foregroundColor(.white.opacity(0.4))
            .padding(.horizontal, 4)
            .padding(.top, 2)
    }

    private func symbol(_ name: String) -> AnyView {
        AnyView(Image(systemName: name)
            .font(.system(size: 11))
            .foregroundColor(.white.opacity(0.75)))
    }

    private func appIcon(_ app: AppItem) -> AnyView {
        guard let icon = app.icon else { return symbol("app") }
        return AnyView(Image(nsImage: icon).resizable().interpolation(.high))
    }

    // MARK: - Daftar rekaman

    /// Daftar rekaman, atau detail satu rekaman (player + penanda + potong) bila dibuka.
    @ViewBuilder
    private var libraryContent: some View {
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
                Text("Rekaman").font(.system(size: 14, weight: .semibold))
                Spacer(minLength: 0)
                HStack(spacing: 2) {
                    ForEach(LibraryFilter.allCases) { filter in
                        let on = model.libraryFilter == filter
                        Button { model.libraryFilter = filter } label: {
                            Text(filter.rawValue)
                                .font(.system(size: 10, weight: .semibold))
                                .foregroundColor(on ? .white : .white.opacity(0.5))
                                .padding(.horizontal, 8).padding(.vertical, 4)
                                .background(RoundedRectangle(cornerRadius: 6)
                                    .fill(on ? Color.white.opacity(0.18) : Color.clear))
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(2)
                .background(RoundedRectangle(cornerRadius: 8).fill(Color.white.opacity(0.06)))
                Button { model.openFolder() } label: {
                    Image(systemName: "folder").font(.system(size: 11))
                        .padding(5).contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help("Buka folder ~/Movies/Memoir")
            }

            // Pencarian berdasarkan nama file (tanggal, jam, "audio", "memo", dll).
            HStack(spacing: 6) {
                Image(systemName: "magnifyingglass").font(.system(size: 11)).foregroundColor(.white.opacity(0.5))
                TextField("Cari rekaman", text: $model.librarySearch)
                    .textFieldStyle(.plain)
                    .font(.system(size: 12))
                if !model.librarySearch.isEmpty {
                    Button { model.librarySearch = "" } label: {
                        Image(systemName: "xmark.circle.fill").font(.system(size: 11))
                            .foregroundColor(.white.opacity(0.5))
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(.horizontal, 9).padding(.vertical, 6)
            .background(RoundedRectangle(cornerRadius: 8).fill(Color.white.opacity(0.07)))

            ScrollView {
                LazyVStack(spacing: 4) {
                    if model.filteredLibrary.isEmpty {
                        Text(!model.librarySearch.isEmpty ? "Tidak ada rekaman yang cocok."
                             : model.libraryFilter == .semua ? "Belum ada rekaman."
                             : "Belum ada rekaman \(model.libraryFilter.rawValue.lowercased()).")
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
            .background(RoundedRectangle(cornerRadius: 9).fill(Color.white.opacity(0.05)))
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
            .buttonStyle(.plain)
            .help(file.isAudio ? (playing ? "Berhenti" : "Putar") : "Buka video")

            VStack(alignment: .leading, spacing: 3) {
                MarqueeText(text: file.title, font: .system(size: 12, weight: .medium), color: .white)
                HStack(spacing: 5) {
                    Image(systemName: file.isAudio ? "waveform" : "film").font(.system(size: 9))
                    Text(Self.libraryMeta(file)).font(.system(size: 10))
                    if file.markerCount > 0 {
                        Label("\(file.markerCount)", systemImage: "mappin")
                            .font(.system(size: 9, weight: .semibold))
                            .foregroundColor(.green)
                    }
                }
                .foregroundColor(.white.opacity(0.5))
                if playing {
                    ProgressView(value: model.playProgress)
                        .progressViewStyle(.linear)
                        .tint(.accentColor)
                        .controlSize(.mini)
                        .transition(.opacity)
                }
            }
            .contentShape(Rectangle())
            .onTapGesture { model.openedRecording = file }
            .help("Buka: putar, lompat ke penanda, potong")

            if confirmDelete == file.url {
                // Konfirmasi di baris itu sendiri (tidak pakai dialog).
                HStack(spacing: 4) {
                    Button { confirmDelete = nil } label: {
                        Text("Batal").font(.system(size: 10, weight: .semibold))
                            .padding(.horizontal, 8).padding(.vertical, 5)
                            .background(RoundedRectangle(cornerRadius: 6).fill(Color.white.opacity(0.12)))
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    Button {
                        confirmDelete = nil
                        model.delete(file)
                    } label: {
                        Text("Hapus").font(.system(size: 10, weight: .semibold))
                            .padding(.horizontal, 8).padding(.vertical, 5)
                            .background(RoundedRectangle(cornerRadius: 6).fill(Color.red))
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .help("Pindahkan ke Trash")
                }
                .transition(.opacity.combined(with: .move(edge: .trailing)))
            } else {
                HStack(spacing: 0) {
                    Button { model.reveal(file) } label: {
                        Image(systemName: "folder").font(.system(size: 11))
                            .padding(6).contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .help("Tampilkan di Finder")
                    Button { confirmDelete = file.url } label: {
                        Image(systemName: "trash").font(.system(size: 11))
                            .foregroundColor(.white.opacity(0.7))
                            .padding(6).contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .help("Hapus (pindahkan ke Trash)")
                }
                .transition(.opacity)
            }
        }
        .padding(.horizontal, 8).padding(.vertical, 6)
        .background(RoundedRectangle(cornerRadius: 8)
            .fill(confirmDelete == file.url ? Color.red.opacity(0.14)
                  : playing ? Color.white.opacity(0.1) : Color.white.opacity(0.04)))
        .animation(.easeOut(duration: 0.18), value: playing)
        .animation(.easeOut(duration: 0.18), value: confirmDelete)
    }

    private static let libraryDate: DateFormatter = {
        let f = DateFormatter()
        f.locale = Locale(identifier: "id_ID")
        f.dateFormat = "d MMM, HH.mm"
        return f
    }()

    private static func libraryMeta(_ file: RecordingFile) -> String {
        var parts = [libraryDate.string(from: file.date)]
        if let d = file.duration {
            let t = Int(d.rounded())
            parts.append(t >= 3600 ? String(format: "%d:%02d:%02d", t / 3600, (t / 60) % 60, t % 60)
                                   : String(format: "%d:%02d", t / 60, t % 60))
        }
        parts.append(ByteCountFormatter.string(fromByteCount: file.size, countStyle: .file))
        parts.append(file.url.pathExtension.uppercased())
        return parts.joined(separator: " · ")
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
            Button { model.stop() } label: {
                Text("Batal")
                    .font(.system(size: 13, weight: .semibold))
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 9)
                    .background(RoundedRectangle(cornerRadius: 10).fill(Color.white.opacity(0.18)))
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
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
                HStack(spacing: 2) {
                    ForEach(VideoResolution.allCases) { option in
                        let on = model.resolution == option
                        Button { model.resolution = option } label: {
                            Text(option.title)
                                .font(.system(size: 10, weight: .semibold))
                                .foregroundColor(on ? .white : .white.opacity(0.5))
                                .padding(.horizontal, 7).padding(.vertical, 4)
                                .background(RoundedRectangle(cornerRadius: 6)
                                    .fill(on ? Color.white.opacity(0.18) : Color.clear))
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(2)
                .background(RoundedRectangle(cornerRadius: 8).fill(Color.white.opacity(0.06)))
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
        Button { model.onlineMic.toggle() } label: {
            Image(systemName: model.onlineMic ? "mic.fill" : "mic.slash.fill")
                .frame(width: 18)
                .padding(.vertical, 9)
                .padding(.horizontal, 14)
                .foregroundColor(model.onlineMic ? .white : .white.opacity(0.5))
                .background(RoundedRectangle(cornerRadius: 10)
                    .fill(model.onlineMic ? Color.accentColor : Color.white.opacity(0.12)))
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help(model.onlineMic ? "Mic ikut direkam — klik untuk mematikan" : "Mic tidak direkam — klik untuk ikut merekam suara Anda")
    }

    private var recordingContent: some View {
        VStack(alignment: .leading, spacing: 12) {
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
                Label(model.activeAudioOnly && model.activeMode == .tab ? "Online · audio" : model.activeMode.title,
                      systemImage: model.activeAudioOnly && model.activeMode == .tab ? "waveform" : model.activeMode.icon)
                    .font(.system(size: 11))
                    .foregroundColor(.white.opacity(0.6))
                    .fixedSize()
            }
            HStack(spacing: 8) {
                pauseButton
                if model.activeUsesMic { micButton(compact: true) }
                Button { model.stop() } label: {
                    HStack(spacing: 6) {
                        Image(systemName: "stop.fill")
                        Text("Stop & Simpan").font(.system(size: 13, weight: .semibold))
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 9)
                    .background(RoundedRectangle(cornerRadius: 10).fill(Color.white.opacity(0.18)))
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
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

    private var micPicker: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text("Mikrofon")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundColor(.white.opacity(0.7))
                Spacer()
                Text("\(model.selectedMicIDs.count) dipilih")
                    .font(.system(size: 10))
                    .foregroundColor(.white.opacity(0.5))
                Button { model.resetMics() } label: {
                    Image(systemName: "arrow.counterclockwise").font(.system(size: 11))
                        .rotationEffect(.degrees(Double(model.micScanID) * -360))
                        .animation(.easeInOut(duration: 0.5), value: model.micScanID)
                        .padding(4).contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help("Kembali ke mic default saja")
            }

            ScrollView {
                VStack(spacing: 3) {
                    if model.mics.isEmpty {
                        Text("Tidak ada mikrofon ditemukan.")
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
                                    Text("Default")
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
                        .buttonStyle(.plain)
                    }
                }
                .padding(3)
                .animation(.easeOut(duration: 0.15), value: model.selectedMicIDs)
            }
            .frame(height: model.micListHeight)
            .background(RoundedRectangle(cornerRadius: 9).fill(Color.white.opacity(0.05)))

            if model.selectedMicIDs.count > 1 {
                HStack(spacing: 6) {
                    Text("Hasil")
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
                        .buttonStyle(.plain)
                    }
                }
            }
        }
    }

    private var pauseButton: some View {
        Button { model.togglePause() } label: {
            HStack(spacing: 6) {
                Image(systemName: model.isPaused ? "play.fill" : "pause.fill")
                Text(model.isPaused ? "Lanjut" : "Jeda").font(.system(size: 13, weight: .semibold))
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 9)
            .background(RoundedRectangle(cornerRadius: 10)
                .fill(model.isPaused ? Color.orange.opacity(0.85) : Color.white.opacity(0.18)))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    private func micButton(compact: Bool) -> some View {
        Button { model.toggleMute() } label: {
            HStack(spacing: 6) {
                Image(systemName: model.isMuted ? "mic.slash.fill" : "mic.fill")
                if !compact {
                    Text(model.isMuted ? "Unmute" : "Mute").font(.system(size: 13, weight: .semibold))
                }
            }
            .frame(maxWidth: compact ? nil : .infinity)
            .padding(.vertical, 9)
            .padding(.horizontal, compact ? 14 : 0)
            .background(RoundedRectangle(cornerRadius: 10)
                .fill(model.isMuted ? Color.orange.opacity(0.85) : Color.white.opacity(0.18)))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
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
