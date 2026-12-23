import Foundation
import Testing
@testable import SwiftTLA
@testable import SwiftTLACompiler

/// A helper function may call itself, directly or through other helpers, as a TLA+ `RECURSIVE` operator may. The
/// generated machine computes what the plain Swift function computes, and the export declares the helpers
/// `RECURSIVE`. A helper may not recurse through a closure.
///
/// The expected values and text are written by hand from `RecursiveHelperLedger`.
@Suite("Recursive helper functions keep their Swift meaning in the machine and the export")
struct RecursiveHelperContractTests {
    typealias Ledger = RecursiveHelperLedger
    static let fixture = "RecursiveHelperFixtures.swift"

    @Test("each recursive helper is one formal definition with its value parameters")
    func recursiveHelpersBecomeDefinitions() throws {
        let helpers = try CheckedTurn(machine: Ledger.Machine.self, in: Self.fixture).checked.helpers
        let parameters = Dictionary(uniqueKeysWithValues: helpers.map { ($0.name.swift, $0.parameters) })
        for name in ["total", "length"] {
            #expect(parameters[name]?.map(\.name.swift) == ["values"])
            #expect(parameters[name]?.map(\.type) == [.array(.int)])
        }
        #expect(parameters["totalFrom"]?.map(\.name.swift) == ["values", "subtotal"])
        #expect(parameters["totalFrom"]?.map(\.type) == [.array(.int), .int])
        for name in ["isEven", "isOdd"] {
            #expect(parameters[name]?.map(\.name.swift) == ["number"])
            #expect(parameters[name]?.map(\.type) == [.int])
        }
        #expect(helpers.count == 5)
    }

    /// Fails without recursion (the fixture does not build), without `?:` or `Array(values.dropFirst())` in the
    /// model language (the fixture does not build), and when a helper's `values[0]` reads the formal element 0
    /// instead of the first element (the step fails outside the sequence's domain).
    @Test("the generated machine computes what the Swift helpers compute")
    func machineAgreesWithTheSwiftHelpers() throws {
        var machine = try Ledger.Machine.makeMachine()
        try machine.send(.settle)
        #expect(machine.state.balance == 3)
        #expect(machine.state.balance == Ledger.total(machine.state.entries))
        try machine.send(.post)
        try machine.send(.settle)
        #expect(machine.state.entries == [2, 1, 1])
        #expect(machine.state.balance == Ledger.totalFrom(machine.state.entries, 0))
        #expect(machine.state.balance == 4)
        try machine.send(.post)
        try machine.send(.post)
        // The entries now total 6, so the guard `total(entries) < 6` is false.
        #expect(Ledger.total(machine.state.entries) == 6)
        #expect(throws: GeneratedMachineError.noMatchingSuccessor(reason: "Self.total(entries) < 6 does not hold")) { try machine.send(.post) }
        #expect(Ledger.length(machine.state.entries) == 5)
    }

    /// The entries have two to five elements (totals 3 to 6). The balance is 0 or a total reached so far: two
    /// balances with two entries, three with three, four with four, five with five; 14 states.
    @Test("the checked graph has the hand-counted states and keeps both invariants")
    func checkedGraphKeepsTheInvariants() throws {
        let graph = try CheckRequest<Ledger.Machine>(
            "ledger", checking: Set(Ledger.Machine.Property.allCases)).explore(maximumStates: 1_000)
        #expect(graph.safetyViolations.isEmpty)
        #expect(graph.transitions.count == 14)
    }

    @Test("the export declares the recursive helpers RECURSIVE and calls them by name")
    func exportDeclaresRecursiveHelpers() throws {
        let source = try CheckedTurn(machine: Ledger.Machine.self, in: Self.fixture).bundle.tla
        let recursive = source.split(separator: "\n").filter { $0.hasPrefix("RECURSIVE ") }
        for signature in ["total(_)", "totalFrom(_, _)", "length(_)", "isEven(_)", "isOdd(_)"] {
            #expect(recursive.contains("RECURSIVE " + signature), "\(signature) is missing from \(recursive)")
        }
        #expect(source.contains("\ntotal(values) == "))
        #expect(source.contains("\ntotalFrom(values, subtotal) == "))
        #expect(source.contains("\nisEven(number) == "))
        #expect(source.contains("total(entries) < 6"))
        #expect(source.contains("totalFrom(entries, 0)"))
        #expect(!source.contains("resolvedFunction"))
    }

