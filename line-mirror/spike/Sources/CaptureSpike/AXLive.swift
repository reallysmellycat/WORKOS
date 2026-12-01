import Foundation
import AppKit
import ApplicationServices
import LineMirrorCore

/// Reads LINE for Mac through the Accessibility API: the chat list (all
/// chats, without opening them) and the rows of the chat that is open.
enum AXLine {
    struct Cell {
        var label: String
        var containerID: Int
        var selected: Bool
    }

    struct Snapshot {
        var chatList: [ChatListEntry]
        var openChatTitle: String?
        var messageLabels: [String]
    }

    enum Failure: Error, CustomStringConvertible {
        case notTrusted, notRunning, noWindow
        var description: String {
            switch self {
            case .notTrusted: return "Accessibility permission missing: System Settings → Privacy & Security → Accessibility → enable Terminal, then run again."
            case .notRunning: return "LINE for Mac is not running."
            case .noWindow: return "LINE has no readable window (is it minimised or closed?)."
            }
        }
    }

    static func root() throws -> AXUIElement {
        let prompt = kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String
        guard AXIsProcessTrustedWithOptions([prompt: true] as CFDictionary) else { throw Failure.notTrusted }
        guard let app = NSWorkspace.shared.runningApplications.first(where: {
            $0.localizedName == "LINE" || ($0.bundleIdentifier ?? "").lowercased().hasPrefix("jp.naver.line")
        }) else { throw Failure.notRunning }
        let element = AXUIElementCreateApplication(app.processIdentifier)
        AXUIElementSetAttributeValue(element, "AXManualAccessibility" as CFString, kCFBooleanTrue)
        return element
    }

    static func string(_ e: AXUIElement, _ name: String) -> String? {
        var v: CFTypeRef?
        guard AXUIElementCopyAttributeValue(e, name as CFString, &v) == .success else { return nil }
        return (v as? String).flatMap { $0.isEmpty ? nil : $0 }
    }

    static func bool(_ e: AXUIElement, _ name: String) -> Bool {
        var v: CFTypeRef?
        guard AXUIElementCopyAttributeValue(e, name as CFString, &v) == .success else { return false }
        return (v as? Bool) ?? false
    }

    static func children(_ e: AXUIElement) -> [AXUIElement] {
        var v: CFTypeRef?
        guard AXUIElementCopyAttributeValue(e, kAXChildrenAttribute as CFString, &v) == .success else { return [] }
        return (v as? [AXUIElement]) ?? []
    }

    /// Walks the main window (menus skipped) and collects cells and buttons.
    static func snapshot(_ app: AXUIElement) throws -> Snapshot {
        let windows = children(app).filter { string($0, kAXRoleAttribute) == kAXWindowRole }
        guard !windows.isEmpty else { throw Failure.noWindow }

        var cells: [Cell] = []
        var buttons: [String] = []
        var nextID = 0
        // Cells are grouped by their nearest list-like ancestor (table, outline,
        // list, scroll area), so rows wrapped in their own elements still
        // land in one container.
        let containerRoles: Set<String> = ["AXTable", "AXOutline", "AXList", "AXScrollArea", "AXCollection", "AXGroupList"]
        func walk(_ e: AXUIElement, parentID: Int, depth: Int) {
            guard depth < 40, nextID < 20_000 else { return }
            nextID += 1
            let role = string(e, kAXRoleAttribute)
            let id = containerRoles.contains(role ?? "") ? nextID : parentID
            if role == "AXCell" || role == "AXRow" {
                let label = string(e, kAXDescriptionAttribute) ?? string(e, kAXValueAttribute) ?? string(e, kAXTitleAttribute)
                if let label {
                    cells.append(Cell(label: label, containerID: parentID, selected: bool(e, kAXSelectedAttribute)))
                    return
                }
            }
            if role == kAXButtonRole, let t = string(e, kAXTitleAttribute) ?? string(e, kAXDescriptionAttribute) {
                buttons.append(t)
            }
            for child in children(e) { walk(child, parentID: id, depth: depth + 1) }
        }
        for w in windows { walk(w, parentID: 0, depth: 0) }

        // Split cells into the chat list and the message list by their container.
        let byContainer = Dictionary(grouping: cells, by: \.containerID)
        let now = Date()
        func messageRatio(_ cs: [Cell]) -> Double {
            Double(cs.filter { LineAccessibilityParser.isMessageRow($0.label, now: now) }.count) / Double(max(cs.count, 1))
        }
        let messageContainer = byContainer.filter { messageRatio($0.value) > 0.5 }.max { $0.value.count < $1.value.count }?.key
        let listContainer = byContainer.filter { $0.key != messageContainer }.max { $0.value.count < $1.value.count }?.key

        let listCells = listContainer.flatMap { byContainer[$0] } ?? []
        let chatList = listCells.compactMap { LineAccessibilityParser.parseChatListRow($0.label) }
        var title = zip(listCells, chatList).first { $0.0.selected }?.1.title
        if title == nil, let i = buttons.firstIndex(where: { $0 == "Mute chat" || $0 == "Unmute chat" }), i > 0 {
            title = buttons[i - 1]
        }
        let messages = messageContainer.flatMap { byContainer[$0] }?.map(\.label) ?? []
        return Snapshot(chatList: chatList, openChatTitle: title, messageLabels: messages)
    }

