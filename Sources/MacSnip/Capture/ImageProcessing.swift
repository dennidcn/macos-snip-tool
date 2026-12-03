import Foundation
import CoreGraphics
import AppKit
import ImageIO
import UniformTypeIdentifiers

public enum ImageProcessing {
    /// Crops a CGImage to a pixel-space rectangle (top-left origin), clamped safely to image bounds.
    public static func cropRectangle(image: CGImage, rectInPixels: CGRect) -> CGImage? {
        let imageBounds = CGRect(x: 0, y: 0, width: image.width, height: image.height)
        let clamped = rectInPixels.integral.intersection(imageBounds)
        guard !clamped.isNull, clamped.width >= 2, clamped.height >= 2 else {
            return nil
        }
        return image.cropping(to: clamped)
    }

    /// Crops a CGImage to an arbitrary freeform polygon (top-left origin in pixel space),
    /// returning a tight bounding-box image with transparent pixels outside the polygon.
    public static func cropFreeform(image: CGImage, polygonInPixels: [CGPoint]) -> CGImage? {
        guard polygonInPixels.count >= 3 else { return nil }

        var minX = CGFloat.greatestFiniteMagnitude
        var minY = CGFloat.greatestFiniteMagnitude
        var maxX = -CGFloat.greatestFiniteMagnitude
        var maxY = -CGFloat.greatestFiniteMagnitude

        for pt in polygonInPixels {
            minX = min(minX, pt.x)
            minY = min(minY, pt.y)
            maxX = max(maxX, pt.x)
            maxY = max(maxY, pt.y)
        }

        let imageBounds = CGRect(x: 0, y: 0, width: image.width, height: image.height)
        let bbox = CGRect(x: minX, y: minY, width: maxX - minX, height: maxY - minY)
            .integral
            .intersection(imageBounds)

        guard !bbox.isNull, bbox.width >= 2, bbox.height >= 2 else { return nil }
        guard let croppedRectImage = image.cropping(to: bbox) else { return nil }

        let width = Int(bbox.width)
        let height = Int(bbox.height)

        guard let colorSpace = CGColorSpace(name: CGColorSpace.sRGB),
              let ctx = CGContext(
                data: nil,
                width: width,
                height: height,
                bitsPerComponent: 8,
                bytesPerRow: 0,
                space: colorSpace,
                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
              ) else {
            return croppedRectImage
        }

        // Convert top-left origin polygon points into CGContext's bottom-left origin relative to bbox.
        let path = CGMutablePath()
        for (idx, pt) in polygonInPixels.enumerated() {
            let localX = pt.x - bbox.minX
            let localY = CGFloat(height) - (pt.y - bbox.minY)
            if idx == 0 {
                path.move(to: CGPoint(x: localX, y: localY))
            } else {
                path.addLine(to: CGPoint(x: localX, y: localY))
            }
        }
        path.closeSubpath()

        ctx.clear(CGRect(x: 0, y: 0, width: width, height: height))
        ctx.addPath(path)
        ctx.clip()
        ctx.draw(croppedRectImage, in: CGRect(x: 0, y: 0, width: width, height: height))

        return ctx.makeImage()
    }

    /// Renders the base CGImage plus all annotations (redactions, highlighters, strokes, shapes)
    /// into a single composited CGImage at full native pixel resolution.
    public static func renderCompositedImage(
        baseImage: CGImage,
        annotations: [AnnotationItem],
        addBorder: Bool = false
    ) -> CGImage {
        let width = baseImage.width
        let height = baseImage.height
        guard let colorSpace = CGColorSpace(name: CGColorSpace.sRGB),
              let ctx = CGContext(
                data: nil,
                width: width,
                height: height,
                bitsPerComponent: 8,
                bytesPerRow: 0,
                space: colorSpace,
                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
              ) else {
            return baseImage
        }

        // Draw base image right-side up in standard CGContext (bottom-left origin).
        ctx.draw(baseImage, in: CGRect(x: 0, y: 0, width: width, height: height))

        // Flip coordinate system to top-left origin matching stored annotation coordinates.
        ctx.saveGState()
        ctx.translateBy(x: 0, y: CGFloat(height))
        ctx.scaleBy(x: 1, y: -1)

        for item in annotations {
            drawAnnotation(item, in: ctx)
        }

        if addBorder {
            ctx.setStrokeColor(CGColor(srgbRed: 0.25, green: 0.25, blue: 0.28, alpha: 0.9))
            ctx.setLineWidth(2.0)
            ctx.stroke(CGRect(x: 1, y: 1, width: CGFloat(width) - 2, height: CGFloat(height) - 2))
        }

        ctx.restoreGState()
        return ctx.makeImage() ?? baseImage
    }

