import Foundation
import SwiftTLAGateCore
import Testing

struct TotalMapCaptureTests {
    @Test(arguments: ["TotalMap(keys: [1])", "values.mapValues"])
    func aClosureCannotSilentlyReplaceACaptureWithAField(call: String) throws {
        let source = """
            @TLAModel struct Captured {
                private(set) var n = 0
                private(set) var values = TotalMap(keys: [1], repeating: 0)
                @Action mutating func update() {
                    values = \(call) { [n = 7] item in n + item }
                }
            }
            """
        let result = Gate.check(source: source, file: "Captured.swift")
        let error = try #require(result.diagnostics.first)
        #expect(error.message.contains("capture list"))
        #expect(String(decoding: Array(source.utf8)[error.span.utf8], as: UTF8.self) == "[n = 7]")
    }
}
