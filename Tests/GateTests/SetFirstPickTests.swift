import SwiftTLAExport
import SwiftTLAGateCore
import Testing

/// A `Set` has no first member, so `first` on a set field is a pick: the check tries each member, and TLA+ says the same
/// with `\E`. Other shapes of `first` on a set keep the gate's refusal and run as untranslated Swift, which makes the
/// same pick.
struct SetFirstPickTests {
    private func model(_ action: String) throws -> (body: String, tla: String, untranslated: [String]) {
        let source = """
            @TLAModel struct Queue {
                private(set) var waiting: Set<Int> = [3, 5, 8]
                private(set) var served = 0
                @Action mutating func serve() throws {
                    try #when(served == 0)
                    \(action)
                }
            }
            """
        let result = Gate.check(source: source, file: "Queue.swift")
        try #require(result.diagnostics.isEmpty, "\(result.diagnostics)")
        let model = try #require(result.models.first)
        let exported = try model.exported()
        return ("\(model.actions.first?.body ?? [])", exported.tla, exported.untranslatedActions)
    }

    @Test(arguments: [
        "if let next = waiting.first {\n            served = next\n            waiting.remove(next)\n        }",
        "guard let next = waiting.first else { return }\n        served = next\n        waiting.remove(next)",
        "if let next = self.waiting.first { served = next } else { served = -1 }",
    ])
    func firstOfASetFieldIsAPick(action: String) throws {
        let made = try model(action)
        #expect(made.untranslated.isEmpty, "\(made.body)")
        #expect(made.tla.contains("IF waiting = {} THEN"), "\(made.tla)")
        #expect(made.tla.contains("\\E next \\in waiting"), "\(made.tla)")
    }

    @Test(arguments: [
        "served = waiting.first!",
        "let copy = waiting\n        if let next = copy.first { served = next }",
    ])
    func otherShapesRunAsUntranslatedSwift(action: String) throws {
        let made = try model(action)
        #expect(made.untranslated == ["serve"], "\(made.body)")
    }
}
