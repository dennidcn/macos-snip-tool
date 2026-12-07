import Testing
import AppKit
import CoreGraphics
import Carbon
@testable import MacSnipCore

struct MacSnipTests {

    private func makeSolidImage(width: Int, height: Int, r: CGFloat = 0.2, g: CGFloat = 0.6, b: CGFloat = 0.9) -> CGImage {
        let cs = CGColorSpace(name: CGColorSpace.sRGB)!
        let ctx = CGContext(
            data: nil,
            width: width,
            height: height,
            bitsPerComponent: 8,
            bytesPerRow: 0,
            space: cs,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        )!
        ctx.setFillColor(CGColor(srgbRed: r, green: g, blue: b, alpha: 1.0))
        ctx.fill(CGRect(x: 0, y: 0, width: width, height: height))
        return ctx.makeImage()!
    }

    private func pixelAlpha(in image: CGImage, x: Int, y: Int) -> UInt8 {
        let cs = CGColorSpace(name: CGColorSpace.sRGB)!
        var pixel: [UInt8] = [0, 0, 0, 0]
        let ctx = CGContext(
            data: &pixel,
            width: 1,
            height: 1,
            bitsPerComponent: 8,
            bytesPerRow: 4,
            space: cs,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        )!
        ctx.draw(image, in: CGRect(x: -CGFloat(x), y: -CGFloat(image.height - 1 - y), width: CGFloat(image.width), height: CGFloat(image.height)))
        return pixel[3]
    }

    @Test func rectangleCropAndClamping() {
        let img = makeSolidImage(width: 200, height: 100)
        let cropped = ImageProcessing.cropRectangle(image: img, rectInPixels: CGRect(x: 50, y: 20, width: 300, height: 40))
        #expect(cropped != nil)
        #expect(cropped?.width == 150)
        #expect(cropped?.height == 40)
    }

    @Test func freeformCropTransparencyOutsidePolygon() throws {
        let img = makeSolidImage(width: 100, height: 100)
        let diamond = [
            CGPoint(x: 50, y: 10),
            CGPoint(x: 90, y: 50),
            CGPoint(x: 50, y: 90),
            CGPoint(x: 10, y: 50)
        ]
        let cropped = try #require(ImageProcessing.cropFreeform(image: img, polygonInPixels: diamond))
        #expect(cropped.width == 80)
        #expect(cropped.height == 80)
        #expect(pixelAlpha(in: cropped, x: 40, y: 40) == 255)
        #expect(pixelAlpha(in: cropped, x: 2, y: 2) == 0)
    }

    @Test func renderCompositedImageWithAnnotations() {
        let img = makeSolidImage(width: 120, height: 80, r: 1, g: 1, b: 1)
        let annotations: [AnnotationItem] = [
            .stroke(StrokeAnnotation(points: [CGPoint(x: 10, y: 10), CGPoint(x: 60, y: 40)], color: .red, lineWidth: 4, isHighlighter: false)),
            .stroke(StrokeAnnotation(points: [CGPoint(x: 20, y: 50), CGPoint(x: 100, y: 50)], color: RGBA.highlighterPalette[0], lineWidth: 16, isHighlighter: true)),
            .shape(ShapeAnnotation(kind: .arrow, start: CGPoint(x: 15, y: 70), end: CGPoint(x: 95, y: 20), color: .blue, lineWidth: 3)),
            .redaction(RedactionAnnotation(rect: CGRect(x: 70, y: 10, width: 40, height: 18), sourceText: "secret"))
        ]
        let rendered = ImageProcessing.renderCompositedImage(baseImage: img, annotations: annotations, addBorder: true)
        #expect(rendered.width == 120)
        #expect(rendered.height == 80)
        #expect(ImageProcessing.pngData(from: rendered) != nil)
    }

    @Test func eraserHitTesting() {
        let stroke = AnnotationItem.stroke(StrokeAnnotation(
            points: [CGPoint(x: 10, y: 10), CGPoint(x: 110, y: 10)],
            color: .red,
            lineWidth: 4,
            isHighlighter: false
        ))
        #expect(ImageProcessing.hitTestAnnotation(stroke, at: CGPoint(x: 60, y: 14), tolerance: 10))
        #expect(!ImageProcessing.hitTestAnnotation(stroke, at: CGPoint(x: 60, y: 45), tolerance: 10))

        let rectShape = AnnotationItem.shape(ShapeAnnotation(
            kind: .rectangle,
            start: CGPoint(x: 20, y: 20),
            end: CGPoint(x: 120, y: 120),
            color: .blue,
            lineWidth: 4,
            filled: false
        ))
        #expect(ImageProcessing.hitTestAnnotation(rectShape, at: CGPoint(x: 20, y: 70), tolerance: 10))
        #expect(!ImageProcessing.hitTestAnnotation(rectShape, at: CGPoint(x: 70, y: 70), tolerance: 10))
    }

