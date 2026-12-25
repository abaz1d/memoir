import SwiftUI

/// Pesan status yang sudah dipilah: rekaman tersimpan, peringatan, atau sekadar kabar.
enum Notice: Equatable {
    /// `note` = keterangan tambahan yang menyertai penyimpanan (mis. ada mic yang gagal).
    case saved([URL], note: String?)
    case warning(String)
    case info(String)

    init(message: String, files: [URL]) {
        if !files.isEmpty {
            let names = files.map(\.lastPathComponent)
            let base = files.count == 1 ? L10n.savedSingleMessage(names[0])
                : L10n.savedMultipleMessage(count: files.count, list: names.joined(separator: ", "))
            if message.hasPrefix(base) {
                let note = message.dropFirst(base.count).trimmingCharacters(in: .whitespaces)
                self = .saved(files, note: note.isEmpty ? nil : note)
                return
            }
        }
        let lower = message.lowercased()
        self = Self.warningWords.contains { lower.contains($0) } ? .warning(message) : .info(message)
    }

    private static let warningWords = [
        "gagal", "berhenti", "belum", "izin", "dipakai", "tidak",
        "failed", "stopped", "not ", "permission", "disabled", "no ",
        "allow", "cannot", "can't", "cancelled", "canceled", "lost", "empty", "select ",
    ]

    /// Berapa lama tampil sebelum hilang sendiri; nil = tetap ada sampai ditutup.
    var lifetime: Double? {
        switch self {
        case .saved(_, let note): return note == nil ? 9 : nil
        case .info: return 5
        case .warning: return nil
        }
    }

    /// Versi singkat untuk notch yang sedang tertutup.
    var peekText: String {
        switch self {
        case .saved(let files, let note): return L10n.noticeSaved(files.count) + "\n" + (note ?? Self.title(of: files))
        case .warning(let text), .info(let text): return text
        }
    }

    static func title(of files: [URL]) -> String {
        files.map { RecordingFile(url: $0, date: .distantPast, size: 0).displayTitle }.joined(separator: ", ")
    }
}

extension RecorderModel {
    var notice: Notice? { message.map { Notice(message: $0, files: lastFiles) } }

    /// Buka rekaman yang baru tersimpan langsung di halaman detailnya.
    func openSaved(_ url: URL) {
        let size = (try? url.resourceValues(forKeys: [.fileSizeKey]))?.fileSize ?? 0
        let file = RecordingFile(url: url, date: Date(), size: Int64(size),
                                 markerCount: MarkerStore.count(for: url), hasTranscript: TranscriptStore.exists(for: url))
        message = nil
        showingLibrary = true
        detailTab = file.hasTranscript ? .transkrip : .putar
        openedRecording = file
    }
}

