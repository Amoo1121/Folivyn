import AppKit
import EditorUI
import XCTest
@testable import EditorApp

final class TabOrderTests: XCTestCase {
    @MainActor
    func testDropGapsHandleBothDirectionsOffscreenSourcesAndCancellation() async throws {
        _ = NSApplication.shared
        let tabs = DocumentTabs()
        let target = EditorApplication()
        let strip = DocumentTabStrip(documents: tabs, target: target)
        strip.frame = NSRect(x: 0, y: 0, width: 600, height: 40)
        defer { tabs.sessions.forEach(tabs.remove) }
        let files = (0..<8).map { EditorSession(readOnlyURL: URL(fileURLWithPath: "/\($0).log")) }
        for file in files.prefix(3) { tabs.add(file) }
        strip.update()
        strip.layoutSubtreeIfNeeded()
        func targetIndex(_ file: Int, x: CGFloat, y: CGFloat = 20) -> Int? {
            strip.dropTarget(for: files[file].id, at: NSPoint(x: x, y: y))?.index
        }
        XCTAssertNil(targetIndex(0, x: 30))
        XCTAssertNil(targetIndex(0, x: 135))
        XCTAssertEqual(targetIndex(0, x: 210), 1)
        XCTAssertEqual(targetIndex(0, x: 400), 2)
        XCTAssertEqual(targetIndex(2, x: 30), 0)
        XCTAssertEqual(targetIndex(2, x: 140), 1)
        XCTAssertNil(targetIndex(0, x: 400, y: 50))
        XCTAssertNil(targetIndex(2, x: -10))
        XCTAssertNil(targetIndex(4, x: 30))
        for file in files.suffix(5) { tabs.add(file) }
        strip.update()
        strip.layoutSubtreeIfNeeded()
        XCTAssertTrue(strip.overflows)
        XCTAssertFalse(strip.visibleTabs.contains(files[0].id))
        XCTAssertEqual(targetIndex(0, x: 520), 7)
        XCTAssertEqual(tabs.sessions.map(\.id), files.map(\.id))
    }

    @MainActor
    private final class Observer: NSObject, NSTabViewDelegate {
        var selections = 0
        func tabView(_ tabView: NSTabView, didSelect tabViewItem: NSTabViewItem?) { selections += 1 }
    }

