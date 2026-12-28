import Foundation
import SwiftTLAGateCore
import Testing

struct TicketTrialClaimTests {
    @Test func bothImportedReceiversKeepTheWholeTicketContract() throws {
        let sources = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("Fixtures/RenamedHolder/Sources")
        func source(_ name: String) throws -> (file: String, source: String) {
            let url = sources.appendingPathComponent(name)
            return (url.path, try String(contentsOf: url, encoding: .utf8))
        }
        let clients = try ["DoorClient/Inventory.swift", "DoorClient/TicketTrials.swift"].map(source)
        let relay = try source("RelayKit/FIFO.swift")
        let result = Gate.check(sources: clients, libraries: ["RelayKit": [relay]])
        try #require(result.diagnostics.isEmpty, "\(result.diagnostics)")
        for name in ["TicketTrial", "ReserveTicketTrial"] {
            let model = try #require(result.models.first { $0.name.swift == name })
            for claim in ["startAndHead", "deliveryEnabled", "exactState"] {
                #expect(model.claims.contains { $0.name.swift == claim && $0.role == .invariant })
            }
            #expect(model.claims.contains { $0.name.swift == "takesOnlyTheHead" && $0.role == .step })
            for amount in 1...2 {
                for suffix in ["None", "A", "B"] {
                    for event in ["posted", "delivered"] {
                        let label = event + String(amount) + suffix
                        #expect(model.claims.contains { $0.name.swift == label && $0.role == .reachable })
                    }
                }
            }
        }
    }
}
