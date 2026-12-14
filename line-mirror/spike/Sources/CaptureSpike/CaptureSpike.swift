import Foundation
import CoreGraphics
import LineMirrorCore

let usage = """
line-capture-spike: proves whether LINE messages can be captured.

Desktop (LINE for Mac):
  live   [--once] [--interval S]  ★ Read LINE via Accessibility: inbox activity for
                                  every chat + exact messages of the open chat
  windows                       List visible windows; LINE is marked ★
  ax     [--app NAME]           Dump text an app exposes via the Accessibility API
                                (default LINE; e.g. --app "LINE WORKS")
  apps                          List running apps (to find the --app name)

Phone mirror:
  serve  [--port N]             Serve the translated mirror to your iPhone (same Wi-Fi)
  snap   [options]              Capture the LINE window once, OCR it, print messages
  watch  [options]              Capture every --interval seconds; print new messages live

iPhone (test the phone pipeline on files made on the phone):
  image  <file.png>... [opts]   OCR screenshots in order (simulates scrolling)
  video  <file.mov>    [opts]   OCR a screen recording, one frame every --interval s

Options:
  --crop x,y,w,h      Keep only this part (0–1, top-left origin), e.g. the chat
                      pane of the Mac window: --crop 0.33,0,0.67,1
  --top N --bottom N  Chat content area inside the (cropped) image (default 0.11 / 0.90)
  --incoming-x N      Bubbles starting left of N are incoming (default 0.24)
  --interval S        Seconds between frames (watch default 2, video default 1)
  --title NAME        Conversation name (otherwise read from the header)
  --raw               Print every OCR line with its position (for tuning)
  --save-frames DIR   Save the (cropped) frames as PNG (keep them out of git)
  --json FILE         Write the merged transcript as JSON at the end
  --redact            Mask message text in the output (letters → x/あ), keeping
                      times, dates and structure — use this before sharing output
  --once              (live) read once and exit
  --app NAME          (ax) app to probe instead of LINE, by name or bundle id

Nothing is sent anywhere: OCR runs on this Mac with Apple Vision.
"""

struct Arguments {
    var command = ""
    var files: [URL] = []
    var options = PipelineOptions()
    var interval: Double?
    var json: URL?
    var once = false
    var app: String?
    var port: Int?

    init(_ argv: [String]) throws {
        var args = argv.makeIterator()
        command = args.next() ?? ""
        func value(_ flag: String) throws -> String {
            guard let v = args.next() else { throw ArgError("\(flag) needs a value") }
            return v
        }
        func number(_ flag: String) throws -> Double {
            guard let n = Double(try value(flag)) else { throw ArgError("\(flag) needs a number") }
            return n
        }
        while let arg = args.next() {
            switch arg {
            case "--crop":
                let parts = try value(arg).split(separator: ",").compactMap { Double($0) }
                guard parts.count == 4 else { throw ArgError("--crop needs x,y,w,h") }
                options.crop = CGRect(x: parts[0], y: parts[1], width: parts[2], height: parts[3])
            case "--top": options.layout.contentTop = try number(arg)
            case "--bottom": options.layout.contentBottom = try number(arg)
            case "--incoming-x": options.layout.incomingMaxStartX = try number(arg)
            case "--interval": interval = try number(arg)
            case "--title": options.conversationTitle = try value(arg)
            case "--raw": options.printRaw = true
            case "--redact": options.redact = true
            case "--once": once = true
            case "--app": app = try value(arg)
            case "--port":
                guard let p = Int(try value(arg)), (1024...65535).contains(p) else { throw ArgError("--port needs 1024–65535") }
                port = p
            case "--save-frames":
                let dir = URL(fileURLWithPath: try value(arg), isDirectory: true)
                try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
                options.saveFramesTo = dir
            case "--json": json = URL(fileURLWithPath: try value(arg))
            default:
                if arg.hasPrefix("--") { throw ArgError("Unknown option \(arg)") }
                files.append(URL(fileURLWithPath: arg))
            }
        }
    }
}

struct ArgError: Error, CustomStringConvertible {
    let description: String
    init(_ d: String) { description = d }
}

@main
struct SpikeCLI {
    static func main() async {
        do {
            let args = try Arguments(Array(CommandLine.arguments.dropFirst()))
            let mirror = Mirror(options: args.options)
            switch args.command {
            case "windows":
                try await WindowCapture.listWindows()
            case "ax":
                AccessibilityProbe.dump(app: args.app, redact: args.options.redact)
            case "serve":
                try await MirrorServer.run(port: UInt16(args.port ?? 8765), app: args.app, interval: args.interval ?? 1)
                return
            case "apps":
                AppFinder.list()
            case "live":
                try await AXLine.live(interval: args.interval ?? 1, once: args.once, redact: args.options.redact, json: args.json)
                return
            case "snap":
                let window = try await WindowCapture.findLINEWindow()
                try mirror.process(try await WindowCapture.capture(window), captureDate: Date())
            case "watch":
                let interval = args.interval ?? 2
                print("Watching LINE every \(interval)s. Press Ctrl-C to stop.")
                var failures = 0
                while true {
                    do {
                        let window = try await WindowCapture.findLINEWindow()
                        let started = Date()
                        try mirror.process(try await WindowCapture.capture(window), captureDate: Date())
                        failures = 0
                        let elapsed = Date().timeIntervalSince(started)
                        if elapsed < interval {
                            try await Task.sleep(nanoseconds: UInt64((interval - elapsed) * 1_000_000_000))
                        }
                    } catch {
                        failures += 1
                        print("! \(error)")
                        if failures >= 5 { throw error }
                        try await Task.sleep(nanoseconds: 3_000_000_000)
                    }
                    if let json = args.json { try mirror.writeJSON(to: json) }
                }
            case "image":
                guard !args.files.isEmpty else { throw ArgError("image needs at least one file") }
                for url in args.files {
                    guard let image = Images.load(url) else { print("! cannot read \(url.path)"); continue }
                    let date = (try? url.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? Date()
                    try mirror.process(image, captureDate: date)
                }
            case "video":
                guard let url = args.files.first else { throw ArgError("video needs a file") }
                let date = (try? url.resourceValues(forKeys: [.creationDateKey]).creationDate) ?? Date()
                var frames = 0, distinct = 0
                try await VideoFrames.forEach(url: url, interval: args.interval ?? 1) { image, _ in
                    frames += 1
                    if try mirror.process(image, captureDate: date) { distinct += 1 }
                }
                print("\n\(frames) frames sampled, \(distinct) distinct.")
            default:
                print(usage)
                return
            }
            if let json = args.json {
                try mirror.writeJSON(to: json)
                print("Transcript written to \(json.path)")
            }
            let total = mirror.transcripts.values.map(\.count).reduce(0, +)
            if !["windows", "ax", "apps"].contains(args.command) {
                print("\nTotal: \(total) messages in \(mirror.transcripts.count) conversation(s).")
            }
        } catch {
            FileHandle.standardError.write(Data("Error: \(error)\n".utf8))
            if "\(error)".lowercased().contains("declined") || "\(error)".contains("TCC") {
                FileHandle.standardError.write(Data("Screen Recording permission: System Settings → Privacy & Security → Screen & System Audio Recording → enable your Terminal app.\n".utf8))
            }
            exit(1)
        }
    }
}