    @MainActor
    func testMovingAnActiveOrInactiveTabKeepsItsIdentityAndTheLiveTextResponder() async throws {
        _ = NSApplication.shared
        let tabs = DocumentTabs()
        let target = EditorApplication()
        let content = EditorWindowContent(documents: tabs, target: target)
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 600, height: 380),
                              styleMask: [.titled], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = content
        defer { tabs.sessions.forEach(tabs.remove); window.close() }
        let sessions = (0..<10).map { _ in EditorSession() }
        for session in sessions { tabs.add(session) }
        let active = sessions[1]
        tabs.focus(active.id)
        let source = active.textView
        XCTAssertTrue(window.makeFirstResponder(source))
        source.insertText("山水 🦊", replacementRange: NSRange(location: 0, length: 0))
        let selection = NSRange(location: 3, length: 2)
        source.setSelectedRange(selection)
        content.refresh(active, in: tabs, recoveryUnavailable: false)
        content.layoutSubtreeIfNeeded()
        let observer = Observer()
        tabs.view.delegate = observer
        let originalNames = sessions.map { tabs.title(for: $0) }
        let stale = try XCTUnwrap(tabs.menu.items.last)
        var order = sessions.map(\.id)
        for (from, to) in [(1, 9), (9, 0), (7, 2), (0, 5), (0, 9), (9, 0)] {
            let id = order.remove(at: from)
            order.insert(id, at: to)
            XCTAssertTrue(tabs.move(id, to: to))
            content.layoutSubtreeIfNeeded()
            XCTAssertEqual(observer.selections, 0)
            XCTAssertTrue(tabs.current === active)
            XCTAssertTrue(window.firstResponder === source)
            XCTAssertEqual(source.selectedRange(), selection)
            XCTAssertTrue(source.undoManager?.canUndo == true)
            XCTAssertEqual(sessions.map { tabs.title(for: $0) }, originalNames)
            XCTAssertEqual(tabs.tabs.filter(\.dirty).map(\.id), [active.id])
            XCTAssertEqual(tabs.sessions.map(\.id), order)
            XCTAssertEqual(tabs.view.tabViewItems.compactMap { $0.identifier as? UUID }, order)
            let menu = tabs.menu.items.filter { $0.representedObject is UUID }
            XCTAssertEqual(menu.compactMap { $0.representedObject as? UUID }, order)
            XCTAssertEqual(menu.map(\.keyEquivalent), (1...9).map(String.init) + [""])
            XCTAssertTrue(content.strip.visibleTabs.contains(active.id))
            XCTAssertEqual(content.strip.visibleTabs, order.filter(content.strip.visibleTabs.contains))
            XCTAssertFalse(tabs.validateMenuItem(stale))
        }
        active.undoStack.undo()
        XCTAssertEqual(source.string, "")
        XCTAssertFalse(active.dirty)
        tabs.select(try XCTUnwrap(tabs.menu.items.last))
        XCTAssertEqual(tabs.current?.id, order.last)
        XCTAssertEqual(observer.selections, 1)
    }

    @MainActor
    func testTabMenuChecksBoundsAndRevalidatesBlockedMoves() async throws {
        _ = NSApplication.shared
        let tabs = DocumentTabs()
        let left = try XCTUnwrap(tabs.menu.item(withTitle: L10n.text(.moveTabLeft)))
        let right = try XCTUnwrap(tabs.menu.item(withTitle: L10n.text(.moveTabRight)))
        let first = EditorSession(), other = EditorSession()
        defer { tabs.sessions.forEach(tabs.remove) }
        tabs.add(first)
        XCTAssertFalse(tabs.validateMenuItem(right))
        tabs.add(other, select: false)
        XCTAssertTrue(tabs.validateMenuItem(right))
        XCTAssertFalse(tabs.validateMenuItem(left))
        let version = tabs.version
        XCTAssertFalse(tabs.move(first.id, to: 0))
        XCTAssertFalse(tabs.move(first.id, to: -1))
        XCTAssertFalse(tabs.move(first.id, to: 2))
        XCTAssertFalse(tabs.move(UUID(), to: 1))
        tabs.canNavigate = { false }
        XCTAssertFalse(tabs.validateMenuItem(right))
        XCTAssertFalse(tabs.move(first.id, to: 1))
        tabs.canNavigate = { true }
        first.lineEditPending = true
        XCTAssertFalse(tabs.move(first.id, to: 1))
        first.lineEditPending = false
        first.textView.setMarkedText("拼", selectedRange: NSRange(location: 1, length: 0),
                                     replacementRange: NSRange(location: NSNotFound, length: 0))
        XCTAssertFalse(tabs.move(other.id, to: 0))
        XCTAssertFalse(tabs.validateMenuItem(right))
        XCTAssertTrue(first.textView.hasMarkedText())
        XCTAssertEqual(tabs.version, version)
        first.textView.unmarkText()
        XCTAssertTrue(tabs.validateMenuItem(right))
        tabs.menu.performActionForItem(at: tabs.menu.index(of: right))
        XCTAssertTrue(tabs.current === first)
        XCTAssertEqual(tabs.sessions.map(\.id), [other.id, first.id])
        XCTAssertTrue(tabs.validateMenuItem(left))
        XCTAssertFalse(tabs.validateMenuItem(right))
        tabs.menu.performActionForItem(at: tabs.menu.index(of: left))
        XCTAssertEqual(tabs.sessions.map(\.id), [first.id, other.id])
    }
}
