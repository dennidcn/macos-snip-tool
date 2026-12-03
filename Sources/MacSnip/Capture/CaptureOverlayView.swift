import AppKit
import QuartzCore
import ScreenCaptureKit
import SwiftUI

public enum OverlayCaptureResult {
    case rectangle(FrozenDisplay, CGRect) // rect in pixel coordinates
    case window(FrozenDisplay, WindowCandidate)
    case fullScreen(FrozenDisplay)
    case freeform(FrozenDisplay, [CGPoint]) // polygon in pixel coordinates
}

/// Non-flipped layer-hosting view that displays the frozen CGImage directly via CALayer.contents,
/// avoiding CPU redraws of full Retina screenshots on every mouse event.
final class ScreenshotBackgroundView: NSView {
    override var isFlipped: Bool { false }
    override var isOpaque: Bool { true }

    init(frame: NSRect, image: CGImage, backingScale: CGFloat) {
        super.init(frame: frame)
        let backingLayer = CALayer()
        backingLayer.contents = image
        backingLayer.contentsGravity = .resize
        backingLayer.contentsScale = backingScale
        backingLayer.isOpaque = true
        // Setting `layer` before `wantsLayer = true` creates an AppKit layer-hosting view,
        // guaranteeing `layer` is immediately non-nil and AppKit never overwrites `contents`.
        self.layer = backingLayer
        self.wantsLayer = true
        self.layerContentsRedrawPolicy = .never
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }
}

/// Lightweight transparent overlay view that only renders the dim scrim, selection outline, and HUD badges.
private final class SelectionChromeView: NSView {
    override var isFlipped: Bool { true }
    override var isOpaque: Bool { false }

    weak var owner: CaptureOverlayView?

    override func hitTest(_ point: NSPoint) -> NSView? {
        nil // Pass all mouse events through to CaptureOverlayView
    }

    override func draw(_ dirtyRect: NSRect) {
        guard let owner, let ctx = NSGraphicsContext.current?.cgContext else { return }
        owner.drawSelectionChrome(in: ctx, bounds: bounds)
    }
}

/// Interactive full-display frozen capture view replicating Windows 11's Snipping Tool overlay.
public final class CaptureOverlayView: NSView {
    public private(set) var frozenDisplay: FrozenDisplay
    public var mode: SnipMode {
        didSet {
            resetInteractionState()
            updateCursor()
            refreshHoverForCurrentMouse()
            markChromeNeedsDisplay()
        }
    }

    public var onCapture: ((OverlayCaptureResult) -> Void)?
    public var onCancel: (() -> Void)?
    public var onModeShortcut: ((SnipMode) -> Void)?

    private let backgroundView: ScreenshotBackgroundView
    private let chromeView: SelectionChromeView

    // Rectangle drag state (view points, top-left origin)
    private var dragStart: CGPoint?
    private var dragCurrent: CGPoint?

    // Freeform drag state (view points, top-left origin)
    private var freeformPoints: [CGPoint] = []

    // Window hover state
    private var hoveredWindow: WindowCandidate?
    private var isMouseInside: Bool = false

    private var trackingArea: NSTrackingArea?

    public override var isFlipped: Bool { true }
    public override var isOpaque: Bool { true }
    public override var acceptsFirstResponder: Bool { true }

    public init(frame: NSRect, frozenDisplay: FrozenDisplay, mode: SnipMode) {
        self.frozenDisplay = frozenDisplay
        self.mode = mode
        self.backgroundView = ScreenshotBackgroundView(
            frame: NSRect(origin: .zero, size: frame.size),
            image: frozenDisplay.frozenImage,
            backingScale: frozenDisplay.screen.backingScaleFactor
        )
        self.chromeView = SelectionChromeView(frame: NSRect(origin: .zero, size: frame.size))
        super.init(frame: frame)
        wantsLayer = true

        backgroundView.autoresizingMask = [.width, .height]
        chromeView.autoresizingMask = [.width, .height]
        chromeView.owner = self

        addSubview(backgroundView)
        addSubview(chromeView)
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    /// Updates cached window candidates after background ScreenCaptureKit hydration completes.
    public func updateWindows(_ windows: [WindowCandidate], scWindowsByID: [CGWindowID: SCWindow]) {
        frozenDisplay.windows = windows
        frozenDisplay.scWindowsByID = scWindowsByID
        frozenDisplay.hasLoadedWindows = true

        if mode == .window {
            refreshHoverForCurrentMouse()
        }
    }

    private func markChromeNeedsDisplay() {
        chromeView.needsDisplay = true
    }

    public override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let existing = trackingArea {
            removeTrackingArea(existing)
        }
        let area = NSTrackingArea(
            rect: bounds,
            options: [.activeAlways, .mouseMoved, .mouseEnteredAndExited, .inVisibleRect],
            owner: self,
            userInfo: nil
        )
        addTrackingArea(area)
        trackingArea = area
    }

