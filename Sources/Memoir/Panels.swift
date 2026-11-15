import AppKit
import AVFoundation
import AVKit
import SwiftUI

// MARK: - Titik merah berkedip

/// Indikator rekam yang berdenyut pelan. `active = false` -> diam (mis. saat jeda).
struct BlinkingDot: View {
    var color: Color = .red
    var size: CGFloat = 8
    var active = true

    @State private var dim = false

    var body: some View {
        Circle()
            .fill(color)
            .frame(width: size, height: size)
            .opacity(active && dim ? 0.25 : 1)
            .animation(active ? .easeInOut(duration: 0.7).repeatForever(autoreverses: true) : .easeOut(duration: 0.2),
                       value: dim)
            .onAppear { dim = true }
    }
}

// MARK: - Pengaturan

struct SettingsPanel: View {
    @ObservedObject var model: RecorderModel

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("Pengaturan").font(.system(size: 14, weight: .semibold))
                Spacer(minLength: 0)
            }
            .frame(height: 24)

            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    section("Rekaman") {
                        toggle("Notch ikut terekam",
                               detail: "Panel Memoir terlihat di video Layar penuh.",
                               isOn: $model.notchInRecording)
                        toggle("Nama file dari judul",
                               detail: "Contoh: Memoir 2026-11-15 22.30.15 · Weekly Sync (Google Meet).mp4",
                               isOn: $model.autoName)
                    }
                    section("Saat merekam") {
                        toggle("Indikator berkedip", detail: "Titik merah di notch berdenyut pelan.",
                               isOn: $model.blinkIndicator)
                        toggle("Peringatan mic ter-mute",
                               detail: "Notch berkedip bila Anda bicara lebih dari 1 detik saat mic mute.",
                               isOn: $model.mutedAlert)
                        info("Tandai momen penting: klik dua kali notch, tombol pin, atau ⌘⇧M.")
                    }
                    section("Shortcut global") {
                        toggle("Aktifkan shortcut", detail: "Bekerja di aplikasi apa pun, tanpa membuka notch.",
                               isOn: $model.shortcutsEnabled)
                        if model.shortcutsEnabled {
                            VStack(spacing: 4) {
                                ForEach(HotKeys.Action.allCases, id: \.self) { action in
                                    HStack {
                                        Text(action.title).font(.system(size: 11))
                                        Spacer()
                                        if model.failedShortcuts.contains(action) {
                                            Text("dipakai aplikasi lain")
                                                .font(.system(size: 9))
                                                .foregroundColor(.orange)
                                        }
                                        Text(HotKeys.combos[action]?.display ?? "")
                                            .font(.system(size: 11, weight: .semibold, design: .rounded))
                                            .padding(.horizontal, 6).padding(.vertical, 2)
                                            .background(RoundedRectangle(cornerRadius: 5).fill(Color.white.opacity(0.12)))
                                    }
                                }
                            }
                        }
                    }
                    section("Folder") {
                        Button { model.openFolder() } label: {
                            Label("Buka ~/Movies/Memoir", systemImage: "folder")
                                .font(.system(size: 11, weight: .medium))
                                .padding(.horizontal, 10).padding(.vertical, 5)
                                .background(Capsule().fill(Color.white.opacity(0.12)))
                        }
                        .buttonStyle(.plain)
                    }
                    // Versi & pembuat, diambil dari Info.plist.
                    Text("Memoir \(Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "") · dibuat oleh Abdul Aziz")
                        .font(.system(size: 10))
                        .foregroundColor(.white.opacity(0.4))
                        .frame(maxWidth: .infinity)
                        .padding(.top, 4)
                }
                .padding(12)
            }
            // Mengisi sisa tinggi sampai footer: tidak ada celah kosong di atas footer.
            .frame(maxHeight: .infinity)
            .background(RoundedRectangle(cornerRadius: 9).fill(Color.white.opacity(0.05)))
        }
        .frame(maxHeight: .infinity, alignment: .top)
    }

    private func section<Content: View>(_ title: String, @ViewBuilder _ content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(title.uppercased())
                .font(.system(size: 9, weight: .semibold))
                .foregroundColor(.white.opacity(0.4))
            content()
        }
    }

    private func toggle(_ title: String, detail: String, isOn: Binding<Bool>) -> some View {
        HStack(alignment: .top, spacing: 10) {
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.system(size: 12, weight: .medium))
                Text(detail)
                    .font(.system(size: 10))
                    .foregroundColor(.white.opacity(0.5))
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 8)
            Toggle("", isOn: isOn).toggleStyle(.switch).labelsHidden().controlSize(.small)
        }
    }

    private func info(_ text: String) -> some View {
        Text(text)
            .font(.system(size: 10))
            .foregroundColor(.white.opacity(0.55))
            .fixedSize(horizontal: false, vertical: true)
    }
}

