import XCTest
@testable import LineMirrorCore

actor CallCounter {
    var count = 0
    func increment() { count += 1 }
}

struct FakeProvider: TranslationProvider {
    let counter: CallCounter
    var fail = false
    var id: String { "fake" }
    var leavesDevice: Bool { false }
    struct Failure: Error {}
    func translate(_ request: TranslationRequest) async throws -> String {
        await counter.increment()
        try await Task.sleep(nanoseconds: 20_000_000)
        if fail { throw Failure() }
        return "[\(request.target.rawValue)] \(request.text)"
    }
}

final class TranslationTests: XCTestCase {
    func testTranslatesThenServesFromCache() async {
        let counter = CallCounter()
        let store = InMemoryTranslationStore()
        let service = TranslationService(provider: FakeProvider(counter: counter), store: store)

        let first = await service.translate("今日の仕事どうだった？", to: .english)
        XCTAssertEqual(first.status, .translated)
        XCTAssertEqual(first.text, "[en] 今日の仕事どうだった？")
        XCTAssertEqual(first.sourceLanguage, .japanese)
        XCTAssertFalse(first.fromCache)

        let second = await service.translate("今日の仕事どうだった？", to: .english)
        XCTAssertTrue(second.fromCache)
        let calls = await counter.count
        XCTAssertEqual(calls, 1)
    }

    func testSkipsTextAlreadyInTargetLanguage() async {
        let counter = CallCounter()
        let service = TranslationService(provider: FakeProvider(counter: counter), store: InMemoryTranslationStore())
        let outcome = await service.translate("See you tomorrow", to: .english)
        XCTAssertEqual(outcome.status, .notNeeded)
        let emoji = await service.translate("👍", to: .english)
        XCTAssertEqual(emoji.status, .notNeeded)
        let calls = await counter.count
        XCTAssertEqual(calls, 0)
    }

    func testConcurrentIdenticalRequestsCallProviderOnce() async {
        let counter = CallCounter()
        let service = TranslationService(provider: FakeProvider(counter: counter), store: InMemoryTranslationStore())
        async let x = service.translate("おはよう", to: .english)
        async let y = service.translate("おはよう", to: .english)
        let (rx, ry) = await (x, y)
        XCTAssertEqual(rx.text, ry.text)
        let calls = await counter.count
        XCTAssertEqual(calls, 1)
    }

    func testFailuresAreReportedAndNotCached() async {
        let counter = CallCounter()
        let store = InMemoryTranslationStore()
        let service = TranslationService(provider: FakeProvider(counter: counter, fail: true), store: store)
        let outcome = await service.translate("おはよう", to: .english)
        XCTAssertEqual(outcome.status, .failed)
        XCTAssertNotNil(outcome.error)
        let cached = await store.count
        XCTAssertEqual(cached, 0)
    }

    func testPromptCarriesContextAndRules() {
        let request = TranslationRequest(
            text: "マジで？", source: .japanese, target: .english, style: .natural,
            context: [ContextLine(speaker: "Yuki", text: "宝くじ当たった")]
        )
        let user = TranslationPrompt.user(request)
        XCTAssertTrue(user.contains("Yuki: 宝くじ当たった"))
        XCTAssertTrue(user.hasSuffix("マジで？"))
        let system = TranslationPrompt.system(source: .japanese, target: .english, style: .natural)
        XCTAssertTrue(system.contains("keigo"))
        XCTAssertTrue(system.contains("Never add content"))
    }

    func testCloudProviderRequiresKeyAndParsesResponse() throws {
        let provider = OpenAICompatibleProvider(endpoint: URL(string: "https://example.invalid/v1/chat/completions")!, model: "m", apiKey: { nil })
        XCTAssertTrue(provider.leavesDevice)
        let request = TranslationRequest(text: "おはよう", source: .japanese, target: .english, style: .natural, context: [])
        XCTAssertThrowsError(try provider.makeURLRequest(request))

        let json = #"{"choices":[{"message":{"content":" Good morning \n"}}]}"#
        XCTAssertEqual(try OpenAICompatibleProvider.parse(Data(json.utf8)), "Good morning")
    }
}
