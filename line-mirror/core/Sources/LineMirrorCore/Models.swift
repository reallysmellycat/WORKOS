import Foundation

/// Who a message belongs to, from the device owner's point of view.
public enum MessageDirection: String, Codable, Sendable {
    case incoming
    case outgoing
    case system
    case unknown
}

/// Where a message came from. Shown in the UI so captured content is never
/// confused with something the app inferred.
public enum CaptureSource: String, Codable, Sendable {
    /// LINE's own "Export chat history" text file.
    case lineExport
    /// On-device OCR of a user-started screen broadcast (Live Mirror).
    case screenCapture
    /// On-device OCR of a screenshot the user shared to the app.
    case screenshot
    /// Typed or pasted by the user.
    case manual
    /// Exact text read from LINE for Mac through the macOS Accessibility API.
    case accessibility
}

/// How much we trust `CapturedMessage.timestamp`.
public enum TimestampPrecision: String, Codable, Sendable {
    /// Date and minute both came from the source.
    case exact
    /// Time came from the source but the day was inferred (or vice versa).
    case approximate
    /// No time information.
    case unknown
}

/// What a message contains. Non-text kinds are placeholders: LINE exports and
/// screen captures only give us a label such as "[Sticker]".
public enum MessageKind: String, Codable, Sendable {
    case text
    case sticker
    case photo
    case video
    case voice
    case file
    case unsent
    case system
}

/// One message as captured from a source, before it is stored.
public struct CapturedMessage: Codable, Sendable, Hashable {
    public var sender: String?
    public var direction: MessageDirection
    public var kind: MessageKind
    public var text: String
    public var timestamp: Date?
    public var timestampPrecision: TimestampPrecision
    /// Time label exactly as it appeared (e.g. "午後3:20"), kept for display
    /// when no full date could be resolved.
    public var displayTime: String?
    public var source: CaptureSource
    /// OCR confidence 0...1, nil for non-OCR sources.
    public var confidence: Double?
    /// True when messages may be missing immediately before this one
    /// (two captures did not overlap). The UI shows a visible marker.
    public var precededByGap: Bool
    /// For outgoing messages: how many people have read it ("Read 3"), when known.
    public var readCount: Int?

    public init(
        sender: String? = nil,
        direction: MessageDirection = .unknown,
        kind: MessageKind = .text,
        text: String,
        timestamp: Date? = nil,
        timestampPrecision: TimestampPrecision = .unknown,
        displayTime: String? = nil,
        source: CaptureSource,
        confidence: Double? = nil,
        precededByGap: Bool = false,
        readCount: Int? = nil
    ) {
        self.sender = sender
        self.direction = direction
        self.kind = kind
        self.text = text
        self.timestamp = timestamp
        self.timestampPrecision = timestampPrecision
        self.displayTime = displayTime
        self.source = source
        self.confidence = confidence
        self.precededByGap = precededByGap
        self.readCount = readCount
    }
}

/// Result of parsing a LINE export file.
public struct ParsedChat: Sendable {
    public var title: String
    /// nil when the header did not say.
    public var isGroup: Bool?
    public var messages: [CapturedMessage]
    /// Distinct senders in order of first appearance. The app asks the user
    /// which one is them, then calls `assigningDirections(myNames:)`.
    public var participants: [String]
    /// Lines that could not be interpreted. Never silently dropped.
    public var warnings: [String]

    /// Marks messages from any of `myNames` as outgoing and the rest as incoming.
    public func assigningDirections(myNames: Set<String>) -> ParsedChat {
        var copy = self
        copy.messages = messages.map { message in
            var m = message
            guard m.direction != .system, let sender = m.sender else { return m }
            m.direction = myNames.contains(sender) ? .outgoing : .incoming
            return m
        }
        return copy
    }
}

/// Classifies LINE placeholder text such as "[Sticker]" / "[スタンプ]".
public enum PlaceholderClassifier {
    private static let table: [String: MessageKind] = [
        "[sticker]": .sticker, "[スタンプ]": .sticker,
        "[photo]": .photo, "[写真]": .photo, "[image]": .photo,
        "[video]": .video, "[動画]": .video,
        "[voice message]": .voice, "[ボイスメッセージ]": .voice, "[audio]": .voice,
        "[file]": .file, "[ファイル]": .file,
    ]

    private static let unsentMarkers = [
        "unsent a message", "メッセージの送信を取り消しました",
    ]

    public static func kind(of text: String) -> MessageKind {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if let kind = table[trimmed.lowercased()] { return kind }
        let lower = trimmed.lowercased()
        if unsentMarkers.contains(where: { lower.contains($0) }) { return .unsent }
        return .text
    }
}
