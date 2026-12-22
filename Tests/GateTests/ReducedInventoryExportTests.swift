import Foundation
import SwiftTLACheckedModel
import SwiftTLAExport
import SwiftTLAGateCore
import Testing

extension CheckedOutputTLCTests {
    /// A row of DirectedStore.graph with the debug bit or class at each endpoint.
    /// The initial row has no source.
    private struct InventoryRow: Hashable {
        let visible: String
        let before: Int?
        let after: Int
    }

    private static func concreteInventoryRows(_ fixture: Set<String>) throws -> Set<InventoryRow> {
        var rows: Set<InventoryRow> = []
        for line in fixture {
            guard let separator = line.range(of: " -") else {
                rows.insert(.init(visible: line, before: nil, after: 0))
                continue
            }
            // Only a service turn chooses a new bit. Before either caller reaches
            // phase 2 (served), the initial zero is the sole possible source bit.
            let phases = line[..<separator.lowerBound].split(separator: ",").dropFirst().compactMap {
                Int($0.drop(while: { $0 != "=" }).dropFirst())
            }
            try #require(phases.count == 2)
            let served = phases.contains { $0 >= 2 }
            for before in served ? [0, 1] : [0] {
                for after in line.contains(" -serve.") ? [0, 1] : [before] {
                    rows.insert(.init(visible: line, before: before, after: after))
                }
            }
        }
        return rows
    }

    private static func inventoryModel() throws -> Model {
        let file = DirectedStoreGraphTests.source.deletingLastPathComponent().appendingPathComponent("ReducedInventoryFixtures.swift")
        let result = Gate.check(source: try String(contentsOf: file, encoding: .utf8), file: file.path)
        try #require(result.diagnostics.isEmpty, "\(result.diagnostics)")
        return try #require(result.models.first { $0.name.swift == "ReducedInventoryStore" })
    }

    private static func inventoryObservation(
        _ state: Event.State, reduced: Bool, projector: DirectedStoreGraphTests.Projector
    ) throws -> (visible: DirectedStoreGraphTests.Projected, value: Int) {
        let inventory = try #require(state.bindings.first { $0.name == "inventory" })
        let text = inventory.tla.filter { !$0.isWhitespace }
        if !reduced {
            let fields = try DirectedStoreGraphTests.record(text)
            let bit = try #require(fields["debug"].flatMap { Int($0) })
            return (try projector.project(state.value), bit)
        }
        // The class determines availability. Leave all caller fields and both
        // physical queues exactly as TLC reported them.
        let block = try #require(Int(text))
        try #require(block == 0 || block == 1)
        let record = Event.State.Binding(name: "inventory", tla: "[available|->\(block == 0 ? "TRUE" : "FALSE")]")
        let decoded = Event.State(bindings: state.bindings.map { $0.name == "inventory" ? record : $0 })
        return (try projector.project(decoded.value), block)
    }

    private func inventoryRows(_ model: Model, count: Int, linked: LinkedEncoding? = nil) throws -> Set<InventoryRow> {
        let projector = try DirectedStoreGraphTests.Projector(model, variant: .store)
        var states: [String: (visible: DirectedStoreGraphTests.Projected, value: Int)] = [:]
        let lines = try graph(model, count: count, linked: linked) { state in
            let key = state.value
            if states[key] == nil {
                states[key] = try Self.inventoryObservation(state, reduced: linked != nil, projector: projector)
            }
            return key
        }
        var actual: Set<InventoryRow> = []
        for line in lines {
            guard let separator = line.range(of: " -") else {
                let initial = try #require(states[line])
                actual.insert(.init(visible: try projector.text(initial.visible), before: nil, after: initial.value))
                continue
            }
            let arrow = try #require(line.range(of: "-> ", range: separator.upperBound..<line.endIndex))
            let action = String(line[separator.upperBound..<arrow.lowerBound])
            let source = try #require(states[String(line[..<separator.lowerBound])])
            let target = try #require(states[String(line[arrow.upperBound...])])
            if let edge = try projector.edge(source.visible, target.visible, action: action) {
                actual.insert(.init(visible: edge, before: source.value, after: target.value))
            } else {
                #expect(source.value == target.value)
            }
        }
        let visibleStates = try Set(states.values.map { try projector.text($0.visible) })
        #expect(states.count == count)
        #expect(visibleStates.count == 31)
        return actual
    }

    @Test func concreteInventoryPreservesEveryDebugChoiceAndDirectedTransition() throws {
        let model = try Self.inventoryModel()
        let actual = try inventoryRows(model, count: 57)
        let projected = Set(actual.map(\.visible))
        let fixture = try composed("DirectedStore", projected)
        let expected = try Self.concreteInventoryRows(fixture)
        #expect(actual.count == 1 + 96)
        #expect(actual == expected)
        #expect(projected.count == 1 + 44)
        #expect(projected == fixture)
    }

    @Test func reducedInventoryKeepsBothDirectedOutcomesAndAllSafetyChecks() throws {
        let model = try Self.inventoryModel()
        let inventory = try #require(model.fields.first { $0.name.swift == "$inventory" })
        guard case .record(let schema) = inventory.type else { throw DirectedStoreGraphTests.FixtureError.shape }
        try #require(schema.fields.map(\.name) == ["available", "debug"])
        try #require(schema.fields.map(\.type) == [.bool, .int])
        let rows: [String: [LinkedEncoding.Row]] = ["inventory": [
            .init(values: [.bool(true), .int(0)], block: 0),
            .init(values: [.bool(false), .int(0)], block: 1),
            .init(values: [.bool(false), .int(1)], block: 1)
        ]]
        let encoding = try #require(LinkedEncoding(model: model, rows: rows, stateChecksOnly: true))
        let concrete = try model.exported()
        let reduced = try model.exported(linked: encoding)
        #expect(concrete.configuration.contains("PROPERTY completed\n"))
        #expect(!reduced.configuration.contains("PROPERTY completed\n"))
        for check in ["TypeOK", "NoQueueOverfill", "NoUnacceptedMessage", "noDoubleAllocation",
                      "successRequiresAnswer", "exactlyOneAfterBothAnswers"] {
            #expect(reduced.configuration.contains("INVARIANT \(check)\n"))
        }
        #expect(Set(reduced.reachability.keys) == ["checkoutWins", "warehouseWins"])
        let actual = try inventoryRows(model, count: 31, linked: encoding)
        let projected = Set(actual.map(\.visible))
        let fixture = try composed("DirectedStore", projected)
        #expect(actual.count == 1 + 44)
        #expect(projected == fixture)
    }
}
