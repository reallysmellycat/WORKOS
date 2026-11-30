import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

public enum TranslationStyle: String, Codable, Sendable, CaseIterable {
    /// Natural, idiomatic; keeps tone (default).
    case natural
    /// Closer to the original wording; useful for checking meaning.
    case faithful
}

/// A previous message given to context-aware providers.
public struct ContextLine: Codable, Sendable, Hashable {
    public var speaker: String
    public var text: String
    public init(speaker: String, text: String) { self.speaker = speaker; self.text = text }
}

public struct TranslationRequest: Sendable {
    public var text: String
    public var source: DetectedLanguage
    public var target: DetectedLanguage
    public var style: TranslationStyle
    /// Recent messages, oldest first. Providers that can't use context ignore it.
    public var context: [ContextLine]
}

/// Any translation engine: Apple Translation, Apple Foundation Models,
/// a cloud LLM, or a test double. Swap without touching the rest of the app.
public protocol TranslationProvider: Sendable {
    /// Stable id; part of the cache key.
    var id: String { get }
    /// True when text is sent off the phone. The UI must say so.
    var leavesDevice: Bool { get }
    func translate(_ request: TranslationRequest) async throws -> String
}

/// Persistent cache of finished translations (SQLite in the app).
public protocol TranslationStore: Sendable {
    func value(for key: String) async -> String?
    func store(_ value: String, for key: String) async
    func removeAll() async
}

public actor InMemoryTranslationStore: TranslationStore {
    private var values: [String: String] = [:]
    public init() {}
    public func value(for key: String) -> String? { values[key] }
    public func store(_ value: String, for key: String) { values[key] = value }
    public func removeAll() { values.removeAll() }
    public var count: Int { values.count }
}

public enum TranslationStatus: String, Codable, Sendable {
    case translated
    /// Already in the target language, or nothing to translate.
    case notNeeded
    case failed
}

public struct TranslationOutcome: Sendable {
    public var status: TranslationStatus
    public var text: String?
    public var sourceLanguage: DetectedLanguage
    public var fromCache: Bool
    /// True when this call sent text off the device.
    public var leftDevice: Bool
    public var error: String?
}

/// Detects language, checks the cache, de-duplicates concurrent requests and
/// calls the provider. Context improves quality but is deliberately not part
/// of the cache key, so the same sentence is translated once.
public actor TranslationService {
    public let provider: any TranslationProvider
    private let store: any TranslationStore
    private var inFlight: [String: Task<String, Error>] = [:]

    public init(provider: any TranslationProvider, store: any TranslationStore) {
        self.provider = provider
        self.store = store
    }

    public static func cacheKey(provider: String, source: DetectedLanguage, target: DetectedLanguage, style: TranslationStyle, text: String) -> String {
        "v1|\(provider)|\(source.rawValue)>\(target.rawValue)|\(style.rawValue)|\(text)"
    }

    public func translate(
        _ text: String,
        to target: DetectedLanguage,
        style: TranslationStyle = .natural,
        context: [ContextLine] = []
    ) async -> TranslationOutcome {
        let source = TextTools.detectLanguage(text)
        guard source != target, source == .japanese || source == .english else {
            return TranslationOutcome(status: .notNeeded, text: nil, sourceLanguage: source, fromCache: false, leftDevice: false)
        }
        let key = Self.cacheKey(provider: provider.id, source: source, target: target, style: style, text: text)
        if let cached = await store.value(for: key) {
            return TranslationOutcome(status: .translated, text: cached, sourceLanguage: source, fromCache: true, leftDevice: false)
        }

        let task: Task<String, Error>
        if let existing = inFlight[key] {
            task = existing
        } else {
            let provider = self.provider
            let request = TranslationRequest(text: text, source: source, target: target, style: style, context: context)
            task = Task { try await provider.translate(request) }
            inFlight[key] = task
        }
        do {
            let result = try await task.value
            inFlight[key] = nil
            await store.store(result, for: key)
            return TranslationOutcome(status: .translated, text: result, sourceLanguage: source, fromCache: false, leftDevice: provider.leavesDevice)
        } catch {
            inFlight[key] = nil
            return TranslationOutcome(status: .failed, text: nil, sourceLanguage: source, fromCache: false, leftDevice: provider.leavesDevice, error: String(describing: error))
        }
    }
}

