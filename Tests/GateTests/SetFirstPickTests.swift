import SwiftTLAExport
import SwiftTLAGateCore
import Testing

/// A `Set` has no first member, so `first` on a set field is a pick: the check tries each member, and TLA+ says the same
/// with `\E`. The gate decides which fields are sets; the macro's copy of the action picks for the same fields.
/// Other shapes of `first` on a set keep the gate's refusal and become untranslated Swift: `first!` on a set field
/// picks there too, and `first` on a copy or a Dictionary is refused by the purity scan when `#check` runs.
struct SetFirstPickTests {
    private func model(_ action: String, field: String = "private(set) var waiting: Set<Int> = [3, 5, 8]") throws -> (body: String, tla: String, untranslated: [String]) {
        let source = """
            @TLAModel struct Queue {
                \(field)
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
    func otherShapesBecomeUntranslatedSwift(action: String) throws {
        let made = try model(action)
        #expect(made.untranslated == ["serve"], "\(made.body)")
    }

    /// The gate resolves the field's type however it is spelled.
    @Test(arguments: [
        "private(set) var waiting = Set<Int>([3, 5, 8])",
        "private(set) var waiting: Swift.Set<Int> = [3, 5, 8]",
    ])
    func anySpellingOfASetFieldIsAPick(field: String) throws {
        let made = try model("if let next = waiting.first { served = next }", field: field)
        #expect(made.untranslated.isEmpty, "\(made.body)")
        #expect(made.tla.contains("\\E next \\in waiting"), "\(made.tla)")
    }
}
