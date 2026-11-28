import AppKit
import SwiftUI

/// High-performance AppKit canvas for drawing annotations, cropping, and clicking OCR blocks.
public final class AnnotationCanvasNSView: NSView {
    public weak var viewModel: SnipEditorViewModel?

    // Active in-progress drawing state (image pixel coordinates)
    private var activeStroke: StrokeAnnotation?
    private var activeShape: ShapeAnnotation?
    private var isErasing: Bool = false

    // Crop handle dragging
    private enum CropHandle {
        case topLeft, top, topRight, right, bottomRight, bottom, bottomLeft, left, move
    }
    private var activeCropHandle: CropHandle?
    private var cropDragAnchor: CGPoint = .zero
    private var cropOriginalRect: CGRect = .zero

    // Hover state for OCR blocks
    private var hoveredBlockID: UUID?
    private var trackingArea: NSTrackingArea?

    public override var isFlipped: Bool { true }
    public override var acceptsFirstResponder: Bool { true }

    public override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let existing = trackingArea {
            removeTrackingArea(existing)
        }
        let area = NSTrackingArea(
            rect: bounds,
            options: [.activeInKeyWindow, .mouseMoved, .mouseEnteredAndExited, .inVisibleRect],
            owner: self,
            userInfo: nil
        )
        addTrackingArea(area)
        trackingArea = area
    }

    private func viewToImage(_ pt: CGPoint) -> CGPoint {
        guard let img = viewModel?.baseImage, bounds.width > 0, bounds.height > 0 else { return .zero }
        let sx = CGFloat(img.width) / bounds.width
        let sy = CGFloat(img.height) / bounds.height
        return CGPoint(x: pt.x * sx, y: pt.y * sy)
    }

    private func imageToView(_ pt: CGPoint) -> CGPoint {
        guard let img = viewModel?.baseImage, img.width > 0, img.height > 0 else { return .zero }
        let sx = bounds.width / CGFloat(img.width)
        let sy = bounds.height / CGFloat(img.height)
        return CGPoint(x: pt.x * sx, y: pt.y * sy)
    }

    private func imageRectToView(_ rect: CGRect) -> CGRect {
        guard let img = viewModel?.baseImage, img.width > 0, img.height > 0 else { return .zero }
        let sx = bounds.width / CGFloat(img.width)
        let sy = bounds.height / CGFloat(img.height)
        return CGRect(x: rect.minX * sx, y: rect.minY * sy, width: rect.width * sx, height: rect.height * sy)
    }

    private var imageScaleRatio: CGFloat {
        guard let img = viewModel?.baseImage, bounds.width > 0 else { return 1.0 }
        return CGFloat(img.width) / bounds.width
    }

    public override func resetCursorRects() {
        super.resetCursorRects()
        guard let vm = viewModel else { return }
        switch vm.activeTool {
        case .select: addCursorRect(bounds, cursor: .arrow)
        case .pen, .highlighter, .shape, .crop: addCursorRect(bounds, cursor: .crosshair)
        case .eraser: addCursorRect(bounds, cursor: .disappearingItem)
        case .textActions: addCursorRect(bounds, cursor: .iBeam)
        }
    }

    public override func mouseMoved(with event: NSEvent) {
        guard let vm = viewModel else { return }
        if vm.activeTool == .textActions {
            let pt = viewToImage(convert(event.locationInWindow, from: nil))
            let match = vm.recognizedBlocks.first { $0.rect.insetBy(dx: -4, dy: -4).contains(pt) }
            if match?.id != hoveredBlockID {
                hoveredBlockID = match?.id
                needsDisplay = true
            }
        }
    }

    public override func mouseExited(with event: NSEvent) {
        if hoveredBlockID != nil {
            hoveredBlockID = nil
            needsDisplay = true
        }
    }

    public override func mouseDown(with event: NSEvent) {
        guard let vm = viewModel, let img = vm.baseImage else { return }
        let viewPt = convert(event.locationInWindow, from: nil)
        let imgPt = clampedImagePoint(viewToImage(viewPt), image: img)

        switch vm.activeTool {
        case .select:
            break

        case .pen:
            let scaledWidth = vm.penWidth * max(1.0, imageScaleRatio * 0.75)
            activeStroke = StrokeAnnotation(
                points: [imgPt],
                color: vm.penColor,
                lineWidth: scaledWidth,
                isHighlighter: false
            )
            needsDisplay = true

        case .highlighter:
            let scaledWidth = vm.highlighterWidth * max(1.0, imageScaleRatio * 0.75)
            activeStroke = StrokeAnnotation(
                points: [imgPt],
                color: vm.highlighterColor,
                lineWidth: scaledWidth,
                isHighlighter: true
            )
            needsDisplay = true

        case .shape:
            let scaledWidth = vm.shapeWidth * max(1.0, imageScaleRatio * 0.75)
            activeShape = ShapeAnnotation(
                kind: vm.shapeKind,
                start: imgPt,
                end: imgPt,
                color: vm.shapeColor,
                lineWidth: scaledWidth,
                filled: vm.shapeFilled
            )
            needsDisplay = true

        case .eraser:
            isErasing = true
            vm.eraseAnnotations(at: imgPt, tolerance: 14 * imageScaleRatio)
            needsDisplay = true

        case .crop:
            if let crop = vm.cropRect {
                let viewCrop = imageRectToView(crop)
                activeCropHandle = hitTestCropHandle(viewPoint: viewPt, cropRectInView: viewCrop)
                cropDragAnchor = imgPt
                cropOriginalRect = crop
            }

        case .textActions:
            if let match = vm.recognizedBlocks.first(where: { $0.rect.insetBy(dx: -4, dy: -4).contains(imgPt) }) {
                vm.handleOCRBlockClick(match)
                needsDisplay = true
            }
        }
    }

    public override func mouseDragged(with event: NSEvent) {
        guard let vm = viewModel, let img = vm.baseImage else { return }
        let viewPt = convert(event.locationInWindow, from: nil)
        let imgPt = clampedImagePoint(viewToImage(viewPt), image: img)

        switch vm.activeTool {
        case .pen, .highlighter:
            if var stroke = activeStroke {
                if event.modifierFlags.contains(.shift), let first = stroke.points.first {
                    // Hold Shift for straight ruler-like line!
                    stroke.points = [first, imgPt]
                } else if let last = stroke.points.last {
                    if hypot(imgPt.x - last.x, imgPt.y - last.y) >= 1.5 {
                        stroke.points.append(imgPt)
                    }
                }
                activeStroke = stroke
                needsDisplay = true
            }

        case .shape:
            if var shape = activeShape {
                if event.modifierFlags.contains(.shift) {
                    shape.end = constrainedPoint(from: shape.start, to: imgPt, kind: shape.kind)
                } else {
                    shape.end = imgPt
                }
                activeShape = shape
                needsDisplay = true
            }

        case .eraser:
            if isErasing {
                vm.eraseAnnotations(at: imgPt, tolerance: 14 * imageScaleRatio)
                needsDisplay = true
            }

        case .crop:
            guard let handle = activeCropHandle else { return }
            let dx = imgPt.x - cropDragAnchor.x
            let dy = imgPt.y - cropDragAnchor.y
            vm.cropRect = updatedCropRect(original: cropOriginalRect, handle: handle, dx: dx, dy: dy, image: img)
            needsDisplay = true

        case .select, .textActions:
            break
        }
    }

    public override func mouseUp(with event: NSEvent) {
        guard let vm = viewModel else { return }

        if let stroke = activeStroke {
            activeStroke = nil
            vm.addAnnotation(.stroke(stroke))
            needsDisplay = true
        }

        if let shape = activeShape {
            activeShape = nil
            if hypot(shape.end.x - shape.start.x, shape.end.y - shape.start.y) >= 3 {
                vm.addAnnotation(.shape(shape))
            }
            needsDisplay = true
        }

        isErasing = false
        activeCropHandle = nil
    }

    private func clampedImagePoint(_ pt: CGPoint, image: CGImage) -> CGPoint {
        CGPoint(
            x: max(0, min(CGFloat(image.width), pt.x)),
            y: max(0, min(CGFloat(image.height), pt.y))
        )
    }

    private func constrainedPoint(from start: CGPoint, to end: CGPoint, kind: ShapeKind) -> CGPoint {
        let dx = end.x - start.x
        let dy = end.y - start.y
        switch kind {
        case .rectangle, .ellipse:
            let side = max(abs(dx), abs(dy))
            return CGPoint(x: start.x + (dx >= 0 ? side : -side), y: start.y + (dy >= 0 ? side : -side))
        case .line, .arrow:
            let angle = atan2(dy, dx)
            let snapped = (angle / (.pi / 4)).rounded() * (.pi / 4)
            let dist = hypot(dx, dy)
            return CGPoint(x: start.x + cos(snapped) * dist, y: start.y + sin(snapped) * dist)
        }
    }

    private func hitTestCropHandle(viewPoint pt: CGPoint, cropRectInView r: CGRect) -> CropHandle? {
        let tol: CGFloat = 14
        let handles: [(CropHandle, CGPoint)] = [
            (.topLeft, CGPoint(x: r.minX, y: r.minY)),
            (.topRight, CGPoint(x: r.maxX, y: r.minY)),
            (.bottomLeft, CGPoint(x: r.minX, y: r.maxY)),
            (.bottomRight, CGPoint(x: r.maxX, y: r.maxY)),
            (.top, CGPoint(x: r.midX, y: r.minY)),
            (.bottom, CGPoint(x: r.midX, y: r.maxY)),
            (.left, CGPoint(x: r.minX, y: r.midY)),
            (.right, CGPoint(x: r.maxX, y: r.midY))
        ]
        for (handle, pos) in handles {
            if hypot(pt.x - pos.x, pt.y - pos.y) <= tol {
                return handle
            }
        }
        if r.contains(pt) {
            return .move
        }
        return nil
    }

    private func updatedCropRect(original: CGRect, handle: CropHandle, dx: CGFloat, dy: CGFloat, image: CGImage) -> CGRect {
        let imgW = CGFloat(image.width)
        let imgH = CGFloat(image.height)
        let minSize: CGFloat = 20

        var minX = original.minX
        var maxX = original.maxX
        var minY = original.minY
        var maxY = original.maxY

        switch handle {
        case .move:
            let clampedDX = max(-original.minX, min(imgW - original.maxX, dx))
            let clampedDY = max(-original.minY, min(imgH - original.maxY, dy))
            return original.offsetBy(dx: clampedDX, dy: clampedDY)
        case .topLeft:
            minX = max(0, min(maxX - minSize, minX + dx))
            minY = max(0, min(maxY - minSize, minY + dy))
        case .top:
            minY = max(0, min(maxY - minSize, minY + dy))
        case .topRight:
            maxX = min(imgW, max(minX + minSize, maxX + dx))
            minY = max(0, min(maxY - minSize, minY + dy))
        case .right:
            maxX = min(imgW, max(minX + minSize, maxX + dx))
        case .bottomRight:
            maxX = min(imgW, max(minX + minSize, maxX + dx))
            maxY = min(imgH, max(minY + minSize, maxY + dy))
        case .bottom:
            maxY = min(imgH, max(minY + minSize, maxY + dy))
        case .bottomLeft:
            minX = max(0, min(maxX - minSize, minX + dx))
            maxY = min(imgH, max(minY + minSize, maxY + dy))
        case .left:
            minX = max(0, min(maxX - minSize, minX + dx))
        }

        return CGRect(x: minX, y: minY, width: maxX - minX, height: maxY - minY)
    }

    public override func draw(_ dirtyRect: NSRect) {
        guard let ctx = NSGraphicsContext.current?.cgContext,
              let vm = viewModel,
              let img = vm.baseImage else {
            return
        }

        // 1. Subtle checkerboard behind transparent snips (like freeform or rounded window captures)
        drawTransparencyCheckerboard(in: ctx, rect: bounds)

        // 2. Draw base image right-side up in our flipped coordinate system
        ctx.saveGState()
        ctx.translateBy(x: 0, y: bounds.height)
        ctx.scaleBy(x: 1, y: -1)
        ctx.interpolationQuality = .high
        ctx.draw(img, in: bounds)
        ctx.restoreGState()

        // 3. Draw committed + active annotations scaled identically to image pixel coordinates
        let sx = bounds.width / CGFloat(img.width)
        let sy = bounds.height / CGFloat(img.height)
        ctx.saveGState()
        ctx.scaleBy(x: sx, y: sy)

        for item in vm.annotations {
            ImageProcessing.drawAnnotation(item, in: ctx)
        }
        if let stroke = activeStroke {
            ImageProcessing.drawAnnotation(.stroke(stroke), in: ctx)
        }
        if let shape = activeShape {
            ImageProcessing.drawAnnotation(.shape(shape), in: ctx)
        }

        ctx.restoreGState()

        // 4. OCR Text Actions overlay
        if vm.activeTool == .textActions {
            drawOCROverlay(in: ctx, vm: vm)
        }

        // 5. Interactive Crop overlay
        if vm.activeTool == .crop, let crop = vm.cropRect {
            drawCropOverlay(in: ctx, cropRectInImage: crop)
        }
    }

    private func drawTransparencyCheckerboard(in ctx: CGContext, rect: CGRect) {
        ctx.setFillColor(NSColor(calibratedWhite: 0.94, alpha: 1.0).cgColor)
        ctx.fill(rect)
        let tile: CGFloat = 10
        ctx.setFillColor(NSColor(calibratedWhite: 0.86, alpha: 1.0).cgColor)
        var y: CGFloat = 0
        var row = 0
        while y < rect.height {
            var x: CGFloat = (row % 2 == 0) ? 0 : tile
            while x < rect.width {
                ctx.fill(CGRect(x: x, y: y, width: tile, height: tile))
                x += tile * 2
            }
            y += tile
            row += 1
        }
    }

    private func drawOCROverlay(in ctx: CGContext, vm: SnipEditorViewModel) {
        // Subtle dim scrim so detected text highlights pop just like Windows 11 Text Actions
        ctx.setFillColor(NSColor(calibratedWhite: 0.0, alpha: 0.16).cgColor)
        ctx.fill(bounds)

        for block in vm.recognizedBlocks {
            let r = imageRectToView(block.rect).insetBy(dx: -2, dy: -2)
            let isHovered = block.id == hoveredBlockID
            let path = CGPath(roundedRect: r, cornerWidth: 3, cornerHeight: 3, transform: nil)

            if isHovered {
                let fill = vm.ocrClickAction == .redact
                    ? NSColor(srgbRed: 0.92, green: 0.22, blue: 0.22, alpha: 0.34)
                    : NSColor(srgbRed: 0.0, green: 0.47, blue: 0.84, alpha: 0.34)
                let stroke = vm.ocrClickAction == .redact
                    ? NSColor(srgbRed: 0.95, green: 0.28, blue: 0.28, alpha: 0.95)
                    : NSColor(srgbRed: 0.1, green: 0.62, blue: 1.0, alpha: 0.95)
                ctx.setFillColor(fill.cgColor)
                ctx.addPath(path)
                ctx.fillPath()
                ctx.setStrokeColor(stroke.cgColor)
                ctx.setLineWidth(1.5)
                ctx.addPath(path)
                ctx.strokePath()
            } else {
                let tint = block.containsSensitiveData
                    ? NSColor(srgbRed: 1.0, green: 0.62, blue: 0.12, alpha: 0.22)
                    : NSColor(srgbRed: 1.0, green: 1.0, blue: 1.0, alpha: 0.20)
                let stroke = block.containsSensitiveData
                    ? NSColor(srgbRed: 1.0, green: 0.62, blue: 0.12, alpha: 0.8)
                    : NSColor(srgbRed: 0.25, green: 0.68, blue: 1.0, alpha: 0.65)
                ctx.setFillColor(tint.cgColor)
                ctx.addPath(path)
                ctx.fillPath()
                ctx.setStrokeColor(stroke.cgColor)
                ctx.setLineWidth(1.0)
                ctx.addPath(path)
                ctx.strokePath()
            }
        }
    }

    private func drawCropOverlay(in ctx: CGContext, cropRectInImage: CGRect) {
        let r = imageRectToView(cropRectInImage)

        // Dim outside the crop rect
        let maskPath = CGMutablePath()
        maskPath.addRect(bounds)
        maskPath.addRect(r)
        ctx.saveGState()
        ctx.addPath(maskPath)
        ctx.setFillColor(NSColor(calibratedWhite: 0.0, alpha: 0.52).cgColor)
        ctx.fillPath(using: .evenOdd)
        ctx.restoreGState()

        // Rule-of-thirds subtle grid
        ctx.setStrokeColor(NSColor(calibratedWhite: 1.0, alpha: 0.35).cgColor)
        ctx.setLineWidth(0.75)
        for i in 1...2 {
            let fx = r.minX + r.width * CGFloat(i) / 3.0
            ctx.move(to: CGPoint(x: fx, y: r.minY))
            ctx.addLine(to: CGPoint(x: fx, y: r.maxY))
            let fy = r.minY + r.height * CGFloat(i) / 3.0
            ctx.move(to: CGPoint(x: r.minX, y: fy))
            ctx.addLine(to: CGPoint(x: r.maxX, y: fy))
        }
        ctx.strokePath()

        // Crisp border
        ctx.setStrokeColor(NSColor.white.cgColor)
        ctx.setLineWidth(2.0)
        ctx.stroke(r)

        // 8 resize handles
        let handlePoints: [CGPoint] = [
            CGPoint(x: r.minX, y: r.minY),
            CGPoint(x: r.midX, y: r.minY),
            CGPoint(x: r.maxX, y: r.minY),
            CGPoint(x: r.maxX, y: r.midY),
            CGPoint(x: r.maxX, y: r.maxY),
            CGPoint(x: r.midX, y: r.maxY),
            CGPoint(x: r.minX, y: r.maxY),
            CGPoint(x: r.minX, y: r.midY)
        ]

        let accent = NSColor(srgbRed: 0.0, green: 0.47, blue: 0.84, alpha: 1.0).cgColor
        for pt in handlePoints {
            let hr = CGRect(x: pt.x - 5.5, y: pt.y - 5.5, width: 11, height: 11)
            ctx.setFillColor(NSColor.white.cgColor)
            ctx.fillEllipse(in: hr)
            ctx.setStrokeColor(accent)
            ctx.setLineWidth(2.0)
            ctx.strokeEllipse(in: hr)
        }
    }
}

public struct AnnotationCanvasRepresentable: NSViewRepresentable {
    @ObservedObject var viewModel: SnipEditorViewModel
    let displaySize: CGSize

    public func makeNSView(context: Context) -> AnnotationCanvasNSView {
        let view = AnnotationCanvasNSView(frame: NSRect(origin: .zero, size: displaySize))
        view.viewModel = viewModel
        return view
    }

    public func updateNSView(_ nsView: AnnotationCanvasNSView, context: Context) {
        nsView.viewModel = viewModel
        if nsView.frame.size != displaySize {
            nsView.frame = NSRect(origin: .zero, size: displaySize)
        }
        nsView.window?.invalidateCursorRects(for: nsView)
        nsView.needsDisplay = true
    }
}