    /// Polls LINE and prints what changes: new activity in any chat (from the
    /// chat list, without opening it) and new messages in the open chat.
    static func live(interval: Double, once: Bool, redact: Bool, json: URL?) async throws {
        let app = try root()
        let r: (String) -> String = { redact ? Redactor.redact($0) : $0 }
        var previousList: [String: ChatListEntry] = [:]
        var transcripts: [String: [CapturedMessage]] = [:]
        var lastTitle: String?
        var firstPoll = true

        while true {
            let started = Date()
            let snap = try snapshot(app)

            // 1. Inbox: every chat, read from the list.
            if firstPoll {
                let unread = snap.chatList.filter { $0.unread > 0 }
                print("Inbox: \(snap.chatList.count) chats visible in the list, \(unread.count) with unread messages.")
                for e in unread.prefix(10) {
                    print("  ● \(r(e.title)) (\(e.unread) unread\(e.isGroup ? ", group" : "")): \(r(e.preview).prefix(80))")
                }
            } else {
                for e in snap.chatList {
                    let old = previousList[e.title]
                    if old == nil || old!.preview != e.preview || old!.unread != e.unread {
                        print("📥 \(r(e.title))\(e.unread > 0 ? " (\(e.unread) unread)" : ""): \(r(e.preview).prefix(100))")
                    }
                }
            }
            previousList = Dictionary(snap.chatList.map { ($0.title, $0) }, uniquingKeysWith: { a, _ in a })

            // 2. The open chat: full messages with exact times.
            if let title = snap.openChatTitle {
                let isGroup = previousList[title]?.isGroup ?? false
                let parsed = LineAccessibilityParser.parseMessages(snap.messageLabels, chatTitle: title, isGroup: isGroup, now: Date())
                if title != lastTitle {
                    print("\n═══ open chat: \(r(title))\(isGroup ? " (group)" : "") — \(parsed.count) messages loaded ═══")
                    lastTitle = title
                }
                let existing = transcripts[title] ?? []
                let merged = TranscriptMerger.mergeTimestamped(existing: existing, incoming: parsed)
                transcripts[title] = merged.messages
                if merged.added > 0 {
                    // Print in transcript order the messages that were not there before.
                    var remaining = existing
                    for m in merged.messages {
                        if let i = remaining.firstIndex(of: m) { remaining.remove(at: i); continue }
                        print(Mirror.format(m, redact: redact))
                    }
                }
            } else if firstPoll {
                print("\n(No chat open, or its name could not be found.)")
            }

            if let json {
                let encoder = JSONEncoder()
                encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
                encoder.dateEncodingStrategy = .iso8601
                try encoder.encode(transcripts).write(to: json)
            }
            if once { return }
            firstPoll = false
            let elapsed = Date().timeIntervalSince(started)
            if elapsed < interval { try await Task.sleep(nanoseconds: UInt64((interval - elapsed) * 1_000_000_000)) }
        }
    }
}
