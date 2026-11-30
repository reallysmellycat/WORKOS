import XCTest
@testable import LineMirrorCore

final class TranscriptMergerTests: XCTestCase {
    func ocr(_ text: String, _ dir: MessageDirection = .incoming) -> CapturedMessage {
        CapturedMessage(sender: "Yuki", direction: dir, text: text, source: .screenCapture)
    }

    let a = "今日の仕事どうだった？", b = "Pretty good, thanks!", c = "明日は雨らしいよ、傘持ってね", d = "了解、ありがとう！また明日"

    func testScrollDownAppendsOnlyNew() {
        let r = TranscriptMerger.mergeSequence(existing: [ocr(a), ocr(b, .outgoing), ocr(c)],
                                               incoming: [ocr(b, .outgoing), ocr(c), ocr(d, .outgoing)])
        XCTAssertEqual(r.messages.map(\.text), [a, b, c, d])
        XCTAssertEqual(r.added, 1)
        XCTAssertFalse(r.gapInserted)
    }

    func testScrollUpPrependsOlder() {
        let r = TranscriptMerger.mergeSequence(existing: [ocr(c), ocr(d, .outgoing)],
                                               incoming: [ocr(a), ocr(b, .outgoing), ocr(c)])
        XCTAssertEqual(r.messages.map(\.text), [a, b, c, d])
        XCTAssertEqual(r.added, 2)
    }

    func testRecaptureIsNoOp() {
        let existing = [ocr(a), ocr(b, .outgoing), ocr(c), ocr(d, .outgoing)]
        let r = TranscriptMerger.mergeSequence(existing: existing, incoming: [ocr(b, .outgoing), ocr(c)])
        XCTAssertEqual(r.messages, existing)
        XCTAssertEqual(r.duplicatesSkipped, 2)
    }

    func testToleratesSmallOCRErrors() {
        let noisy = "明日は雨らしいよ、傘持ってね。" // extra punctuation from OCR
        let r = TranscriptMerger.mergeSequence(existing: [ocr(a), ocr(c)], incoming: [ocr(noisy), ocr(d, .outgoing)])
        XCTAssertEqual(r.messages.map(\.text), [a, c, d])
    }

    func testNoOverlapInsertsVisibleGap() {
        let r = TranscriptMerger.mergeSequence(existing: [ocr(a)], incoming: [ocr(c), ocr(d, .outgoing)])
        XCTAssertTrue(r.gapInserted)
        XCTAssertEqual(r.messages.count, 3)
        XCTAssertTrue(r.messages[1].precededByGap)
    }

    func testShortMessagesAreNotTreatedAsOverlapByCoincidence() {
        // "OK" sent again later must not be swallowed as a duplicate.
        let r = TranscriptMerger.mergeSequence(existing: [ocr("OK"), ocr(a)], incoming: [ocr("OK")])
        XCTAssertEqual(r.messages.map(\.text), ["OK", a, "OK"])
        XCTAssertTrue(r.gapInserted)
    }

    func testDirectionMismatchIsNotADuplicate() {
        XCTAssertFalse(TranscriptMerger.same(ocr(a, .incoming), ocr(a, .outgoing)))
    }

    func testTimestampedMergeKeepsGenuineRepeats() {
        let t0 = Date(timeIntervalSince1970: 1_800_000_000)
        func m(_ text: String, _ minutes: Double) -> CapturedMessage {
            CapturedMessage(sender: "Yuki", text: text, timestamp: t0.addingTimeInterval(minutes * 60), timestampPrecision: .exact, source: .lineExport)
        }
        let existing = [m("x", 0), m("y", 1)]
        let incoming = [m("y", 1), m("y", 1), m("z", 2), m("w", -1)]
        let r = TranscriptMerger.mergeTimestamped(existing: existing, incoming: incoming)
        XCTAssertEqual(r.messages.map(\.text), ["w", "x", "y", "y", "z"])
        XCTAssertEqual(r.added, 3)
        XCTAssertEqual(r.duplicatesSkipped, 1)
    }
}
