import Foundation
import AppKit
import Combine
import UniformTypeIdentifiers

public enum OCRClickAction: String, CaseIterable, Identifiable {
    case copy = "Copy text"
    case redact = "Redact text"
    public var id: String { rawValue }
}

@MainActor
public final class SnipEditorViewModel: ObservableObject {
    @Published public var baseImage: CGImage?
    @Published public var annotations: [AnnotationItem] = []

    @Published public var activeTool: EditorTool = .pen {
        didSet {
            handleToolChanged(from: oldValue, to: activeTool)
        }
    }

    // Pen settings
    @Published public var penColor: RGBA = .red
    @Published public var penWidth: CGFloat = 5.0

    // Highlighter settings
    @Published public var highlighterColor: RGBA = RGBA.highlighterPalette[0]
    @Published public var highlighterWidth: CGFloat = 24.0

    // Shape settings
    @Published public var shapeKind: ShapeKind = .rectangle
    @Published public var shapeColor: RGBA = .red
    @Published public var shapeWidth: CGFloat = 4.0
    @Published public var shapeFilled: Bool = false

    // Crop state (image pixel coordinates)
    @Published public var cropRect: CGRect?

    // OCR state
    @Published public var recognizedBlocks: [RecognizedTextBlock] = []
    @Published public var sensitiveRegions: [(text: String, rect: CGRect)] = []
    @Published public var isScanningOCR: Bool = false
    @Published public var ocrClickAction: OCRClickAction = .copy
    private var ocrComputedForCurrentImage: Bool = false

    // Zoom state
    @Published public var fitToWindow: Bool = true
    @Published public var zoomScale: CGFloat = 1.0

    // Toolbar popover state (stored on ViewModel for CommandLineTools SwiftUI compatibility)
    @Published public var showPenPopover: Bool = false
    @Published public var showHighlighterPopover: Bool = false
    @Published public var showShapePopover: Bool = false
    @Published public var showEraserPopover: Bool = false

    // Status toast inside editor
    @Published public var statusBanner: String?
    private var statusClearTask: Task<Void, Never>?

    // Permission / error state
    @Published public var errorMessage: String?

    // Undo / Redo stacks
    @Published public private(set) var canUndo: Bool = false
    @Published public private(set) var canRedo: Bool = false
    private var undoStack: [SnipDocumentSnapshot] = []
    private var redoStack: [SnipDocumentSnapshot] = []
    private let maxUndoDepth = 40

    public init() {}

    public func loadNewSnip(_ image: CGImage) {
        self.baseImage = image
        self.annotations = []
        self.undoStack.removeAll()
        self.redoStack.removeAll()
        self.canUndo = false
        self.canRedo = false
        self.cropRect = nil
        self.recognizedBlocks = []
        self.sensitiveRegions = []
        self.ocrComputedForCurrentImage = false
        self.fitToWindow = true
        self.zoomScale = 1.0
        self.errorMessage = nil
        if activeTool == .crop || activeTool == .textActions {
            activeTool = .pen
        }
    }

    public func pushUndoSnapshot() {
        guard let img = baseImage else { return }
        undoStack.append(SnipDocumentSnapshot(image: img, annotations: annotations))
        if undoStack.count > maxUndoDepth {
            undoStack.removeFirst()
        }
        redoStack.removeAll()
        syncUndoFlags()
    }

    public func undo() {
        guard let currentImg = baseImage, let previous = undoStack.popLast() else { return }
        redoStack.append(SnipDocumentSnapshot(image: currentImg, annotations: annotations))
        let imageChanged = previous.image !== currentImg
        self.baseImage = previous.image
        self.annotations = previous.annotations
        if imageChanged {
            invalidateOCR()
            cropRect = nil
        }
        syncUndoFlags()
    }

    public func redo() {
        guard let currentImg = baseImage, let next = redoStack.popLast() else { return }
        undoStack.append(SnipDocumentSnapshot(image: currentImg, annotations: annotations))
        let imageChanged = next.image !== currentImg
        self.baseImage = next.image
        self.annotations = next.annotations
        if imageChanged {
            invalidateOCR()
            cropRect = nil
        }
        syncUndoFlags()
    }

    private func syncUndoFlags() {
        canUndo = !undoStack.isEmpty
        canRedo = !redoStack.isEmpty
    }

    private func handleToolChanged(from oldTool: EditorTool, to newTool: EditorTool) {
        if oldTool == .crop && newTool != .crop {
            cropRect = nil
        }
        if newTool == .crop, let img = baseImage {
            cropRect = CGRect(x: 0, y: 0, width: img.width, height: img.height)
        }
        if newTool == .textActions {
            runOCRIfNeeded()
        }
    }

    public func addAnnotation(_ item: AnnotationItem) {
        pushUndoSnapshot()
        annotations.append(item)
    }

    public func eraseAnnotations(at imagePoint: CGPoint, tolerance: CGFloat) {
        let hitIndices = annotations.indices.filter { idx in
            ImageProcessing.hitTestAnnotation(annotations[idx], at: imagePoint, tolerance: tolerance)
        }
        guard !hitIndices.isEmpty else { return }
        pushUndoSnapshot()
        for idx in hitIndices.reversed() {
            annotations.remove(at: idx)
        }
    }

    public func eraseAllInk() {
        guard !annotations.isEmpty else { return }
        pushUndoSnapshot()
        annotations.removeAll()
        showStatus("Cleared all annotations")
    }