// MARK: - LLM prompt (used by Foundation Models and cloud providers)

public enum TranslationPrompt {
    public static func system(source: DetectedLanguage, target: DetectedLanguage, style: TranslationStyle) -> String {
        let from = source == .japanese ? "Japanese" : "English"
        let to = target == .japanese ? "Japanese" : "English"
        var rules = [
            "You translate chat messages from \(from) to \(to).",
            "Output only the translation of the final message, with no notes or quotes.",
            "Keep names, emoji, URLs and numbers unchanged.",
            "Never add content that is not in the message.",
        ]
        switch style {
        case .natural:
            rules.append("Write it the way a native speaker would text it. Keep the tone: casual, polite, affectionate, sarcastic or joking.")
        case .faithful:
            rules.append("Stay close to the original wording while remaining grammatical.")
        }
        if source == .japanese {
            rules.append("Understand casual Japanese, slang, abbreviations, keigo and workplace phrasing. Render keigo as appropriately polite \(to), not stiff.")
        } else {
            rules.append("Choose a politeness level that fits the conversation; default to friendly です/ます unless the context is clearly casual.")
        }
        return rules.joined(separator: "\n")
    }

    public static func user(_ request: TranslationRequest) -> String {
        var parts: [String] = []
        if !request.context.isEmpty {
            parts.append("Earlier messages (for context only, do not translate):")
            parts.append(contentsOf: request.context.suffix(8).map { "\($0.speaker): \($0.text)" })
            parts.append("")
        }
        parts.append("Message to translate:")
        parts.append(request.text)
        return parts.joined(separator: "\n")
    }
}

// MARK: - Optional cloud provider (OpenAI-compatible chat completions)

/// Off by default. Uses the user's own key (stored in the Keychain by the
/// app). `leavesDevice` is true so the UI always discloses it.
public struct OpenAICompatibleProvider: TranslationProvider {
    public var endpoint: URL
    public var model: String
    public var apiKey: @Sendable () -> String?
    public var id: String { "openai-compatible:\(model)" }
    public var leavesDevice: Bool { true }

    public init(endpoint: URL, model: String, apiKey: @escaping @Sendable () -> String?) {
        self.endpoint = endpoint; self.model = model; self.apiKey = apiKey
    }

    struct Body: Encodable {
        struct Message: Encodable { let role: String; let content: String }
        let model: String
        let messages: [Message]
        let temperature: Double
    }
    struct Response: Decodable {
        struct Choice: Decodable { struct Message: Decodable { let content: String? }; let message: Message }
        let choices: [Choice]
    }

    public enum ProviderError: Error { case missingKey, http(Int), emptyResponse }

    public func makeURLRequest(_ request: TranslationRequest) throws -> URLRequest {
        guard let key = apiKey(), !key.isEmpty else { throw ProviderError.missingKey }
        var urlRequest = URLRequest(url: endpoint)
        urlRequest.httpMethod = "POST"
        urlRequest.setValue("application/json", forHTTPHeaderField: "Content-Type")
        urlRequest.setValue("Bearer \(key)", forHTTPHeaderField: "Authorization")
        urlRequest.httpBody = try JSONEncoder().encode(Body(
            model: model,
            messages: [
                .init(role: "system", content: TranslationPrompt.system(source: request.source, target: request.target, style: request.style)),
                .init(role: "user", content: TranslationPrompt.user(request)),
            ],
            temperature: 0.2
        ))
        return urlRequest
    }

    public static func parse(_ data: Data) throws -> String {
        let response = try JSONDecoder().decode(Response.self, from: data)
        guard let text = response.choices.first?.message.content?.trimmingCharacters(in: .whitespacesAndNewlines), !text.isEmpty
        else { throw ProviderError.emptyResponse }
        return text
    }

    public func translate(_ request: TranslationRequest) async throws -> String {
        let urlRequest = try makeURLRequest(request)
        let data: Data = try await withCheckedThrowingContinuation { continuation in
            URLSession.shared.dataTask(with: urlRequest) { data, response, error in
                if let error { return continuation.resume(throwing: error) }
                let status = (response as? HTTPURLResponse)?.statusCode ?? 0
                guard (200..<300).contains(status), let data else {
                    return continuation.resume(throwing: ProviderError.http(status))
                }
                continuation.resume(returning: data)
            }.resume()
        }
        return try Self.parse(data)
    }
}
