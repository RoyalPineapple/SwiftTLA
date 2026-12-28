@testable import CheckFixtures
import Foundation
@_spi(Checking) @testable import SwiftTLA
import SwiftTLACheckedModel
import SwiftTLAExport
@testable import SwiftTLACompiler
import SwiftTLAGateCore
import Testing
import UpstreamParity

struct OwnerSharingTests {
    private let fixture = "../CheckFixtures/OwnerSharingFixtures.swift"

    @Test("Nested outputs capture the old code while both handlers read the final child")
    func nestedSelection() throws {
        typealias Book = ReceiptBook.Machine
        let start = try #require(try Book.initialMachines().first)
        let moves = try start.successors()
        try #require(moves.count == 1)
        let model = try Book.model(at: moves[0].machine.snapshot)
        #expect(model.source.code == 0)
        #expect(model.total == 34)
        #expect(try moves[0].machine.successors().isEmpty)
    }

    @Test("The issue turn retains exactly three ordered receipts on the two physical printers")
    func orderedReceipts() throws {
        // The divisor-zero pick is refused before division. Seeing the final code
        // four times distinguishes synchronous delivery from eager dispatch.
        let start = try #require(try SharedTicketDesk.Machine.initialMachines().first)
        let moves = try start.successors()
        #expect(moves.count == 3)
        for move in moves {
            #expect(try move.machine.successors().isEmpty)
        }
        let path = testSourceFile(fixture)
        let result = Gate.check(source: try String(contentsOf: path, encoding: .utf8), file: path.path)
        try ComposedGraphComparisonTests().compare(SharedTicketDesk.Machine.self, "SharedTicketDesk", result: result, copies: [:])
    }

    @Test("A second split preserves a single copy of the handler work after the arms")
    func sharedReceipt() throws {
        let path = testSourceFile(fixture)
        let source = try String(contentsOf: path, encoding: .utf8)
        let branch = "if number == 3 { outputs.digit(value: 8) } else { outputs.digit(value: 9) }"
        let baseline = source.replacingOccurrences(of: branch, with: "outputs.digit(value: 9)")
        try #require(baseline != source)
        func sites(_ input: String) throws -> [Int] {
            let checked = Gate.check(source: input, file: path.path)
            try #require(checked.diagnostics.isEmpty, "\(checked.diagnostics)")
            let desk = try #require(checked.models.first { $0.name.swift == "SharedTicketDesk" })
            let module = try desk.exported().tla
            // The handler folds the final code in radix 13. Only the caller
            // charges 113 after all four notifications have been consumed.
            let counts = ["* 13 ", "+ 113 "].map {
                module.components(separatedBy: $0).count - 1
            }
            print("SharedTicketDesk · \(module.utf8.count) bytes · handler and caller literal sites \(counts)")
            return counts
        }
        let one = try sites(baseline)
        try #require(one.allSatisfy { $0 > 0 })
        #expect(try sites(source) == one)
    }

    #if os(macOS) || os(Linux)
    @Test("Swift arithmetic traps in the authored step before it can commit a successor")
    func firstFailure() async throws {
        _ = try CompetingCharges.Machine.makeMachine()
        await #expect(processExitsWith: .failure) {
            do {
                let start = try CompetingCharges.Machine.makeMachine()
                _ = try start.successors()
            } catch {
                // A thrown error is not evidence that the author arithmetic trapped.
                return
            }
        }
    }
    #endif

    @Test("The same first failure disables the exported move", .enabled(if: pinnedTLCIsInstalled))
    func exportedFailure() throws {
        let turn = try CheckedTurn(machine: CompetingCharges.Machine.self, in: fixture)
        let name = "ChargeProbe"
        let one = ConfiguredInt64.literal(1)
        let probe = #"""
            ---- MODULE \#(name) ----
            EXTENDS \#(turn.bundle.root.name)
            Stop == FALSE /\ UNCHANGED vars
            Ordered ==
                /\ ~ENABLED charge
                /\ \#(try turn.failure("charge")) = <<"integerOverflow.addition", <<largest, \#(one)>>>>
            ====
            """#
        let cfg = "INIT Init\nNEXT Stop\nINVARIANT Ordered\nCHECK_DEADLOCK FALSE\n"
        let result = try ExecutableFieldIdentityTests().runProbe(bundle: turn.bundle, root: turn.bundle.tla,
            name: name, probe: probe, cfg: cfg, id: "shared-charge")
        try #require(result.outcome == .completed, "\(result.output)")
    }
}
