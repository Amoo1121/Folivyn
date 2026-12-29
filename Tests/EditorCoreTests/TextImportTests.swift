import Foundation
import XCTest
@testable import EditorCore

final class TextImportTests: XCTestCase {
    private var directory: URL!

    override func setUpWithError() throws {
        directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false)
        directory = directory.resolvingSymlinksInPath()
    }

    override func tearDownWithError() throws { try FileManager.default.removeItem(at: directory) }

    func testLegacyChineseAndSupplementaryInputUseOnlyTheSelectedCodec() throws {
        let input = directory.appendingPathComponent("legacy.csv")
        var bytes = Data([0xD6, 0xD0, 0xCE, 0xC4, 0x2C, 0x30, 0x31, 0x0D, 0x0A])
        try bytes.write(to: input)
        XCTAssertThrowsError(try DocumentFile.read(input))
        for encoding in [TextImportEncoding.gbk, .gb18030] {
            let imported = try DocumentFile.importText(input, as: encoding)
            XCTAssertEqual(imported.origin, input)
            XCTAssertEqual(imported.encoding, encoding)
            XCTAssertEqual(imported.text, "中文,01\r\n")
        }
        bytes.append(contentsOf: [0x95, 0x30, 0xD9, 0x32, 0x0A])
        try bytes.write(to: input)
        XCTAssertThrowsError(try DocumentFile.importText(input, as: .gbk))
        let imported = try DocumentFile.importText(input, as: .gb18030)
        XCTAssertEqual(imported.text, "中文,01\r\n🦊\n")
        XCTAssertEqual(try Data(contentsOf: input), bytes)
        XCTAssertThrowsError(try DocumentFile.read(input))
    }

    func testAmbiguousByteSequenceNeverChangesOrdinaryOpen() throws {
        let input = directory.appendingPathComponent("ambiguous")
        try Data([0xC2, 0xA3]).write(to: input)
        XCTAssertEqual(try DocumentFile.read(input).text, "£")
        XCTAssertEqual(try DocumentFile.importText(input, as: .gb18030).text, "拢")
        XCTAssertEqual(try DocumentFile.importText(input, as: .gbk).text, "拢")
        XCTAssertEqual(try DocumentFile.read(input).text, "£")
    }

    func testOnlyByteExactInputsWithNoExistingSignatureAreAccepted() throws {
        for encoding in TextImportEncoding.allCases {
            for mark in [[UInt8](arrayLiteral: 0xFF, 0xFE), [0xFE, 0xFF], [0xEF, 0xBB, 0xBF, 0x40]] {
                XCTAssertThrowsError(try encoding.decode(Data(mark))) {
                    XCTAssertEqual($0 as? DocumentFileError, .importHasSignature)
                }
            }
            XCTAssertThrowsError(try encoding.decode(Data([0, 0]))) {
                XCTAssertEqual($0 as? TextPreviewError, .binaryContent)
            }
            XCTAssertEqual(try encoding.decode(Data()), "")
        }
        for encoding in [TextImportEncoding.gbk, .gb18030] {
            for malformed: [UInt8] in [[0x81], [0x81, 0x7F], [0xFF], [0x81, 0x31, 0x40, 0x34]] {
                XCTAssertThrowsError(try encoding.decode(Data(malformed)))
            }
        }
        // This alternate representation maps to the same scalar as A2 E3 on
        // the tested system. It must never pass a lossy conversion unnoticed.
        XCTAssertThrowsError(try TextImportEncoding.gb18030.decode(Data([0x80])))
    }

    func testExplicitUTF16HandlesBothOrdersAndRejectsPartialUnits() throws {
        for (encoding, codec) in [(TextImportEncoding.utf16LittleEndian, String.Encoding.utf16LittleEndian),
                                  (.utf16BigEndian, .utf16BigEndian)] {
            let text = "中文🦊 e\u{301}\r\n1\n2\r"
            let bytes = try XCTUnwrap(text.data(using: codec))
            XCTAssertTrue(try encoding.decode(bytes).utf16.elementsEqual(text.utf16))
            XCTAssertThrowsError(try encoding.decode(bytes + Data([0x12])))
            XCTAssertThrowsError(try encoding.decode(encoding == .utf16LittleEndian
                                                     ? Data([0, 0xD8]) : Data([0xD8, 0])))
        }
    }

    func testRegularFileAndTranscodedSizeLimitsApplyBeforeCreatingATab() throws {
        let input = directory.appendingPathComponent("large.txt")
        XCTAssertThrowsError(try DocumentFile.importText(directory, as: .gb18030))
        XCTAssertThrowsError(try DocumentFile.importText(URL(string: "file://example.invalid/tmp/file")!, as: .gbk))
        let count = DocumentFile.maximumReadBytes / 3 + 1
        let bytes = try XCTUnwrap(String(repeating: "中", count: count).data(using: .utf16BigEndian))
        try bytes.write(to: input)
        XCTAssertThrowsError(try DocumentFile.importText(input, as: .utf16BigEndian)) {
            XCTAssertEqual($0 as? DocumentFileError, .importTooLarge)
        }
        try Data(repeating: 0, count: DocumentFile.maximumReadBytes + 1).write(to: input)
        XCTAssertThrowsError(try DocumentFile.importText(input, as: .gbk)) {
            guard case .tooLarge = $0 as? DocumentFileError else { return XCTFail("Expected file size refusal") }
        }
    }
}
