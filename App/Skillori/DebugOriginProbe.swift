#if DEBUG
import AppKit
import SkilloriCore
import SwiftUI

/// Debug builds only: `SKILLORI_ORIGIN_PROBE=/some/dir`, with `SKILLORI_TEST_HOME` and `HOME` set to
/// a folder with four copies in `.codex/skills`, which the installer doesn't write, linked to GitHub
/// in `skillori-sources.json`. `origin-older` is an earlier version of break-ui from
/// emilkowalski/skills, and `origin-changed` the same skill with a line of its own. `origin-moved`
/// is academy-guide from anthropics/skills as it was in the folder it was renamed from, and
/// `origin-long` a changed composition-patterns from vercel-labs/agent-skills, which has more
/// versions than Skillori looks at. Opens each one's page as a reader does and checks what it says.
/// About 30 questions to GitHub the first time, ten after that.
@MainActor
enum DebugOriginProbe {
    static func runIfRequested(store: InventoryStore) {
        let env = ProcessInfo.processInfo.environment
        guard let dir = env["SKILLORI_ORIGIN_PROBE"], let test = env["SKILLORI_TEST_HOME"], let home = env["HOME"],
              URL(fileURLWithPath: test).standardizedFileURL == URL(fileURLWithPath: home).standardizedFileURL else { return }
        Task { @MainActor in
            let out = URL(fileURLWithPath: dir, isDirectory: true)
            try? FileManager.default.createDirectory(at: out, withIntermediateDirectories: true)
            var lines: [String] = []
            @MainActor func check(_ name: String, _ ok: Bool, _ note: String = "") {
                lines.append("\(ok ? "PASS" : "FAIL")  \(name)\(note.isEmpty ? "" : "  (\(note))")")
                try? lines.joined(separator: "\n").appending("\n").write(to: out.appendingPathComponent("probe.txt"), atomically: true, encoding: .utf8)
            }
            while store.inventory == nil { try? await Task.sleep(for: .milliseconds(100)) }
            await store.checkSources(force: true)
            while store.isScanning || store.isChecking { try? await Task.sleep(for: .milliseconds(100)) }
            check("the check itself asks no history", store.origins.isEmpty)

            let expected: [(name: String, title: String, holds: (CopyOrigin?) -> Bool)] = [
                ("origin-older", "This copy is an older version", { if case .older? = $0 { true } else { false } }),
                ("origin-changed", "This copy isn’t one of the source’s versions", { if case .noVersion? = $0 { true } else { false } }),
                ("origin-moved", "This copy is an older version", { if case .older? = $0 { true } else { false } }),
                ("origin-long", "The source has other files than this copy", { $0 == .unclear }),
            ]
            for (name, title, holds) in expected {
                guard let skill = store.own.first(where: { $0.directoryName == name }) else { check("\(name): is there", false); continue }
                let status = store.status(for: skill)
                let differs = if case .differs = status { true } else { false }
                check("\(name): differs", differs, "\(status)")
                guard differs else { continue }
                // Hosted the way the app shows it, asking for itself, while the probe waits without blocking.
                let size = CGSize(width: 1120, height: 800)
                let window = NSWindow(contentRect: CGRect(origin: CGPoint(x: -30000, y: 0), size: size),
                                      styleMask: [.titled, .fullSizeContentView], backing: .buffered, defer: false)
                let host = NSHostingView(rootView: LibraryView(path: [.skill(skill.id)]).environment(store).frame(width: size.width, height: size.height))
                window.contentView = host
                window.orderFrontRegardless()
                for _ in 0..<150 where store.origin(of: skill) == nil { try? await Task.sleep(for: .milliseconds(100)) }
                // The advice finishes changing first.
                try? await Task.sleep(for: .seconds(1))
                check("\(name): picture", picture(of: window, to: out.appendingPathComponent("\(name).png")))
                window.orderOut(nil)
                let origin = store.origin(of: skill)
                check("\(name): what the history says", holds(origin), origin.map { "\($0)" } ?? "no answer")
                let said = store.originAdvice(for: skill)
                check("\(name): what the page says", said.title == title, "\(said.title). \(said.text)")
            }
            NSApp.terminate(nil)
        }
    }

    /// The probe's own window as the window server has it, with the advice's colours: a shader
    /// draws those, and a view's cached picture leaves them out. The function is looked up by
    /// name because the SDK no longer offers it; an app may still ask it for its own windows.
    private static func picture(of window: NSWindow, to url: URL) -> Bool {
        typealias Capture = @convention(c) (CGRect, UInt32, UInt32, UInt32) -> Unmanaged<CGImage>?
        guard let symbol = dlsym(UnsafeMutableRawPointer(bitPattern: -2), "CGWindowListCreateImage") else { return false }
        let capture = unsafeBitCast(symbol, to: Capture.self)
        let options = (CGWindowListOption.optionIncludingWindow.rawValue, CGWindowImageOption.boundsIgnoreFraming.rawValue)
        guard let image = capture(.null, options.0, UInt32(window.windowNumber), options.1)?.takeRetainedValue(),
              let data = NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:]) else { return false }
        return (try? data.write(to: url)) != nil
    }
}
#endif
