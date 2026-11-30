import XCTest
@testable import LineMirrorCore

// Fixtures are made-up conversations written to match LINE's documented
// export format. They must be re-checked against a real export file.
final class LineExportParserTests: XCTestCase {
    let tokyo = TimeZone(identifier: "Asia/Tokyo")!

    func date(_ y: Int, _ m: Int, _ d: Int, _ h: Int, _ min: Int) -> Date {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = tokyo
        return c.date(from: DateComponents(year: y, month: m, day: d, hour: h, minute: min))!
    }

    func testEnglishExport() {
        let file = """
        [LINE] Chat history with Yuki
        Saved on: 2026/11/30, 10:30

        2026/11/29, Sun
        09:15\tYuki\t今日の仕事どうだった？
        09:16\tAlex\tPretty good!
        09:20\tYuki\t[Sticker]
        09:21\tYuki\t"一行目
        二行目"

        2026/11/30, Mon
        08:00\tAlex\tおはよう
        """
        let chat = LineExportParser(timeZone: tokyo).parse(file)
        XCTAssertEqual(chat.title, "Yuki")
        XCTAssertEqual(chat.isGroup, false)
        XCTAssertEqual(chat.participants, ["Yuki", "Alex"])
        XCTAssertEqual(chat.messages.count, 5)
        XCTAssertEqual(chat.messages[0].text, "今日の仕事どうだった？")
        XCTAssertEqual(chat.messages[0].timestamp, date(2026, 11, 29, 9, 15))
        XCTAssertEqual(chat.messages[0].timestampPrecision, .exact)
        XCTAssertEqual(chat.messages[2].kind, .sticker)
        XCTAssertEqual(chat.messages[3].text, "一行目\n二行目")
        XCTAssertEqual(chat.messages[4].timestamp, date(2026, 11, 30, 8, 0))
        XCTAssertTrue(chat.warnings.isEmpty, "\(chat.warnings)")

        let mine = chat.assigningDirections(myNames: ["Alex"])
        XCTAssertEqual(mine.messages.map(\.direction), [.incoming, .outgoing, .incoming, .incoming, .outgoing])
    }

    func testJapaneseExportWithAmPmAndSystemLines() {
        let file = """
        [LINE] 週末の予定のトーク履歴
        保存日時：2026/11/30 10:30

        2026/11/28(土)
        午前9:05\t田中\tお疲れ様です。明日の件、了解しました。
        午後3:20\t佐藤\t「了解」です
        午後3:21\t田中がメッセージの送信を取り消しました
        """
        let chat = LineExportParser(timeZone: tokyo).parse(file)
        XCTAssertEqual(chat.title, "週末の予定")
        XCTAssertNil(chat.isGroup)
        XCTAssertEqual(chat.messages.count, 3)
        XCTAssertEqual(chat.messages[0].timestamp, date(2026, 11, 28, 9, 5))
        XCTAssertEqual(chat.messages[1].timestamp, date(2026, 11, 28, 15, 20))
        XCTAssertEqual(chat.messages[2].direction, .system)
        XCTAssertEqual(chat.participants, ["田中", "佐藤"])
    }

    func testUnquotedContinuationAndCRLF() {
        let file = "[LINE] Chat history in Team\r\n\r\n2026.11.30 Mon\r\n10:00\tA\tline one\r\nline two\r\n10:01\tB\tok"
        let chat = LineExportParser(timeZone: tokyo).parse(file)
        XCTAssertEqual(chat.isGroup, true)
        XCTAssertEqual(chat.messages.map(\.text), ["line one\nline two", "ok"])
    }

    func testUnrecognisedLinesAreReportedNotDropped() {
        let chat = LineExportParser(timeZone: tokyo).parse("hello\n10:00\tA\thi")
        XCTAssertEqual(chat.messages.count, 1)
        XCTAssertNil(chat.messages[0].timestamp, "no date line → no invented date")
        XCTAssertEqual(chat.messages[0].timestampPrecision, .unknown)
        XCTAssertTrue(chat.warnings.contains { $0.contains("hello") })
        XCTAssertTrue(chat.warnings.contains { $0.contains("header") })
    }

    func hm(_ s: String) -> [Int]? { TextTools.parseTime(s).map { [$0.hour, $0.minute] } }

    func testTimeParsing() {
        XCTAssertEqual(hm("9:05"), [9, 5])
        XCTAssertEqual(hm("午後12:30"), [12, 30])
        XCTAssertEqual(hm("午前12:30"), [0, 30])
        XCTAssertEqual(hm("3:20 PM"), [15, 20])
        XCTAssertEqual(hm("１５：２０"), [15, 20])
        XCTAssertNil(TextTools.parseTime("25:00"))
        XCTAssertNil(TextTools.parseTime("hello"))
        XCTAssertNil(TextTools.parseTime("10:0"))
    }

    func testLanguageDetection() {
        XCTAssertEqual(TextTools.detectLanguage("今日の仕事どうだった？"), .japanese)
        XCTAssertEqual(TextTools.detectLanguage("了解"), .japanese)
        XCTAssertEqual(TextTools.detectLanguage("How was work today?"), .english)
        XCTAssertEqual(TextTools.detectLanguage("ｶﾞﾝﾊﾞﾚ"), .japanese)
        XCTAssertEqual(TextTools.detectLanguage("👍 123"), .undetermined)
    }
}
