import Foundation
import SwiftTLAExport
import SwiftTLAGateCore
import Testing
import UpstreamParity

/// Ticket.StartRows and Ticket.Wanted. Each run binds one encoding, stock and
/// capacity, and submits all six combinations of amount and return address.
@Suite(.serialized, .enabled(if: pinnedTLCIsInstalled))
struct SpecializedDeliveryPortTests {
    @Test func anUnaddressedCallStillPublishesItsOwnerEvent() throws {
        let sources = packageRoot().appendingPathComponent("Tests/Fixtures/RenamedHolder/Sources")
        func source(_ path: String) throws -> (file: String, source: String) {
            let url = sources.appendingPathComponent(path)
            return (url.path, try String(contentsOf: url, encoding: .utf8))
        }
        let client = try source("DoorClient/Inventory.swift")
        let holder = try source("RelayKit/FIFO.swift")
        let result = Gate.check(sources: [client], libraries: ["RelayKit": [holder]])
        try #require(result.diagnostics.isEmpty, "\(result.diagnostics)")
        for (name, code) in [("Stockroom", 3), ("ReserveRoom", 7)] {
            let model = try #require(result.models.first { $0.name.swift == name })
            let exported = try model.exported()
            let none = exported.identifiers.none.text
            for stock in 0...2 {
                for capacity in 1...3 {
                    let delivered = stock * (capacity == 1 ? 1 : 3)
                    let probe = "TicketProbe"
                    let module = #"""
                    ---- MODULE \#(probe) ----
                    EXTENDS \#(name), TLC
                    VARIABLES phase, quantity, address
                    Items == <<[tag |-> "take", amount |-> 1], [tag |-> "take", amount |-> 2]>>
                    Addresses == <<\#(none), 0, 1, 2>>
                    Proposed == Items[quantity]
                    Expected == \#(stock) >= quantity /\ (address = \#(none) \/ outbox_capacity >= 2)
                    Notice == [tag |-> "event", values |-> <<[notice |-> [value0 |-> quantity]]>>]
                    ReturnValue == [tag |-> "take", values |-> <<\#(stock) - quantity>>]
                    Response == [tag |-> "reply", ticket |-> address, value |-> ReturnValue]
                    Publication == IF address = \#(none) THEN <<Notice>> ELSE <<Notice, Response>>
                    Begin == /\ Init /\ phase = 0 /\ quantity \in 1..2 /\ address \in {\#(none), 1, 2}
                    Run == /\ UNCHANGED <<quantity, address>>
                           /\ \/ /\ phase = 0 /\ post(Proposed, address) /\ phase' = 1
                              \/ /\ phase = 1 /\ deliver /\ phase' = 2
                    Exact ==
                        /\ position = "deliver"
                        /\ receiver = [encoded |-> receiver_initial - (IF phase = 2 THEN quantity ELSE 0)]
                        /\ inbox = [pending |-> IF phase = 1 THEN <<[ticket |-> address, input |-> Proposed]>> ELSE <<>>]
                        /\ outbox = [pending |-> IF phase = 2 THEN Publication ELSE <<>>]
                        /\ (phase = 0 => (ENABLED post(Proposed, address)) /\ ~(ENABLED post(Proposed, 0)))
                        /\ ((ENABLED deliver) <=> (phase = 1 /\ Expected))
                    Complete == TLCGet("stats").distinct = \#(12 + delivered)
                    ====
                    """#
                    let cfg = """
                    INIT Begin
                    NEXT Run
                    CHECK_DEADLOCK FALSE
                    CONSTANTS \(none) = \(none)
                              offers <- Items
                              tickets <- Addresses
                              receiver_initial = \(code + stock)
                              inbox_capacity = 1
                              outbox_capacity = \(capacity)
                    INVARIANTS Exact TypeOK post_defined deliver_defined drain_defined
                               receiver_nonnegative inbox_bounded outbox_bounded bounded
                    POSTCONDITION Complete
                    """
                    let id = "delivery-\(code)-\(stock)-\(capacity)"
                    func compare(_ text: String, variant: String) throws {
                        let run = try pinnedTLCRun(modules: [(name, text), (probe, module)],
                            root: probe, cfg: cfg, id: id + variant,
                            dependencies: [.init(importingModule: probe, importedModule: name, structuralPath: [])])
                        if variant.isEmpty {
                            try #require(run.outcome == .completed, "\(id)\n\(run.output)")
                        } else {
                            try #require(run.outcome == .safetyViolation && run.output.contains("Invariant Exact is violated"),
                                         "\(id)\(variant)\n\(run.output)")
                        }
                    }
                    try compare(exported.tla, variant: "")
                    if code == 3 && stock == 2 {
                        // Change the Swift operation and re-export it. The independent contract is unchanged.
                        let (variant, original, replacement) = ticketMutations[capacity - 1]
                        let changed = holder.source.replacingOccurrences(of: original, with: replacement)
                        try #require(changed != holder.source)
                        let broken = Gate.check(sources: [client], libraries: ["RelayKit": [(holder.file, changed)]])
                        try #require(broken.diagnostics.isEmpty, "\(broken.diagnostics)")
                        let wrong = try #require(broken.models.first { $0.name.swift == name })
                        try compare(wrong.exported().tla, variant: "-" + variant)
                    }
                    print("Ticket \(id): \(delivered) deliveries, \(6 - delivered) disabled")
                }
            }
        }
    }
}
