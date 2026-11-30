import Foundation

/// Parses the text file produced by LINE's "Export chat history"
/// (トーク履歴を送信).
///
/// Expected shape (English UI; the Japanese UI is equivalent):
///
///     [LINE] Chat history with Taro
///     Saved on: 2026/11/30, 10:30
///
///     2026/11/29, Sun
///     09:15	Taro	おはよう
///     09:16	Me	"first line
///     second line"
///     09:20	Taro joined the group.
///
/// The format differs between LINE versions and UI languages, so the parser
/// is deliberately tolerant. Anything it cannot interpret is reported in
/// `ParsedChat.warnings`, never silently dropped.
public struct LineExportParser: Sendable {
    public var timeZone: TimeZone

    public init(timeZone: TimeZone = TimeZone(identifier: "Asia/Tokyo")!) {
        self.timeZone = timeZone
    }

    private static let dateLine = try! NSRegularExpression(
        pattern: #"^(\d{4})\s*[/.\-年]\s*(\d{1,2})\s*[/.\-月]\s*(\d{1,2})\s*日?[^\t]*$"#
    )

    public func parse(_ raw: String) -> ParsedChat {
        var text = raw.replacingOccurrences(of: "\r\n", with: "\n").replacingOccurrences(of: "\r", with: "\n")
        if text.hasPrefix("\u{FEFF}") { text.removeFirst() }
        let lines = text.split(separator: "\n", omittingEmptySubsequences: false).map(String.init)

        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = timeZone

        var title = ""
        var isGroup: Bool?
        var messages: [CapturedMessage] = []
        var participants: [String] = []
        var warnings: [String] = []
        var currentDay: DateComponents?
        var openQuote: (message: CapturedMessage, buffer: String)?

        func finish(_ message: CapturedMessage) {
            messages.append(message)
            if let sender = message.sender, message.direction != .system, !participants.contains(sender) {
                participants.append(sender)
            }
        }

        for (index, line) in lines.enumerated() {
            // Inside a quoted multi-line message: keep everything verbatim.
            if var quote = openQuote {
                if line.hasSuffix("\"") && !line.hasSuffix("\"\"") || line == "\"" {
                    quote.buffer += "\n" + line.dropLast()
                    quote.message.text = quote.buffer.replacingOccurrences(of: "\"\"", with: "\"")
                    finish(quote.message)
                    openQuote = nil
                } else {
                    quote.buffer += "\n" + line
                    openQuote = quote
                }
                continue
            }

            let trimmed = line.trimmingCharacters(in: .whitespaces)
            if trimmed.isEmpty { continue }

            if trimmed.hasPrefix("[LINE]") && title.isEmpty {
                (title, isGroup) = Self.parseHeader(trimmed)
                continue
            }
            if trimmed.hasPrefix("Saved on") || trimmed.hasPrefix("保存日時") { continue }

            let range = NSRange(trimmed.startIndex..., in: trimmed)
            if let match = Self.dateLine.firstMatch(in: trimmed, range: range) {
                func int(_ i: Int) -> Int? { Range(match.range(at: i), in: trimmed).flatMap { Int(trimmed[$0]) } }
                currentDay = DateComponents(year: int(1), month: int(2), day: int(3))
                continue
            }

            let fields = line.split(separator: "\t", omittingEmptySubsequences: false).map(String.init)
            if fields.count >= 2, let time = TextTools.parseTime(fields[0]) {
                var timestamp: Date?
                if var day = currentDay {
                    day.hour = time.hour
                    day.minute = time.minute
                    timestamp = calendar.date(from: day)
                }
                let sender = fields.count >= 3 ? fields[1].trimmingCharacters(in: .whitespaces) : ""
                let body = fields.count >= 3 ? fields[2...].joined(separator: "\t") : fields[1]
                let isSystem = sender.isEmpty
                var message = CapturedMessage(
                    sender: isSystem ? nil : sender,
                    direction: isSystem ? .system : .unknown,
                    kind: isSystem ? .system : PlaceholderClassifier.kind(of: body),
                    text: body,
                    timestamp: timestamp,
                    timestampPrecision: timestamp == nil ? .unknown : .exact,
                    displayTime: fields[0].trimmingCharacters(in: .whitespaces),
                    source: .lineExport
                )
                if body.hasPrefix("\"") && (body == "\"" || !body.hasSuffix("\"")) {
                    openQuote = (message, String(body.dropFirst()))
                } else {
                    if message.kind == .unsent { message.direction = .system }
                    finish(message)
                }
                continue
            }

            // A line that is none of the above continues the previous message
            // (some LINE versions do not quote multi-line messages).
            if !messages.isEmpty {
                messages[messages.count - 1].text += "\n" + line
            } else {
                warnings.append("Line \(index + 1) not recognised: \(trimmed.prefix(80))")
            }
        }

        if let quote = openQuote {
            var message = quote.message
            message.text = quote.buffer
            finish(message)
            warnings.append("File ended inside a quoted message; kept what was there.")
        }

        if title.isEmpty { warnings.append("No [LINE] header found.") }
        return ParsedChat(title: title, isGroup: isGroup, messages: messages, participants: participants, warnings: warnings)
    }

    static func parseHeader(_ line: String) -> (String, Bool?) {
        let rest = line.dropFirst("[LINE]".count).trimmingCharacters(in: .whitespaces)
        let rules: [(prefix: String, suffix: String, group: Bool?)] = [
            ("Chat history with ", "", false),
            ("Chat history in ", "", true),
            ("", "とのトーク履歴", false),
            ("", "のトーク履歴", nil),
        ]
        for rule in rules where rest.hasPrefix(rule.prefix) && rest.hasSuffix(rule.suffix) && rest.count > rule.prefix.count + rule.suffix.count {
            let title = rest.dropFirst(rule.prefix.count).dropLast(rule.suffix.count)
            return (String(title).trimmingCharacters(in: .whitespaces), rule.group)
        }
        return (rest, nil)
    }
}
