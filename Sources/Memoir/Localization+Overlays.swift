import Foundation

// Teks untuk bubble kamera (CameraBubble.swift) dan panel contekan (CueCard.swift).
extension L10n {
    // MARK: Bubble kamera

    static var bubbleTitle: String { tr(id: "Bubble kamera", en: "Camera bubble") }
    static var bubbleHelp: String {
        tr(id: "Bubble kamera melayang. Klik untuk ganti bentuk, tarik tepinya untuk ganti ukuran, geser untuk pindah, klik kanan untuk opsi. Ikut terekam di mode Layar penuh, Aplikasi, dan Jendela.",
           en: "Floating camera bubble. Click to change shape, drag its edge to resize, drag to move, right-click for options. Included in Full Screen, App, and Window recordings.")
    }
    static var bubbleClose: String { tr(id: "Tutup", en: "Close") }
    static var bubbleSizeMenu: String { tr(id: "Ukuran", en: "Size") }
    static var bubbleSizeSmall: String { tr(id: "Kecil", en: "Small") }
    static var bubbleSizeMedium: String { tr(id: "Sedang", en: "Medium") }
    static var bubbleSizeLarge: String { tr(id: "Besar", en: "Large") }
    static var bubbleShapeMenu: String { tr(id: "Bentuk", en: "Shape") }
    static var bubbleShapeCircle: String { tr(id: "Lingkaran", en: "Circle") }
    static var bubbleShapeRounded: String { tr(id: "Kotak", en: "Rounded square") }
    static var bubbleCameraMenu: String { tr(id: "Kamera", en: "Camera") }
    static var bubblePermission: String {
        tr(id: "Izinkan akses kamera. Klik untuk membuka Pengaturan.", en: "Allow camera access. Click to open Settings.")
    }

    // MARK: Contekan

    static var cueTitle: String { tr(id: "Contekan", en: "Cue card") }
    static var cueHelp: String {
        tr(id: "Contekan: buka dokumen atau tulis catatan, tampil di bawah notch. Tidak ikut terekam.",
           en: "Cue card: open a document or write notes, shown right under the notch. Never recorded.")
    }
    static var cueOpen: String { tr(id: "Buka dokumen", en: "Open document") }
    static var cueWrite: String { tr(id: "Tulis", en: "Write") }
    static var cueEdit: String { tr(id: "Edit", en: "Edit") }
    static var cueDone: String { tr(id: "Selesai", en: "Done") }
    static var cueSmaller: String { tr(id: "Perkecil huruf", en: "Smaller text") }
    static var cueLarger: String { tr(id: "Perbesar huruf", en: "Larger text") }
    static var cueStartScroll: String { tr(id: "Gulir otomatis", en: "Auto-scroll") }
    static var cueStopScroll: String { tr(id: "Hentikan gulir", en: "Stop scrolling") }
    static var cueSettings: String { tr(id: "Dokumen, lebar & transparansi", en: "Document, width & opacity") }
    static var cueSpeed: String { tr(id: "Kecepatan gulir", en: "Scroll speed") }
    static var cueOpacity: String { tr(id: "Transparansi", en: "Opacity") }
    static var cueToTop: String { tr(id: "Kembali ke atas", en: "Back to top") }
    static var cuePlay: String { tr(id: "Mulai", en: "Start") }
    static var cueTextSize: String { tr(id: "Ukuran huruf", en: "Text size") }
    static var cueWidth: String { tr(id: "Lebar", en: "Width") }
    static var cueResize: String { tr(id: "Tarik untuk mengubah tinggi", en: "Drag to change height") }
    static var hotkeyToggleCue: String { tr(id: "Buka / Tutup contekan", en: "Open / Close cue card") }
    static var cueEmpty: String {
        tr(id: "Buka .txt, .md, .rtf, .docx, atau .pdf, seret file ke sini, atau tulis catatan sendiri.",
           en: "Open a .txt, .md, .rtf, .docx, or .pdf, drop a file here, or write your own notes.")
    }
}
