import AppKit
import EditorCore
import XCTest
@testable import EditorApp

final class DocumentTabsTests: XCTestCase {
    func testShortestDistinctFoldersAndLiteralNamesStayReadable() {
        let paths = ["/work/foo/src/main.swift", "/work/bar/src/main.swift", "/work/tests/main.swift",
                     "/work/README.md", "/work/name\nwith\tformat\u{202E}txt", "/文档/🦊.json"]
        let titles = FileDisplay.titles(paths.map {
            let url = URL(fileURLWithPath: $0)
            return (url.lastPathComponent, url)
        })
        XCTAssertEqual(titles, ["main.swift — foo/src", "main.swift — bar/src", "main.swift — tests",
                                "README.md", "name with format txt", "🦊.json"])
        let longName = String(repeating: "界", count: 230) + ".txt"
        let shortened = FileDisplay.singleLine(longName)
        XCTAssertEqual(shortened.count, 160)
        XCTAssertTrue(shortened.hasSuffix(".txt"))
    }

    func testVisuallyIdenticalRowsCannotTakeAnotherDocumentsLiteralTitle() {
        let titles = FileDisplay.titles([("Draft", nil), ("Draft", nil), ("Draft (1)", nil),
                                         ("a", URL(fileURLWithPath: "/a")), ("a", URL(fileURLWithPath: "/b/a")),
                                         ("a — b", nil)])
        XCTAssertEqual(titles.count, Set(titles).count)
        XCTAssertEqual(titles[2], "Draft (1)")
    }

    @MainActor
    func testMenuTargetsTabIdentityAndRejectsStaleAndBlockedSelections() async throws {
        _ = NSApplication.shared
        let tabs = DocumentTabs()
        defer { tabs.sessions.forEach(tabs.remove) }
        let first = EditorSession(), second = EditorSession(), third = EditorSession()
        tabs.add(first)
        let previous = try XCTUnwrap(tabs.menu.items.first)
        XCTAssertFalse(tabs.validateMenuItem(previous))
        tabs.add(second)
        tabs.add(third, select: false)
        XCTAssertTrue(tabs.current === second)
        XCTAssertEqual(Set(tabs.sessions.map { $0.item.label }).count, 3)
        let firstItem = try XCTUnwrap(tabs.menu.items.first { $0.representedObject as? UUID == first.id })
        let secondItem = try XCTUnwrap(tabs.menu.items.first { $0.representedObject as? UUID == second.id })
        XCTAssertTrue(tabs.validateMenuItem(secondItem))
        XCTAssertEqual(secondItem.state, .on)
        tabs.canNavigate = { false }
        tabs.select(firstItem)
        tabs.cycle(previous)
        XCTAssertTrue(tabs.current === second)
        tabs.canNavigate = { true }
        tabs.select(firstItem)
        XCTAssertTrue(tabs.current === first)
        tabs.cycle(previous)
        XCTAssertTrue(tabs.current === third)
        tabs.remove(second)
        XCTAssertNil(second.item.tabView)
        XCTAssertFalse(tabs.validateMenuItem(secondItem))
        tabs.select(secondItem)
        tabs.select(firstItem)
        XCTAssertTrue(tabs.current === third)
        let entries = tabs.menu.items.filter { $0.representedObject is UUID }
        XCTAssertEqual(entries.map(\.keyEquivalent), ["1", "2"])
        XCTAssertEqual(entries.compactMap { $0.representedObject as? UUID }, [first.id, third.id])
    }

    @MainActor
    func testReadOnlyAndWritableFilesShareOrderingAndOnlyFirstNineHaveShortcuts() async {
        _ = NSApplication.shared
        let tabs = DocumentTabs()
        defer { tabs.sessions.forEach(tabs.remove) }
        for i in 0..<10 {
            tabs.add(EditorSession(readOnlyURL: URL(fileURLWithPath: "/sample/\(i)/report.md")))
        }
        let entries = tabs.menu.items.filter { $0.representedObject is UUID }
        XCTAssertEqual(entries.map(\.keyEquivalent), (1...9).map(String.init) + [""])
        for (item, session) in zip(entries, tabs.sessions) {
            XCTAssertEqual(item.toolTip, session.documentURL?.path)
            XCTAssertEqual(session.item.toolTip, item.toolTip)
            XCTAssertEqual(session.item.label, item.title)
            XCTAssertTrue(item.target === tabs)
        }
        tabs.select(entries[0])
        XCTAssertTrue(tabs.current === tabs.sessions.first)
    }

    @MainActor
    func testSaveAsRebuildsBothLabelsAndLosingADuplicateRetainsDirtyState() async throws {
        _ = NSApplication.shared
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: folder) }
        let one = try DocumentFile.save("a", to: folder.appendingPathComponent("config.json"), encoding: .utf8)
        let nested = folder.appendingPathComponent("next")
        try FileManager.default.createDirectory(at: nested, withIntermediateDirectories: false)
        let two = try DocumentFile.save("b", to: nested.appendingPathComponent("config.json"), encoding: .utf8)
        let tabs = DocumentTabs()
        let first = EditorSession(file: one), second = EditorSession()
        defer { tabs.sessions.forEach(tabs.remove) }
        tabs.add(first)
        tabs.add(second)
        tabs.update(first, dirty: true)
        XCTAssertEqual(first.item.label, "config.json •")
        second.acceptSaved(two)
        tabs.update(second, dirty: false)
        XCTAssertTrue(first.item.label.hasSuffix(" •"))
        XCTAssertEqual(second.item.label, "config.json — next")
        XCTAssertEqual(tabs.title(for: second), second.item.label)
        XCTAssertEqual(tabs.menu.items.last?.title, second.item.label)
        XCTAssertEqual(second.item.toolTip, two.url.path)
        tabs.remove(second)
        XCTAssertEqual(first.item.label, "config.json •")
        XCTAssertEqual(tabs.title(for: first), "config.json")
        tabs.update(first, dirty: false)
        XCTAssertEqual(tabs.menu.items.last?.title, first.item.label)
    }
}
