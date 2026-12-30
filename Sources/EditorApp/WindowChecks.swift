#if FOLIVYN_WINDOW_CHECKS
import AppKit
import Darwin

/// Compiled only by scripts/measure-window.py. The diagnostic bundle has
/// no document registrations and uses a private recovery directory.
@MainActor
final class WindowChecks {
    static var active: WindowChecks?

    private enum Mode: String {
        case cold, warm, edits, keys, csv, json, log

        var dataFile: String? {
            switch self {
            case .csv: "table-5m.csv"
            case .json: "tree-1m.json"
            case .log: "log-100m.log"
            default: nil
            }
        }
    }
    private let mode: Mode
    private let directory: URL
    private let opening: DocumentOpenQueue
    private let documents: DocumentTabs
    private var started: UInt64?
    private var keyArrival: UInt64?
    private var keyHandled: UInt64?
    private var priorRevision: UInt64?
    private var samples = 0
    private var expected: URL?
    private var ready = false
    private var finishingDraw = false
    private var now: UInt64 { clock_gettime_nsec_np(CLOCK_UPTIME_RAW) }

    static func start(opening: DocumentOpenQueue, documents: DocumentTabs) {
        let environment = ProcessInfo.processInfo.environment
        guard Bundle.main.bundleIdentifier == "io.github.amoo1121.Folivyn.WindowChecks",
              let path = environment["FOLIVYN_CHECK_DIRECTORY"] else { return }
        if environment["FOLIVYN_CHECK_MODE"] == "drop", let content = documents.view.window?.contentView {
            SampleDragSource.install(in: content, directory: URL(fileURLWithPath: path))
            return
        }
        guard let mode = Mode(rawValue: environment["FOLIVYN_CHECK_MODE"] ?? ""),
              let origin = UInt64(environment["FOLIVYN_CHECK_ORIGIN"] ?? "") else { return }
        let check = WindowChecks(mode, folder: URL(fileURLWithPath: path, isDirectory: true),
                                 opening: opening, documents: documents)
        active = check
        switch mode {
        case .cold: check.open("source-1048576.py", since: origin)
        case .warm: check.open("source-1048576.py")
        case .edits, .keys: check.open("ordinary-10m.py")
        case .csv, .json, .log:
            if let file = mode.dataFile { check.open(file) }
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
        let arrival = now
        guard ready, mode == .keys, let session = documents.current,
              session.textView === view, session.documentURL == expected else { return }
        guard started == nil else {
            NSLog("WindowChecks needs one editing key per draw")
            exit(EXIT_FAILURE)
        }
        started = UInt64(timestamp * 1_000_000_000)
        priorRevision = session.revision
        keyArrival = arrival
        keyHandled = nil
    }

    func didHandleKey(_ view: NSTextView) {
        guard mode == .keys, started != nil, documents.current?.textView === view else { return }
        keyHandled = now
    }

    func didDraw(_ view: NSTextView, in rect: NSRect) {
        guard mode.dataFile == nil else { return }
        let end = now
        guard let start = started, let session = documents.current, session.textView === view,
              session.documentURL == expected, view.isEditable, view.window?.firstResponder === view,
              view.window?.isVisible == true, view.visibleRect.intersects(rect),
              session.revision != priorRevision else { return }
        finish(session, start: start, end: end)
    }

    /// Only a draw from the populated projection can start this check.
    /// Sample after the current display pass so row labels have drawn too.
    func didDrawData(_ view: NSView, in rect: NSRect) {
        guard mode.dataFile != nil, !finishingDraw, let start = started,
              let session = documents.current, session.documentURL == expected,
              let presentation = session.presentation,
              let window = view.window, window.isVisible, view.visibleRect.intersects(rect),
              window.firstResponder === presentation.preferredResponder,
              view.isDescendant(of: presentation.view) else { return }
        let table: NSTableView?
        switch mode {
        case .csv:
            guard let csv = presentation.csv, csv.parsed?.document.records.count == 40_960,
                  view.isDescendant(of: csv.tableView) else { return }
            table = csv.tableView
        case .json:
            guard let json = presentation.json, json.structure?.nodeCount == 65_537,
                  view.isDescendant(of: json.outlineView) else { return }
            table = json.outlineView
        case .log:
            guard let preview = presentation.preview, preview.textView === view,
                  preview.state == .ready, preview.preview?.truncated == true,
                  preview.displayedByteCount == 200_000 else { return }
            table = nil
        default: return
        }
        finishingDraw = true
        DispatchQueue.main.async { [self] in
            let end = now
            finishingDraw = false
            guard window.isVisible, window.firstResponder === presentation.preferredResponder,
                  documents.current === session, started == start else { return }
            if let table {
                let rows = table.rows(in: table.visibleRect)
                guard rows.length > 0, rows.location == 0,
                      table.view(atColumn: 1, row: 0, makeIfNecessary: false) != nil,
                      table.view(atColumn: 1, row: rows.length - 1, makeIfNecessary: false) != nil else {
                    NSLog("Expected populated rows in the visible table")
                    exit(EXIT_FAILURE)
                }
            }
            finish(session, start: start, end: end)
        }
    }

    private func finish(_ session: EditorSession, start: UInt64, end: UInt64) {
        started = nil
        guard end > start else { exit(EXIT_FAILURE) }
        if mode == .cold || ready {
            samples += 1
            print("MEASURE \(mode.rawValue) \(samples) \(end - start)")
            if mode == .keys, let keyArrival, let keyHandled,
               keyArrival >= start, keyHandled >= keyArrival, end >= keyHandled {
                print("PHASES \(samples) \(keyArrival - start) \(keyHandled - keyArrival) \(end - keyHandled)")
            }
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
                session.textView.insertText(samples.isMultiple(of: 2) ? "b" : "a",
                                            replacementRange: NSRange(location: 0, length: 1))
            case .csv, .json, .log:
                // Alternate paths so every open builds a fresh model, without
                // copying a 100 MiB fixture thirty times.
                if let prior = documents.sessions.first, prior !== session { documents.remove(prior) }
                if let file = mode.dataFile { open(samples.isMultiple(of: 2) ? "other-" + file : file) }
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
