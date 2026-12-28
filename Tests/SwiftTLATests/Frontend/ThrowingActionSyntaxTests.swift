import SwiftTLAExport
import enum SwiftTLAGateCore.Gate
import Foundation
import SwiftTLA
import SwiftTLACompiler
import Testing

/// `throws` on an action and `try` before `#when` and `#oneOf` say how Swift leaves the method. They do not change
/// the step. The same body without them is the independent witness: both spellings give the same TLA+, the same
/// configuration and the same generated machine, with every reported location on the authored line and column.
@Suite("An action written with throws and try means what it means without them")
struct ThrowingActionSyntaxTests {
    private static func model(effects: String, _ body: String) -> String {
        """
        @TLAModel
        struct ThrowingProbe {
            private(set) var n: Int = 0
            private(set) var seen: Set<Int> = []

            @Action mutating func step()\(effects) {
        \(body)
            }

            @TLAName("Small") @Invariant var small: Bool { n < 9 }
        }
        """
    }

    private static func outputs(effects: String, _ body: String) throws -> [String] {
        let source = model(effects: effects, body)
        let model = try CompiledModel(source: source, declarationNamed: "ThrowingProbe")
        let module = try checkedModel(source: source, declaration: "ThrowingProbe").exported()
        return [module.tla, module.configuration,
                try model.nativeMembers().map(\.description).joined(separator: "\n")]
    }

    /// Each word that Swift's error handling adds, replaced by spaces of its own length.
    private static func blanked(_ text: String) -> String {
        text.replacingOccurrences(of: "try ", with: "    ").replacingOccurrences(of: " throws", with: "       ")
    }

    @Test("each throwing spelling compiles to the outputs of its plain spelling", arguments: [
        "        try #when(n < 3)\n        n = n + 1",
        "        let step = try #oneOf([1, 2])\n        try #when(!seen.contains(step))\n        seen.insert(step)\n        n += step",
        "        if try #oneOf([true, false]) {\n            try #when(n < 2)\n            n += 1\n        } else {\n            n = 0\n        }",
        "        try #when(n < 3)\n        let step = try #oneOf([1, 2])\n        n += step",
        "        n = 1"
    ])
    func throwingSpellingMatchesPlainSpelling(body: String) throws {
        let throwing = try Self.outputs(effects: " throws", body)
        let plain = try Self.outputs(effects: Self.blanked(" throws"), Self.blanked(body))
        #expect(throwing == plain)
    }

    @Test("an action that is async or rethrows is rejected", arguments: [
        " async", " async throws", " rethrows"
    ])
    func otherEffectsAreRejected(effects: String) {
        let source = Self.model(effects: effects, "        n = 1")
        let message = "An @Action is synchronous and mutating, with no generics."
        let checked = Gate.check(source: source, file: "ThrowingProbe.swift")
        #expect(checked.models.isEmpty)
        #expect(checked.diagnostics.contains { $0.message == message }, "\(checked.diagnostics)")
        #expect {
            try CompiledModel(source: source, declarationNamed: "ThrowingProbe")
        } throws: { error in
            String(describing: error).contains(message)
        }
    }

    @Test("a synchronous action can return a typed result and use plain throws")
    func returningActionWithPlainThrows() throws {
        let body = "        try #when(n < 3)\n        n += 1\n        return n"
        let source = Self.model(effects: " throws -> Int", body)
        let checked = Gate.check(source: source, file: "ThrowingProbe.swift")
        try #require(checked.diagnostics.isEmpty, "\(checked.diagnostics)")
        let result = try #require(checked.models.first?.actions.first?.result)
        #expect(result.type == .int)
        let throwing = try Self.outputs(effects: " throws -> Int", body)
        let plain = try Self.outputs(effects: Self.blanked(" throws -> Int"), Self.blanked(body))
        #expect(throwing == plain)
    }

    @Test("try? and try! keep their own meaning and are not read as a plain try", arguments: ["try?", "try!"])
    func optionalAndForcedTryAreNotBlanked(spelling: String) {
        let source = Self.model(effects: " throws", "let choice = \(spelling) #oneOf([1, 2])\nn = choice")
        let result = Gate.check(source: source, file: "ThrowingProbe.swift")
        #expect(result.models.isEmpty)
        #expect(!result.diagnostics.isEmpty)
        #expect {
            try CompiledModel(source: Self.model(effects: " throws", "        \(spelling) #when(n < 3)\n        n = 1"),
                declarationNamed: "ThrowingProbe")
        } throws: { error in
            String(describing: error).contains("could not be decoded: '\(spelling) #when(n < 3)'")
        }
    }

    @Test(arguments: ["Refusal", "SwiftTLA.Refusal"])
    func typedRefusalPreservesBothOutputs(_ type: String) throws {
        let body = "        try #when(n < 3)\n        n += 1"
        let typed = " throws(\(type))"
        let plain = " throws" + String(repeating: " ", count: typed.count - " throws".count)
        let actual = try Self.outputs(effects: typed, body)
        let expected = try Self.outputs(effects: plain, body)
        #expect(actual == expected)
    }

    @Test func otherErrorTypesCannotBeUsedAsRefusals() {
        let source = Self.model(effects: " throws(OtherError)", "        n = 1")
        #expect(Gate.check(source: source, file: "ThrowingProbe.swift").diagnostics.isEmpty)
        #expect {
            try CompiledModel(source: source, declarationNamed: "ThrowingProbe")
        } throws: { error in
            String(describing: error).contains(ModelSourceCompiler.typedThrowsMessage)
        }
    }

}
