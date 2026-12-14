import Foundation
import LineMirrorCore
#if canImport(Translation)
import Translation
#endif

/// Picks the translation engine for the Mac mirror.
/// 1. Optional cloud LLM, only if the user set environment variables with
///    their own key (messages then leave the Mac; the phone UI says so).
/// 2. Apple Translation on this Mac (macOS 26+): free, on-device.
/// 3. None: originals only, with a clear note.
enum Translators {
    struct Choice {
        var provider: (any TranslationProvider)?
        var description: String
    }

    static func make() -> Choice {
        let env = ProcessInfo.processInfo.environment
        if let key = env["LINE_MIRROR_LLM_KEY"], !key.isEmpty,
           let url = env["LINE_MIRROR_LLM_URL"].flatMap(URL.init(string:)) {
            let model = env["LINE_MIRROR_LLM_MODEL"] ?? "default"
            return Choice(
                provider: OpenAICompatibleProvider(endpoint: url, model: model, apiKey: { key }),
                description: "Cloud translation (\(model)): messages leave this Mac"
            )
        }
        #if canImport(Translation) && compiler(>=6.2)
        if #available(macOS 26.0, *) {
            return Choice(provider: AppleTranslationProvider(), description: "Apple Translation, on this Mac")
        }
        #endif
        return Choice(provider: nil, description: "Translation unavailable: needs macOS 26 (showing originals only)")
    }

    /// Prints whether the ja↔en language packs are downloaded.
    static func checkLanguages() async {
        #if canImport(Translation)
        if #available(macOS 15.0, *) {
            let availability = LanguageAvailability()
            let ja = Locale.Language(identifier: "ja"), en = Locale.Language(identifier: "en")
            let status = await availability.status(from: ja, to: en)
            switch status {
            case .installed:
                print("Translation languages: Japanese ↔ English installed ✓")
            case .supported:
                print("""
                Translation languages are not downloaded yet. On this Mac:
                  System Settings → General → Language & Region → Translation Languages → download Japanese and English.
                """)
            default:
                print("Translation: Japanese ↔ English is not supported on this Mac.")
            }
        }
        #endif
    }
}

#if canImport(Translation) && compiler(>=6.2)
@available(macOS 26.0, *)
final class AppleTranslationProvider: TranslationProvider, @unchecked Sendable {
    let id = "apple-translation"
    var leavesDevice: Bool { false }

    func translate(_ request: TranslationRequest) async throws -> String {
        let source = Locale.Language(identifier: request.source == .japanese ? "ja" : "en")
        let target = Locale.Language(identifier: request.target == .japanese ? "ja" : "en")
        let session = TranslationSession(installedSource: source, target: target)
        let response = try await session.translate(request.text)
        return response.targetText
    }
}
#endif
