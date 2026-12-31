import Foundation
import SwiftParser
import SwiftSyntaxMacroExpansion
import SwiftTLA
import SwiftTLAGateCore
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
        let starts = try RequestedSeats.initialMachines()
        #expect(Set(starts.map { $0.chosen }) == [1, 2])
        #expect(RequestedSeats(chosen: 1).satisfies(.one))
        #expect(!RequestedSeats(chosen: 0).satisfiesAll)
        #expect(!RequestedSeats(chosen: 2).satisfies(.one))
    }

    @Test func recursivePredicateReadsTheSuppliedValue() {
        let valid = RecursiveHelperLedger(entries: [2, 1], balance: 3)
        let invalid = RecursiveHelperLedger(entries: [2, 1], balance: 4)
        #expect(valid.satisfies(.balanceNeverExceedsTheEntries))
        #expect(valid.satisfiesAll)
        #expect(!invalid.satisfies(.balanceNeverExceedsTheEntries))
        #expect(invalid.satisfies(.parityIsDecided))
    }

    @Test func ownedQueriesCarryTheAuthoredSource() throws {
        let leaf = Parser.parse(source: """
            @TLAModel struct Clock {
                private(set) var rang = false
                @Process private static func run() async throws { try await ring() }
                @Step private mutating func ring() { rang = true }
            }
            """)
        let rack = Parser.parse(source: """
            @TLAModel struct Rack {
                @Owned private(set) var clock = Clock()
            }
            """)
        func expand(_ queries: String) throws -> String {
            let file = Parser.parse(source: """
                @TLAModel struct Panel {
                    @Owned private(set) var rack = Rack()
                    private(set) var seen = false
                    @Action mutating func press() throws {
                        try #when(!seen)
                        seen = true
                    }
                    \(queries)
                }
                """)
            let checked = Gate.engineDeclarations(in: [("Clock.swift", leaf), ("Rack.swift", rack), ("Panel.swift", file)])
            try #require(checked.diagnostics.isEmpty, "\(checked.diagnostics)")
            let owner = try #require(checked.declarations["Panel.swift"])
            let context = BasicMacroExpansionContext(sourceFiles: [
                file: .init(moduleName: "SwiftTLA", fullFilePath: "Panel.swift")
            ])
            let generated = try MacroExpansionHost.expandEngineModel(file, in: context, prepared: owner)
            try #require(context.diagnostics.isEmpty, "\(context.diagnostics)")
            return generated
        }

        let source = try expand("""
            @Constraint var admitted: Bool { canPress }
            private var canPress: Bool { isEnabled(.action(.press)) }
            @Invariant var ready: Bool { seen || isEnabled(.action(.ring)) }
            """)
        #expect(source.contains("._ownedEnabled(_selected, on: _model, query: query)"))
        #expect(source.contains("._ownedEnabled(_selected, on: self, query: query)"))
        #expect(source.contains("_operation.selected"))
        #expect(!source.contains("._ownedProjection("))

        let fields = try expand("@Constraint var admitted: Bool { !rack.clock.rang }")
        #expect(!fields.contains("._ownedEnabled("))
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
            let selected = "Self._checksInvariant(.\(getter), named: \"\(getter)\", in: checking)"
            #expect(generated.contains("if \(selected), !Self._readInvariant\(index)(self)"))
            #expect(generated.contains("Reading._readInvariant\(index)($0)"))
            #expect(generated.contains("Reading._readInvariant\(index)(self)"))
        }
        #expect(generated.contains("func satisfies(_ invariant: Invariant)"))
        let turn = try CheckedTurn(source: source, declaration: "Reading")
        #expect(try turn.definition("below") == "value < maximum")
        #expect(try turn.definition("zero") == "value = 0")
    }
}
