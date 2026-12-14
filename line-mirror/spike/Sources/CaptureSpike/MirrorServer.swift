import Foundation
import CoreImage
import SystemConfiguration
import LineMirrorCore

// MARK: - JSON shapes sent to the phone

struct ChatDTO: Encodable {
    var id: String
    var title: String
    var isGroup: Bool
    var memberCount: Int?
    var unread: Int
    var preview: String
    var previewTranslation: String?
    var dateLabel: String?
    var hasTranscript: Bool
    var isOpenOnMac: Bool
}

struct StateDTO: Encodable {
    var updatedAt: Date?
    var macStatus: String
    var macOK: Bool
    var translator: String
    var translationLeavesMac: Bool
    var chats: [ChatDTO]
}

struct MessageDTO: Encodable {
    var sender: String?
    var direction: String
    var kind: String
    var text: String
    var translation: String?
    var translationStatus: String
    var time: String?
    var timestamp: Date?
    var readCount: Int?
    var gapBefore: Bool
}

struct ChatDetailDTO: Encodable {
    var id: String
    var title: String
    var isGroup: Bool
    var isOpenOnMac: Bool
    var messages: [MessageDTO]
}

// MARK: - Shared state

actor MirrorState {
    private(set) var chats: [ChatListEntry] = []
    private(set) var openTitle: String?
    private var transcripts: [String: [CapturedMessage]] = [:]
    private var translations: [String: TranslationOutcome] = [:]
    private var pending: Set<String> = []
    private(set) var updatedAt: Date?
    private(set) var macStatus = "Starting…"
    private(set) var macOK = false
    let translatorAvailable: Bool

    init(translatorAvailable: Bool) { self.translatorAvailable = translatorAvailable }

    /// Applies one Accessibility snapshot. Returns texts that still need translating.
    func apply(_ snapshot: AXLine.Snapshot) -> [String] {
        chats = snapshot.chatList
        openTitle = snapshot.openChatTitle
        updatedAt = Date()
        macStatus = "Connected"
        macOK = true
        var needed = snapshot.chatList.map(\.preview)
        if let title = snapshot.openChatTitle {
            let isGroup = chats.first { $0.title == title }?.isGroup ?? false
            let parsed = LineAccessibilityParser.parseMessages(snapshot.messageLabels, chatTitle: title, isGroup: isGroup)
            let merged = TranscriptMerger.mergeTimestamped(existing: transcripts[title] ?? [], incoming: parsed)
            transcripts[title] = merged.messages
            needed += parsed.filter { $0.kind == .text }.map(\.text)
        }
        guard translatorAvailable else { return [] }
        var result: [String] = []
        for text in needed where TextTools.detectLanguage(text) == .japanese
            && translations[text] == nil && !pending.contains(text) {
            pending.insert(text)
            result.append(text)
        }
        return result
    }

    func fail(_ message: String) {
        macStatus = message
        macOK = false
    }

    func record(_ text: String, _ outcome: TranslationOutcome) {
        pending.remove(text)
        // Failed translations are retried on a later poll.
        if outcome.status != .failed { translations[text] = outcome }
    }

    private func translationFields(_ text: String) -> (String?, String) {
        if TextTools.detectLanguage(text) != .japanese { return (nil, "notNeeded") }
        if !translatorAvailable { return (nil, "off") }
        if let t = translations[text] { return (t.text, t.status.rawValue) }
        return (nil, "pending")
    }

    func state(translator: String, leavesMac: Bool) -> StateDTO {
        StateDTO(
            updatedAt: updatedAt, macStatus: macStatus, macOK: macOK,
            translator: translator, translationLeavesMac: leavesMac,
            chats: chats.map { c in
                ChatDTO(id: c.title, title: c.title, isGroup: c.isGroup, memberCount: c.memberCount,
                        unread: c.unread, preview: c.preview, previewTranslation: translationFields(c.preview).0,
                        dateLabel: c.dateLabel, hasTranscript: transcripts[c.title] != nil,
                        isOpenOnMac: c.title == openTitle)
            }
        )
    }

    func chat(id: String) -> ChatDetailDTO {
        let entry = chats.first { $0.title == id }
        let messages = (transcripts[id] ?? []).map { m -> MessageDTO in
            let (translation, status) = m.kind == .text ? translationFields(m.text) : (nil, "notNeeded")
            return MessageDTO(sender: m.sender, direction: m.direction.rawValue, kind: m.kind.rawValue, text: m.text,
                              translation: translation, translationStatus: status, time: m.displayTime,
                              timestamp: m.timestamp, readCount: m.readCount, gapBefore: m.precededByGap)
        }
        return ChatDetailDTO(id: id, title: entry?.title ?? id, isGroup: entry?.isGroup ?? false,
                             isOpenOnMac: id == openTitle, messages: messages)
    }
}

