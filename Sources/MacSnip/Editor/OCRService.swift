import Foundation
import Vision
import CoreGraphics

public enum OCRService {
    /// Runs accurate Vision OCR on a CGImage and returns recognized text blocks in top-left image pixel coordinates,
    /// along with sensitive-data detection (emails & phone numbers) for Windows 11-style Quick Redact.
    public static func recognizeText(in image: CGImage) async throws -> (blocks: [RecognizedTextBlock], sensitiveRects: [(text: String, rect: CGRect)]) {
        try await withCheckedThrowingContinuation { continuation in
            DispatchQueue.global(qos: .userInitiated).async {
                let request = VNRecognizeTextRequest()
                request.recognitionLevel = .accurate
                request.usesLanguageCorrection = true

                let handler = VNImageRequestHandler(cgImage: image, options: [:])
                do {
                    try handler.perform([request])
                    let observations = request.results ?? []
                    let imgW = CGFloat(image.width)
                    let imgH = CGFloat(image.height)

                    var blocks: [RecognizedTextBlock] = []
                    var sensitiveRects: [(text: String, rect: CGRect)] = []

                    for obs in observations {
                        guard let candidate = obs.topCandidates(1).first else { continue }
                        let text = candidate.string
                        let normBox = obs.boundingBox
                        let pixelRect = visionBoxToPixelRect(normBox, width: imgW, height: imgH)

                        let sensitiveRanges = findSensitiveRanges(in: text)
                        blocks.append(RecognizedTextBlock(
                            text: text,
                            rect: pixelRect,
                            containsSensitiveData: !sensitiveRanges.isEmpty
                        ))

                        for range in sensitiveRanges {
                            let subText = String(text[range])
                            if let subBox = try? candidate.boundingBox(for: range)?.boundingBox {
                                let subPixelRect = visionBoxToPixelRect(subBox, width: imgW, height: imgH)
                                sensitiveRects.append((subText, subPixelRect))
                            } else {
                                sensitiveRects.append((subText, pixelRect))
                            }
                        }
                    }

                    // Sort top-to-bottom, left-to-right for natural reading order when copying all text
                    blocks.sort { a, b in
                        if abs(a.rect.minY - b.rect.minY) > 14 {
                            return a.rect.minY < b.rect.minY
                        }
                        return a.rect.minX < b.rect.minX
                    }

                    continuation.resume(returning: (blocks, sensitiveRects))
                } catch {
                    continuation.resume(throwing: error)
                }
            }
        }
    }

    public static func visionBoxToPixelRect(_ box: CGRect, width: CGFloat, height: CGFloat) -> CGRect {
        CGRect(
            x: box.minX * width,
            y: (1.0 - box.maxY) * height,
            width: box.width * width,
            height: box.height * height
        )
    }

    /// Detects email addresses and phone numbers for Quick Redact.
    public static func findSensitiveRanges(in text: String) -> [Range<String.Index>] {
        var ranges: [Range<String.Index>] = []

        // Email pattern
        let emailPattern = #"[A-Za-z0-9._%+\-]+@[A-Za-z0-9.\-]+\.[A-Za-z]{2,}"#
        if let regex = try? NSRegularExpression(pattern: emailPattern) {
            let nsRange = NSRange(text.startIndex..., in: text)
            for match in regex.matches(in: text, range: nsRange) {
                if let r = Range(match.range, in: text) {
                    ranges.append(r)
                }
            }
        }

        // Phone number detector via NSDataDetector + fallback pattern
        if let detector = try? NSDataDetector(types: NSTextCheckingResult.CheckingType.phoneNumber.rawValue) {
            let nsRange = NSRange(text.startIndex..., in: text)
            for match in detector.matches(in: text, range: nsRange) {
                if let r = Range(match.range, in: text) {
                    let digits = text[r].filter(\.isNumber)
                    if digits.count >= 7 && !ranges.contains(where: { $0.overlaps(r) }) {
                        ranges.append(r)
                    }
                }
            }
        }

        return ranges
    }
}