    /// Draws a single AnnotationItem into a top-left-origin CGContext in image pixel coordinates.
    public static func drawAnnotation(_ item: AnnotationItem, in ctx: CGContext) {
        ctx.saveGState()
        defer { ctx.restoreGState() }

        switch item {
        case .redaction(let redaction):
            ctx.setFillColor(CGColor(srgbRed: 0.04, green: 0.04, blue: 0.05, alpha: 1.0))
            let path = CGPath(roundedRect: redaction.rect.insetBy(dx: -2, dy: -2), cornerWidth: 3, cornerHeight: 3, transform: nil)
            ctx.addPath(path)
            ctx.fillPath()

        case .stroke(let stroke):
            guard !stroke.points.isEmpty else { return }
            if stroke.isHighlighter {
                ctx.setBlendMode(.multiply)
                ctx.setLineCap(.square)
                ctx.setLineJoin(.round)
                // Use opaque-ish RGB multiplied with alpha so highlighter stays vibrant and readable
                ctx.setStrokeColor(stroke.color.cgColor)
            } else {
                ctx.setBlendMode(.normal)
                ctx.setLineCap(.round)
                ctx.setLineJoin(.round)
                ctx.setStrokeColor(stroke.color.cgColor)
            }
            ctx.setLineWidth(stroke.lineWidth)

            if stroke.points.count == 1 {
                let pt = stroke.points[0]
                ctx.setFillColor(stroke.color.cgColor)
                let r = stroke.lineWidth / 2
                ctx.fillEllipse(in: CGRect(x: pt.x - r, y: pt.y - r, width: r * 2, height: r * 2))
            } else {
                let path = smoothPath(for: stroke.points)
                ctx.addPath(path)
                ctx.strokePath()
            }

        case .shape(let shape):
            ctx.setStrokeColor(shape.color.cgColor)
            ctx.setLineWidth(shape.lineWidth)
            ctx.setLineCap(.round)
            ctx.setLineJoin(.round)

            switch shape.kind {
            case .rectangle:
                let rect = shape.boundingRect
                if shape.filled {
                    ctx.setFillColor(RGBA(r: shape.color.r, g: shape.color.g, b: shape.color.b, a: 0.22).cgColor)
                    ctx.fill(rect)
                }
                ctx.stroke(rect)

            case .ellipse:
                let rect = shape.boundingRect
                if shape.filled {
                    ctx.setFillColor(RGBA(r: shape.color.r, g: shape.color.g, b: shape.color.b, a: 0.22).cgColor)
                    ctx.fillEllipse(in: rect)
                }
                ctx.strokeEllipse(in: rect)

            case .line:
                ctx.move(to: shape.start)
                ctx.addLine(to: shape.end)
                ctx.strokePath()

            case .arrow:
                drawArrow(from: shape.start, to: shape.end, lineWidth: shape.lineWidth, color: shape.color.cgColor, in: ctx)
            }
        }
    }

    private static func smoothPath(for points: [CGPoint]) -> CGPath {
        let path = CGMutablePath()
        guard let first = points.first else { return path }
        path.move(to: first)
        if points.count == 2 {
            path.addLine(to: points[1])
            return path
        }
        for i in 1..<(points.count - 1) {
            let current = points[i]
            let next = points[i + 1]
            let mid = CGPoint(x: (current.x + next.x) * 0.5, y: (current.y + next.y) * 0.5)
            path.addQuadCurve(to: mid, control: current)
        }
        if let last = points.last {
            path.addLine(to: last)
        }
        return path
    }

