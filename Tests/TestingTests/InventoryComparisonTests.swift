@testable import CheckFixtures
import Foundation
import SwiftTLA
import SwiftTLACheckedModel
import struct SwiftTLACheckedModel.Model
import SwiftTLAExport
import SwiftTLAGateCore
import Testing
import UpstreamParity

struct InventoryComparisonTests {
    private typealias Machine = _CheckedSubject<ReducedInventoryStore>

    private func inventoryModel(_ name: String) throws -> (Gate.Result, Model) {
        let file = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("CheckFixtures/ReducedInventoryFixtures.swift")
        let result = Gate.check(source: try String(contentsOf: file, encoding: .utf8), file: file.path)
        try #require(result.diagnostics.isEmpty, "\(result.diagnostics)")
        let matches = result.models.filter { $0.name.swift == name }
        try #require(matches.count == 1, "Expected one checked model for \(name)")
        let model = try #require(matches.first)
        return (result, model)
    }

    @Test("The generated machine supplies the same two inventory classes checked by TLC")
    func stateChecks() throws {
        let (result, model) = try inventoryModel("ReducedInventoryStore")
        let clients = Set(["ReducedCheckout", "ReducedWarehouse"])
        #expect(clients.isSubset(of: Set(result.memberRecords.map(\.name))))
        #expect(clients.isDisjoint(with: Set(result.models.map(\.name.swift))))
        let inventory = try #require(model.fields.first { $0.name.swift == "$inventory" })
        guard case .record(let schema) = inventory.type else {
            Issue.record("Expected an inventory record, found \(inventory.type)")
            return
        }
        try #require(schema.fields.map(\.name) == ["available", "debug"])
        try #require(schema.fields.map(\.type) == [.bool, .int])

        // No service has run in the only available state. After service either
        // bit can be stored, and both operations always return false thereafter.
        let rows: [String: [LinkedEncoding.Row]] = ["inventory": [
            .init(values: [.bool(true), .int(0)], block: 0),
            .init(values: [.bool(false), .int(0)], block: 1),
            .init(values: [.bool(false), .int(1)], block: 1)
        ]]
        let table = LinkedEncoding(model: model, rows: rows, stateChecksOnly: true)
        let encoding = try #require(table, "The checked inventory schema must accept the two-class table")
        let expected = try model.exported(linked: encoding)
        let concrete = try model.exported()
        try #require(expected.tla != concrete.tla, "A concrete fallback would leave the private bit in the graph")

        let selected = Set(Machine.invariantProperties + Machine.reachabilityProperties)
        let export = try result.comparisonExport(for: Machine.self, checking: selected)
        #expect(export.concreteReason == nil)
        let actual = export.module
        #expect(actual == expected)
        #expect(!actual.configuration.contains("PROPERTY completed\n"))
        #expect(Set(actual.reachability.keys) == ["checkoutWins", "warehouseWins"])
    }

    @Test("A native projection that does not convert to its role's checked schema stops the comparison")
    func comparisonRowsMatchTheSchema() throws {
        let (_, model) = try inventoryModel("ReducedInventoryStore")
        func record(_ fields: KeyValuePairs<String, TLAValue>) -> TLARecord {
            TLARecord(fields.map { TLARecord.Field($0.key, $0.value) })
        }
        let exact = record(["available": .bool(true), "debug": .int(0)])
        #expect(try LinkedEncoding.comparisonRows([("inventory", [(exact, 1)])], of: model)
            == ["inventory": [LinkedEncoding.Row(values: [.bool(true), .int(0)], block: 1)]])
        let refused: [(role: String, projection: TLARecord)] = [
            ("inventory", record(["available": .bool(true)])),
            ("inventory", record(["available": .int(1), "debug": .int(0)])),
            ("spare", exact)
        ]
        for (role, projection) in refused {
            #expect(throws: EvidenceFormatError.self, "\(role): \(projection)") {
                try LinkedEncoding.comparisonRows([(role, [(projection, 0)])], of: model)
            }
        }
    }

    @Test("A native field outside the schema may be dropped only while each schema row keeps one class")
    func droppedFieldsKeepRowsAFunction() throws {
        let (_, model) = try inventoryModel("ReducedInventoryStore")
        func record(secret: Int) -> TLARecord {
            TLARecord([.init("available", .bool(true)), .init("debug", .int(0)), .init("secret", .int(secret))])
        }
        let row = LinkedEncoding.Row(values: [.bool(true), .int(0)], block: 1)
        #expect(try LinkedEncoding.comparisonRows([("inventory", [(record(secret: 0), 1), (record(secret: 1), 1)])], of: model)
            == ["inventory": [row, row]])
        #expect(throws: EvidenceFormatError.invalidField(record: "ReducedInventoryStore", field: "$inventory")) {
            try LinkedEncoding.comparisonRows([("inventory", [(record(secret: 0), 1), (record(secret: 1), 2)])], of: model)
        }
    }

    @Test("Changing only the service declaration invalidates the native table before export")
    func staleService() throws {
        let file = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("CheckFixtures/ReducedInventoryFixtures.swift")
        let source = try String(contentsOf: file, encoding: .utf8)
        let changed = source.replacingOccurrences(of: "debugChangesReserve && debug == 1", with: "debug == 1")
        try #require(source != changed)
        let result = Gate.check(source: changed, file: file.path)
        try #require(result.diagnostics.isEmpty, "\(result.diagnostics)")
        let selected = Set(Machine.invariantProperties + Machine.reachabilityProperties)
        #expect(throws: EvidenceFormatError.invalidField(record: "ReducedInventoryStore", field: "member declaration")) {
            try result.comparisonExport(for: Machine.self, checking: selected)
        }
    }

    @Test("Both default and explicitly selected completion checks retain the full export")
    func temporalChecks() throws {
        let (result, model) = try inventoryModel("ReducedInventoryStore")
        let concrete = try model.exported()
        let selected = Set(Machine.invariantProperties + Machine.reachabilityProperties)
        try #require(!selected.contains(.completed))
        let all = try result.comparisonExport(for: Machine.self)
        let completion = try result.comparisonExport(for: Machine.self, checking: selected.union([.completed]))
        for export in [all, completion] {
            #expect(export.concreteReason == "checks other than the state checks")
            let module = export.module
            #expect(module == concrete)
            #expect(module.configuration.contains("PROPERTY completed\n"))
        }
    }

    @Test("A private bit that changes the next reserve leaves the comparison concrete")
    func observableInventory() throws {
        typealias Observable = _CheckedSubject<ObservableInventoryStore>
        let (result, model) = try inventoryModel("ObservableInventoryStore")
        let selected = Set(Observable.invariantProperties + Observable.reachabilityProperties)
        let request = CheckRequest<Observable>(model.name.swift, checking: selected, deadlock: nil)
        let plan = try request.linkedSearch(initial: request.initialMachines(), maximumStates: 1_000_000)
        try #require(plan.roles.count == 1)
        let inventory = try #require(plan.roles.first)
        #expect(inventory.name == "inventory")
        #expect(inventory.states == 3 && inventory.classes == 3)
        #expect(inventory.fallback == "no equivalent states")
        #expect(!plan.reduced)
        let concrete = try model.exported()
        let export = try result.comparisonExport(for: Observable.self, checking: selected)
        #expect(export.concreteReason == "no linked table")
        let actual = export.module
        #expect(actual == concrete)
        #expect(Set(actual.reachability.keys) == ["bothWin", "checkoutWins", "warehouseWins"])
    }
}
