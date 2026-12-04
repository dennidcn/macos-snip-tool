import Foundation
import AppKit
import CoreGraphics

public enum SnipMode: String, CaseIterable, Identifiable, Codable {
    case rectangle = "Rectangle"
    case window = "Window"
    case fullScreen = "Full screen"
    case freeform = "Freeform"

    public var id: String { rawValue }

    public var systemImage: String {
        switch self {
        case .rectangle: return "rectangle.dashed"
        case .window: return "macwindow"
        case .fullScreen: return "rectangle.inset.filled"
        case .freeform: return "lasso"
        }
    }

    public var tooltip: String {
        switch self {
        case .rectangle: return "Rectangular mode — Drag to capture a rectangular region"
        case .window: return "Window mode — Click a window to capture it"
        case .fullScreen: return "Full-screen mode — Click a display to capture the entire screen"
        case .freeform: return "Freeform mode — Draw any shape around an object"
        }
    }
}

public enum SnipDelay: Int, CaseIterable, Identifiable, Codable {
    case none = 0
    case three = 3
    case five = 5
    case ten = 10

    public var id: Int { rawValue }

    public var label: String {
        switch self {
        case .none: return "No delay"
        case .three: return "3 seconds"
        case .five: return "5 seconds"
        case .ten: return "10 seconds"
        }
    }

    public var shortLabel: String {
        switch self {
        case .none: return "No delay"
        case .three: return "3s"
        case .five: return "5s"
        case .ten: return "10s"
        }
    }
}

public enum PostCaptureBehavior: String, CaseIterable, Identifiable, Codable {
    case openEditor = "openEditor"
    case showToast = "showToast"

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .openEditor: return "Open Editor window immediately"
        case .showToast: return "Show floating preview toast (Win+Shift+S style)"
        }
    }
}

public enum EditorTool: String, CaseIterable, Identifiable {
    case select = "Pointer"
    case pen = "Ballpoint pen"
    case highlighter = "Highlighter"
    case shape = "Shapes"
    case eraser = "Eraser"
    case crop = "Image crop"
    case textActions = "Text actions"

    public var id: String { rawValue }

    public var systemImage: String {
        switch self {
        case .select: return "cursorarrow"
        case .pen: return "pencil.tip"
        case .highlighter: return "highlighter"
        case .shape: return "square.on.circle"
        case .eraser: return "eraser"
        case .crop: return "crop"
        case .textActions: return "text.viewfinder"
        }
    }
}

public enum ShapeKind: String, CaseIterable, Identifiable, Codable {
    case rectangle = "Rectangle"
    case ellipse = "Ellipse"
    case line = "Line"
    case arrow = "Arrow"

    public var id: String { rawValue }

    public var systemImage: String {
        switch self {
        case .rectangle: return "rectangle"
        case .ellipse: return "circle"
        case .line: return "line.diagonal"
        case .arrow: return "arrow.up.right"
        }
    }
}

public struct RGBA: Codable, Equatable, Hashable {
    public var r: Double
    public var g: Double
    public var b: Double
    public var a: Double

    public init(r: Double, g: Double, b: Double, a: Double = 1.0) {
        self.r = r
        self.g = g
        self.b = b
        self.a = a
    }

    public init(nsColor: NSColor) {
        let converted = nsColor.usingColorSpace(.sRGB) ?? nsColor
        self.r = Double(converted.redComponent)
        self.g = Double(converted.greenComponent)
        self.b = Double(converted.blueComponent)
        self.a = Double(converted.alphaComponent)
    }

    public var cgColor: CGColor {
        CGColor(srgbRed: r, green: g, blue: b, alpha: a)
    }

    public var nsColor: NSColor {
        NSColor(srgbRed: r, green: g, blue: b, alpha: a)
    }

    public static let red = RGBA(r: 0.91, g: 0.19, b: 0.19)
    public static let black = RGBA(r: 0.08, g: 0.08, b: 0.09)
    public static let white = RGBA(r: 1.0, g: 1.0, b: 1.0)
    public static let blue = RGBA(r: 0.0, g: 0.47, b: 0.84)
    public static let green = RGBA(r: 0.09, g: 0.65, b: 0.29)
    public static let orange = RGBA(r: 0.96, g: 0.51, b: 0.09)
    public static let purple = RGBA(r: 0.54, g: 0.25, b: 0.85)
    public static let yellow = RGBA(r: 1.0, g: 0.84, b: 0.0)

    public static let penPalette: [RGBA] = [
        .red, .black, .blue, .green, .orange, .purple, .yellow, .white
    ]

