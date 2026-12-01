import Foundation
import CoreGraphics
import ImageIO
import Vision
import LineMirrorCore

/// Options shared by every command.
struct PipelineOptions {
    /// Crop (normalised x,y,w,h, origin top-left) applied before OCR, e.g.
    /// to keep only the chat pane of the LINE for Mac window.
    var crop: CGRect?
    var layout = ChatLayout()
    var printRaw = false
    var conversationTitle: String?
    var saveFramesTo: URL?
    /// Mask message text in printed output (for sharing logs).
    var redact = false
}

enum OCR {
    /// Apple Vision text recognition, on device. Japanese needs `.accurate`
    /// (the fast recogniser only covers Latin-script languages).
    static func recognize(_ image: CGImage) throws -> [OCRLine] {
        let request = VNRecognizeTextRequest()
        request.recognitionLevel = .accurate
        request.recognitionLanguages = ["ja-JP", "en-US"]
        request.usesLanguageCorrection = true
        let handler = VNImageRequestHandler(cgImage: image, options: [:])
        try handler.perform([request])
        let observations = request.results ?? []
        return observations.compactMap { observation -> OCRLine? in
            guard let candidate = observation.topCandidates(1).first else { return nil }
            let b = observation.boundingBox // normalised, origin bottom-left
            return OCRLine(
                text: candidate.string,
                box: NormalizedRect(x: Double(b.minX), y: Double(1 - b.maxY), width: Double(b.width), height: Double(b.height)),
                confidence: Double(candidate.confidence)
            )
        }
    }
}

enum Images {
    static func load(_ url: URL) -> CGImage? {
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil) else { return nil }
        return CGImageSourceCreateImageAtIndex(source, 0, nil)
    }

    static func savePNG(_ image: CGImage, to url: URL) {
        guard let destination = CGImageDestinationCreateWithURL(url as CFURL, "public.png" as CFString, 1, nil) else { return }
        CGImageDestinationAddImage(destination, image, nil)
        CGImageDestinationFinalize(destination)
    }

    static func crop(_ image: CGImage, to rect: CGRect?) -> CGImage {
        guard let rect else { return image }
        let w = CGFloat(image.width), h = CGFloat(image.height)
        let pixels = CGRect(x: rect.minX * w, y: rect.minY * h, width: rect.width * w, height: rect.height * h).integral
        return image.cropping(to: pixels) ?? image
    }
}

/// Keeps one merged transcript per conversation (keyed by the header title)
/// and prints only what is new, so the terminal reads like a live mirror.
final class Mirror {
    var options: PipelineOptions
    private(set) var transcripts: [String: [CapturedMessage]] = [:]
    private var lastFrameText: String?
    private var lastTitle: String?
    private var frameIndex = 0

    init(options: PipelineOptions) { self.options = options }

    /// Returns false when the frame was identical to the previous one.
    @discardableResult
    func process(_ fullImage: CGImage, captureDate: Date) throws -> Bool {
        let image = Images.crop(fullImage, to: options.crop)
        let started = Date()
        let lines = try OCR.recognize(image)
        let ocrSeconds = Date().timeIntervalSince(started)

        let frameText = lines.map(\.text).joined(separator: "\n")
        if frameText == lastFrameText { return false }
        lastFrameText = frameText
        frameIndex += 1

        if let dir = options.saveFramesTo {
            Images.savePNG(image, to: dir.appendingPathComponent(String(format: "frame-%04d.png", frameIndex)))
        }

        if options.printRaw {
            print("── frame \(frameIndex): \(lines.count) OCR lines, \(String(format: "%.2f", ocrSeconds))s, \(image.width)×\(image.height)px")
            for l in lines.sorted(by: { $0.box.minY < $1.box.minY }) {
                print(String(format: "   x=%.3f y=%.3f w=%.3f h=%.3f c=%.2f  ", l.box.x, l.box.y, l.box.width, l.box.height, l.confidence) + (options.redact ? Redactor.redact(l.text) : l.text))
            }
        }

        let parser = ChatScreenParser(layout: options.layout)
        let snapshot = parser.parse(lines, captureDate: captureDate, conversationTitle: options.conversationTitle)
        let title = options.conversationTitle ?? snapshot.headerTitle ?? "(unknown chat)"
        if title != lastTitle {
            print("\n═══ \(title) ═══")
            lastTitle = title
        }
        let existing = transcripts[title] ?? []
        let merge = TranscriptMerger.mergeSequence(existing: existing, incoming: snapshot.messages)
        transcripts[title] = merge.messages

        // Print the messages that are new in this frame, in transcript order.
        let newOnes = merge.messages.filter { m in !existing.contains(m) }
        for m in newOnes { print(Self.format(m, redact: options.redact)) }
        if options.printRaw {
            print("   (+\(merge.added) new, \(merge.duplicatesSkipped) already known, \(snapshot.droppedPartial) cut off at edge\(merge.gapInserted ? ", GAP" : ""))")
        }
        return true
    }

    static func format(_ m: CapturedMessage, redact: Bool = false) -> String {
        var out = ""
        if m.precededByGap { out += "   ⋯ messages may be missing here ⋯\n" }
        let arrow: String
        switch m.direction {
        case .incoming: arrow = "←"
        case .outgoing: arrow = "→"
        case .system: arrow = "·"
        case .unknown: arrow = "?"
        }
        let who = m.direction == .outgoing ? "me" : (m.sender.map { redact ? Redactor.redact($0) : $0 } ?? "")
        let time = m.displayTime.map { " \($0)" } ?? ""
        let lowConfidence = (m.confidence ?? 1) < 0.5 ? " (low OCR confidence)" : ""
        let body = (redact ? Redactor.redact(m.text) : m.text).replacingOccurrences(of: "\n", with: "\n      ")
        out += " \(arrow) \(who)\(time)\(lowConfidence)\n      \(body)"
        return out
    }

    func writeJSON(to url: URL) throws {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        encoder.dateEncodingStrategy = .iso8601
        try encoder.encode(transcripts).write(to: url)
    }
}
