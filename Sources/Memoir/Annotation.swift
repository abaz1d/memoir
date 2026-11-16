import AppKit
import CoreGraphics
import SwiftUI

enum AnnotationTool: String, CaseIterable, Identifiable, Sendable {
    case pointer, pen, rect, arrow

    var id: String { rawValue }
    var isDrawing: Bool { self != .pointer }

    var icon: String {
        switch self {
        case .pointer: return "cursorarrow"
        case .pen: return "scribble"
        case .rect: return "rectangle"
        case .arrow: return "arrow.up.right"
        }
    }

    var title: String {
        switch self {
        case .pointer: return L10n.annotatePointer
        case .pen: return L10n.annotatePen
        case .rect: return L10n.annotateRect
        case .arrow: return L10n.annotateArrow
        }
    }
}

enum AnnotationColor: String, CaseIterable, Identifiable, Sendable {
    case red, blue, green, yellow

    var id: String { rawValue }

    var hex: String {
        switch self {
        case .red: return "#ea4335"
        case .blue: return "#4285f4"
        case .green: return "#34c759"
        case .yellow: return "#fbbc04"
        }
    }

    var swiftUIColor: Color {
        switch self {
        case .red: return Color(red: 0.92, green: 0.26, blue: 0.21)
        case .blue: return Color(red: 0.26, green: 0.52, blue: 0.96)
        case .green: return Color(red: 0.20, green: 0.78, blue: 0.35)
        case .yellow: return Color(red: 0.98, green: 0.74, blue: 0.02)
        }
    }

    var cgColor: CGColor {
        switch self {
        case .red: return CGColor(srgbRed: 0.92, green: 0.26, blue: 0.21, alpha: 1)
        case .blue: return CGColor(srgbRed: 0.26, green: 0.52, blue: 0.96, alpha: 1)
        case .green: return CGColor(srgbRed: 0.20, green: 0.78, blue: 0.35, alpha: 1)
        case .yellow: return CGColor(srgbRed: 0.98, green: 0.74, blue: 0.02, alpha: 1)
        }
    }
}

/// Satu goresan vektor dalam koordinat layar global Quartz (titik asal kiri-atas layar utama).
struct AnnotationStroke: Identifiable, Equatable, Sendable {
    let id: UUID
    let tool: AnnotationTool
    let color: AnnotationColor
    let lineWidth: CGFloat
    var points: [CGPoint]

    init(id: UUID = UUID(), tool: AnnotationTool, color: AnnotationColor, lineWidth: CGFloat = 4, points: [CGPoint]) {
        self.id = id
        self.tool = tool
        self.color = color
        self.lineWidth = lineWidth
        self.points = points
    }
}

enum AnnotationTarget: Equatable, Sendable {
    case none
    case display(CGRect)
    case window(CGWindowID)
}

/// Snapshot immutable yang aman dikirim lintas antrean ke `CaptureEngine`.
struct AnnotationSnapshot: Sendable {
    static let empty = AnnotationSnapshot(strokes: [], draft: nil, target: .none)

    let strokes: [AnnotationStroke]
    let draft: AnnotationStroke?
    let target: AnnotationTarget

    var hasContent: Bool {
        target != .none && (!strokes.isEmpty || draft != nil)
    }

    var allStrokes: [AnnotationStroke] {
        draft.map { strokes + [$0] } ?? strokes
    }
}

enum AnnotationTabCommand {
    case syncState(active: Bool, tool: AnnotationTool, color: AnnotationColor)
    case undo
    case clear
    case destroy
}

/// State & aksi utama corat-coret, dipakai bersama oleh overlay macOS, dropdown di Notch, dan ekstensi tab.
@MainActor
final class AnnotationModel: ObservableObject {
    @Published var isActive = false {
        didSet { onActiveChanged?(isActive) }
    }
    @Published var tool: AnnotationTool = .pen
    @Published var lastDrawingTool: AnnotationTool = .pen
    @Published var color: AnnotationColor = .red
    @Published var strokes: [AnnotationStroke] = []
    @Published var draft: AnnotationStroke?

    @Published var isTabMode = false
    @Published var tabStrokeCount = 0
    @Published var tabSupported = true

