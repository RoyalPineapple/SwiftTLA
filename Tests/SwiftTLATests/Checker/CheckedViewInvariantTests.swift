import Foundation
import SwiftTLAGateCore
import SwiftTLAExport
@testable import SwiftTLA
import ModelRunSupport
import Testing

@Suite("Checked record views in invariant predicates")
struct CheckedViewInvariantTests {
    @Test("A short-circuited predicate holds without reading the missing record")
    func shortCircuitSkipsMissingRecord() throws {
        var machine = try CheckedViewInvariantMachine(configuredWith: .init())
        #expect(try machine.violatedInvariants(atLevel: 0).isEmpty)
        try machine.step(.replace)
        #expect(try machine.violatedInvariants(checking: [.ShortCircuit], atLevel: 1).isEmpty)
    }

    #if os(macOS) || os(Linux)
    @Test("A predicate that divides by a zero record field stops the process")
    func divisionByZeroStopsTheProcess() async {
        expectTrap(.division, await #expect(processExitsWith: .failure, observing: [\.standardErrorContent]) {
            var machine = try CheckedViewInvariantMachine(configuredWith: .init())
            try machine.step(.zero)
            guard machine.slot.secondValue?.id == 0 else { return }
            try atTrap { try machine.violatedInvariants(checking: [.EarlierFailure], atLevel: 1) }
        })
    }

    @Test("A predicate that reads the record of a slot holding the sentinel stops the process")
    func missingRecordStopsTheProcess() async {
        expectTrap(.unwrap, await #expect(processExitsWith: .failure, observing: [\.standardErrorContent]) {
            var machine = try CheckedViewInvariantMachine(configuredWith: .init())
            try machine.step(.replace)
            guard machine.slot.secondValue == nil else { return }
            try atTrap { try machine.violatedInvariants(checking: [.WithinLimit], atLevel: 1) }
        })
    }

    @Test("A view in a skipped branch cannot justify a later required read")
    func requiredViewAfterSkippedBranchStopsTheProcess() async {
        expectTrap(.unwrap, await #expect(processExitsWith: .failure, observing: [\.standardErrorContent]) {
            var machine = try CheckedViewInvariantMachine(configuredWith: .init())
            try machine.step(.replace)
            guard machine.slot.firstValue?.code == 0 else { return }
            try atTrap { try machine.violatedInvariants(checking: [.RequiredView], atLevel: 1) }
        })
    }
    #endif

    @Test("The skipped view needs no record but the required view holds with a record")
    func skippedViewCannotBeReused() throws {
        var machine = try CheckedViewInvariantMachine(configuredWith: .init())
        #expect(try machine.violatedInvariants(checking: [.SkippedView, .RequiredView], atLevel: 0).isEmpty)
        try machine.step(.replace)
        #expect(machine.slot.firstValue?.code == 0)
        #expect(try machine.violatedInvariants(checking: [.SkippedView], atLevel: 1).isEmpty)
    }

    @Test("The formal view is checked again after a skipped read")
    func formalSkippedView() throws {
        // A primitive and a record cannot be distinguished under the formal view.
        let original = """
            @TLAModel struct InvalidSlot {
                struct Entry: Hashable, Sendable { let id: Int; let limit: Int }
                typealias Slot = OneOf<Int, Entry>
                private(set) var slot: Slot = OneOf<Int, Entry>.second(Entry(id: 1, limit: 2))
                @Action mutating func replace() { slot = OneOf<Int, Entry>.first(0) }
                @Invariant var shortCircuit: Bool { slot == OneOf<Int, Entry>.first(0) || slot.secondValue!.limit == 2 }
            }
            """
        let result = Gate.check(source: original, file: "InvalidSlot.swift")
        #expect(result.models.isEmpty)
        #expect(result.diagnostics.contains { $0.message.contains("records and plain enum cases") })

        let alternative = """
            @TLAModel struct FormalSlot {
                enum Missing: CaseIterable, Hashable, Sendable { case absent }
                struct Entry: Hashable, Sendable { let id: Int; let limit: Int }
                typealias Slot = OneOf<Missing, Entry>
                private(set) var slot: Slot = OneOf<Missing, Entry>.second(Entry(id: 1, limit: 2))
                @Action mutating func replace() { slot = .first(.absent) }
                @Invariant var withinLimit: Bool {
                    (true || slot.secondValue!.id == 1) && slot.secondValue!.limit == 2
                }
            }
            """
        let checked = try CheckedTurn(source: alternative, declaration: "FormalSlot")
        let guarded = try checked.definition("withinLimit_defined")
        let view = "IF slot = absent THEN FALSE ELSE IF DOMAIN slot = {\"id\", \"limit\"} THEN TRUE ELSE FALSE"
        #expect(guarded.contains("TRUE \\/ (\(view))"))
        #expect(guarded.contains("(IF TRUE THEN TRUE ELSE slot.id = 1) => (\(view))"))
        #expect(try checked.definition("withinLimit") == "(IF TRUE THEN TRUE ELSE slot.id = 1) /\\ slot.limit = 2")
        #expect(checked.exported.configuration.contains("INVARIANT withinLimit_defined"))
    }
}