    public static let highlighterPalette: [RGBA] = [
        RGBA(r: 1.0, g: 0.95, b: 0.0, a: 0.42),
        RGBA(r: 0.25, g: 0.95, b: 0.35, a: 0.40),
        RGBA(r: 0.15, g: 0.85, b: 1.0, a: 0.40),
        RGBA(r: 1.0, g: 0.40, b: 0.78, a: 0.40),
        RGBA(r: 1.0, g: 0.60, b: 0.15, a: 0.42),
        RGBA(r: 0.72, g: 0.45, b: 1.0, a: 0.40)
    ]
}

public enum AnnotationItem: Identifiable, Equatable {
    case stroke(StrokeAnnotation)
    case shape(ShapeAnnotation)
    case redaction(RedactionAnnotation)

    public var id: UUID {
        switch self {
        case .stroke(let s): return s.id
        case .shape(let s): return s.id
        case .redaction(let r): return r.id
        }
    }
}

public struct StrokeAnnotation: Identifiable, Equatable {
    public let id: UUID
    public var points: [CGPoint] // Stored in image pixel coordinates (top-left origin)
    public var color: RGBA
    public var lineWidth: CGFloat
    public var isHighlighter: Bool

    public init(id: UUID = UUID(), points: [CGPoint], color: RGBA, lineWidth: CGFloat, isHighlighter: Bool) {
        self.id = id
        self.points = points
        self.color = color
        self.lineWidth = lineWidth
        self.isHighlighter = isHighlighter
    }
}

public struct ShapeAnnotation: Identifiable, Equatable {
    public let id: UUID
    public var kind: ShapeKind
    public var start: CGPoint // Image pixel coordinates (top-left origin)
    public var end: CGPoint
    public var color: RGBA
    public var lineWidth: CGFloat
    public var filled: Bool

    public init(id: UUID = UUID(), kind: ShapeKind, start: CGPoint, end: CGPoint, color: RGBA, lineWidth: CGFloat, filled: Bool = false) {
        self.id = id
        self.kind = kind
        self.start = start
        self.end = end
        self.color = color
        self.lineWidth = lineWidth
        self.filled = filled
    }

    public var boundingRect: CGRect {
        CGRect(
            x: min(start.x, end.x),
            y: min(start.y, end.y),
            width: abs(end.x - start.x),
            height: abs(end.y - start.y)
        )
    }
}

public struct RedactionAnnotation: Identifiable, Equatable {
    public let id: UUID
    public var rect: CGRect // Image pixel coordinates (top-left origin)
    public var sourceText: String

    public init(id: UUID = UUID(), rect: CGRect, sourceText: String) {
        self.id = id
        self.rect = rect
        self.sourceText = sourceText
    }
}

public struct RecognizedTextBlock: Identifiable, Equatable {
    public let id: UUID
    public let text: String
    /// Bounding box in image pixel coordinates with top-left origin.
    public let rect: CGRect
    /// True if block contains sensitive info like email or phone number (for Windows 11 Quick Redact).
    public let containsSensitiveData: Bool

    public init(id: UUID = UUID(), text: String, rect: CGRect, containsSensitiveData: Bool) {
        self.id = id
        self.text = text
        self.rect = rect
        self.containsSensitiveData = containsSensitiveData
    }
}

public struct SnipDocumentSnapshot {
    public let image: CGImage
    public let annotations: [AnnotationItem]

    public init(image: CGImage, annotations: [AnnotationItem]) {
        self.image = image
        self.annotations = annotations
    }
}

public enum SnipUndoEntry {
    /// Lightweight annotation-only snapshot (holds no extra CGImage reference).
    case annotations([AnnotationItem])
    /// Image-mutating snapshot (e.g. crop) capturing the prior image and annotations.
    case imageAndAnnotations(image: CGImage, annotations: [AnnotationItem])

    public var retainsImage: Bool {
        if case .imageAndAnnotations = self { return true }
        return false
    }
}

public struct WindowCandidate: Identifiable {
    public let id: CGWindowID
    public let title: String
    public let ownerName: String
    /// Frame in global top-left screen coordinates (matching CGDisplayBounds / SCWindow.frame).
    public let frame: CGRect
    /// Frame converted into local coordinates of the overlay view (top-left origin relative to display).
    public let localFrame: CGRect
}

public struct HotkeyConfig: Codable, Equatable {
    /// Carbon virtual key code (e.g. kVK_ANSI_S = 1).
    public var keyCode: UInt32
    /// Carbon modifier flags (cmdKey, shiftKey, optionKey, controlKey).
    public var modifiers: UInt32

    public init(keyCode: UInt32, modifiers: UInt32) {
        self.keyCode = keyCode
        self.modifiers = modifiers
    }

    /// Default: Control + Shift + S (mirrors Win+Shift+S; when Control/Command are swapped, physically Command+Shift+S).
    public static let defaultSnip = HotkeyConfig(keyCode: 1, modifiers: 0x1000 | 0x0200) // controlKey | shiftKey
}
