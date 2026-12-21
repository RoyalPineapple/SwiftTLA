import Foundation
import SwiftTLAExport
import SwiftTLAGateCore
import Testing

struct GroupFairnessTests {
    @Test func modelAndGroupPromisesAreIndependent() throws {
        let path = URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent("Models/GroupFairness.swift")
        let result = Gate.check(source: try String(contentsOf: path, encoding: .utf8), file: path.path)
        let model = try #require(result.models.first, "\(result.diagnostics)")
        let tla = try model.exported().tla
        #expect(model.fairnessGroups.first?.actions == [0, 1])
        #expect(tla.contains("WF_chosen(Next)"))
        #expect(tla.contains("WF_chosen(hands)"))
        #expect(!tla.contains("WF_chosen(left)"))
    }

    @Test func strongFairnessOfEachArgument() throws {
        let source = """
            @TLAModel struct Buttons {
                private(set) var last = 0
                @Fair(.strong, .each) @Action mutating func press(@In(1...2) button: Int) { last = button }
            }
            """
        let result = Gate.check(source: source, file: "Buttons.swift")
        let model = try #require(result.models.first, "\(result.diagnostics)")
        #expect(try model.exported().tla.contains("\\A button \\in 1..2 : SF_last(press(button))"))
    }
}
