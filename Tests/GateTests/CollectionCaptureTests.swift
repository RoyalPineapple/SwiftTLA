import Foundation
import SwiftTLAGateCore
import Testing

struct CollectionCaptureTests {
    @Test(arguments: [
        "let pick = try #oneOf([1].map { [n = 7] item in n + item })",
        "let pick = try #oneOf([1].filter { [n = 7] item in n > item })",
        "let pick = try #oneOf([1].flatMap { [n = 7] item in [n, item] })",
        "let pick = #choose(from: [1]) { [n = 7] item in n > item }",
        "let values = Dictionary(uniqueKeysWithValues: (1...2).map { [n = 7] item in (item, n) })"
    ])
    func aClosureCannotReadAFieldInPlaceOfAnExplicitCapture(statement: String) throws {
        let source = """
            @TLAModel struct Captured {
                private(set) var n = 0
                @Action mutating func update() throws {
                    \(statement)
                }
            }
            """
        let error = try #require(Gate.check(source: source, file: "Captured.swift").diagnostics.first)
        #expect(error.message.contains("capture list"), "\(error.message)")
        #expect(String(decoding: Array(source.utf8)[error.span.utf8], as: UTF8.self) == "[n = 7]")
    }
}
