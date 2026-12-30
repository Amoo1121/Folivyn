import AppKit
import EditorCore
import EditorUI

@main
enum EditorMain {
    static func main() {
        let app = NSApplication.shared
        let delegate = EditorApplication()
        app.setActivationPolicy(.regular)
        app.delegate = delegate
        withExtendedLifetime(delegate) { app.run() }
    }
}

@MainActor
final class EditorApplication: NSObject, NSApplicationDelegate, NSWindowDelegate, NSUserInterfaceValidations {
    private var window: FolivynWindow!
    private let documents = DocumentTabs()
    private lazy var zoom = EditorTextZoom(documents: documents)
    private lazy var folding = EditorFoldingMenu(documents: documents)
    private var tabs: NSTabView { documents.view }
    private var content: EditorWindowContent!
    private var sessions: [EditorSession] { documents.sessions }
    private var mayTerminate = false
    private var terminationPending = false
    private var quitAfterSave = false
    private var closingAfterSave = Set<UUID>()
    private var recoveryOperationPending = false
    private var recovery: DraftRecoveryCoordinator?
    private var recoveryIssues = Set<UUID>()
    private var recoveryGeneralIssue = false
    private var pendingBatches: [[URL]] = []
    private let opening = DocumentOpenQueue()
    private var recentFiles: RecentFilesCoordinator!

    private var current: EditorSession? { documents.current }

    func applicationDidFinishLaunching(_ notification: Notification) {
        installMenu()
        createWindow()
        configureOpening()
        addSession(EditorSession(), isLaunchTab: true)
        window.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
        setUpRecovery()
        for urls in pendingBatches { openFromFinder(urls) }
        pendingBatches.removeAll()
        #if FOLIVYN_WINDOW_CHECKS
        WindowChecks.start(opening: opening, documents: documents)
        #endif
    }

    func application(_ sender: NSApplication, openFiles filenames: [String]) {
        guard !terminationPending, !mayTerminate else { sender.reply(toOpenOrPrint: .cancel); return }
        let urls = filenames.map { URL(fileURLWithPath: $0) }
        if window == nil { pendingBatches.append(urls) }
        else { openFromFinder(urls); window.makeKeyAndOrderFront(nil) }
    }

    private func openFromFinder(_ urls: [URL]) {
        opening.enqueue(urls) { outcome in
            switch outcome {
            case .success: NSApp.reply(toOpenOrPrint: .success)
            case .failure: NSApp.reply(toOpenOrPrint: .failure)
            case .cancelled: NSApp.reply(toOpenOrPrint: .cancel)
            }
        }
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        window?.makeKeyAndOrderFront(nil)
        return true
    }

