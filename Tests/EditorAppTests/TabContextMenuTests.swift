import AppKit
import EditorCore
import EditorUI
import XCTest
@testable import EditorApp

final class TabContextMenuTests: XCTestCase {
    @MainActor
    func testBackgroundActionsUseTheLiteralURLAndRevalidateTheirOriginalTab() async throws {
        _ = NSApplication.shared
        let tabs = DocumentTabs()
        let board = NSPasteboard(name: .init("Folivyn.TabTests.\(UUID().uuidString)"))
        defer { board.releaseGlobally(); tabs.sessions.forEach(tabs.remove) }
        let url = URL(fileURLWithPath: "/Samples/项目 100%/A\nB.txt")
        let file = EditorSession(readOnlyURL: url)
        let front = EditorSession()
        tabs.add(file)
        tabs.add(front)
        var revealed = [URL]()
        var closed = [UUID]()
        let context = TabContextMenu(documents: tabs, pasteboard: { board }, reveal: { revealed.append($0) })
        context.close = { closed.append($0) }
        let menu = try XCTUnwrap(context.make(for: file.id))
        func choose(_ key: L10n.Key) throws {
            let item = try XCTUnwrap(menu.item(withTitle: L10n.text(key)))
            menu.performActionForItem(at: menu.index(of: item))
        }
        try choose(.copyFileName)
        XCTAssertEqual(board.string(forType: .string), url.lastPathComponent)
        XCTAssertTrue(tabs.move(file.id, to: 1))
        try choose(.copyFilePath)
        XCTAssertEqual(board.string(forType: .string), url.path)
        XCTAssertNil(board.string(forType: .fileURL))
        try choose(.revealInFinder)
        try choose(.closeTab)
        XCTAssertEqual(revealed, [url])
        XCTAssertEqual(closed, [file.id])
        XCTAssertTrue(tabs.current === front)
        tabs.canNavigate = { false }
        XCTAssertNil(context.make(for: file.id))
        try choose(.copyFileName)
        try choose(.closeTab)
        tabs.canNavigate = { true }
        tabs.remove(file)
        XCTAssertNil(context.make(for: file.id))
        try choose(.copyFileName)
        try choose(.revealInFinder)
        try choose(.closeTab)
        XCTAssertEqual(board.string(forType: .string), url.path)
        XCTAssertEqual(revealed, [url])
        XCTAssertEqual(closed, [file.id])
    }

    @MainActor
    func testDraftOriginIsNeverAFileActionAndSaveAsInvalidatesOldMenus() async throws {
        _ = NSApplication.shared
        let tabs = DocumentTabs()
        let context = TabContextMenu(documents: tabs, pasteboard: {
            XCTFail("A stale menu must not write to the pasteboard")
            return NSPasteboard(name: .init("Folivyn.TabTests.Stale"))
        }, reveal: { _ in XCTFail("Save As changed the target") })
        let draft = EditorSession(recovered: .init(documentID: UUID(), generation: 1, text: "text",
                                                    originPath: "/Samples/private/file.py"))
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: false)
        defer { tabs.sessions.forEach(tabs.remove); try? FileManager.default.removeItem(at: folder) }
        tabs.add(draft)
        XCTAssertEqual(context.make(for: draft.id)?.items.map(\.title), [L10n.text(.closeTab)])
        XCTAssertNil(tabs.tab(draft.id)?.toolTip)
        XCTAssertNotNil(tabs.tab(draft.id)?.formatURL)
        draft.acceptSaved(try DocumentFile.save("text", to: folder.appendingPathComponent("first.py"), encoding: .utf8))
        tabs.update(draft, dirty: false)
        let first = try XCTUnwrap(context.make(for: draft.id))
        draft.acceptSaved(try DocumentFile.save("text", to: folder.appendingPathComponent("second.py"), encoding: .utf8))
        tabs.update(draft, dirty: false)
        context.close = { _ in XCTFail("Do not close a renamed document from a stale menu") }
        for index in first.items.indices where first.items[index].action != nil {
            first.performActionForItem(at: index)
        }
        XCTAssertEqual(tabs.current?.documentURL?.lastPathComponent, "second.py")
    }
}
