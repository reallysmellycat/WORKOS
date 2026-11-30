import Foundation

/// A rectangle in normalised screen coordinates: origin top-left, y grows
/// downwards, 0...1 on both axes. (Vision uses a bottom-left origin; the iOS
/// adapter flips it before calling the parser.)
public struct NormalizedRect: Codable, Sendable, Hashable {
    public var x: Double, y: Double, width: Double, height: Double
    public init(x: Double, y: Double, width: Double, height: Double) {
        self.x = x; self.y = y; self.width = width; self.height = height
    }
    public var minX: Double { x }
    public var maxX: Double { x + width }
    public var minY: Double { y }
    public var maxY: Double { y + height }
    public var midX: Double { x + width / 2 }
    public var midY: Double { y + height / 2 }
}

/// One line of text recognised by OCR.
public struct OCRLine: Codable, Sendable, Hashable {
    public var text: String
    public var box: NormalizedRect
    public var confidence: Double
    public init(text: String, box: NormalizedRect, confidence: Double = 1) {
        self.text = text; self.box = box; self.confidence = confidence
    }
}

/// Geometry of the LINE chat screen. The defaults are a starting point;
/// they must be tuned against real screenshots (different iPhone sizes,
/// Dynamic Type sizes, light/dark LINE themes).
public struct ChatLayout: Sendable {
    /// Everything above this is the navigation bar (chat title).
    public var contentTop: Double = 0.11
    /// Everything below this is the input bar / keyboard.
    public var contentBottom: Double = 0.90
    /// Incoming bubbles start left of this (after the avatar).
    public var incomingMaxStartX: Double = 0.24
    /// Centred lines narrower than this are date separators / system notices.
    public var centeredMaxWidth: Double = 0.7
    public var centeredTolerance: Double = 0.06
    /// Bubbles this close to the content edges are probably cut off.
    public var edgeMargin: Double = 0.012
    /// Two lines join one bubble when the gap between them is below
    /// this multiple of the line height.
    public var lineJoinFactor: Double = 0.9
    /// Lines shorter than this fraction of the median height are labels
    /// (sender names, times, read receipts).
    public var smallTextFactor: Double = 0.85

    public init() {}
}

/// What one screen frame contained.
public struct ScreenSnapshot: Sendable {
    /// Chat title from the navigation bar, used to notice when the user
    /// switched to a different conversation.
    public var headerTitle: String?
    /// Messages fully visible on screen, top to bottom.
    public var messages: [CapturedMessage]
    /// Bubbles skipped because they were cut off at the top/bottom edge.
    /// They are captured once scrolled fully into view.
    public var droppedPartial: Int
}

/// Turns OCR lines from a LINE chat screen into messages.
///
/// Heuristics (documented so they can be tuned):
/// - Incoming bubbles hug the left (after the avatar); outgoing hug the right.
/// - "既読" / "Read" appears only beside *outgoing* messages.
/// - The time label sits beside the bubble's bottom edge, on the outer side.
/// - Group chats show the sender's name in small text above incoming bubbles.
/// - Centred short lines are day separators ("今日", "11/30(土)") or system notices.
public struct ChatScreenParser: Sendable {
    public var layout: ChatLayout
    public var timeZone: TimeZone

    public init(layout: ChatLayout = ChatLayout(), timeZone: TimeZone = TimeZone(identifier: "Asia/Tokyo")!) {
        self.layout = layout
        self.timeZone = timeZone
    }

    enum Role { case content, time, readReceipt, centered, senderLabel }

    struct Bubble {
        var lines: [OCRLine]
        var isLeft: Bool
        var sender: String?
        var time: String?
        var hasReadReceipt = false
        var day: DateComponents?
        var dayIsExact = false
        var minY: Double { lines.map(\.box.minY).min() ?? 0 }
        var maxY: Double { lines.map(\.box.maxY).max() ?? 0 }
        var minX: Double { lines.map(\.box.minX).min() ?? 0 }
        var maxX: Double { lines.map(\.box.maxX).max() ?? 0 }
    }