    var onSyncCapture: (() -> Void)?
    var onTabCommand: ((AnnotationTabCommand) -> Void)?
    var onFocusTab: (() -> Void)?
    var onActiveChanged: ((Bool) -> Void)?

    var canUndo: Bool {
        isTabMode ? tabStrokeCount > 0 : !strokes.isEmpty
    }

    var hasStrokes: Bool {
        isTabMode ? tabStrokeCount > 0 : (!strokes.isEmpty || draft != nil)
    }

    func toggle() {
        if isActive {
            deactivate(clearStrokes: true)
        } else {
            activate()
        }
    }

    func activate() {
        isActive = true
        if !tool.isDrawing { tool = lastDrawingTool }
        syncAll()
    }

    func deactivate(clearStrokes: Bool = true) {
        isActive = false
        draft = nil
        if clearStrokes {
            strokes = []
            tabStrokeCount = 0
        }
        if isTabMode {
            onTabCommand?(.destroy)
        }
        onSyncCapture?()
    }

    func selectPointer() {
        tool = .pointer
        draft = nil
        syncAll()
    }

    func selectDrawingTool(_ newTool: AnnotationTool) {
        guard newTool.isDrawing else {
            selectPointer()
            return
        }
        tool = newTool
        lastDrawingTool = newTool
        syncAll()
        if isTabMode { onFocusTab?() }
    }

    func selectColor(_ newColor: AnnotationColor) {
        color = newColor
        if !tool.isDrawing {
            tool = lastDrawingTool
        }
        syncAll()
    }

    func undo() {
        if isTabMode {
            onTabCommand?(.undo)
        } else if !strokes.isEmpty {
            strokes.removeLast()
            onSyncCapture?()
        }
    }

    func clear() {
        draft = nil
        if isTabMode {
            tabStrokeCount = 0
            onTabCommand?(.clear)
        } else {
            strokes = []
            onSyncCapture?()
        }
    }

    func beginStroke(at point: CGPoint) {
        guard isActive, !isTabMode, tool.isDrawing else { return }
        draft = AnnotationStroke(tool: tool, color: color, points: [point])
        onSyncCapture?()
    }

    func updateStroke(to point: CGPoint) {
        guard var current = draft else { return }
        switch current.tool {
        case .pen:
            if let last = current.points.last, hypot(point.x - last.x, point.y - last.y) < 1.5 {
                return
            }
            current.points.append(point)
        case .rect, .arrow:
            if current.points.count >= 2 {
                current.points[1] = point
            } else {
                current.points.append(point)
            }
        case .pointer:
            return
        }
        draft = current
        onSyncCapture?()
    }

    func endStroke() {
        guard let current = draft else { return }
        draft = nil
        if !current.points.isEmpty {
            strokes.append(current)
        }
        onSyncCapture?()
    }

    func syncAll() {
        if isTabMode {
            onTabCommand?(.syncState(active: isActive, tool: tool, color: color))
        }
        onSyncCapture?()
    }
}

// MARK: - Geometri gambar bersama (SwiftUI Canvas & CoreGraphics video compositor)