    public func applyCrop() {
        guard let img = baseImage, let rect = cropRect else { return }
        let fullBounds = CGRect(x: 0, y: 0, width: img.width, height: img.height)
        let clamped = rect.integral.intersection(fullBounds)
        guard !clamped.isNull, clamped.width >= 4, clamped.height >= 4 else { return }

        if clamped == fullBounds {
            cropRect = nil
            activeTool = .pen
            return
        }

        guard let cropped = ImageProcessing.cropRectangle(image: img, rectInPixels: clamped) else { return }
        pushUndoSnapshot()
        self.baseImage = cropped
        self.annotations = ImageProcessing.translateAnnotations(annotations, afterCroppingTo: clamped)
        self.cropRect = nil
        invalidateOCR()
        self.activeTool = .pen
        showStatus("Cropped to \(cropped.width) × \(cropped.height)")
    }

    public func cancelCrop() {
        cropRect = nil
        activeTool = .pen
    }

    // MARK: - OCR Text Actions

    private func invalidateOCR() {
        recognizedBlocks = []
        sensitiveRegions = []
        ocrComputedForCurrentImage = false
    }

    public func runOCRIfNeeded() {
        guard let img = baseImage, !ocrComputedForCurrentImage, !isScanningOCR else { return }
        isScanningOCR = true
        Task {
            do {
                let result = try await OCRService.recognizeText(in: img)
                self.recognizedBlocks = result.blocks
                self.sensitiveRegions = result.sensitiveRects
                self.ocrComputedForCurrentImage = true
                self.isScanningOCR = false
                if result.blocks.isEmpty {
                    self.showStatus("No text detected in snip")
                } else {
                    self.showStatus("Detected \(result.blocks.count) text region\(result.blocks.count == 1 ? "" : "s")")
                }
            } catch {
                self.isScanningOCR = false
                self.showStatus("Text recognition failed")
            }
        }
    }

    public func copyAllOCRText() {
        let joined = recognizedBlocks.map(\.text).joined(separator: "\n")
        guard !joined.isEmpty else {
            showStatus("No text to copy")
            return
        }
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(joined, forType: .string)
        showStatus("Copied all text to clipboard")
    }

    public func handleOCRBlockClick(_ block: RecognizedTextBlock) {
        switch ocrClickAction {
        case .copy:
            NSPasteboard.general.clearContents()
            NSPasteboard.general.setString(block.text, forType: .string)
            let preview = block.text.count > 36 ? String(block.text.prefix(35)) + "…" : block.text
            showStatus("Copied: “\(preview)”")

        case .redact:
            addAnnotation(.redaction(RedactionAnnotation(rect: block.rect, sourceText: block.text)))
            showStatus("Redacted text block")
        }
    }

    public func quickRedactSensitiveText() {
        guard !sensitiveRegions.isEmpty else {
            showStatus("No emails or phone numbers detected")
            return
        }
        pushUndoSnapshot()
        for item in sensitiveRegions {
            annotations.append(.redaction(RedactionAnnotation(rect: item.rect, sourceText: item.text)))
        }
        showStatus("Quick-redacted \(sensitiveRegions.count) sensitive item\(sensitiveRegions.count == 1 ? "" : "s")")
    }

    // MARK: - Export & Clipboard

    public func renderedImage() -> CGImage? {
        guard let img = baseImage else { return nil }
        let addBorder = AppSettings.shared.addBorderToSnips
        if annotations.isEmpty && !addBorder {
            return img
        }
        return ImageProcessing.renderCompositedImage(
            baseImage: img,
            annotations: annotations,
            addBorder: addBorder
        )
    }

    public func copyToClipboard() {
        guard let finalImg = renderedImage() else { return }
        ImageProcessing.copyToPasteboard(finalImg)
        showStatus("Copied to clipboard")
    }

    public func saveWithPanel() {
        guard let finalImg = renderedImage() else { return }
        let panel = NSSavePanel()
        panel.title = "Save Snip"
        panel.allowedContentTypes = [.png, .jpeg]
        let formatter = DateFormatter()
        formatter.dateFormat = "yyyy-MM-dd HHmmss"
        panel.nameFieldStringValue = "Screenshot \(formatter.string(from: Date())).png"
        panel.canCreateDirectories = true

        if panel.runModal() == .OK, let url = panel.url {
            let ext = url.pathExtension.lowercased()
            let data: Data?
            if ext == "jpg" || ext == "jpeg" {
                data = ImageProcessing.jpegData(from: finalImg)
            } else {
                data = ImageProcessing.pngData(from: finalImg)
            }
            if let data {
                do {
                    try data.write(to: url)
                    showStatus("Saved \(url.lastPathComponent)")
                } catch {
                    showStatus("Save failed: \(error.localizedDescription)")
                }
            }
        }
    }

    public func zoomIn() {
        fitToWindow = false
        zoomScale = min(4.0, (zoomScale * 1.25 * 100).rounded() / 100)
    }

    public func zoomOut() {
        fitToWindow = false
        zoomScale = max(0.2, (zoomScale / 1.25 * 100).rounded() / 100)
    }

    public func resetZoomToFit() {
        fitToWindow = true
        zoomScale = 1.0
    }

    public func zoomToActualSize() {
        fitToWindow = false
        zoomScale = 1.0
    }

    public func showStatus(_ message: String) {
        statusBanner = message
        statusClearTask?.cancel()
        statusClearTask = Task {
            try? await Task.sleep(nanoseconds: 2_600_000_000)
            if !Task.isCancelled {
                self.statusBanner = nil
            }
        }
    }
}
