import Foundation
import SwiftTLACheckedModel
import SwiftTLAExport
import SwiftTLAGateCore
import Testing

extension CheckedOutputTLCTests {
    @Test func warehouseCannotResume() throws {
        let source = DirectedStoreGraphTests.source
        let blocked = source.deletingLastPathComponent().appendingPathComponent("BlockedWarehouseFixtures.swift")
        let sources = try [source, blocked].map { (file: $0.path, source: try String(contentsOf: $0, encoding: .utf8)) }
        let result = Gate.check(sources: sources)
        let model = try #require(result.models.first { $0.name.swift == "BlockedWarehouseStore" }, "\(result.diagnostics)")
        let projector = try DirectedStoreGraphTests.Projector(model, variant: .store)
        let module = try model.exported()
        let goals: Set<String> = ["checkoutWins", "warehouseWins"]
        try #require(Set(module.reachability.keys) == goals)
        for configuration in [module.configuration] + Array(module.reachability.values) {
            #expect(configuration.contains("SPECIFICATION Spec\n"))
            #expect(configuration.contains("PROPERTY completed\n"))
            for name in ["noDoubleAllocation", "successRequiresAnswer", "exactlyOneAfterBothAnswers"] {
                #expect(configuration.contains("INVARIANT \(name)\n"))
            }
        }

        // Deadlock checking stops at the first blocked state. The independent
        // winner probes disable that early exit and retain the progress claim.
        for goal in [nil, "checkoutWins", "warehouseWins"] {
            let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false)
            defer { try? FileManager.default.removeItem(at: directory) }
            let (status, log, path) = try runTLC(model, in: directory, reaching: goal)
            try #require(status != 0, "\(log)")
            guard let goal else {
                try #require(log.contains("Deadlock reached"), "\(log)")
                let last = try #require(log.range(of: "State 8:"))
                let trace = log[last.upperBound...].filter { !$0.isWhitespace }
                #expect(trace.contains("inventory_inbox=<<>>") && trace.contains("inventory_outbox=<<>>"))
                for (role, answered) in [("checkout", "TRUE"), ("warehouse", "FALSE")] {
                    let prefix = try #require(trace.range(of: role + "=["))
                    let record = trace[prefix.upperBound...].prefix { $0 != "]" }
                    #expect(record.contains("answered|->" + answered))
                }
                continue
            }
            try #require(log.contains("Temporal property completed was violated."), "\(log)")
            #expect(!log.contains("Invariant \(goal)_unreached is violated"))
            try #require(log.contains(" 24 distinct states found"), "\(log)")
            let events = try Data(contentsOf: path).split(separator: 10).map {
                try JSONDecoder().decode(Event.self, from: Data($0))
            }
            let initial = try #require(events.first { $0.type == "initial" }?.state)
            var graph: Set<String> = [try projector.text(projector.project(initial.value))]
            for event in Event.transitions(in: events) {
                let from = try #require(event.source)
                let to = try #require(event.target)
                let action = try #require(event.action)
                let edge = try projector.edge(projector.project(from.value), projector.project(to.value), action: action.name)
                graph.insert(try #require(edge))
            }
            let expected = try composed("DirectedStore", graph).filter { !$0.contains("remove=4") }
            #expect(graph.count == 33)
            #expect(graph == expected)
        }
    }
}