// MARK: - Server

enum MirrorServer {
    static func run(port: UInt16, app: String?, interval: Double) async throws {
        let ax = try AXLine.root(app: app)
        let token = try pairingToken()
        let translator = Translators.make()
        let service = translator.provider.map { TranslationService(provider: $0, store: InMemoryTranslationStore()) }
        let leavesMac = translator.provider?.leavesDevice ?? false
        let state = MirrorState(translatorAvailable: service != nil)

        // Translation queue: one at a time, in arrival order.
        let (queue, enqueue) = AsyncStream.makeStream(of: String.self)
        if let service {
            Task {
                for await text in queue {
                    let outcome = await service.translate(text, to: .english)
                    await state.record(text, outcome)
                    if outcome.status == .failed, let error = outcome.error {
                        print("! translation failed: \(error)")
                    }
                }
            }
        }

        let server = try HTTPServer(port: port) { request in
            await route(request, token: token, state: state, service: service,
                        translator: translator.description, leavesMac: leavesMac)
        }
        server.start()

        let host = localHostName()
        let urls = ([host].compactMap { $0 } + localIPv4()).map { "http://\($0):\(port)/#token=\(token)" }
        print("""

        LINE Mirror is running on this Mac.
        Translation: \(translator.description)

        On your iPhone (same Wi-Fi), scan this code with the Camera app:
        """)
        if let first = urls.first, let code = terminalQR(first) { print(code) }
        print("Or open one of these links in Safari:")
        for url in urls { print("  \(url)") }
        print("""

        Then tap Share → Add to Home Screen.
        ⚠︎ Use on your home Wi-Fi only: the connection is not encrypted, and anyone
          with this link can read your chats. Keep this window open; Ctrl-C stops it.

        """)
        await Translators.checkLanguages()

        // Read LINE once per interval, forever.
        var lastError: String?
        while true {
            let started = Date()
            do {
                let snapshot = try AXLine.snapshot(ax)
                for text in await state.apply(snapshot) { enqueue.yield(text) }
                if lastError != nil { print("✓ reading LINE again"); lastError = nil }
            } catch {
                let message = "\(error)"
                await state.fail(message)
                if message != lastError { print("! \(message)"); lastError = message }
            }
            let elapsed = Date().timeIntervalSince(started)
            if elapsed < interval { try await Task.sleep(nanoseconds: UInt64((interval - elapsed) * 1_000_000_000)) }
        }
    }

    static func route(_ request: HTTPRequest, token: String, state: MirrorState, service: TranslationService?,
                      translator: String, leavesMac: Bool) async -> HTTPResponse {
        switch (request.method, request.path) {
        case ("GET", "/"), ("GET", "/index.html"):
            return .text(WebApp.html, status: 200, type: "text/html; charset=utf-8")
        case ("GET", "/manifest.webmanifest"):
            return .text(WebApp.manifest, status: 200, type: "application/manifest+json")
        case ("GET", "/icon.svg"):
            return .text(WebApp.icon, status: 200, type: "image/svg+xml")
        default:
            break
        }
        guard request.path.hasPrefix("/api/") else { return .text("Not found", status: 404) }
        guard constantTimeEqual(request.headers["x-token"] ?? "", token) else {
            return .text("Not paired", status: 401)
        }
        switch (request.method, request.path) {
        case ("GET", "/api/state"):
            return .json(await state.state(translator: translator, leavesMac: leavesMac))
        case ("GET", "/api/chat"):
            guard let id = request.query["id"] else { return .text("Missing id", status: 400) }
            return .json(await state.chat(id: id))
        case ("POST", "/api/translate"):
            struct Body: Decodable { var text: String; var target: String? }
            struct Result: Encodable { var status: String; var translation: String?; var leftMac: Bool; var error: String? }
            guard let body = try? JSONDecoder().decode(Body.self, from: request.body),
                  !body.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            else { return .text("Bad request", status: 400) }
            guard let service else {
                return .json(Result(status: "off", translation: nil, leftMac: false, error: translator), status: 503)
            }
            let target: DetectedLanguage = body.target == "en" ? .english : .japanese
            let outcome = await service.translate(body.text, to: target)
            return .json(Result(status: outcome.status.rawValue, translation: outcome.text,
                                leftMac: outcome.leftDevice, error: outcome.error))
        default:
            return .text("Not found", status: 404)
        }
    }