enum AnnotationRenderer {
    static func draw(_ stroke: AnnotationStroke, origin: CGPoint, scale: CGSize, in ctx: CGContext) {
        guard let first = stroke.points.first else { return }
        func map(_ pt: CGPoint) -> CGPoint {
            CGPoint(x: (pt.x - origin.x) * scale.width, y: (pt.y - origin.y) * scale.height)
        }

        let avgScale = max((abs(scale.width) + abs(scale.height)) * 0.5, 0.5)
        let lineWidth = stroke.lineWidth * avgScale

        ctx.saveGState()
        ctx.setStrokeColor(stroke.color.cgColor)
        ctx.setFillColor(stroke.color.cgColor)
        ctx.setLineWidth(lineWidth)
        ctx.setLineCap(.round)
        ctx.setLineJoin(.round)

        switch stroke.tool {
        case .pen:
            if stroke.points.count == 1 {
                let c = map(first)
                let r = lineWidth * 0.55
                ctx.fillEllipse(in: CGRect(x: c.x - r, y: c.y - r, width: r * 2, height: r * 2))
            } else {
                let mapped = stroke.points.map(map)
                ctx.addPath(freehandCGPath(mapped))
                ctx.strokePath()
            }
        case .rect:
            guard let last = stroke.points.last else { break }
            let a = map(first)
            let b = map(last)
            let rect = CGRect(x: min(a.x, b.x), y: min(a.y, b.y),
                              width: abs(b.x - a.x), height: abs(b.y - a.y))
            guard rect.width > 1, rect.height > 1 else { break }
            let radius = min(4 * avgScale, min(rect.width, rect.height) * 0.25)
            ctx.addPath(CGPath(roundedRect: rect, cornerWidth: radius, cornerHeight: radius, transform: nil))
            ctx.strokePath()
        case .arrow:
            guard let last = stroke.points.last else { break }
            let a = map(first)
            let b = map(last)
            if hypot(b.x - a.x, b.y - a.y) < 2 { break }
            ctx.addPath(arrowCGPath(from: a, to: b, scale: avgScale))
            ctx.strokePath()
        case .pointer:
            break
        }
        ctx.restoreGState()
    }

    static func swiftUIPath(for stroke: AnnotationStroke, origin: CGPoint) -> (path: Path, isDot: Bool) {
        guard let first = stroke.points.first else { return (Path(), false) }
        func map(_ pt: CGPoint) -> CGPoint {
            CGPoint(x: pt.x - origin.x, y: pt.y - origin.y)
        }
        switch stroke.tool {
        case .pen:
            if stroke.points.count == 1 {
                let c = map(first)
                let r = stroke.lineWidth * 0.55
                return (Path(ellipseIn: CGRect(x: c.x - r, y: c.y - r, width: r * 2, height: r * 2)), true)
            }
            return (Path(freehandCGPath(stroke.points.map(map))), false)
        case .rect:
            guard let last = stroke.points.last else { return (Path(), false) }
            let a = map(first)
            let b = map(last)
            let rect = CGRect(x: min(a.x, b.x), y: min(a.y, b.y),
                              width: abs(b.x - a.x), height: abs(b.y - a.y))
            guard rect.width > 1, rect.height > 1 else { return (Path(), false) }
            let radius = min(4, min(rect.width, rect.height) * 0.25)
            return (Path(roundedRect: rect, cornerRadius: radius), false)
        case .arrow:
            guard let last = stroke.points.last else { return (Path(), false) }
            let a = map(first)
            let b = map(last)
            guard hypot(b.x - a.x, b.y - a.y) >= 2 else { return (Path(), false) }
            return (Path(arrowCGPath(from: a, to: b, scale: 1)), false)
        case .pointer:
            return (Path(), false)
        }
    }

    private static func freehandCGPath(_ pts: [CGPoint]) -> CGPath {
        let p = CGMutablePath()
        guard let first = pts.first else { return p }
        p.move(to: first)
        if pts.count == 2 {
            p.addLine(to: pts[1])
            return p
        }
        for i in 1..<(pts.count - 1) {
            let mid = CGPoint(x: (pts[i].x + pts[i + 1].x) * 0.5,
                              y: (pts[i].y + pts[i + 1].y) * 0.5)
            p.addQuadCurve(to: mid, control: pts[i])
        }
        if let last = pts.last { p.addLine(to: last) }
        return p
    }

    private static func arrowCGPath(from a: CGPoint, to b: CGPoint, scale: CGFloat) -> CGPath {
        let p = CGMutablePath()
        p.move(to: a)
        p.addLine(to: b)
        let len = hypot(b.x - a.x, b.y - a.y)
        let head = min(max(len * 0.28, 12 * scale), 24 * scale)
        let angle = atan2(b.y - a.y, b.x - a.x)
        let spread: CGFloat = .pi / 6.5
        p.move(to: CGPoint(x: b.x - head * cos(angle - spread), y: b.y - head * sin(angle - spread)))
        p.addLine(to: b)
        p.addLine(to: CGPoint(x: b.x - head * cos(angle + spread), y: b.y - head * sin(angle + spread)))
        return p
    }
}
