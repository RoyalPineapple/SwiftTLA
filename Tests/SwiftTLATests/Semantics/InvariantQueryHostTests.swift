import Foundation
import SwiftParser
import SwiftSyntaxMacroExpansion
import SwiftTLA
import SwiftTLAMacros
import Testing
@testable import SwiftTLAModelExpansion

/// A supplied value can deliberately violate the choice domain or the constraint.
@TLAModel
private struct RequestedSeats {
    private(set) var chosen: Int = #anyOf(1...2)
    @Constraint var positive: Bool { chosen > 0 }
    @Invariant var one: Bool { chosen == 1 }
}

struct InvariantQueryHostTests {
    @Test func valuesBypassStartSelectionAndConstraints() throws {
        let starts = try RequestedSeats.Machine.initialMachines()
        #expect(Set(starts.map { $0.state.chosen }) == [1, 2])
        #expect(RequestedSeats.State(chosen: 1).satisfies(.one))
        #expect(!RequestedSeats.State(chosen: 0).satisfiesAll)
        #expect(!RequestedSeats.State(chosen: 2).satisfies(.one))
    }

    @Test func recursivePredicateReadsTheSuppliedValue() {
        let valid = RecursiveHelperLedger.State(entries: [2, 1], balance: 3)
        let invalid = RecursiveHelperLedger.State(entries: [2, 1], balance: 4)
        #expect(valid.satisfies(.balanceNeverExceedsTheEntries))
        #expect(valid.satisfiesAll)
        #expect(!invalid.satisfies(.balanceNeverExceedsTheEntries))
        #expect(invalid.satisfies(.parityIsDecided))
    }

    @Test func standaloneHostSharesOneGetter() throws {
        let source = """
            import SwiftTLA
            import SwiftTLAMacros
            @TLAModel struct Reading {
                let maximum: Int
                private(set) var value = 0
                @Invariant var below: Bool { value < maximum }
                @Invariant var zero: Bool { value == 0 }
            }
            """
        func expand() throws -> String {
            let file = Parser.parse(source: source)
            let context = BasicMacroExpansionContext(sourceFiles: [file: .init(moduleName: "SwiftTLA", fullFilePath: "Reading.swift")])
            let expanded = try MacroExpansionHost.expandEngineModel(file, in: context)
            try #require(context.diagnostics.isEmpty, "\(context.diagnostics)")
            return expanded
        }
        let generated = try expand()
        #expect(try expand() == generated)
        #expect(generated.components(separatedBy: "value < maximum").count == 2)
        for (index, getter) in ["below", "zero"].enumerated() {
            #expect(generated.components(separatedBy: "return _model.`\(getter)`").count == 2)
            #expect(generated.contains("return Self._readInvariant\(index)(_model)"))
            #expect(generated.contains("Machine._readInvariant\(index)(_value)"))
            #expect(generated.contains("_invariant\(index)(in: _execution, model: _loaded.get()"))
        }
        #expect(generated.contains("func satisfies(_ invariant: Invariant, configuration: Configuration)"))
        let turn = try CheckedTurn(source: source, declaration: "Reading")
        #expect(try turn.definition("below") == "value < maximum")
        #expect(try turn.definition("zero") == "value = 0")
    }
}