    @Test func translateAnnotationsAfterCrop() {
        let items: [AnnotationItem] = [
            .stroke(StrokeAnnotation(points: [CGPoint(x: 60, y: 60), CGPoint(x: 90, y: 90)], color: .red, lineWidth: 4, isHighlighter: false)),
            .redaction(RedactionAnnotation(rect: CGRect(x: 5, y: 5, width: 10, height: 10), sourceText: "outside"))
        ]
        let translated = ImageProcessing.translateAnnotations(items, afterCroppingTo: CGRect(x: 50, y: 50, width: 100, height: 100))
        #expect(translated.count == 1)
        if case .stroke(let s) = translated[0] {
            #expect(s.points[0] == CGPoint(x: 10, y: 10))
            #expect(s.points[1] == CGPoint(x: 40, y: 40))
        } else {
            Issue.record("Expected translated stroke")
        }
    }

    @Test func ocrSensitiveDataDetection() {
        let sample = "Reach me at alex.taylor@example.com or call (415) 555-0199 today."
        let ranges = OCRService.findSensitiveRanges(in: sample)
        let matches = ranges.map { String(sample[$0]) }
        #expect(matches.contains("alex.taylor@example.com"))
        #expect(matches.contains { $0.contains("555-0199") })
    }

    @Test func visionBoxToPixelRect() {
        let rect = OCRService.visionBoxToPixelRect(CGRect(x: 0.1, y: 0.2, width: 0.5, height: 0.3), width: 1000, height: 500)
        #expect(abs(rect.minX - 100) < 0.01)
        #expect(abs(rect.minY - 250) < 0.01)
        #expect(abs(rect.width - 500) < 0.01)
        #expect(abs(rect.height - 150) < 0.01)
    }

    @Test func hotkeyDisplayFormatting() {
        #expect(HotkeyFormatter.displayString(for: .defaultSnip) == "⌃⇧S")
        let cmdShift4 = HotkeyConfig(keyCode: UInt32(kVK_ANSI_4), modifiers: UInt32(cmdKey | shiftKey))
        #expect(HotkeyFormatter.displayString(for: cmdShift4) == "⇧⌘4")
    }

    @Test func captureTimeoutReturnsValueBeforeDeadline() async throws {
        let value = try await withCaptureTimeout(seconds: 1.0) {
            try await Task.sleep(nanoseconds: 10_000_000)
            return 42
        }
        #expect(value == 42)
    }

    @Test func captureTimeoutEscapesStalledOperation() async {
        let start = CFAbsoluteTimeGetCurrent()
        do {
            let _: Int = try await withCaptureTimeout(seconds: 0.08) {
                // Simulate a non-cooperative / stalled XPC completion handler that ignores cancellation
                // and only returns long after the timeout deadline.
                await withCheckedContinuation { continuation in
                    DispatchQueue.global().asyncAfter(deadline: .now() + 0.3) {
                        continuation.resume(returning: 99)
                    }
                }
            }
            Issue.record("Expected CaptureError.timedOut")
        } catch let error as CaptureError {
            #expect(error == .timedOut)
            let elapsed = CFAbsoluteTimeGetCurrent() - start
            #expect(elapsed < 0.25)
        } catch {
            Issue.record("Unexpected error: \(error)")
        }
    }

    @Test func imageIOEncodingFormats() {
        let img = makeSolidImage(width: 64, height: 48, r: 0.4, g: 0.7, b: 0.2)
        let png = ImageProcessing.pngData(from: img)
        let jpeg = ImageProcessing.jpegData(from: img, quality: 0.9)
        let tiff = ImageProcessing.tiffData(from: img)

        #expect(png != nil && !(png?.isEmpty ?? true))
        #expect(jpeg != nil && !(jpeg?.isEmpty ?? true))
        #expect(tiff != nil && !(tiff?.isEmpty ?? true))
    }

    @Test @MainActor func renderedImageSkipsCopyWhenUnmodified() {
        let img = makeSolidImage(width: 80, height: 60)
        let vm = SnipEditorViewModel()
        let originalBorderSetting = AppSettings.shared.addBorderToSnips
        AppSettings.shared.addBorderToSnips = false
        defer { AppSettings.shared.addBorderToSnips = originalBorderSetting }

        vm.loadNewSnip(img)
        let rendered = vm.renderedImage()
        #expect(rendered === img)
    }

    @Test @MainActor func screenshotBackgroundViewHostsImageLayerImmediately() {
        let img = makeSolidImage(width: 100, height: 50)
        let view = ScreenshotBackgroundView(frame: NSRect(x: 0, y: 0, width: 100, height: 50), image: img, backingScale: 2.0)
        #expect(view.isFlipped == false)
        #expect(view.isOpaque == true)
        #expect(view.layer != nil)
        #expect(view.layer?.contents != nil)
        #expect(view.layer?.contentsScale == 2.0)
    }

    @Test func captureStateMachineImmediateCaptureAndToggleCancel() {
        var sm = CaptureSessionStateMachine()
        #expect(sm.state == .idle)

        // First trigger starts capture with generation 1.
        #expect(sm.handleTrigger(delaySeconds: 0) == .startCapture(generation: 1))
        #expect(sm.state == .capturingScreens(generation: 1))

        // Duplicate press while capturing is debounced/ignored.
        #expect(sm.handleTrigger(delaySeconds: 0) == .ignore)

        // Capture succeeds -> overlay becomes active.
        #expect(sm.finishCapture(generation: 1, succeeded: true) == true)
        #expect(sm.state == .overlayActive)

        // Trigger while overlay is active requests toggle-cancel.
        #expect(sm.handleTrigger(delaySeconds: 0) == .cancelOverlay)

        // Overlay dismissal returns to idle.
        sm.finishOverlay()
        #expect(sm.state == .idle)
    }

