import AppKit
import EditorCore
import EditorUI
import XCTest
@testable import EditorApp

final class EditorWindowContentTests: XCTestCase {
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
