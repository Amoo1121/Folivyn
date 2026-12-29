#if FOLIVYN_WINDOW_CHECKS
import AppKit
import Darwin

/// Compiled only by scripts/measure-window.py. The diagnostic bundle has
/// no document registrations and uses a private recovery directory.
@MainActor
final class WindowChecks {
    static var active: WindowChecks?

    private enum Mode: String { case cold, warm, edits, keys }
    private let mode: Mode
    private let directory: URL
    private let opening: DocumentOpenQueue
    private let documents: DocumentTabs
    private var started: UInt64?
    private var priorRevision: UInt64?
    private var samples = 0
    private var expected: URL?
    private var ready = false
    private var now: UInt64 { clock_gettime_nsec_np(CLOCK_UPTIME_RAW) }

    static func start(opening: DocumentOpenQueue, documents: DocumentTabs) {
        let environment = ProcessInfo.processInfo.environment
        guard Bundle.main.bundleIdentifier == "io.github.amoo1121.Folivyn.WindowChecks",
              let mode = Mode(rawValue: environment["FOLIVYN_CHECK_MODE"] ?? ""),
              let path = environment["FOLIVYN_CHECK_DIRECTORY"],
              let origin = UInt64(environment["FOLIVYN_CHECK_ORIGIN"] ?? "") else { return }
        let check = WindowChecks(mode, folder: URL(fileURLWithPath: path, isDirectory: true),
                                 opening: opening, documents: documents)
        active = check
        switch mode {
        case .cold: check.open("source-1048576.py", since: origin)
        case .warm: check.open("source-1048576.py")
        case .edits, .keys: check.open("ordinary-10m.py")
        }
    }

    private init(_ mode: Mode, folder: URL, opening: DocumentOpenQueue, documents: DocumentTabs) {
        self.mode = mode
        directory = folder.resolvingSymlinksInPath()
        self.opening = opening
        self.documents = documents
    }

    private func open(_ name: String, since origin: UInt64? = nil) {
        let url = directory.appendingPathComponent(name)
        expected = url
        started = origin ?? now
        opening.enqueue([url])
    }

    func willType(_ view: NSTextView, at timestamp: TimeInterval) {
        guard ready, mode == .keys, let session = documents.current,
              session.textView === view, session.documentURL == expected else { return }
        guard started == nil else {
            NSLog("WindowChecks needs one editing key per draw")
            exit(EXIT_FAILURE)
        }
        started = UInt64(timestamp * 1_000_000_000)
        priorRevision = session.revision
    }

    func didDraw(_ view: NSTextView, in rect: NSRect) {
        let end = now
        guard let start = started, let session = documents.current, session.textView === view,
              session.documentURL == expected, view.isEditable, view.window?.firstResponder === view,
              view.window?.isVisible == true, view.visibleRect.intersects(rect),
              session.revision != priorRevision else { return }
        started = nil
        guard end > start else { exit(EXIT_FAILURE) }
        if mode == .cold || ready {
            samples += 1
            print("MEASURE \(mode.rawValue) \(samples) \(end - start)")
            fflush(stdout)
        }
        let delay = mode == .cold ? 0.02 : ready ? 0.14 : 0.8
        DispatchQueue.main.asyncAfter(deadline: .now() + delay) { [self] in
            guard documents.current === session, documents.sessions.count <= 2 else { return }
            if mode == .cold || samples == 30 {
                exit(EXIT_SUCCESS)
            }
            ready = true
            switch mode {
            case .cold: break
            case .warm:
                if let prior = documents.sessions.first, prior !== session { documents.remove(prior) }
                open("sample-\(samples).py")
            case .edits:
                priorRevision = session.revision
                started = now
                view.insertText(samples.isMultiple(of: 2) ? "b" : "a", replacementRange: NSRange(location: 0, length: 1))
            case .keys:
                if samples == 0 {
                    print("READY")
                    fflush(stdout)
                }
            }
        }
    }
}
#endif
