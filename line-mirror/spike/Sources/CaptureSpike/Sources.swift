import Foundation
import AppKit
import ApplicationServices
import AVFoundation
import ScreenCaptureKit
import LineMirrorCore

// MARK: - LINE for Mac window via ScreenCaptureKit

enum WindowCapture {
    struct NotFound: Error, CustomStringConvertible {
        var description: String { "No LINE window found. Is LINE for Mac open (not minimised)? Run `line-capture-spike windows` to see what is visible." }
    }

    static func isLINE(_ window: SCWindow) -> Bool {
        let app = window.owningApplication
        let bundle = app?.bundleIdentifier.lowercased() ?? ""
        return app?.applicationName == "LINE" || bundle.hasPrefix("jp.naver.line")
    }

    static func listWindows() async throws {
        let content = try await SCShareableContent.excludingDesktopWindows(true, onScreenWindowsOnly: false)
        for w in content.windows where w.frame.width > 100 && w.frame.height > 100 {
            let app = w.owningApplication
            let marker = isLINE(w) ? "★" : " "
            print("\(marker) \(app?.applicationName ?? "?") [\(app?.bundleIdentifier ?? "?")] “\(w.title ?? "")” \(Int(w.frame.width))×\(Int(w.frame.height)) onScreen=\(w.isOnScreen)")
        }
    }

    /// Largest LINE window (the main chat window).
    static func findLINEWindow() async throws -> SCWindow {
        let content = try await SCShareableContent.excludingDesktopWindows(true, onScreenWindowsOnly: false)
        guard let window = content.windows.filter(isLINE).max(by: { $0.frame.width * $0.frame.height < $1.frame.width * $1.frame.height })
        else { throw NotFound() }
        return window
    }

    /// Captures the window's own pixels. Works even when other windows
    /// cover it, but not when it is minimised.
    static func capture(_ window: SCWindow) async throws -> CGImage {
        let filter = SCContentFilter(desktopIndependentWindow: window)
        let config = SCStreamConfiguration()
        let scale = CGFloat(filter.pointPixelScale)
        config.width = Int(filter.contentRect.width * scale)
        config.height = Int(filter.contentRect.height * scale)
        config.showsCursor = false
        return try await SCScreenshotManager.captureImage(contentFilter: filter, configuration: config)
    }
}

// MARK: - Finding the target app

enum AppFinder {
    /// `name` nil → LINE for Mac. Otherwise matches the app name or bundle id
    /// (case-insensitive, partial), e.g. "LINE WORKS" or "worksmobile".
    static func find(_ name: String?) -> NSRunningApplication? {
        let apps = NSWorkspace.shared.runningApplications.filter { $0.activationPolicy == .regular }
        guard let name = name?.lowercased(), !name.isEmpty else {
            return apps.first { $0.localizedName == "LINE" || ($0.bundleIdentifier ?? "").lowercased().hasPrefix("jp.naver.line") }
        }
        return apps.first { ($0.localizedName ?? "").lowercased() == name }
            ?? apps.first { ($0.localizedName ?? "").lowercased().contains(name) || ($0.bundleIdentifier ?? "").lowercased().contains(name) }
    }

    /// Lists running apps so the right --app name can be found.
    static func list() {
        for app in NSWorkspace.shared.runningApplications where app.activationPolicy == .regular {
            print("\(app.localizedName ?? "?")  [\(app.bundleIdentifier ?? "?")]")
        }
    }
}

// MARK: - Accessibility API probe

enum AccessibilityProbe {
    /// Dumps every text value LINE exposes through the macOS Accessibility
    /// API. If message text shows up here, it is a far better source than
    /// OCR (exact text, no recognition errors).
    static func dump(app appName: String? = nil, maxNodes: Int = 4000, redact: Bool = false) {
        let prompt = kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String
        guard AXIsProcessTrustedWithOptions([prompt: true] as CFDictionary) else {
            print("""
            Accessibility permission is needed for this probe.
            System Settings → Privacy & Security → Accessibility → enable your Terminal app, then run again.
            """)
            return
        }
        guard let app = AppFinder.find(appName) else {
            print("\(appName ?? "LINE for Mac") is not running. Run `line-capture-spike apps` to see app names.")
            return
        }
        print("\(app.localizedName ?? "?"): pid \(app.processIdentifier), bundle \(app.bundleIdentifier ?? "?")")
        let root = AXUIElementCreateApplication(app.processIdentifier)
        // Chromium/Electron-style apps only build their tree when asked.
        AXUIElementSetAttributeValue(root, "AXManualAccessibility" as CFString, kCFBooleanTrue)
        AXUIElementSetAttributeValue(root, "AXEnhancedUserInterface" as CFString, kCFBooleanTrue)

        var visited = 0
        var textNodes = 0
        walk(root, depth: 0, visited: &visited, textNodes: &textNodes, maxNodes: maxNodes, redact: redact)
        print("\nVisited \(visited) accessibility elements; \(textNodes) carried text.")
        print(textNodes > 20
              ? "→ LINE exposes text through Accessibility. Check above whether chat messages are among it."
              : "→ LINE exposes little or no text through Accessibility. Use the OCR path (`watch`).")
    }

    static func attribute(_ element: AXUIElement, _ name: String) -> CFTypeRef? {
        var value: CFTypeRef?
        return AXUIElementCopyAttributeValue(element, name as CFString, &value) == .success ? value : nil
    }

    static func walk(_ element: AXUIElement, depth: Int, visited: inout Int, textNodes: inout Int, maxNodes: Int, redact: Bool) {
        guard visited < maxNodes else { return }
        visited += 1
        let role = attribute(element, kAXRoleAttribute) as? String ?? "?"
        let texts = [kAXValueAttribute, kAXTitleAttribute, kAXDescriptionAttribute]
            .compactMap { attribute(element, $0) as? String }
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
        if !texts.isEmpty {
            textNodes += 1
            let indent = String(repeating: "  ", count: min(depth, 20))
            let shown = texts.joined(separator: " | ")
            print("\(indent)\(role): \((redact ? Redactor.redact(shown) : shown).prefix(200))")
        }
        guard let children = attribute(element, kAXChildrenAttribute) as? [AXUIElement] else { return }
        for child in children {
            walk(child, depth: depth + 1, visited: &visited, textNodes: &textNodes, maxNodes: maxNodes, redact: redact)
        }
    }
}

// MARK: - Video frames (iPhone screen recordings)

enum VideoFrames {
    /// Calls `body` with one frame every `interval` seconds. Used to run the
    /// iPhone Live Mirror pipeline on a screen recording made on the phone,
    /// before the iOS broadcast extension exists.
    static func forEach(url: URL, interval: Double, _ body: (CGImage, Double) throws -> Void) async throws {
        let asset = AVURLAsset(url: url)
        let duration = try await asset.load(.duration).seconds
        let generator = AVAssetImageGenerator(asset: asset)
        generator.appliesPreferredTrackTransform = true
        generator.requestedTimeToleranceBefore = .zero
        generator.requestedTimeToleranceAfter = CMTime(seconds: interval / 2, preferredTimescale: 600)
        var t = 0.0
        while t < duration {
            let (image, _) = try await generator.image(at: CMTime(seconds: t, preferredTimescale: 600))
            try body(image, t)
            t += interval
        }
    }
}
