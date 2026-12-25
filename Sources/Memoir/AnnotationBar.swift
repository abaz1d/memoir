import AppKit
import SwiftUI

// Alat gambar yang menyatu dengan notch. Isinya sama di tiga tempat:
// - Memoir tidak merekam: kapsul di antara panel dan dock (`AnnotationTray`).
// - Panel rekaman terbuka: tombol di baris kontrol yang melebar (`AnnotationInlineButton`).
// - Notch tertutup selagi menggambar: di kiri dan kanan notch (`AnnotationNotchTools`).

extension RecorderModel {
    static let annotationTrayHeight: CGFloat = 42
    /// Lebar tiap sisi notch saat alat gambarnya tampil di sana.
    static let annotationWing: CGFloat = 208

    /// Alat gambar sedang dipakai dan memang bisa dipakai sekarang.
    var showsAnnotationTools: Bool {
        isAnnotating && (phase == .idle || (phase == .recording && canAnnotateInRecording))
    }
}

extension AnnotationColor {
    var title: String {
        switch self {
        case .red: return L10n.colorRed
        case .blue: return L10n.colorBlue
        case .green: return L10n.colorGreen
        case .yellow: return L10n.colorYellow
        }
    }
}

/// Kursor, pena, kotak, panah. Penanda putihnya bergeser ke alat yang dipilih.
private struct AnnotationToolPicker: View {
    @ObservedObject var annotation: AnnotationModel
    var size = CGSize(width: 32, height: 30)
    @Namespace private var thumb

    var body: some View {
        HStack(spacing: 0) {
            ForEach(AnnotationTool.allCases) { item in
                let on = annotation.tool == item
                Button {
                    withAnimation(Motion.spring) {
                        if item == .pointer { annotation.selectPointer() } else { annotation.selectDrawingTool(item) }
                    }
                } label: {
                    Image(systemName: item.icon)
                        .font(.system(size: size.height >= 30 ? 13 : 12, weight: .semibold))
                        .foregroundColor(on ? .black : .white.opacity(0.85))
                        .frame(width: size.width, height: size.height)
                        .background {
                            if on {
                                Capsule().fill(Color.white.opacity(0.94)).matchedGeometryEffect(id: "tool", in: thumb)
                            }
                        }
                        .contentShape(Capsule())
                }
                .buttonStyle(.notch)
                .accessibilityLabel(item.title)
                .accessibilityAddTraits(on ? .isSelected : [])
                .tip(item.title)
            }
        }
    }
}

private struct AnnotationColorPicker: View {
    @ObservedObject var annotation: AnnotationModel
    var size = CGSize(width: 24, height: 30)

    var body: some View {
        HStack(spacing: 0) {
            ForEach(AnnotationColor.allCases) { item in
                let on = annotation.color == item
                Button {
                    withAnimation(Motion.spring) { annotation.selectColor(item) }
                } label: {
                    Circle()
                        .fill(item.swiftUIColor)
                        .frame(width: on ? 10 : 14, height: on ? 10 : 14)
                        .frame(width: 18, height: 18)
                        .overlay(Circle().strokeBorder(Color.white, lineWidth: 1.8).opacity(on ? 1 : 0))
                        .frame(width: size.width, height: size.height)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.notch)
                .accessibilityLabel(item.title)
                .accessibilityAddTraits(on ? .isSelected : [])
                .tip(item.title)
            }
        }
    }
}

/// Urungkan, hapus semua, dan selesai menggambar.
private struct AnnotationActions: View {
    @ObservedObject var annotation: AnnotationModel
    var size = CGSize(width: 28, height: 30)

    var body: some View {
        HStack(spacing: 0) {
            action(L10n.annotateUndo, enabled: annotation.canUndo) { annotation.undo() } icon: {
                Image(systemName: "arrow.uturn.backward").font(.system(size: 12, weight: .semibold))
            }
            action(L10n.annotateClear, enabled: annotation.hasStrokes) { annotation.clear() } icon: {
                BroomIcon(size: 14)
            }
            action(L10n.annotateClose, enabled: true) {
                withAnimation(Motion.spring) { annotation.deactivate(clearStrokes: true) }
            } icon: {
                Image(systemName: "xmark")
                    .font(.system(size: 9, weight: .bold))
                    .frame(width: 22, height: 22)
                    .background(Circle().fill(Color.white.opacity(0.18)))
            }
        }
    }

    private func action<Icon: View>(_ label: String, enabled: Bool, perform: @escaping () -> Void,
                                    @ViewBuilder icon: () -> Icon) -> some View {
        Button(action: perform) {
            icon()
                .frame(width: size.width, height: size.height)
                .contentShape(Rectangle())
        }
        .buttonStyle(.notch)
        .disabled(!enabled)
        .opacity(enabled ? 1 : 0.35)
        .accessibilityLabel(label)
        .tip(label)
    }
}

