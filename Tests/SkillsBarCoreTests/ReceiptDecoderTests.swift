import Foundation
@testable import SkillsBarCore
import XCTest

final class ReceiptDecoderTests: XCTestCase {
    func testGeneratedReceiptsPreserveContentsAndOrigin() throws {
        for text in ["", "}{", "\"", "\\", "\\\"", "\r\n", "📦", "a\u{0}b"] {
            for format: JSONSerialization.WritingOptions in [[], .prettyPrinted] {
                let payload = ["items": [["text": text]]]
                let data = try JSONSerialization.data(withJSONObject: payload, options: format)
                let receipt = String(decoding: data, as: UTF8.self)
                assertComplete(receipt, payload as NSDictionary)
                for prefix in ["notice ", "log \"unfinished ", "{invalid}\r\n"] {
                    assertRecovered(prefix + receipt + "\n{}", payload as NSDictionary)
                }
            }
        }
    }

    func testGeneratedDiagnosticsCannotSupplyNestedReceipts() {
        for separator in ["\n", "\r", "\r\n"] {
            for depth in 1...8 {
                let nested = String(repeating: "[", count: depth) + "{}" + String(repeating: "]", count: depth)
                let partial = "{\"items\":" + separator + nested
                assertAbsent("log " + partial)
                assertAbsent("warning \"unfinished " + partial)
                assertAbsent("log \"" + partial.replacingOccurrences(of: separator, with: "") + "}\"")
            }
        }
    }

    func testWholeArraysAndCommandBoundary() {
        assertComplete("[1,2]", [1, 2] as NSArray)
        assertAbsent("notice [1,2]")
        assertAbsent("42")
        XCTAssertNil(CommandResult(exitCode: 0, stdout: "", stderr: "{}").json)
        let failed = CommandResult(exitCode: 1, stdout: "{\"id\":7}", stderr: "{}")
        XCTAssertEqual(failed.json?.int(at: ["id"]), 7)
    }

    private func assertComplete(_ input: String, _ expected: NSObject) {
        guard case .complete(let node) = ReceiptDecoder.decode(stdout: input) else {
            return XCTFail(input.debugDescription)
        }
        XCTAssertEqual(node.value as? NSObject, expected, input.debugDescription)
    }

    private func assertRecovered(_ input: String, _ expected: NSObject) {
        guard case .recovered(let node) = ReceiptDecoder.decode(stdout: input) else {
            return XCTFail(input.debugDescription)
        }
        XCTAssertEqual(node.value as? NSObject, expected, input.debugDescription)
    }

    private func assertAbsent(_ input: String) {
        guard case .absent = ReceiptDecoder.decode(stdout: input) else {
            return XCTFail(input.debugDescription)
        }
    }
}
