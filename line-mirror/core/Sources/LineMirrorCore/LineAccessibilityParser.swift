import Foundation

/// One row of LINE for Mac's chat list, read through the macOS
/// Accessibility API. Reading the list does not open the chat, so it never
/// sends read receipts.
public struct ChatListEntry: Codable, Sendable, Hashable {
    public var title: String
    /// Present for groups ("39 people").
    public var memberCount: Int?
    public var unread: Int
    public var preview: String
    /// Date or time label as shown ("December 1, 2026").
    public var dateLabel: String?
    public var isGroup: Bool { memberCount != nil }
}

/// Interprets the accessibility labels LINE for Mac (English UI) gives its
/// chat-list rows and message rows. Observed label shapes (2026-12, LINE for
/// Mac, English UI):
///
///     chat list:  "Title[, N people][, unread], preview[, Month d, yyyy]"
///     day:        "November 24, 2026"
///     incoming:   "Sender, text, 5:30 PM"
///     outgoing:   "text, 5:31 PM, Read"     (", Read" absent until read; "Read N" in groups)
///     photo:      "[Sender, ]Photos, messageImage_123.jpg, 5:31 PM[, Read]"
///     call:       "Canceled, 9:29 AM" · "￼ Missed call" · "￼ Call time : 00:31"
///
/// Labels are comma-joined, so text containing ", " is parsed from the ends
/// inwards. The one genuinely ambiguous case (an outgoing message that is not
/// yet read, in a group, containing ", ") is reported with `direction`
/// `.incoming` and lowered confidence; it resolves once LINE adds "Read".
public enum LineAccessibilityParser {
    // MARK: Chat list