private struct AnnotationDivider: View {
    var body: some View {
        Rectangle().fill(Color.white.opacity(0.16)).frame(width: 1, height: 16).padding(.horizontal, 5)
    }
}

private struct AnnotationToolbar: View {
    let annotation: AnnotationModel

    var body: some View {
        HStack(spacing: 0) {
            AnnotationToolPicker(annotation: annotation)
            AnnotationDivider()
            AnnotationColorPicker(annotation: annotation)
            AnnotationDivider()
            AnnotationActions(annotation: annotation)
        }
        .foregroundColor(.white)
        .fixedSize()
        // Kanvas di bawahnya memakai kursor silang.
        .onHover { if $0 { NSCursor.arrow.set() } }
    }
}

/// Saat tidak merekam: kapsul di sela panel dan dock.
struct AnnotationTray: View {
    let annotation: AnnotationModel

    var body: some View {
        AnnotationToolbar(annotation: annotation)
            .padding(.horizontal, 7)
            .frame(height: RecorderModel.annotationTrayHeight)
            .background(Capsule().fill(Color.black))
            .hairline(Capsule())
    }
}

/// Saat merekam: tombol bulat yang melebar menjadi seluruh alatnya dan mendorong tombol di sebelahnya.
struct AnnotationInlineButton: View {
    @ObservedObject var model: RecorderModel

    var body: some View {
        let open = model.isAnnotating
        HStack(spacing: 0) {
            if open {
                AnnotationToolbar(annotation: model.annotation)
                    .padding(.horizontal, 5)
                    .transition(.asymmetric(
                        insertion: .opacity.combined(with: .scale(scale: 0.8, anchor: .leading)),
                        removal: .opacity.animation(.easeOut(duration: 0.08))))
            } else {
                Button { model.toggleAnnotation() } label: {
                    Image(systemName: "scribble.variable")
                        .font(.system(size: 13, weight: .semibold))
                        .frame(width: 36, height: 36)
                        .contentShape(Circle())
                }
                .buttonStyle(.notch)
                .accessibilityLabel(L10n.annotateTitle)
                .tip(L10n.annotateHelp)
                .transition(.opacity)
            }
        }
        .foregroundColor(.white)
        .frame(height: open ? 40 : 36)
        .background(Capsule().fill(Color.white.opacity(0.14)))
        .hairline(Capsule())
        .clipShape(Capsule())
    }
}

/// Notch tertutup selagi menggambar: alat di kiri, warna dan tindakan di kanan. Klik kiri atau arahkan ke notch untuk membuka panel.
struct AnnotationNotchTools: View {
    @ObservedObject var model: RecorderModel

    var body: some View {
        let height = min(model.collapsedBarHeight - 6, 28)
        HStack(spacing: 0) {
            HStack(spacing: 0) {
                Button { model.onToggleNotch?() } label: {
                    Group {
                        if model.phase == .recording {
                            HStack(spacing: 5) {
                                Circle().fill(model.isPaused ? Color.white.opacity(0.4) : Color.red).frame(width: 7, height: 7)
                                Text(model.elapsedText)
                                    .font(.system(size: 11, weight: .medium, design: .rounded).monospacedDigit())
                                    .lineLimit(1)
                                    .fixedSize()
                            }
                        } else {
                            Image(systemName: "chevron.down").font(.system(size: 10, weight: .bold))
                        }
                    }
                    .frame(maxHeight: .infinity)
                    .padding(.horizontal, 5)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.notch)
                .accessibilityLabel(L10n.menuTogglePanel)
                .tip(L10n.menuTogglePanel)
                Spacer(minLength: 2)
                AnnotationToolPicker(annotation: model.annotation, size: CGSize(width: 28, height: height))
            }
            .padding(.leading, 6).padding(.trailing, 8)
            .frame(width: RecorderModel.annotationWing)
            Color.clear.frame(width: model.hasNotch ? model.notchSize.width : 0)
            HStack(spacing: 0) {
                AnnotationColorPicker(annotation: model.annotation, size: CGSize(width: 22, height: height))
                Spacer(minLength: 2)
                AnnotationActions(annotation: model.annotation, size: CGSize(width: 28, height: height))
            }
            .padding(.leading, 8).padding(.trailing, 6)
            .frame(width: RecorderModel.annotationWing)
        }
        .foregroundColor(.white)
        .onHover { if $0 { NSCursor.arrow.set() } }
    }
}
