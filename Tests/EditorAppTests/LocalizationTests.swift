import Foundation
import XCTest
import EditorUI
@testable import EditorApp

final class LocalizationTests: XCTestCase {
    func testEveryInterfaceKeyExistsInEnglishAndSimplifiedChinese() throws {
        let expected = Set(L10n.Key.allCases.map(\.rawValue))
        let english = try strings(for: "en")
        let chinese = try strings(for: "zh-Hans")
        XCTAssertEqual(Set(english.keys), expected)
        XCTAssertEqual(Set(chinese.keys), expected)
        XCTAssertEqual(L10n.resourceBundle.developmentLocalization, "en")

        for key in L10n.Key.allCases {
            for language in ["en", "zh-Hans"] {
                let translated = L10n.text(key, language: language)
                XCTAssertFalse(translated.isEmpty, "Missing \(language): \(key.rawValue)")
                XCTAssertNotEqual(translated, key.rawValue, "Unresolved \(language): \(key.rawValue)")
            }
            let englishText = try XCTUnwrap(english[key.rawValue])
            let chineseText = try XCTUnwrap(chinese[key.rawValue])
            XCTAssertEqual(try placeholders(in: englishText),
                           try placeholders(in: chineseText),
                           "Mismatched placeholders: \(key.rawValue)")
        }
    }

    @MainActor
    func testOneDraftRowColumnValueAndByteUseTheirLocalizedSingularForms() async {
        let english = L10n.text(.untitled) == "Untitled"
        let recovery = RecoveryStrings.make()
        XCTAssertTrue(recovery.summary(1).hasPrefix(english ? "A draft is available." : "发现 1 份草稿。"))
        XCTAssertTrue(recovery.summary(2).hasPrefix(english ? "2 drafts" : "发现 2 份草稿。"))
        XCTAssertTrue(recovery.unreadableCount(1).contains(english ? "One recovery item" : "1 个无法读取"))
        let csv = StructuredViewStrings.csv()
        XCTAssertTrue(csv.summary(1, 1).hasPrefix(english ? "1 row · 1 column." : "1 行 · 1 列。"))
        XCTAssertTrue(csv.summary(2, 1).hasPrefix(english ? "2 rows · 1 column." : "2 行 · 1 列。"))
        XCTAssertTrue(csv.summary(1, 2).hasPrefix(english ? "1 row · 2 columns." : "1 行 · 2 列。"))
        let json = StructuredViewStrings.json()
        XCTAssertEqual(json.ready(1), english ? "1 value · read only" : "1 个值 · 只读")
        XCTAssertTrue(json.arraySummary(1).hasSuffix(english ? "1 item" : "1 个元素"))
        XCTAssertTrue(json.objectSummary(1).hasSuffix(english ? "1 member" : "1 个成员"))
        XCTAssertTrue(json.arraySummary(0).hasSuffix(english ? "0 items" : "0 个元素"))
        let preview = PreviewStrings.make()
        XCTAssertTrue(preview.sourceByteCount(1).hasSuffix(english ? "1 byte" : "1 字节"))
        XCTAssertTrue(preview.previewByteCount(1).contains(english ? "1 byte (" : "1 字节（"))
        XCTAssertEqual(DocumentSavePanel.untitledName, english ? "Untitled.txt" : "未命名.txt")
    }

    func testLocalizedFormatsPreserveUserFileNamesAndFileSizeLimit() {
        let fileName = "笔记 100% 📝.txt"
        XCTAssertEqual(L10n.format(.reloadTitle, fileName, language: "en"),
                       "Reload “笔记 100% 📝.txt”?")
        XCTAssertEqual(L10n.format(.reloadTitle, fileName, language: "zh-Hans"),
                       "重新加载“笔记 100% 📝.txt”？")
        for language in ["en", "zh-Hans"] {
            XCTAssertEqual(L10n.format(.windowTitle, fileName, L10n.appName, language: language),
                           "\(fileName) — \(L10n.appName)")
        }
        XCTAssertEqual(L10n.format(.openMessage, 10, language: "en"),
                       "Edit text or code files up to 10 MiB. Larger files open as a limited read-only preview.")
        XCTAssertEqual(L10n.format(.openMessage, 10, language: "zh-Hans"),
                       "可编辑不超过 10 MiB 的文本或代码文件；更大的文件以有限的只读预览打开。")
    }

    func testEnglishFallbackAndSimplifiedChineseAreReadFromTheResourceBundle() {
        if let expected = ProcessInfo.processInfo.environment["FOLIVYN_TEST_LANGUAGE"] {
            XCTAssertEqual(L10n.text(.untitled), L10n.text(.untitled, language: expected),
                           "The full-suite locale override must reach the application bundle")
        }
        XCTAssertEqual(L10n.text(.plainText, language: "en"), "Plain text")
        XCTAssertEqual(L10n.text(.plainText, language: "zh-Hans"), "纯文本")
        XCTAssertEqual(L10n.text(.plainText, language: "fr"), "Plain text")
        XCTAssertEqual(L10n.format(.about, L10n.appName, language: "en"),
                       "About \(L10n.appName)")
        XCTAssertEqual(L10n.format(.about, L10n.appName, language: "zh-Hans"),
                       "关于 \(L10n.appName)")
    }

    private func strings(for language: String) throws -> [String: String] {
        let url = try XCTUnwrap(L10n.resourceBundle.url(forResource: "Localizable", withExtension: "strings", subdirectory: nil, localization: language))
        let data = try Data(contentsOf: url)
        let propertyList = try PropertyListSerialization.propertyList(from: data, options: [], format: nil)
        return try XCTUnwrap(propertyList as? [String: String])
    }

    private func placeholders(in value: String) throws -> [String] {
        let pattern = try NSRegularExpression(pattern: #"%(?:[0-9]+\$)?(?:lld|ld|d|@)"#)
        let source = value as NSString
        return pattern.matches(in: value, range: NSRange(location: 0, length: source.length))
            .map { source.substring(with: $0.range) }.sorted()
    }
}