    private static let trailingDate = try! NSRegularExpression(
        pattern: #", ((?:January|February|March|April|May|June|July|August|September|October|November|December) \d{1,2}, \d{4}|\d{1,2}:\d{2}(?: ?[AP]M)?|Yesterday|\d{4}/\d{1,2}/\d{1,2}|\d{1,2}/\d{1,2})$"#
    )
    private static let people = try! NSRegularExpression(pattern: #"^(.*?), (\d+) people(?:, (.*))?$"#, options: [.dotMatchesLineSeparators])
    private static let unreadPrefix = try! NSRegularExpression(pattern: #"^(\d+)(?:, (.*))?$"#, options: [.dotMatchesLineSeparators])

    public static func parseChatListRow(_ label: String) -> ChatListEntry? {
        var s = clean(label)
        guard !s.isEmpty else { return nil }
        var dateLabel: String?
        if let m = trailingDate.firstMatch(in: s, range: NSRange(s.startIndex..., in: s)),
           let whole = Range(m.range, in: s), let date = Range(m.range(at: 1), in: s) {
            dateLabel = String(s[date])
            s.removeSubrange(whole)
        }

        var title: String, rest: String, members: Int?
        if let m = people.firstMatch(in: s, range: NSRange(s.startIndex..., in: s)) {
            title = group(m, 1, in: s) ?? ""
            members = group(m, 2, in: s).flatMap { Int($0) }
            rest = group(m, 3, in: s) ?? ""
        } else if let comma = s.range(of: ", ") {
            title = String(s[..<comma.lowerBound])
            rest = String(s[comma.upperBound...])
        } else {
            title = s
            rest = ""
        }

        var unread = 0
        if let m = unreadPrefix.firstMatch(in: rest, range: NSRange(rest.startIndex..., in: rest)) {
            unread = group(m, 1, in: rest).flatMap { Int($0) } ?? 0
            rest = group(m, 2, in: rest) ?? ""
        }
        let trim = { (x: String) in x.trimmingCharacters(in: .whitespacesAndNewlines) }
        return ChatListEntry(title: trim(title), memberCount: members, unread: unread, preview: trim(rest), dateLabel: dateLabel)
    }

    // MARK: Messages

    private static let messageTail = try! NSRegularExpression(
        pattern: #"^(.*), ((?:午前|午後) ?\d{1,2}:\d{2}|\d{1,2}:\d{2}(?: ?[AaPp][Mm])?)(?:, (Read|既読)(?: ?(\d+))?)?$"#,
        options: [.dotMatchesLineSeparators]
    )

    private static let callLabels = ["Canceled", "Cancelled", "Missed call", "No answer", "Call time", "Declined"]
    private static let months = ["january", "february", "march", "april", "may", "june", "july",
                                 "august", "september", "october", "november", "december"]

    /// True for labels shaped like a message row or a day separator.
    public static func isMessageRow(_ label: String, now: Date = Date()) -> Bool {
        let l = clean(label)
        if parseDay(l, now: now, calendar: Calendar(identifier: .gregorian)) != nil { return true }
        return messageTail.firstMatch(in: l, range: NSRange(l.startIndex..., in: l)) != nil
    }

    /// Turns the message rows of the open chat (top to bottom) into messages.
    /// - Parameters:
    ///   - chatTitle: name of the open chat (in 1:1 chats, the other person).
    ///   - isGroup: from the chat list ("N people").
    ///   - now: used for "Today"/"Yesterday" day rows.
    public static func parseMessages(
        _ labels: [String], chatTitle: String, isGroup: Bool,
        now: Date = Date(), timeZone: TimeZone = .current
    ) -> [CapturedMessage] {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = timeZone
        var day: DateComponents?
        var result: [CapturedMessage] = []

        for raw in labels {
            let label = clean(raw)
            guard !label.isEmpty else { continue }
            if let d = parseDay(label, now: now, calendar: calendar) {
                day = d
                continue
            }
            guard let m = messageTail.firstMatch(in: label, range: NSRange(label.startIndex..., in: label)),
                  var body = group(m, 1, in: label), let time = group(m, 2, in: label)
            else {
                // Rows without a time (system notices). Kept, labelled as system.
                result.append(CapturedMessage(direction: .system, kind: .system, text: label, source: .accessibility))
                continue
            }
            let readMarker = group(m, 3, in: label) != nil
            let readCount = group(m, 4, in: label).flatMap { Int($0) }

            var timestamp: Date?
            if var d = day, let t = TextTools.parseTime(time) {
                d.hour = t.hour; d.minute = t.minute
                timestamp = calendar.date(from: d)
            }

            var direction: MessageDirection
            var sender: String?
            var confidence = 1.0
            if readMarker {
                direction = .outgoing
            } else if body.hasPrefix(chatTitle + ", ") {
                direction = .incoming
                sender = chatTitle
                body = String(body.dropFirst(chatTitle.count + 2))
            } else if isGroup, let comma = body.range(of: ", ") {
                direction = .incoming
                sender = String(body[..<comma.lowerBound])
                body = String(body[comma.upperBound...])
                confidence = 0.8 // could be our own unread message containing ", "
            } else {
                direction = .outgoing // our message, not yet read
            }

            var kind = PlaceholderClassifier.kind(of: body)
            if body.hasPrefix("Photos, ") || body.contains("messageImage_") {
                kind = .photo
                body = "[Photo]"
            } else if callLabels.contains(where: { body.hasPrefix($0) }) {
                kind = .system
            }

            result.append(CapturedMessage(
                sender: sender,
                direction: kind == .system ? .system : direction,
                kind: kind,
                text: body,
                timestamp: timestamp,
                timestampPrecision: timestamp == nil ? .unknown : .exact,
                displayTime: time,
                source: .accessibility,
                confidence: confidence,
                readCount: readMarker ? (readCount ?? 1) : nil
            ))
        }
        return result
    }

    /// "November 24, 2026", "Today", "Yesterday", "2026年11月24日(火)", "11月24日(火)".
    static func parseDay(_ label: String, now: Date, calendar: Calendar) -> DateComponents? {
        let lower = label.lowercased()
        func offset(_ n: Int) -> DateComponents? {
            calendar.date(byAdding: .day, value: n, to: now).map { calendar.dateComponents([.year, .month, .day], from: $0) }
        }
        if lower == "today" || label == "今日" { return offset(0) }
        if lower == "yesterday" || label == "昨日" { return offset(-1) }

        let words = lower.replacingOccurrences(of: ",", with: " ").split(separator: " ").map(String.init)
        // Optional leading weekday, e.g. "Monday, November 24, 2026".
        let w = words.count == 4 ? Array(words.dropFirst()) : words
        if w.count == 3, let month = months.firstIndex(of: w[0]), let d = Int(w[1]), let y = Int(w[2]), y > 1900 {
            return DateComponents(year: y, month: month + 1, day: d)
        }
        if label.contains("月") && label.contains("日") && !label.contains(", ") && label.count <= 16 {
            let n = label.split(whereSeparator: { !$0.isASCIIDigit }).compactMap { Int($0) }
            if n.count == 3, n[0] > 1900 { return DateComponents(year: n[0], month: n[1], day: n[2]) }
            if n.count == 2 { return DateComponents(year: calendar.component(.year, from: now), month: n[0], day: n[1]) }
        }
        return nil
    }

    static func clean(_ s: String) -> String {
        s.replacingOccurrences(of: "\u{FFFC}", with: "").trimmingCharacters(in: .whitespacesAndNewlines)
    }

    static func group(_ m: NSTextCheckingResult, _ i: Int, in s: String) -> String? {
        guard m.range(at: i).location != NSNotFound, let r = Range(m.range(at: i), in: s) else { return nil }
        return String(s[r])
    }
}

/// Masks message content so output can be shared for debugging: letters and
/// kana/kanji become "x"/"あ", while digits, punctuation and the structural
/// words the parsers rely on stay readable.
public enum Redactor {
    static let keep = ["Read", "既読", "AM", "PM", "people", "Photos", "Canceled", "Missed call", "Call time",
                       "Today", "Yesterday", "January", "February", "March", "April", "May", "June", "July",
                       "August", "September", "October", "November", "December", "午前", "午後", "今日", "昨日"]

    public static func redact(_ text: String) -> String {
        var out = ""
        var i = text.startIndex
        outer: while i < text.endIndex {
            for word in keep where text[i...].hasPrefix(word) {
                out += word
                i = text.index(i, offsetBy: word.count)
                continue outer
            }
            let c = text[i]
            if c.isASCII && c.isLetter { out.append("x") }
            else if c.isLetter { out.append("あ") }
            else { out.append(c) }
            i = text.index(after: i)
        }
        return out
    }
}
