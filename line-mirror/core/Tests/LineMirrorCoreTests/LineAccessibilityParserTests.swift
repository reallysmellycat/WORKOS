import XCTest
@testable import LineMirrorCore

// Invented labels that follow the shapes LINE for Mac exposes through the
// Accessibility API. No real conversation content.
final class LineAccessibilityParserTests: XCTestCase {
    let tokyo = TimeZone(identifier: "Asia/Tokyo")!

    func jst(_ y: Int, _ m: Int, _ d: Int, _ h: Int, _ min: Int) -> Date {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = tokyo
        return c.date(from: DateComponents(year: y, month: m, day: d, hour: h, minute: min))!
    }

    func testChatListRows() {
        let group = LineAccessibilityParser.parseChatListRow("Book Club, 12 people, 34, 明日は7時集合です, December 1, 2026")!
        XCTAssertEqual(group.title, "Book Club")
        XCTAssertEqual(group.memberCount, 12)
        XCTAssertEqual(group.unread, 34)
        XCTAssertEqual(group.preview, "明日は7時集合です")
        XCTAssertEqual(group.dateLabel, "December 1, 2026")
        XCTAssertTrue(group.isGroup)

        let unnamedGroup = LineAccessibilityParser.parseChatListRow("Mika, Ken, Aya, 3 people, lol same, December 1, 2026")!
        XCTAssertEqual(unnamedGroup.title, "Mika, Ken, Aya")
        XCTAssertEqual(unnamedGroup.unread, 0)
        XCTAssertEqual(unnamedGroup.preview, "lol same")

        let person = LineAccessibilityParser.parseChatListRow("Mika, 2, ok, see you then, November 30, 2026")!
        XCTAssertEqual(person.title, "Mika")
        XCTAssertEqual(person.unread, 2)
        XCTAssertEqual(person.preview, "ok, see you then", "commas inside the preview survive")
        XCTAssertFalse(person.isGroup)

        let noUnread = LineAccessibilityParser.parseChatListRow("Ken, 11~12, December 1, 2026")!
        XCTAssertEqual(noUnread.unread, 0)
        XCTAssertEqual(noUnread.preview, "11~12")

        let call = LineAccessibilityParser.parseChatListRow("Aya, \u{FFFC} Missed call, November 30, 2026")!
        XCTAssertEqual(call.preview, "Missed call")

        let bare = LineAccessibilityParser.parseChatListRow("sara")!
        XCTAssertEqual(bare.title, "sara")
        XCTAssertEqual(bare.preview, "")
    }

    func testOneToOneMessages() {
        let labels = [
            "November 27, 2026",
            "Canceled, 9:29 AM",
            "Mika, 今日の仕事どうだった？, 5:23 PM",
            "Mika, okay?, 5:23 PM",
            "lmao, 5:34 PM, Read",
            "well, it was fine, 5:35 PM, Read",
            "December 1, 2026",
            "Mika, Photos, messageImage_123.jpg, 5:30 PM",
            "Photos, messageImage_456.jpg, 5:31 PM, Read",
            "just sent, not read yet, 5:32 PM",
        ]
        let messages = LineAccessibilityParser.parseMessages(labels, chatTitle: "Mika", isGroup: false, now: jst(2026, 12, 1, 18, 0), timeZone: tokyo)
        XCTAssertEqual(messages.map(\.text), ["Canceled", "今日の仕事どうだった？", "okay?", "lmao", "well, it was fine", "[Photo]", "[Photo]", "just sent, not read yet"])
        XCTAssertEqual(messages.map(\.direction), [.system, .incoming, .incoming, .outgoing, .outgoing, .incoming, .outgoing, .outgoing])
        XCTAssertEqual(messages[1].sender, "Mika")
        XCTAssertEqual(messages[1].timestamp, jst(2026, 11, 27, 17, 23))
        XCTAssertEqual(messages[1].timestampPrecision, .exact)
        XCTAssertEqual(messages[5].timestamp, jst(2026, 12, 1, 17, 30))
        XCTAssertEqual(messages[5].kind, .photo)
        XCTAssertEqual(messages[3].readCount, 1)
        XCTAssertNil(messages[7].readCount)
        XCTAssertTrue(messages.allSatisfy { $0.source == .accessibility })
    }

    func testGroupMessages() {
        let labels = [
            "Yesterday",
            "Ken, 了解です, 午後3:20",
            "Aya, Kazuki Mori, 明日は雨, 3:21 PM",   // sender names can't contain ", " reliably; first part wins
            "see you all, 3:22 PM, Read 3",
            "Today",
            "Ken joined the chat.",
        ]
        let now = jst(2026, 12, 1, 12, 0)
        let messages = LineAccessibilityParser.parseMessages(labels, chatTitle: "Book Club", isGroup: true, now: now, timeZone: tokyo)
        XCTAssertEqual(messages.count, 4)
        XCTAssertEqual(messages[0].sender, "Ken")
        XCTAssertEqual(messages[0].timestamp, jst(2026, 11, 30, 15, 20))
        XCTAssertEqual(messages[1].sender, "Aya")
        XCTAssertEqual(messages[1].confidence, 0.8)
        XCTAssertEqual(messages[2].direction, .outgoing)
        XCTAssertEqual(messages[2].readCount, 3)
        XCTAssertEqual(messages[3].direction, .system)
        XCTAssertEqual(messages[3].text, "Ken joined the chat.")
    }

    func testRepeatedPollsDoNotDuplicate() {
        let first = LineAccessibilityParser.parseMessages(["December 1, 2026", "Mika, hi, 5:30 PM", "Mika, hi, 5:30 PM"],
                                                         chatTitle: "Mika", isGroup: false, timeZone: tokyo)
        let second = LineAccessibilityParser.parseMessages(["December 1, 2026", "Mika, hi, 5:30 PM", "Mika, hi, 5:30 PM", "Mika, new, 5:31 PM"],
                                                          chatTitle: "Mika", isGroup: false, timeZone: tokyo)
        let merged = TranscriptMerger.mergeTimestamped(existing: first, incoming: second)
        XCTAssertEqual(merged.messages.map(\.text), ["hi", "hi", "new"], "two genuine 'hi's kept, nothing duplicated")
        XCTAssertEqual(merged.added, 1)
    }

    func testRedactorKeepsStructure() {
        XCTAssertEqual(Redactor.redact("Mika, 今日は?, 5:30 PM, Read"), "xxxx, 今日あ?, 5:30 PM, Read")
        XCTAssertEqual(Redactor.redact("Club, 3 people, 2, hi, December 1, 2026"), "xxxx, 3 people, 2, xx, December 1, 2026")
    }
}