    /// - Parameters:
    ///   - lines: OCR output for one frame.
    ///   - captureDate: when the frame was captured; resolves "今日"/"Today".
    ///   - conversationTitle: used as the sender of incoming messages in 1:1 chats.
    public func parse(_ lines: [OCRLine], captureDate: Date, conversationTitle: String? = nil) -> ScreenSnapshot {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = timeZone

        let header = lines
            .filter { $0.box.maxY <= layout.contentTop && abs($0.box.midX - 0.5) < 0.2 }
            .max { $0.box.height < $1.box.height }?.text

        let content = lines
            .filter { $0.box.midY > layout.contentTop && $0.box.midY < layout.contentBottom }
            .filter { !$0.text.trimmingCharacters(in: .whitespaces).isEmpty }
            .sorted { $0.box.minY < $1.box.minY }

        let heights = content.map(\.box.height).sorted()
        let medianHeight = heights.isEmpty ? 0.02 : heights[heights.count / 2]

        // 1. Classify every line.
        let roles: [Role] = content.map { classify($0, medianHeight: medianHeight) }

        // 2. Group content lines into bubbles; collect labels to attach later.
        var bubbles: [Bubble] = []
        var labels: [(OCRLine, Role)] = []
        var pendingSender: String?
        var pendingDay: (DateComponents, Bool)?
        var systemNotices: [(OCRLine, DateComponents?, Bool)] = []

        for (line, role) in zip(content, roles) {
            switch role {
            case .centered:
                if let day = resolveDay(line.text, captureDate: captureDate, calendar: calendar) {
                    pendingDay = day
                } else {
                    systemNotices.append((line, pendingDay?.0, pendingDay?.1 ?? false))
                }
            case .senderLabel:
                pendingSender = line.text.trimmingCharacters(in: .whitespaces)
            case .time, .readReceipt:
                labels.append((line, role))
            case .content:
                let isLeft = line.box.minX < layout.incomingMaxStartX
                if var last = bubbles.last, last.isLeft == isLeft,
                   line.box.minY - last.maxY < medianHeight * layout.lineJoinFactor,
                   pendingSender == nil {
                    last.lines.append(line)
                    bubbles[bubbles.count - 1] = last
                } else {
                    var bubble = Bubble(lines: [line], isLeft: isLeft)
                    if isLeft { bubble.sender = pendingSender }
                    if let day = pendingDay { bubble.day = day.0; bubble.dayIsExact = day.1 }
                    pendingSender = nil
                    bubbles.append(bubble)
                }
            }
        }

        // 3. Attach time labels and read receipts to the vertically nearest bubble.
        for (label, role) in labels {
            guard let index = nearestBubble(to: label, in: bubbles, tolerance: medianHeight * 2) else { continue }
            if role == .readReceipt {
                bubbles[index].hasReadReceipt = true
            } else if bubbles[index].time == nil {
                bubbles[index].time = label.text.trimmingCharacters(in: .whitespaces)
            }
        }

        // 4. Drop bubbles cut off at the edges.
        var dropped = 0
        bubbles.removeAll { bubble in
            let cut = bubble.minY - layout.contentTop < layout.edgeMargin
                || layout.contentBottom - bubble.maxY < layout.edgeMargin
            if cut { dropped += 1 }
            return cut
        }

        // 5. Build messages (bubbles and system notices interleaved by position).
        var items: [(y: Double, message: CapturedMessage)] = bubbles.map { bubble -> (y: Double, message: CapturedMessage) in
            let text = bubble.lines.map(\.text).joined(separator: "\n")
            // A read receipt only ever appears next to our own messages.
            let outgoing = bubble.hasReadReceipt || !bubble.isLeft
            var timestamp: Date?
            var precision = TimestampPrecision.unknown
            if let time = bubble.time.flatMap(TextTools.parseTime), var day = bubble.day {
                day.hour = time.hour; day.minute = time.minute
                timestamp = calendar.date(from: day)
                precision = bubble.dayIsExact ? .exact : .approximate
            }
            let confidence = bubble.lines.map(\.confidence).min()
            return (bubble.minY, CapturedMessage(
                sender: outgoing ? nil : (bubble.sender ?? conversationTitle),
                direction: outgoing ? .outgoing : .incoming,
                kind: PlaceholderClassifier.kind(of: text),
                text: text,
                timestamp: timestamp,
                timestampPrecision: precision,
                displayTime: bubble.time,
                source: .screenCapture,
                confidence: confidence
            ))
        }
        for (line, _, _) in systemNotices {
            items.append((line.box.minY, CapturedMessage(
                direction: .system, kind: .system, text: line.text,
                source: .screenCapture, confidence: line.confidence
            )))
        }
        items.sort { $0.y < $1.y }

        return ScreenSnapshot(headerTitle: header, messages: items.map(\.message), droppedPartial: dropped)
    }