    public override func resetCursorRects() {
        super.resetCursorRects()
        let cursor = currentCursor()
        addCursorRect(bounds, cursor: cursor)
    }

    private func currentCursor() -> NSCursor {
        switch mode {
        case .rectangle, .freeform:
            return .crosshair
        case .window, .fullScreen:
            return .pointingHand
        }
    }

    private func updateCursor() {
        window?.invalidateCursorRects(for: self)
        currentCursor().set()
    }

    private func resetInteractionState() {
        dragStart = nil
        dragCurrent = nil
        freeformPoints.removeAll()
        hoveredWindow = nil
    }

    public override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        window?.makeFirstResponder(self)
        updateCursor()
        refreshHoverForCurrentMouse()
    }

    private func refreshHoverForCurrentMouse() {
        guard let window else { return }
        let globalMouse = NSEvent.mouseLocation
        let inside = window.frame.contains(globalMouse)
        let mouseChanged = (inside != isMouseInside)
        isMouseInside = inside

        if !inside {
            if hoveredWindow != nil || mouseChanged {
                hoveredWindow = nil
                markChromeNeedsDisplay()
            }
            return
        }

        let windowPoint = window.convertPoint(fromScreen: globalMouse)
        let localPoint = convert(windowPoint, from: nil)
        updateHover(at: localPoint, forceRedrawIfFullScreen: mouseChanged)
    }

    public override func keyDown(with event: NSEvent) {
        if event.keyCode == 53 { // Escape
            onCancel?()
            return
        }
        switch event.charactersIgnoringModifiers {
        case "1": onModeShortcut?(.rectangle)
        case "2": onModeShortcut?(.window)
        case "3": onModeShortcut?(.fullScreen)
        case "4": onModeShortcut?(.freeform)
        default: break
        }
    }

    public override func mouseEntered(with event: NSEvent) {
        let wasInside = isMouseInside
        isMouseInside = true
        updateCursor()
        let pt = convert(event.locationInWindow, from: nil)
        updateHover(at: pt, forceRedrawIfFullScreen: !wasInside)
    }

    public override func mouseExited(with event: NSEvent) {
        let changed = isMouseInside || hoveredWindow != nil
        isMouseInside = false
        hoveredWindow = nil
        if changed {
            markChromeNeedsDisplay()
        }
    }

    public override func mouseMoved(with event: NSEvent) {
        let wasInside = isMouseInside
        isMouseInside = true
        let pt = convert(event.locationInWindow, from: nil)
        updateHover(at: pt, forceRedrawIfFullScreen: !wasInside)
    }

    private func updateHover(at pt: CGPoint, forceRedrawIfFullScreen: Bool) {
        if mode == .window {
            let match = frozenDisplay.windows.first { $0.localFrame.contains(pt) }
            if match?.id != hoveredWindow?.id {
                hoveredWindow = match
                markChromeNeedsDisplay()
            }
        } else if mode == .fullScreen && forceRedrawIfFullScreen {
            markChromeNeedsDisplay()
        }
    }

    public override func mouseDown(with event: NSEvent) {
        let pt = clampedPoint(convert(event.locationInWindow, from: nil))

        switch mode {
        case .rectangle:
            dragStart = pt
            dragCurrent = pt
            markChromeNeedsDisplay()

        case .freeform:
            freeformPoints = [pt]
            markChromeNeedsDisplay()

        case .window:
            if let match = frozenDisplay.windows.first(where: { $0.localFrame.contains(pt) }) {
                onCapture?(.window(frozenDisplay, match))
            }

        case .fullScreen:
            onCapture?(.fullScreen(frozenDisplay))
        }
    }

    public override func mouseDragged(with event: NSEvent) {
        let pt = clampedPoint(convert(event.locationInWindow, from: nil))
        switch mode {
        case .rectangle:
            dragCurrent = pt
            markChromeNeedsDisplay()
        case .freeform:
            if let last = freeformPoints.last {
                if hypot(pt.x - last.x, pt.y - last.y) >= 2.0 {
                    freeformPoints.append(pt)
                    markChromeNeedsDisplay()
                }
            } else {
                freeformPoints = [pt]
                markChromeNeedsDisplay()
            }
        case .window, .fullScreen:
            break
        }
    }

    public override func mouseUp(with event: NSEvent) {
        let pt = clampedPoint(convert(event.locationInWindow, from: nil))
        switch mode {
        case .rectangle:
            guard let start = dragStart else { return }
            dragCurrent = pt
            let rect = normalizedRect(from: start, to: pt)
            dragStart = nil
            dragCurrent = nil
            markChromeNeedsDisplay()

            if rect.width >= 4 && rect.height >= 4 {
                let pixelRect = viewRectToPixelRect(rect)
                onCapture?(.rectangle(frozenDisplay, pixelRect))
            }

        case .freeform:
            freeformPoints.append(pt)
            let captured = freeformPoints
            freeformPoints.removeAll()
            markChromeNeedsDisplay()

            if captured.count >= 4 {
                let pixelPoints = captured.map { viewPointToPixelPoint($0) }
                onCapture?(.freeform(frozenDisplay, pixelPoints))
            }

        case .window, .fullScreen:
            break
        }
    }

    private func clampedPoint(_ pt: CGPoint) -> CGPoint {
        CGPoint(
            x: max(0, min(bounds.width, pt.x)),
            y: max(0, min(bounds.height, pt.y))
        )
    }

    private func normalizedRect(from a: CGPoint, to b: CGPoint) -> CGRect {
        CGRect(x: min(a.x, b.x), y: min(a.y, b.y), width: abs(b.x - a.x), height: abs(b.y - a.y))
    }

    private func viewPointToPixelPoint(_ pt: CGPoint) -> CGPoint {
        let scaleX = CGFloat(frozenDisplay.frozenImage.width) / max(1, bounds.width)
        let scaleY = CGFloat(frozenDisplay.frozenImage.height) / max(1, bounds.height)
        return CGPoint(x: pt.x * scaleX, y: pt.y * scaleY)
    }

    private func viewRectToPixelRect(_ rect: CGRect) -> CGRect {
        let scaleX = CGFloat(frozenDisplay.frozenImage.width) / max(1, bounds.width)
        let scaleY = CGFloat(frozenDisplay.frozenImage.height) / max(1, bounds.height)
        return CGRect(
            x: rect.minX * scaleX,
            y: rect.minY * scaleY,
            width: rect.width * scaleX,
            height: rect.height * scaleY
        )
    }

    fileprivate func drawSelectionChrome(in ctx: CGContext, bounds: CGRect) {
        // Draw Windows 11-style dim overlay with even-odd cutout for active selection.
        let scrimColor = NSColor(calibratedWhite: 0.0, alpha: 0.42).cgColor
        let accentColor = NSColor(srgbRed: 0.0, green: 0.47, blue: 0.84, alpha: 1.0)

        switch mode {
        case .rectangle:
            if let start = dragStart, let current = dragCurrent {
                let sel = normalizedRect(from: start, to: current)
                drawDimOverlay(in: ctx, bounds: bounds, color: scrimColor, cutoutRect: sel)

                // Crisp Windows 11 selection outline
                ctx.setStrokeColor(NSColor(calibratedWhite: 0.0, alpha: 0.55).cgColor)
                ctx.setLineWidth(2.5)
                ctx.stroke(sel)

                ctx.setStrokeColor(NSColor.white.cgColor)
                ctx.setLineWidth(1.5)
                ctx.stroke(sel)

                let pixelRect = viewRectToPixelRect(sel)
                let badgeText = "\(Int(pixelRect.width.rounded())) × \(Int(pixelRect.height.rounded()))"
                drawFloatingBadge(text: badgeText, near: sel, in: bounds)
            } else {
                ctx.setFillColor(scrimColor)
                ctx.fill(bounds)
            }

        case .window:
            if let win = hoveredWindow {
                let rect = win.localFrame.intersection(bounds)
                drawDimOverlay(in: ctx, bounds: bounds, color: scrimColor, cutoutRect: rect)

                // Bright Windows-blue glowing frame around hovered window
                ctx.setStrokeColor(accentColor.withAlphaComponent(0.35).cgColor)
                ctx.setLineWidth(6.0)
                ctx.stroke(rect)

                ctx.setStrokeColor(accentColor.cgColor)
                ctx.setLineWidth(2.5)
                ctx.stroke(rect)

                let titleText = win.title.isEmpty ? win.ownerName : "\(win.ownerName) — \(win.title)"
                let clipped = titleText.count > 48 ? String(titleText.prefix(47)) + "…" : titleText
                drawFloatingBadge(text: clipped, near: rect, in: bounds)
            } else {
                ctx.setFillColor(scrimColor)
                ctx.fill(bounds)
            }

        case .fullScreen:
            if isMouseInside {
                // Highlight full screen ready to click
                ctx.setFillColor(NSColor(calibratedWhite: 0.0, alpha: 0.14).cgColor)
                ctx.fill(bounds)

                ctx.setStrokeColor(accentColor.cgColor)
                ctx.setLineWidth(5.0)
                ctx.stroke(bounds.insetBy(dx: 2.5, dy: 2.5))

                let label = "Click anywhere to capture full screen (\(frozenDisplay.frozenImage.width) × \(frozenDisplay.frozenImage.height))"
                drawCenteredPill(text: label, in: bounds)
            } else {
                ctx.setFillColor(scrimColor)
                ctx.fill(bounds)
            }

        case .freeform:
            if freeformPoints.count >= 2 {
                let cutout = CGMutablePath()
                cutout.addRect(bounds)
                cutout.move(to: freeformPoints[0])
                for pt in freeformPoints.dropFirst() {
                    cutout.addLine(to: pt)
                }
                cutout.closeSubpath()

                ctx.saveGState()
                ctx.addPath(cutout)
                ctx.setFillColor(scrimColor)
                ctx.fillPath(using: .evenOdd)
                ctx.restoreGState()

                // Draw glowing freeform path
                let strokePath = CGMutablePath()
                strokePath.move(to: freeformPoints[0])
                for pt in freeformPoints.dropFirst() {
                    strokePath.addLine(to: pt)
                }

                ctx.setStrokeColor(accentColor.withAlphaComponent(0.6).cgColor)
                ctx.setLineWidth(4.0)
                ctx.setLineCap(.round)
                ctx.setLineJoin(.round)
                ctx.addPath(strokePath)
                ctx.strokePath()

                ctx.setStrokeColor(NSColor.white.cgColor)
                ctx.setLineWidth(2.0)
                ctx.addPath(strokePath)
                ctx.strokePath()
            } else {
                ctx.setFillColor(scrimColor)
                ctx.fill(bounds)
            }
        }
    }

    private func drawDimOverlay(in ctx: CGContext, bounds: CGRect, color: CGColor, cutoutRect: CGRect) {
        let path = CGMutablePath()
        path.addRect(bounds)
        path.addRect(cutoutRect)
        ctx.saveGState()
        ctx.addPath(path)
        ctx.setFillColor(color)
        ctx.fillPath(using: .evenOdd)
        ctx.restoreGState()
    }

    private func drawFloatingBadge(text: String, near rect: CGRect, in bounds: CGRect) {
        let attrs: [NSAttributedString.Key: Any] = [
            .font: NSFont.monospacedDigitSystemFont(ofSize: 12, weight: .medium),
            .foregroundColor: NSColor.white
        ]
        let size = (text as NSString).size(withAttributes: attrs)
        let padH: CGFloat = 10
        let padV: CGFloat = 5
        let pillW = size.width + padH * 2
        let pillH = size.height + padV * 2

        var x = rect.minX
        var y = rect.minY - pillH - 8
        if y < 74 { // Keep clear of the top floating capture bar
            y = rect.maxY + 8
        }
        if y + pillH > bounds.height - 12 {
            y = rect.minY + 10
        }
        x = max(12, min(bounds.width - pillW - 12, x))

        let pillRect = CGRect(x: x, y: y, width: pillW, height: pillH)
        let bg = NSBezierPath(roundedRect: pillRect, xRadius: 6, yRadius: 6)
        NSColor(calibratedWhite: 0.1, alpha: 0.86).setFill()
        bg.fill()
        NSColor(calibratedWhite: 1.0, alpha: 0.18).setStroke()
        bg.lineWidth = 1
        bg.stroke()

        (text as NSString).draw(
            at: CGPoint(x: pillRect.minX + padH, y: pillRect.minY + padV),
            withAttributes: attrs
        )
    }

    private func drawCenteredPill(text: String, in bounds: CGRect) {
        let attrs: [NSAttributedString.Key: Any] = [
            .font: NSFont.systemFont(ofSize: 14, weight: .medium),
            .foregroundColor: NSColor.white
        ]
        let size = (text as NSString).size(withAttributes: attrs)
        let padH: CGFloat = 18
        let padV: CGFloat = 10
        let pillW = size.width + padH * 2
        let pillH = size.height + padV * 2
        let pillRect = CGRect(
            x: (bounds.width - pillW) / 2,
            y: (bounds.height - pillH) / 2,
            width: pillW,
            height: pillH
        )
        let bg = NSBezierPath(roundedRect: pillRect, xRadius: 10, yRadius: 10)
        NSColor(calibratedWhite: 0.1, alpha: 0.85).setFill()
        bg.fill()
        NSColor(calibratedWhite: 1.0, alpha: 0.22).setStroke()
        bg.lineWidth = 1
        bg.stroke()
        (text as NSString).draw(
            at: CGPoint(x: pillRect.minX + padH, y: pillRect.minY + padV),
            withAttributes: attrs
        )
    }
}
