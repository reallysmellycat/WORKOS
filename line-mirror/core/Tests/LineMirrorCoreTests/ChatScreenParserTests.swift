import XCTest
@testable import LineMirrorCore

// Synthetic OCR frames that follow LINE's chat layout. Real-device tuning
// needs a set of genuine screenshots (not committed: this repo is public).
final class ChatScreenParserTests: XCTestCase {
    let tokyo = TimeZone(identifier: "Asia/Tokyo")!

    func line(_ text: String, _ x: Double, _ y: Double, _ w: Double, _ h: Double) -> OCRLine {
        OCRLine(text: text, box: NormalizedRect(x: x, y: y, width: w, height: h), confidence: 0.95)
    }

    func jst(_ y: Int, _ m: Int, _ d: Int, _ h: Int, _ min: Int) -> Date {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = tokyo
        return c.date(from: DateComponents(year: y, month: m, day: d, hour: h, minute: min))!
    }

    func testOneToOneFrame() {
        let frame = [
            line("Yuki", 0.44, 0.05, 0.12, 0.03),                      // nav bar title
            line("今日", 0.46, 0.15, 0.08, 0.02),                       // day separator
            line("今日の仕事どうだった？", 0.17, 0.20, 0.50, 0.025),
            line("18:02", 0.69, 0.207, 0.08, 0.018),
            line("Pretty good!", 0.60, 0.28, 0.33, 0.025),
            line("既読", 0.48, 0.27, 0.06, 0.016),
            line("18:05", 0.48, 0.289, 0.08, 0.016),
            line("明日は", 0.17, 0.35, 0.30, 0.025),
            line("雨らしいよ", 0.17, 0.378, 0.35, 0.025),
            line("18:10", 0.55, 0.385, 0.08, 0.018),
            line("途中で切れ", 0.17, 0.885, 0.30, 0.025),                // cut off at bottom
            line("Aa", 0.20, 0.93, 0.05, 0.02),                         // input bar
        ]
        let snapshot = ChatScreenParser(timeZone: tokyo)
            .parse(frame, captureDate: jst(2026, 11, 30, 19, 0), conversationTitle: "Yuki")

        XCTAssertEqual(snapshot.headerTitle, "Yuki")
        XCTAssertEqual(snapshot.droppedPartial, 1)
        XCTAssertEqual(snapshot.messages.map(\.text), ["今日の仕事どうだった？", "Pretty good!", "明日は\n雨らしいよ"])
        XCTAssertEqual(snapshot.messages.map(\.direction), [.incoming, .outgoing, .incoming])
        XCTAssertEqual(snapshot.messages[0].sender, "Yuki")
        XCTAssertNil(snapshot.messages[1].sender)
        XCTAssertEqual(snapshot.messages[0].timestamp, jst(2026, 11, 30, 18, 2))
        XCTAssertEqual(snapshot.messages[0].timestampPrecision, .exact)
        XCTAssertEqual(snapshot.messages[1].displayTime, "18:05")
        XCTAssertEqual(snapshot.messages[2].timestamp, jst(2026, 11, 30, 18, 10))
        XCTAssertTrue(snapshot.messages.allSatisfy { $0.source == .screenCapture })
    }

    func testGroupSenderLabels() {
        let frame = [
            line("Team", 0.44, 0.05, 0.12, 0.03),
            line("Ken", 0.17, 0.45, 0.08, 0.016),
            line("了解です", 0.17, 0.468, 0.20, 0.025),
            line("Mia", 0.17, 0.52, 0.08, 0.016),
            line("行きます！", 0.17, 0.538, 0.22, 0.025),
        ]
        let snapshot = ChatScreenParser(timeZone: tokyo).parse(frame, captureDate: jst(2026, 11, 30, 19, 0), conversationTitle: "Team")
        XCTAssertEqual(snapshot.messages.map(\.text), ["了解です", "行きます！"])
        XCTAssertEqual(snapshot.messages.map(\.sender), ["Ken", "Mia"])
        XCTAssertNil(snapshot.messages[0].timestamp, "no time label visible → no invented time")
    }

    func testDayResolution() {
        let parser = ChatScreenParser(timeZone: tokyo)
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = tokyo
        let now = jst(2026, 11, 30, 12, 0)
        XCTAssertEqual(parser.resolveDay("昨日", captureDate: now, calendar: cal)?.0.day, 29)
        XCTAssertEqual(parser.resolveDay("11/28(土)", captureDate: now, calendar: cal)?.0, DateComponents(year: 2026, month: 11, day: 28))
        XCTAssertEqual(parser.resolveDay("12/31(水)", captureDate: now, calendar: cal)?.0.year, 2025)
        XCTAssertEqual(parser.resolveDay("2026.1.5 Mon", captureDate: now, calendar: cal)?.0, DateComponents(year: 2026, month: 1, day: 5))
        XCTAssertNil(parser.resolveDay("Ken joined the group", captureDate: now, calendar: cal))
    }

    func testReadReceiptDetection() {
        XCTAssertTrue(ChatScreenParser.isReadReceipt("既読"))
        XCTAssertTrue(ChatScreenParser.isReadReceipt("既読 3"))
        XCTAssertTrue(ChatScreenParser.isReadReceipt("Read 12"))
        XCTAssertFalse(ChatScreenParser.isReadReceipt("Ready?"))
    }
}