/// Kartu pesan di bagian bawah panel.
struct NoticeCard: View {
    @ObservedObject var model: RecorderModel
    let notice: Notice
    @State private var remaining = 1.0
    @State private var hovered = false
    @State private var arrived = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        HStack(spacing: 12) {
            badge
            words.frame(maxWidth: .infinity, alignment: .leading)
            HStack(spacing: 6) {
                actions
                closeButton
            }
        }
        .padding(.leading, 11).padding(.trailing, 9).padding(.vertical, 9)
        .background(RoundedRectangle(cornerRadius: 24, style: .continuous).fill(Color.white.opacity(0.085)))
        .overlay {
            // Tepinya menyala sebentar saat rekaman tersimpan.
            if case .saved = notice {
                RoundedRectangle(cornerRadius: 24, style: .continuous)
                    .strokeBorder(LinearGradient(colors: [WaveInk.cyan, WaveInk.blue, WaveInk.violet, WaveInk.coral],
                                                 startPoint: .leading, endPoint: .trailing), lineWidth: 1.6)
                    .opacity(arrived ? 0 : 1)
                    .animation(.easeOut(duration: 1.1).delay(0.35), value: arrived)
                    .allowsHitTesting(false)
            }
        }
        .onHover { hovered = $0 }
        .onAppear { arrived = true }
        .task { await countDown() }
        .accessibilityElement(children: .contain)
    }

    private var isWarning: Bool {
        if case .warning = notice { return true }
        return false
    }

    private var badge: some View {
        ZStack {
            Circle().fill(Color.white.opacity(isWarning ? 0.16 : 1))
            if isWarning {
                Image(systemName: "exclamationmark")
                    .font(.system(size: 14, weight: .bold))
                    .rotationEffect(.degrees(arrived || reduceMotion ? 0 : 28))
                    .animation(.spring(response: 0.35, dampingFraction: 0.32).delay(0.12), value: arrived)
            } else {
                CheckStroke()
                    .trim(from: 0, to: arrived ? 1 : 0)
                    .stroke(Color.black, style: StrokeStyle(lineWidth: 2.6, lineCap: .round, lineJoin: .round))
                    .frame(width: 14, height: 11)
                    .animation(reduceMotion ? nil : .easeOut(duration: 0.32).delay(0.2), value: arrived)
            }
        }
        .frame(width: 32, height: 32)
        .scaleEffect(arrived || reduceMotion ? 1 : 0.4)
        .animation(.spring(response: 0.4, dampingFraction: 0.58).delay(0.05), value: arrived)
        .accessibilityHidden(true)
    }

    @ViewBuilder
    private var words: some View {
        switch notice {
        case .saved(let files, let note):
            VStack(alignment: .leading, spacing: 1) {
                Text(L10n.noticeSaved(files.count)).font(.system(size: 13, weight: .semibold))
                if let note {
                    Text(note)
                        .font(.system(size: 11))
                        .foregroundColor(.white.opacity(0.75))
                        .lineLimit(2)
                        .fixedSize(horizontal: false, vertical: true)
                } else {
                    MarqueeText(text: Notice.title(of: files), font: .system(size: 11), color: .white.opacity(0.66))
                }
            }
        case .warning(let text), .info(let text):
            Text(text)
                .font(.system(size: 12, weight: .medium))
                .foregroundColor(.white.opacity(0.92))
                .lineLimit(3)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    @ViewBuilder
    private var actions: some View {
        if case .saved(let files, _) = notice, let first = files.first {
            if model.phase == .idle {
                PanelPill(title: L10n.noticeOpen, on: true, height: 32) {
                    withAnimation(Motion.spring) { model.openSaved(first) }
                }
            }
            RoundIconButton(icon: "folder", label: L10n.revealInFinder, size: 32) {
                NSWorkspace.shared.activateFileViewerSelecting(files)
            }
        }
    }

    /// Cincin di sekeliling ✕ menyusut sampai pesannya hilang; berhenti selama kursor ada di kartu.
    private var closeButton: some View {
        Button { dismiss() } label: {
            Image(systemName: "xmark")
                .font(.system(size: 10, weight: .bold))
                .foregroundColor(.white.opacity(0.8))
                .frame(width: 32, height: 32)
                .overlay {
                    if notice.lifetime != nil {
                        Circle()
                            .trim(from: 0, to: remaining)
                            .stroke(Color.white.opacity(0.45), style: StrokeStyle(lineWidth: 1.6, lineCap: .round))
                            .rotationEffect(.degrees(-90))
                            .padding(3)
                    }
                }
                .contentShape(Circle())
        }
        .buttonStyle(.notch)
        .accessibilityLabel(L10n.dismissBannerA11y)
        .tip(L10n.dismissBannerA11y)
    }

    private func dismiss() {
        withAnimation(Motion.spring) { model.message = nil }
    }

    private func countDown() async {
        guard let lifetime = notice.lifetime else { return }
        let step = 0.1
        while remaining > 0 {
            try? await Task.sleep(nanoseconds: UInt64(step * 1_000_000_000))
            guard !Task.isCancelled else { return }
            if hovered { continue }
            withAnimation(.linear(duration: step)) { remaining = max(remaining - step / lifetime, 0) }
        }
        dismiss()
    }
}

private struct CheckStroke: Shape {
    func path(in rect: CGRect) -> Path {
        var path = Path()
        path.move(to: CGPoint(x: rect.minX, y: rect.minY + rect.height * 0.55))
        path.addLine(to: CGPoint(x: rect.minX + rect.width * 0.36, y: rect.maxY))
        path.addLine(to: CGPoint(x: rect.maxX, y: rect.minY))
        return path
    }
}