    // MARK: Pairing

    /// Random token kept in ~/Library/Application Support/LINE Mirror/token so
    /// the phone stays paired across restarts. Delete the file to unpair.
    static func pairingToken() throws -> String {
        let dir = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("LINE Mirror", isDirectory: true)
        let file = dir.appendingPathComponent("token")
        if let existing = try? String(contentsOf: file, encoding: .utf8).trimmingCharacters(in: .whitespacesAndNewlines),
           existing.count >= 20 {
            return existing
        }
        let alphabet = Array("abcdefghjkmnpqrstuvwxyz23456789")
        var generator = SystemRandomNumberGenerator()
        let token = String((0..<24).map { _ in alphabet.randomElement(using: &generator)! })
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        try token.write(to: file, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: file.path)
        return token
    }

    static func constantTimeEqual(_ a: String, _ b: String) -> Bool {
        let x = Array(a.utf8), y = Array(b.utf8)
        guard x.count == y.count else { return false }
        return zip(x, y).reduce(0) { $0 | ($1.0 ^ $1.1) } == 0
    }

    // MARK: Addresses

    static func localHostName() -> String? {
        (SCDynamicStoreCopyLocalHostName(nil) as String?).map { "\($0).local" }
    }

    static func localIPv4() -> [String] {
        var result: [String] = []
        var list: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&list) == 0, let first = list else { return [] }
        defer { freeifaddrs(list) }
        for pointer in sequence(first: first, next: { $0.pointee.ifa_next }) {
            let interface = pointer.pointee
            guard let address = interface.ifa_addr, address.pointee.sa_family == UInt8(AF_INET),
                  String(cString: interface.ifa_name).hasPrefix("en") else { continue }
            var host = [CChar](repeating: 0, count: Int(NI_MAXHOST))
            if getnameinfo(address, socklen_t(address.pointee.sa_len), &host, socklen_t(host.count), nil, 0, NI_NUMERICHOST) == 0 {
                result.append(String(cString: host))
            }
        }
        return result
    }

    // MARK: QR code in the terminal

    static func terminalQR(_ text: String) -> String? {
        guard let filter = CIFilter(name: "CIQRCodeGenerator") else { return nil }
        filter.setValue(Data(text.utf8), forKey: "inputMessage")
        filter.setValue("M", forKey: "inputCorrectionLevel")
        guard let image = filter.outputImage,
              let cg = CIContext().createCGImage(image, from: image.extent) else { return nil }
        let w = cg.width, h = cg.height
        var pixels = [UInt8](repeating: 255, count: w * h)
        let drawn: Bool = pixels.withUnsafeMutableBytes { buffer in
            guard let context = CGContext(data: buffer.baseAddress, width: w, height: h, bitsPerComponent: 8,
                                          bytesPerRow: w, space: CGColorSpaceCreateDeviceGray(),
                                          bitmapInfo: CGImageAlphaInfo.none.rawValue) else { return false }
            context.draw(cg, in: CGRect(x: 0, y: 0, width: w, height: h))
            return true
        }
        guard drawn else { return nil }
        // Two pixel rows per text line, with a quiet zone, black on white.
        func dark(_ x: Int, _ y: Int) -> Bool {
            guard x >= 0, y >= 0, x < w, y < h else { return false }
            return pixels[y * w + x] < 128
        }
        var out = ""
        let margin = 2
        for y in stride(from: -margin, to: h + margin, by: 2) {
            out += "\u{1B}[30;47m"
            for x in -margin..<(w + margin) {
                switch (dark(x, y), dark(x, y + 1)) {
                case (true, true): out += "█"
                case (true, false): out += "▀"
                case (false, true): out += "▄"
                case (false, false): out += " "
                }
            }
            out += "\u{1B}[0m\n"
        }
        return out
    }
}
