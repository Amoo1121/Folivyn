#if FOLIVYN_RENDER_CHECKS
import AppKit
import EditorCore
import EditorUI
import XCTest
@testable import EditorApp

/// Opt-in, offscreen rendering of this app's own synthetic documents. No
/// desktop capture, no shared recent files and no changes to system appearance.
final class WindowRenderChecks: XCTestCase {
    private enum Example: String {
        case welcome, code = "Weather.py", table = "Cities.csv", tree = "Forecast.json", log = "Stations.log", config = "Harbors.yaml"

        var dark: Bool { self == .tree || self == .log }

        var size: NSSize {
            switch self {
            case .welcome: NSSize(width: 800, height: 480)
            case .code: NSSize(width: 932, height: 628)
            case .table: NSSize(width: 932, height: 394)
            case .config: NSSize(width: 784, height: 554)
            case .tree: NSSize(width: 980, height: 554)
            case .log: NSSize(width: 600, height: 390)
            }
        }
    }

    @MainActor
    func testEditorWindow() async throws {
        let options = ProcessInfo.processInfo.environment
        let path = try XCTUnwrap(options["FOLIVYN_SHOT_DIR"])
        let output = URL(fileURLWithPath: path)
        let scratch = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: scratch) }
        try FileManager.default.createDirectory(at: output, withIntermediateDirectories: true)
        let workspace = scratch.appendingPathComponent("Workspace", isDirectory: true)
        try FileManager.default.createDirectory(at: workspace, withIntermediateDirectories: true)
        let example = try XCTUnwrap(options["FOLIVYN_SHOT_EXAMPLE"].flatMap(Example.init(rawValue:)))
        _ = NSApplication.shared
        let app = EditorApplication()
        let documents = DocumentTabs()
        let content = EditorWindowContent(documents: documents, target: app)
        let window = FolivynWindow(contentRect: NSRect(origin: .zero, size: example.size),
                                   styleMask: [.titled, .closable, .miniaturizable, .resizable],
                                   backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.appearance = NSAppearance(named: example.dark ? .darkAqua : .aqua)
        window.contentView = content
        defer {
            documents.sessions.forEach(documents.remove)
            window.close()
            withExtendedLifetime(app) {}
        }
        let chosen = example.rawValue
        if example == .welcome {
            documents.add(EditorSession(), isLaunchTab: true)
        } else if example == .log {
            let url = workspace.appendingPathComponent(chosen)
            let entries = (1...2_100).map { String(format: "%04d", $0) + "   [Station 08]  Temperature 18.3 °C" }
            try entries.joined(separator: "\n").write(to: url, atomically: true, encoding: .utf8)
            documents.add(EditorSession(readOnlyURL: url))
        } else {
            let files = example == .config ? Array(Self.files.prefix(1)) + [(chosen, Self.config)] + Self.files.suffix(2) : Self.files
            for (name, text) in files {
                let url = workspace.appendingPathComponent(name)
                let file = try DocumentFile.save(text, to: url, encoding: .utf8)
                documents.add(EditorSession(file: file))
            }
            let tab = try XCTUnwrap(documents.sessions.first { $0.documentURL?.lastPathComponent == chosen })
            documents.focus(tab.id)
        }
        let current = try XCTUnwrap(documents.current)
        current.presentation?.showPreviewIfNeeded()
        window.makeFirstResponder(current.presentation?.preferredResponder)
        let deadline = ContinuousClock.now.advanced(by: .seconds(5))
        func ready() -> Bool {
            switch example {
            case .welcome: return current.lineRuler.currentIndex != nil && !content.hint.isHidden
            case .table: return current.presentation?.csv?.parsed?.revision == current.revision
            case .log: return current.presentation?.preview?.preview?.truncated == true
            case .config:
                return current.textView.canPerformFold(.levelTwo) && current.lineRuler.currentIndex != nil &&
                    current.textView.textStorage?.attribute(.foregroundColor, at: 0, effectiveRange: nil) as? NSColor == EditorTheme.key
            case .tree, .code:
                let text = current.textView.string as NSString
                let range = text.range(of: example == .tree ? "19.1" : "from dataclasses")
                guard range.location != NSNotFound, current.lineRuler.currentIndex != nil,
                      let storage = current.textView.textStorage else { return false }
                let color = storage.attribute(.foregroundColor, at: range.location, effectiveRange: nil) as? NSColor
                if example == .tree {
                    return current.presentation?.json?.structure != nil && color == EditorTheme.number && current.textView.canPerformFold(.fold)
                }
                return color == EditorTheme.keyword
            }
        }
        repeat {
            content.refresh(current, in: documents, recoveryUnavailable: false)
            window.layoutIfNeeded()
            content.layoutSubtreeIfNeeded()
            try await Task.sleep(for: .milliseconds(30))
        } while !ready() && ContinuousClock.now < deadline
        guard ready() else { return XCTFail("The example did not finish loading and highlighting") }
        if example == .welcome {
            // Exercise the compact height with real artwork and localized
            // labels. Neither action should overlap the editable first line.
            content.refresh(current, in: documents, recoveryUnavailable: false)
            let normal = window.frame
            window.appearance = NSAppearance(named: .darkAqua)
            window.setFrame(NSRect(origin: normal.origin, size: NSSize(width: 600, height: 380)), display: false)
            window.layoutIfNeeded()
            content.layoutSubtreeIfNeeded()
            let hint = content.hint
            for action in [hint.openButton, hint.recentButton] {
                let rect = action.convert(action.bounds, to: hint)
                XCTAssertTrue(hint.bounds.contains(rect))
                XCTAssertGreaterThanOrEqual(rect.width + 1, action.intrinsicContentSize.width)
                let center = hint.convert(NSPoint(x: rect.midX, y: rect.midY), to: content)
                XCTAssertTrue(hint.hitTest(center) === action)
            }
            let rect = content.bounds
            let rep = try XCTUnwrap(content.bitmapImageRepForCachingDisplay(in: rect))
            content.cacheDisplay(in: rect, to: rep)
            let png = try XCTUnwrap(rep.representation(using: .png, properties: [:]))
            try png.write(to: output.appendingPathComponent("welcome-compact.png"), options: .withoutOverwriting)
            window.appearance = NSAppearance(named: .aqua)
            window.setFrame(normal, display: false)
        }
        if let csv = current.presentation?.csv {
            XCTAssertTrue(csv.setFirstRowAsHeader(true))
            csv.tableView.selectRowIndexes([1], byExtendingSelection: false)
            XCTAssertTrue(csv.moveColumn(by: 3))
        } else if let tree = current.presentation?.json {
            let range = (current.textView.string as NSString).range(of: "19.1")
            current.textView.setSelectedRange(range)
            tree.revealSourceRange(range)
            XCTAssertTrue(current.textView.performFold(.levelOne))
            current.textView.setSelectedRange(range)
            XCTAssertEqual(tree.selectedPointer?.value, "/readings/1/value")
        } else if example == .config {
            XCTAssertTrue(current.goToLine(14))
            let button = try XCTUnwrap(current.textView.subviews.compactMap { $0 as? NSButton }.first { $0.tag == 3 })
            button.performClick(nil)
            XCTAssertTrue(current.textView.canPerformFold(.unfoldAll))
        } else if example == .code {
            let line = (current.textView.string as NSString).range(of: "return round")
            guard line.location != NSNotFound else { return XCTFail("Missing example function") }
            current.textView.setSelectedRange(NSRange(location: line.location, length: 0))
        }
        content.refresh(current, in: documents, recoveryUnavailable: false)
        window.layoutIfNeeded()
        content.layoutSubtreeIfNeeded()
        XCTAssertFalse(current.dirty)
        let rect = content.bounds
        let rep = try XCTUnwrap(content.bitmapImageRepForCachingDisplay(in: rect))
        content.cacheDisplay(in: rect, to: rep)
        let png = try XCTUnwrap(rep.representation(using: .png, properties: [:]))
        let filename = (chosen as NSString).deletingPathExtension.lowercased() + ".png"
        try png.write(to: output.appendingPathComponent(filename), options: .withoutOverwriting)
        if example == .code {
            window.setContentSize(NSSize(width: 600, height: 384))
            window.layoutIfNeeded()
            content.layoutSubtreeIfNeeded()
            XCTAssertEqual(content.strip.visibleTabs, documents.sessions.map(\.id))
            let area = content.bounds
            let compact = try XCTUnwrap(content.bitmapImageRepForCachingDisplay(in: area))
            content.cacheDisplay(in: area, to: compact)
            let bytes = try XCTUnwrap(compact.representation(using: .png, properties: [:]))
            try bytes.write(to: output.appendingPathComponent("weather-compact.png"), options: .withoutOverwriting)
        }
    }

    private static let config = """
    network:
      region: atlantic
      refresh: 15
      notifications:
        enabled: true
        timezone: Europe/Lisbon
        threshold: 20
      stations:
        - name: Harbor Point
          sensors:
            temperature:
              units: celsius
              precision: 1
            humidity:
              units: percent
              precision: 0
        - name: North Pier
          sensors:
            wind:
              units: knots
              precision: 1
    archive:
      format: csv
      interval: daily

    """

    private static let files: [(String, String)] = [
        ("Journal.md", "# Field journal\n\n- Record temperature\n- Compare tides\n"),
        ("Cities.csv", """
        Station,Country,Local time,Temperature,Conditions,Humidity
        Cascais,Portugal,08:00,18.2 °C,Clear,68%
        Nice,France,09:00,21.4 °C,Sunny,57%
        Galway,Ireland,08:00,13.8 °C,Light rain,87%
        Busan,South Korea,16:00,20.1 °C,Partly cloudy,64%
        Kyoto,Japan,16:00,22.5 °C,Clear,56%
        Hobart,Australia,17:00,17.3 °C,Overcast,73%
        Monterey,United States,00:00,14.1 °C,Fog,91%
        Valparaíso,Chile,03:00,16.7 °C,Cloudy,77%

        """),
        ("Forecast.json", #"""
        {
          "station": "Harbor Point",
          "location": {
            "latitude": 38.72,
            "longitude": -9.14,
            "city": "Lisbon"
          },
          "units": "celsius",
          "updated": "2026-12-30",
          "online": true,
          "readings": [
            { "hour": 7, "value": 18.2 },
            { "hour": 8, "value": 19.1 },
            { "hour": 9, "value": 19.6 }
          ],
          "alert": null
        }

        """#),
        ("Weather.py", #"""
        """Explore daily temperatures for a small coastal city."""

        from dataclasses import dataclass
        from statistics import mean


        @dataclass(frozen=True)
        class Reading:
            day: str
            temperature: float
            conditions: str


        def average_temperature(readings: list[Reading]) -> float:
            # Only include days with valid readings
            valid = [r.temperature for r in readings if r.temperature > -90]
            return round(mean(valid), 1) if valid else 0.0


        forecast = [
            Reading("Monday", 22.5, "Clear"),
            Reading("Tuesday", 19.0, "Rain"),
            Reading("Wednesday", 24.0, "Sunny"),
        ]

        if __name__ == "__main__":
            print(f"Average: {average_temperature(forecast)}°C")

        """#)
    ]
}
#endif