    /// ZSequences' `IsLexLeq` as a helper. Fails if a computed index `first[index]` is read without the shift from
    /// Swift's 0 to the formal 1 (the comparison reads the wrong elements, or leaves the domain).
    @Test("a recursive helper over an index computes Swift's lexicographic order")
    func lexicographicOrderAgreesWithSwift() throws {
        typealias Order = LexicographicOrderHelper
        var machine = try Order.Machine.makeMachine()
        try machine.send(.compare)
        #expect(machine.state.ordered == Order.isLexLeq([1, 2], [1, 3, 0], 0))
        #expect(machine.state.ordered)
        try machine.send(.exchange)
        try machine.send(.compare)
        #expect(machine.state.left == [1, 3, 0])
        #expect(machine.state.right == [1, 2])
        #expect(machine.state.ordered == Order.isLexLeq([1, 3, 0], [1, 2], 0))
        #expect(!machine.state.ordered)
    }

    // MARK: - The rules of a recursive helper

    @Test("a helper that calls itself, directly or through another helper, compiles", arguments: [
        "static func twice(_ value: Int) -> Int { value <= 0 ? 0 : 2 + twice(value - 1) }",
        "static func twice(_ value: Int) -> Int { value <= 0 ? 0 : half(value) }\n"
            + "static func half(_ value: Int) -> Int { twice(value - 1) + 2 }",
    ])
    func recursionCompiles(helper: String) throws {
        #expect(try HelperFunctionContractTests.diagnostic(helper: helper) == nil)
    }

    @Test("a recursive helper with a closure parameter is rejected")
    func closureParameterRule() throws {
        let diagnostic = try #require(try HelperFunctionContractTests.diagnostic(helper: """
            static func twice(_ value: Int) -> Int { apply(value) { $0 } }
            static func apply(_ value: Int, _ step: (Int) -> Int) -> Int { value <= 0 ? 0 : apply(step(value) - 1, step) }
            """))
        #expect(diagnostic.message.contains("Helper function 'apply' recurses through a closure (apply -> apply)"))
        #expect(diagnostic.message.contains("it takes the closure parameter 'step'"))
        #expect(diagnostic.message.contains("native specialization exceeds the compiler limit"))
    }

    @Test("a helper that passes itself as a callback is rejected")
    func callbackRule() throws {
        let diagnostic = try #require(try HelperFunctionContractTests.diagnostic(helper: """
            static func twice(_ value: Int) -> Int { value <= 0 ? 0 : apply(value - 1, twice) }
            static func apply(_ value: Int, _ step: (Int) -> Int) -> Int { step(value) }
            """))
        #expect(diagnostic.message.contains("Helper function 'twice' recurses through a closure"))
        #expect(diagnostic.message.contains("it passes 'twice' as a callback"))
        #expect(diagnostic.message.contains("native specialization exceeds the compiler limit"))
    }

    @Test("a helper that calls itself inside a closure is rejected")
    func closureCallRule() throws {
        let diagnostic = try #require(try HelperFunctionContractTests.diagnostic(helper: """
            static func twice(_ value: Int) -> Int { value <= 0 ? 0 : apply(value) { twice($0 - 1) } }
            static func apply(_ value: Int, _ step: (Int) -> Int) -> Int { step(value) }
            """))
        #expect(diagnostic.message.contains("Helper function 'twice' recurses through a closure"))
        #expect(diagnostic.message.contains("it calls 'twice' inside a closure"))
    }

    @Test("a helper without a declared result type is rejected")
    func resultTypeRule() throws {
        let diagnostic = try #require(try HelperFunctionContractTests.diagnostic(helper: """
            static func twice(_ value: Int) -> Int { half(value) }
            static func half(_ value: Int) { half(value) }
            """))
        #expect(diagnostic.message.contains("Helper function 'half' must declare its result type"))
    }
}
