import Foundation
import SwiftParser
import SwiftSyntax
import Testing
@testable import SwiftTLA
@testable import SwiftTLAModelExpansion
@testable import SwiftTLANativeCompiler

/// A helper function declared in a model has one meaning. The generated machine computes what the plain Swift
/// function computes, and the export writes the helper once, with an operator parameter for each closure
/// parameter and a `LAMBDA` at each call.
///
/// The expected values and text are written by hand from `HelperFunctionWarehouse`.
@Suite("Helper functions keep their Swift meaning in the machine and the export")
struct HelperFunctionContractTests {
    typealias Warehouse = HelperFunctionWarehouse
    static let fixture = "HelperFunctionFixtures.swift"

    @Test("a closure parameter is an operator parameter and a value parameter keeps its declared type")
    func helpersBecomeDefinitions() throws {
        let definitions = try syntaxSource(Warehouse.self, in: Self.fixture).formalOperatorDefinitions
        let parameters = Dictionary(uniqueKeysWithValues: definitions.map { ($0.name, $0.parameters) })
        #expect(parameters["total"] == [.value("items"), .operator("value", arity: 1)])
        #expect(parameters["stock"] == [.value("shelves", typeName: "[Int]")])
        #expect(parameters["digits"] == [.value("shelves", typeName: "[Int]")])
        #expect(definitions.count == 3)
    }

    @Test("the generated machine computes what the Swift helpers compute")
    func machineAgreesWithTheSwiftHelpers() throws {
        var machine = try Warehouse.Machine.makeMachine()
        try machine.send(.audit)
        #expect(machine.state.counted == 12)
        #expect(machine.state.counted == Warehouse.digits(machine.state.shelves))
        try machine.send(.restock)
        #expect(machine.state.shelves == [2, 2])
        // The guard reads `total(shelves) { level in level } < 4`, and the shelves now hold four items.
        #expect(Warehouse.total(machine.state.shelves) { $0 } == 4)
        #expect(throws: GeneratedMachineError.noMatchingSuccessor) { try machine.send(.restock) }
        try machine.send(.ship)
        try machine.send(.audit)
        #expect(machine.state.counted == 12)
        #expect(machine.state.shipped == 1)
    }

    /// The states are a shelf level and a shipment count (eleven pairs), and the last audit: none (eleven), at
    /// level 1 (eleven), at level 0 (nine: the first shipment comes first) or at level 2 (nine).
    @Test("the checked graph has the hand-counted states and keeps both invariants")
    func checkedGraphKeepsTheInvariants() throws {
        let graph = try Warehouse.Machine.ValidationScenario.run(
            "warehouse", checking: Set(Warehouse.Machine.Property.allCases)).explore(maximumStates: 1_000)
        #expect(graph.safetyViolations.isEmpty)
        #expect(graph.transitions.count == 40)
    }

    @Test("the export writes each helper once, with an operator parameter and a LAMBDA at each call")
    func exportWritesOneDefinitionWithLambdas() throws {
        let source = try compiledFixture(Warehouse.self, in: Self.fixture).render().tlaBundle.root.tla
        #expect(source.components(separatedBy: "\ntotal(items, value(_)) == ").count == 2)
        #expect(source.contains("\nstock(shelves) == total(shelves, LAMBDA level : level)\n"))
        #expect(source.contains("\ndigits(shelves) == (LET base == 10 IN "))
        #expect(source.contains("total(shelves, LAMBDA level : level) < 4"))
        #expect(source.contains("total(shelves, LAMBDA level : (level * shipped))"))
        #expect(source.contains("counted' = digits(shelves)"))
        #expect(source.contains("stock(shelves) <= 4"))
        #expect(!source.contains("resolvedFunction"))
        #expect(!source.contains("RECURSIVE total"))
    }

    // MARK: - The rules of a helper body

    /// Compiles a one-step model that calls `twice(state.level)` and declares `helper`.
    static func diagnostic(helper: String) throws -> SourceParseDiagnostic? {
        let source = """
        enum Shelf {
            struct State { var level: Int = 0 }
            enum Action: String, CaseIterable, Sendable { case fill }
            \(helper)
            static var spec: TLASpec {
                #spec(State.self, actions: Action.self) { state in
                    Do(Action.fill) { state.level.set(twice(state.level)) }
                }
            }
        }
        """
        let declaration = try #require(Parser.parse(source: source).statements.first?.item.as(EnumDeclSyntax.self))
        do {
            _ = try TLASpecVerifier.parseAndVerify(declaration)
            return nil
        } catch let diagnostic as SourceParseDiagnostic {
            return diagnostic
        }
    }

    @Test("a helper body that mutates or loops is rejected with the body rule", arguments: [
        "static func twice(_ value: Int) -> Int { var result = value; result += value; return result }",
        "static func twice(_ value: Int) -> Int { for _ in 0..<1 {}; return value * 2 }",
    ])
    func bodyRule(helper: String) throws {
        let diagnostic = try #require(try Self.diagnostic(helper: helper))
        #expect(diagnostic.message.contains("Helper function 'twice' must hold `let` declarations followed by one returned expression"))
    }

    @Test("a helper that calls itself, directly or through another helper, is rejected", arguments: [
        "static func twice(_ value: Int) -> Int { twice(value) }",
        "static func twice(_ value: Int) -> Int { half(value) }\nstatic func half(_ value: Int) -> Int { twice(value) }",
    ])
    func recursionRule(helper: String) throws {
        let diagnostic = try #require(try Self.diagnostic(helper: helper))
        #expect(diagnostic.message.contains("cannot recurse"))
        #expect(diagnostic.message.contains("procedure"))
    }

    @Test("an inout parameter is rejected with the parameter rule")
    func parameterRule() throws {
        let diagnostic = try #require(try Self.diagnostic(helper: "static func twice(_ value: inout Int) -> Int { value * 2 }"))
        #expect(diagnostic.message.contains("Helper function 'twice' parameter 'value'"))
    }

    @Test("a helper with a supported body compiles")
    func supportedHelperCompiles() throws {
        #expect(try Self.diagnostic(helper: "static func twice(_ value: Int) -> Int { let doubled = value * 2\nreturn doubled }") == nil)
    }
}