    @Test func captureStateMachineCountdownLifecycle() {
        var sm = CaptureSessionStateMachine()

        // Delayed trigger enters countdown.
        #expect(sm.handleTrigger(delaySeconds: 3) == .startCountdown)
        #expect(sm.state == .countingDown)

        // Second trigger while counting down requests cancel.
        #expect(sm.handleTrigger(delaySeconds: 3) == .cancelCountdown)
        #expect(sm.cancelCountdown() == true)
        #expect(sm.state == .idle)
        #expect(sm.beginCaptureAfterCountdown() == nil)

        // Restart countdown and let it fire into capture.
        #expect(sm.handleTrigger(delaySeconds: 5) == .startCountdown)
        let gen = sm.beginCaptureAfterCountdown()
        #expect(gen == 1)
        #expect(sm.state == .capturingScreens(generation: 1))
    }

    @Test func captureStateMachineRejectsStaleGeneration() {
        var sm = CaptureSessionStateMachine()

        // Capture 1 fails (e.g. timeout) and resets cleanly to idle.
        #expect(sm.handleTrigger(delaySeconds: 0) == .startCapture(generation: 1))
        #expect(sm.finishCapture(generation: 1, succeeded: false) == true)
        #expect(sm.state == .idle)

        // Capture 2 starts.
        #expect(sm.handleTrigger(delaySeconds: 0) == .startCapture(generation: 2))
        #expect(sm.state == .capturingScreens(generation: 2))

        // Stale completion for generation 1 must be rejected without disturbing generation 2.
        #expect(sm.finishCapture(generation: 1, succeeded: true) == false)
        #expect(sm.state == .capturingScreens(generation: 2))

        // Generation 2 completes normally.
        #expect(sm.finishCapture(generation: 2, succeeded: true) == true)
        #expect(sm.state == .overlayActive)
    }

    @Test @MainActor func undoMemorySeparatesAnnotationsAndCapsImageSnapshots() {
        let vm = SnipEditorViewModel()
        let base = makeSolidImage(width: 400, height: 300)
        vm.loadNewSnip(base)

        // Annotation-only undo steps should retain zero CGImage snapshots.
        for i in 0..<15 {
            vm.addAnnotation(.stroke(StrokeAnnotation(
                points: [CGPoint(x: CGFloat(i), y: 10), CGPoint(x: CGFloat(i + 20), y: 20)],
                color: .red,
                lineWidth: 4,
                isHighlighter: false
            )))
        }
        #expect(vm.undoStackCount == 15)
        #expect(vm.retainedUndoImageCount == 0)

        // Repeated crops should cap retained CGImage snapshots to maxImageUndoDepth.
        for step in 1...12 {
            let inset = CGFloat(step * 4)
            vm.cropRect = CGRect(x: 2, y: 2, width: CGFloat(vm.baseImage!.width) - 4, height: CGFloat(vm.baseImage!.height) - 4)
            _ = inset
            vm.applyCrop()
        }
        #expect(vm.retainedUndoImageCount == vm.maxImageUndoDepth)
        let widthBeforeUndo = vm.baseImage!.width
        vm.undo()
        #expect(vm.baseImage!.width == widthBeforeUndo + 4)
        vm.redo()
        #expect(vm.baseImage!.width == widthBeforeUndo)
    }

    @Test @MainActor func updaterConfigurationValidation() {
        let validFeed = "https://github.com/dennidcn/macos-snip-tool/releases/latest/download/appcast.xml"
        let validKey = "2w4TAWqxwDETwhmeiTMRVG2h1hT4HttxhpOK9SxeIew="

        #expect(UpdaterManager.hasValidConfiguration(bundleExtension: "app", feedURL: validFeed, publicEDKey: validKey))
        #expect(!UpdaterManager.hasValidConfiguration(bundleExtension: "", feedURL: validFeed, publicEDKey: validKey))
        #expect(!UpdaterManager.hasValidConfiguration(bundleExtension: "app", feedURL: "http://example.com/appcast.xml", publicEDKey: validKey))
        #expect(!UpdaterManager.hasValidConfiguration(bundleExtension: "app", feedURL: "", publicEDKey: validKey))
        #expect(!UpdaterManager.hasValidConfiguration(bundleExtension: "app", feedURL: validFeed, publicEDKey: "__PLACEHOLDER__"))
        #expect(!UpdaterManager.hasValidConfiguration(bundleExtension: "app", feedURL: validFeed, publicEDKey: nil))

        // In `swift test`, Bundle.main is not a packaged .app bundle, so UpdaterManager safely stays inactive.
        let manager = UpdaterManager()
        #expect(!manager.isAvailable)
        #expect(!manager.canCheckForUpdates)
    }
}
