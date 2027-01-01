import SwiftTLAGateCore
import Testing

/// The gate reads a model's field types and refuses, at the authored line, the ones no model value can have.
@Suite struct StateTypeGateTests {
    /// A model whose first member is `declarations`; the field or declaration under test starts on line 2.
    private static func model(_ declarations: String) -> String {
        """
        @TLAModel struct M {
        \(declarations)
            private(set) var n = 0
            @Action mutating func go() { n = 1 }
        }
        """
    }

    private static func refusedLines(_ declarations: String) -> [Int] {
        let result = Gate.check(source: model(declarations), file: "M.swift")
        #expect(result.models.isEmpty, "the gate admitted \(declarations)")
        return result.diagnostics.filter { $0.severity == .error }.map(\.line)
    }

    @Test("A type the model does not declare, or a constructor with the wrong arguments, is refused at its field", arguments: [
        "MissingType", "Set", "ZeroBasedSequence<Int, Bool>", "Int??", "(Int, Bool)"
    ])
    func unsupportedFieldType(_ type: String) {
        #expect(Self.refusedLines("    private(set) var v: \(type)") == [2])
    }

    @Test("Aliases that name each other are refused, and so is the field that uses them")
    func aliasCycle() {
        #expect(Self.refusedLines("""
                typealias First = Second
                typealias Second = First
                private(set) var v: First = 0
            """) == [2, 3, 4])
    }

    @Test("A record that holds itself directly is refused")
    func recordCycle() {
        #expect(Self.refusedLines("""
                struct Node: Hashable, Sendable { let next: Node }
                private(set) var v: [Node] = []
            """) == [2, 3])
    }

    @Test("A case labels all of its payload values or none, with names the encoding does not use", arguments: [
        "node(left: Tree, Tree)", "node(tag: Int)"
    ])
    func payloadLabels(_ payload: String) {
        #expect(Self.refusedLines("""
                indirect enum Tree: Hashable, Sendable { case leaf; case \(payload) }
                private(set) var t: Tree = .leaf
            """) == [2, 3])
    }

    @Test("A model's own type named like a Swift collection is the model's type")
    func localNameWins() {
        let result = Gate.check(source: Self.model("""
                enum Set: Hashable, Sendable, CaseIterable { case one }
                private(set) var v: Set = .one
            """), file: "M.swift")
        #expect(result.diagnostics.isEmpty, "\(result.diagnostics)")
        #expect(result.models.map(\.name.swift) == ["M"])
    }

    @Test("Escaped alias names resolve to the types they name, and the export keeps the values")
    func escapedAliases() throws {
        let source = Self.model("""
                typealias `Count` = Int
                typealias Counts = [Count]
                typealias `repeat` = Counts
                private(set) var outer: Count = 0
                private(set) var inner: `Count` = 1
                private(set) var all: `repeat` = []
            """)
        let exported = try checkedModel(source: source, declaration: "M").exported()
        #expect(exported.tla.contains("outer = 0"))
        #expect(exported.tla.contains("inner = 1"))
    }
}