// MARK: - Detail rekaman: player mini, penanda, potong awal/akhir

/// Tampilan video dari AVPlayer, tanpa kontrol bawaan (kontrol dibuat sendiri di bawahnya).
struct PlayerSurface: NSViewRepresentable {
    let player: AVPlayer

    func makeNSView(context: Context) -> AVPlayerView {
        let view = AVPlayerView()
        view.controlsStyle = .none
        view.videoGravity = .resizeAspect
        view.player = player
        return view
    }

    func updateNSView(_ view: AVPlayerView, context: Context) {
        if view.player !== player { view.player = player }
    }
}

struct RecordingDetailView: View {
    @ObservedObject var model: RecorderModel
    let file: RecordingFile

    private var playable: Bool { RecorderModel.isPlayable(file.url) }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 6) {
                Button { model.openedRecording = nil } label: {
                    HStack(spacing: 3) {
                        Image(systemName: "chevron.left").font(.system(size: 10, weight: .semibold))
                        Text("Rekaman").font(.system(size: 11))
                    }
                    .foregroundColor(.white.opacity(0.7))
                    .padding(.vertical, 4)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                Spacer(minLength: 12)
                MarqueeText(text: file.title, font: .system(size: 12, weight: .semibold), color: .white)
                    .frame(maxWidth: 260)
            }

            if playable {
                playerArea
                transport
                markersRow
                trimArea
            } else {
                VStack(spacing: 10) {
                    Image(systemName: "film").font(.system(size: 22)).foregroundColor(.white.opacity(0.5))
                    Text("Format \(file.url.pathExtension.uppercased()) tidak bisa diputar atau dipotong di Memoir.")
                        .font(.system(size: 11))
                        .foregroundColor(.white.opacity(0.6))
                        .multilineTextAlignment(.center)
                    Button { NSWorkspace.shared.open(file.url) } label: {
                        Text("Buka di aplikasi lain")
                            .font(.system(size: 11, weight: .semibold))
                            .padding(.horizontal, 12).padding(.vertical, 6)
                            .background(Capsule().fill(Color.white.opacity(0.14)))
                    }
                    .buttonStyle(.plain)
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical, 40)
            }
            Spacer(minLength: 0)
        }
        .frame(height: 500, alignment: .top)
    }

    // Video: gambar; audio: ikon gelombang.
    @ViewBuilder
    private var playerArea: some View {
        ZStack {
            RoundedRectangle(cornerRadius: 9).fill(Color.white.opacity(0.05))
            if !file.isAudio, let player = model.detailPlayer {
                PlayerSurface(player: player)
                    .clipShape(RoundedRectangle(cornerRadius: 9))
            } else {
                Image(systemName: "waveform")
                    .font(.system(size: 34))
                    .foregroundColor(.white.opacity(model.detailPlaying ? 0.85 : 0.4))
            }
        }
        .frame(height: file.isAudio ? 70 : 200)
        .onTapGesture { model.toggleDetailPlay() }
    }

    private var transport: some View {
        VStack(spacing: 4) {
            HStack(spacing: 10) {
                Button { model.toggleDetailPlay() } label: {
                    Image(systemName: model.detailPlaying ? "pause.fill" : "play.fill")
                        .font(.system(size: 12))
                        .frame(width: 30, height: 30)
                        .background(Circle().fill(Color.white.opacity(0.14)))
                        .contentShape(Circle())
                }
                .buttonStyle(.plain)
                Slider(value: Binding(get: { model.detailTime },
                                      set: { model.seekDetail(to: $0) }),
                       in: 0...max(model.detailDuration, 0.1))
                    .controlSize(.small)
                Text("\(Marker.format(model.detailTime)) / \(Marker.format(model.detailDuration))")
                    .font(.system(size: 10).monospacedDigit())
                    .foregroundColor(.white.opacity(0.6))
                    .fixedSize()
            }
            // Titik-titik penanda di bawah garis waktu, seperti chapter.
            GeometryReader { geo in
                ForEach(model.detailMarkers) { marker in
                    Circle()
                        .fill(Color.green)
                        .frame(width: 5, height: 5)
                        .offset(x: 40 + (geo.size.width - 40 - 90) * CGFloat(marker.time / max(model.detailDuration, 0.1)) - 2.5)
                }
            }
            .frame(height: 5)
        }
    }

    private var markersRow: some View {
        VStack(alignment: .leading, spacing: 5) {
            Text("PENANDA · \(model.detailMarkers.count)")
                .font(.system(size: 9, weight: .semibold))
                .foregroundColor(.white.opacity(0.4))
            if model.detailMarkers.isEmpty {
                Text("Belum ada penanda. Saat merekam: klik dua kali notch atau ⌘⇧M.")
                    .font(.system(size: 10))
                    .foregroundColor(.white.opacity(0.45))
            } else {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 6) {
                        ForEach(model.detailMarkers) { marker in
                            Button { model.jump(to: marker) } label: {
                                HStack(spacing: 4) {
                                    Image(systemName: "mappin").font(.system(size: 9))
                                    Text(marker.timeText).font(.system(size: 10, weight: .semibold).monospacedDigit())
                                    if let label = marker.label {
                                        Text(label).font(.system(size: 10))
                                    }
                                }
                                .foregroundColor(.white)
                                .padding(.horizontal, 8).padding(.vertical, 4)
                                .background(Capsule().fill(Color.green.opacity(0.28)))
                                .contentShape(Capsule())
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }
            }
        }
    }

    // Potong awal/akhir tanpa re-encode.
    private var trimArea: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text("POTONG").font(.system(size: 9, weight: .semibold)).foregroundColor(.white.opacity(0.4))
                Spacer()
                Toggle("", isOn: $model.trimming).toggleStyle(.switch).labelsHidden().controlSize(.mini)
            }
            if model.trimming {
                trimSlider("Awal", value: $model.trimStart, range: 0...max(model.trimEnd - 1, 0.1))
                trimSlider("Akhir", value: $model.trimEnd,
                           range: min(model.trimStart + 1, model.detailDuration)...max(model.detailDuration, 0.1))
                HStack(spacing: 6) {
                    Text("Durasi baru \(Marker.format(max(model.trimEnd - model.trimStart, 0)))")
                        .font(.system(size: 10))
                        .foregroundColor(.white.opacity(0.55))
                    Spacer()
                    if model.trimBusy {
                        ProgressView().controlSize(.small).scaleEffect(0.7)
                    } else {
                        trimButton("Simpan baru", fill: Color.white.opacity(0.14)) { model.saveTrim(replace: false) }
                        trimButton("Ganti asli", fill: Color.red) { model.saveTrim(replace: true) }
                            .help("File asli dipindah ke Trash")
                    }
                }
            }
        }
        .padding(8)
        .background(RoundedRectangle(cornerRadius: 9).fill(Color.white.opacity(0.05)))
        .animation(.easeOut(duration: 0.18), value: model.trimming)
    }

    private func trimSlider(_ title: String, value: Binding<Double>, range: ClosedRange<Double>) -> some View {
        HStack(spacing: 8) {
            Text(title).font(.system(size: 10)).frame(width: 34, alignment: .leading)
            Slider(value: Binding(get: { value.wrappedValue },
                                  set: { value.wrappedValue = $0; model.seekDetail(to: $0) }),
                   in: range)
                .controlSize(.mini)
            Text(Marker.format(value.wrappedValue))
                .font(.system(size: 10).monospacedDigit())
                .foregroundColor(.white.opacity(0.6))
                .frame(width: 40, alignment: .trailing)
            Button { value.wrappedValue = min(max(model.detailTime, range.lowerBound), range.upperBound) } label: {
                Image(systemName: "scope").font(.system(size: 10))
                    .padding(4).contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help("Pakai posisi saat ini")
        }
    }

    private func trimButton(_ title: String, fill: Color, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title)
                .font(.system(size: 10, weight: .semibold))
                .padding(.horizontal, 9).padding(.vertical, 5)
                .background(RoundedRectangle(cornerRadius: 7).fill(fill))
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}