    func applicationDidBecomeActive(_ notification: Notification) { checkDiskChanges() }
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { true }
    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        guard !terminationPending, !quitAfterSave, !recoveryOperationPending,
              window?.attachedSheet == nil else { return .terminateCancel }
        let pending = DocumentSave.Pending(in: sessions)
        if !pending.isEmpty {
            quitAfterSave = true
            Task { @MainActor [weak self] in
                guard let self else { return }
                let finished = await pending.finish()
                quitAfterSave = false
                // Re-enter the ordinary close checks, including any new edits.
                if finished, window.attachedSheet == nil, NSApp.modalWindow == nil { NSApp.terminate(nil) }
            }
            return .terminateCancel
        }
        guard mayTerminate || confirmCloseAll() else { return .terminateCancel }
        opening.cancel()
        for session in sessions { session.reloadRequest?.cancel() }
        guard let recovery else { return .terminateNow }
        terminationPending = true
        // Clear only after every close decision was accepted. A later Cancel in
        // confirmCloseAll must leave earlier tabs' recovery snapshots available.
        for session in sessions { recovery.clear(documentID: session.id) }
        let progress = NSPanel(contentRect: NSRect(x: 0, y: 0, width: 360, height: 76), styleMask: [.titled], backing: .buffered, defer: false)
        let label = NSTextField(labelWithString: L10n.text(.recoveryFinishing))
        label.frame = NSRect(x: 20, y: 24, width: 320, height: 24)
        progress.contentView?.addSubview(label)
        window.beginSheet(progress)
        Task { @MainActor [weak self] in
            guard let self else { return }
            let result = await recovery.flush(timeout: .seconds(3))
            switch result {
            case .completed:
                _ = await recovery.finish(timeout: .seconds(3))
                window.endSheet(progress)
                progress.orderOut(nil)
                mayTerminate = true
                NSApp.reply(toApplicationShouldTerminate: true)
            case .failed, .timedOut:
                window.endSheet(progress)
                progress.orderOut(nil)
                terminationPending = false
                for session in sessions where session.dirty { recovery.schedule(documentID: session.id) }
                NSApp.reply(toApplicationShouldTerminate: false)
                showMessage(L10n.text(.recoveryTitle), L10n.text(.recoveryQuitFailed))
            }
        }
        return .terminateLater
    }
    func windowShouldClose(_ sender: NSWindow) -> Bool {
        if mayTerminate { return true }
        guard sender.attachedSheet == nil, !terminationPending, !recoveryOperationPending else { return false }
        NSApp.terminate(nil)
        return false
    }

    private func installMenu() {
        let bar = NSMenu()
        let appMenu = NSMenu()
        appMenu.addItem(withTitle: L10n.format(.about, L10n.appName), action: #selector(showAbout), keyEquivalent: "").target = self
        appMenu.addItem(.separator())
        appMenu.addItem(withTitle: L10n.format(.quit, L10n.appName), action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        addMenu(L10n.appName, menu: appMenu, to: bar)

        let file = NSMenu(title: L10n.text(.fileMenu))
        addAction(L10n.text(.new), #selector(newDocument), "n", to: file)
        addAction(L10n.text(.open), #selector(openDocument), "o", to: file)
        recentFiles = RecentFilesCoordinator(strings: RecentFilesStrings(
            menuTitle: L10n.text(.openRecent), empty: L10n.text(.noRecentFiles), clear: L10n.text(.clearRecentFiles)),
            onOpen: { [weak self] url in
                guard let self, self.window?.attachedSheet == nil, NSApp.modalWindow == nil else { return }
                self.opening.enqueue([url])
            })
        addMenu(L10n.text(.openRecent), menu: recentFiles.menu, to: file)
        let imports = NSMenu(title: L10n.text(.importMenu))
        for encoding in TextImportEncoding.allCases {
            let item = imports.addItem(withTitle: encoding.rawValue + "…", action: #selector(importText(_:)), keyEquivalent: "")
            item.target = self
            item.representedObject = encoding.rawValue
        }
        addMenu(imports.title, menu: imports, to: file)
        addAction(L10n.text(.recoverDrafts), #selector(recoverDrafts), "", to: file)
        file.addItem(.separator())
        addAction(L10n.text(.save), #selector(saveDocument), "s", to: file)
        addAction(L10n.text(.cancelSave), #selector(cancelSave), "", to: file)
        addAction(L10n.text(.saveAs), #selector(saveDocumentAs), "s", modifiers: [.command, .shift], to: file)
        addAction(L10n.text(.exportCopy), #selector(exportCopy), "", to: file)
        addAction(L10n.text(.reloadFromDisk), #selector(reloadDocument), "r", to: file)
        file.addItem(.separator())
        addAction(L10n.text(.closeTab), #selector(closeSelectedTab), "w", to: file)
        addMenu(L10n.text(.fileMenu), menu: file, to: bar)

        let edit = NSMenu(title: L10n.text(.editMenu))
        edit.addItem(withTitle: L10n.text(.undo), action: #selector(DocumentPresentationView.undo(_:)), keyEquivalent: "z")
        let redo = edit.addItem(withTitle: L10n.text(.redo), action: #selector(DocumentPresentationView.redo(_:)), keyEquivalent: "z")
        redo.keyEquivalentModifierMask = [.command, .shift]
        edit.addItem(.separator())
        edit.addItem(withTitle: L10n.text(.cut), action: #selector(NSText.cut(_:)), keyEquivalent: "x")
        edit.addItem(withTitle: L10n.text(.copy), action: #selector(NSText.copy(_:)), keyEquivalent: "c")
        edit.addItem(withTitle: L10n.text(.paste), action: #selector(NSText.paste(_:)), keyEquivalent: "v")
        edit.addItem(withTitle: L10n.text(.selectAll), action: #selector(NSText.selectAll(_:)), keyEquivalent: "a")
        edit.addItem(.separator())
        addFindAction(.find, .showFindInterface, "f", to: edit)
        addFindAction(.replace, .showReplaceInterface, "f", modifiers: [.command, .option], to: edit)
        addFindAction(.findNext, .nextMatch, "g", to: edit)
        addFindAction(.findPrevious, .previousMatch, "g", modifiers: [.command, .shift], to: edit)
        addFindAction(.useSelectionForFind, .setSearchString, "e", to: edit)
        addAction(L10n.text(.goToLine), #selector(goToLine), "l", to: edit)
        addMenu(L10n.text(.language), menu: languageMenu(), to: edit)
        let newlines = NSMenu(title: L10n.text(.convertLineEndings))
        for (index, target) in NewlineConversion.Target.allCases.enumerated() {
            let item = newlines.addItem(withTitle: target.rawValue, action: #selector(convertLineEndings(_:)), keyEquivalent: "")
            item.target = self
            item.tag = index
        }
        addMenu(L10n.text(.convertLineEndings), menu: newlines, to: edit)
        edit.addItem(.separator())
        addAction(L10n.text(.indent), #selector(indentLines), "]", to: edit)
        addAction(L10n.text(.unindent), #selector(unindentLines), "[", to: edit)
        addAction(L10n.text(.toggleLineComment), #selector(toggleLineComment), "/", to: edit)
        addMenu(L10n.text(.editMenu), menu: edit, to: bar)
        folding.install(in: zoom.menu)
        addMenu(zoom.menu.title, menu: zoom.menu, to: bar)

        documents.canNavigate = { [weak self] in
            guard let self, let window, !terminationPending else { return false }
            return window.attachedSheet == nil && NSApp.modalWindow == nil
        }
        addMenu(documents.menu.title, menu: documents.menu, to: bar)
        NSApp.mainMenu = bar
    }

    private func addMenu(_ title: String, menu: NSMenu, to bar: NSMenu) {
        let item = NSMenuItem(title: title, action: nil, keyEquivalent: "")
        item.submenu = menu
        bar.addItem(item)
    }

    private func addAction(_ title: String, _ action: Selector, _ key: String,
                           modifiers: NSEvent.ModifierFlags = [.command], to menu: NSMenu) {
        let item = menu.addItem(withTitle: title, action: action, keyEquivalent: key)
        item.target = self
        item.keyEquivalentModifierMask = modifiers
    }

    private func addFindAction(_ title: L10n.Key, _ action: NSTextFinder.Action, _ key: String,
                               modifiers: NSEvent.ModifierFlags = [.command], to menu: NSMenu) {
        let item = menu.addItem(withTitle: L10n.text(title),
                                action: #selector(performTextFinderAction(_:)), keyEquivalent: key)
        item.target = self
        item.tag = action.rawValue
        item.keyEquivalentModifierMask = modifiers
    }

    @objc func findSource() {
        let item = NSMenuItem()
        item.tag = NSTextFinder.Action.showFindInterface.rawValue
        performTextFinderAction(item)
    }

    @objc private func performTextFinderAction(_ sender: NSMenuItem) {
        // The find bar's field can be first responder. Always search this tab's
        // document, rather than a field editor or another session's text view.
        current?.presentation?.performFind(sender)
    }

    func validateUserInterfaceItem(_ item: NSValidatedUserInterfaceItem) -> Bool {
        guard !terminationPending, window?.attachedSheet == nil else { return false }
        if item.action == #selector(recoverDrafts) { return !recoveryOperationPending }
        if item.action == #selector(convertLineEndings(_:)) {
            guard let session = current, !session.isReadOnly, !session.lineEditPending,
                  !session.textView.hasMarkedText(), window.firstResponder === session.textView else { return false }
            if let menuItem = item as? NSMenuItem, NewlineConversion.Target.allCases.indices.contains(menuItem.tag) {
                menuItem.state = session.lineRuler.currentIndex?.newlineStyle.rawValue == NewlineConversion.Target.allCases[menuItem.tag].rawValue ? .on : .off
            }
            return true
        }
        if item.action == #selector(saveDocument) {
            return !quitAfterSave && current?.saveRequest?.isCancelling != true &&
                (current.map(DocumentOperations.canCapture) ?? false)
        }
        if item.action == #selector(cancelSave) { return current?.saveRequest?.isCancelling == false }
        if [#selector(saveDocumentAs), #selector(exportCopy)].contains(item.action) {
            return current.map(DocumentOperations.isReady) ?? false
        }
        if item.action == #selector(reloadDocument) {
            guard let session = current, session.documentURL != nil, session.reloadRequest == nil else { return false }
            return session.isReadOnly || DocumentOperations.isReady(session)
        }
        if current?.isReadOnly == true,
           [#selector(goToLine), #selector(changeLanguage(_:)),
            #selector(indentLines), #selector(unindentLines), #selector(toggleLineComment)].contains(item.action) {
            return false
        }
        if [#selector(indentLines), #selector(unindentLines), #selector(toggleLineComment)].contains(item.action) {
            guard let session = current, !session.lineEditPending, !session.textView.hasMarkedText(),
                  window.firstResponder === session.textView else { return false }
            return item.action != #selector(toggleLineComment) || session.lineCommentPrefix != nil
        }
        if item.action == #selector(goToLine) {
            return current?.lineRuler.currentIndex != nil && current?.textView.hasMarkedText() == false
        }
        if item.action == #selector(changeLanguage(_:)), let item = item as? NSMenuItem {
            let chosen = current?.languageOverride.flatMap { SyntaxLanguage.allCases.firstIndex(of: $0) } ?? -1
            item.state = item.tag == chosen ? .on : .off
            return current?.textView.hasMarkedText() == false
        }
        if item.action == #selector(performTextFinderAction(_:)) {
            guard let action = NSTextFinder.Action(rawValue: item.tag) else { return false }
            return current?.presentation?.findTarget(for: action)?.validateUserInterfaceItem(item) ?? false
        }
        return true
    }

    private func createWindow() {
        window = FolivynWindow(contentRect: NSRect(x: 0, y: 0, width: 980, height: 680),
                          styleMask: [.titled, .closable, .miniaturizable, .resizable],
                          backing: .buffered, defer: false)
        window.title = L10n.appName
        window.minSize = NSSize(width: 600, height: 380)
        window.delegate = self
        window.onOpenURLs = { [weak self] in self?.opening.enqueue($0) }
        window.canOpenDroppedFiles = { [weak self] in self?.current?.textView.hasMarkedText() != true }
        window.isReleasedWhenClosed = false
        window.center()
        documents.didSelect = { [weak self] in self?.didSelectDocument() }
        content = EditorWindowContent(documents: documents, target: self)
        window.contentView = content
    }

    private func addSession(_ session: EditorSession, select: Bool = true, isLaunchTab: Bool = false) {
        session.rejectedLongLine = { [weak self, weak session] in
            // Leave the native edit/undo transaction before showing an alert.
            DispatchQueue.main.async {
                guard let self, let session, session === self.current, self.window.attachedSheet == nil,
                      NSApp.modalWindow == nil else { return }
                self.showMessage(L10n.text(.longLineTitle), L10n.text(.longLineRejected))
            }
        }
        session.changed = { [weak self, weak session] change in
            guard let session else { return }
            self?.refresh(session, change: change)
        }
        session.selectionChanged = { [weak self, weak session] in
            guard let self, let session, session === current else { return }
            content.status.updatePosition(for: session)
        }
        session.startFileObservation()
        documents.add(session, select: select, isLaunchTab: isLaunchTab)
        guard select else {
            session.presentation?.hidePreview()
            refresh(session)
            return
        }
        refresh()
        window.makeFirstResponder(session.presentation?.preferredResponder)
    }

    private func didSelectDocument() {
        opening.keepCurrentFocus()
        let selected = current
        for session in sessions where session !== selected {
            session.reloadRequest?.cancel()
            session.presentation?.hidePreview()
        }
        selected?.presentation?.showPreviewIfNeeded()
        refresh()
        if let session = current { window?.makeFirstResponder(session.presentation?.preferredResponder) }
    }

    private func refresh(_ changedSession: EditorSession? = nil, change: EditorSession.Change = .presentation) {
        guard let session = changedSession ?? current else { return }
        // This result never survives the synchronous update. Save, close,
        // reload and the eventual draft capture still check live storage.
        let dirty = session.dirty
        if change == .workingCopy, !session.isReadOnly {
            if session.saveRequest != nil || dirty { recovery?.schedule(documentID: session.id) }
            else { recovery?.clear(documentID: session.id) }
        }
        content.refresh(session, in: documents,
                        recoveryUnavailable: recoveryGeneralIssue || recoveryIssues.contains(session.id), dirty: dirty)
    }

    @objc func newDocument() {
        guard window.attachedSheet == nil else { return }
        addSession(EditorSession())
    }
    func languageMenu() -> NSMenu {
        let languages = NSMenu(title: L10n.text(.language))
        let automatic = languages.addItem(withTitle: L10n.text(.automaticLanguage), action: #selector(changeLanguage(_:)), keyEquivalent: "")
        automatic.target = self
        automatic.tag = -1
        languages.addItem(.separator())
        for (index, language) in SyntaxLanguage.allCases.enumerated() {
            let item = languages.addItem(withTitle: language.displayName, action: #selector(changeLanguage(_:)), keyEquivalent: "")
            item.target = self
            item.tag = index
        }
        return languages
    }

    @objc private func changeLanguage(_ sender: NSMenuItem) {
        guard let session = current, !session.isReadOnly, window.attachedSheet == nil, !session.textView.hasMarkedText() else { return }
        session.languageOverride = SyntaxLanguage.allCases.indices.contains(sender.tag) ? SyntaxLanguage.allCases[sender.tag] : nil
    }

    @objc private func indentLines() { applyLineOperation(.indent(unit: "    "), name: .indent) }
    @objc private func convertLineEndings(_ sender: NSMenuItem) {
        guard let session = current, NewlineConversion.Target.allCases.indices.contains(sender.tag),
              window.attachedSheet == nil, window.firstResponder === session.textView else { return }
        let target = NewlineConversion.Target.allCases[sender.tag]
        Task { @MainActor [weak self, weak session] in
            guard let self, let session else { return }
            _ = await session.applyNewlineConversion(target,
                actionName: L10n.format(.convertLineEndingsTo, target.rawValue),
                isEligible: { [weak self, weak session] in
                    guard let self, let session else { return false }
                    return !terminationPending && current === session && window.firstResponder === session.textView
                }, onError: { [weak self] _ in
                    self?.showMessage(L10n.text(.operationFailed), L10n.text(.newlineConversionLimit))
                })
        }
    }
    @objc private func unindentLines() { applyLineOperation(.unindent(spaceWidth: 4), name: .unindent) }
    @objc private func toggleLineComment() {
        guard let prefix = current?.lineCommentPrefix else { return }
        applyLineOperation(.toggleLineComment(prefix: prefix), name: .toggleLineComment)
    }
    private func applyLineOperation(_ operation: TextEditingOperations.Operation, name: L10n.Key) {
        guard window.attachedSheet == nil, let session = current,
              window.firstResponder === session.textView else { return }
        Task { @MainActor [weak self, weak session] in
            guard let session else { return }
            do {
                _ = try await session.applyLineOperation(operation, actionName: L10n.text(name), isEligible: { [weak self, weak session] in
                    guard let self, let session else { return false }
                    return self.current === session && self.window.attachedSheet == nil && NSApp.modalWindow == nil &&
                        self.window.firstResponder === session.textView
                })
            } catch is CancellationError { }
            catch {
                guard let self, self.current === session, self.window.attachedSheet == nil, NSApp.modalWindow == nil else { return }
                self.showMessage(L10n.text(name), L10n.text(.lineOperationLimit))
            }
        }
    }

    @objc func goToLine() {
        guard let session = current, !session.isReadOnly, window.attachedSheet == nil, !session.textView.hasMarkedText(),
              let index = session.lineRuler.currentIndex else { return }
        let revision = session.revision
        let alert = NSAlert()
        alert.messageText = L10n.text(.goToLine)
        alert.informativeText = L10n.format(.lineRange, index.lineCount)
        let input = NSTextField(frame: NSRect(x: 0, y: 0, width: 260, height: 24))
        input.stringValue = String(index.lineNumber(atUTF16Offset: session.textView.selectedRange().location) ?? 1)
        input.setAccessibilityLabel(L10n.text(.lineNumber))
        alert.accessoryView = input
        alert.addButton(withTitle: L10n.text(.go))
        alert.addButton(withTitle: L10n.text(.cancel))
        alert.window.initialFirstResponder = input
        guard alert.runModal() == .alertFirstButtonReturn else { return }
        guard session.revision == revision, let line = Int(input.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)),
              session.goToLine(line) else {
            showMessage(L10n.text(.goToLine), L10n.format(.lineRange, index.lineCount))
            return
        }
    }
    @objc func changeViewMode(_ sender: NSSegmentedControl) {
        _ = current?.presentation?.setShowsStructure(sender.selectedSegment == 1)
        refresh()
    }
    @objc func openRecentFromWelcome(_ sender: NSButton) {
        guard documents.canNavigate(), let current, documents.isEmptyLaunchTab(current),
              !content.hint.isHidden, sender === content.hint.recentButton else { return }
        recentFiles.menu.popUp(positioning: nil, at: NSPoint(x: 0, y: -4), in: sender)
    }

    @objc func openDocument() {
        guard window.attachedSheet == nil else { return }
        let panel = NSOpenPanel()
        panel.allowsMultipleSelection = true
        panel.canChooseDirectories = false
        panel.message = L10n.format(.openMessage, DocumentFile.maximumReadBytes / 1_024 / 1_024)
        if panel.runModal() == .OK { opening.enqueue(panel.urls) }
    }

    @objc private func importText(_ sender: NSMenuItem) {
        guard window.attachedSheet == nil, NSApp.modalWindow == nil,
              let name = sender.representedObject as? String, let encoding = TextImportEncoding(rawValue: name) else { return }
        let panel = NSOpenPanel()
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = false
        panel.message = L10n.format(.importMessage, name)
        panel.prompt = L10n.text(.importPrompt)
        if panel.runModal() == .OK, let url = panel.url { opening.enqueue([url], importingAs: encoding) }
    }

    private func configureOpening() {
        opening.current = { [weak self] in self?.current }
        opening.canPresent = { [weak self] in
            guard let self else { return false }
            return !terminationPending && !recoveryOperationPending &&
                window.attachedSheet == nil && NSApp.modalWindow == nil
        }
        opening.canSelect = { [weak self] in
            (self?.window.firstResponder as? NSTextView)?.isFieldEditor != true
        }
        opening.progressChanged = { [weak self] in
            guard let self else { return }
            content.showOpening(opening.reading)
        }
        opening.showFailure = { [weak self] in self?.showError($0) }
        opening.showExisting = { [weak self] url, select in
            guard let self, let existing = DocumentOperations.owner(of: url, among: sessions) else { return false }
            if select { tabs.selectTabViewItem(existing.item) }
            recentFiles.noteSuccessfulOpen(url)
            return true
        }
        opening.showNew = { [weak self] loaded, select in
            guard let self else { return }
            let session = loaded.makeSession()
            addSession(session, select: select)
            if session.importEncoding == nil { recentFiles.noteSuccessfulOpen(loaded.url) }
            else { session.changed?(.workingCopy) }
        }
    }

    @objc func saveDocument() {
        guard let session = current, !quitAfterSave, !terminationPending,
              window.attachedSheet == nil, NSApp.modalWindow == nil else { return }
        guard session.file != nil else { _ = save(session, saveAs: false); return }
        DocumentSave.submit(session, among: sessions, finished: { [weak self, weak session] in
            if let url = session?.documentURL { self?.recentFiles.noteSuccessfulOpen(url) }
        }) { [weak self, weak session] error in
            guard let self, let session else { return }
            presentWriteError(error, for: session)
        }
    }

    @objc private func cancelSave() { current?.saveRequest?.cancel() }

    private func presentWriteError(_ error: Error, for session: EditorSession) {
        guard !terminationPending, !mayTerminate, sessions.contains(where: { $0 === session }) else { return }
        if window.attachedSheet != nil || NSApp.modalWindow != nil {
            Task { @MainActor [weak self, weak session] in
                try? await Task.sleep(for: .milliseconds(150))
                if let session { self?.presentWriteError(error, for: session) }
            }
            return
        }
        if current !== session {
            showMessage(documents.title(for: session), error.localizedDescription)
        } else if case DocumentFileError.externalConflict = error {
            if offerSaveAs() { _ = save(session, saveAs: true) }
        } else if case DocumentFileError.tooLarge = error {
            offerExport(session, encoding: session.saveEncoding)
        } else { showError(error) }
    }

    private func offerSaveAs() -> Bool {
        let alert = NSAlert()
        alert.messageText = L10n.text(.conflictTitle)
        alert.informativeText = L10n.text(.conflictMessage)
        alert.addButton(withTitle: L10n.text(.cancel))
        alert.addButton(withTitle: L10n.text(.saveAs))
        return alert.runModal() == .alertSecondButtonReturn
    }
    @objc private func saveDocumentAs() { if let session = current { _ = save(session, saveAs: true) } }
    @objc private func exportCopy() {
        guard let session = current else { return }
        export(session, encoding: session.saveEncoding)
    }

    private func export(_ session: EditorSession, encoding: TextFileEncoding) {
        guard window.attachedSheet == nil, DocumentOperations.isReady(session) else { return }
        do {
            guard let choice = try DocumentSavePanel.choose(for: session, purpose: .export, encoding: encoding) else { return }
            let export = try DocumentOperations.prepareExport(choice, for: session, among: sessions)
            ExportController(window: window).run(export)
        } catch DocumentOperationError.busy {
            return
        } catch is DocumentOperationError, DocumentFileError.externalConflict {
            showMessage(L10n.text(.copyLocationTitle), L10n.text(.exportNewName))
        } catch { showError(error) }
    }

    private func offerExport(_ session: EditorSession, encoding: TextFileEncoding) {
        let alert = NSAlert()
        alert.messageText = L10n.format(.exportOverLimit, DocumentFile.maximumReadBytes / 1_024 / 1_024)
        alert.informativeText = L10n.text(.exportOverLimitMessage)
        alert.addButton(withTitle: L10n.text(.cancel))
        alert.addButton(withTitle: L10n.text(.exportCopy))
        if alert.runModal() == .alertSecondButtonReturn { export(session, encoding: encoding) }
    }

    private func save(_ session: EditorSession, saveAs: Bool) -> Bool {
        guard window.attachedSheet == nil, DocumentOperations.isReady(session) else { return false }
        var showPanel = saveAs || session.file == nil
        var encoding = session.saveEncoding
        while true {
            do {
                let request: SaveRequest
                if !showPanel, let file = session.file {
                    request = SaveRequest(url: file.url, encoding: encoding, expectedSnapshot: file.diskSnapshot)
                } else {
                    guard let choice = try DocumentSavePanel.choose(for: session, purpose: .save, encoding: encoding) else {
                        return false
                    }
                    request = choice
                    encoding = choice.encoding
                }
                let saved = try DocumentOperations.save(request, for: session, among: sessions)
                recentFiles.noteSuccessfulOpen(saved.url)
                if showPanel { window.makeFirstResponder(session.presentation?.preferredResponder) }
                return true
            } catch DocumentFileError.externalConflict {
                guard offerSaveAs() else { return false }
                showPanel = true
            } catch DocumentOperationError.originalDestination {
                showMessage(L10n.text(.copyLocationTitle), L10n.text(.draftNewFile))
                return false
            } catch DocumentOperationError.openDestination(let name) {
                showMessage(L10n.text(.alreadyOpenTitle), L10n.format(.alreadyOpenMessage, FileDisplay.singleLine(name)))
                return false
            } catch DocumentOperationError.busy {
                return false
            } catch DocumentFileError.tooLarge {
                offerExport(session, encoding: encoding)
                // Even a successful export must cancel any pending close or quit.
                return false
            } catch { showError(error); return false }
        }
    }

    @objc func reloadDocument() {
        guard window.attachedSheet == nil else { return }
        if current?.isReadOnly == true { current?.presentation?.reloadPreview(); return }
        guard let session = current, let request = DocumentReload(session) else { return }
        if session.dirty {
            let alert = NSAlert()
            alert.messageText = L10n.format(.reloadTitle, documents.title(for: session))
            alert.informativeText = L10n.text(.reloadMessage)
            alert.addButton(withTitle: L10n.text(.cancel))
            alert.addButton(withTitle: L10n.text(.discardAndReload))
            alert.addButton(withTitle: L10n.text(.saveCopyAndReload))
            switch alert.runModal() {
            case .alertSecondButtonReturn: break
            case .alertThirdButtonReturn:
                var encoding = session.saveEncoding
                do {
                    guard let copy = try DocumentSavePanel.choose(for: session, purpose: .reloadCopy,
                                                                  encoding: session.saveEncoding) else { return }
                    encoding = copy.encoding
                    try DocumentOperations.save(copy, for: session, among: sessions, copy: true)
                } catch DocumentFileError.tooLarge {
                    offerExport(session, encoding: encoding)
                    return
                } catch is DocumentOperationError {
                    showMessage(L10n.text(.copyLocationTitle), L10n.text(.copyLocationMessage))
                    return
                } catch { showError(error); return }
            default: return
            }
        }
        request.start(isEligible: { [weak self, weak session] in
            guard let self, let session else { return false }
            return current === session && !terminationPending && !mayTerminate &&
                window.attachedSheet == nil && NSApp.modalWindow == nil
        }) { [weak self] outcome in
            guard let self else { return }
            switch outcome {
            case .applied: break
            case .needsPreview: showMessage(L10n.text(.readOnlyPreview), L10n.text(.reloadRequiresPreview))
            case .failed(let error): showError(error)
            }
        }
    }

    private func checkDiskChanges() {
        for session in sessions { session.fileObservation?.checkNow() }
    }

    private func setUpRecovery() {
        do {
            // An explicit test directory isolates process-kill acceptance runs
            // from the user's real drafts. The store applies the same safety checks.
            let directory: URL
            if let path = ProcessInfo.processInfo.environment["FOLIVYN_RECOVERY_DIRECTORY"] {
                directory = URL(fileURLWithPath: path, isDirectory: true)
            } else {
                directory = try FileManager.default.url(for: .applicationSupportDirectory, in: .userDomainMask,
                    appropriateFor: nil, create: true).appendingPathComponent("Folivyn/Recovery", isDirectory: true)
            }
            let store = try DraftRecoveryStore(directory: directory)
            recoveryGeneralIssue = false
            recovery = DraftRecoveryCoordinator(store: store, snapshotProvider: { [weak self] id in
                self?.sessions.first { $0.id == id }?.recoveryContent
            }, onEvent: { [weak self] event in
                guard let self else { return }
                switch event {
                case .issue(let issue):
                    if let id = issue.documentID {
                        guard recoveryIssues.insert(id).inserted, id == current?.id else { return }
                    } else {
                        guard !recoveryGeneralIssue else { return }
                        recoveryGeneralIssue = true
                    }
                case .persisted(let id, _), .cleared(let id, _):
                    guard recoveryIssues.remove(id) != nil, id == current?.id else { return }
                case .closed: return
                }
                refresh()
            })
            requestRecoveryPrompt(manual: false)
        } catch {
            recoveryGeneralIssue = true
            refresh()
            showMessage(L10n.text(.recoveryTitle), L10n.text(.recoveryUnavailableMessage))
        }
    }

    @objc private func recoverDrafts() {
        if recovery == nil { setUpRecovery() }
        else { requestRecoveryPrompt(manual: true) }
    }

    private func requestRecoveryPrompt(manual: Bool) {
        guard let recovery, !terminationPending, !recoveryOperationPending, window.attachedSheet == nil else { return }
        recoveryOperationPending = true
        Task { @MainActor [weak self] in
            guard let self else { return }
            defer { recoveryOperationPending = false }
            do {
                let scan = try await recovery.scan()
                guard !terminationPending, window.attachedSheet == nil, NSApp.modalWindow == nil else { return }
                if scan.drafts.isEmpty && scan.issues.isEmpty {
                    if manual { showMessage(L10n.text(.recoveryTitle), L10n.text(.recoveryNone)) }
                    return
                }
                switch RecoveryPrompt.present(drafts: scan.drafts, issueCount: scan.issues.count, strings: RecoveryStrings.make()) {
                case .later: break
                case .restoreAll:
                    var focus: DocumentOpenQueue.Focus? = .init(current)
                    for draft in scan.drafts {
                        if TextLayoutBudget.layout(for: draft.snapshot.text) == .preview {
                            await offerLongDraftExport(draft.snapshot)
                            continue
                        }
                        let unused = !sessions.contains { $0.id == draft.snapshot.documentID }
                        let claimed = try await recovery.claim(draft, as: UUID(), canReuseID: unused)
                        let session = EditorSession(recovered: claimed.snapshot)
                        let select = focus?.allowsSelection(current) == true && opening.canSelect()
                        addSession(session, select: select)
                        focus = select ? .init(current) : nil
                    }
                case .discardRecoveredDrafts:
                    for draft in scan.drafts { try await recovery.discardRecovered(draft.reference) }
                }
            } catch {
                recoveryGeneralIssue = true
                refresh()
                showMessage(L10n.text(.recoveryTitle), L10n.text(.recoveryUnavailableMessage))
            }
        }
    }

    private func offerLongDraftExport(_ draft: DraftRecoverySnapshot) async {
        let panel = NSSavePanel()
        panel.title = L10n.text(.longLineTitle)
        panel.message = L10n.text(.longLineDraft)
        panel.prompt = L10n.text(.exportPrompt)
        panel.nameFieldStringValue = DocumentSavePanel.copyName(
            draft.originPath.map { URL(fileURLWithPath: $0, isDirectory: false).lastPathComponent } ?? DocumentSavePanel.untitledName)
        guard panel.runModal() == .OK, let url = panel.url else { return }
        guard let export = try? DocumentOperations.prepareExport(draft, to: url, among: sessions) else {
            showMessage(L10n.text(.copyLocationTitle), L10n.text(.exportNewName))
            return
        }
        await ExportController(window: window).run(export, successMessage: L10n.text(.longLineExported)).value
    }

    private func confirmClose(_ session: EditorSession) -> Bool {
        guard session.dirty else { return true }
        tabs.selectTabViewItem(session.item)
        let alert = NSAlert()
        alert.messageText = L10n.format(.closeTitle, documents.title(for: session))
        alert.informativeText = L10n.text(.closeMessage)
        alert.addButton(withTitle: L10n.text(.save))
        alert.addButton(withTitle: L10n.text(.cancel))
        alert.addButton(withTitle: L10n.text(.dontSave))
        switch alert.runModal() {
        case .alertFirstButtonReturn: return save(session, saveAs: false)
        case .alertThirdButtonReturn: return true
        default: return false
        }
    }

    private func confirmCloseAll() -> Bool {
        for session in sessions { if !confirmClose(session) { return false } }
        return true
    }

    @objc private func closeSelectedTab() {
        if let session = current { closeTab(id: session.id) }
    }

    func closeTab(id: UUID) {
        guard window.attachedSheet == nil, !quitAfterSave, !terminationPending else { return }
        guard documents.canNavigate(), let session = sessions.first(where: { $0.id == id }) else { return }
        if sessions.count == 1 { window.performClose(nil); return }
        if let pending = session.saveRequest {
            guard closingAfterSave.insert(session.id).inserted else { return }
            Task { @MainActor [weak self] in
                guard let self else { return }
                let finished = await pending.finish()
                closingAfterSave.remove(session.id)
                if finished, NSApp.modalWindow == nil { closeTab(id: id) }
            }
            return
        }
        guard !closingAfterSave.contains(session.id) else { return }
        guard confirmClose(session) else { return }
        recovery?.clear(documentID: session.id)
        documents.remove(session)
        refresh()
    }
    @objc private func showAbout() {
        showMessage(L10n.appName, L10n.format(.aboutMessage, DocumentFile.maximumReadBytes / 1_024 / 1_024))
    }
    private func showError(_ error: Error) { showMessage(L10n.text(.operationFailed), error.localizedDescription) }
    private func showMessage(_ title: String, _ message: String) {
        let alert = NSAlert()
        alert.messageText = title
        alert.informativeText = message
        alert.addButton(withTitle: L10n.text(.ok))
        alert.runModal()
    }
}
