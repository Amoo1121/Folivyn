import AppKit
import EditorCore
import EditorUI
import XCTest
@testable import EditorApp

final class EditorWindowContentTests: XCTestCase {
    @MainActor
    func testLaunchHintPassesThroughClicksAndLeavesAsSoonAsCompositionStarts() async throws {
        try withWindow { window, tabs, content, _ in
            let blank = EditorSession()
            tabs.add(blank, isLaunchTab: true)
            content.refresh(blank, in: tabs, recoveryUnavailable: false)
            window.makeFirstResponder(blank.textView)
            content.layoutSubtreeIfNeeded()
            let hint = content.hint
            XCTAssertFalse(hint.isHidden)
            let button = hint.openButton
            let click = button.convert(NSPoint(x: button.bounds.midX, y: button.bounds.midY), to: content)
            XCTAssertTrue(hint.hitTest(click) === button)
            let recent = hint.recentButton
            let center = recent.convert(NSPoint(x: recent.bounds.midX, y: recent.bounds.midY), to: content)
            XCTAssertTrue(hint.hitTest(center) === recent)
            XCTAssertEqual(recent.action, #selector(EditorApplication.openRecentFromWelcome(_:)))
            XCTAssertTrue(content.bounds.contains(center))
            XCTAssertEqual(recent.title, L10n.text(.openRecent))
            XCTAssertEqual(recent.accessibilityLabel(), L10n.text(.openRecent))
            XCTAssertNil(hint.hitTest(NSPoint(x: click.x, y: click.y + 60)))
            XCTAssertTrue(window.firstResponder === blank.textView)
            XCTAssertEqual(button.action, #selector(EditorApplication.openDocument))
            blank.textView.setMarkedText("ni", selectedRange: NSRange(location: 2, length: 0),
                                         replacementRange: NSRange(location: NSNotFound, length: 0))
            XCTAssertTrue(blank.textView.hasMarkedText())
            XCTAssertTrue(hint.isHidden)
            XCTAssertNil(hint.hitTest(center))
            XCTAssertFalse(tabs.isEmptyLaunchTab(blank))
            blank.textView.insertText("你", replacementRange: NSRange(location: NSNotFound, length: 0))
            XCTAssertEqual(blank.textView.string, "你")
            XCTAssertTrue(blank.dirty)
            XCTAssertTrue(hint.isHidden)
            blank.undoStack.undo()
            content.refresh(blank, in: tabs, recoveryUnavailable: false)
            XCTAssertTrue(hint.isHidden)
        }
    }

    @MainActor
    func testHintNeverCoversASavedEmptyFileOrAnExplicitNewTab() async throws {
        try withWindow { _, tabs, content, folder in
            let launch = EditorSession()
            tabs.add(launch, isLaunchTab: true)
            content.refresh(launch, in: tabs, recoveryUnavailable: false)
            XCTAssertFalse(content.hint.isHidden)
            let saved = try DocumentFile.save("", to: folder.appendingPathComponent("empty.py"), encoding: .utf8)
            let file = EditorSession(file: saved)
            tabs.add(file)
            content.refresh(file, in: tabs, recoveryUnavailable: false)
            XCTAssertEqual(tabs.sessions.count, 1)
            XCTAssertTrue(content.hint.isHidden)
            let next = EditorSession()
            tabs.add(next)
            content.refresh(next, in: tabs, recoveryUnavailable: false)
            XCTAssertTrue(content.hint.isHidden)
        }
    }

    func testCaretUsesGraphemesAcrossCRLFAndBoundsWorkForLargeSelections() throws {
        let line = "👩🏽‍💻e\u{301}文件"
        let source = "文\r\n" + line + "\n" + String(repeating: "🙂", count: 3_000)
        let index = try TextLineIndex.build(source)
        func point(_ range: NSRange) -> CaretLocation? {
            CaretLocation(source: source as NSString, index: index, range: range)
        }
        let prefix = "文\r\n👩🏽‍💻e\u{301}".utf16.count
        let cursor = try XCTUnwrap(point(NSRange(location: prefix, length: 2)))
        XCTAssertEqual(cursor.line, 2)
        XCTAssertEqual(cursor.column, 3)
        XCTAssertEqual(cursor.selection, 2)
        XCTAssertFalse(cursor.usesUTF16)
        let end = try XCTUnwrap(point(NSRange(location: index.utf16Count, length: 0)))
        XCTAssertTrue(end.usesUTF16)
        XCTAssertTrue(end.label.contains("UTF-16"))
        XCTAssertEqual(end.column, 6_001)
        let all = try XCTUnwrap(point(NSRange(location: 0, length: index.utf16Count)))
        XCTAssertTrue(all.usesUTF16)
        XCTAssertEqual(all.selection, index.utf16Count)
        XCTAssertNil(point(NSRange(location: NSNotFound, length: 0)))
        XCTAssertNil(point(NSRange(location: index.utf16Count, length: 1)))
        XCTAssertNil(CaretLocation(source: "different", index: index, range: NSRange(location: 0, length: 0)))
    }

    @MainActor
    func testStatusPrioritizesSafetyAtMinimumWidthAndClearsThePreviousURL() async throws {
        try withWindow { _, tabs, content, folder in
            let url = folder.appendingPathComponent(String(repeating: "long-file-name", count: 12) + ".py")
            let session = EditorSession(file: try DocumentFile.save("a\nb\n", to: url, encoding: .utf8))
            tabs.add(session)
            let bar = content.status
            content.refresh(session, in: tabs, recoveryUnavailable: false)
            content.layoutSubtreeIfNeeded()
            XCTAssertFalse(bar.location.isHidden)
            XCTAssertTrue(bar.location.toolTip?.contains(url.path) == true)
            XCTAssertLessThanOrEqual(bar.location.frame.maxX, bar.encoding.frame.minX)
            XCTAssertFalse(bar.encoding.isHidden)
            XCTAssertGreaterThanOrEqual(bar.encoding.frame.width, bar.encoding.attributedStringValue.size().width + 4)
            session.diskChanged = true
            content.refresh(session, in: tabs, recoveryUnavailable: true)
            content.layoutSubtreeIfNeeded()
            XCTAssertFalse(bar.message.isHidden)
            XCTAssertTrue(bar.message.stringValue.contains(L10n.text(.diskChanged)))
            XCTAssertTrue(bar.message.stringValue.contains(L10n.text(.recoveryUnavailable)))
            for view in bar.subviews where !view.isHidden && view !== bar.message {
                XCTAssertFalse(bar.message.frame.intersects(view.frame))
            }
            let blank = EditorSession()
            tabs.add(blank)
            content.refresh(blank, in: tabs, recoveryUnavailable: false)
            content.layoutSubtreeIfNeeded()
            XCTAssertTrue(bar.location.isHidden)
            XCTAssertNil(bar.location.toolTip)
            XCTAssertEqual(bar.message.stringValue, L10n.text(.newDocument))
            XCTAssertFalse(bar.stringValue.contains(url.path))
        }
    }

    @MainActor
    func testStatusClearsStalePositionsAndSelectionCallbacksOnDetach() async throws {
        _ = NSApplication.shared
        let session = EditorSession()
        let target = EditorApplication()
        let bar = EditorStatusBar(target: target)
        session.selectionChanged = { [weak session] in
            if let session { bar.updatePosition(for: session) }
        }
        session.textView.insertText("first\r\n你好", replacementRange: NSRange(location: 0, length: 0))
        for _ in 0..<150 where session.lineRuler.displayedRevision != session.revision {
            try await Task.sleep(for: .milliseconds(10))
        }
        session.textView.setSelectedRange(NSRange(location: 8, length: 0))
        XCTAssertEqual(bar.position.title, L10n.format(.caretPosition, 2, 2))
        session.lineRuler.invalidate()
        bar.updatePosition(for: session)
        XCTAssertTrue(bar.position.title.isEmpty)
        session.detach()
        XCTAssertNil(session.selectionChanged)
    }

    @MainActor
    private func withWindow(_ body: (NSWindow, DocumentTabs, EditorWindowContent, URL) throws -> Void) throws {
        _ = NSApplication.shared
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: false)
        let target = EditorApplication()
        let documents = DocumentTabs()
        let content = EditorWindowContent(documents: documents, target: target)
        let window = FolivynWindow(contentRect: NSRect(x: 0, y: 0, width: 600, height: 380),
                                   styleMask: [.titled, .resizable], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = content
        defer {
            documents.sessions.forEach(documents.remove)
            window.close()
            try? FileManager.default.removeItem(at: folder)
        }
        try withExtendedLifetime(target) { try body(window, documents, content, folder) }
    }

    @MainActor
    func testInactiveDocumentTracksItsReadingPositionAcrossWidthChangesButNotANewSelection() async throws {
        try withWindow { window, tabs, content, folder in
            let input = String(repeating: "A sentence across the width of the editor. ", count: 500)
            let file = try DocumentFile.save(input, to: folder.appendingPathComponent("article.txt"), encoding: .utf8)
            let session = EditorSession(file: file)
            let other = EditorSession()
            tabs.add(session)
            tabs.add(other, select: false)
            let view = session.textView
            @MainActor func layout() {
                content.refresh(session, in: tabs, recoveryUnavailable: false)
                window.layoutIfNeeded()
                content.layoutSubtreeIfNeeded()
                if let rep = view.bitmapImageRepForCachingDisplay(in: view.visibleRect) {
                    view.cacheDisplay(in: view.visibleRect, to: rep)
                }
            }
            layout()
            view.scrollRangeToVisible(NSRange(location: 13_000, length: 0))
            layout()
            let anchor = try XCTUnwrap(TextReadingPosition.offset(in: view))
            XCTAssertGreaterThan(anchor, 10_000)
            tabs.focus(other.id)
            window.setContentSize(NSSize(width: 930, height: 450))
            window.layoutIfNeeded()
            tabs.focus(session.id)
            layout()
            XCTAssertLessThan(abs(try XCTUnwrap(TextReadingPosition.offset(in: view)) - anchor), 1_200)
            XCTAssertEqual(view.selectedRange().location, 0)
            tabs.focus(other.id)
            let next = NSRange(location: 23, length: 1)
            view.setSelectedRange(next)
            view.scrollRangeToVisible(next)
            tabs.focus(session.id)
            layout()
            XCTAssertEqual(view.selectedRange(), next)
            XCTAssertEqual(TextReadingPosition.offset(in: view), next.location)
            XCTAssertFalse(session.dirty)
        }
    }

    @MainActor
    func testFourCommonFilenamesFitTheNarrowWindowBeforeUsingTheTabList() async throws {
        try withWindow { window, tabs, content, folder in
            var sessions = [EditorSession]()
            for name in ["Journal.md", "Cities.csv", "Forecast.json", "Weather.py"] {
                let file = try DocumentFile.save("", to: folder.appendingPathComponent(name), encoding: .utf8)
                let session = EditorSession(file: file)
                sessions.append(session)
                tabs.add(session)
                content.refresh(session, in: tabs, recoveryUnavailable: false)
            }
            let active = try XCTUnwrap(tabs.current)
            for width in [600, 940, 600] {
                window.setContentSize(NSSize(width: width, height: 410))
                window.layoutIfNeeded()
                content.layoutSubtreeIfNeeded()
                XCTAssertFalse(content.strip.overflows)
                XCTAssertEqual(content.strip.visibleTabs, sessions.map(\.id))
                XCTAssertEqual(content.strip.selected, active.id)
            }
            let next = EditorSession()
            tabs.add(next)
            content.refresh(next, in: tabs, recoveryUnavailable: false)
            content.layoutSubtreeIfNeeded()
            XCTAssertTrue(content.strip.overflows)
            XCTAssertTrue(content.strip.visibleTabs.contains(next.id))
            tabs.remove(next)
            tabs.focus(active.id)
            content.refresh(active, in: tabs, recoveryUnavailable: false)
            content.layoutSubtreeIfNeeded()
            XCTAssertEqual(content.strip.visibleTabs, sessions.map(\.id))
            XCTAssertFalse(content.strip.overflows)
        }
    }

    @MainActor
    func testOverflowRevealsTheChosenFileAndPreservesTheExistingSource() async throws {
        try withWindow { window, tabs, content, folder in
            var ids = [UUID]()
            for index in 1...12 {
                let file = try DocumentFile.save("let x = \(index)", to: folder.appendingPathComponent("Test-\(index).swift"),
                                                 encoding: .utf8)
                let session = EditorSession(file: file)
                tabs.add(session)
                ids.append(session.id)
                content.refresh(session, in: tabs, recoveryUnavailable: false)
            }
            content.layoutSubtreeIfNeeded()
            XCTAssertEqual(content.strip.tabCount, 12)
            XCTAssertTrue(content.strip.overflows)
            XCTAssertEqual(content.strip.selected, ids.last)
            XCTAssertTrue(content.strip.visibleTabs.contains(ids[11]))
            let first = tabs.sessions[0]
            tabs.canNavigate = { false }
            tabs.focus(first.id)
            XCTAssertEqual(tabs.current?.id, ids.last)
            tabs.canNavigate = { true }
            tabs.focus(first.id)
            first.textView.insertText("x", replacementRange: NSRange(location: 0, length: 0))
            content.refresh(first, in: tabs, recoveryUnavailable: false)
            content.layoutSubtreeIfNeeded()
            XCTAssertTrue(content.strip.visibleTabs.contains(first.id))
            XCTAssertTrue(tabs.tabs[0].dirty)
            XCTAssertTrue(window.isDocumentEdited)
            tabs.focus(ids[7])
            content.refresh(tabs.sessions[7], in: tabs, recoveryUnavailable: false)
            content.layoutSubtreeIfNeeded()
            XCTAssertTrue(content.strip.visibleTabs.contains(ids[7]))
            XCTAssertFalse(window.isDocumentEdited)
            for removed in tabs.sessions.dropFirst() { tabs.remove(removed) }
            tabs.focus(ids[7])
            content.refresh(first, in: tabs, recoveryUnavailable: false)
            content.layoutSubtreeIfNeeded()
            XCTAssertEqual(content.strip.visibleTabs, [first.id])
            XCTAssertEqual(content.strip.selected, first.id)
            XCTAssertFalse(content.strip.overflows)
            XCTAssertEqual(first.textView.string, "xlet x = 1")
            XCTAssertTrue(first.undoStack.canUndo)
        }
    }

    @MainActor
    func testSaveAsKeepsTheActiveTabVisibleWhenItsLabelGrowsInOverflow() async throws {
        try withWindow { _, tabs, content, folder in
            for _ in 0..<8 { tabs.add(EditorSession()) }
            let active = try XCTUnwrap(tabs.current)
            content.refresh(active, in: tabs, recoveryUnavailable: false)
            content.layoutSubtreeIfNeeded()
            XCTAssertTrue(content.strip.overflows)
            XCTAssertTrue(content.strip.visibleTabs.contains(active.id))

            let destination = folder.appendingPathComponent("Draft after a long evening of editing.swift")
            active.acceptSaved(try DocumentFile.save("", to: destination, encoding: .utf8))
            content.refresh(active, in: tabs, recoveryUnavailable: false)
            content.layoutSubtreeIfNeeded()
            XCTAssertTrue(content.strip.visibleTabs.contains(active.id))
            XCTAssertEqual(tabs.current?.id, active.id)
        }
    }

    @MainActor
    func testBackgroundDuplicateUpdatesTheTitleButCannotAdoptWindowState() async throws {
        try withWindow { window, tabs, content, folder in
            let file = folder.appendingPathComponent("settings.toml")
            let saved = try DocumentFile.save("name = 1\n", to: file, encoding: .utf8)
            let active = EditorSession(file: saved)
            tabs.add(active)
            active.textView.insertText("#", replacementRange: NSRange(location: 0, length: 0))
            active.diskChanged = true
            content.refresh(active, in: tabs, recoveryUnavailable: true)
            let status = content.status.stringValue
            XCTAssertTrue(status.contains(L10n.text(.recoveryUnavailable)))
            XCTAssertTrue(status.contains(L10n.text(.diskChanged)))
            XCTAssertTrue(status.contains(L10n.text(.unsaved)))
            XCTAssertEqual(content.status.toolTip, status)
            let originalTitle = window.title
            let hidden = EditorSession(readOnlyURL: folder.appendingPathComponent("other/settings.toml"))
            tabs.add(hidden, select: false)
            content.refresh(hidden, in: tabs, recoveryUnavailable: false)
            XCTAssertTrue(tabs.current === active)
            XCTAssertNotEqual(originalTitle, window.title)
            XCTAssertEqual(window.title, L10n.format(.windowTitle, tabs.title(for: active), L10n.appName))
            XCTAssertEqual(window.representedURL, saved.url)
            XCTAssertTrue(window.isDocumentEdited)
            XCTAssertTrue(content.saveButton.isEnabled)
            XCTAssertEqual(status, content.status.stringValue)
            tabs.remove(hidden)
            content.refresh(active, in: tabs, recoveryUnavailable: false)
            XCTAssertEqual(window.title, originalTitle)
            XCTAssertFalse(content.status.stringValue.contains(L10n.text(.recoveryUnavailable)))
        }
    }

    @MainActor
    func testBackgroundDiskWarningAndLocalChangesStaySeparateThroughMoveAndReload() async throws {
        try withWindow { window, tabs, content, folder in
            let file = try DocumentFile.save("one", to: folder.appendingPathComponent("notes.txt"), encoding: .utf8)
            let background = EditorSession(file: file)
            tabs.add(background)
            background.textView.insertText("local ", replacementRange: NSRange())
            content.refresh(background, in: tabs, recoveryUnavailable: false)
            let active = EditorSession()
            tabs.add(active)
            content.refresh(active, in: tabs, recoveryUnavailable: false)
            let title = window.title, summary = content.status.stringValue
            let changed = try DocumentFile.save("two", to: file.url, encoding: .utf8, expectedSnapshot: file.diskSnapshot)
            background.finishDiskChangeCheck(try XCTUnwrap(background.beginDiskChangeCheck()), result: changed.diskSnapshot)
            let prior = tabs.version
            content.refresh(background, in: tabs, recoveryUnavailable: false)
            XCTAssertGreaterThan(tabs.version, prior)
            XCTAssertEqual(window.title, title)
            XCTAssertEqual(content.status.stringValue, summary)
            XCTAssertFalse(window.isDocumentEdited)
            XCTAssertTrue(tabs.move(background.id, to: 1))
            let tab = try XCTUnwrap(tabs.tabs.last)
            XCTAssertTrue(tab.diskChanged)
            XCTAssertTrue(tab.dirty)
            XCTAssertEqual(tab.title, "notes.txt")
            XCTAssertEqual(tab.menuTitle, tabs.menu.items.last?.title)
            XCTAssertTrue(tab.menuTitle.contains(L10n.text(.changedOnDisk)))
            XCTAssertTrue(tab.accessibilityTitle.contains(L10n.text(.unsaved)))
            XCTAssertTrue(tab.accessibilityTitle.contains(L10n.text(.changedOnDisk)))
            XCTAssertEqual(tab.toolTip, file.url.path + "\n" + L10n.text(.diskChanged))
            XCTAssertEqual(background.textView.string, "local one")
            tabs.focus(background.id)
            background.reload(changed)
            content.refresh(background, in: tabs, recoveryUnavailable: false)
            XCTAssertEqual(tabs.menu.items.last?.title, "notes.txt")
            XCTAssertEqual(tabs.tabs.last?.toolTip, file.url.path)
            XCTAssertEqual(tabs.tabs.last?.diskChanged, false)
            XCTAssertFalse(window.isDocumentEdited)
            XCTAssertEqual(background.textView.string, "two")
        }
    }

    @MainActor
    func testTitleStatusAndProgressTreatControlCharactersAsTextWithoutChangingTheFileURL() async throws {
        try withWindow { window, tabs, content, folder in
            let url = folder.appendingPathComponent("前\n后\u{202E}txt.json")
            let file = try DocumentFile.save("{}", to: url, encoding: .utf8)
            let session = EditorSession(file: file)
            tabs.add(session)
            content.refresh(session, in: tabs, recoveryUnavailable: false)
            content.showOpening(url)
            for text in [window.title, session.item.label, content.status.stringValue,
                         try XCTUnwrap(session.item.toolTip), try XCTUnwrap(content.openingIndicator.toolTip)] {
                XCTAssertTrue(text.contains("前 后 txt.json"))
                XCTAssertFalse(text.contains("\n"))
                XCTAssertFalse(text.contains("\u{202E}"))
            }
            XCTAssertEqual(window.representedURL, file.url)
            XCTAssertEqual(try Data(contentsOf: url), Data("{}".utf8))
            XCTAssertFalse(content.viewMode.isHidden)
            XCTAssertEqual(content.viewMode.selectedSegment, 1)
            XCTAssertTrue(try XCTUnwrap(session.presentation).setShowsStructure(false))
            content.refresh(session, in: tabs, recoveryUnavailable: false)
            XCTAssertEqual(content.viewMode.selectedSegment, 0)
            content.layoutSubtreeIfNeeded()
            let toolbar = try XCTUnwrap(window.toolbar)
            for action in [content.saveButton, content.reloadButton, content.toolbar.find] {
                XCTAssertTrue(toolbar.items.contains(action))
                XCTAssertNotNil(action.image)
                XCTAssertNotNil(action.toolTip)
                XCTAssertNotNil(action.action)
            }
            XCTAssertTrue(toolbar.items.contains { $0.view === content.viewMode })
            let indicator = content.convert(content.openingIndicator.bounds, from: content.openingIndicator)
            XCTAssertTrue(content.bounds.contains(indicator))
            content.showOpening(nil)
            XCTAssertNil(content.openingIndicator.toolTip)
        }
    }

    @MainActor
    func testSwitchingBetweenDraftPreviewAndEditableFileUpdatesOnlyAvailableActions() async throws {
        try withWindow { window, tabs, content, folder in
            let draft = EditorSession(recovered: .init(documentID: UUID(), generation: 1, text: "one\n",
                                                       originPath: folder.appendingPathComponent("data.csv").path))
            tabs.add(draft)
            content.refresh(draft, in: tabs, recoveryUnavailable: false)
            XCTAssertTrue(content.saveButton.isEnabled)
            XCTAssertFalse(content.reloadButton.isEnabled)
            XCTAssertNil(window.representedURL)
            XCTAssertFalse(content.viewMode.isHidden)
            XCTAssertTrue(window.isDocumentEdited)

            let url = folder.appendingPathComponent("very-long.txt")
            let preview = EditorSession(readOnlyURL: url, previewReason: .longLine)
            tabs.add(preview)
            content.refresh(preview, in: tabs, recoveryUnavailable: false)
            XCTAssertTrue(content.status.stringValue.contains(L10n.text(.longLinePreview)))
            XCTAssertTrue(content.reloadButton.isEnabled)
            XCTAssertFalse(content.saveButton.isEnabled)
            XCTAssertTrue(content.viewMode.isHidden)
            XCTAssertFalse(window.isDocumentEdited)

            let file = try DocumentFile.save("real", to: folder.appendingPathComponent("real.txt"), encoding: .utf8)
            let editor = EditorSession(file: file)
            tabs.add(editor)
            content.refresh(editor, in: tabs, recoveryUnavailable: false)
            XCTAssertTrue(content.saveButton.isEnabled)
            XCTAssertTrue(content.reloadButton.isEnabled)
            XCTAssertEqual(window.representedURL, file.url)
            XCTAssertFalse(content.status.stringValue.contains(L10n.text(.longLinePreview)))
        }
    }
}