    func classify(_ line: OCRLine, medianHeight: Double) -> Role {
        let text = line.text.trimmingCharacters(in: .whitespaces)
        if Self.isReadReceipt(text) { return .readReceipt }
        if TextTools.parseTime(text) != nil { return .time }
        if abs(line.box.midX - 0.5) < layout.centeredTolerance && line.box.width < layout.centeredMaxWidth
            && line.box.minX > layout.incomingMaxStartX {
            return .centered
        }
        if line.box.height < medianHeight * layout.smallTextFactor && line.box.minX < layout.incomingMaxStartX {
            return .senderLabel
        }
        return .content
    }

    static func isReadReceipt(_ text: String) -> Bool {
        let t = text.precomposedStringWithCompatibilityMapping.trimmingCharacters(in: .whitespaces)
        for prefix in ["既読", "Read"] where t.hasPrefix(prefix) {
            let rest = t.dropFirst(prefix.count).trimmingCharacters(in: .whitespaces)
            if rest.isEmpty || rest.allSatisfy(\.isASCIIDigit) { return true }
        }
        return false
    }

    func nearestBubble(to label: OCRLine, in bubbles: [Bubble], tolerance: Double) -> Int? {
        var best: (Int, Double)?
        for (i, b) in bubbles.enumerated() {
            // Labels sit beside the bubble's bottom edge.
            let distance = abs(label.box.maxY - b.maxY)
            guard distance <= tolerance else { continue }
            // …and on the outer side (right of incoming, left of outgoing).
            let outerSide = b.isLeft ? label.box.minX >= b.maxX - 0.02 : label.box.maxX <= b.minX + 0.02
            guard outerSide else { continue }
            if best == nil || distance < best!.1 { best = (i, distance) }
        }
        return best?.0
    }

    /// Resolves day separators. Returns the day and whether it is exact
    /// (an explicit date or a relative word) as opposed to a weekday guess.
    func resolveDay(_ raw: String, captureDate: Date, calendar: Calendar) -> (DateComponents, Bool)? {
        let text = raw.precomposedStringWithCompatibilityMapping.trimmingCharacters(in: .whitespaces)
        let lower = text.lowercased()
        func day(offset: Int) -> DateComponents? {
            guard let d = calendar.date(byAdding: .day, value: offset, to: captureDate) else { return nil }
            return calendar.dateComponents([.year, .month, .day], from: d)
        }
        if lower == "today" || text == "今日" { return day(offset: 0).map { ($0, true) } }
        if lower == "yesterday" || text == "昨日" { return day(offset: -1).map { ($0, true) } }

        let numbers = text.split(whereSeparator: { !$0.isASCIIDigit }).compactMap { Int($0) }
        let captureYear = calendar.component(.year, from: captureDate)
        if numbers.count >= 3, numbers[0] > 1900, (1...12).contains(numbers[1]), (1...31).contains(numbers[2]) {
            return (DateComponents(year: numbers[0], month: numbers[1], day: numbers[2]), true)
        }
        // "11/30(土)" or "11月30日(土)": month/day without year. Assume the
        // most recent such date not after the capture date.
        if numbers.count == 2, (1...12).contains(numbers[0]), (1...31).contains(numbers[1]),
           text.contains("/") || text.contains("月") || text.contains(".") {
            var components = DateComponents(year: captureYear, month: numbers[0], day: numbers[1])
            if let date = calendar.date(from: components), date > captureDate {
                components.year = captureYear - 1
            }
            return (components, true)
        }
        return nil
    }
}
