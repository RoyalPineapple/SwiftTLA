import Foundation
import SwiftParser
import SwiftSyntax
import Testing
@testable import SwiftTLA
@testable import SwiftTLAModelExpansion
@testable import SwiftTLACompiler

/// A helper function declared in a model has one meaning. The generated machine computes what the plain Swift
/// function computes. The export specializes each call with the closure and state it reads.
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
        #expect(parameters["stock"] == [.value("levels", typeName: "[Int]")])
        #expect(parameters["digits"] == [.value("levels", typeName: "[Int]")])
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
        #expect(throws: GeneratedMachineError.noMatchingSuccessor(reason: "Self.total(shelves) { level in level } < 4 does not hold")) { try machine.send(.restock) }
        try machine.send(.ship)
        try machine.send(.audit)
        #expect(machine.state.counted == 12)
        #expect(machine.state.shipped == 1)
    }

    /// The states are a shelf level and a shipment count (eleven pairs), and the last audit: none (eleven), at
    /// level 1 (eleven), at level 0 (nine: the first shipment comes first) or at level 2 (nine).
    @Test("the checked graph has the hand-counted states and keeps both invariants")
    func checkedGraphKeepsTheInvariants() throws {
        let graph = try CheckRequest<Warehouse.Machine>(
            "warehouse", checking: Set(Warehouse.Machine.Property.allCases)).explore(maximumStates: 1_000)
        #expect(graph.safetyViolations.isEmpty)
        #expect(graph.transitions.count == 40)
    }

    @Test("each total call binds its own closure and state to one specialized definition")
    func exportBindsEachClosure() throws {
        let source = try CheckedTurn(machine: Warehouse.Machine.self, in: Self.fixture).bundle.tla
        let lines = source.split(separator: "\n")
        for (helper, arguments) in [("total", "0"), ("total_2", "0, shipped"), ("total_3", "0")] {
            let definitions = lines.filter { $0.hasPrefix("\(helper)(items) == ") }
            try #require(definitions.count == 1)
            #expect(definitions[0].hasSuffix("(SwiftReversed(items), \(arguments))"))
        }
        #expect(source.contains("IN sum + total_value(item)"))
        #expect(source.contains("IN sum2 + item2 * current_shipped"))
        #expect(source.contains("IN sum3 + total_3_value(item3)"))
        #expect(source.contains("\nstock(levels) == total(levels)\n"))
        #expect(source.contains("\ndigits(levels) == LET base == 10 IN "))
        #expect(source.contains("total_value(argument0) == argument0"))
        #expect(source.contains("total_3_value(argument0) == argument0"))
        #expect(source.contains("total_3(shelves) < 4"))
        #expect(source.contains("total_2(shelves) <= 12"))
        #expect(source.contains("total_2_value(argument0) == argument0 * shipped"))
        #expect(source.contains("counted' = digits(shelves)"))
        #expect(source.contains("stock(shelves) <= 4"))
        #expect(!source.contains("resolvedFunction"))
        #expect(!source.contains("RECURSIVE total"))
    }

    @Test("annotated and inferred concatenated helper arrays translate Swift subscripts from zero to one")
    func exportsLocalArraySubscripts() throws {
        let source = try CheckedTurn(machine: HelperArrayLocals.Machine.self, in: Self.fixture).bundle.tla
        let definition = try #require(source.split(separator: "\n").first { $0.hasPrefix("score(input, index) ==") })
        #expect(definition.contains("annotated[index + 1]"))
        #expect(definition.contains("inferred[index + 1 + 1]"))
        var machine = try HelperArrayLocals.Machine.makeMachine()
        try machine.send(.record)
        #expect(machine.state.stage == 3)
        #expect(try machine.violatedInvariants(atLevel: 1).isEmpty)
    }

    // MARK: - The rules of a helper body

    /// Compiles a one-step model that calls `Self.twice(level)` and declares `helper`.
    static func diagnostic(helper: String) throws -> SourceParseDiagnostic? {
        let source = """
        struct Shelf {
            var level: Int = 0
            \(helper)
            @Action mutating func fill() { level = Self.twice(level) }
        }
        """
        let declaration = try #require(Parser.parse(source: source).statements.first?.item.as(StructDeclSyntax.self))
        do {
            _ = try ModelSourceCompiler.parseForExpansion(declaration).model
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

    @Test("an inout parameter is rejected with the parameter rule")
    func parameterRule() throws {
        let diagnostic = try #require(try Self.diagnostic(helper: "static func twice(_ value: inout Int) -> Int { value * 2 }"))
        #expect(diagnostic.message.contains("Helper function 'twice' parameter 'value'"))
    }

    @Test("a helper with a supported body compiles")
    func supportedHelperCompiles() throws {
        #expect(try Self.diagnostic(helper: "static func twice(_ value: Int) -> Int { let doubled = value * 2\nreturn doubled }") == nil)
    }

    @Test("nested integer additions in a helper local keep their Int type")
    func nestedIntegerLocalCompiles() throws {
        let sum = (0..<10).reduce("value") { expression, _ in "(\(expression) + 1)" }
        let helper = "static func twice(_ value: Int) -> Int { let total = \(sum)\nreturn total }"
        #expect(try Self.diagnostic(helper: helper) == nil)
    }
}