    private static func drawArrow(from start: CGPoint, to end: CGPoint, lineWidth: CGFloat, color: CGColor, in ctx: CGContext) {
        let dx = end.x - start.x
        let dy = end.y - start.y
        let length = hypot(dx, dy)
        guard length > 1 else { return }

        let angle = atan2(dy, dx)
        let headLength = max(14.0, lineWidth * 4.2)
        let headAngle: CGFloat = .pi / 6.5

        // Shorten shaft slightly so stroke cap doesn't poke past the arrowhead tip
        let shaftEnd = CGPoint(
            x: end.x - cos(angle) * (lineWidth * 0.8),
            y: end.y - sin(angle) * (lineWidth * 0.8)
        )

        ctx.setStrokeColor(color)
        ctx.setLineWidth(lineWidth)
        ctx.move(to: start)
        ctx.addLine(to: shaftEnd)
        ctx.strokePath()

        let p1 = CGPoint(
            x: end.x - headLength * cos(angle - headAngle),
            y: end.y - headLength * sin(angle - headAngle)
        )
        let p2 = CGPoint(
            x: end.x - headLength * cos(angle + headAngle),
            y: end.y - headLength * sin(angle + headAngle)
        )

        ctx.setFillColor(color)
        ctx.beginPath()
        ctx.move(to: end)
        ctx.addLine(to: p1)
        ctx.addLine(to: p2)
        ctx.closePath()
        ctx.fillPath()
    }

    /// Hit-test for stroke eraser (image pixel coordinates).
    public static func hitTestAnnotation(_ item: AnnotationItem, at point: CGPoint, tolerance: CGFloat = 14) -> Bool {
        switch item {
        case .redaction(let r):
            return r.rect.insetBy(dx: -tolerance, dy: -tolerance).contains(point)

        case .stroke(let s):
            let hitDist = max(tolerance, s.lineWidth * 0.65)
            if s.points.count == 1 {
                return hypot(s.points[0].x - point.x, s.points[0].y - point.y) <= hitDist
            }
            for i in 0..<(s.points.count - 1) {
                if distanceFromPoint(point, toSegmentStart: s.points[i], end: s.points[i + 1]) <= hitDist {
                    return true
                }
            }
            return false

        case .shape(let sh):
            let hitDist = max(tolerance, sh.lineWidth * 0.8)
            switch sh.kind {
            case .line, .arrow:
                return distanceFromPoint(point, toSegmentStart: sh.start, end: sh.end) <= hitDist
            case .rectangle:
                let rect = sh.boundingRect
                if sh.filled && rect.contains(point) { return true }
                let outer = rect.insetBy(dx: -hitDist, dy: -hitDist)
                let inner = rect.insetBy(dx: hitDist, dy: hitDist)
                return outer.contains(point) && (inner.isNull || !inner.contains(point))
            case .ellipse:
                let rect = sh.boundingRect
                guard rect.width > 1 && rect.height > 1 else { return false }
                let cx = rect.midX
                let cy = rect.midY
                let rx = rect.width / 2
                let ry = rect.height / 2
                let norm = pow((point.x - cx) / rx, 2) + pow((point.y - cy) / ry, 2)
                if sh.filled { return norm <= 1.15 }
                let outerRx = rx + hitDist
                let outerRy = ry + hitDist
                let innerRx = max(1, rx - hitDist)
                let innerRy = max(1, ry - hitDist)
                let inOuter = pow((point.x - cx) / outerRx, 2) + pow((point.y - cy) / outerRy, 2) <= 1.0
                let inInner = (rx > hitDist && ry > hitDist)
                    ? (pow((point.x - cx) / innerRx, 2) + pow((point.y - cy) / innerRy, 2) < 1.0)
                    : false
                return inOuter && !inInner
            }
        }
    }

    public static func distanceFromPoint(_ p: CGPoint, toSegmentStart a: CGPoint, end b: CGPoint) -> CGFloat {
        let dx = b.x - a.x
        let dy = b.y - a.y
        let lenSq = dx * dx + dy * dy
        if lenSq < 0.0001 {
            return hypot(p.x - a.x, p.y - a.y)
        }
        let t = max(0, min(1, ((p.x - a.x) * dx + (p.y - a.y) * dy) / lenSq))
        let proj = CGPoint(x: a.x + t * dx, y: a.y + t * dy)
        return hypot(p.x - proj.x, p.y - proj.y)
    }

