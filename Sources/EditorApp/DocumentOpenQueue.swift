import AppKit
import EditorCore

/// One file in flight across Finder, Open, Recent and drop requests. Reading
/// a batch never requires staging all of its decoded documents in memory.
@MainActor
final class DocumentOpenQueue {
    typealias Reader = @Sendable (URL) throws -> FileOpeningDecision
    enum Outcome { case success, failure, cancelled }

    /// Selection is owned by the user as soon as they change tabs or edit.
    /// Finishing a delayed read may add another tab but must not take focus.
    struct Focus: Equatable {
        let sessionID: UUID?
        let revision: UInt64?
        let selection: NSRange?

        @MainActor
        init(_ session: EditorSession?) {
            sessionID = session?.id
            revision = session?.revision
            selection = session?.textView.selectedRange()
        }

        @MainActor
        func allowsSelection(_ session: EditorSession?) -> Bool {
            self == Focus(session) && session?.textView.hasMarkedText() != true &&
                session?.lineEditPending != true && session?.presentation?.csv?.hasPendingCellEdit != true
        }
    }

    private struct Batch {
        let urls: [URL]
        let importEncoding: TextImportEncoding?
        let completion: (Outcome) -> Void
    }

    private let reader: Reader
    private var batches: [Batch] = []
    private var operation: Task<Void, Never>?
    private var activeCompletion: ((Outcome) -> Void)?
    private(set) var reading: URL?
    private var focus: Focus?
    var current: () -> EditorSession? = { nil }
    var canPresent: () -> Bool = { true }
    var canSelect: () -> Bool = { true }
    var showExisting: (URL, Bool) -> Bool = { _, _ in false }
    var showNew: (FileOpeningDecision, Bool) -> Void = { _, _ in }
    var showFailure: (Error) -> Void = { _ in }
    var progressChanged: () -> Void = {}

    init(reader: @escaping Reader = { try FileOpeningDecision.open($0) }) {
        self.reader = reader
    }

    deinit { operation?.cancel() }

    func enqueue(_ urls: [URL], importingAs encoding: TextImportEncoding? = nil,
                 completion: @escaping (Outcome) -> Void = { _ in }) {
        guard !urls.isEmpty else { completion(.failure); return }
        batches.append(Batch(urls: urls, importEncoding: encoding, completion: completion))
        focus = Focus(current())
        guard operation == nil else { return }
        operation = Task { @MainActor [weak self] in await self?.drain() }
    }

    func keepCurrentFocus() { focus = nil }

    func cancel() {
        operation?.cancel()
        operation = nil
        let pending = batches
        batches.removeAll()
        let active = activeCompletion
        activeCompletion = nil
        reading = nil
        focus = nil
        progressChanged()
        active?(.cancelled)
        for request in pending { request.completion(.cancelled) }
    }

    private func drain() async {
        while !batches.isEmpty, !Task.isCancelled {
            let batch = batches.removeFirst()
            activeCompletion = batch.completion
            var result = Outcome.success
            for url in batch.urls {
                guard !Task.isCancelled else { return }
                reading = url
                progressChanged()
                do {
                    let target = try await Task.detached(priority: .userInitiated) {
                        try LocalDocumentURL.resolve(url)
                    }.value
                    guard await readyToPresent() else { return }
                    // Explicit copies never claim or replace a tab for the
                    // original URL, even when it has a read-only preview.
                    let encoding = batch.importEncoding
                    if encoding == nil && selectExisting(target) { continue }
                    let reader = self.reader
                    let worker = Task.detached(priority: .userInitiated) {
                        try Task.checkCancellation()
                        if let encoding { return try FileOpeningDecision.importCopy(target, as: encoding) }
                        return try reader(target)
                    }
                    let loaded = try await withTaskCancellationHandler { try await worker.value }
                        onCancel: { worker.cancel() }
                    guard await readyToPresent() else { return }
                    // Another command may have saved a tab to this URL during
                    // the read. Never add a second writable tab for it.
                    if encoding == nil && selectExisting(loaded.url) { continue }
                    let select = canSelect() && focus?.allowsSelection(current()) == true
                    showNew(loaded, select)
                    focus = select ? Focus(current()) : nil
                } catch {
                    guard await readyToPresent() else { return }
                    result = .failure
                    showFailure(error)
                }
            }
            guard !Task.isCancelled else { return }
            activeCompletion = nil
            batch.completion(result)
        }
        guard !Task.isCancelled else { return }
        reading = nil
        focus = nil
        operation = nil
        progressChanged()
    }

    private func selectExisting(_ url: URL) -> Bool {
        let select = canSelect() && focus?.allowsSelection(current()) == true
        guard showExisting(url, select) else { return false }
        focus = select ? Focus(current()) : nil
        return true
    }

    private func readyToPresent() async -> Bool {
        // A native save sheet, recovery prompt or modal confirmation may
        // have opened during I/O. Keep at most this result until it closes.
        while !Task.isCancelled && !canPresent() {
            do { try await Task.sleep(for: .milliseconds(80)) } catch { return false }
        }
        return !Task.isCancelled
    }
}