    /// Translates and clamps annotations after a crop operation.
    public static func translateAnnotations(_ annotations: [AnnotationItem], afterCroppingTo cropRect: CGRect) -> [AnnotationItem] {
        let ox = cropRect.minX
        let oy = cropRect.minY
        let newBounds = CGRect(x: 0, y: 0, width: cropRect.width, height: cropRect.height)

        return annotations.compactMap { item in
            switch item {
            case .stroke(var s):
                s.points = s.points.map { CGPoint(x: $0.x - ox, y: $0.y - oy) }
                let intersects = s.points.contains { newBounds.insetBy(dx: -s.lineWidth, dy: -s.lineWidth).contains($0) }
                return intersects ? .stroke(s) : nil

            case .shape(var sh):
                sh.start = CGPoint(x: sh.start.x - ox, y: sh.start.y - oy)
                sh.end = CGPoint(x: sh.end.x - ox, y: sh.end.y - oy)
                return sh.boundingRect.insetBy(dx: -sh.lineWidth, dy: -sh.lineWidth).intersects(newBounds) ? .shape(sh) : nil

            case .redaction(var r):
                let shifted = r.rect.offsetBy(dx: -ox, dy: -oy)
                let clipped = shifted.intersection(newBounds)
                guard !clipped.isNull, clipped.width > 1, clipped.height > 1 else { return nil }
                r.rect = clipped
                return .redaction(r)
            }
        }
    }

    /// Encodes a CGImage to PNG Data via ImageIO (significantly faster than NSBitmapImageRep).
    public static func pngData(from image: CGImage) -> Data? {
        let data = NSMutableData()
        guard let dest = CGImageDestinationCreateWithData(
            data as CFMutableData,
            UTType.png.identifier as CFString,
            1,
            nil
        ) else {
            return nil
        }
        CGImageDestinationAddImage(dest, image, nil)
        guard CGImageDestinationFinalize(dest) else { return nil }
        return data as Data
    }

    /// Encodes a CGImage to JPEG Data via ImageIO.
    public static func jpegData(from image: CGImage, quality: CGFloat = 0.92) -> Data? {
        let data = NSMutableData()
        guard let dest = CGImageDestinationCreateWithData(
            data as CFMutableData,
            UTType.jpeg.identifier as CFString,
            1,
            nil
        ) else {
            return nil
        }
        let options: [CFString: Any] = [
            kCGImageDestinationLossyCompressionQuality: quality
        ]
        CGImageDestinationAddImage(dest, image, options as CFDictionary)
        guard CGImageDestinationFinalize(dest) else { return nil }
        return data as Data
    }

    /// Encodes a CGImage to TIFF Data via ImageIO.
    public static func tiffData(from image: CGImage) -> Data? {
        let data = NSMutableData()
        guard let dest = CGImageDestinationCreateWithData(
            data as CFMutableData,
            UTType.tiff.identifier as CFString,
            1,
            nil
        ) else {
            return nil
        }
        CGImageDestinationAddImage(dest, image, nil)
        guard CGImageDestinationFinalize(dest) else { return nil }
        return data as Data
    }

    /// Copies a CGImage to the macOS general pasteboard as PNG + TIFF so every app pastes it crisply.
    @MainActor
    public static func copyToPasteboard(_ image: CGImage, precomputedPNG: Data? = nil) {
        let pasteboard = NSPasteboard.general
        pasteboard.clearContents()
        if let png = precomputedPNG ?? pngData(from: image) {
            let item = NSPasteboardItem()
            item.setData(png, forType: .png)
            if let tiff = tiffData(from: image) {
                item.setData(tiff, forType: .tiff)
            }
            pasteboard.writeObjects([item])
        } else {
            let nsImage = NSImage(cgImage: image, size: NSSize(width: image.width, height: image.height))
            pasteboard.writeObjects([nsImage])
        }
    }

    /// Auto-saves a screenshot PNG using Windows 11 Snipping Tool naming convention: `Screenshot YYYY-MM-DD HHMMSS.png`
    public static func autoSaveImage(_ image: CGImage, directoryPath: String, precomputedPNG: Data? = nil) -> URL? {
        let fm = FileManager.default
        let dirURL = URL(fileURLWithPath: directoryPath, isDirectory: true)
        try? fm.createDirectory(at: dirURL, withIntermediateDirectories: true)

        let formatter = DateFormatter()
        formatter.dateFormat = "yyyy-MM-dd HHmmss"
        let baseName = "Screenshot \(formatter.string(from: Date()))"
        var fileURL = dirURL.appendingPathComponent("\(baseName).png")
        var counter = 1
        while fm.fileExists(atPath: fileURL.path) {
            fileURL = dirURL.appendingPathComponent("\(baseName) (\(counter)).png")
            counter += 1
        }

        guard let data = precomputedPNG ?? pngData(from: image) else { return nil }
        do {
            try data.write(to: fileURL)
            return fileURL
        } catch {
            return nil
        }
    }
}
